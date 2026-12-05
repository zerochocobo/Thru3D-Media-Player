package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GaussianModelKindsTest {
    @Test
    fun gaussianModelsAreListedAndUseViewerImport() {
        for (name in listOf("room.PLY", "room.compressed.ply", "room.splat", "room.SPZ", "room.sog")) {
            val extension = name.substringAfterLast('.').lowercase()
            assertTrue(name, MediaKinds.listedFileName(name))
            assertEquals(name, "scene", MediaKinds.fileNameKind(name))
            assertTrue(name, extension in SceneFileImport.props)
            assertFalse(name, extension in SceneFileImport.extensions)
        }
    }
}
