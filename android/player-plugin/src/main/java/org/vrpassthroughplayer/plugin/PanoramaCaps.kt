package org.vrpassthroughplayer.plugin

import kotlin.math.PI
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/** Extends a photographed equator towards the poles, borrowing the coverage
 * buffer only after the caller has committed to finishing the panorama. */
internal object PanoramaCaps {
    fun complete(rgb: ByteArray, coverage: FloatArray, width: Int, offset: Int = 0): Boolean {
        val height = width / 2
        if (width < 48 || coverage.size != height*width || offset < 0 || rgb.size-offset < 3*coverage.size) return false
        // Inverse of Sphere's floor(y * 24 / height) for the four central bands.
        val north = (height*10 + 23)/24
        val south = (height*14 + 23)/24
        for (i in north*width until south*width) if (!(coverage[i] > 0f)) return false
        val rows = Rows(width, rgb, coverage, offset)
        rows.fill(north, -1, north)
        rows.fill(south-1, 1, height-south)
        return true
    }

    /** A circular box filter per latitude. The growing kernel diffuses the
     * previous row instead of stretching the last photograph into stripes.
     * Prefix sums keep the cost linear even for a full 360 degree kernel. */
    private class Rows(val w: Int, val rgb: ByteArray, val coverage: FloatArray, val offset: Int) {
        private val line = FloatArray(w*3)
        private val sums = DoubleArray((w+1)*3)
        private val distance = IntArray(w)
        private val radius = FloatArray(w/2+1) { sqrt(1.4f*it) }

        fun fill(edge: Int, step: Int, count: Int) {
            // Mark enclosed gaps with the negative distance to the next real
            // sample towards the pole. A zero means open sky/floor. Positive
            // entries always belong to the camera and their RGB stays intact.
            distance.fill(-1)
            var holes = false
            for (row in count downTo 1) {
                val start = (edge + row*step)*w
                for (x in 0 until w) {
                    if (coverage[start+x] > 0f) distance[x] = 0
                    else {
                        holes = true
                        if (distance[x] >= 0) {
                            distance[x]++
                            coverage[start+x] = -distance[x].toFloat()
                        }
                    }
                }
            }
            if (!holes) return
            distance.fill(0)
            for (i in line.indices) line[i] = (rgb[offset+edge*w*3+i].toInt() and 255).toFloat()
            for (row in 1..count) {
                val start = (edge + row*step)*w
                for (x in 0 until w) {
                    val cell = coverage[start+x]
                    val k = x*3
                    if (cell > 0f) {
                        distance[x] = 0
                        for (j in 0..2) line[k+j] = (rgb[offset+3*start+k+j].toInt() and 255).toFloat()
                    } else {
                        distance[x]++
                        // In a gap, approach the opposite edge gradually. With
                        // no horizontal blur this is exact linear interpolation.
                        if (cell < 0f) {
                            val ahead = -cell.toInt()
                            val next = offset+3*(start + ahead*step*w)+k
                            for (j in 0..2) {
                                val goal = rgb[next+j].toInt() and 255
                                line[k+j] += (goal-line[k+j])/(ahead+1)
                            }
                        }
                    }
                    for (j in 0..2) sums[k+3+j] = sums[k+j] + line[k+j]
                }

                // Longitude samples are physically closer at high latitudes.
                // The last parallel represents a single pole, so converge to
                // the same mean at every missing longitude there.
                val remaining = count-row
                val gain = (1.0/sin((remaining+.5)*PI/(w/2))).toFloat()
                for (x in 0 until w) {
                    if (distance[x] == 0) continue
                    val ahead = -coverage[start+x].toInt()
                    val gap = if (ahead > 0) min(ahead, distance[x]) else distance[x]
                    val r = if (remaining == 0) w/2 else (radius[gap]*gain+.5f).toInt()
                    var lo = if (r >= w/2) 0 else x-r
                    var hi = if (r >= w/2) w else x+r+1
                    val scale = 1.0/(hi-lo)
                    if (lo < 0) lo += w
                    if (hi > w) hi -= w
                    val k = x*3
                    for (j in 0..2) {
                        var sum = sums[hi*3+j]-sums[lo*3+j]
                        if (lo > hi) sum += sums[w*3+j]
                        val average = (sum*scale).toFloat()
                        val value = if (gap == 1 && remaining > 2) (line[k+j]+average)*.5f else average
                        line[k+j] = value
                        rgb[offset+3*start+k+j] = (value+.5f).toInt().toByte()
                    }
                }
            }
        }
    }
}
