package com.dbmonitor.db_monitor

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * 1:1 image-preview home-screen widget (v2.8.1).
 *
 * Shows ONE thing: the square preview image pushed by WidgetService —
 * no text, no logo, no labels. The Flutter side decodes + center-crops
 * the newest message's first Markdown image to a square PNG and hands
 * this provider its content URI through home_widget's SharedPreferences:
 *
 *   widgetImageUri - String content:// URI of the square bitmap
 *                    ("" or missing = placeholder tile)
 *
 * Every render starts from the placeholder and only swaps the image in
 * when a URI is present, so a stale bitmap never lingers while the next
 * fetch is in flight.
 *
 * ## Refresh model
 *
 * Data arrives via HomeWidget.updateWidget broadcasts: every sync,
 * mark-done, edit etc. calls WidgetService.updateWidget, which feeds
 * this provider right before the main one. The system's
 * updatePeriodMillis (see image_preview_widget_info.xml) is a render-only
 * backstop that re-reads the same SharedPreferences — no alarm, ticker
 * or process keep-alive is needed, because the image only changes when
 * data changes, not with time.
 *
 * ## Scaling
 *
 * The widget is freely resizable (resizeMode, min/max resize width and
 * height in image_preview_widget_info.xml). The layout's single
 * match_parent ImageView with scaleType=centerCrop keeps the preview
 * exactly 1:1 at any size the launcher allows.
 */
class ImagePreviewWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        // prefs.all is type-agnostic: it tolerates a value left by an
        // older write with a different type (the main provider's
        // prefString() does the same for the same reason).
        val uriRaw = HomeWidgetPlugin.getData(context).all["widgetImageUri"]?.toString() ?: ""
        val views = RemoteViews(context.packageName, R.layout.image_preview_widget)
        if (uriRaw.isNotEmpty()) {
            try {
                views.setImageViewUri(R.id.image_widget_view, android.net.Uri.parse(uriRaw))
            } catch (_: Exception) {
                views.setImageViewResource(R.id.image_widget_view, R.drawable.widget_image_placeholder)
            }
        } else {
            views.setImageViewResource(R.id.image_widget_view, R.drawable.widget_image_placeholder)
        }
        appWidgetManager.updateAppWidget(appWidgetIds, views)
    }
}
