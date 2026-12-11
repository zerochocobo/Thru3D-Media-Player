package org.vrpassthroughplayer.plugin

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.util.Log
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Voices in a co-watch room. The microphone is read in call mode (the system's echo canceller and
 * noise suppressor on), changed here if the speaker chose a voice, and coded as Opus, so what
 * leaves the headset is only the changed voice. Packets come back from Godot per person, are
 * decoded, and handed to Godot as 32-bit float mono PCM at 48 kHz for the avatar's spatial player.
 */
internal class CoWatchVoice(private val context: () -> Context?) {
    companion object {
        const val RATE = 16000
        const val FRAME = 320
        const val OUT_RATE = 48000
        private const val KEEP_PACKETS = 50
        private const val KEEP_PCM = OUT_RATE * 4 / 2
        private const val TAG = "CoWatchVoice"
        const val STYLES = 5
    }

    @Volatile private var running = false
    @Volatile var muted = false
    @Volatile var style = 0
    /** Debug: a sung tone instead of the microphone, for unworn headsets. */
    @Volatile var tone = false
    @Volatile private var level = 0f
    @Volatile private var sent = 0L
    @Volatile private var problem = ""
    @Volatile private var echo = false
    private var thread: Thread? = null
    private val outgoing = ConcurrentLinkedQueue<ByteArray>()
    private val peers = ConcurrentHashMap<Long, PeerDecoder>()

