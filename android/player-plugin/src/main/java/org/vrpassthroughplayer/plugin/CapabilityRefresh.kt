package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** Only the infrequent, passive refresh. Never retain a Godot object, Activity or live playback state. */
internal class CapabilityRefresh(
    private val failed: (String) -> Unit,
    private val io: ThreadPoolExecutor = ThreadPoolExecutor(1, 1, 45, TimeUnit.SECONDS,
        ArrayBlockingQueue<Runnable>(1), { job -> Thread(job, "CapabilityRefresh") }).apply { allowCoreThreadTimeOut(true) },
) {
    private var generation = 0L

    // 1 accepted, 0 request synchronous fallback, -1 storage disabled.
    @Synchronized fun schedule(directory: File, json: String): Int {
        if (!PlaybackPrivacy.diagnostics || io.isShutdown) return -1
        val ticket = ++generation
        return try {
            io.execute { save(ticket, directory, json) }
            1
        } catch (_: RejectedExecutionException) {
            0 // The caller can still write the current snapshot synchronously.
        }
    }

    // A clear, privacy change or newer synchronous snapshot must win. The owner
    // waits only for file replacement already under way, never for JSON parsing.
    @Synchronized fun discard() {
        generation++
        io.queue.clear()
    }

    @Synchronized fun close() {
        generation++
        io.shutdownNow()
    }

    private fun save(ticket: Long, directory: File, json: String) {
        try {
            JSONObject(json)
            val bytes = json.toByteArray(Charsets.UTF_8)
            synchronized(this) {
                if (ticket != generation || !PlaybackPrivacy.diagnostics) return
                if (!directory.isDirectory && !directory.mkdirs()) throw IOException()
                // Keep the other reader up to date even if one target is unwritable.
                for (name in listOf("capabilities_latest.json", "capabilities.json")) {
                    try {
                        replace(directory, name, bytes)
                    } catch (error: Exception) {
                        failed("$name ${error.javaClass.simpleName}")
                    }
                }
            }
        } catch (error: Exception) {
            failed(error.javaClass.simpleName)
        }
    }

    private fun replace(directory: File, name: String, bytes: ByteArray) {
        val temp = File.createTempFile("capability-refresh-", ".tmp", directory)
        try {
            temp.writeBytes(bytes)
            Files.move(temp.toPath(), File(directory, name).toPath(),
                StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        } finally {
            if (temp.exists()) temp.delete()
        }
    }
}
