package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin

class ToolboxPixelsTest {
    private fun lens(r: String = "1,0,0,0,1,0,0,0,1") =
        """{"w":80,"h":80,"fx":25,"fy":25,"cx":39.5,"cy":39.5,"r":[$r],"width":64,"height":64,"f":25}"""

    @Test fun rectifiedCrop() {
        val src = ByteArray(80*80*3) { (it*37).toByte() }
        val out = ToolboxPixels.resample(src,lens())
        for (y in 0..63) for (x in 0..63) for (c in 0..2) {
            assertEquals(src[3*((y+8)*80+x+8)+c],out[3*(y*64+x)+c])
        }
    }

    @Test fun panoramaCanvasMatchesActualEyeHeightWithHeapAndLayoutLimits() {
        fun width(h: Int, stereo: Boolean, mib: Int) = ToolboxPixels.Sphere.canvasWidth(
            h,h*h*(if (stereo) 6 else 3),stereo,mib*1024L*1024)
        for (stereo in listOf(false,true)) {
            assertEquals(4096,width(SpaceProPhoto.SIDE,stereo,256))
            assertEquals(3840,width(1920,stereo,256))
            assertEquals(3456,width(1728,stereo,256))
            assertEquals(3072,width(1280,stereo,256))
            assertEquals(3072,width(2048,stereo,128))
            assertEquals(4096,width(2560,stereo,512))
        }
    }

    @Test fun panoramaUsesFreshCameraSizeAfterFinishAndWarpsAcrossTheLast4kCell() {
        val sphere = ToolboxPixels.Sphere()
        for (n in listOf(SpaceProPhoto.SIDE,1728)) {
            val mid = (n-1)*.5
            val src = ByteArray(3*n*n) { 73 }
            fun frame(r: String): ByteArray {
                val cfg = """{"w":$n,"h":$n,"fx":$mid,"fy":$mid,"cx":$mid,"cy":$mid,"r":[$r],"eye_m":[0,0,0]}"""
                return sphere.process(src,cfg)
            }
            // Turn across the back seam, then point down to exercise both grid edges.
            frame("-1,0,0,0,1,0,0,0,-1")
            frame("0,0,1,0,1,0,-1,0,0")
            assertEquals(48*24,frame("1,0,0,0,0,-1,0,1,0").size)
            val result = sphere.process(byteArrayOf(),"finish")
            assertEquals(2*n*n*3,result.size)
            assertEquals(73,result.last().toInt())
            assertEquals(73,result[3*(n*n-1)].toInt())
        }
    }

    @Test fun horizontalFirstPassCanFillAndSave4kWithoutLookingUpOrDown() {
        val n = SpaceProPhoto.SIDE
        val sphere = ToolboxPixels.Sphere()
        val src = ByteArray(3*n*n) { 73 }
        val empty = byteArrayOf()
        var grid = empty
        for (angle in 0 until 360 step 30) {
            val c = kotlin.math.cos(angle*PI/180)
            val s = sin(angle*PI/180)
            val cfg = """{"w":$n,"h":$n,"fx":1302,"fy":1737,"cx":1023.5,"cy":1023.5,
                "r":[$c,0,$s,0,1,0,${-s},0,$c],"eye_m":[0,0,0]}"""
            grid = sphere.process(src,cfg)
            if (angle == 90) assertTrue(sphere.process(empty,"finish_caps").isEmpty())
        }
        assertEquals(48*24,grid.size)
        assertTrue((10*48 until 14*48).all { grid[it].toInt() == 0 })
        assertTrue(grid.first().toInt() != 0 && grid.last().toInt() != 0)
        val rgb = sphere.process(empty,"finish_caps")
        assertEquals(4096*2048*3,rgb.size)
        assertTrue(rgb.all { it.toInt() == 73 })
    }