    /** "ok", "permission", "no_codec" or "error". */
    @Synchronized fun start(): String {
        if (running) return "ok"
        val app = context() ?: return "error"
        if (app.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return "permission"
        problem = ""
        running = true
        val worker = Thread({ capture() }, "co-watch-voice")
        thread = worker
        worker.start()
        return "ok"
    }

    @Synchronized fun stop() {
        running = false
        thread?.join(500)
        thread = null
        outgoing.clear()
        level = 0f
        for (peer in peers.values) peer.close()
        peers.clear()
    }

    /** Packets coded since the last call, each as a 2-byte little-endian length then its bytes. */
    fun take(): ByteArray {
        val out = ByteArrayOutputStream()
        while (true) {
            val packet = outgoing.poll() ?: break
            out.write(packet.size and 0xFF)
            out.write((packet.size shr 8) and 0xFF)
            out.write(packet)
        }
        return out.toByteArray()
    }

    fun put(peer: Long, packet: ByteArray) {
        if (packet.isEmpty() || packet.size > 1500) return
        val decoder = peers.getOrPut(peer) { PeerDecoder() }
        decoder.feed(packet)
    }

    fun pcm(peer: Long): ByteArray = peers[peer]?.drain() ?: ByteArray(0)

    fun drop(peer: Long) {
        peers.remove(peer)?.close()
    }

    fun status(): String = JSONObject()
        .put("running", running).put("muted", muted).put("style", style).put("tone", tone)
        .put("level", level.toDouble()).put("sent", sent).put("problem", problem).put("echo", echo)
        .put("peers", JSONObject().apply { for ((id, peer) in peers) put(id.toString(), peer.report()) })
        .toString()

    private fun capture() {
        var record: AudioRecord? = null
        var encoder: MediaCodec? = null
        var canceller: AcousticEchoCanceler? = null
        var suppressor: NoiseSuppressor? = null
        try {
            val minimum = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            record = AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, RATE, AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT, max(minimum, FRAME * 2 * 8))
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                problem = "record"
                return
            }
            if (AcousticEchoCanceler.isAvailable()) {
                canceller = AcousticEchoCanceler.create(record.audioSessionId)?.also { it.enabled = true }
                echo = canceller?.enabled == true
            }
            if (NoiseSuppressor.isAvailable()) suppressor = NoiseSuppressor.create(record.audioSessionId)?.also { it.enabled = true }
            encoder = try {
                MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
            } catch (error: Exception) {
                problem = "no_codec"
                return
            }
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, RATE, 1)
            format.setInteger(MediaFormat.KEY_BIT_RATE, 24000)
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, FRAME * 2 * 4)
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()
            record.startRecording()
            val samples = ShortArray(FRAME)
            val changer = VoiceChanger()
            val info = MediaCodec.BufferInfo()
            var clock = 0L
            var phase = 0.0
            var frameCount = 0L
            while (running) {
                var got = 0
                while (got < FRAME && running) {
                    val read = record.read(samples, got, FRAME - got)
                    if (read <= 0) break
                    got += read
                }
                if (!running) break
                if (got < FRAME) {
                    problem = "read"
                    Thread.sleep(5)
                    continue
                }
                if (tone) phase = sing(samples, phase, frameCount)
                frameCount++
                changer.apply(samples, style)
                var sum = 0.0
                for (sample in samples) sum += sample.toDouble() * sample
                level = (sqrt(sum / FRAME) / 32768.0).toFloat()
                if (muted) continue
                val input = encoder.dequeueInputBuffer(10000)
                if (input >= 0) {
                    val buffer = encoder.getInputBuffer(input)!!
                    buffer.clear()
                    buffer.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().put(samples)
                    encoder.queueInputBuffer(input, 0, FRAME * 2, clock, 0)
                    clock += 1_000_000L * FRAME / RATE
                }
                while (true) {
                    val output = encoder.dequeueOutputBuffer(info, 0)
                    if (output < 0) break
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 && info.size > 0) {
                        val buffer = encoder.getOutputBuffer(output)!!
                        buffer.position(info.offset)
                        val packet = ByteArray(info.size)
                        buffer.get(packet)
                        outgoing.add(packet)
                        sent++
                        while (outgoing.size > KEEP_PACKETS) outgoing.poll()
                    }
                    encoder.releaseOutputBuffer(output, false)
                }
            }
        } catch (error: Exception) {
            problem = "error"
            Log.w(TAG, "capture stopped: ${error.javaClass.simpleName}")
        } finally {
            try { record?.stop() } catch (_: Exception) {}
            record?.release()
            canceller?.release()
            suppressor?.release()
            try { encoder?.stop() } catch (_: Exception) {}
            encoder?.release()
            running = false
            level = 0f
        }
    }

    /** A voice-like tone gliding between two notes, with syllable-like swells. */
    private fun sing(samples: ShortArray, start: Double, frame: Long): Double {
        var phase = start
        val note = 180.0 + 60.0 * sin(frame * 0.05)
        val swell = 0.5 + 0.5 * sin(frame * 0.4)
        for (i in samples.indices) {
            phase += 2.0 * PI * note / RATE
            val value = sin(phase) + 0.5 * sin(2 * phase) + 0.25 * sin(3 * phase)
            samples[i] = (value * 6000.0 * swell).toInt().coerceIn(-32768, 32767).toShort()
        }
        return phase % (2.0 * PI)
    }

    private class PeerDecoder {
        private val codec: MediaCodec? = try {
            MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS).also { decoder ->
                val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, OUT_RATE, 1)
                val head = ByteBuffer.allocate(19).order(ByteOrder.LITTLE_ENDIAN)
                head.put("OpusHead".toByteArray()).put(1).put(1).putShort(0).putInt(RATE).putShort(0).put(0)
                head.flip()
                format.setByteBuffer("csd-0", head)
                format.setByteBuffer("csd-1", ByteBuffer.allocate(8).order(ByteOrder.nativeOrder()).putLong(0).flip() as ByteBuffer)
                format.setByteBuffer("csd-2", ByteBuffer.allocate(8).order(ByteOrder.nativeOrder()).putLong(80_000_000L).flip() as ByteBuffer)
                decoder.configure(format, null, null, 0)
                decoder.start()
            }
        } catch (error: Exception) {
            Log.w(TAG, "decoder: ${error.javaClass.simpleName}")
            null
        }
        private val pcm = ByteArrayOutputStream()
        private val info = MediaCodec.BufferInfo()
        private var clock = 0L
        private var rate = OUT_RATE
        private var channels = 1
        private var received = 0L
        private var decoded = 0L
        private var dropped = 0L
        @Volatile private var level = 0f

        @Synchronized fun feed(packet: ByteArray) {
            val decoder = codec ?: return
            received++
            try {
                val input = decoder.dequeueInputBuffer(5000)
                if (input >= 0) {
                    decoder.getInputBuffer(input)!!.apply { clear(); put(packet) }
                    decoder.queueInputBuffer(input, 0, packet.size, clock, 0)
                    clock += 20_000L
                } else {
                    dropped++
                }
                while (true) {
                    val output = decoder.dequeueOutputBuffer(info, 0)
                    if (output == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val format = decoder.outputFormat
                        rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        continue
                    }
                    if (output < 0) break
                    if (info.size > 0) {
                        val buffer = decoder.getOutputBuffer(output)!!
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        keep(buffer.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer())
                    }
                    decoder.releaseOutputBuffer(output, false)
                }
            } catch (error: Exception) {
                dropped++
            }
        }

        /** Mono at OUT_RATE, whatever the decoder gave. */
        private fun keep(shorts: java.nio.ShortBuffer) {
            val frames = shorts.remaining() / channels
            val mono = ShortArray(frames)
            for (i in 0 until frames) {
                var sum = 0
                for (c in 0 until channels) sum += shorts.get(i * channels + c)
                mono[i] = (sum / channels).toShort()
            }
            val out = if (rate == OUT_RATE) mono else ShortArray((frames.toLong() * OUT_RATE / rate).toInt()) { j ->
                val at = j.toDouble() * rate / OUT_RATE
                val k = at.toInt().coerceAtMost(frames - 1)
                val next = min(k + 1, frames - 1)
                val t = at - k
                (mono[k] * (1 - t) + mono[next] * t).toInt().toShort()
            }
            var sum = 0.0
            val floats = ByteBuffer.allocate(out.size * 4).order(ByteOrder.LITTLE_ENDIAN)
            for (i in out.indices) {
                val value = out[i].toInt()
                sum += value.toDouble() * value
                floats.putFloat(value / 32768f)
            }
            val bytes = floats.array()
            level = if (out.isEmpty()) 0f else (sqrt(sum / out.size) / 32768.0).toFloat()
            decoded += out.size
            pcm.write(bytes)
            if (pcm.size() > KEEP_PCM * 2) {
                // Godot stopped taking: keep only the newest half second.
                val all = pcm.toByteArray()
                pcm.reset()
                pcm.write(all, all.size - KEEP_PCM, KEEP_PCM)
            }
        }

        @Synchronized fun drain(): ByteArray {
            val out = pcm.toByteArray()
            pcm.reset()
            return out
        }

        fun report(): JSONObject = JSONObject().put("received", received).put("decoded", decoded)
            .put("dropped", dropped).put("level", level.toDouble()).put("rate", rate).put("ok", codec != null)

        @Synchronized fun close() {
            try { codec?.stop() } catch (_: Exception) {}
            codec?.release()
        }
    }
}

