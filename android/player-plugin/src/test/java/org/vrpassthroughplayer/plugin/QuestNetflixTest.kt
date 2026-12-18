package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class QuestNetflixTest {
    @Test fun requiresBothMajorVersions() {
        assertTrue(QuestNetflix.supportedVersions("74.0", "32"))
        assertTrue(QuestNetflix.supportedVersions("210.0.0.574.539", "158.0.0.43.14.1137530722"))
        assertFalse(QuestNetflix.supportedVersions("73.99", "158.0"))
        assertFalse(QuestNetflix.supportedVersions("210.0", "31.9"))
        assertFalse(QuestNetflix.supportedVersions(null, "32"))
        assertFalse(QuestNetflix.supportedVersions("74", "unknown"))
    }
}
