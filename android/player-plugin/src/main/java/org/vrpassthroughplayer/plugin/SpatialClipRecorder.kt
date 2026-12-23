package org.vrpassthroughplayer.plugin

import android.annotation.SuppressLint
import android.content.ContentValues
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTimestamp
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaRecorder
import android.net.Uri
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.MediaStore
import android.util.Log
import android.view.Surface
import java.nio.ByteBuffer
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.concurrent.thread

/** One clip, from the encoder's input surface to a finished gallery entry.
 *
 * [begin], [frame] and [finish] run on the GL thread. Draining, sound and saving have threads of
 * their own, so an accepted clip is completed even when the tool or the camera closes first. */
internal class SpatialClipRecorder(private val context: Context, private val gl: SpatialClipGl,
    private val warps: Array<FloatArray>, private val w: Int, private val h: Int, private val fps: Int,
    private val sound: Boolean, private val done: (Result) -> Unit) {
    data class Clip(val uri: String, val name: String, val thumbnail: ByteArray, val aspect: Double, val durationMs: Long)
    /** [problem] is empty, "sound" (saved without it), "limit" (saved, stopped by size or space) or "save". */
    data class Result(val clip: Clip?, val problem: String)

    private val pacer = SpatialClipPlan.Pacer(fps)
    private var codec: MediaCodec? = null
    private var surface: Surface? = null
    private var muxer: MediaMuxer? = null
    private var output: ParcelFileDescriptor? = null
    private var uri: Uri? = null
    private var name = ""
    private lateinit var tracks: SpatialClipPlan.Tracks
    private var drain: Thread? = null
    private var listen: Thread? = null
    private var microphone: Microphone? = null
    private var thumbnail = ByteArray(0)
    private var frames = 0
    private var hevc = true
    @Volatile private var origin = -1L
    @Volatile private var stopping = false
    @Volatile private var problem = ""
    @Volatile var elapsedMs = 0L
        private set
    /** The size or storage limit was reached, or an encoder failed: finish now. */
    @Volatile var full = false
        private set

    fun begin() {
        try {
            val encoder = openEncoder()
            val resolver = context.contentResolver
            name = SpatialClipPlan.name(SimpleDateFormat("yyyyMMdd-HHmmss",Locale.ROOT).format(Date()))
            val target = checkNotNull(resolver.insert(MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME,name)
                put(MediaStore.Video.Media.MIME_TYPE,"video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH,DIRECTORY)
                put(MediaStore.Video.Media.WIDTH,2*w)
                put(MediaStore.Video.Media.HEIGHT,h)
                put(MediaStore.Video.Media.IS_PENDING,1)
            }))
            uri = target
            val file = checkNotNull(resolver.openFileDescriptor(target,"rw"))
            output = file
            val writer = MediaMuxer(file.fileDescriptor,MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = writer
            val microphone = if (sound) openMicrophone() else null
            this.microphone = microphone
            if (sound && microphone == null) problem = "sound"
            tracks = SpatialClipPlan.Tracks(object : SpatialClipPlan.Sink {
                private val info = MediaCodec.BufferInfo()
                override fun add(format: Any) = writer.addTrack(format as MediaFormat)
                override fun start() = writer.start()
                override fun write(track: Int, data: ByteBuffer, info: SpatialClipPlan.Sample) {
                    this.info.set(data.position(),data.remaining(),info.timeUs,if (info.key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    writer.writeSampleData(track,data,this.info)
                }
            },if (microphone == null) 1 else 2)
            encoder.start()
            drain = thread(name="ClipVideo") {
                try { drainVideo(encoder) }
                catch (e: Throwable) {
                    Log.w(TAG,"Clip picture failed ${e.javaClass.simpleName} ${e.message?.take(120)}")
                    // What has been written up to here can still be a valid clip.
                    full = true
                }
            }
            if (microphone != null) listen = thread(name="ClipSound") {
                try { recordSound(microphone) }
                catch (e: Throwable) {
                    // The picture goes on. Sound recorded so far stays in the clip.
                    Log.w(TAG,"Clip sound failed ${e.javaClass.simpleName} ${e.message?.take(120)}")
                    if (!stopping) problem = "sound"
                } finally { runCatching { tracks.skip(SOUND) } }
            }
        } catch (e: Throwable) {
            Log.w(TAG,"Clip start failed ${e.javaClass.simpleName} ${e.message?.take(120)}")
            stopping = true
            problem = "save"
            finish()
            full = true // the session lets go of this clip and stops showing it as recording
        }
    }

    /** HEVC first. Each candidate is configured before it is trusted: capability lists are optimistic. */
    private fun openEncoder(): MediaCodec {
        for (mime in listOf(MediaFormat.MIMETYPE_VIDEO_HEVC,MediaFormat.MIMETYPE_VIDEO_AVC)) {
            for (info in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
                if (!info.isEncoder || !info.isHardwareAccelerated || info.isAlias || !info.supportedTypes.contains(mime)) continue
                val caps = info.getCapabilitiesForType(mime)
                val limits = caps.videoCapabilities ?: continue
                if (!caps.colorFormats.contains(MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface) ||
                    !limits.isSizeSupported(2*w,h)) continue
                val isHevc = mime == MediaFormat.MIMETYPE_VIDEO_HEVC
                val format = MediaFormat.createVideoFormat(mime,2*w,h).apply {
                    setInteger(MediaFormat.KEY_COLOR_FORMAT,MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                    setInteger(MediaFormat.KEY_BIT_RATE,limits.bitrateRange.clamp(SpatialClipPlan.bitrate(2*w,h,fps,isHevc)))
                    setInteger(MediaFormat.KEY_FRAME_RATE,fps)
                    setInteger(MediaFormat.KEY_I_FRAME_INTERVAL,1)
                    setInteger(MediaFormat.KEY_MAX_B_FRAMES,0)
                    setInteger(MediaFormat.KEY_PRIORITY,0)
                    setInteger(MediaFormat.KEY_OPERATING_RATE,fps)
                    setInteger(MediaFormat.KEY_COLOR_STANDARD,MediaFormat.COLOR_STANDARD_BT709)
                    setInteger(MediaFormat.KEY_COLOR_RANGE,MediaFormat.COLOR_RANGE_LIMITED)
                    setInteger(MediaFormat.KEY_COLOR_TRANSFER,MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
                }
                var candidate: MediaCodec? = null
                try {
                    candidate = MediaCodec.createByCodecName(info.name)
                    candidate.configure(format,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE)
                    val input = candidate.createInputSurface()
                    surface = input
                    gl.attach(input)
                    codec = candidate
                    hevc = isHevc
                    Log.i(TAG,"Clip encoder=${info.name} size=${2*w}x$h fps=$fps bitrate=${format.getInteger(MediaFormat.KEY_BIT_RATE)}")
                    return candidate
                } catch (e: Exception) {
                    Log.i(TAG,"Clip encoder rejected ${info.name} ${e.javaClass.simpleName}")
                    gl.detach()
                    surface?.release()
                    surface = null
                    runCatching { candidate?.release() }
                }
            }
        }
        error("encoder")
    }

    fun frame(timeNs: Long) {
        if (stopping || full) return
        val at = pacer.next(timeNs) ?: return
        if (frames == 0) {
            thumbnail = gl.thumbnail(warps,THUMB)
            origin = pacer.startNs
        }
        if (!gl.draw(warps,w,h,at)) {
            full = true
            return
        }
        elapsedMs = at/1_000_000
        if (++frames%fps == 0 && (tracks.bytes > MAX_BYTES || free() < MIN_FREE)) {
            problem = "limit"
            full = true
        }
    }

    private fun drainVideo(encoder: MediaCodec) {
        val info = MediaCodec.BufferInfo()
        var idle = 0
        while (true) {
            val index = encoder.dequeueOutputBuffer(info,20_000)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) tracks.format(VIDEO,encoder.outputFormat)
            else if (index >= 0) {
                idle = 0
                if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                    val data = checkNotNull(encoder.getOutputBuffer(index))
                    data.position(info.offset)
                    data.limit(info.offset+info.size)
                    tracks.write(VIDEO,data,SpatialClipPlan.Sample(info.presentationTimeUs,info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0))
                }
                encoder.releaseOutputBuffer(index,false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            } else if (stopping && ++idle > 150) error("video_end")
        }
    }

    private class Microphone(val record: AudioRecord, val rate: Int, val channels: Int)

    @SuppressLint("MissingPermission") // SpatialVideoSession only asks for sound once RECORD_AUDIO is granted
    private fun openMicrophone(): Microphone? {
        // CAMCORDER is tuned for the world in front of the wearer, not for a call.
        for (source in intArrayOf(MediaRecorder.AudioSource.CAMCORDER,MediaRecorder.AudioSource.MIC)) {
            for ((mask,channels) in listOf(AudioFormat.CHANNEL_IN_STEREO to 2,AudioFormat.CHANNEL_IN_MONO to 1)) {
                val least = AudioRecord.getMinBufferSize(RATE,mask,AudioFormat.ENCODING_PCM_16BIT)
                if (least <= 0) continue
                val record = runCatching {
                    AudioRecord(source,RATE,mask,AudioFormat.ENCODING_PCM_16BIT,maxOf(least,RATE*channels*2/4))
                }.getOrNull() ?: continue
                if (record.state == AudioRecord.STATE_INITIALIZED && runCatching { record.startRecording() }.isSuccess &&
                    record.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    Log.i(TAG,"Clip sound source=$source channels=$channels")
                    return Microphone(record,RATE,channels)
                }
                record.release()
            }
        }
        Log.w(TAG,"Clip sound unavailable")
        return null
    }

    private fun recordSound(mic: Microphone) {
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC,mic.rate,mic.channels).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE,MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE,if (mic.channels == 2) 192_000 else 128_000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE,CHUNK*2*mic.channels)
        }
        var encoder: MediaCodec? = null
        try {
            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            encoder.configure(format,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()
            val clock = SpatialClipPlan.SoundClock(mic.rate)
            val stamp = AudioTimestamp()
            val info = MediaCodec.BufferInfo()
            val pcm = ByteArray(CHUNK*2*mic.channels)
            var heard = 0L
            var ended = false
            while (true) {
                if (!ended) {
                    val got = mic.record.read(pcm,0,pcm.size)
                    check(got >= 0) { "microphone_$got" }
                    val samples = got/(2*mic.channels)
                    // The frame that was just read arrived in the past. Without a hardware stamp, assume just now.
                    val at = if (mic.record.getTimestamp(stamp,AudioTimestamp.TIMEBASE_MONOTONIC) == AudioRecord.SUCCESS)
                        stamp.nanoTime+(heard-stamp.framePosition)*1_000_000_000L/mic.rate
                        else System.nanoTime()-samples*1_000_000_000L/mic.rate
                    heard += samples
                    val begin = clock.stamp(at,samples)
                    val start = origin
                    val last = stopping && (start < 0 || begin-start >= pacer.lastUs*1000)
                    // Sound from before the first picture has nothing to belong to.
                    if (last || (start >= 0 && begin >= start && samples > 0)) {
                        val index = encoder.dequeueInputBuffer(if (last) 500_000 else 50_000)
                        if (index >= 0) {
                            if (last) {
                                encoder.queueInputBuffer(index,0,0,maxOf(0,(begin-start)/1000),MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                ended = true
                            } else {
                                val input = checkNotNull(encoder.getInputBuffer(index))
                                input.clear()
                                input.put(pcm,0,samples*2*mic.channels)
                                encoder.queueInputBuffer(index,0,samples*2*mic.channels,(begin-start)/1000,0)
                            }
                        } else check(!last) { "sound_end" }
                    }
                }
                while (true) {
                    val index = encoder.dequeueOutputBuffer(info,if (ended) 500_000 else 0)
                    if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) tracks.format(SOUND,encoder.outputFormat)
                    else if (index >= 0) {
                        if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                            val data = checkNotNull(encoder.getOutputBuffer(index))
                            data.position(info.offset)
                            data.limit(info.offset+info.size)
                            tracks.write(SOUND,data,SpatialClipPlan.Sample(info.presentationTimeUs,true))
                        }
                        encoder.releaseOutputBuffer(index,false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                    } else if (index == MediaCodec.INFO_TRY_AGAIN_LATER) {
                        check(!ended) { "sound_end" }
                        break
                    }
                }
            }
        } finally {
            runCatching { mic.record.stop() }
            mic.record.release()
            runCatching { encoder?.stop() }
            runCatching { encoder?.release() }
        }
    }

    /** GL thread. Ends the picture at once, everything slower happens on the saving thread. */
    fun finish() {
        if (saving) return
        saving = true
        stopping = true
        gl.detach()
        val encoder = codec
        if (drain != null) runCatching { encoder?.signalEndOfInputStream() }
        thread(name="ClipSave") { done(save(encoder)) }
    }
    private var saving = false

    private fun save(encoder: MediaCodec?): Result {
        val started = System.nanoTime()
        drain?.join(6000)
        listen?.join(4000)
        if (listen?.isAlive == true) {
            // A microphone that never answers may cost the sound, not the clip.
            runCatching { microphone?.record?.stop() }
            listen?.join(1000)
        }
        val complete = drain?.isAlive != true && listen?.isAlive != true
        runCatching { encoder?.stop() }
        runCatching { encoder?.release() }
        surface?.release()
        val resolver = context.contentResolver
        val target = uri
        val saved = complete && frames > 1 && target != null && runCatching {
            check(tracks.writing)
            checkNotNull(muxer).stop()
        }.onFailure { Log.w(TAG,"Clip finish failed ${it.javaClass.simpleName} ${it.message?.take(120)}") }.isSuccess
        runCatching { muxer?.release() }
        runCatching { output?.close() }
        val published = saved && runCatching {
            resolver.update(checkNotNull(target),ContentValues().apply {
                put(MediaStore.Video.Media.IS_PENDING,0)
            },null,null) == 1
        }.getOrDefault(false)
        if (!published) target?.let { runCatching { resolver.delete(it,null,null) } }
        Log.i(TAG,"Clip saved=$published hevc=$hevc frames=$frames duration_ms=$elapsedMs sound=${listen != null} problem=$problem save_ms=${(System.nanoTime()-started)/1_000_000}")
        if (!published) return Result(null,"save")
        return Result(Clip(target.toString(),name,thumbnail,w.toDouble()/h,elapsedMs),problem)
    }

    companion object {
        const val THUMB = 128
        const val DIRECTORY = "Movies/Thru3D"
        const val MIN_FREE = 400_000_000L
        // MediaMuxer writes 32-bit chunk offsets on older systems.
        private const val MAX_BYTES = 3_900_000_000L
        private const val RATE = 48_000
        private const val CHUNK = 1024
        private const val VIDEO = 0
        private const val SOUND = 1
        private const val TAG = "Thru3DCamera"
        fun free() = runCatching { StatFs(Environment.getExternalStorageDirectory().path).availableBytes }.getOrDefault(Long.MAX_VALUE)
    }
}