/**
 * The voice changer, at 16 kHz on 20 ms frames, before coding: what is sent is only what comes out.
 *  0 own voice; 1 deeper and 2 brighter move pitch and timbre together; 3 robot keeps the shape
 *  of the mouth but sings it on one note; 4 whisper keeps the shape on breath alone. 3 and 4 drop
 *  the voice's own pitch, so nobody can turn them back into it.
 */
internal class VoiceChanger {
    private val ring = FloatArray(4096)
    private var write = 0
    private var delay = 0.0
    private val window = 720
    private val history = FloatArray(CoWatchVoice.FRAME * 2)
    private val memory = FloatArray(ORDER)
    private var emphasis = 0f
    private var deemphasis = 0f
    private var pulse = 0
    private var noise = 12345
    companion object { const val ORDER = 16 }

    fun apply(samples: ShortArray, style: Int) {
        when (style) {
            1 -> shift(samples, 0.8)
            2 -> shift(samples, 1.25)
            3, 4 -> vocode(samples, style == 3)
            else -> {}
        }
    }

    /** Two read heads sweeping a delay line at the new rate, each faded out where it jumps. */
    private fun shift(samples: ShortArray, ratio: Double) {
        val size = ring.size
        for (i in samples.indices) {
            ring[write] = samples[i].toFloat()
            delay += 1.0 - ratio
            if (delay < 0) delay += window
            if (delay >= window) delay -= window
            val other = (delay + window / 2.0) % window
            val value = tap(write - delay - 1) * fade(delay) + tap(write - other - 1) * fade(other)
            write = (write + 1) % size
            samples[i] = value.toInt().coerceIn(-32768, 32767).toShort()
        }
    }

