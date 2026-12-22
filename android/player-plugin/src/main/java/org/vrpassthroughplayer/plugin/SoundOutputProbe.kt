package org.vrpassthroughplayer.plugin

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.SystemClock
import org.json.JSONObject

/**
 * Diagnostics only: does the headset take any sound right now? Plays a second of silence on a stream of its own
 * and reports how many frames the system consumed. On a Quest 3 whose sound output has stopped the
 * count stops within the first buffers; about 48000 means the output works and the film's own stream was at fault.
 */
internal object SoundOutputProbe {
    private const val RATE = 48000

    /** Blocks for about 1.2 s: call on a thread of its own. */
    fun run(): JSONObject {
        val result = JSONObject().put("uptime_s", SystemClock.elapsedRealtime() / 1000).put("awake_s", SystemClock.uptimeMillis() / 1000)
        var track: AudioTrack? = null
        try {
            val format = AudioFormat.Builder().setSampleRate(RATE).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
            val silence = ByteArray(RATE / 50 * 4) // 20 ms
            val bytes = maxOf(AudioTrack.getMinBufferSize(RATE, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT), silence.size * 4)
            val output = AudioTrack.Builder()
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
                .setAudioFormat(format).setBufferSizeInBytes(bytes).setTransferMode(AudioTrack.MODE_STREAM).build().also { track = it }
            output.play()
            val started = SystemClock.elapsedRealtime()
            var written = 0L
            var early = -1
            while (true) {
                val passed = SystemClock.elapsedRealtime() - started
                if (early < 0 && passed >= 400) early = output.playbackHeadPosition
                if (passed >= 1200) break
                // Never blocks: an output that takes nothing must not hold this thread.
                val count = output.write(silence, 0, silence.size, AudioTrack.WRITE_NON_BLOCKING)
                if (count > 0) written += count / 4
                if (count < silence.size) Thread.sleep(10)
            }
            result.put("frames_400ms", early).put("frames_1200ms", output.playbackHeadPosition).put("frames_written", written)
                .put("play_state", output.playState)
        } catch (failure: Throwable) { result.put("error", failure.javaClass.simpleName) }
        finally { runCatching { track?.release() } }
        return result
    }
}
