package org.vrpassthroughplayer.plugin

import java.io.IOException
import org.junit.Assert.*
import org.junit.Test

class UsbFileSourceTest {
    /** A disk whose connection can end; each connection is an epoch, as in UsbStorage. */
    private class Disk(var data: ByteArray) : UsbMounts {
        var epoch = 1; var up = true; var refuse: String? = null; var missing = false
        var mounts = 0; var reconnects = 0; var held = 0; var openFiles = 0; var lostTransfers = 0
        inner class Volume(val born: Int) : UsbMounts.Mount {
            private var released = false
            private fun alive() { if (!up || born != epoch) throw IOException("USB transfer failed") }
            override fun open(): Long { alive(); if (missing) throw IOException("USB file unavailable"); openFiles++; return 7 }
            override fun size(file: Long): Long { alive(); return data.size.toLong() }
            override fun read(file: Long, offset: Long, buffer: ByteArray, length: Int): Int {
                alive()
                if (lostTransfers > 0) { lostTransfers--; throw IOException("NTFS read failed") }
                val count = minOf(length, data.size - offset.toInt()); data.copyInto(buffer, 0, offset.toInt(), offset.toInt() + count); return count
            }
            override fun close(file: Long) { openFiles-- }
            override fun release() { if (!released) { released = true; held-- } }
        }
        override fun mount(): UsbMounts.Mount { if (!up) throw IOException("USB access stopped"); mounts++; held++; return Volume(epoch) }
        override fun reconnect(stale: UsbMounts.Mount): Boolean {
            if (up && (stale as Volume).born != epoch) return true
            if (up) return lostTransfers >= 0 && !missing
            refuse?.let { throw IOException(it) }
            reconnects++; epoch++; up = true; return true
        }
    }
    private val bytes = ByteArray(100) { it.toByte() }
    private fun StreamSource.Reader.at(offset: Long): Byte = ByteArray(4).also { assertEquals(4, read(offset, it, 4)) }[0]

    @Test fun aFilePlayedOnContinuesAfterTheConnectionEnded() {
        val disk = Disk(bytes); val source = UsbFileSource(disk)
        val video = source.open(); val audio = source.open()
        assertEquals(10.toByte(), video.at(10))
        disk.up = false
        assertEquals(20.toByte(), video.at(20))
        // The other reader finds the disk connected already.
        assertEquals(30.toByte(), audio.at(30))
        assertEquals(1, disk.reconnects)
        assertEquals("both readers share the one mounted again", 2, disk.mounts)
        video.close(); audio.close(); source.close(); source.close()
        assertEquals(0, disk.held)
    }

    @Test fun openingAFileConnectsTheDiskAgain() {
        val disk = Disk(bytes); val source = UsbFileSource(disk)
        disk.up = false
        assertEquals(5.toByte(), source.open().at(5))
        assertEquals(1, disk.reconnects)
    }

    @Test fun theReasonIsReportedWhenTheDiskStaysAway() {
        val disk = Disk(bytes); val source = UsbFileSource(disk); val reader = source.open()
        disk.up = false; disk.refuse = UsbClaimPolicy.BUSY_EJECT
        assertEquals(UsbClaimPolicy.BUSY_EJECT, assertThrows(IOException::class.java) { reader.at(0) }.message)
        // It comes back later: the same reader goes on.
        disk.refuse = null
        assertEquals(1.toByte(), reader.at(1))
        source.close(); assertEquals(0, disk.held)
    }

    @Test fun aMissingFileIsNotTriedAgain() {
        val disk = Disk(bytes); disk.missing = true
        assertEquals("USB file unavailable", assertThrows(IOException::class.java) { UsbFileSource(disk) }.message)
        assertEquals(1, disk.mounts); assertEquals(0, disk.held); assertEquals(0, disk.reconnects)
    }

    @Test fun oneLostTransferIsRepeatedOnceOnly() {
        val disk = Disk(bytes); val source = UsbFileSource(disk); val reader = source.open()
        disk.lostTransfers = 1
        assertEquals(40.toByte(), reader.at(40))
        disk.lostTransfers = 2
        assertThrows(IOException::class.java) { reader.at(40) }
        assertEquals(0, disk.lostTransfers)
        source.close(); assertEquals(0, disk.held)
    }

    @Test fun anotherFileUnderTheSameNameIsNotReadOn() {
        val disk = Disk(bytes); val source = UsbFileSource(disk); val reader = source.open()
        disk.up = false; disk.data = ByteArray(50)
        assertEquals("USB storage unavailable", assertThrows(IOException::class.java) { reader.at(10) }.message)
        source.close(); assertEquals(0, disk.held)
    }

    @Test fun aClosedSourceStaysClosed() {
        val disk = Disk(bytes); val source = UsbFileSource(disk); val reader = source.open()
        source.close(); disk.up = false
        assertThrows(IllegalStateException::class.java) { reader.at(0) }
        assertThrows(IllegalStateException::class.java) { source.open() }
        assertEquals(0, disk.reconnects)
    }
}
