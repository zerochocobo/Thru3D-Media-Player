package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class Client115Test {
    private val client = CloudDrive.CLIENT115

    @Test fun hiddenAccessIsBoundToRunningPlayerAndMount() {
        val sessions = Hidden115Sessions()
        val one = Hidden115Sessions.Access("a", "first", "owner1")
        val two = Hidden115Sessions.Access("b", "second", "owner2")
        sessions.opened(one)
        sessions.opened(two)
        repeat(3) { assertEquals(one, sessions.current("a", "first")) }
        assertNull(sessions.current("b", "first"))
        assertNull(sessions.current("a", "replacement"))
        assertNull(Hidden115Sessions().current("a", "first"))
        sessions.locking(one)
        assertTrue(sessions.current("a", "first")!!.locking)
        assertEquals(two, sessions.current("b", "second"))
        sessions.locked(one)
        assertNull(sessions.current("a", "first"))
        val newAccess = one.copy(owner = "owner3")
        sessions.opened(newAccess)
        sessions.locked(one)
        assertEquals(newAccess, sessions.current("a", "first"))
        assertEquals(setOf(two, newAccess), sessions.drain().toSet())
        assertNull(sessions.current("b", "second"))
        assertTrue(sessions.drain().isEmpty())
    }

    @Test fun relockCancelsOnlyCopiesUsingThatUnlockBeforeTheServerReplies() {
        val sessions = Hidden115Sessions()
        val one = Hidden115Sessions.Access("a", "/one", "session-one")
        val two = Hidden115Sessions.Access("b", "/two", "session-two")
        sessions.opened(one)
        sessions.opened(two)
        val upload = CloudCancellation()
        val browse = CloudCancellation()
        val finished = CloudCancellation()
        var cancelled = 0
        upload.attachAction { cancelled++ }
        sessions.withCopy(one, finished) { finished.checkActive() }
        sessions.withCopy(two, browse) {
            sessions.withCopy(one, upload) {
                sessions.locking(one)
                assertTrue(upload.cancelled)
                assertEquals(1, cancelled)
                assertFalse(browse.cancelled)
                assertFalse(finished.cancelled)
            }
            assertThrows(IllegalStateException::class.java) {
                sessions.withCopy(one, CloudCancellation()) { fail("stale copy ran") }
            }
            sessions.drain()
            assertTrue(browse.cancelled)
            assertEquals(1, cancelled)
        }
    }

    @Test fun copyDestinationIsPrivateAndBoundToOneUnlock() {
        val sessions = Hidden115Sessions()
        val access = Hidden115Sessions.Access("a", "/one", "session-one")
        val endpoint = CopyEndpoint("a", "115", client, "/one", access = access)
        val locked = CopyEndpoint("a", "115", client, "/one")
        assertFalse(endpoint.validFor(sessions))
        sessions.opened(access)
        assertTrue(endpoint.validFor(sessions))
        assertFalse(locked.validFor(sessions))
        val page = OpenListBackend.hiddenCopyFolders(access, "/Movies", "123", 5) { request ->
            assertEquals("copy_folders", request.getString("action"))
            assertEquals(access.owner, request.getString("owner"))
            assertEquals("123", request.getString("id"))
            assertEquals(5, request.getInt("offset"))
            assertFalse(request.has("key"))
            val rows = JSONArray().put(JSONObject().put("id", "9007199254740999").put("name", "hidden").put("hidden", true))
                .put(JSONObject().put("id", "33").put("name", "public").put("hidden", false))
            JSONObject().put("data", JSONObject().put("items", rows).put("next", 7))
        }
        assertEquals(7, page.nextOffset)
        assertEquals("9007199254740999", page.entries.getJSONObject(0).getString("folder"))
        assertEquals("/Movies/hidden", page.entries.getJSONObject(0).getString("path"))
        assertTrue(page.entries.getJSONObject(0).getBoolean("hidden"))
        assertFalse(page.entries.getJSONObject(1).getBoolean("hidden"))
        assertFalse(page.entries.toString().contains(access.owner))
        val account = JSONObject().put("mount", access.mount).put("provider", client).put("id", access.account)
        assertEquals(access.owner, OpenListBackend.copyTarget(account, "/", "", "film.mp4", access).getString("owner"))
        assertFalse(OpenListBackend.copyTarget(account, "/", "", "film.mp4").has("owner"))
        assertThrows(IllegalArgumentException::class.java) {
            OpenListBackend.copyTarget(account, "/", "", "film.mp4", access.copy(mount = "/two"))
        }
        sessions.locking(access)
        assertFalse(endpoint.validFor(sessions))
        sessions.locked(access)
        assertTrue(locked.validFor(sessions))
        sessions.opened(access.copy(owner = "session-two"))
        assertFalse(endpoint.validFor(sessions))
    }

    @Test fun visibleVideoUsesTheSameUriAndPrivatePlaybackNeverPublishesATitle() {
        val access = Hidden115Sessions.Access("drive-a", "/one", "session-one")
        val sessions = Hidden115Sessions()
        sessions.opened(access)
        val data = JSONObject().put("stream", "http://127.0.0.1:12345/stream")
            .put("size", 987L).put("name", "Private.mp4")
        val anonymous = Unlocked115Video(access, data)
        assertTrue(anonymous.uri.startsWith("cloud://hidden115-"))
        assertFalse(anonymous.selection().has("title"))
        assertNotEquals(anonymous.uri, Unlocked115Video(access, data).uri)
        val remote = "/电影 #1/Private.mp4"
        data.put("public_path", remote)
        val visible = Unlocked115Video(access, data)
        assertEquals(CloudPaths.uri("/drive-a$remote"), visible.uri)
        assertEquals("Private.mp4", visible.selection().getString("title"))
        assertEquals(2, visible.selection().length())
        val replay = Unlocked115Video.replay(access, remote) {
            assertEquals("replay", it.getString("action"))
            assertEquals(access.owner, it.getString("owner"))
            assertEquals(access.mount, it.getString("mount"))
            assertEquals(remote, it.getString("id"))
            data
        }
        assertEquals(visible.uri, replay.uri)
        assertTrue(replay.usable(sessions))
        assertThrows(IllegalArgumentException::class.java) {
            Unlocked115Video.replay(access, "/other/Private.mp4") { data }
        }
        assertThrows(IllegalArgumentException::class.java) {
            Unlocked115Video(access, data.put("public_path", "/../Private.mp4"))
        }
        assertThrows(IllegalArgumentException::class.java) {
            Unlocked115Video.replay(access, remote) { data.put("public_path", "") }
        }
        sessions.locking(access)
        assertFalse(anonymous.usable(sessions))
        sessions.opened(access.copy(owner = "session-two"))
        assertFalse(replay.usable(sessions))
    }

    @Test fun separateLoginAndMount() {
        assertEquals("115 Client", CloudDrive.PROVIDERS[client])
        assertFalse(client in CloudDrive.TRIAL_PROVIDERS)
        assertTrue(OpenListBackend.supported(client))
        assertFalse(OpenListAuth.supported(client))
        assertFalse(OpenListBackend.supported(CloudDrive.P115))
        assertTrue(CloudWebNavigation.allowed("https://aq.115.com/index/login", client, true))
        assertFalse(CloudWebNavigation.allowed("https://115.com.other.invalid/", client, true))
        assertFalse(CloudWebNavigation.allowed("http://115.com/", client, true))
        val calls = mutableListOf<String>()
        val mount = OpenListBackend.create115Client("UID=a; CID=b; SEID=c; ignored=x; KID=d") { _, route, body ->
            calls += route
            val input = requireNotNull(body)
            when (route) {
                "/create" -> {
                    assertEquals("115 Client", input.getString("driver"))
                    val addition = JSONObject(input.getString("addition"))
                    assertEquals("UID=a; CID=b; SEID=c; KID=d", addition.getString("cookie"))
                    assertEquals("0", addition.getString("root_folder_id"))
                    JSONObject().put("data", JSONObject().put("id", 14))
                }
                "/list115" -> JSONObject().put("data", JSONObject().put("total",0).put("content",JSONArray()))
                else -> error("Unexpected route")
            }
        }
        assertEquals(listOf("/create","/list115"), calls)
        assertEquals(client, mount.getString("provider"))
        assertFalse(mount.toString().contains("SEID"))
        assertThrows(IllegalArgumentException::class.java) {
            OpenListBackend.create115Client("UID=a; CID=b; UID=c; SEID=d") { _,_,_ -> error("no mount") }
        }
    }

    @Test fun nativePagingAndPlaybackMatchOpen() {
        assertEquals(CloudLibrary.searchScopes(CloudDrive.OPEN115).toString(), CloudLibrary.searchScopes(client).toString())
        assertTrue(CloudPaging.direct(client))
        assertEquals(200, CloudPaging.size(client, 0))
        val routes = mutableListOf<String>()
        val driver = OpenListBackend.Client("/00000000-0000-0000-0000-000000000001",client) { _, route, body ->
            routes += route
            val record = JSONObject().put("name","demo.iso").put("id","123").put("size",1000)
                .put("is_dir",false).put("can_delete",true).put("can_rename",true)
            when (route) {
                "/list115" -> {
                    assertEquals("mixed_size_desc", body!!.getString("order"))
                    JSONObject().put("data",JSONObject().put("total",1).put("content",JSONArray().put(record)))
                }
                "/stat115" -> {
                    assertEquals("123",body!!.getString("id"))
                    JSONObject().put("data",record).put("stream","http://127.0.0.1:9999/test")
                }
                else -> error("Unexpected route")
            }
        }
        val file = driver.sizedPage("/",0,true,"mixed_size_desc",200).files.single()
        assertTrue(file.canDelete && file.canRename && driver.canDelete && driver.canRename)
        val target = driver.findForPlayback(file.id,file)
        assertEquals("http://127.0.0.1:9999/test",driver.resolveArchive(target).url)
        assertEquals(listOf("/list115","/stat115"),routes)
    }
}
