package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.URI

class CloudWebSessionMountTest {
    private val providers = mapOf(CloudDrive.BITQIU to "BitQiuPlayer", CloudDrive.MOBILE139 to "Mobile139Player")
    private val mount = "/12345678-1234-1234-1234-123456789abc"
    private fun session(provider: String) = if (provider == CloudDrive.BITQIU)
        JSONObject().put("cookie", "sid=fixture; value=abc==").put("user_agent", "WebView/1").put("user_platform", "device-id")
    else JSONObject().put("authorization", "Basic fixture==")

    @Test fun mountVerifiesRootAndRetainsOnlyDriverFields() {
        for ((provider, driver) in providers) {
            assertTrue(CloudDrive.PROVIDERS.containsKey(provider))
            assertTrue(OpenListBackend.supported(provider))
            assertFalse(OpenListAuth.supported(provider))
            val routes = mutableListOf<String>()
            var attempted = ""
            val input = session(provider).put("password", "must-not-save").put("other", "must-not-save")
            val account = OpenListBackend.createWebSession(provider, input) { method, route, body ->
                routes.add(route)
                assertEquals("POST", method)
                val request = requireNotNull(body)
                when (route) {
                    "/create" -> {
                        attempted = request.getString("mount_path")
                        assertEquals(driver, request.getString("driver"))
                        assertFalse(request.toString().contains("must-not-save"))
                        val fields = JSONObject(request.getString("addition"))
                        val expected = session(provider)
                        assertEquals(expected.length(), fields.length())
                        expected.keys().forEach { key -> assertEquals(expected.getString(key), fields.getString(key)) }
                        JSONObject().put("data", JSONObject().put("id", 17))
                    }
                    "/directory" -> {
                        assertEquals(attempted, request.getString("mount"))
                        assertEquals("/", request.getString("path"))
                        assertEquals("source", request.getString("order"))
                        JSONObject().put("data", JSONObject().put("total", 0).put("next_offset", -1).put("content", JSONArray()))
                    }
                    else -> throw AssertionError(route)
                }
            }
            assertEquals(listOf("/create", "/directory"), routes)
            assertEquals(setOf("provider", "mount", "core_id"), account.keys().asSequence().toSet())
            assertEquals(attempted, account.getString("mount"))
            assertEquals(provider, account.getString("provider"))
            assertEquals(17, account.getInt("core_id"))
            assertFalse(OpenListBackend.client(JSONObject(account.toString())).canDelete)
        }
    }

    @Test fun rootFailureDiscardsOnlyThePendingMountAndReturnsSafeCode() {
        for (provider in providers.keys) {
            val routes = mutableListOf<String>()
            val error = assertThrows(CloudLoginFailure::class.java) {
                OpenListBackend.createWebSession(provider, session(provider)) { _, route, _ ->
                    routes.add(route)
                    when (route) {
                        "/create" -> JSONObject().put("data", JSONObject().put("id", 17))
                        "/directory" -> CloudDiagnostics.checkCore(JSONObject().put("code", 401)
                            .put("error_reason", "cloud_login_required").put("error_detail", "private user data"), route)
                        "/delete?id=17" -> JSONObject()
                        else -> throw AssertionError(route)
                    }
                }
            }
            assertEquals(listOf("/create", "/directory", "/delete?id=17"), routes)
            assertEquals("cloud_login_required", error.reason)
            assertEquals("AUTH-ROOT LOGIN API 401", error.code)
            assertNull(error.cause)
        }
    }

    @Test fun malformedOrMismatchedSessionsNeverReachTheCore() {
        for ((provider, input) in listOf(
            CloudDrive.BITQIU to session(CloudDrive.MOBILE139),
            CloudDrive.BITQIU to session(CloudDrive.BITQIU).put("cookie", "sid=fixture\r\nCookie: other"),
            CloudDrive.BITQIU to session(CloudDrive.BITQIU).put("user_platform", JSONObject.NULL),
            CloudDrive.MOBILE139 to session(CloudDrive.BITQIU),
            CloudDrive.MOBILE139 to JSONObject().put("authorization", " "),
            CloudDrive.MOBILE139 to JSONObject().put("authorization", "Basic fixture\nx-other: bad"),
            CloudDrive.OPEN115 to session(CloudDrive.MOBILE139)
        )) {
            val error = assertThrows(CloudLoginFailure::class.java) {
                OpenListBackend.createWebSession(provider, input) { _, route, _ -> throw AssertionError(route) }
            }
            assertEquals("AUTH-CREDENTIAL", error.code)
        }
        val detail = CloudDiagnostics.sanitize("Os_SSo_Sid=private1; RMKEY=private2\nuser-platform: private3\n" +
            JSONObject().put("addition", JSONObject().put("authorization", "Basic private4").toString()))
        assertFalse(detail.contains("private"))
    }

