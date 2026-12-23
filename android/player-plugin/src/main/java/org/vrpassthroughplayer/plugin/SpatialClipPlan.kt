package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.roundToInt

/** The parts of a spatial recording that need no camera, GL context or encoder. */
internal object SpatialClipPlan {
    data class Size(val w: Int, val h: Int) {
        val area get() = w.toLong()*h
    }

    /** At most three choices, largest first: the full picture, about 1280 square, about 720p. */
    fun sizes(available: Collection<Size>, maxArea: Long = 2048L*2048): List<Size> {
        val usable = available.distinct().filter {
            it.w in 640..2048 && it.h in 480..2048 && it.w%2 == 0 && it.h%2 == 0 && it.area <= maxArea
        }
        val picked = mutableListOf(usable.maxByOrNull { it.area } ?: return emptyList())
        for (target in longArrayOf(1280L*1280,1280L*720)) {
            val below = usable.filter { it.area*10 <= picked.last().area*7 }
            // Prefer the listed size nearest to the target, then the wider picture.
            picked.add(below.minWithOrNull(compareBy({ abs(it.area-target) },{ -it.w })) ?: break)
        }
        return picked
    }

    /** Only rates the camera itself holds. A rate it cannot give would be repeated frames. */
    fun rates(ranges: Collection<Pair<Int,Int>>, minFrameNs: Long): List<Int> {
        val fastest = if (minFrameNs > 0) ((1_000_000_000L+minFrameNs/2)/minFrameNs).toInt() else Int.MAX_VALUE
        val tops = ranges.map { it.second }.filter { it in 1..fastest }.toSet()
        val usual = listOf(24,30,60).filter { it in tops }
        return usual.ifEmpty { listOfNotNull(tops.maxOrNull()) }
    }

    /** A fixed range keeps exposure from slowing the clip down in the dark. */
    fun range(ranges: Collection<Pair<Int,Int>>, fps: Int) =
        ranges.filter { it.second == fps }.maxByOrNull { it.first }

    /** Head-worn footage moves all the time, so allow more than a tripod shot would need. */
    fun bitrate(w: Int, h: Int, fps: Int, hevc: Boolean): Int {
        val seconds = 30+(fps-30)*.6
        return (w.toDouble()*h*seconds*(if (hevc) .16 else .24)).roundToInt().coerceIn(8_000_000,80_000_000)
    }

    fun name(date: String) = "Thru3D-${date}_Flat_FullSBS.mp4"
    fun ours(name: String) = name.startsWith("Thru3D-") && name.endsWith("_Flat_FullSBS.mp4")

    /** Two free-running cameras. A pair is two pictures at most half a frame apart. */
    class Pairs(fps: Int, private val stereo: Boolean = true) {
        private val slack = 500_000_000L/fps.coerceIn(1,240)
        private val times = LongArray(2) { -1L }
        var dropped = 0
            private set
        /** This eye's picture still waits for its partner. Leave its next one queued. */
        fun waiting(eye: Int) = stereo && times[eye] >= 0
        /** Returns the pair's exposure time once both eyes are in, otherwise null. */
        fun add(eye: Int, timeNs: Long): Long? {
            if (!stereo) return timeNs
            if (times[eye] >= 0) dropped++
            times[eye] = timeNs
            val (left,right) = times
            if (left < 0 || right < 0) return null
            if (abs(left-right) > slack) {
                // The older picture has no partner any more.
                times[if (left < right) 0 else 1] = -1
                dropped++
                return null
            }
            times.fill(-1)
            return left
        }
    }

    /** Camera2 reports UNKNOWN on Quest: the stamp may count from boot or skip sleep.
     * Returns what to add for System.nanoTime(). Decide once, or the clip would jump. */
    fun clockOffset(stamp: Long, monotonic: Long, boot: Long): Long {
        val fromBoot = boot-stamp
        val fromMonotonic = monotonic-stamp
        val recent = 0L..1_000_000_000L
        return when {
            fromMonotonic in recent && (fromBoot !in recent || fromMonotonic <= fromBoot) -> 0L
            fromBoot in recent -> monotonic-boot
            else -> monotonic-stamp
        }
    }

    /** Encoders and MP4 need strictly rising stamps. Keeps a source faster than asked for to its rate. */
    class Pacer(fps: Int) {
        private val step = 1_000_000_000L/fps.coerceIn(1,240)
        private var origin = -1L
        private var last = -1L
        private var due = 0L
        val startNs get() = origin
        val lastUs get() = last/1000
        fun next(timeNs: Long): Long? {
            if (origin < 0) {
                origin = timeNs
                last = 0
                due = step
                return 0
            }
            val at = timeNs-origin
            if (at <= last || at < due-step*2/5) return null
            // Stay on the grid while the source keeps up, restart it after a gap.
            due = if (at > due+step) at+step else due+step
            last = at
            return at
        }
    }

