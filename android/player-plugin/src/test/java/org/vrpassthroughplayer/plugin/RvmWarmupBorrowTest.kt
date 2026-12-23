package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** A photo's cutout starts from the programs compiled for video, never from another model's or precision's. */
class RvmWarmupBorrowTest {
    @get:Rule val folder = TemporaryFolder()
    private val tag = "87f1ac2998db4e63"
    private fun cache(name: String, fill: Int, size: Int = 9000): File =
        File(folder.root, "mnn_rvm_$name.cache").apply { writeBytes(ByteArray(size) { fill.toByte() }) }

    @Test fun takesTheSameModelsProgramsFromAnotherSize() {
        val video = cache("320x320_fp16_$tag", 7)
        val photo = File(folder.root, "mnn_rvm_512x512_fp16_$tag.cache")
        RvmWarmup.borrow(photo)
        assertArrayEquals(video.readBytes(), photo.readBytes())
        assertEquals(2, folder.root.listFiles()!!.size)
    }

    @Test fun replacesAHeaderOnlyFile() {
        cache("320x320_fp16_$tag", 7)
        val photo = cache("512x512_fp16_$tag", 1, 100)
        RvmWarmup.borrow(photo)
        assertEquals(9000L, photo.length())
    }

    @Test fun neverMixesModelsPrecisionsOrModes() {
        cache("320x320_fp16_2adfdf45a4e594ba", 1)
        cache("320x320_fp32_$tag", 2)
        cache("320x320_fp16_${tag}_b2", 3)
        cache("384x384_fp16_$tag", 4, 100) // nothing compiled yet
        val photo = File(folder.root, "mnn_rvm_512x512_fp16_$tag.cache")
        RvmWarmup.borrow(photo)
        assertFalse(photo.exists())
    }

    @Test fun keepsItsOwnPrograms() {
        cache("320x320_fp16_$tag", 7)
        val photo = cache("512x512_fp16_$tag", 5)
        RvmWarmup.borrow(photo)
        assertEquals(5, photo.readBytes()[0].toInt())
    }
}