    @Test fun directoryListsBySourceOrNameAndCannotSearchOrWrite() {
        for ((provider, size) in mapOf(CloudDrive.BITQIU to 48, CloudDrive.MOBILE139 to 100)) {
            assertEquals(0, CloudLibrary.searchScopes(provider).length())
            assertEquals("[\"name_asc\",\"name_desc\",\"source\"]", CloudLibrary.sortOrders(provider).toString())
            assertEquals("source", CloudLibrary.effectiveOrder(provider, "size_desc"))
            assertEquals("name_desc", CloudLibrary.effectiveOrder(provider, "name_desc"))
            var asked = ""
            assertEquals(100, CloudPaging.size(provider, 100))
            assertFalse(CloudPaging.direct(provider))
            val client = OpenListBackend.Client(mount, provider, "parent-id") { method, route, body ->
                assertEquals("POST", method)
                assertEquals("/directory", route)
                assertEquals("parent-id", body!!.getString("folder_id"))
                assertEquals("/folder", body.getString("path"))
                assertEquals(size, body.getInt("offset"))
                assertEquals(size, body.getInt("page_size"))
                asked = body.getString("order")
                val item = JSONObject().put("name", "movie.mp4").put("id", "file-id").put("size", 2000)
                    .put("is_dir", false).put("can_rename", true).put("can_delete", true)
                JSONObject().put("data", JSONObject().put("total", size + 1).put("next_offset", -1).put("content", JSONArray().put(item)))
            }
            val file = client.sizedPage("/folder", size, false, "source", 0).files.single()
            assertEquals("file-id", file.objectId)
            assertEquals("source", asked)
            client.sizedPage("/folder", size, false, "name_asc", 0)
            assertEquals("name_asc", asked)
            assertFalse(client.canDelete || client.canRename || file.canDelete || file.canRename)
            assertThrows(IllegalArgumentException::class.java) { client.sizedPage("/", 0, false, "source", 101) }
            assertThrows(IllegalArgumentException::class.java) { client.orderedPage("/", 0, false, "modified_desc") }
            assertThrows(IllegalArgumentException::class.java) { client.search("/", "test", "current", "all", "", false) }
            assertThrows(IllegalArgumentException::class.java) { client.resolveSearch("/", "token") }
            assertThrows(IllegalStateException::class.java) { client.remove(file.id, file) }
            assertThrows(IllegalStateException::class.java) { client.rename(file.id, file, "new.mp4") }
        }
    }

    @Test fun historyOpensWithoutCachedIdsThenReusesTheVerifiedStream() {
        for (provider in providers.keys) {
            var requests = 0
            val client = OpenListBackend.Client(mount, provider, stream = { error("unexpected generic path lookup") }) { _, route, body ->
                assertEquals("/archive-stream", route)
                assertEquals("/folder/movie.mp4", body!!.getString("path"))
                if (++requests == 1) {
                    assertTrue(body.getBoolean("resolve_path"))
                    assertEquals("", body.getString("id"))
                } else {
                    assertEquals("file-id", body.getString("id"))
                    assertEquals(2000, body.getInt("size"))
                }
                JSONObject().put("data", JSONObject().put("stream", "http://127.0.0.1:9999/lease/$requests")
                    .put("name", "movie.mp4").put("size", 2000).put("id", "file-id"))
            }
            val file = client.findArchiveForPlayback("/folder/movie.mp4", null, resolvePath = true)
            val link = client.resolve(file)
            assertEquals("http://127.0.0.1:9999/lease/1", link.url)
            assertTrue(link.headers(URI(link.url)).isEmpty())
            assertEquals("http://127.0.0.1:9999/lease/2", client.resolve(file).url)
            assertEquals(2, requests)
        }
    }
}
