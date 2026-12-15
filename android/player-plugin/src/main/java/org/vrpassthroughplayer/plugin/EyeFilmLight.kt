package org.vrpassthroughplayer.plugin

import java.nio.ByteBuffer

/** One 16x9 RGBA sample at a time per session, under its lock. Only draw() touches GL.
 * A zero-length response is pending. A one-byte response asks the caller to fall back. */
internal class EyeFilmLight(
    private val stage: (Long, Long, Boolean) -> Unit = RenderBridgeNative::stageFilmLight,
    private val poll: (Long, ByteBuffer?) -> Boolean = RenderBridgeNative::readFilmLight
) {
    companion object {
        val FAILED = byteArrayOf(0)
        private val PENDING = ByteArray(0)
    }

    private val pixels = ByteBuffer.allocateDirect(16 * 9 * 4)
    private var sequence = 0
    private var started = 0L
    private var staged = false
    private var result = FAILED
    val pending get() = result === PENDING

    /** A previous scene can still have one frame in flight. Only this refusal is retryable. */
    fun request(now: Long = System.nanoTime()): Int {
        if (pending) return -1
        if (sequence == Int.MAX_VALUE) return 0
        started = now
        pixels.clear()
        result = PENDING
        return ++sequence
    }

    fun draw(renderer: Long, token: Long, warped: Boolean, now: Long = System.nanoTime()) {
        if (!pending) return
        try {
            check(now - started < 250_000_000L)
            if (!staged) {
                check(token > 0)
                stage(renderer, token, warped)
                staged = true
            } else if (poll(renderer, pixels)) {
                staged = false
                pixels.rewind()
                result = ByteArray(pixels.capacity()).also { pixels.get(it) }
            }
        } catch (_: Throwable) {
            // A failed lighting probe must never become a playback failure.
            runCatching { poll(renderer, null) }
            staged = false
            result = FAILED
        }
    }

    fun take(request: Int): ByteArray {
        if (request != sequence || request <= 0) return FAILED
        return result.also { if (!pending) result = FAILED }
    }
}
