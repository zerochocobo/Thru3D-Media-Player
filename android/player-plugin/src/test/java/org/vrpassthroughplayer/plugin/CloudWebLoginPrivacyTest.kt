package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class CloudWebLoginPrivacyTest {
    @Test fun baiduSignsInPrivatelySoAnotherAccountCanBeBound() {
        assertTrue(CloudWebLogin.signsInPrivately(CloudDrive.BAIDU))
    }

    @Test fun otherDrivesKeepTheBrowserSignIn() {
        for (provider in listOf(CloudDrive.OPEN115, CloudDrive.ONEDRIVE, CloudDrive.ALIYUN, CloudDrive.QUARK, CloudDrive.OPEN123))
            assertFalse(provider, CloudWebLogin.signsInPrivately(provider))
    }
}
