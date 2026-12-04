package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.File
import java.util.UUID

/** Resolution, frame rate and length of library files, as the cover reader found them while making
 *  their pictures (2026-12-04): the simple view's rows and the media-server pages show them. Files
 *  whose picture was made before this are not read again for it (the user's rule, 2026-12-04). An
 *  entry answers only while the file keeps the size and modified time it was read at. */
internal class LocalLibraryFacts(private val file: () -> File?) {
    private val entries = HashMap<String, JSONObject>()
    private var loaded = false
    private var dirty = false

    @Synchronized fun lookup(path: String, modified: Long, size: Long): JSONObject? {
        val entry = entry(path, modified, size) ?: return null
        return entry.takeIf { it.optInt("width") > 0 }
    }

    @Synchronized fun remember(path: String, modified: Long, size: Long, facts: JSONObject?) {
        load()
        val entry = JSONObject().put("m", modified).put("s", size)
        facts?.let { found -> found.keys().forEach { key -> entry.put(key, found.get(key)) } }
        entries[path] = entry
        dirty = true
    }

    /** Only the files the library still holds. */
    @Synchronized fun retain(paths: Set<String>) {
        load()
        if (entries.keys.retainAll(paths)) dirty = true
    }

    @Synchronized fun clear() {
        entries.clear(); loaded = true; dirty = false
        file()?.delete()
    }

    @Synchronized fun save() {
        if (!dirty) return
        val target = file() ?: return
        val all = JSONObject()
        entries.forEach { (path, entry) -> all.put(path, entry) }
        val temporary = File(target.parentFile, "${target.name}.${UUID.randomUUID()}.tmp")
        try {
            temporary.writeText(JSONObject().put("version", VERSION).put("files", all).toString())
            if (temporary.renameTo(target)) dirty = false
        } catch (_: Exception) {
        } finally { temporary.delete() }
    }

    private fun entry(path: String, modified: Long, size: Long): JSONObject? {
        load()
        val entry = entries[path] ?: return null
        return entry.takeIf { it.optLong("m") == modified && it.optLong("s") == size }
    }

    private fun load() {
        if (loaded) return
        loaded = true
        val stored = runCatching { JSONObject(file()?.takeIf { it.isFile }?.readText() ?: return) }.getOrNull() ?: return
        if (stored.optInt("version") != VERSION) return
        val files = stored.optJSONObject("files") ?: return
        files.keys().forEach { path -> files.optJSONObject(path)?.let { entries[path] = it } }
    }

    companion object {
        const val VERSION = 1

        /** What a row or page carries: width, height, and frame rate when there is one. */
        fun fields(facts: JSONObject?, into: JSONObject): JSONObject {
            if (facts == null) return into
            into.put("width", facts.optInt("width")).put("height", facts.optInt("height"))
            if (facts.optDouble("fps", 0.0) > 0) into.put("fps", facts.optDouble("fps"))
            if (facts.optString("hdr").isNotEmpty()) into.put("hdr", facts.optString("hdr"))
            return into
        }
    }
}
