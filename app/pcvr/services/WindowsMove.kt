package org.vrpassthroughplayer.plugin

import org.json.JSONObject

/** A single worker owns both ends for the duration of the transaction.
 * The player retains the trusted directory listing, Windows handles and SMB session. */
internal class WindowsMove(private val call: (JSONObject) -> JSONObject) : MediaFileMove.Store {
    companion object {
        // The caller supplies only a previously enumerated video or photo.
        private var offered = ""
        fun listed(name: String) = name == offered
    }

    private fun ask(action: String, path: String): JSONObject {
        val reply = call(JSONObject().put("store", action).put("path", path))
        check(reply.optBoolean("ok")) { MediaFileMove.FAILED }
        return reply
    }

    override fun directory(path: String, create: Boolean) {
        ask(if (create) "bin" else "directory",path)
    }
    override fun stamp(path: String): MediaFileMove.Stamp? {
        val row = ask("stat",path)
        if (row.optBoolean("missing")) return null
        return MediaFileMove.Stamp(row.getLong("size"),row.getLong("modified"),row.getString("key"))
    }
    override fun move(from: String, to: String, expected: MediaFileMove.Stamp) {
        ask("move",to)
    }
    override fun uri(path: String): String = ask("uri",path).getString("uri")

    fun execute(q: JSONObject): JSONObject {
        offered = q.getString("source").substringAfterLast('/')
        return try {
            MediaFileMove.run(this,q.getString("source"),q.getJSONObject("request")) { ask("authorize","") }
        } catch (e: Exception) {
            val message = e.message?.takeIf { it in setOf(MediaFileMove.CHANGED,MediaFileMove.EXISTS,MediaFileMove.UNKNOWN) }
            JSONObject().put("state","error").put("error",message ?: MediaFileMove.FAILED)
        } finally {
            offered = ""
        }
    }
}
