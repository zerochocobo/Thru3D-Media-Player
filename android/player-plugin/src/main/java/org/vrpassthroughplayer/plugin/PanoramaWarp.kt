package org.vrpassthroughplayer.plugin

import kotlin.math.*

/** Residual parallax after pose and whole-frame registration. Fit overlapping
 * patches in panorama space so the same grid wraps at the back. */
internal class PanoramaWarp(private val width: Int) {
    private companion object {
        const val MAX_SHIFT = .06f // Fraction of the focal length, about 3.4 degrees.
    }

    // A 4096-wide panorama has alternating 85/86-pixel cells. Keep the last
    // sample inside the 48 x 24 grid and interpolate across the wrap seam.
    private val grid = IntArray(width) { it*48/width }
    private val fraction = FloatArray(width) { (it*48%width).toFloat()/width }
    private val horizontal = FloatArray(49*25)
    private val vertical = FloatArray(49*25)
    private val source = IntArray(49*33)
    private val target = IntArray(source.size)

    private val height = width/2
    private val spacing = max(1,width/240)
    private val samples = IntArray((width/spacing+1)*(height/spacing+1))
    private val histogram = IntArray(511)
    private val rowRadius = FloatArray(height) { cos((.5-(it+.5)/height)*PI).toFloat() }
    private val elevation = FloatArray(height) { sin((.5-(it+.5)/height)*PI).toFloat() }

    // Search along the measured displacement, including infinity (rotation
    // only). Every hypothesis must see the same samples. Otherwise a large
    // shift can "win" by simply moving mismatched objects out of view.
    fun alignPosition(lens: ToolboxPixels.Lens, rgb: ByteArray, quality: FloatArray,
                      lonX: FloatArray, lonZ: FloatArray, dx: Float, dy: Float, dz: Float) {
        val travel = sqrt(dx*dx+dy*dy+dz*dz)
        if (travel !in .008f..1.2f) return
        // Bound the projection to objects >= 80 cm away and <= 15 degrees
        // of parallax. Finer, depth-dependent residuals use the local warp.
        val maxInverse = min(1.25f,.26f/travel)
        fun setRange(inverse: Float) {
            lens.ox = dx*inverse
            lens.oy = dy*inverse
            lens.oz = dz*inverse
        }
        histogram.fill(0)
        fun difference(x: Float, y: Float, z: Float, k: Int): Int {
            if (!lens.project(x,y,z)) return 511
            val a = 3*(lens.v.roundToInt()*lens.w+lens.u.roundToInt())
            var sum = 0
            for (c in 0..2) sum += (rgb[3*k+c].toInt() and 255)-(lens.bytes[a+c].toInt() and 255)
            return sum/3
        }
        var count = 0
        for (row in spacing/2 until height step spacing) {
            val r = rowRadius[row]
            val up = elevation[row]
            for (col in (row*7%spacing) until width step spacing) {
                val k = row*width+col
                if (quality[k] <= 0f) continue
                val x = lonX[col]*r
                val z = lonZ[col]*r
                setRange(0f)
                val delta = difference(x,up,z,k)
                if (delta == 511) continue
                setRange(maxInverse)
                if (!lens.project(x,up,z)) continue
                histogram[255+delta]++
                samples[count++] = k
            }
        }
        setRange(0f)
        if (count < 100) return
        var light = -255
        var below = 0
        while (below+histogram[255+light] < (count+1)/2) {
            below += histogram[255+light]
            light++
        }
        if (abs(light)>45) return
        // A tilted pass may overlap only above/below the central strip used
        // by PanoramaOverlap. Seed exposure from the wider overlap only if
        // most of the samples agree. The strip still takes precedence.
        var support = 0
        for (delta in -8..8) support += histogram[255+light+delta]
        if (support*2 > count) lens.brightness = (.94f*light).roundToInt().coerceIn(-36,36)
        fun cost(inverse: Float): Float {
            setRange(inverse)
            var total = 0
            for (i in 0 until count) {
                val k = samples[i]
                val col = k%width
                val row = k/width
                val delta = difference(lonX[col]*rowRadius[row],elevation[row],lonZ[col]*rowRadius[row],k)
                total += min(65,abs(delta-light))
            }
            return total.toFloat()/count + travel*inverse*2f
        }
        val prior = cost(0f)
        var best = prior
        var inverse = 0f
        fun test(candidate: Float) {
            if (candidate <= 0f || candidate > maxInverse) return
            val loss = cost(candidate)
            if (loss < best) {
                best = loss
                inverse = candidate
            }
        }
        val step = maxInverse/24
        for (i in 1..24) test(i*step)
        for (i in 1..3) {
            val centre = inverse
            test(centre-step/(1 shl i))
            test(centre+step/(1 shl i))
        }
        setRange(if (best < prior*.94f && best < 32f) inverse else 0f)
    }

