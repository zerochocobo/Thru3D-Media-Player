package org.vrpassthroughplayer.plugin

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.media.MediaFormat
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.util.Log

/** A pinned GeckoView 159 Java decoder configures adaptive playback with 1920x1080
 * even when the initial stream is larger. The media service has no page URL.
 * Ask the browser for a yes/no decision at configure time, never persist it. */
internal object BilibiliAdaptiveSize {
    @Volatile private var mediaContext: Context? = null
    @Volatile var eligiblePage = false

    fun videoPage(url: String): Boolean = url.startsWith("https://www.bilibili.com/video/") &&
        WebBrowserBilibiliPage.parse(url) != null

    fun candidate(model: String, mime: String?, width: Int, height: Int, maxWidth: Int, maxHeight: Int): Boolean =
        model == "Quest 3" && (mime == "video/av01" || mime == "video/hevc") &&
            width in 7680..8192 && height in 3840..4320 && maxWidth == 1920 && maxHeight == 1080

    // Called from Gecko's :media process, exclusively in the QUEST export.
    @JvmStatic fun attach(context: Context) {
        mediaContext = context.applicationContext
    }

    @JvmStatic fun adjust(format: MediaFormat, flags: Int, drmSession: String?) {
        if (flags != 0 || !drmSession.isNullOrEmpty()) return
        val context = mediaContext ?: return
        val width = format.getInteger(MediaFormat.KEY_WIDTH, 0)
        val height = format.getInteger(MediaFormat.KEY_HEIGHT, 0)
        if (!candidate(Build.MODEL, format.getString(MediaFormat.KEY_MIME), width, height,
                format.getInteger(MediaFormat.KEY_MAX_WIDTH, 0), format.getInteger(MediaFormat.KEY_MAX_HEIGHT, 0))) return
        // The incoming codec request may originate in an isolated content process.
        // Only our own media service can ask the private provider.
        val identity = Binder.clearCallingIdentity()
        val allowed = try {
            context.contentResolver.call(Uri.parse("content://${context.packageName}.bili8k"),
                "active", null, null)?.getBoolean("active") == true
        } catch (_: RuntimeException) {
            false
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
        if (!allowed) return
        format.setInteger(MediaFormat.KEY_MAX_WIDTH, width)
        format.setInteger(MediaFormat.KEY_MAX_HEIGHT, height)
        Log.i("Thru3DBili8K", "Adaptive playback ${width}x$height")
    }
}

/** No files, URLs, or playback data cross this app-private process boundary. */
class BilibiliSizeProvider : ContentProvider() {
    override fun onCreate() = true
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        if (method != "active" || Binder.getCallingUid() != Process.myUid()) return null
        return Bundle().apply { putBoolean("active", BilibiliAdaptiveSize.eligiblePage) }
    }
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?) = null
    override fun getType(uri: Uri) = null
    override fun insert(uri: Uri, values: ContentValues?) = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
}
