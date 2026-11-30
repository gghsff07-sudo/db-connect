package com.dbmonitor.db_monitor

import android.content.ContentProvider
import android.content.ContentValues
import android.content.UriMatcher
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileNotFoundException

/**
 * Read-only ContentProvider serving the 1:1 preview image to the LAUNCHER
 * process (v2.8.1).
 *
 * Why not FileProvider? RemoteViews rendered by the widget host run in the
 * launcher's process under the launcher's UID. FileProvider only grants
 * access to packages we explicitly whitelist — and the launcher's package
 * name is unknowable (every OEM ships its own). An exported, read-only
 * provider serving exactly one directory is the standard pattern for
 * URI-based widget images (photo-frame widgets do the same).
 *
 * Security posture, deliberately minimal:
 *  - serves ONLY *.png files that live inside files/widget_images/
 *    (canonical-path checked, no traversal);
 *  - read-only (openFile rejects write modes);
 *  - the served content is a preview of a cloud message image the app
 *    already displays, so exposing it to other LOCAL apps is acceptable;
 *    no network component is involved.
 */
class WidgetImageProvider : ContentProvider() {

    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor? {
        if (mode.isNotEmpty() && mode != "r") {
            throw SecurityException("widget image provider is read-only")
        }
        val ctx = context ?: throw FileNotFoundException("no context")
        val name = uri.lastPathSegment
            ?: throw FileNotFoundException("no file name in $uri")
        if (!name.endsWith(".png") || name.contains('/') || name.contains('\\')) {
            throw SecurityException("bad widget image name: $name")
        }
        val dir = File(ctx.filesDir, DIR).canonicalFile
        val file = File(dir, name).canonicalFile
        if (!file.path.startsWith(dir.path + File.separator)) {
            throw SecurityException("path escapes $DIR")
        }
        if (!file.isFile) throw FileNotFoundException("$name not found")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    // ---- boilerplate: a pure file provider needs none of these ----
    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? = null

    override fun getType(uri: Uri): String = "image/png"

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(
        uri: Uri,
        selection: String?,
        selectionArgs: Array<out String>?
    ): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?
    ): Int = 0

    companion object {
        const val DIR = "widget_images"
        const val AUTHORITY = "com.dbmonitor.db_monitor.widgetimages"

        /** Content URI for one preview file (served from files/widget_images). */
        fun uriFor(name: String): Uri =
            Uri.parse("content://$AUTHORITY/$name")
    }
}
