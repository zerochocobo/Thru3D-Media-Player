package org.vrpassthroughplayer.plugin

import android.content.ContentProviderClient
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.DeadObjectException
import org.json.JSONArray
import org.json.JSONObject

/** The window's side of [WindowSources]. Holding the client keeps that process, and so the streams it serves, as
 *  alive as the window. Unstable: a stable one would end the window together with that process. Worker threads. */
internal class WindowRemote(private val context: Context) {
    private var client: ContentProviderClient? = null
    private var closed = false

    @Synchronized private fun client(renew: ContentProviderClient? = null): ContentProviderClient {
        check(!closed)
        if (client != null && client === renew) { client?.close(); client = null }
        return client ?: checkNotNull(context.contentResolver.acquireUnstableContentProviderClient(Uri.parse("content://${context.packageName}.window"))) { "sources unavailable" }.also { client = it }
    }

    private fun call(method: String, request: JSONObject): JSONObject {
        val first = client()
        val answer = try { first.call(method, request.toString(), null) } catch (_: DeadObjectException) { client(renew = first).call(method, request.toString(), null) }
        return JSONObject(WindowSources.unpack(checkNotNull(answer?.getByteArray("answer"))))
    }

    fun list(place: JSONObject): JSONObject = runCatching { call("list", place) }.getOrElse { JSONObject().put("error", "failed") }
    /** {url} or {error}. The address works until it is released, or that process ends. */
    fun open(uri: String): JSONObject = runCatching { call("open", JSONObject().put("uri", uri)) }.getOrElse { JSONObject().put("error", "failed") }
    fun subtitles(uri: String, url: String): List<SidecarSubtitles.Track> {
        val tracks = call("subtitles", JSONObject().put("uri", uri).put("url", url)).optJSONArray("tracks") ?: return emptyList()
        return (0 until tracks.length()).map(tracks::getJSONObject).map { SidecarSubtitles.Track(it.getString("location"), it.getString("title"), it.optString("language")) }
    }
    fun release(urls: List<String>) { if (urls.isNotEmpty()) runCatching { call("release", JSONObject().put("urls", JSONArray(urls))) } }
    /** {path} of a copy the caller deletes, or {error}. Lasts as long as the book takes to arrive. */
    fun book(uri: String): JSONObject = runCatching { call("book", JSONObject().put("uri", uri)) }.getOrElse { JSONObject().put("error", "failed") }
    fun stopBook() { runCatching { call("book_stop", JSONObject()) } }
    /** For a media server's own record of what was watched. */
    fun watched(state: JSONObject) { runCatching { call("watched", state) } }
    fun cover(request: JSONObject): Bitmap? {
        val answer = call("cover", request)
        val bytes = answer.optString("bytes").takeIf { it.isNotEmpty() }?.let { java.util.Base64.getDecoder().decode(it) }
        val path = answer.optString("path")
        if (bytes == null) return if (path.isEmpty()) null else BitmapFactory.decodeFile(path)
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, size)
        var sample = 1
        while (size.outWidth / sample > 1024) sample *= 2
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
    }
    @Synchronized fun close() { closed = true; client?.close(); client = null }
}
