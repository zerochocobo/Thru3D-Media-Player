package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

// What the shared store and export code names from classes that also own Android storage and network I/O.
internal object SidecarSubtitles {
    data class Track(val location: String, val title: String, val language: String = "")
    /** SidecarDanmaku.kt notes the SUP and IDX files beside a film. The PC player finds its own (sidecars.gd). */
    @Suppress("UNUSED_PARAMETER")
    fun pictures(video: String, names: Collection<String>) = emptyList<String>()
}
/** The subtitle is ASCII-timed text: which code page wins does not change whether it is one. */
internal object SubtitleCharsetDetector {
    fun detect(@Suppress("UNUSED_PARAMETER") bytes: ByteArray) = emptyList<SubtitleEncoding.Guess>()
}
internal class CopyInput(val file: File, val size: Long, val modified: Long)
internal class CloudFailure(val reason: String = "", val httpStatus: Int = 0, val detail: String = "") : IOException(reason)
/** Goes to the headset's system log. The PC cloud helper reports its own failures. */
internal object CloudRequestTrail {
    fun record(@Suppress("UNUSED_PARAMETER") line: String) = Unit
}
internal class CloudCancellation {
    @Volatile private var cancelled = false
    private var action: (() -> Unit)? = null
    @Synchronized fun attachAction(value: () -> Unit) { action = value }
    @Synchronized fun detachAction() { action = null }
    fun cancel() {
        cancelled = true
        synchronized(this) { action.also { action = null } }?.invoke()
    }
    fun checkActive() { if (cancelled) throw CloudFailure() }
}

/** The headset runs these on one serial queue per film. The player asks for the answer and may cancel meanwhile. */
internal class WindowsSubtitles {
    private class Job(val id: Int, val export: CloudCancellation) {
        val started = System.nanoTime()
        lateinit var work: Future<JSONObject>
        @Volatile var active = true
        @Volatile var upload: File? = null
        val uploaded = java.util.concurrent.CompletableFuture<String>()
    }
    private val queue = Executors.newSingleThreadExecutor { Thread(it, "subtitles").apply { isDaemon = true } }
    private var root = ""
    private lateinit var store: DownloadedSubtitleStore
    private lateinit var client: SubtitleSearchClient
    private var job: Job? = null

    private fun open(path: String, relay: String) {
        if (path == root) return
        require(File(path).isAbsolute)
        root = path
        store = DownloadedSubtitleStore(File(path))
        client = SubtitleSearchClient(store, fixture(relay))
    }

    /** Fixed cases answer from this computer. Nothing but a loopback address can take the relay's place. */
    private fun fixture(relay: String): okhttp3.Call.Factory? {
        if (relay.isEmpty()) return null
        require(relay.matches(Regex("http://127\\.0\\.0\\.1:\\d{1,5}")))
        val http = okhttp3.OkHttpClient.Builder().build()
        return okhttp3.Call.Factory { request ->
            val path = java.net.URI(request.url.toString()).let { it.rawPath + (it.rawQuery?.let { q -> "?$q" } ?: "") }
            http.newCall(okhttp3.Request(okhttp3.HttpUrl(relay + path), request.body))
        }
    }

    private fun cancel() {
        val old = job ?: return
        old.active = false
        old.export.cancel()
        client.cancel()
        job = null
    }

    fun dispatch(q: JSONObject): JSONObject = when (q.getString("op")) {
        "subtitle_run" -> {
            cancel()
            open(q.getString("root"), q.optString("relay"))
            val next = Job(q.getInt("id"), CloudCancellation())
            val key = DownloadedSubtitleStore.videoKey(q.getString("uri"), "", q.optInt("playlist", -1))
            val input = q.getJSONObject("input")
            next.work = queue.submit<JSONObject> {
                if (!next.active) JSONObject().put("error", "cancelled")
                else if (input.getString("action") == "export")
                    SubtitleExport.run(store, key, input.getString("uri"), target(q, next), File(System.getProperty("java.io.tmpdir")), next.export)
                else client.run(key, input) { next.active }
            }
            job = next
            JSONObject()
        }
        "subtitle_poll" -> {
            val current = job
            val out = JSONObject()
            val file = current?.upload?.takeIf { current.id == q.getInt("id") }
            if (current == null || current.id != q.getInt("id")) out.put("result", JSONObject().put("error", "cancelled"))
            else if (file != null) {
                current.upload = null
                out.put("name", file.name).put("upload", java.util.Base64.getEncoder().encodeToString(file.readBytes()))
            }
            else try {
                val result = try { current.work.get(q.optLong("wait", 0).coerceIn(0, 500), TimeUnit.MILLISECONDS) }
                    catch (e: java.util.concurrent.ExecutionException) { JSONObject().put("error", "unavailable") }
                job = null
                out.put("result", result)
            } catch (_: TimeoutException) {
                // The headset gives a whole request 25 seconds, connecting included.
                if (System.nanoTime() - current.started > TimeUnit.SECONDS.toNanos(25)) client.cancel()
            }
            out
        }
        "subtitle_uploaded" -> JSONObject().also {
            job?.takeIf { it.id == q.getInt("id") }?.uploaded?.complete(q.getString("result"))
        }
        "subtitle_cancel" -> JSONObject().also { if (root.isNotEmpty()) cancel() }
        "subtitle_storage" -> {
            open(q.getString("root"), "")
            JSONObject().put("bytes", store.storage(q.optBoolean("clear")))
        }
        else -> error("Unknown subtitle request")
    }

    /** The player resolved the film and checked the file management switch. Only its own folder is written to. */
    private fun target(q: JSONObject, job: Job): SubtitleExport.Target? {
        val refused = q.optString("refused")
        if (refused.isNotEmpty()) return SubtitleExport.Target("film.mp4") { _, _ -> throw SubtitleExport.Failure(refused) }
        // The player owns the drives. It takes the file with its next question and tells what became of it.
        val drive = q.optString("drive")
        if (drive.isNotEmpty()) return SubtitleExport.Target(drive) { source, stop ->
            job.upload = source.file
            var result: String? = null
            while (result == null) {
                stop.checkActive()
                result = try { job.uploaded.get(100, TimeUnit.MILLISECONDS) } catch (_: TimeoutException) { null }
            }
            when (result) {
                "moved" -> throw SubtitleExport.Failure("export_changed")
                "large" -> throw SubtitleExport.Failure("export_large")
                else -> if (result.startsWith("export_")) throw SubtitleExport.Failure(result) else result
            }
        }
        val path = q.optString("video").ifEmpty { return null }
        val video = File(path)
        require(video.isAbsolute)
        return SubtitleExport.Target(video.name) { source, stop ->
            val size = q.optLong("size", -1)
            if (!Files.isRegularFile(video.toPath(), LinkOption.NOFOLLOW_LINKS) || (size > 0 && video.length() != size))
                throw SubtitleExport.Failure("export_changed")
            SubtitleExport.writeLocal(video.parentFile ?: throw SubtitleExport.Failure("export_source"), source, stop)
        }
    }

    fun close() {
        if (root.isNotEmpty()) cancel()
        queue.shutdownNow()
    }
}
