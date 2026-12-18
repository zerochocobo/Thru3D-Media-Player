package org.vrpassthroughplayer.plugin

import java.net.URI

internal object CloudWebNavigation {
    fun allowed(value: String, provider: String, mainFrame: Boolean): Boolean {
        if (OpenListAuth.supported(provider)) return OpenListAuth.allowed(value, provider, mainFrame)
        // Login bridge frames are initialized with about:blank before navigation.
        if (!mainFrame && value == "about:blank") return true
        val uri = runCatching { URI(value) }.getOrNull() ?: return false
        if (uri.scheme != "https" || uri.rawUserInfo != null || uri.port !in setOf(-1, 443)) return false
        fun within(domain: String) = CloudDrive.within(uri.host, domain)
        return when (provider) {
            CloudDrive.BITQIU -> within("bitqiu.com") || within("stnts.com")
            CloudDrive.MOBILE139 -> within("yun.139.com") || within("10086.cn") || within("cmpassport.com")
            CloudDrive.P115, CloudDrive.CLIENT115 -> within("115.com")
            CloudDrive.BAIDU -> within("baidu.com")
            else -> false
        }
    }
}
