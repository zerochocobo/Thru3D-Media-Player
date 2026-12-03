package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class HandTrialTest {
    @Test fun nativeDirectoryFollowsTheAndroidUser() {
        assertEquals(File("/data/user/0/com.wapok.thru3d/files"), HandTrial.nativeDirectory(10234, "com.wapok.thru3d"))
        assertEquals(File("/data/user/10/com.wapok.thru3d/files"), HandTrial.nativeDirectory(1010234, "com.wapok.thru3d"))
    }

    @Test fun aDirectoryTheNativeSideWouldNotReadIsRefused() {
        val directory = Files.createTempDirectory("hand-trial").toFile()
        try {
            assertFalse(HandTrial.arm(directory, 10234, "com.wapok.thru3d", 1234L))
            assertFalse(File(directory, HandTrial.REQUEST).exists())
            assertEquals(0, directory.list()?.size)
        } finally { directory.deleteRecursively() }
    }

    @Test fun theRequestIsTheBootClockOfTheRestart() {
        val directory = Files.createTempDirectory("hand-trial").toFile()
        try {
            assertTrue(HandTrial.write(directory, 987654L))
            assertEquals(listOf(HandTrial.REQUEST), directory.list()!!.toList())
            assertEquals("987654", File(directory, HandTrial.REQUEST).readText())
            assertFalse(HandTrial.write(File(directory, "missing"), 1L))
        } finally { directory.deleteRecursively() }
    }

    @Test fun disarmRemovesARequest() {
        val directory = Files.createTempDirectory("hand-trial").toFile()
        try {
            File(directory, HandTrial.REQUEST).writeText("1")
            HandTrial.disarm(directory)
            assertTrue(directory.list()!!.isEmpty())
            HandTrial.disarm(directory)
        } finally { directory.deleteRecursively() }
    }

    @Test fun offeredOnPicoOs6Only() {
        assertTrue(HandTrial.offered("PICO", "Pico", 36, ""))
        assertFalse(HandTrial.offered("PICO", "Pico", 34, ""))
        assertFalse(HandTrial.offered("PICO", "Pico", 29, null))
        assertFalse(HandTrial.offered("Oculus", "oculus", 36, ""))
    }

    @Test fun theDebugPropertyDecidesWhenSet() {
        assertTrue(HandTrial.offered("Oculus", "oculus", 34, "1"))
        assertFalse(HandTrial.offered("PICO", "Pico", 36, "0"))
    }
}
