package org.vrpassthroughplayer.plugin

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.cos
import kotlin.math.sin
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SpatialClipPlanTest {
    private fun size(w: Int, h: Int) = SpatialClipPlan.Size(w,h)

    @Test fun offersThreeDistinctSizesOfTheQuestCameras() {
        val quest = listOf(320 to 240,640 to 480,800 to 600,1024 to 768,1280 to 720,1280 to 960,1280 to 1080,1280 to 1280,1728 to 1728)
            .map { size(it.first,it.second) }
        assertEquals(listOf(size(1728,1728),size(1280,1280),size(1280,720)),SpatialClipPlan.sizes(quest))
        assertEquals(listOf(size(1280,960)),SpatialClipPlan.sizes(listOf(size(1280,960),size(320,240),size(1281,961))))
        assertTrue(SpatialClipPlan.sizes(emptyList()).isEmpty())
    }

    @Test fun offersOnlyRatesTheCameraReallyHolds() {
        val fixed = listOf(15 to 15,30 to 30,60 to 60)
        assertEquals(listOf(30,60),SpatialClipPlan.rates(fixed,16_666_666L))
        assertEquals(listOf(30),SpatialClipPlan.rates(fixed,33_333_333L))
        assertEquals(listOf(24,30),SpatialClipPlan.rates(listOf(15 to 30,24 to 24,30 to 30),0L))
        assertEquals(listOf(20),SpatialClipPlan.rates(listOf(10 to 20,5 to 15),0L))
        assertEquals(30 to 30,SpatialClipPlan.range(listOf(15 to 30,30 to 30,60 to 60),30))
        assertEquals(15 to 30,SpatialClipPlan.range(listOf(15 to 30,10 to 30),30))
        assertNull(SpatialClipPlan.range(fixed,24))
    }

    @Test fun bitrateStaysWithinWhatHeadsetsWriteAndPlay() {
        assertEquals(28_665_446,SpatialClipPlan.bitrate(2*1728,1728,30,true))
        assertTrue(SpatialClipPlan.bitrate(2*1728,1728,60,true) > SpatialClipPlan.bitrate(2*1728,1728,30,true))
        assertTrue(SpatialClipPlan.bitrate(2*1280,1280,30,false) > SpatialClipPlan.bitrate(2*1280,1280,30,true))
        assertEquals(80_000_000,SpatialClipPlan.bitrate(8192,4096,60,false))
        assertEquals(8_000_000,SpatialClipPlan.bitrate(640,480,30,true))
    }

    @Test fun nameTellsEveryPlayerTheLayout() {
        val name = SpatialClipPlan.name("20261223-120000")
        assertEquals("Thru3D-20261223-120000_Flat_FullSBS.mp4",name)
        assertTrue(SpatialClipPlan.ours(name))
        // The player's own screen captures share the folder.
        assertFalse(SpatialClipPlan.ours("Thru3D-20261223-120000.mp4"))
    }

    @Test fun pairsNearestExposuresAndDropsOrphans() {
        val frame = 33_333_333L
        val pairs = SpatialClipPlan.Pairs(30)
        assertNull(pairs.add(0,0))
        assertTrue(pairs.waiting(0))
        assertEquals(0L,pairs.add(1,5_000_000))
        assertFalse(pairs.waiting(0))
        // The right camera misses one picture. Its next one belongs to the next left one.
        assertNull(pairs.add(0,frame))
        assertNull(pairs.add(1,2*frame+5_000_000))
        assertEquals(2*frame,pairs.add(0,2*frame))
        assertEquals(1,pairs.dropped)
    }

    @Test fun recognizesBothAndroidCameraClocks() {
        val monotonic = 5_000_000_000_000L
        val boot = 9_000_000_000_000L
        val age = 40_000_000L
        assertEquals(0L,SpatialClipPlan.clockOffset(monotonic-age,monotonic,boot))
        assertEquals(monotonic-boot,SpatialClipPlan.clockOffset(boot-age,monotonic,boot))
        // Never slept: both clocks agree and no shift is needed.
        assertEquals(0L,SpatialClipPlan.clockOffset(monotonic-age,monotonic,monotonic))
        // An unknown epoch counts as exposed just now.
        assertEquals(monotonic-123L,SpatialClipPlan.clockOffset(123L,monotonic,boot))
    }

    @Test fun pacerKeepsAskedRateAndRisingStamps() {
        fun count(source: Int, target: Int, seconds: Int = 10): List<Long> {
            val pacer = SpatialClipPlan.Pacer(target)
            return (0 until source*seconds).mapNotNull { pacer.next(7_000_000_000L+it*1_000_000_000L/source+(it%3)*900_000L) }
        }
        for ((source,target) in listOf(30 to 30,60 to 60,60 to 30,72 to 30,24 to 30)) {
            val kept = count(source,target)
            assertEquals("$source to $target",minOf(source,target)*10.0,kept.size.toDouble(),3.0)
            assertEquals(0L,kept.first())
            assertTrue(kept.zipWithNext().all { (a,b) -> b > a })
        }
        val pacer = SpatialClipPlan.Pacer(30)
        assertEquals(0L,pacer.next(100))
        assertNull(pacer.next(100))
        assertNull(pacer.next(50))
        // A stall leaves a gap in time. It is not filled and not squeezed together.
        assertEquals(500_000_000L,pacer.next(500_000_100L))
        assertEquals(533_333_333L,pacer.next(533_333_433L))
        assertEquals(533_333L,pacer.lastUs)
    }

    @Test fun soundClockSmoothsJitterFollowsDriftAndKeepsGaps() {
        val rate = 48_000
        val length = 1024*1_000_000_000L/rate
        val clock = SpatialClipPlan.SoundClock(rate)
        var last = clock.stamp(1_000_000_000L,1024)
        for (i in 1..2000) {
            // 100 ppm drift with 4 ms of jitter in the reported time
            val real = 1_000_000_000L+i*length+i*length/10_000
            val next = clock.stamp(real+(i%5-2)*2_000_000L,1024)
            assertTrue(next > last && next-last < length*5/4)
            assertTrue(kotlin.math.abs(next-real) < 8_000_000L)
            last = next
        }
        val late = last+1_000_000_000L
        assertEquals(late,clock.stamp(late,1024))
    }

    private fun lens(yaw: Double, pitch: Double, w: Int, h: Int): JSONObject {
        val (cy,sy) = cos(yaw) to sin(yaw)
        val (cp,sp) = cos(pitch) to sin(pitch)
        val r = listOf(cy,sy*sp,sy*cp, 0.0,cp,-sp, -sy,cy*sp,cy*cp)
        return JSONObject().put("w",w).put("h",h).put("fx",61.0).put("fy",58.0).put("cx",40.5).put("cy",30.25)
            .put("r",JSONArray(r)).put("width",w).put("height",h).put("f",95.0)
    }

    @Test fun shaderWarpSamplesExactlyWhereASavedPhotoDoes() {
        val w = 80
        val h = 64
        // Red counts columns and green rows, so a saved photo reveals where it sampled.
        val head = "{}".toByteArray()
        val packet = ByteBuffer.allocate(4+head.size+6*w*h).order(ByteOrder.LITTLE_ENDIAN).putInt(head.size).put(head).array()
        for (eye in 0..1) for (y in 0 until h) for (x in 0 until w) {
            val at = 4+head.size+3*((eye*h+y)*w+x)
            packet[at] = (x*3).toByte()
            packet[at+1] = (y*3).toByte()
        }
        val configs = listOf(lens(.09,-.05,w,h),lens(-.11,.04,w,h))
        val photo = ToolboxPixels.photo(packet,JSONArray(configs),w,h)
        for (eye in 0..1) {
            val m = SpatialClipPlan.warp(configs[eye])
            for (y in 2 until h step 7) for (x in 2 until w step 7) {
                val right = (x+.5f)/w
                val up = 1-(y+.5f)/h
                fun q(i: Int) = m[i]*right+m[3+i]*up+m[6+i]
                val u = q(0)/q(2)*w-.5f
                val v = (1-q(1)/q(2))*h-.5f
                val at = 3*((y*2+eye)*w+x)
                assertEquals("u $eye $x $y",u*3,(photo[at].toInt() and 255).toFloat(),1.6f)
                assertEquals("v $eye $x $y",v*3,(photo[at+1].toInt() and 255).toFloat(),1.6f)
            }
        }
    }

    private class Written : SpatialClipPlan.Sink {
        val log = mutableListOf<String>()
        private var tracks = 0
        override fun add(format: Any): Int { log.add("add $format"); return tracks++ }
        override fun start() { log.add("start") }
        override fun write(track: Int, data: ByteBuffer, info: SpatialClipPlan.Sample) { log.add("$track:${info.timeUs}:${data.remaining()}") }
    }
    private fun data(n: Int) = ByteBuffer.allocate(n)

    @Test fun muxerWaitsForBothTracksAndNeverGoesBack() {
        val out = Written()
        val tracks = SpatialClipPlan.Tracks(out,2)
        tracks.format(0,"video")
        tracks.write(0,data(5),SpatialClipPlan.Sample(0,true))
        assertFalse(tracks.writing)
        tracks.format(1,"sound")
        tracks.write(1,data(2),SpatialClipPlan.Sample(10,true))
        tracks.write(1,data(2),SpatialClipPlan.Sample(10,true))
        tracks.write(0,data(3),SpatialClipPlan.Sample(33,false))
        assertEquals(listOf("add video","add sound","start","0:0:5","1:10:2","0:33:3"),out.log)
        assertEquals(10L,tracks.bytes)
    }

    @Test fun pictureSurvivesAMicrophoneThatNeverStarts() {
        for (first in listOf(true,false)) {
            val out = Written()
            val tracks = SpatialClipPlan.Tracks(out,2)
            if (first) tracks.skip(1)
            tracks.format(0,"video")
            tracks.write(0,data(5),SpatialClipPlan.Sample(0,true))
            if (!first) tracks.skip(1)
            assertTrue(tracks.writing)
            assertEquals(listOf("add video","start","0:0:5"),out.log)
        }
    }

    @Test fun pictureGoesOnWithoutAMicrophoneThatStaysSilent() {
        val out = Written()
        val tracks = SpatialClipPlan.Tracks(out,2)
        tracks.format(0,"video")
        for (i in 0..299) tracks.write(0,data(1),SpatialClipPlan.Sample(i*33L,i == 0))
        assertFalse(tracks.writing)
        tracks.write(0,data(1),SpatialClipPlan.Sample(300*33L,false))
        assertTrue(tracks.writing)
        assertEquals(303,out.log.size)
        assertEquals(301L,tracks.bytes)
        // Sound that turns up later has no place in the file any more.
        assertThrows(IllegalStateException::class.java) { tracks.format(1,"sound") }
    }
}
