import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../config/app_config.dart';
import 'storage_service.dart';
import 'image_url_extractor.dart';

/// Bridges app state to the Android home-screen widget via home_widget.
///
/// The native SoftDayWidgetProvider reads these SharedPreferences keys and
/// re-renders itself every second (live countdown + last-updated label):
///   pending       - Int    not-done message count
///   nextCheckMs   - Long   epoch ms of the next 15-minute check
///   latestTitle   - String newest message title (with pending dot)
///   lastPollLabel - String "last: HH:mm" for the second line
///   lastUpdateMs  - Long   wall-clock of the last data change (widget shows
///                   this as "updated Xs ago", ticking in real time)
///   widgetSize    - String 's' | 'm' | 'l' ring size, 'off' hides the ring
///   ringVisible   - Bool   false when the countdown ring is hidden
///
/// The 1:1 image-preview widget (ImagePreviewWidgetProvider, v2.8.1) reads:
///   widgetImageUri - String content:// URI of the cached square bitmap
///                    ("" = no image; the widget shows its placeholder)
///
/// NOTE: androidName must be the BARE class name of the provider
/// (home_widget prepends the package id). It is `SoftDayWidgetProvider` -
/// the earlier `DbMonitorWidget` name resolved to a class that did not
/// exist, so "apply instantly" pushes silently went nowhere and the widget
/// only refreshed while its own ticker survived in the app process.
class WidgetService {
  static const _widgetName = 'SoftDayWidgetProvider';
  static const _imageWidgetName = 'ImagePreviewWidgetProvider';

  /// Longest data: URL we are willing to decode for the widget (guards
  /// against a multi-megabyte base64 blob embedded in a message body).
  static const _maxDataUrlLength = 3 * 1024 * 1024;

  /// Push the current state so the widget re-renders immediately.
  static Future<void> updateWidget() async {
    try {
      // Image widget FIRST: it is fully self-guarded, so even if a later
      // main-widget save throws, the image preview still refreshes.
      await updateImageWidget();
      final s = StorageService();
      // Main list = incomplete notices only (completed ones live in the
      // archive), so the widget surfaces what still needs attention.
      final items = await s.loadItems(limit: 1, done: false);
      final pending = await s.pendingCount();
      final lastPoll = await s.getLastPoll();
      final widgetSize = await s.getWidgetSize();
      final interval = await s.getPollInterval();

      final lastPollLabel = lastPoll == null
          ? 'never'
          : '${_two(lastPoll.hour)}:${_two(lastPoll.minute)}';

      // Next check timestamp (ms) so the widget computes its own countdown
      // and keeps ticking even when the Flutter engine is not running.
      final nextCheckMs =
          (lastPoll ?? DateTime.now()).add(interval).millisecondsSinceEpoch;

      final latest = items.isEmpty ? null : items.first;
      final latestTitle = latest == null
          ? 'No messages yet'
          : '● ${latest.title}'; // pending dot, WhatsApp-style

      await HomeWidget.saveWidgetData('pending', pending);
      await HomeWidget.saveWidgetData('nextCheckMs', nextCheckMs);
      await HomeWidget.saveWidgetData('latestTitle', latestTitle);
      await HomeWidget.saveWidgetData('lastPollLabel', lastPollLabel);
      await HomeWidget.saveWidgetData('lastUpdateMs',
          DateTime.now().millisecondsSinceEpoch);
      await HomeWidget.saveWidgetData('intervalSecs', interval.inSeconds);
      // Layout variant (s/m/l/off) the native provider picks per render.
      await HomeWidget.saveWidgetData('widgetSize', widgetSize);
      await HomeWidget.saveWidgetData('ringVisible', widgetSize != 'off');
      await HomeWidget.updateWidget(androidName: _widgetName);
    } catch (e) {
      // Widget is optional polish - never let it break the app.
      if (kDebugMode) print('widget update skipped: $e');
    }
  }

  /// Refresh the 1:1 image-preview widget.
  ///
  /// Honours the image-widget mode ('latest' = newest message with an
  /// image, 'pending' = newest not-done one, 'off' = clear to the
  /// placeholder). Center-crops the chosen image to a square PNG in the
  /// support dir and pushes its content URI. Remembers the last pushed
  /// URL in meta storage so unchanged images are not re-downloaded on
  /// every sync. All failures are silent by design: no image → the
  /// widget keeps its soft placeholder tile.
  static Future<void> updateImageWidget() async {
    try {
      final s = StorageService();
      final mode = await s.getImageWidgetMode();
      if (mode == 'off') {
        final lastPushed = await s.getMeta('widget_image_url');
        if (lastPushed != '') {
          await _saveString('widgetImageUri', '');
          await HomeWidget.updateWidget(androidName: _imageWidgetName);
          await s.setMeta('widget_image_url', '');
        }
        return;
      }
      final items =
          await s.loadItems(limit: 100, done: mode == 'pending' ? false : null);
      String? url;
      for (final item in items) {
        url = extractFirstImageUrl(item.body, baseUrl: await _cloudBase(s));
        if (url != null) break;
      }
      final lastPushed = await s.getMeta('widget_image_url');
      if (url == lastPushed) return; // nothing new to render

      String? uri;
      if (url != null) uri = await _fetchSquareUri(url);
      if (uri == null && lastPushed == null) return; // still nothing shown

      await _saveString('widgetImageUri', uri ?? '');
      await HomeWidget.updateWidget(androidName: _imageWidgetName);
      if (uri != null) {
        // Only remember the URL on success, so a failed fetch retries
        // with the next sync instead of sticking to the placeholder.
        await s.setMeta('widget_image_url', url!);
      } else {
        await s.setMeta('widget_image_url', '');
      }
    } catch (e) {
      if (kDebugMode) print('image widget update skipped: $e');
    }
  }

