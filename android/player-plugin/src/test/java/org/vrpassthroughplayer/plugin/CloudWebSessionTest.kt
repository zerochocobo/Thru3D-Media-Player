package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class CloudWebSessionTest {
    private val mobile = "https://yun.139.com/w/"
    private val personal = "https://personal-bj-njs.yun.139.com/hcy/file/list"
    private val bitqiu = "https://pan.bitqiu.com"
    private val headers = mapOf("authorization" to "Basic aBc+/Q==", "Origin" to "https://yun.139.com")

    @Test fun officialLoginAndDriveMustBelongToTheSelectedProvider() {
        assertTrue(CloudWebNavigation.allowed("https://wap.cmpassport.com/login", CloudDrive.MOBILE139, true))
        assertTrue(CloudWebNavigation.allowed("https://login.10086.cn/", CloudDrive.MOBILE139, true))
        assertTrue(CloudWebNavigation.allowed("$bitqiu/st-login", CloudDrive.BITQIU, true))
        for ((provider, domain) in listOf(CloudDrive.MOBILE139 to "yun.139.com", CloudDrive.BITQIU to "pan.bitqiu.com")) {
            for (page in listOf("http://$domain/", "https://$domain.xyz/", "https://x@$domain/", "https://$domain:9000/",
                "intent://$domain/", "https://pan.baidu.com/", "file:///login", "javascript:alert(1)", "about:blank")) {
                assertFalse(page, CloudWebNavigation.allowed(page, provider, true))
            }
        }
        assertFalse(CloudWebNavigation.allowed(mobile, CloudDrive.BITQIU, true))
        assertFalse(CloudWebNavigation.allowed(bitqiu, CloudDrive.MOBILE139, true))
    }

    @Test fun onlyPersonalDirectoryCanSupplyMobileAuthorization() {
        val s = CloudWebSession(CloudDrive.MOBILE139)
        assertEquals(mobile, s.start)
        s.driveRequest(personal, "POST", headers)
        assertNull(s.finish(mobile, "", ""))
        s.navigation(mobile)
        for (url in listOf("https://mail.10086.cn/hcy/file/list", "https://user-njs.yun.139.com/hcy/file/list",
            "$personal/other", personal.replace("https", "http"), personal.replace("139.com", "139.com.invalid"))) {
            s.driveRequest(url, "POST", headers)
            assertNull(url, s.finish(mobile, "", ""))
        }
        s.driveRequest(personal, "GET", headers)
        s.driveRequest(personal, "POST", headers + ("Origin" to "https://mail.10086.cn"))
        s.driveRequest(personal, "POST", headers + ("Referer" to "https://example.com/"))
        assertNull(s.finish(mobile, "", ""))
        s.driveRequest(personal, "POST", headers)
        val data = requireNotNull(s.finish(mobile, "other=value", ""))
        assertEquals(1, data.length())
        assertEquals("aBc+/Q==", data.getString("authorization"))
        assertNull(s.finish("https://login.10086.cn/", "", ""))
        s.navigation(mobile)
        assertNull(s.finish(mobile, "", ""))
        s.close()
        s.navigation(mobile)
        s.driveRequest(personal, "POST", headers)
        assertNull(s.finish(mobile, "authorization=Basic abc", ""))
    }

    @Test fun mobileCookieFallbackIsUnambiguousAndPreservesBase64() {
        val s = CloudWebSession(CloudDrive.MOBILE139)
        s.navigation(mobile)
        for (candidate in listOf("authorization=Basic%20aBc+/Q%3D%3D", "x=x; Authorization=Basic aBc+/Q==")) {
            assertEquals("aBc+/Q==", s.finish(mobile, candidate, "")?.getString("authorization"))
        }
        for (bad in listOf("unrelated=Basic abc", "authorization=Basic a; authorization=Basic b",
            "authorization=Bearer abc", "authorization=Basic a%0D%0AX", "authorization=Basic%2", "authorization=Basic a!b")) {
            assertNull(s.finish(mobile, bad, ""))
        }
    }

    @Test fun bitqiuAcceptsOnlyItsOwnVerifiedPageSession() {
        val s = CloudWebSession(CloudDrive.BITQIU)
        val cookie = "sid=fixture==; a.b=value"
        assertNull(s.finish(bitqiu, cookie, "WebView"))
        s.navigation(s.start)
        s.driveRequest("$bitqiu/user/getInfo", "POST", mapOf("user-platform" to "fixture-id"))
        s.driveRequest("$bitqiu/loginServer/login", "POST", mapOf("User-Platform" to "wrong"))
        s.driveRequest("https://other.bitqiu.com/user/getInfo", "POST", mapOf("User-Platform" to "wrong"))
        val data = requireNotNull(s.finish(bitqiu, cookie, "WebView"))
        assertEquals(3, data.length())
        assertEquals("fixture-id", data.getString("user_platform"))
        assertEquals(cookie, data.getString("cookie"))
        assertEquals("WebView", data.getString("user_agent"))
        for (invalid in listOf("", "incomplete", "x=1\r\nCookie: y", "a=" + "x".repeat(16384))) {
            assertNull(s.finish(bitqiu, invalid, "WebView"))
        }
        assertNull(s.finish(mobile, cookie, "WebView"))
        s.navigation("https://passport.stnts.com/")
        assertNull(s.finish(bitqiu, cookie, "WebView"))
        s.close()
        assertNull(s.finish(bitqiu, cookie, "WebView"))
    }
}
