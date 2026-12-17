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
    @Test fun pressureAndExhaustedHeadroomDoNotBecomeUnsignedAllowances() {
        assertEquals(PhotoMemory.Budget(0,0),budget(low=true))
        assertEquals(PhotoMemory.Budget(0,0),budget(0))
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
        // 29.5 MP decode and a 16 MP result need 182 MB: more than half of 300 MiB.
        assertNull(PhotoMemory.fit(7680,3840,2,16_000_000,8192,300*m))
        assertNull(PhotoMemory.fit(4000,3000,1,16_000_000,8192,4096*m))
        assertNull(PhotoMemory.fit(7680,3840,2,0,8192,4096*m))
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
