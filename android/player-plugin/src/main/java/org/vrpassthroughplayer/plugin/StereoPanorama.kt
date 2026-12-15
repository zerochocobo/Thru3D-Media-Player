package org.vrpassthroughplayer.plugin

import kotlin.math.*

/** A pair of equirectangular panoramas. Each longitude prefers the view in
 * which the physical camera baseline is tangent to that longitude. Both eyes
 * must see a direction and always take their colours from the same exposure. */
internal class StereoPanorama(private val width: Int) {
    init { require(width in 48..4096 && width % 2 == 0) }

    private val height = width/2
    private val pixels = width*height
    private val eyeSize = 3*pixels
    private val lonX = FloatArray(width) { sin(((it+.5)/width-.5)*2*PI).toFloat() }
    private val lonZ = FloatArray(width) { -cos(((it+.5)/width-.5)*2*PI).toFloat() }
    private val yawDistance = FloatArray(width)
    private val ry = FloatArray(height) { sin((.5-(it+.5)/height)*PI).toFloat() }
    private val radius = FloatArray(height) { cos((.5-(it+.5)/height)*PI).toFloat() }
    private val strip = FloatArray(height)
    private val priority = FloatArray(height)
    init {
        for (y in 0 until height) {
            // Five-degree capture steps leave generous overlap. Widen towards
            // the poles as meridians meet, then favour a single overhead view.
            val latitude = abs((.5f-(y+.5f)/height)*180f)
            val polar = smooth((latitude-65f)/15f)
            strip[y] = (14f + 20f*smooth((latitude-12f)/48f) + 146f*polar)*width/360f
            priority[y] = .72f*(1f-polar)
        }
    }
    private val tileX = IntArray(width) { it*48/width }
    private val total = IntArray(48*24) { i ->
        // Exact cell sizes also for test images not divisible by 48.
        fun edge(n: Int) = (n*width+47)/48
        (edge(i%48+1)-edge(i%48))*(edge(i/48+1)-edge(i/48))
    }
    private val missing = total.copyOf()
    private var remaining = pixels
    private var quality = FloatArray(pixels)
    private var output = ByteArray(2*eyeSize)

    /** Rows outside a camera's diagonal field of view never need per-pixel
     * projection. This matters at the two poles where the strip becomes wide. */
    private class View(lens: ToolboxPixels.Lens) {
        val horizontal = sqrt(lens.r[6]*lens.r[6] + lens.r[8]*lens.r[8])
        val vertical = -lens.r[7]
        val minDepth: Float
        init {
            val x = max(lens.cx, lens.w-1-lens.cx)/lens.fx
            val y = max(lens.cy, lens.h-1-lens.cy)/lens.fy
            minDepth = 1f/sqrt(1f+x*x+y*y) - .001f
        }
        fun sees(radius: Float, y: Float) = radius*horizontal + y*vertical >= minDepth
    }

    private fun border(lens: ToolboxPixels.Lens): Float =
        min(min(lens.u, lens.w-1-lens.u)/lens.w, min(lens.v, lens.h-1-lens.v)/lens.h)

    private fun smooth(f: Float): Float {
        val x = f.coerceIn(0f,1f)
        return x*x*(3f-2f*x)
    }

    @Synchronized fun add(left: ToolboxPixels.Lens, right: ToolboxPixels.Lens, yaw: Float): ByteArray {
        require(yaw.isFinite() && output.isNotEmpty())
        if (remaining < pixels) PanoramaOverlap.align(left,right,width,output,quality)
        val a = View(left)
        val b = View(right)
        val turn = yaw/(2*PI) + .5
        val centre = ((turn-floor(turn))*width-.5).toFloat()
        for (x in 0 until width) {
            val d = abs(x-centre)
            yawDistance[x] = min(d,width-d)
        }
        for (y in 0 until height) {
            val up = ry[y]
            val scale = radius[y]
            if (!a.sees(scale,up) || !b.sees(scale,up)) continue
            val half = strip[y]
            val first = ceil(centre-half).toInt()
            val end = min(first+width, floor(centre+half).toInt()+1)
            val falloff = priority[y]/half
            val marginWeight = (1f-priority[y])*2f
            val row = y*width
            val tileRow = y*24/height*48
            for (column in first until end) {
                val x = when {
                    column < 0 -> column+width
                    column >= width -> column-width
                    else -> column
                }
                val i = row+x
                val old = quality[i]
                val offset = yawDistance[x]*falloff
                if (old > 1f-offset) continue
                val dx = lonX[x]*scale
                val dz = lonZ[x]*scale
                if (!left.project(dx,up,dz) || !right.project(dx,up,dz)) continue
                val margin = min(border(left), border(right))
                if (margin <= .025f) continue
                val score = priority[y]-offset + marginWeight*margin
                // A fresh pass through the same good central view replaces
                // the old pair outright, never superimposing moving objects.
                val retake = abs(score-old) < .00001f && score > .68f && yawDistance[x] <= width/120f
                if (score <= old && !retake) continue
                if (old == 0f) {
                    --missing[tileRow+tileX[x]]
                    remaining--
                }
                // The short feather only affects the seam between similar views.
                val blend = if (old == 0f || retake) 1f else min(1f, (score-old)*32f)
                left.sample(output,3*i,blend)
                right.sample(output,eyeSize+3*i,blend)
                quality[i] = score
            }
        }
        return ByteArray(missing.size) { ((missing[it]*255+total[it]-1)/total[it]).toByte() }
    }

    @Synchronized fun finish(fillCaps: Boolean): ByteArray {
        if (output.isEmpty()) return ByteArray(0)
        if (remaining != 0) {
            if (!fillCaps || !PanoramaCaps.complete(output,quality,width,0)) return ByteArray(0)
            // The first fill borrowed missing entries as distance scratch.
            for (i in quality.indices) if (quality[i] < 0f) quality[i] = 0f
            check(PanoramaCaps.complete(output,quality,width,eyeSize))
        }
        converge(0, 1)
        converge(height-1, -1)
        val result = output
        output = ByteArray(0)
        quality = FloatArray(0)
        return result
    }

    /** Longitude stereo becomes ill-defined at a pole. Keep low and middle
     * latitudes untouched. Ease the lower image into the upper one at steep
     * elevations and inside synthetic areas, avoiding disparity reversal. */
    private fun converge(pole: Int, step: Int) {
        val distance = IntArray(width)
        for (row in height/2-1 downTo 0) {
            val y = pole + row*step
            val degrees = 90f - (row+.5f)*180f/height
            val polar = smooth((degrees-52f)/18f)
            if (polar == 0f && remaining == 0) continue
            for (x in 0 until width) {
                val i = y*width+x
                val coverage = quality[i]
                val gap = if (coverage > 0f) 0 else distance[x]+1
                distance[x] = gap
                // Short enclosed gaps regain stereo as the real image resumes.
                val depth = if (coverage < 0f) min(gap,-coverage.toInt()) else gap
                val mix = max(polar, smooth(depth*360f/(width*12f)))
                if (mix == 0f) continue
                val offset = 3*i
                for (c in 0..2) {
                    val l = output[offset+c].toInt() and 255
                    val j = eyeSize+offset+c
                    val r = output[j].toInt() and 255
                    output[j] = (r+(l-r)*mix+.5f).toInt().toByte()
                }
            }
        }
    }
}