    @Test fun pairedSweepIsOneAtomicTopBottomPhoto() {
        val sphere = ToolboxPixels.Sphere(192)
        val mono = ByteArray(80*80*3){ 38 }
        val pair = mono + ByteArray(mono.size){ 193.toByte() }
        val empty = ByteArray(0)
        fun pose(degrees: Int): String {
            val yaw = degrees*PI/180.0
            val c = kotlin.math.cos(yaw)
            val s = sin(yaw)
            val eye = lens("$c,0,$s,0,1,0,${-s},0,$c")
            return eye.dropLast(1)+""","right":$eye,"yaw":$yaw}"""
        }
        sphere.process(pair,pose(0))
        assertTrue(sphere.process(empty,"finish_caps").isEmpty())
        assertTrue(sphere.process(mono,lens()).isEmpty())
        for (angle in 15 until 360 step 15) sphere.process(pair,pose(angle))
        val result = sphere.process(empty,"finish_caps")
        assertEquals(192*192*3,result.size)
        val equator = 48*192*3
        assertTrue(result.sliceArray(equator until equator+192*3).all { (it.toInt() and 255) == 38 })
        val bottom = equator+192*96*3
        assertTrue(result.sliceArray(bottom until bottom+192*3).all { (it.toInt() and 255) == 193 })
        assertTrue(sphere.process(empty,"finish").isEmpty())
        assertTrue(sphere.process(mono,lens()).isNotEmpty())
        assertTrue(sphere.process(pair,pose(90)).isEmpty())
        sphere.process(empty,"clear")
        assertTrue(sphere.process(pair,pose(90)).isNotEmpty())
        sphere.process(empty,"clear")
        assertTrue(sphere.process(empty,"finish_caps").isEmpty())
    }

    @Test fun sphereCoverageAndReset() {
        val cube = ToolboxPixels.Sphere(192)
        val source = ByteArray(80*80*3){ 73 }
        val first = cube.process(source,lens())
        assertTrue(first.any { it != 0.toByte() })
        assertEquals(0,first[12*48+24].toInt())
        assertEquals(255,first[12*48].toInt() and 255)
        var holes = first
        for (r in listOf("-1,0,0,0,1,0,0,0,-1","0,0,1,0,1,0,-1,0,0","0,0,-1,0,1,0,1,0,0",
                "1,0,0,0,0,1,0,-1,0","1,0,0,0,0,-1,0,1,0")) {
            holes = cube.process(source,lens(r))
        }
        assertTrue(holes.all { it.toInt() == 0 })
        assertArrayEquals(ByteArray(192*96*3){73},cube.process(byteArrayOf(),"finish"))
        assertArrayEquals(first,cube.process(source,lens()))
        cube.process(byteArrayOf(),"clear")
        assertEquals(0,cube.process(byteArrayOf(),"finish").size)
    }

    @Test fun finishCapsDeclinesWithoutLosingFramesAndResetsAfterSuccess() {
        val sphere = ToolboxPixels.Sphere(192)
        val reference = ToolboxPixels.Sphere(192)
        val empty = ByteArray(0)
        assertTrue(sphere.process(empty, "finish_caps").isEmpty())
        // Four overlapping horizontal views cover the horizon, leaving both poles blank.
        val source = ByteArray(80*80*3) { (32 + it*7%190).toByte() }
        for ((i, r) in listOf("1,0,0,0,1,0,0,0,1", "-1,0,0,0,1,0,0,0,-1",
            "0,0,1,0,1,0,-1,0,0", "0,0,-1,0,1,0,1,0,0").withIndex()) {
            assertArrayEquals(reference.process(source,lens(r)), sphere.process(source,lens(r)))
            if (i < 3) assertTrue(sphere.process(empty, "finish_caps").isEmpty())
        }
        val raw = reference.process(empty, "finish")
        val completed = sphere.process(empty, "finish_caps")
        assertEquals(192*96*3, completed.size)
        assertTrue(raw.any { it.toInt() == 0 })
        for (i in raw.indices) {
            assertTrue((completed[i].toInt() and 255) in 32..221)
            if (raw[i].toInt() != 0) assertEquals(raw[i], completed[i])
        }
        assertTrue(sphere.process(empty, "finish").isEmpty())
        assertTrue(sphere.process(empty, "finish_caps").isEmpty())
    }