    // Keep both sides of a displaced outline from the same view. Sample the
    // actual corrected pixels, including the illumination adjustment. Expand
    // disagreements by two cells so the cut lands away from the edge.
    private val cols = if (width >= 3072 || width%192 == 0) 192 else 48
    private val cell = width/cols
    private fun edge(i: Int) = (i*width+cols-1)/cols
    private val retain = BooleanArray(cols*cols/2)

    fun protect(lens: ToolboxPixels.Lens, rgb: ByteArray, quality: FloatArray,
                lonX: FloatArray, lonZ: FloatArray) {
        retain.fill(false)
        for (row in 0 until cols/2) for (col in 0 until cols) {
            val x0 = edge(col)
            val y0 = edge(row)
            val centre = (y0+cell/2)*width+x0+cell/2
            if (quality[centre] < .35f) continue
            val r = rowRadius[y0+cell/2]
            if (!lens.project(lonX[x0]*r,elevation[y0+cell/2],lonZ[x0]*r)) continue
            var conflicts = 0
            val stride = max(1,cell/4)
            for (y in y0+stride/2 until edge(row+1) step stride) {
                val up = elevation[y]
                val radius = rowRadius[y]
                for (x in x0+stride/2 until edge(col+1) step stride) {
                    val k = y*width+x
                    if (quality[k] <= 0f || !lens.project(lonX[x]*radius,up,lonZ[x]*radius)) continue
                    apply(lens,x,y)
                    val u = (lens.u+lens.du).roundToInt().coerceIn(0,lens.w-1)
                    val v = (lens.v+lens.dv).roundToInt().coerceIn(0,lens.h-1)
                    val a = 3*(v*lens.w+u)
                    var error = 0
                    for (c in 0..2) {
                        error += abs((lens.bytes[a+c].toInt() and 255)+lens.brightness-(rgb[3*k+c].toInt() and 255))
                    }
                    if (error > 105) conflicts++
                }
            }
            if (conflicts < 8) continue
            for (j in max(0,row-2)..min(cols/2-1,row+2)) for (i in col-2..col+2) {
                retain[j*cols+(i+cols)%cols] = true
            }
        }
        // At the edge of a hole the old view may end halfway through an
        // object. Let a new complete view replace that partial observation.
        for (i in retain.indices) {
            if (!retain[i]) continue
            val col = i%cols
            val row = i/cols
            for (j in max(0,row-1)..min(cols/2-1,row+1)) {
                val y = edge(j)+cell/2
                for (k in col-1..col+1) {
                    val x = edge((k+cols)%cols)+cell/2
                    if (quality[y*width+x] == 0f) retain[i] = false
                }
            }
        }
    }

    fun keepPrevious(x: Int,y: Int) = retain[(y*cols/width)*cols+x*cols/width]

