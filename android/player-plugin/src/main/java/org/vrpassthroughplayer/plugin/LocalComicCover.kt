package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.File

/** The front page of a CBZ or CBR in the local library. The cloud core opens it, as it does when the
 *  comic is read, but in a request of its own that never waits for a comic on screen. */
internal object LocalComicCover {
    private const val LIMIT = 24L * 1024 * 1024

    /** The page as it is in the comic, or null for one that has no cover: damaged, locked with a password,
     *  without pictures. Throws when it could not be asked, which says nothing about the comic. */
    fun page(comic: File, folder: File, request: (JSONObject) -> JSONObject): ByteArray? {
        folder.mkdirs()
        folder.listFiles()?.forEach { it.delete() } // Left by an app that was closed in between.
        val data = request(JSONObject().put("file", comic.path).put("cache", folder.path)).getJSONObject("data")
        if (data.optString("none").isNotEmpty()) return null
        val page = File(data.getString("path"))
        try {
            check(page.parentFile == folder && page.length() in 1..LIMIT)
            return page.readBytes()
        } finally { page.delete() }
    }
}
