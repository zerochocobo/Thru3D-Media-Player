package org.vrpassthroughplayer.plugin

import android.content.ContentResolver
import android.net.Uri
import android.provider.MediaStore
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Hands a finished clip to the system gallery without being held by it. The gallery answers only after it has looked
 * through the whole new file, and nothing bounds that: a clip that was complete stayed at 99 % until the player was
 * restarted (user report, 2027-01-01). The clip is saved as soon as its row says so, whether the answer came or not.
 */
internal object ClipPublication {
    private val workers = Executors.newCachedThreadPool { Thread(it, "ClipPublication").apply { isDaemon = true } }

    /** [update] makes the clip public and returns false when refused; [visible] asks whether it is public by now.
     * False also when neither answered within [limitMs]. */
    fun await(update: () -> Boolean, visible: () -> Boolean, graceMs: Long = 3_000, limitMs: Long = 60_000): Boolean {
        val deadline = System.nanoTime() + limitMs * 1_000_000
        val asked = workers.submit(Callable(update))
        answer(asked, graceMs)?.let { return it }
        while (System.nanoTime() < deadline) {
            val seen = workers.submit(Callable { runCatching(visible).getOrDefault(false) })
            if (answer(seen, minOf(graceMs, (deadline - System.nanoTime()) / 1_000_000)) == true) return true
            answer(asked, minOf(graceMs, (deadline - System.nanoTime()) / 1_000_000))?.let { return it }
        }
        return false
    }

    fun isPublic(resolver: ContentResolver, row: Uri): Boolean =
        resolver.query(row, arrayOf(MediaStore.MediaColumns.IS_PENDING), null, null, null)?.use { it.moveToFirst() && it.getInt(0) == 0 } ?: false

    /** Takes an unfinished clip away again; false when the gallery refused or did not answer. */
    fun discard(resolver: ContentResolver, row: Uri): Boolean =
        runCatching { await({ resolver.delete(row, null, null); true }, { false }, limitMs = 5_000) }.getOrDefault(false)

    /** For what comes after the outcome is known, such as closing a network source: it must not delay the outcome. */
    fun later(work: () -> Unit) { workers.execute { runCatching(work) } }

    private fun answer(task: Future<Boolean>, waitMs: Long): Boolean? =
        try { task.get(waitMs.coerceAtLeast(1), TimeUnit.MILLISECONDS) }
        catch (_: TimeoutException) { null }
        catch (failure: ExecutionException) { throw failure.cause ?: failure }
}
