package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File
import java.nio.file.Files

class ClipLengthTest {
    private fun box(type: String, long: Boolean = false, body: DataOutputStream.() -> Unit): ByteArray {
        val inside = ByteArrayOutputStream().also { DataOutputStream(it).body() }.toByteArray()
        return ByteArrayOutputStream().also { DataOutputStream(it).apply {
            writeInt(if (long) 1 else inside.size + 8); writeBytes(type)
            if (long) writeLong(inside.size + 16L)
            write(inside)
        } }.toByteArray()
    }
    private fun film(version: Int, scale: Int, length: Long): ByteArray =
        box("ftyp") { writeBytes("qt  ") } + box("wide") {} + box("mdat", long = version == 1) { write(ByteArray(5000)) } +
            box("moov") { write(box("mvhd") {
                writeInt(version shl 24)
                if (version == 1) { writeLong(7); writeLong(7); writeInt(scale); writeLong(length) }
                else { writeInt(7); writeInt(7); writeInt(scale); writeInt(length.toInt()) }
                write(ByteArray(80))
            }) }
    private fun saved(name: String, bytes: ByteArray, folder: String = "Movies/Thru3D", check: (File) -> Unit) {
        val root = Files.createTempDirectory("clip-length").toFile()
        try { val file = File(root, "$folder/$name"); file.parentFile!!.mkdirs(); file.writeBytes(bytes); check(file) } finally { root.deleteRecursively() }
    }

    @Test fun aLoopIsListedWithTheTimeItPlays() {
        saved("loop.mov", film(0, 384000, 422775)) { assertEquals(1100, ClipLength.shownMs(it, 2567)) }
        saved("loop.mp4", film(1, 1000, 180000)) { assertEquals(180000, ClipLength.shownMs(it, 184000)) }
    }

    @Test fun aLongClipTheGalleryHasNoLengthForGetsOne() =
        saved("loop.mov", film(0, 1000, 150000)) { assertEquals(150000, ClipLength.shownMs(it, 0)) }

    @Test fun everythingElseKeepsTheGallerysLength() {
        saved("film.mov", film(0, 1000, 1000), "Movies/Other") { assertEquals(2567, ClipLength.shownMs(it, 2567)) }
        saved("loop.mkv", film(0, 1000, 1000)) { assertEquals(2567, ClipLength.shownMs(it, 2567)) }
        saved("loop.mov", ByteArray(40)) { assertEquals(2567, ClipLength.shownMs(it, 2567)) }
        saved("loop.mov", film(0, 1000, 1000).copyOf(200)) { assertEquals(2567, ClipLength.shownMs(it, 2567)) }
        saved("loop.mov", film(0, 0, 1000)) { assertEquals(2567, ClipLength.shownMs(it, 2567)) }
        assertEquals(2567, ClipLength.shownMs(File("/none/Movies/Thru3D/gone.mov"), 2567))
    }
}