    @Test fun oneMissingEquatorPixelBlocksCompletionEvenAtBandEdges() {
        val w = 192
        val rgb = ByteArray(w*96*3) { 51 }
        val original = rgb.copyOf()
        for (missing in listOf(40*w, 56*w-1)) {
            val mask = FloatArray(w*96)
            mask.fill(.3f, 40*w, 56*w)
            mask[missing] = 0f
            val previous = mask.copyOf()
            assertFalse(PanoramaCaps.complete(rgb, mask, w))
            assertArrayEquals(previous, mask, 0f)
            assertArrayEquals(original, rgb)
        }
    }

    @Test fun softCapsKeepTextureAtBoundaryThenMergeStripesAndLongitudes() {
        val w = 384
        val h = w/2
        val edge = 80
        val mask = FloatArray(w*h)
        mask.fill(.1f, edge*w, (h-edge)*w)
        val rgb = ByteArray(w*h*3)
        for (y in edge until h-edge) for (x in 0 until w) {
            val i = (y*w+x)*3
            rgb[i] = (if (x%2 == 0) 210 else 40).toByte()
            rgb[i+1] = (130+80*sin(2*PI*x/w)).roundToInt().toByte()
            rgb[i+2] = (if (y < h/2) 20 else 149).toByte()
        }
        val original = rgb.copyOf()
        assertTrue(PanoramaCaps.complete(rgb, mask, w))
        fun value(x: Int, y: Int, channel: Int) = rgb[3*(y*w+x)+channel].toInt() and 255
        fun contrast(y: Int, channel: Int) = abs(value(w/4,y,channel)-value(3*w/4,y,channel))
        for (x in 0 until w) {
            assertTrue(abs(value(x,edge,1)-value(x,edge-1,1)) <= 1)
            assertEquals(20,value(x,0,2))
            assertEquals(149,value(x,h-1,2))
            for (c in 0..2) {
                assertEquals(value(0,0,c), value(x,0,c))
                assertEquals(value(0,h-1,c), value(x,h-1,c))
            }
        }
        for (i in edge*w*3 until (h-edge)*w*3) assertEquals(original[i],rgb[i])
        assertTrue(abs(value(0,edge-1,0)-value(1,edge-1,0)) in 1..100)
        assertTrue(abs(value(0,edge-6,0)-value(1,edge-6,0)) < 2)
        assertTrue(contrast(edge-1,1) > contrast(edge/2,1))
        assertTrue(contrast(edge/2,1) > contrast(4,1))
    }

    @Test fun irregularGapsBlendBothEdgesAndWrapAcrossTheBackSeam() {
        val w = 192
        val h = w/2
        fun sample(shift: Int): ByteArray {
            val mask = FloatArray(w*h)
            val rgb = ByteArray(w*h*3)
            for (y in 0 until h) for (x in 0 until w) {
                val i = y*w+(x+shift)%w
                if (y !in (15+x%9)..72 || y == 30 || (y in 62..65 && x in 87..91)) continue
                mask[i] = .35f
                if (y == 24 && x == 32) continue // A real black pixel is still a valid sample.
                rgb[i*3] = (y*3).toByte()
                rgb[i*3+1] = (if (x < 9 || x > 179) 208 else 49).toByte()
            }
            val original = rgb.copyOf()
            val recorded = mask.copyOf()
            assertTrue(PanoramaCaps.complete(rgb, mask, w))
            for (i in recorded.indices) {
                if (recorded[i] > 0f) for (c in 0..2) assertEquals(original[i*3+c],rgb[i*3+c])
                else assertTrue(rgb[i*3].toInt() != 0)
            }
            for (x in 0 until w) assertEquals(90,rgb[(30*w+x)*3].toInt())
            return rgb
        }
        val a = sample(0)
        val b = sample(37)
        for (y in 0 until h) for (x in 0 until w) for (c in 0..2) {
            val first = a[(y*w+x)*3+c].toInt() and 255
            val second = b[(y*w+(x+37)%w)*3+c].toInt() and 255
            assertTrue(abs(first-second) <= 1)
        }
    }
}
