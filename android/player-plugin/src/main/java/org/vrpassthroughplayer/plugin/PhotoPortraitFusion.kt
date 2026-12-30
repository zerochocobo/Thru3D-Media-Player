package org.vrpassthroughplayer.plugin

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min

/** The second input of a flat, mono Lite still used to be an identical copy of the first.
 * Use the same two slots for fine detail and a wider field of view. Never mix actual eyes. */
internal object PhotoPortraitFusion {
    private const val SIDE = PhotoPortrait.EDGE
    private const val SMALL = 320
    private const val PAD = (SIDE - SMALL) / 2
    private const val RADIUS = 32
    private const val AREA = (RADIUS * 2 + 1) * (RADIUS * 2 + 1)
    private const val STRIP = RADIUS * 2 * (RADIUS * 2 + 1)
    private const val STRIDE = SIDE + 1

    // Pixel-centred bilinear mapping, clamped within the content (never sample the padding).
    private class Axis(from: Int, to: Int) {
        val before = IntArray(to)
        val weight = FloatArray(to)
        init {
            for (i in 0 until to) {
                val x = ((i + .5f) * from / to - .5f).coerceIn(0f, from - 1f)
                before[i] = min(x.toInt(), from - 2)
                weight[i] = x - before[i]
            }
        }
    }
    private val shrink = Axis(SIDE, SMALL)
    private val expand = Axis(SMALL, SIDE)

    private fun sample(a: FloatArray, width: Int, p: Int, dx: Float, dy: Float): Float {
        val top = a[p] + (a[p+1] - a[p]) * dx
        val bottom = a[p+width] + (a[p+width+1] - a[p+width]) * dx
        return top + (bottom - top) * dy
    }

    fun second(rgb: ByteBuffer): ByteBuffer {
        require(rgb.remaining() == SIDE * SIDE * 12)
        val source = rgb.asFloatBuffer()
        val result = ByteBuffer.allocateDirect(rgb.remaining()).order(ByteOrder.LITTLE_ENDIAN)
        val dst = result.asFloatBuffer()
        val plane = FloatArray(SIDE * SIDE)
        val row = FloatArray(SMALL)
        for (c in 0..2) {
            source.get(plane)
            for (y in 0 until SMALL) {
                val start = shrink.before[y] * SIDE
                for (x in row.indices) row[x] = sample(plane, SIDE, start + shrink.before[x],
                    shrink.weight[x], shrink.weight[y])
                dst.position(c * SIDE * SIDE + (y + PAD) * SIDE + PAD)
                dst.put(row)
            }
        }
        return result
    }

    private fun ramp(x: Float, lo: Float, hi: Float): Float {
        val t = ((x - lo) / (hi - lo)).coerceIn(0f, 1f)
        return (3f - 2f * t) * t * t
    }

    /** Both views must support a body. A person on only one side of the pixel
     * does not warrant filling the background next to them. */
    internal fun combine(a: Float, b: Float, low: Float, high: Float,
                         near: Float, opposite: Float, other: Float): Float {
        if (b > a) {
            val support = ramp(opposite, .13f, .39f) * ramp(other, .47f, .82f)
            return a + (b - a) * ramp(low, .74f, .96f) * support
        }
        val isolated = (1f - ramp(high, .15f, .52f)) * (1f - ramp(a, .76f, .97f)) *
            (1f - ramp(near, .52f, .84f))
        return a - (a - b) * isolated
    }

    // Half-open rectangles. Count samples outside the image as background.
    private fun sum(s: DoubleArray, left: Int, top: Int, right: Int, bottom: Int): Float {
        val x = max(0,left)
        val y = max(0,top) * STRIDE
        val u = min(SIDE,right)
        val v = min(SIDE,bottom) * STRIDE
        return (s[v+u] - s[y+u] - s[v+x] + s[y+x]).toFloat()
    }

    fun merge(first: ByteBuffer, second: ByteBuffer): FloatArray {
        val alpha = FloatArray(SIDE * SIDE)
        first.rewind()
        first.asFloatBuffer().get(alpha)
        val other = second.apply { rewind() }.asFloatBuffer()
        val small = FloatArray(SMALL * SMALL)
        for (y in 0 until SMALL) {
            other.position((y + PAD) * SIDE + PAD)
            other.get(small, SMALL * y, SMALL)
        }
        require(alpha.all { it.isFinite() && it in 0f..1f })
        if (small.any { !it.isFinite() || it !in 0f..1f }) return alpha
        val low = FloatArray(small.size)
        val high = FloatArray(small.size)
        for (y in 0 until SMALL) for (x in 0 until SMALL) {
            var lo = 1f
            var hi = 0f
            for (v in max(0,y-2)..min(SMALL-1,y+2)) {
                for (u in max(0,x-2)..min(SMALL-1,x+2)) {
                    val b = small[v * SMALL + u]
                    lo = min(lo,b)
                    hi = max(hi,b)
                }
            }
            low[y * SMALL + x] = lo
            high[y * SMALL + x] = hi
        }
        // Two integrals let us query the four surrounding strips in constant
        // time. Never reuse a corrected pixel as support for another one.
        val sums = DoubleArray(STRIDE * STRIDE)
        val secondary = DoubleArray(STRIDE * STRIDE)
        val expanded = FloatArray(alpha.size)
        for (y in 0 until SIDE) {
            var primaryRow = 0.0
            var otherRow = 0.0
            for (x in 0 until SIDE) {
                val k = y * SIDE + x
                val p = expand.before[y] * SMALL + expand.before[x]
                expanded[k] = sample(small, SMALL, p, expand.weight[x], expand.weight[y])
                primaryRow += alpha[k]
                otherRow += expanded[k]
                val prev = y * STRIDE + x + 1
                sums[prev+STRIDE] = sums[prev] + primaryRow
                secondary[prev+STRIDE] = secondary[prev] + otherRow
            }
        }
        for (y in 0 until SIDE) {
            val t = y - RADIUS
            val d = y + RADIUS + 1
            for (x in 0 until SIDE) {
                val l = x - RADIUS
                val r = x + RADIUS + 1
                val k = y * SIDE + x
                val a = alpha[k]
                val b = expanded[k]
                val p = expand.before[y] * SMALL + expand.before[x]
                val dx = expand.weight[x]
                val dy = expand.weight[y]
                if (b > a) {
                    val floor = sample(low, SMALL, p, dx, dy)
                    if (floor <= .74f) continue
                    val lr = min(sum(sums,x-64,t,x,d),sum(sums,x+1,t,x+65,d))
                    val tb = min(sum(sums,l,y-64,r,y),sum(sums,l,y+1,r,y+65))
                    alpha[k] = combine(a,b,floor,0f,0f,max(lr,tb)/STRIP,
                        sum(secondary,l,t,r,d)/AREA).coerceIn(0f,1f)
                } else if (a < .97f) {
                    alpha[k] = combine(a,b,0f,sample(high,SMALL,p,dx,dy),
                        sum(sums,l,t,r,d)/AREA,0f,0f).coerceIn(0f,1f)
                }
            }
        }
        return alpha
    }
}
