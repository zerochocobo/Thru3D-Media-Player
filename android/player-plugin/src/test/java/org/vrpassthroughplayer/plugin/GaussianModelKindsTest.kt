package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GaussianModelKindsTest {
    @Test
    fun gaussianModelsAreListedAndAcceptedAsScenesAndProps() {
        for (name in listOf("room.PLY", "room.compressed.ply", "room.splat", "room.SPZ", "room.sog")) {
            val extension = name.substringAfterLast('.').lowercase()
            assertTrue(name, MediaKinds.listedFileName(name))
            assertEquals(name, "scene", MediaKinds.fileNameKind(name))
            assertTrue(name, MediaKinds.scene("https://example.test/$name?download=1#view"))
            assertTrue(name, extension in SceneFileImport.props)
            assertTrue(name, extension in SceneFileImport.extensions)
        }
    }

    @Test
    fun otherImportTypesStaySeparate() {
        assertTrue("jpg" in SceneFileImport.props)
        assertFalse("jpg" in SceneFileImport.extensions)
        assertTrue("unity3d" in SceneFileImport.extensions)
        assertFalse("unity3d" in SceneFileImport.props)
        for (extension in listOf("ksplat", "zip", "exe")) {
            assertFalse(extension in SceneFileImport.extensions)
            assertFalse(extension in SceneFileImport.props)
            assertFalse(MediaKinds.scene("room.splat.$extension"))
        }
    }
}
