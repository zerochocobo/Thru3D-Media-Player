package org.vrpassthroughplayer.plugin

import java.io.DataInputStream
import java.io.DataOutputStream
import java.nio.file.Files
import java.nio.file.Path
import java.security.MessageDigest
import org.json.JSONObject

// Length-framed local IPC only. No service, command-line PIN, path from a request,
// or extra copy of FavoritesVault's encryption, PIN policy and file format.
private const val LIMIT = 6 * 8 * 1024 * 1024 + 2048
private const val FAILED = """{"error":"Favorites unavailable"}"""

private class DesktopVault(private val file: Path) {
    private val vault = FavoritesVault()
    private val tasks = FavoritesVaultTasks(vault)
    private var version: ByteArray? = null
    private fun signature(): ByteArray? {
        if (!Files.exists(file)) return null
        require(Files.isRegularFile(file) && !Files.isSymbolicLink(file))
        require(Files.size(file) <= 8 * 1024 * 1024 + 128)
        return MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(file))
    }
    fun process(q: JSONObject): String {
        val operation = q.getString("operation")
        val path = file.toString()
        val payload = q.optString("payload")
        if (operation !in setOf("create", "open", "save")) return FAILED
        if (operation != "open") {
            require(signature().contentEquals(version))
            require(payload.toByteArray().size <= 8 * 1024 * 1024)
            JSONObject(payload)
            val tmp = file.resolveSibling("pcvr-favorites.vault.tmp")
            require(!Files.isSymbolicLink(tmp) && !Files.exists(tmp))
        }
        if (operation == "save") {
            if (version == null || !vault.save(path, payload)) return FAILED
            version = signature()
            return """{"ok":true}"""
        }
        val id = tasks.begin(operation, path, q.optString("password"), payload)
        if (id <= 0) return FAILED
        while (true) {
            val result = tasks.take(id)
            val parsed = JSONObject(result)
            if (!parsed.optBoolean("pending")) {
                if (parsed.optBoolean("ok")) version = signature()
                return result
            }
            Thread.sleep(3)
        }
    }
    fun close() {
        tasks.close()
        vault.lock()
    }
}

fun main() {
    val exe = Path.of(ProcessHandle.current().info().command().orElseThrow()).toRealPath()
    val dir = exe.parent
    val root = if (dir.fileName.toString().equals("runtime", true)) {
        require(Files.isRegularFile(dir.parent.resolve("Thru3D-PCVR.exe")))
        dir.parent.resolve("user_data")
    } else dir
    val store = DesktopVault(root.resolve("pcvr-favorites.vault"))
    val source = DataInputStream(System.`in`)
    val sink = DataOutputStream(System.out)
    try {
        while (true) {
            val size = Integer.reverseBytes(source.readInt())
            if (size !in 1..LIMIT) break
            val bytes = ByteArray(size)
            source.readFully(bytes)
            val reply = try {
                store.process(JSONObject(String(bytes, Charsets.UTF_8)))
            } catch (_: Exception) { FAILED } finally { bytes.fill(0) }
            val data = reply.toByteArray()
            sink.writeInt(Integer.reverseBytes(data.size))
            sink.write(data)
            sink.flush()
            data.fill(0)
        }
    } catch (_: java.io.IOException) {
        // Parent closed the pipe.
    } finally { store.close() }
}
