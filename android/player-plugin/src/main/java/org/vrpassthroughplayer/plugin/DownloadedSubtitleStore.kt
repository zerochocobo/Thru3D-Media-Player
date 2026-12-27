package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

/** Private, content-addressed files. Only explicit associations allow playback on a given video. */
internal class DownloadedSubtitleStore(private val directory: File) {
    companion object {
        const val PREFIX = "substore://local/"
        private val name = Regex("[0-9a-f]{64}\\.(srt|ass|ssa|vtt)")
        fun filename(uri: String): String? =
            uri.takeIf { it.startsWith(PREFIX) }?.removePrefix(PREFIX)?.takeIf(name::matches)

        fun digest(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString("") { "%02x".format(it) }
        fun videoKey(uri: String, usb: String, playlist: Int): String {
            require(uri.substringBefore("://") in setOf("file", "smb", "cloud", "medialib", "content", "usb", "dlna", "externalvideo"))
            val key = if (uri.startsWith("usb://") && usb.startsWith("usb://stable/")) usb else uri
            return digest((if (playlist >= 0) "$key\u0000$playlist" else key).toByteArray())
        }

        private val cue = Regex("""(?m)^[ \t]*((?:\d{1,3}:)?[0-5]\d:[0-5]\d[.,]\d{1,3})[ \t]+-->[ \t]+((?:\d{1,3}:)?[0-5]\d:[0-5]\d[.,]\d{1,3})""")
        private val dialogue = Regex("""(?im)^Dialogue:[^,\r\n]*,\s*(\d{1,3}:[0-5]\d:[0-5]\d\.\d{1,3}),\s*(\d{1,3}:[0-5]\d:[0-5]\d\.\d{1,3}),""")
        private fun seconds(value: String) = value.replace(',', '.').split(':').fold(0.0) { sum, n -> sum * 60 + n.toDouble() }
        fun validate(bytes: ByteArray, format: String, language: String) {
            val text = SubtitleEncoding.decode(bytes, language = language, detect = SubtitleCharsetDetector::detect)
                .bytes.toString(Charsets.UTF_8).trimStart()
            val pattern = when (format) {
                "ass", "ssa" -> { require(text.startsWith("[Script Info]", true) || text.startsWith("[Events]", true)); dialogue }
                "vtt" -> { require(text.startsWith("WEBVTT")); cue }
                "srt" -> { require(text.firstOrNull()?.isDigit() == true); cue }
                else -> error("Unknown format")
            }
            require(pattern.findAll(text).any { seconds(it.groupValues[2]) > seconds(it.groupValues[1]) })
        }
    }

    private val index = File(directory, "index.json")
    private var data: JSONObject? = null
    private fun files(row: JSONObject): File {
        val id = requireNotNull(filename(row.getString("uri")))
        return File(directory, id)
    }
    private fun rows(db: JSONObject) = db.keys().asSequence().flatMap { video ->
        val list = db.getJSONObject(video).getJSONArray("files")
        (0 until list.length()).asSequence().map(list::getJSONObject)
    }
    private fun read(): JSONObject {
        data?.let { return it }
        if (!directory.isDirectory && !directory.mkdirs()) throw IOException()
        val db = if (index.exists()) JSONObject(index.readText()) else JSONObject()
        val known = rows(db).map { files(it).name }.toHashSet()
        directory.listFiles()?.forEach {
            if (it.name.endsWith(".part") || (name.matches(it.name) && it.name !in known)) it.delete()
        }
        for (key in db.keys()) {
            val items = db.getJSONObject(key).getJSONArray("files")
            for (i in items.length() - 1 downTo 0)
                if (!files(items.getJSONObject(i)).isFile) items.remove(i)
        }
        data = db
        return db
    }

    private fun write(file: File, bytes: ByteArray) {
        val tmp = File(directory, file.name + ".part")
        try {
            tmp.outputStream().use { it.write(bytes); it.fd.sync() }
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } finally { tmp.delete() }
    }
    private fun edit(key: String, action: (JSONObject, JSONArray) -> Unit) {
        val db = read()
        val movie = db.optJSONObject(key) ?: JSONObject().put("files", JSONArray())
        try {
            action(movie, movie.getJSONArray("files"))
            db.put(key, movie)
            write(index, db.toString().toByteArray())
        } catch (e: Exception) {
            data = null // reload the last committed version
            throw e
        }
    }

    @Synchronized fun list(key: String): JSONObject {
        val movie = read().optJSONObject(key) ?: JSONObject().put("files", JSONArray())
        return JSONObject(movie.toString())
    }

    @Synchronized fun remember(key: String, choice: JSONObject) {
        edit(key) { movie, _ -> movie.put("choice", choice) }
    }

    /** Called only from the settings storage worker. Never part of ordinary cache eviction. */
    @Synchronized fun storage(clear: Boolean): Long {
        if (!directory.isDirectory) return 0
        if (clear) {
            write(index, "{}".toByteArray())
            data = JSONObject()
        }
        var bytes = 0L
        for (file in directory.listFiles().orEmpty()) {
            if (!name.matches(file.name)) continue
            if (!clear || !file.delete()) bytes += file.length()
        }
        return bytes
    }

    @Synchronized fun references() = rows(read()).map { it.getString("work") to it.getString("ref") }.toHashSet()

    @Synchronized fun find(work: String, ref: String): JSONObject? =
        rows(read()).firstOrNull { it.getString("work") == work && it.getString("ref") == ref && files(it).isFile }

    @Synchronized fun link(key: String, item: JSONObject, bytes: ByteArray?): String {
        read()
        val row = JSONObject(item.toString())
        if (bytes != null) {
            val format = row.getString("format")
            validate(bytes, format, row.getString("language"))
            row.put("uri", PREFIX + digest(bytes) + "." + format)
            val file = files(row)
            if (!file.exists()) write(file, bytes)
        } else require(files(row).isFile)
        val uri = row.getString("uri")
        edit(key) { _, items ->
            if ((0 until items.length()).none { items.getJSONObject(it).getString("uri") == uri })
                items.put(row)
        }
        return uri
    }

    @Synchronized fun open(key: String, uri: String): SidecarSubtitles.Track {
        val list = read().getJSONObject(key).getJSONArray("files")
        val row = (0 until list.length()).map(list::getJSONObject).first { it.getString("uri") == uri }
        val file = files(row)
        require(file.isFile)
        return SidecarSubtitles.Track(file.absolutePath, row.getString("label") + "." + row.getString("format"), row.getString("language"))
    }

    // Keep export records on the movie, never on a download row reused across movies.
    @Synchronized fun recordExport(key: String, uri: String, name: String) {
        open(key, uri)
        edit(key) { movie, _ ->
            val exports = movie.optJSONObject("exports") ?: JSONObject()
            movie.put("exports", exports.put(name, uri))
        }
    }

    @Synchronized fun exports(key: String): Map<String, String> {
        if (data == null && !index.isFile) return emptyMap()
        val movie = read().optJSONObject(key) ?: return emptyMap()
        val exports = movie.optJSONObject("exports") ?: return emptyMap()
        return exports.keys().asSequence().mapNotNull { name ->
            val uri = exports.optString(name)
            if (filename(uri)?.let { File(directory, it).isFile } == true) name to uri else null
        }.toMap()
    }

    @Synchronized fun remove(key: String, uri: String) {
        val file = File(directory, requireNotNull(filename(uri)))
        edit(key) { movie, items ->
            val at = (0 until items.length()).first { items.getJSONObject(it).getString("uri") == uri }
            items.remove(at)
            movie.optJSONObject("exports")?.let { records ->
                records.keys().asSequence().filter { records.optString(it) == uri }.toList().forEach { records.remove(it) }
            }
        }
        if (rows(read()).none { it.getString("uri") == uri }) file.delete()
    }
}
