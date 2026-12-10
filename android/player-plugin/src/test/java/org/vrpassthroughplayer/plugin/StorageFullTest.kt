package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files

/** PC3S99N2: a full disk refused the player's own certificate cache and every local open said "file not found". */
class StorageFullTest {
    @Test fun aRefusedWriteIsNamedStorageFull() {
        val refused = FileNotFoundException("/data/user/0/app/cache/mpv-system-ca.pem.tmp: open failed: ENOSPC (No space left on device)")
        assertEquals("storage_full", PlaybackFailure.from(refused, "resolving").reason)
        assertEquals("storage_full", PlaybackFailure.from(IllegalStateException("wrapped", java.io.IOException("No space left on device")), "opening").reason)
        assertEquals("not_found", PlaybackFailure.from(FileNotFoundException("/sdcard/a.mp4: open failed: ENOENT"), "resolving").reason)
    }

    @Test fun onlyRemoteAddressesNeedTheCertificateFile() {
        assertTrue(MpvTlsTrust.needsCa("https://example.com/a.mp4"))
        assertTrue(MpvTlsTrust.needsCa("http://192.168.1.5:8096/a.mkv"))
        assertFalse(MpvTlsTrust.needsCa("http://127.0.0.1:41234/stream/x"))
        assertFalse(MpvTlsTrust.needsCa("http://localhost:8790/x"))
        assertFalse(MpvTlsTrust.needsCa("/storage/emulated/0/Movies/a.mp4"))
        assertFalse(MpvTlsTrust.needsCa("fd://42"))
        assertFalse(MpvTlsTrust.needsCa("/proc/self/fd/42"))
    }

    @Test fun aWrittenCertificateFileIsReusedForAWeek() {
        val dir = Files.createTempDirectory("ca").toFile()
        try {
            val file = File(dir, "mpv-system-ca.pem")
            assertFalse(MpvTlsTrust.reusable(file, System.currentTimeMillis()))
            file.writeText("-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n")
            val now = file.lastModified()
            assertTrue(MpvTlsTrust.reusable(file, now + 60_000))
            assertFalse(MpvTlsTrust.reusable(file, now + 8L * 24 * 60 * 60 * 1000))
            file.writeText("partial")
            assertFalse(MpvTlsTrust.reusable(file, file.lastModified()))
        } finally { dir.deleteRecursively() }
    }

    @Test fun storageLineGivesFreeSpaceAndLargestOwnFolders() {
        val dir = Files.createTempDirectory("usage").toFile()
        try {
            val cache = File(dir, "cache").apply { mkdirs() }
            File(cache, "thumbs").mkdirs(); File(cache, "thumbs/private-name.jpg").writeBytes(ByteArray(3 * 1024 * 1024))
            File(cache, "small").mkdirs(); File(cache, "small/a").writeBytes(ByteArray(10))
            File(cache, "loose-user-file.bin").writeBytes(ByteArray(2 * 1024 * 1024))
            val line = StorageUsage.line(dir, listOf("cache" to cache))
            assertTrue(line, line.startsWith("Storage: data_free_mb="))
            assertTrue(line, "cache_mb=5" in line)
            assertTrue(line, "largest_mb: cache/thumbs=3" in line)
            assertFalse(line, "private-name" in line || "loose-user-file" in line || "small" in line)
            // A walk cut short says so instead of stalling.
            assertTrue(StorageUsage.line(dir, listOf("cache" to cache), maxEntries = 2).contains("+"))
        } finally { dir.deleteRecursively() }
    }
}
