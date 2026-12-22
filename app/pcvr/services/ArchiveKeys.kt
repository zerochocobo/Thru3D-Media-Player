package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject

/** The archive child only sees the password selected for the current book.
 * Persistence is performed by the parent in a single DPAPI-protected file. */
internal class ArchiveKeys {
    private var links = JSONArray()
    private val unlocks = ArchiveUnlocks({ links }, { links = it })

    fun dispatch(packet: JSONObject): JSONObject {
        val operation = packet.getString("action")
        val value = packet.optString("value")
        val saved = JSONObject(packet.getString("saved"))
        links = saved.getJSONArray("links")
        val original = saved.getJSONArray("passwords")
        val uri = packet.optString("uri")
        if (operation == "lookup") {
            val keys = (0 until original.length()).map { original.getString(it) }.toSet()
            return JSONObject().put("password", unlocks.password(uri, keys))
        }
        if (operation == "verified") {
            require(uri.isNotEmpty() && value.isNotEmpty() && value.length <= 512)
            val persist = packet.getBoolean("persist")
            if (!persist) {
                unlocks.verified(uri, value, false)
                return JSONObject().put("accepted", true)
            }
            val updated = archiveBookUpdate(original, unlocks, "add", value)
            unlocks.verified(uri, value, true)
            return JSONObject().put("saved", updated.put("links", links).toString())
        }
        val result = archiveBookUpdate(original, unlocks, operation, value)
        if (operation == "list") return result
        val text = JSONObject().put("passwords", result.getJSONArray("passwords")).put("links", links).toString()
        return result.put("saved", text)
    }
}
