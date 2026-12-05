package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class UsbSubtitleIdentityTest {
    @Test fun volumeIdentitySurvivesMutableFilesystemFlagsAndChangesWithTheActualVolume() {
        for ((filesystem, offset) in listOf("FAT32" to 67, "exFAT" to 100, "NTFS" to 72)) {
            val part = UsbPartitions.Partition(2048, 100000, filesystem)
            val boot = ByteArray(512).also { it[offset] = 12 }
            val original = UsbSubtitleIdentity.partition(part, 512, boot)
            assertEquals(64, original.length)
            boot[106] = 1; boot[112] = 75 // exFAT dirty flag and allocation percentage are not identities.
            assertEquals(original, UsbSubtitleIdentity.partition(part, 512, boot))
            boot[offset] = 13
            assertNotEquals(original, UsbSubtitleIdentity.partition(part, 512, boot))
            assertNotEquals(original, UsbSubtitleIdentity.partition(part.copy(first = 4096), 512, boot))
        }
    }
    @Test fun oldSessionUrisKeepTheirVolumeTagAndMoveToTheLiveSession() {
        val identity = "0123456789abcdef" + "f".repeat(48)
        val key = UsbVolumeKey.key(0, 2048, identity)
        assertEquals("0-2048-0123456789abcdef", key)
        assertEquals("0-2048", UsbVolumeKey.key(0, 2048, null))
        assertEquals("0123456789abcdef", UsbVolumeKey.tag(key))
        assertNull(UsbVolumeKey.tag("0-2048"))
        assertNull(UsbVolumeKey.tag("0-2048-0123456789ABCDEF"))
        val old = "usb://old-token/$key/Movies/%E7%94%B5%E5%BD%B1%2B1.mkv"
        assertEquals("usb://new/1-4096-0123456789abcdef/Movies/%E7%94%B5%E5%BD%B1%2B1.mkv",
            UsbVolumeKey.rewrite(old, "usb://new", "1-4096-0123456789abcdef"))
        assertEquals("usb://new/$key", UsbVolumeKey.rewrite("usb://old-token/$key", "usb://new", key))
        // Untagged partitions from before the tag and bare roots cannot name a volume.
        assertNull(UsbVolumeKey.rewrite("usb://old-token/0-2048/a.mkv", "usb://new", key))
        assertNull(UsbVolumeKey.rewrite("usb://old-token", "usb://new", key))
        assertNull(UsbVolumeKey.rewrite("file:///x/$key/a.mkv", "usb://new", key))
    }
}