    /** Sample counts give even stamps. The audio clock only corrects drift and lost buffers. */
    class SoundClock(private val rate: Int) {
        private var next = Long.MIN_VALUE
        fun stamp(estimateNs: Long, frames: Int): Long {
            val length = frames*1_000_000_000L/rate
            val gap = estimateNs-next
            val start = when {
                next == Long.MIN_VALUE || gap > 60_000_000L -> estimateNs
                else -> next+(gap/64).coerceIn(-length/8,length/8)
            }
            next = start+length
            return start
        }
    }

    /** Same rays as ToolboxPixels.photo, written as one matrix for the GPU.
     *
     * Takes (x right, y up, 1) with both in 0..1 over one output eye to
     * homogeneous texture coordinates of the camera picture, also right and up. */
    fun warp(cfg: JSONObject): FloatArray {
        val w = cfg.getInt("w").toDouble()
        val h = cfg.getInt("h").toDouble()
        val f = cfg.getDouble("f")
        val spanX = cfg.getInt("width")/f
        val spanY = cfg.getInt("height")/f
        val fx = cfg.getDouble("fx")
        val fy = cfg.getDouble("fy")
        val cx = cfg.getDouble("cx")
        val cy = cfg.getDouble("cy")
        val r = DoubleArray(9) { cfg.getJSONArray("r").getDouble(it) }
        require(w > 1 && h > 1 && f > 0 && f.isFinite() && fx > 0 && fy > 0 && r.all { it.isFinite() })
        // Column k of the ray is (spanX,0,0), (0,spanY,0) and (-spanX/2,-spanY/2,-1).
        fun row(i: Int) = doubleArrayOf(r[i]*spanX,r[i+1]*spanY,-r[i]*spanX/2-r[i+1]*spanY/2-r[i+2])
        val a = row(0)
        val b = row(3)
        val c = row(6).also { for (k in 0..2) it[k] = -it[k] }
        val out = FloatArray(9)
        for (k in 0..2) {
            out[k*3] = (((cx+.5)*c[k]+fx*a[k])/w).toFloat()
            out[k*3+1] = (c[k]-((cy+.5)*c[k]-fy*b[k])/h).toFloat()
            out[k*3+2] = c[k].toFloat()
        }
        return out
    }

    /** Space Pro hands over rectified eyes already. */
    val PLAIN = floatArrayOf(1f,0f,0f, 0f,1f,0f, 0f,0f,1f)

    fun list(values: List<Size>) = JSONArray().apply { for (s in values) put(JSONArray().put(s.w).put(s.h)) }

    interface Sink {
        fun add(format: Any): Int
        fun start()
        fun write(track: Int, data: ByteBuffer, info: Sample)
    }
    data class Sample(val timeUs: Long, val key: Boolean)

    /** MediaMuxer accepts no sample before every track is known, and no two threads at once.
     * Track 0 is the picture. */
    class Tracks(private val sink: Sink, private var expected: Int) {
        private class Early(val kind: Int, val data: ByteBuffer, val info: Sample)
        private val ids = IntArray(2) { -1 }
        private val early = ArrayDeque<Early>()
        private val last = LongArray(2) { -1L }
        private var started = false
        var bytes = 0L
            private set
        @Synchronized fun format(kind: Int, format: Any) {
            check(!started && ids[kind] < 0)
            ids[kind] = sink.add(format)
            begin()
        }
        /** A track that never produced anything must not hold back the others. */
        @Synchronized fun skip(kind: Int) {
            if (started || ids[kind] >= 0) return
            expected--
            if (ids.any { it >= 0 }) begin()
        }
        private fun begin() {
            if (ids.count { it >= 0 } < expected) return
            sink.start()
            started = true
            while (early.isNotEmpty()) early.removeFirst().let { put(it.kind,it.data,it.info) }
        }
        @Synchronized fun write(kind: Int, data: ByteBuffer, info: Sample) {
            // Seconds of pictures and still no sound: go on without it.
            if (kind == 0 && early.size >= PATIENCE) skip(1)
            if (started) return put(kind,data,info)
            check(early.size < 2*PATIENCE)
            val copy = ByteBuffer.allocateDirect(data.remaining())
            copy.put(data)
            copy.flip()
            early.add(Early(kind,copy,info))
        }
        private fun put(kind: Int, data: ByteBuffer, info: Sample) {
            if (info.timeUs <= last[kind]) return
            last[kind] = info.timeUs
            bytes += data.remaining()
            sink.write(ids[kind],data,info)
        }
        @get:Synchronized val writing get() = started
        private companion object { const val PATIENCE = 300 }
    }
}
