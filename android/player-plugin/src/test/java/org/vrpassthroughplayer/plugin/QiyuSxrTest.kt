package org.vrpassthroughplayer.plugin

import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

class QiyuSxrTest {
    /** Headers, a code segment from the start of the file and a data segment, then what is not loaded. */
    private fun library(code: Int = 7, dataAt: Long = 0x1200, sections: Int = 0): ByteArray {
        val headersEnd = 64 + 3 * 56
        val elf = ByteBuffer.allocate(headersEnd + 32 + 16 + sections).order(ByteOrder.LITTLE_ENDIAN)
        elf.putLong(32, 64).putLong(40, (headersEnd + 48 + sections).toLong()) // program and section headers
        elf.putShort(54, 56).putShort(56, 3).putShort(60, sections.toShort())
        fun segment(index: Int, type: Int, offset: Int, address: Long, length: Int) {
            val at = 64 + index * 56
            elf.putInt(at, type).putLong(at + 8, offset.toLong()).putLong(at + 16, address).putLong(at + 32, length.toLong())
        }
        segment(0, 1, 0, 0, headersEnd + 32)
        segment(1, 1, headersEnd + 32, dataAt, 16)
        segment(2, 2, headersEnd + 32, dataAt, 16) // PT_DYNAMIC, inside the data
        elf.put(headersEnd + 5, code.toByte())
        return elf.array()
    }

    @Test
    fun onlyWhatIsLoadedCounts() {
        val sha = QiyuSxr.loadedSha(library())
        assertEquals(64, sha.length)
        assertEquals(sha, QiyuSxr.loadedSha(library(sections = 40)))
        assertNotEquals(sha, QiyuSxr.loadedSha(library(code = 8)))
        assertNotEquals(sha, QiyuSxr.loadedSha(library(dataAt = 0x1300)))
    }

    @Test
    fun theLoadedRuntimeIsTheOneUsed() {
        fun maps(vararg paths: String) = paths.joinToString("") { "7000-8000 r-xp 00000000 fd:00 12   $it\n" }
        fun app(name: String) = "/data/app/$name-fr1O_-2aJM7Pau0JVqIg7A==/lib/arm64"
        val player = app("com.wapok.thru3d")
        val dex = "/data/app/runtime.not.in.use-x==/base.apk"
        for (name in listOf("org.freedesktop.monado.openxr_runtime.in_process",
                "org.freedesktop.monado.openxr_runtime.in_pav700a", "any.other.name")) {
            for (folder in listOf(app(name), app(name).replace("/app/", "/app/~~x-y==/"))) {
                val loaded = maps("/system/lib64/libsxrapi.so", "$player/libopenxr_loader.so", dex, "$folder/libopenxr_monado.so")
                assertEquals(folder, QiyuSxr.runtimeFolder(loaded) { it != player })
                assertEquals(name, QiyuSxr.packageName(folder))
            }
        }
        assertNull(QiyuSxr.runtimeFolder(maps("$player/libopenxr_loader.so", dex)) { it != player })
    }
}
