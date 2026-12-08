package org.vrpassthroughplayer.plugin

/** How long a 2D->3D frame may wait for its own near map, from the measured time a map takes.
 * A fast headset (Quest 3: 26-30 ms) waits at most [BASE_MS]. One that takes longer waits up to twice its
 * usual time, at most [MAX_MS]: a PICO 4 takes 60-75 ms a map, so a single 80 ms rule turned the wait on and
 * off around its own average and 14-66% of the pictures showed the depth of up to 7 frames earlier.
 * Maps that take about [MAX_MS] or longer would only delay the picture: those headsets do not wait.
 * [fixedMs]: the Debug override, one limit for every headset (0: never wait); negative: none. */
internal class DepthHold(private val fixedMs: Long = -1L) {
    val enabled: Boolean get() = fixedMs != 0L

    fun limitMs(latencyMs: Double): Long =
        if (fixedMs >= 0) fixedMs else (latencyMs * 2).toLong().coerceIn(BASE_MS, MAX_MS)

    fun holds(latencyMs: Double): Boolean = enabled && latencyMs < (if (fixedMs >= 0) fixedMs else MAX_MS) * 0.9

    companion object {
        const val BASE_MS = 80L
        const val MAX_MS = 160L
    }
}
