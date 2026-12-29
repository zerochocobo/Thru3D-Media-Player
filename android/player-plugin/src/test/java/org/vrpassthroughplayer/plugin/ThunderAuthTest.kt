package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ThunderAuthTest {
    @Test fun nestedFolderAndVideoReachTheLibraryWithoutPuttingNamesInDiagnostics() {
        val parent = "/private-series"
        val client = OpenListBackend.Client("/12345678-1234-1234-1234-123456789abc", CloudDrive.THUNDER, "outer-id",
            call = { _, route, body ->
                assertEquals("/directory", route)
                assertEquals("outer-id", body!!.getString("folder_id"))
                assertEquals(parent, body.getString("path"))
                val items = JSONArray()
                for ((id, name, folder) in listOf(Triple("inner-id", "第一季", true), Triple("hidden-id", ".hidden", true),
                    Triple("file-id", "private-preview.mp4", false))) {
                    items.put(JSONObject().put("id", id).put("name", name).put("is_dir", folder))
                }
                JSONObject().put("data", JSONObject().put("total", -1).put("next_offset", -1)
                    .put("content", items).put("cache_hit", false))
            })
        val page = client.sizedPage(parent, 0, false, "source", 100)
        val entries = JSONArray(page.files.mapNotNull { CloudLibrary.directoryEntry("/account$parent", it, client) })
        assertEquals(2, entries.length())
        val child = entries.getJSONObject(0)
        assertTrue(child.getBoolean("container"))
        assertEquals("inner-id", child.getString("cloud_id"))
        assertEquals("/account$parent/第一季", child.getString("id"))
        assertEquals("thunder_list depth=1 offset=0 rows=3 folders=2 listed_folders=1 listed_videos=1 more=false freshness=fresh",
            CloudDiagnostics.thunderPage(1, 0, page, entries))
    }

    @Test fun playbackUsesExistingIdentityBoundProxy() {
        val client = OpenListBackend.Client("/12345678-1234-1234-1234-123456789abc", CloudDrive.THUNDER,
            stream = { error("Generic proxy loses the upstream gateway error") }, call = { method, route, body ->
                assertEquals("POST", method); assertEquals("/archive-stream", route)
                assertEquals("/目录/movie.mkv", body!!.getString("path"))
                assertEquals("file-id", body.getString("id")); assertEquals(100L, body.getLong("size"))
                JSONObject().put("data", JSONObject().put("stream", "http://127.0.0.1:1234/bound"))
            })
        assertEquals("http://127.0.0.1:1234/bound", client.resolve(CloudFile("movie.mkv", false, 100,
            "/目录/movie.mkv", objectId = "file-id")).url)
    }
    @Test fun betaProviderIsPublicButSeparateFromOAuth() {
        assertTrue(CloudDrive.PROVIDERS.containsKey(CloudDrive.THUNDER))
        assertFalse(CloudDrive.TRIAL_PROVIDERS.containsKey(CloudDrive.THUNDER))
        assertTrue(OpenListBackend.supported(CloudDrive.THUNDER))
        assertEquals("迅雷云盘（测试版）", CloudDrive.providerName(CloudDrive.THUNDER))
        assertFalse(OpenListAuth.supported(CloudDrive.THUNDER))
        assertEquals(100, CloudPaging.defaultSize(CloudDrive.THUNDER))
        assertEquals("[\"name_asc\",\"name_desc\",\"source\"]", CloudLibrary.sortOrders(CloudDrive.THUNDER).toString())
        assertEquals("source", CloudLibrary.effectiveOrder(CloudDrive.THUNDER, "size_desc"))
    }
    @Test fun browseUsesSupportedSizesAndNameOrderAcrossFoldersAndContinuation() {
        val requests = mutableListOf<JSONObject>()
        val client = OpenListBackend.Client("/12345678-1234-1234-1234-123456789abc", CloudDrive.THUNDER,
            call = { method, route, body ->
                assertEquals("POST", method); assertEquals("/directory", route)
                requests.add(body!!)
                assertEquals("name_asc", body.getString("order"))
                val size = body.getInt("page_size")
                assertTrue(size in listOf(48, 100))
                JSONObject().put("data", JSONObject().put("total", -1).put("next_offset", body.getInt("offset") + size)
                    .put("content", org.json.JSONArray().put(JSONObject().put("id", "file-id").put("name", "movie.mp4").put("is_dir", false))))
            })
        val order = CloudLibrary.effectiveOrder(CloudDrive.THUNDER, "name_asc")
        val oldRequest = runCatching { client.sizedPage("/", 0, false, order, 200) }.exceptionOrNull()
        assertTrue(oldRequest is IllegalArgumentException && oldRequest.message!!.contains("page size"))
        assertTrue(requests.isEmpty())
        for ((path, offset) in listOf("/" to 0, "/Folder" to 0, "/Folder" to 100)) {
            val page = client.sizedPage(path, offset, false, order, 100)
            assertEquals(100, page.pageSize); assertEquals(offset + 100, page.nextOffset)
            assertEquals("movie.mp4", page.files.single().name)
            assertEquals(path, requests.last().getString("path"))
        }
        assertEquals(48, client.sizedPage("/Folder", 0, false, order, 48).pageSize)
    }
    @Test fun challengeContinuesSameDeviceAndCannotCarryIntoAnotherAccount() {
        val requests = mutableListOf<JSONObject>()
        val auth = ThunderAuth { body, _ ->
            requests.add(body)
            JSONObject().put("device_id", body.getString("device_id")).put("challenge",
                JSONObject().put("kind", "review").put("url", "https://i.xunlei.com/xlcaptcha/android.html"))
        }
        auth.login("first", "password-one")
        auth.verified(JSONObject().put("credit_key", "fixture-credit"))
        auth.login("first", "password-one")
        assertEquals("fixture-credit", requests.last().getString("credit_key"))
        auth.login("second", "password-two")
        assertEquals("", requests.last().getString("credit_key"))
        assertEquals(requests.first().getString("device_id"), requests.last().getString("device_id"))
        auth.close()
        assertTrue(runCatching { auth.login("second", "password-two") }.isFailure)
    }
    @Test fun persistedCredentialDropsUsernamePasswordAndUnknownFields() {
        val value = ThunderAuth.credential(JSONObject().put("refresh_token", "fixture-refresh")
            .put("device_id", "a".repeat(32)).put("username", "must-not-persist-user")
            .put("password", "must-not-persist").put("access_token", "transient"))
        assertFalse(value.has("username")); assertFalse(value.has("password")); assertFalse(value.has("access_token"))
        assertTrue(ThunderAuth.allowed("https://i.xunlei.com/xlcaptcha/android.html"))
        for (url in listOf("http://i.xunlei.com/", "https://i.xunlei.com.evil.invalid/", "https://name@i.xunlei.com/", "https://i.xunlei.com:8443/"))
            assertFalse(ThunderAuth.allowed(url))
    }
    @Test fun closedSessionRejectsLateSuccessfulLogin() {
        lateinit var auth: ThunderAuth
        auth = ThunderAuth { body, _ ->
            auth.close()
            JSONObject().put("device_id", body.getString("device_id")).put("credential", JSONObject())
        }
        assertTrue(runCatching { auth.login("fixture", "fixture-password") }.isFailure)
    }
    @Test fun verificationTraceKeepsAddressShapeButNoValues() {
        val callback = ThunderLoginTrace.describe("xlaccsdk01://xunlei.com/callback?state=harbor&captcha_token=secret-token#x=secret-frag")
        assertEquals("url=xlaccsdk01://xunlei.com/callback q=state,captcha_token f=x", callback)
        val page = ThunderLoginTrace.describe("https://i.xunlei.com/xlcaptcha/android.html?creditkey=secret-credit")
        assertEquals("url=https://i.xunlei.com/xlcaptcha/android.html q=creditkey f=-", page)
        assertEquals("url=about:opaque", ThunderLoginTrace.describe("about:blank"))
        assertEquals("url=none", ThunderLoginTrace.describe(null))
        for (text in listOf(callback, page)) assertFalse(text.contains("secret"))
    }
}
