package org.vrpassthroughplayer.plugin

import android.os.SystemClock
import android.util.Log

/** Only allocated in the dedicated comparison APK. Each stream belongs to one worker thread. */
internal class RvmAbTrace(private val name: String) {
    private val times = LongArray(32)
    private val values = LongArray(32)
    private val mixed = BooleanArray(32)
    private var count = 0

    fun sample(microseconds: Long, isMixed: Boolean = false) {
        times[count] = SystemClock.elapsedRealtimeNanos() / 1000
        values[count] = microseconds
        mixed[count] = isMixed
        if (++count == times.size) {
            val line = buildString {
                append(name)
                for (i in times.indices) {
                    append(' ').append(times[i]).append('/').append(values[i]).append('/').append(if (mixed[i]) 1 else 0)
                }
            }
            Log.i("Thru3D-RVM-AB", line)
            count = 0
        }
    }
}