    fun fit(lens: ToolboxPixels.Lens, rgb: ByteArray, quality: FloatArray,
            lonX: FloatArray, lonZ: FloatArray) {
        horizontal.fill(0f)
        vertical.fill(0f)
        if (MAX_SHIFT*lens.fx >= lens.w/2 || MAX_SHIFT*lens.fy >= lens.h/2) return
        val marginX = ceil(MAX_SHIFT*lens.fx).toInt()+1
        val marginY = ceil(MAX_SHIFT*lens.fy).toInt()+1
        for (gy in 0..24) for (gx in 0 until 48) {
            val x0 = gx*width/48
            val y0 = min(gy*width/48,height-1)
            if (quality[y0*width+x0] == 0f) continue
            if (!lens.project(lonX[x0]*rowRadius[y0],elevation[y0],lonZ[x0]*rowRadius[y0])) continue
            var count = 0
            var wide = source.size
            var seam = 0
            for (j in -16..16) {
                val y = y0+j*width/(48*16)
                if (y !in 0 until height) continue
                val up = elevation[y]
                val radius = rowRadius[y]
                for (i in -24..24) {
                    val x = (x0+i*width/(48*16)+width)%width
                    val k = y*width+x
                    if (quality[k] == 0f || !lens.project(lonX[x]*radius,up,lonZ[x]*radius)) continue
                    val u = lens.u.roundToInt()
                    val v = lens.v.roundToInt()
                    if (u !in marginX until lens.w-marginX || v !in marginY until lens.h-marginY) continue
                    // Sphere changes views where their scores are nearly equal.
                    // Pack the seam at the front, extra context at the back.
                    val delta = abs(lens.score()-quality[k])
                    if (delta > .085f) continue
                    if (delta < .015f) seam++
                    val slot = if (delta <= .026f) count++ else --wide
                    source[slot] = 3*(v*lens.w+u)
                    target[slot] = 3*k
                }
            }
            if (count < 44 || seam < 12) continue
            val index = gy*49+gx
            val dy = match(lens,rgb,count,source.size,false,lens.du.roundToInt())
            vertical[index] = dy
            if (wide < source.size-30) {
                horizontal[index] = match(lens,rgb,count,wide,true,(lens.dv+dy).roundToInt())
            }
        }
        for (row in horizontal.indices step 49) {
            horizontal[row+48] = horizontal[row]
            vertical[row+48] = vertical[row]
        }
    }

    private fun match(lens: ToolboxPixels.Lens, rgb: ByteArray, count: Int, wide: Int, across: Boolean, fixed: Int): Float {
        val base = if (across) lens.du else lens.dv
        val focal = if (across) lens.fx else lens.fy
        val prior = base.roundToInt()
        val total = count+source.size-wide
        fun cost(delta: Int, samples: Int = total): Float {
            var sum = 0
            val stride = 3*(if (across) fixed*lens.w+delta else delta*lens.w+fixed)
            for (j in 0 until samples) {
                val i = if (j < count) j else j+wide-count
                val a = source[i]+stride
                val b = target[i]
                for (c in 0..2) {
                    val difference = (lens.bytes[a+c].toInt() and 255)+lens.brightness-(rgb[b+c].toInt() and 255)
                    sum += min(80,abs(difference))
                }
            }
            return sum.toFloat()/samples + 35f*abs(delta-prior)/focal
        }
        // A lateral shift can duplicate or erase a thin post. Require a large
        // mismatch and a clear improvement both on the seam and in its surroundings.
        val seamError = if (across) cost(prior,count) else 0f
        if (across && seamError < 35f) return 0f
        val initial = cost(prior)
        if (initial < 1f) return 0f
        var best = initial
        var offset = prior
        val range = (MAX_SHIFT*focal).toInt()
        var stride = max(1,range/8)
        fun tryAt(candidate: Int) {
            if (candidate == offset || abs(candidate)>range) return
            val score = cost(candidate)
            if (score < best) {
                best = score
                offset = candidate
            }
        }
        for (i in -8..8) tryAt(i*stride)
        while (stride > 1) {
            stride = (stride+1)/2
            val centre = offset
            tryAt(centre-stride)
            tryAt(centre+stride)
        }
        if (best > initial*(if (across) .72f else .96f) || best > 60f || offset == prior) return 0f
        if (across && cost(offset,count) > seamError*.5f) return 0f
        return offset-base
    }

    fun apply(lens: ToolboxPixels.Lens, x: Int, y: Int) {
        val k = grid[y]*49+grid[x]
        val u = fraction[x]
        val v = fraction[y]
        fun at(shifts: FloatArray): Float {
            val top = shifts[k]+(shifts[k+1]-shifts[k])*u
            val bottom = shifts[k+49]+(shifts[k+50]-shifts[k+49])*u
            return top+(bottom-top)*v
        }
        // Fade back to the global alignment before samples reach the lens border.
        lens.u += at(horizontal)*min(1f,min(lens.u,lens.w-1-lens.u)/(lens.fx*.09f))
        lens.v += at(vertical)*min(1f,min(lens.v,lens.h-1-lens.v)/(lens.fy*.09f))
    }
}
