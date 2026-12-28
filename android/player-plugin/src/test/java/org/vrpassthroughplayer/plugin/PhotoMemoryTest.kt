package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class PhotoMemoryTest {
    private val m=PhotoMemory.MIB
    private fun budget(available: Long=2048, heap: Long=512, used: Long=100, low: Boolean=false)=
        PhotoMemory.evaluate(6144*m,available*m,128*m,low,heap*m,used*m)
    @Test fun currentFreeMemoryChangesAdmissionOnTheSameDevice() {
        assertTrue(budget(3072).native>budget(1024).native)
        assertTrue(budget(3072).output>budget(1024).output)
        assertEquals(0L,budget(200).native)
    }
    @Test fun javaHeapAlsoBoundsOutputEvenWithPlentyOfSystemRam() {
        assertTrue(budget(4096,512,480).output<budget(4096,512,100).output)
        assertEquals(0L,budget(4096,512,500).output)
    }
    @Test fun aFullEightKPanoramaFitsAHeadsetWithA256MiBHeap() {
        // Quest 3, 2026-12-24: 7757 MiB in all, 3069 MiB available, heapgrowthlimit 256 MiB.
        val quest=PhotoMemory.evaluate(7757*m,3069*m,216*m,false,256*m,20*m)
        assertTrue(quest.output/4<8192L*4096)
        assertEquals(8192L*4096,quest.picture/4)
        // A 16K source is halved to exactly that, with nothing left to gain from a scaled decode.
        assertNull(PhotoMemory.fit(16384,8192,2,quest.picture/4,8192,quest.native))
        // A full Java heap no longer refuses a Bitmap, but still refuses a Java array.
        val full=PhotoMemory.evaluate(7757*m,3069*m,216*m,false,256*m,250*m)
        assertEquals(0L,full.output); assertEquals(8192L*4096,full.picture/4)
    }
    @Test fun aPictureNeverExceedsWhatTheHandOffAcceptsAndStillFollowsMemory() {
        val roomy=PhotoMemory.evaluate(16384*m,12288*m,216*m,false,512*m,20*m)
        assertEquals(RawPhoto.MAX_PIXELS*4,roomy.picture)
        // 8192×8192 stays within the edge but not the pixel limit: scaled to fit, not passed on and refused.
        val square=PhotoMemory.fit(8192,8192,2,roomy.picture/4,8192,roomy.native)!!
        assertTrue(square.width.toLong()*square.height<=RawPhoto.MAX_PIXELS); assertEquals(5792,square.width)
        // Quest 2 under pressure keeps the small budget its logs show.
        val tight=PhotoMemory.evaluate(5700*m,700*m,216*m,false,256*m,20*m)
        assertTrue(tight.picture/4<12*m); assertEquals(tight.native/6,tight.picture)
    }
    @Test fun pressureAndExhaustedHeadroomDoNotBecomeUnsignedAllowances() {
        assertEquals(PhotoMemory.Budget(0,0,0),budget(low=true))
        assertEquals(PhotoMemory.Budget(0,0,0),budget(0))
        assertEquals(0L,budget(heap=128,used=256).output)
    }
    @Test fun aPictureOverTheBudgetIsScaledToItsLargestFitNotHalvedAgain() {
        // 7680×3840 under a 16 MP budget was decoded at 3840×1920.
        val fit=PhotoMemory.fit(7680,3840,2,16_000_000,8192,400*m)!!
        assertEquals(PhotoMemory.Fit(1,5656,2828),fit)
        assertTrue(fit.width.toLong()*fit.height<=16_000_000)
        // 15360×7680 at a quarter: the half-size decode is scaled instead.
        assertEquals(PhotoMemory.Fit(2,5656,2828),PhotoMemory.fit(15360,7680,4,16_000_000,8192,400*m))
        // Odd results round down to even, so side-by-side halves stay equal.
        val odd=PhotoMemory.fit(6001,3001,2,12_000_000,8192,400*m)!!
        assertEquals(0,odd.width%2);assertEquals(0,odd.height%2)
    }
    @Test fun theFinerDecodeMustFitBesideTheResultOrThePowerOfTwoStays() {
        // 29.5 MP decode and a 16 MP result need 182 MB: more than three quarters of 230 MiB.
        assertNull(PhotoMemory.fit(7680,3840,2,16_000_000,8192,230*m))
        assertNotNull(PhotoMemory.fit(7680,3840,2,16_000_000,8192,240*m))
        assertNull(PhotoMemory.fit(4000,3000,1,16_000_000,8192,4096*m))
        assertNull(PhotoMemory.fit(7680,3840,2,0,8192,4096*m))
    }
    @Test fun anOriginalAboveSixteenThousandKeepsItsSizeWhateverIsFree() {
        // 2026-12-28: 13888×6944 was 8192×4096 or 6944×3472 from one opening to the next. Wherever the
        // budget holds the full preview, the decode that leads to it is allowed too.
        for (native in 805L..3000L step 5) {
            val budget=minOf(native*m/6,RawPhoto.MAX_PIXELS*4)
            if(budget/4<8192L*4096)continue
            assertEquals("$native MiB",PhotoMemory.Fit(1,8192,4096),PhotoMemory.fit(13888,6944,2,budget/4,8192,native*m))
        }
    }
    @Test fun theLargestSizeIsEvenInsideBothLimitsAndNeverAnEnlargement() {
        assertArrayEquals(intArrayOf(8192,4096),PhotoMemory.largest(13888,6944,33_554_432,8192))
        val tight=PhotoMemory.largest(13888,6944,25_000_000,8192)!!
        assertTrue(tight[0]%2==0 && tight[1]%2==0 && tight[0].toLong()*tight[1] in 24_900_000..25_000_000)
        assertArrayEquals(intArrayOf(500,300),PhotoMemory.largest(500,300,33_554_432,8192))
        assertNull(PhotoMemory.largest(0,300,1000,8192)); assertNull(PhotoMemory.largest(500,300,0,8192)); assertNull(PhotoMemory.largest(60000,2,1000,8192))
    }
    @Test fun aSmallGainOrTheEdgeAloneKeepsThePowerOfTwoDecode() {
        // 8 MP allows 3998×1998, only 8 % over the half-size 3840×1920.
        assertNull(PhotoMemory.fit(7680,3840,2,8_000_000,8192,4096*m))
        // Halved only for the 8192 edge: the edge allows nothing larger.
        assertNull(PhotoMemory.fit(16384,8192,2,70_000_000,8192,4096*m))
    }
    @Test fun reserveIncludesTheOsThresholdAndLeavesRoomForConcurrentWork() {
        val b=PhotoMemory.evaluate(8192*m,2048*m,1024*m,false,1024*m,128*m)
        assertTrue(b.native<=1024*m*2/3)
        assertTrue(b.output<=b.native/6)
    }
}
