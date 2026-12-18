package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** A picker token pins the server revision or the actual cloud mount, not just a display name. */
internal class CopyEndpoint(val id: String, val title: String, val provider: String, val revision: String,
    val directShare: Boolean = false, val access: Hidden115Sessions.Access? = null) {
    val smb get() = provider == "smb"
    fun validFor(sessions: Hidden115Sessions): Boolean =
        access?.locking != true && sessions.current(id, revision) == access
}

// Destination rows belong to the short-lived picker, never to the media library.
internal class CopyFolderPage(val entries: JSONArray, val nextOffset: Int)

internal class CopyInput(val file: File, val size: Long, val modified: Long) {
    fun unchanged() = MediaDeletePolicy.regular(file) && file.length() == size && file.lastModified() == modified
}

internal class LocalFileCopy(
    private val smb: () -> SmbLibrary,
    private val startCloud: () -> Unit,
    private val input: (JSONObject) -> CopyInput,
    private val enabled: () -> Boolean,
    private val emit: (Int, String) -> Unit
) {
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "LocalFileCopy") }
    private val targets = HashMap<String, CopyEndpoint>()
    private var active: Pair<Int, CloudCancellation>? = null

    @Synchronized fun cancel(id: Int = 0) {
        active?.takeIf { id == 0 || id == it.first }?.second?.cancel()
    }

    fun close() { cancel(); worker.shutdownNow() }

    @Synchronized fun request(id: Int, json: String): Int {
        if (!enabled() || worker.isShutdown || active?.second?.cancelled == false) return -1
        val stop = CloudCancellation("browse", id)
        active = id to stop
        worker.execute {
            fun send(result: JSONObject) = emit(id, result.put("source", "file_copy").toString())
            val result = JSONObject().put("state", "error").put("error", "Could not open destination")
            try {
                stop.checkActive()
                val request = JSONObject(json)
                if (request.getString("op") == "targets") {
                    targets.clear()
                    val rows = JSONArray()
                    fun add(target: CopyEndpoint) {
                        val token = UUID.randomUUID().toString()
                        targets[token] = target
                        rows.put(JSONObject().put("target", token).put("title", target.title).put("provider", target.provider))
                    }
                    // One unavailable credential store must not hide the other one.
                    val shares = runCatching { smb().copyTargets() }
                    val accounts = runCatching { startCloud(); CloudLibrary.copyTargets(localPicker = true) }
                    shares.getOrNull()?.forEach(::add)
                    accounts.getOrNull()?.forEach(::add)
                    if (rows.length() == 0 && (shares.isFailure || accounts.isFailure)) error("store unavailable")
                    result.put("entries", rows).put("state", "ready")
                } else {
                    val dest = targets.getValue(request.getString("target"))
                    val path = request.getString("path")
                    require(validPath(path, dest.smb))
                    val folder = request.optString("folder")
                    when (request.getString("op")) {
                        "folders" -> {
                            val offset = request.optInt("offset")
                            require(offset >= 0)
                            val entries: JSONArray
                            if (dest.smb) {
                                entries = JSONArray()
                                val items = smb().copyFolders(dest, path)
                                for (i in 0 until items.length()) {
                                    val item = items.getJSONObject(i)
                                    if (item.optBoolean("container")) entries.put(JSONObject().put("title", item.getString("title"))
                                        .put("path", "/" + item.getString("id")))
                                }
                            } else {
                                val page = CloudLibrary.copyFolders(dest, path, folder, offset, stop)
                                entries = page.entries
                                result.put("next", page.nextOffset)
                            }
                            result.put("entries", entries).put("can_copy", !dest.smb || dest.directShare || path != "/")
                                .put("state", "ready")
                        }
                        "mkdir" -> {
                            result.put("error", "Could not create folder. Check destination")
                            val name = request.getString("name")
                            if (!validFolderName(name, dest.smb)) {
                                result.put("error", "Invalid folder name")
                            } else {
                                stop.checkActive()
                                check(enabled())
                                val (outcome, child) = if (dest.smb) smb().createCopyFolder(dest, path, name, stop) to ""
                                    else CloudLibrary.createCopyFolder(dest, path, folder, name, stop)
                                if (outcome == "created" && (dest.smb || child.isNotEmpty())) {
                                    result.put("state", "ready").put("entry", JSONObject().put("title", name)
                                        .put("path", path.trimEnd('/') + "/" + name).put("folder", child))
                                } else if (outcome == "exists") result.put("error", "Name already in use")
                            }
                        }
                        "copy" -> {
                            result.put("error", "Copy failed")
                            val files = request.getJSONArray("files")
                            require(files.length() > 0)
                            for (i in 0 until files.length()) {
                                stop.checkActive()
                                check(enabled())
                                val source = input(files.getJSONObject(i))
                                var last = -1
                                fun progress(percent: Int) {
                                    if (percent <= last || stop.cancelled) return
                                    last = percent
                                    send(JSONObject().put("state", "copying").put("done", i).put("percent", percent))
                                }
                                progress(0)
                                val outcome = if (dest.smb) smb().copyFile(dest, path, source, stop, ::progress)
                                    else CloudLibrary.copyFile(dest, path, folder, source, stop, ::progress)
                                if (outcome != "copied") {
                                    result.put("error", message(outcome))
                                    break
                                }
                                result.put("done", i + 1)
                                if (i + 1 == files.length()) result.put("state", "ready")
                            }
                        }
                        else -> error("unknown operation")
                    }
                }
            } catch (e: Exception) {
                if (e is SmbFileCopy.Unconfirmed) result.put("error", message("check"))
                else if (SmbClientPolicy.needsCredentials(e)) result.put("error", "Access denied")
            } finally {
                if (stop.cancelled && result.optString("state") != "ready") result.put("error", "Copy stopped. Check destination")
                if (result.optString("state") == "ready") result.remove("error")
                synchronized(this) { if (active?.first == id) active = null }
                send(result)
            }
        }
        return id
    }

    companion object {
        val providers = setOf(CloudDrive.OPEN115, CloudDrive.CLIENT115, CloudDrive.BAIDU, CloudDrive.ALIYUN, CloudDrive.OPEN123,
            CloudDrive.ONEDRIVE, CloudDrive.WEBDAV)

        fun validFolderName(name: String, smb: Boolean) = CloudPaths.validName(name) && !name.startsWith('.') &&
            name == name.trim() && name.toByteArray().size <= 255 && validPath("/" + name, smb)

        fun validPath(path: String, smb: Boolean): Boolean = path == "/" || path.startsWith("/") &&
            path.drop(1).split('/').all { name -> CloudPaths.validName(name) && name.none(Char::isISOControl) &&
                (!smb || (name.none { it in ":*?\"<>|" } && name == name.trimEnd(' ', '.'))) }

        fun message(outcome: String) = when (outcome) {
            "exists" -> "A file with that name already exists"
            "changed" -> "File changed; refresh the folder"
            "folder" -> "Could not open destination"
            "check" -> "Copy result uncertain. Check destination"
            else -> "Copy failed"
        }
    }
}
