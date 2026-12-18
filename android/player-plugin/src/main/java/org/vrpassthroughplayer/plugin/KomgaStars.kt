package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.security.MessageDigest

/** Compare the last successful local snapshot with current local and remote membership.
 * Explicit local changes win. Unchanged stars follow remote removals, including after offline use. */
internal object KomgaStars {
    private const val PREFIX = "thru3d.favorites.v1."
    data class Changes(val patch: JSONObject, val fetch: List<String>, val removed: List<String>)

    private fun digest(id: String) = MessageDigest.getInstance("SHA-256").digest(id.toByteArray())
        .joinToString("") { "%02x".format(it) }

    private fun validate(id: String): String {
        mediaRequire(id.startsWith("s-") || id.startsWith("b-"))
        KomgaUri.id(id.drop(2))
        return id
    }

    fun merge(request: JSONObject, settings: JSONObject): Changes {
        val ids = request.getJSONArray("local")
        val snapshot = request.getJSONArray("known")
        val local = (0 until ids.length()).map { validate(ids.getString(it)) }.toSet()
        val known = (0 until snapshot.length()).map { snapshot.getString(it) }.toSet()
        val remote = mutableMapOf<String,Boolean>()
        for (key in settings.keys()) {
            if (!key.startsWith(PREFIX)) continue
            val value = JSONObject(settings.getJSONObject(key).getString("value"))
            val id = validate(value.getString("id"))
            mediaRequire(key == PREFIX + digest(id), "Invalid server response")
            remote[id] = value.getBoolean("on")
        }
        val patch = JSONObject()
        val fetch = mutableListOf<String>()
        val removed = mutableListOf<String>()
        for (id in local + remote.keys) {
            val hash = digest(id)
            val now = id in local
            val was = hash in known
            val other = remote[id]
            if ((now != was && now != other) || (now && other == null)) {
                val value = JSONObject().put("id",id).put("on",now)
                patch.put(PREFIX + hash,JSONObject().put("value",value.toString()))
            } else if (now == was && other != null && other != now) {
                if (other) fetch += id else removed += id
            }
        }
        return Changes(patch,fetch,removed)
    }
}
