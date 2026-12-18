package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.net.URI
import java.util.UUID

/** Only the native 115 browser can assert that the file and its entire chain
 * are visible. Keep the short-lived stream separate from the history URI. */
internal class Unlocked115Video(val access: Hidden115Sessions.Access, data: JSONObject) {
    val name = data.getString("name")
    val size = data.getLong("size")
    val stream = data.getString("stream")
    private val remote = data.optString("public_path")
    val uri: String
    private val expires = System.nanoTime() + 30_000_000_000L

    init {
        require(!access.locking && size > 0 && URI(stream).run {
            scheme == "http" && host == "127.0.0.1" && rawUserInfo == null
        })
        uri = if (remote.isEmpty()) {
            require(Regex("Private[.][a-z0-9]{2,5}").matches(name))
            CloudPaths.uri("/hidden115-" + UUID.randomUUID() + "/" + name)
        } else {
            require(remote.startsWith('/') && remote.drop(1).split('/').all(CloudPaths::validName) &&
                remote.substringAfterLast('/') == name)
            CloudPaths.uri("/" + access.account + remote)
        }
    }

    fun selection() = JSONObject().put("uri", uri).apply {
        if (remote.isNotEmpty()) put("title", name)
    }

    fun usable(sessions: Hidden115Sessions) = System.nanoTime() < expires &&
        sessions.current(access.account, access.mount) == access

    companion object {
        fun replay(access: Hidden115Sessions.Access, remote: String, call: (JSONObject) -> JSONObject): Unlocked115Video {
            require(!access.locking && remote.startsWith('/') && remote != "/")
            val data = call(JSONObject().put("mount", access.mount).put("owner", access.owner)
                .put("action", "replay").put("id", remote))
            require(data.getString("public_path") == remote)
            return Unlocked115Video(access, data)
        }
    }
}
