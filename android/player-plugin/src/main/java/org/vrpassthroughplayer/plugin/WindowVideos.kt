package org.vrpassthroughplayer.plugin

import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.provider.MediaStore

/** What the window can open: a file in shared storage, or a film of a network source by its address there. */
internal data class WindowVideo(val uri: Uri, val path: String, val name: String, val folder: String, val durationMs: Long,
                                val title: String = name, val positionMs: Long = 0) {
    val remote get() = path.isEmpty()
    /** The name both players know this file by; [uri] may be the media index's. */
    val address: String get() = if (remote || uri.scheme == "file") uri.toString() else Uri.fromFile(java.io.File(path)).toString()
    fun queued() = WindowQueue.Film(address, name, title, durationMs)

    companion object {
        fun of(address: String, name: String, durationMs: Long, title: String = name): WindowVideo? {
            val uri = Uri.parse(address)
            val path = if (uri.scheme == "file") uri.path ?: return null else ""
            return WindowVideo(uri, path, name, path.substringBeforeLast('/'), durationMs, title)
        }
    }
}
internal data class WindowFolder(val path: String, val name: String, val count: Int)

internal object WindowVideos {
    /** Newest first. Worker thread. */
    fun load(context: Context): List<WindowVideo> {
        val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        val columns = arrayOf(MediaStore.Video.Media._ID, MediaStore.Video.Media.DATA, MediaStore.Video.Media.DISPLAY_NAME, MediaStore.Video.Media.DURATION)
        val found = ArrayList<WindowVideo>()
        context.contentResolver.query(collection, columns, "${MediaStore.Video.Media.SIZE} > 0", null,
            "${MediaStore.Video.Media.DATE_MODIFIED} DESC")?.use { rows ->
            while (rows.moveToNext()) {
                val path = rows.getString(1) ?: continue
                val name = rows.getString(2) ?: path.substringAfterLast('/')
                if (!WindowListing.plays(name)) continue
                found.add(WindowVideo(ContentUris.withAppendedId(collection, rows.getLong(0)), path, name, path.substringBeforeLast('/'), rows.getLong(3)))
            }
        }
        return found
    }

    fun folders(videos: List<WindowVideo>): List<WindowFolder> = videos.groupBy { it.folder }
        .map { (path, files) -> WindowFolder(path, path.substringAfterLast('/'), files.size) }
        .sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })

    fun clock(seconds: Double): String {
        val total = seconds.coerceAtLeast(0.0).toLong()
        val minutes = total / 60 % 60
        return if (total >= 3600) "%d:%02d:%02d".format(java.util.Locale.ROOT, total / 3600, minutes, total % 60)
            else "%d:%02d".format(java.util.Locale.ROOT, minutes, total % 60)
    }
}
