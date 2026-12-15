package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

class DrawingExportTest {
    @get:Rule val folder = TemporaryFolder()

    private val name = "drawing-0123456789abcdef0123456789abcdef.glb"
    private val bytes = ByteBuffer.allocate(48).order(ByteOrder.LITTLE_ENDIAN)
        .putInt(0x46546c67).putInt(2).putInt(48).putInt(28).putInt(0x4e4f534a)
        .put("""{"asset":{"version":"2.0"}} """.toByteArray()).array()

    @Test fun onlyPrivateStagingFilesCanBePublished() {
        val drawings = folder.newFolder("doodles")
        val good = File(drawings, name).apply { writeBytes(bytes) }
        assertEquals(good.canonicalFile, DrawingExport.source(folder.root, good.path))
        for (path in listOf("saved.glb", "draft", "../$name", "drawing-abc.glb")) {
            val other = File(drawings, path).apply { writeBytes(bytes) }
            assertNull(DrawingExport.source(folder.root, other.path))
        }
    }

    @Test fun rejectDamagedOrPartialExports() {
        val file = File(folder.newFolder("doodles"), name)
        assertNull(DrawingExport.source(folder.root, file.path))
        for (offset in listOf(0,4,8,12,16)) {
            file.writeBytes(bytes.clone().also { it[offset] = 1 })
            assertNull(DrawingExport.source(folder.root, file.path))
        }
        file.writeBytes(bytes.copyOf(40))
        assertNull(DrawingExport.source(folder.root, file.path))
    }
}