  /// Best-effort cloud origin for resolving relative image URLs - the
  /// same precedence the detail view uses for its Markdown base.
  static Future<String?> _cloudBase(StorageService s) async {
    final fb = await s.getFirebaseUrl();
    if (fb.isNotEmpty) return fb;
    final api = await s.getApiUrl();
    if (api.isNotEmpty) return api;
    if (AppConfig.hasFirebaseConfig) return AppConfig.firebaseDbUrl;
    if (AppConfig.hasApiConfig) return AppConfig.apiBaseUrl;
    return null;
  }

  /// Download/decode [url], center-crop it to a square, save it via the
  /// db_monitor/imageWidget channel and return the content URI for
  /// RemoteViews.setImageViewUri. Returns null on ANY failure (network,
  /// decode, disk) - the caller then keeps/clears the widget image.
  static Future<String?> _fetchSquareUri(String url) async {
    Uint8List? bytes;
    if (url.startsWith('data:')) {
      if (url.length > _maxDataUrlLength) return null;
      bytes = _decodeDataUrl(url);
    } else {
      try {
        final res = await http.get(Uri.parse(url))
            .timeout(const Duration(seconds: 20));
        if (res.statusCode == 200) bytes = res.bodyBytes;
      } catch (_) {
        return null;
      }
    }
    if (bytes == null || bytes.isEmpty) return null;
    return await _saveSquarePng(bytes);
  }

  /// Minimal data: URL decoder (`data:image/png;base64,....`). Returns
  /// null for malformed payloads rather than throwing.
  static Uint8List? _decodeDataUrl(String url) {
    final comma = url.indexOf(',');
    if (comma < 0) return null;
    final meta = url.substring(5, comma).toLowerCase();
    if (!meta.contains('base64')) return null; // percent-encoded not used here
    try {
      return base64Decode(url.substring(comma + 1));
    } catch (_) {
      return null;
    }
  }

  /// Method-channel-free persistence: path_provider's support directory is
  /// the Android filesDir, which WidgetImageProvider serves from. This
  /// works in ANY Flutter engine (foreground app AND the background sync
  /// worker), unlike a method channel to MainActivity.
  static Future<String?> _saveSquarePng(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    ui.Picture? picture;
    ui.Image? outImage;
    try {
      // Cap the decode so a huge photo cannot blow up memory; passing
      // only targetWidth keeps the aspect ratio (dart:ui contract).
      codec = await ui.instantiateImageCodec(bytes, targetWidth: 1080);
      final frame = await codec.getNextFrame();
      image = frame.image;

      final side = math.min(image.width, image.height);
      if (side <= 0) return null;
      final scale = side > 720 ? 720 / side : 1.0;
      final outSide = (side * scale).round();

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawImageRect(
        image,
        ui.Rect.fromCenter(
            center: ui.Offset(image.width / 2, image.height / 2),
            width: side.toDouble(),
            height: side.toDouble()),
        ui.Rect.fromLTWH(
            0, 0, outSide.toDouble(), outSide.toDouble()),
        ui.Paint()
          ..filterQuality = ui.FilterQuality.medium
          ..isAntiAlias = true,
      );
      picture = recorder.endRecording();
      outImage = await picture.toImage(outSide, outSide);
      final data =
          await outImage.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;

      final dir = Directory(p.join(
          (await getApplicationSupportDirectory()).path,
          'widget_images'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final tmp = File(p.join(dir.path, 'widget_image_square.png.tmp'));
      await tmp.writeAsBytes(data.buffer
          .asUint8List(data.offsetInBytes, data.lengthInBytes));
      // Atomic swap so the launcher never reads a half-written PNG.
      await tmp.rename(p.join(dir.path, 'widget_image_square.png'));
      return 'content://com.dbmonitor.db_monitor.widgetimages/'
          'widget_image_square.png';
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      picture?.dispose();
      outImage?.dispose();
      codec?.dispose();
    }
  }

  /// saveWidgetData wrapped so one bad key can never abort the rest of a
  /// push (learned from the v2.7 widget outage class of bugs).
  static Future<void> _saveString(String key, String value) async {
    try {
      await HomeWidget.saveWidgetData(key, value);
    } catch (e) {
      if (kDebugMode) print('widget save $key failed: $e');
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}

/// Streams data-change events so the UI can rebuild in real time without
/// polling the database on a timer.
class DataBus {
  DataBus._();
  static final DataBus _i = DataBus._();
  factory DataBus() => _i;

  final _ctrl = StreamController<void>.broadcast();
  Stream<void> get changes => _ctrl.stream;

  void notify() {
    if (!kDebugMode) {
      // no-op in release; debug prints are noise
    }
    _ctrl.add(null);
  }

  void dispose() => _ctrl.close();
}