    private fun fade(lag: Double): Double = 1.0 - abs(2.0 * lag / window - 1.0)

    private fun tap(at: Double): Double {
        val size = ring.size
        var position = at % size
        if (position < 0) position += size
        val k = position.toInt()
        val t = position - k
        return ring[k] * (1 - t) + ring[(k + 1) % size] * t
    }

    private fun vocode(samples: ShortArray, robot: Boolean) {
        val n = samples.size
        System.arraycopy(history, n, history, 0, history.size - n)
        for (i in 0 until n) {
            val x = samples[i].toFloat()
            history[history.size - n + i] = x - 0.9f * emphasis
            emphasis = x
        }
        val windowed = DoubleArray(history.size) { i -> history[i] * (0.5 - 0.5 * cos(2 * PI * i / (history.size - 1))) }
        val r = DoubleArray(ORDER + 1)
        for (lag in 0..ORDER) {
            var sum = 0.0
            for (i in lag until windowed.size) sum += windowed[i] * windowed[i - lag]
            r[lag] = sum
        }
        r[0] = r[0] * 1.0001 + 1e-3
        val a = levinson(r)
        // The current frame's residual power sets how loud the new voice is.
        var energy = 0.0
        val start = history.size - n
        for (i in start until history.size) {
            var e = history[i].toDouble()
            for (k in 1..ORDER) if (i - k >= 0) e += a[k] * history[i - k]
            energy += e * e
        }
        val gain = sqrt(energy / n)
        val period = CoWatchVoice.RATE / 120
        for (i in 0 until n) {
            val excitation = if (robot) {
                pulse = (pulse + 1) % period
                if (pulse == 0) sqrt(period.toDouble()) else 0.0
            } else {
                noise = noise * 1103515245 + 12345
                ((noise ushr 16) and 0x7FFF) / 16384.0 - 1.0
            } * gain * (if (robot) 1.0 else 0.8)
            var y = excitation
            for (k in 1..ORDER) y -= a[k] * memory[k - 1]
            for (k in ORDER - 1 downTo 1) memory[k] = memory[k - 1]
            memory[0] = y.toFloat()
            val out = y + 0.9 * deemphasis
            deemphasis = out.toFloat()
            samples[i] = out.toInt().coerceIn(-32768, 32767).toShort()
        }
    }

    private fun levinson(r: DoubleArray): DoubleArray {
        val a = DoubleArray(ORDER + 1)
        a[0] = 1.0
        var error = r[0]
        for (i in 1..ORDER) {
            var acc = r[i]
            for (j in 1 until i) acc += a[j] * r[i - j]
            val k = -acc / error
            val previous = a.copyOf()
            for (j in 1 until i) a[j] = previous[j] + k * previous[i - j]
            a[i] = k
            error *= (1 - k * k)
            if (error <= 1e-9) break
        }
        return a
    }
}
