package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.*

class StereoPanoramaTest {
    private val w = 160
    private val h = 120
    private val size = w*h*3

    private fun radians(degrees: Int) = degrees*PI/180.0

    // Rightward yaw, then pitch around the baseline. The optical centres
    // intentionally differ vertically to catch sampling the wrong calibration.
    private fun lens(yaw: Int, pitch: Int, right: Boolean): JSONObject {
        val a = radians(yaw)
        val b = radians(pitch)
        return JSONObject().put("w",w).put("h",h)
            .put("cx",if (right) 78.25 else 80.75).put("cy",if (right) 63.0 else 56.5)
            .put("fx",if (right) 76 else 73).put("fy",if (right) 69 else 72)
            .put("r",JSONArray(doubleArrayOf(
                cos(a), 0.0, sin(a),
                -sin(a)*sin(b), cos(b), cos(a)*sin(b),
                -sin(a)*cos(b), -sin(b), cos(a)*cos(b))))
    }

    private fun pair(yaw: Int, pitch: Int = 0, rightYaw: Int = yaw): String =
        lens(yaw,pitch,false).put("right",lens(rightYaw,pitch,true)).put("yaw",radians(yaw)).toString()

    private fun solid(left: Int, right: Int) = ByteArray(size*2) { (if (it < size) left else right).toByte() }

    private fun sample(image: ByteArray, width: Int, bottom: Boolean, x: Int, y: Int): Int {
        val row = if (bottom) y+width/2 else y
        return image[(row*width+x)*3].toInt() and 255
    }

    @Test fun requiresSharedCoverageAndKeepsHistoryAfterPrematureFinish() {
        val sphere = ToolboxPixels.Sphere(192)
        val source = solid(37,194)
        val empty = ByteArray(0)
        assertTrue(sphere.process(source,pair(0,0,180)).all { it.toInt() == -1 })
        val first = sphere.process(source,pair(0))
        assertEquals(48*24,first.size)
        assertEquals(0,first[12*48+24].toInt())
        assertEquals(255,first[12*48].toInt() and 255)
        assertTrue(sphere.process(empty,"finish_caps").isEmpty())
        assertArrayEquals(first,sphere.process(source,pair(0)))
        assertTrue(sphere.process(source.copyOf(size),lens(0,0,false).toString()).isEmpty())
        var grid = first
        for (yaw in 20 until 360 step 20) {
            val next = sphere.process(source,pair(yaw))
            assertTrue(next.indices.all { (next[it].toInt() and 255) <= (grid[it].toInt() and 255) })
            grid = next
        }
        assertTrue((10*48 until 14*48).all { grid[it].toInt() == 0 })
        assertTrue(grid.any { it.toInt() != 0 })
        assertTrue(sphere.process(empty,"finish").isEmpty())
        val out = sphere.process(empty,"finish_caps")
        assertEquals(192*192*3,out.size)
        for (x in 0 until 192) {
            assertEquals(37,sample(out,192,false,x,48))
            assertEquals(194,sample(out,192,true,x,48))
            for (y in listOf(0,95)) assertEquals(37,sample(out,192,true,x,y))
        }
        for (x in listOf(0,96,191)) {
            val bottom = (0..48).map { sample(out,192,true,x,it) }
            assertTrue(bottom.any { it in 38..193 })
            assertTrue(bottom.zipWithNext().all { (a,b) -> a <= b && b-a < 65 })
        }
        assertTrue(sphere.process(empty,"finish_caps").isEmpty())
    }

    @Test fun fullSweepUsesFreshCentrePairsAndConvergesAtBothPoles() {
        val width = 384
        val sphere = ToolboxPixels.Sphere(width)
        val pairA = solid(56,197)
        var grid = ByteArray(0)
        for (pitch in listOf(0,60,-60)) {
            for (yaw in -180 until 180 step 20) grid = sphere.process(pairA,pair(yaw,pitch))
        }
        assertTrue(grid.size == 48*24 && grid.all { it.toInt() == 0 })
        assertArrayEquals(grid,sphere.process(solid(90,168),pair(0)))
        // A later peripheral view cannot replace the sharp centre.
        assertArrayEquals(grid,sphere.process(solid(32,225),pair(12)))
        val out = sphere.process(ByteArray(0),"finish")
        assertEquals(width*width*3,out.size)
        assertEquals(90,sample(out,width,false,width/2,width/4))
        assertEquals(168,sample(out,width,true,width/2,width/4))
        for (x in listOf(0,64,128,256,320,width-1)) {
            for (y in listOf(0,width/2-1)) {
                assertEquals(56,sample(out,width,false,x,y))
                assertEquals(56,sample(out,width,true,x,y))
            }
            val column = (0..width/4).map { sample(out,width,true,x,it) }
            assertTrue(column.any { it in 57..196 })
            assertTrue(column.zipWithNext().all { (a,b) -> b >= a && b-a <= 14 })
            assertEquals(197,column.last())
        }
    }

    // Red and green points at two known depths. Each eye sees a different
    // projection from a 64 mm baseline. Matching image rows must line up.
    private fun targets(): ByteArray {
        val src = ByteArray(2*size)
        for (side in 0..1) {
            val cfg = lens(0,0,side==1)
            for (channel in 0..1) {
                val z = if (channel==0) .48 else 1.92
                val x0 = cfg.getDouble("cx") + cfg.getDouble("fx")*(if (side==0) .032 else -.032)/z
                val y0 = cfg.getDouble("cy") + cfg.getDouble("fy")*(if (channel==0) -.07 else .07)
                for (y in 0 until h) for (x in 0 until w) {
                    val d2 = (x-x0)*(x-x0) + (y-y0)*(y-y0)
                    src[side*size+(y*w+x)*3+channel] = (240*exp(-d2/3.0)).roundToInt().toByte()
                }
            }
        }
        return src
    }

    @Test fun trueDepthDependentDisparityWithNoVerticalDriftAcrossLongitudeCut() {
        val width = 720
        val sphere = ToolboxPixels.Sphere(width)
        val black = solid(0,0)
        val points = targets()
        for (yaw in -180 until 180 step 20) {
            sphere.process(if (yaw == -180 || yaw == 0) points else black,pair(yaw))
        }
        val out = sphere.process(ByteArray(0),"finish_caps")
        assertEquals(width*width*3,out.size)
        fun centre(cut: Int, eye: Int, channel: Int): Pair<Double,Double> {
            var m = 0.0
            var mx = 0.0
            var my = 0.0
            for (y in width/4-24 until width/4+24) for (dx in -24 until 24) {
                val x = (cut+dx+width)%width
                val value = out[((y+eye*width/2)*width+x)*3+channel].toInt() and 255
                m += value
                mx += (dx+.5)*value
                my += (y+.5)*value
            }
            assertTrue(m > 500)
            return mx/m to my/m
        }
        for (cut in listOf(0,width/2)) {
            val disparity = DoubleArray(2)
            for (channel in 0..1) {
                val l = centre(cut,0,channel)
                val r = centre(cut,1,channel)
                assertEquals(l.second,r.second,.12)
                disparity[channel] = l.first-r.first
                val z = if (channel==0) .48 else 1.92
                assertEquals(atan(.032/z)*width/PI,disparity[channel],.22)
            }
            assertTrue(disparity[0] > 3.9*disparity[1])
        }
    }
}
