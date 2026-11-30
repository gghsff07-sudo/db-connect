import '../models/monitor_item.dart';

/// Finds the image a widget should preview for a message.
///
/// Message bodies are Markdown, so images appear as `![alt](url)`. This
/// helper extracts the FIRST such image URL, ignoring bare/video links
/// (`[](...)`, `[video](...)`) which are players, not stills.
///
/// Relative URLs (e.g. `![chart](/img/chart.png)`) are resolved against
/// the configured cloud base when one is known — the same rule the
/// in-app Markdown renderer uses for message bodies.
String? extractFirstImageUrl(String body, {String? baseUrl}) {
  if (body.isEmpty) return null;
  final m = RegExp(r'!\[[^\]]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)').firstMatch(body);
  if (m == null) return null;
  return resolveImageUrl(m.group(1)!, baseUrl: baseUrl);
}

/// Absolute-ise an image URL the way the in-app renderer does: http(s)
/// and data: URLs pass through untouched; anything else resolves against
/// [baseUrl] when provided, else returns null (a widget cannot guess an
/// origin, better to show nothing than a broken tile).
String? resolveImageUrl(String url, {String? baseUrl}) {
  final u = url.trim();
  if (u.isEmpty) return null;
  if (u.startsWith('http://') || u.startsWith('https://') ||
      u.startsWith('data:')) {
    return u;
  }
  final base = baseUrl?.trim() ?? '';
  if (base.isEmpty) return null;
  try {
    return Uri.parse(base).resolve(u).toString();
  } catch (_) {
    return null;
  }
}

/// Picks the newest incomplete message that contains a previewable image
/// (by effective date, the same "latest" rule the main widget uses).
MonitorItem? latestItemWithImage(Iterable<MonitorItem> items) {
  for (final item in items) {
    if (extractFirstImageUrl(item.body) != null) return item;
  }
  return null;
}
