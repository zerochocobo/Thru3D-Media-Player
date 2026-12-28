package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.json.JSONException
import org.junit.Assert.*
import org.junit.Test
import java.net.SocketTimeoutException
import org.vrpassthroughplayer.plugin.CloudLoginFailure.Stage

class CloudDiagnosticsTest {
    @Test fun stepsTheSystemLogNoLongerHoldsComeFromTheAppsOwnCopy() {
        // of one playback's steps only the cancel was still in the system log.
        CloudRequestTrail.keep("playback=7001 stage=worker_submit", 100.0)
        CloudRequestTrail.keep("playback=7001 stage=account", 101.0)
        CloudRequestTrail.keep("playback=7001 stage=cancel_requested", 138.0)
        CloudRequestTrail.keep("playback=7000 stage=publish", 50.0)
        val system = listOf("       138.000  1 2 I Thru3DCloud: playback=7001 stage=cancel_requested")
        val lines = CloudRequestTrail.merged(system, 90.0).lines().filter { "playback=700" in it }
        assertEquals(3, lines.size)
        assertTrue(lines[0].endsWith("kept I Thru3DCloud: playback=7001 stage=worker_submit"))
        assertTrue(lines[1].endsWith("playback=7001 stage=account"))
        assertEquals(system[0], lines[2])
        assertEquals(system[0], CloudRequestTrail.merged(system, 1e12)) // nothing kept is that recent
    }
    @Test fun loginDiagnosticKeepsTheFailedStageAndStatusWithoutRawData() {
        val reply = JSONObject().put("code", 500).put("message", "failed to get user ID; 13100000000 private-user")
        val mount = assertThrows(CloudLoginFailure::class.java) {
            CloudLoginFailure.at(Stage.SAVE) {
                CloudLoginFailure.at(Stage.MOUNT) { CloudDiagnostics.checkCore(reply, "/create") }
            }
        }
        assertEquals("AUTH-MOUNT PROFILE API 500", mount.code)
        assertNull(mount.cause)
        val root = CloudLoginFailure(Stage.ROOT, CloudFailure(detail = "private filename", apiCode = 500))
        assertEquals("AUTH-ROOT API 500", root.code)
        val member = assertThrows(CloudLoginFailure::class.java) {
            CloudLoginFailure.at(Stage.ROOT) { CloudDiagnostics.checkCore(JSONObject().put("code", 500)
                .put("message", "Cloud request failed").put("error_detail", "directory.list\nguangya membership required (430)"), "/directory") }
        }
        assertEquals("AUTH-ROOT MEMBER API 500", member.code)
        assertEquals("cloud_membership_required", member.reason)
        val declined = assertThrows(CloudFailure::class.java) {
            CloudDiagnostics.checkCore(JSONObject().put("code", 500).put("message", "Cloud request failed")
                .put("error_detail", "directory.list\nguangya sign in required; refresh declined (invalid_grant)"), "/directory")
        }
        assertEquals("cloud_login_required", CloudDiagnostics.response(declined, "cloud.browse").getString("error_reason"))
        assertEquals("AUTH-ROOT LOGIN API 500", CloudLoginFailure(Stage.ROOT, declined).code)
        val outage = assertThrows(CloudFailure::class.java) {
            CloudDiagnostics.checkCore(JSONObject().put("code", 500).put("error_detail", "guangya sign-in unavailable (HTTP 502)"), "/directory")
        }
        assertEquals("cloud_unavailable", outage.reason)
        // A mount the core could not initialise because the refresh was declined arrives as an exception.
        val declinedMount = CloudDiagnostics.failure("OpenList /archive-stream", Exception("proxyerror: cloud account " +
            "initialization failed: failed init storage: thunder sign in required; refresh declined (4126)"))
        assertEquals("cloud_login_required", declinedMount.reason)
        // CWJ7SFTX: Quark's wording for the same thing.
        val emptyToken = CloudDiagnostics.failure("OpenList /archive-stream", Exception("proxyerror: cloud account initialization failed: " +
            "failed init storage: empty token returned from official API, a wrong refresh token may have been used"))
        assertEquals("cloud_login_required", emptyToken.reason)
        assertEquals("login_required", PlaybackFailure.from(emptyToken, "resolving").reason)
        assertEquals("AUTH-MOUNT REFRESH", CloudLoginFailure(Stage.MOUNT, emptyToken).code)
        assertEquals("cloud_unavailable", CloudDiagnostics.failure("OpenList /directory",
            Exception("thunder login/API declined (9)")).reason)
        val exchange = CloudLoginFailure(Stage.EXCHANGE, SocketTimeoutException("private provider URL"))
        assertEquals("AUTH-EXCHANGE TIMEOUT", exchange.code)
    }
    @Test fun movedOrDeletedCloudFileIsReportedAsMissingNotAsAnOutage() {
        val missing = assertThrows(CloudFailure::class.java) {
            CloudDiagnostics.checkCore(JSONObject().put("code", 500).put("message", "Cloud request failed")
                .put("error_reason", "cloud_file_missing").put("error_detail", "stat115.lookup\nobject not found"), "/stat115")
        }
        assertEquals("cloud_file_missing", missing.reason)
        assertTrue(missing.detail.contains("stat115.lookup"))
        // 2FUXQT54: the check that refused 115's answer stays in the report.
        val unusable = assertThrows(CloudFailure::class.java) {
            CloudDiagnostics.checkCore(JSONObject().put("code", 500).put("message", "Cloud request failed").put("error_reason", "cloud_answer_unusable")
                .put("error_detail", "stat115.lookup\ninvalid 115 directory entry, check info_area"), "/stat115")
        }
        assertEquals("cloud_answer_unusable", unusable.reason)
        assertTrue(unusable.detail.contains("check info_area"))
    }
    @Test fun expiredDirectoryCursorsRemainActionableInTheBrowseDto() {
        for (reason in listOf("cloud_page_expired", "cloud_location_expired")) {
            val failure = assertThrows(CloudFailure::class.java) {
                CloudDiagnostics.checkCore(JSONObject().put("code", 500).put("error_reason", reason)
                    .put("error_detail", "directory.page: refresh to restart paging"), "/directory")
            }
            assertEquals(reason, CloudDiagnostics.response(failure, "cloud.browse").getString("error_reason"))
        }
    }
    @Test fun requirementFailureIncludesOneApplicationLocationWithoutAFullStack() {
        val error = IllegalArgumentException("Failed requirement.")
        error.stackTrace = arrayOf(
            StackTraceElement("java.lang.Thread", "run", "private-path", 1),
            StackTraceElement("org.vrpassthroughplayer.plugin.CloudPaths", "child", "CloudPaths.kt", 31),
            StackTraceElement("org.vrpassthroughplayer.plugin.CloudLibrary", "browse", "CloudLibrary.kt", 200))
        val detail = CloudDiagnostics.response(error, "cloud.library").getString("error_detail")
        assertTrue(detail.contains("CloudPaths.child:31"))
        assertFalse(detail.contains("private-path"))
        assertFalse(detail.contains("CloudLibrary.browse"))
    }
    @Test fun deletionDistinguishesDefinitePreWriteRejectionFromUncertainDriverFailure() {
        val rejection = JSONObject().put("code", 500).put("delete_started", false).put("delete_reason", "changed")
        assertEquals("Cloud file changed. Refresh the folder", assertThrows(CloudDeleteRejected::class.java) {
            CloudDiagnostics.checkCore(rejection, "/remove115")
        }.message)
        for (reply in listOf(JSONObject().put("code", 500), JSONObject().put("code", 500).put("delete_started", true))) {
            assertThrows(CloudFailure::class.java) { CloudDiagnostics.checkCore(reply, "/remove115") }
        }
    }
    @Test fun list115FailureSurvivesCoreAndMediaDto() {
        val response = JSONObject().put("code", 500).put("message", "Cloud request failed")
            .put("error_detail", "list115.list\n115 code: 430004, message: 文件夹不存在或无权限")
        val failure = try { CloudDiagnostics.checkCore(response, "/list115"); error("accepted failure") }
            catch (failure: CloudFailure) { failure }
        val dto = CloudDiagnostics.response(failure, "cloud.browse")
        assertEquals("Cloud connection failed", dto.getString("error"))
        assertEquals("cloud_unavailable", dto.getString("error_reason"))
        assertTrue(dto.getString("error_detail").contains("115 code: 430004"))
        assertTrue(dto.getString("error_detail").contains("文件夹不存在或无权限"))
        assertTrue(dto.getString("error_detail").contains("/list115"))
    }
    @Test fun rootSuccessAndLegacyChildFailureKeepTheirOwnResults() {
        var calls = 0
        val drive = CloudDrive(CloudDrive.P115, "UID=fixture", CloudTransport { _, _, _ ->
            CloudResponse(if (calls++ == 0) JSONObject("""{"state":true,"count":1,"data":[{"cid":"42","n":"云下载"}]}""")
                else JSONObject("""{"state":false,"errno":70005,"errmsg":"目录访问被拒绝"}"""))
        })
        assertEquals("云下载", drive.page("/").files.single().name)
        val failure = try { drive.page("/云下载"); error("accepted failure") } catch (failure: CloudFailure) { failure }
        assertTrue(failure.detail.contains("70005")); assertTrue(failure.detail.contains("目录访问被拒绝"))
        assertEquals(2, calls)
    }
    @Test fun networkAndMalformedResponseRemainDistinctWithoutPayloads() {
        val timeout = CloudDiagnostics.response(SocketTimeoutException("Read timed out"), "OpenList /list115")
        assertTrue(timeout.getString("error_detail").contains("SocketTimeoutException: Read timed out"))
        val malformed = CloudDiagnostics.response(JSONException("invalid {secret-payload}"), "cloud.library")
        assertTrue(malformed.getString("error_detail").contains("Invalid cloud response"))
        assertFalse(malformed.toString().contains("secret-payload"))
    }
    @Test fun diagnosticsRedactSecretsAndRemainBounded() {
        val input = "115 code: 403, message: denied\nCookie: UID=cookie-secret; CID=cid-secret\nAuthorization: Bearer bearer-secret\n" +
            """{"access_token":"access-secret","refresh_token":"refresh-secret","password":"password-secret"} """ +
            "https://user:uri-secret@proapi.115.com/file?sign=signed-secret UID=uid-secret SEID=seid-secret"
        val detail = CloudFailure(detail = input).detail
        for (secret in listOf("cookie-secret", "cid-secret", "bearer-secret", "access-secret", "refresh-secret", "password-secret", "uri-secret", "signed-secret", "uid-secret", "seid-secret"))
            assertFalse(secret, detail.contains(secret))
        assertTrue(detail.contains("115 code: 403")); assertTrue(detail.contains("denied"))
        assertTrue(CloudDiagnostics.sanitize("中".repeat(10000)).length <= 4097)
    }
    @Test fun knownCoreSearchErrorsRetainActionableText() {
        try { CloudDiagnostics.checkCore(JSONObject().put("code", 500).put("message", "Search expired. Search again"), "/search"); fail() }
        catch (failure: IllegalStateException) { assertEquals("Search expired. Search again", failure.message) }
    }
    @Test fun loginErrorCodeSurvivesZeroErrnoAndJsonCredentialRedaction() {
        val failure = CloudDiagnostics.providerFailure(JSONObject("""{"state":false,"errno":0,"code":99,"errmsg":"Session expired"}"""))
        assertEquals("cloud_login_required", failure.reason)
        assertTrue(failure.detail.contains("99"))
        val safe = CloudDiagnostics.sanitize("""{"cookie":"private-cookie","authorization":"private-auth"}""")
        assertFalse(safe.contains("private-cookie")); assertFalse(safe.contains("private-auth"))
    }
}
