package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.net.SocketTimeoutException

class PlaybackFailureTest {
    @Test fun decoderLimitNamesTheVideoAndDeviceNumbers() {
        val details = JSONObject().put("video_stream", JSONObject().put("codec", "av1").put("width", "7680").put("height", "7680").put("fps", "59.940060"))
        val stream = DecoderCapacity.stream(details)!!
        assertEquals(DecoderCapacity.Stream("av1", 7680, 7680, 59.94006), stream)
        assertEquals(59.94, stream.json().getDouble("fps"), 0.0)
        assertNull(DecoderCapacity.stream(JSONObject().put("video_stream", JSONObject().put("codec", "av1").put("width", "").put("height", "7680"))))
        val decoder = JSONObject().put("decoder", "c2.qti.av1.decoder").put("exceeded", true).put("max_height_at_width", 4608)
        val timeout = PlaybackFailure("output_timeout", "output", mpvCode = 0)
        val named = PlaybackFailure.withCapacity(timeout, stream.json(), decoder)
        assertEquals("decoder_capacity_exceeded", named.reason)
        assertEquals("decoding", named.stage)
        val report = named.json()
        assertEquals(7680, report.getJSONObject("video").getInt("height"))
        assertEquals(4608, report.getJSONObject("decoder").getInt("max_height_at_width"))
        // The player's own size limit and unrelated failures keep their cause; the numbers still travel.
        val own = PlaybackFailure.withCapacity(PlaybackFailure("resolution_unsupported", "decoding"), stream.json(), decoder)
        assertEquals("resolution_unsupported", own.reason)
        assertTrue(own.json().has("decoder"))
        val network = PlaybackFailure.withCapacity(PlaybackFailure("network_timeout", "reading"), stream.json(), decoder)
        assertEquals("network_timeout", network.reason)
        val fits = PlaybackFailure.withCapacity(timeout, stream.json(), JSONObject().put("exceeded", false))
        assertEquals("output_timeout", fits.reason)
    }
    @Test fun rateOutsideAdvertisedRangePreservesTheObservedOutputFailure() {
        val video = DecoderCapacity.Stream("hevc", 8192, 4096, 59.94).json()
        val decoder = JSONObject().put("exceeded", true).put("size_supported", true).put("rate_supported", false)
        for (reason in listOf("output_timeout", "video_output_failed")) {
            val failure = PlaybackFailure.withCapacity(PlaybackFailure(reason, "output"), video, decoder)
            val report = PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(failure), "reading")
            assertEquals(reason, report.getString("reason"))
            assertEquals("output", report.getString("stage"))
            assertEquals(59.94, report.getJSONObject("video").getDouble("fps"), 0.0)
            assertFalse(report.getJSONObject("decoder").getBoolean("rate_supported"))
        }
    }

    @Test fun hevcRextOnTheHardwareDecoderNamesTheFormat() {
        // 4K 59.58 HEVC Rext from a camera; MediaCodec started and never gave a picture.
        fun status(profile: String, hwdec: String, reason: String = "output_timeout") = JSONObject()
            .put("failure_reason", reason).put("failure_stage", "output").put("details", JSONObject()
                .put("hwdec_current", hwdec).put("video_stream", JSONObject().put("codec", "hevc")
                    .put("width", "3840").put("height", "2160").put("fps", "59.579903").put("profile", profile)))
        val rext = PlaybackFailure.native(status("Rext", "mediacodec")).json()
        assertEquals("video_profile_unsupported", rext.getString("reason"))
        assertEquals("decoding", rext.getString("stage"))
        assertEquals("Rext", rext.getJSONObject("video").getString("profile"))
        assertEquals("video_profile_unsupported", PlaybackFailure.native(status("Rext", "", "video_output_failed")).reason)
        // Software decoding, other profiles and causes that are not the decoder keep their reason.
        assertEquals("output_timeout", PlaybackFailure.native(status("Rext", "no")).reason)
        assertNotEquals("video_profile_unsupported", PlaybackFailure.native(status("Main 10", "mediacodec")).reason)
        assertEquals("network_timeout", PlaybackFailure.native(status("Rext", "mediacodec", "network_timeout")).reason)
        // A profile name is only kept when it looks like one.
        assertEquals("", DecoderCapacity.stream(JSONObject().put("video_stream", JSONObject().put("codec", "hevc")
            .put("width", "3840").put("height", "2160").put("profile", "https://x/y")))!!.profile)
    }

    @Test fun outputTimeoutKeepsOnlyAvailableCacheMeasurements() {
        val details = JSONObject().put("cache_duration", "0.25").put("cache_speed", "0").put("paused_for_cache", "yes")
            .put("url", "https://secret.example/private")
        val status = JSONObject().put("failure_reason", "output_timeout").put("failure_stage", "output").put("details", details)
        val wait = PlaybackFailure.native(status).json().getJSONObject("output_wait")
        assertEquals(setOf("cache_seconds", "cache_bytes_per_second", "paused_for_cache"), wait.keys().asSequence().toSet())
        assertEquals(0.25, wait.getDouble("cache_seconds"), 0.0)
        assertEquals(0L, wait.getLong("cache_bytes_per_second"))
        assertTrue(wait.getBoolean("paused_for_cache"))
        assertFalse(PlaybackFailure.native(status.put("failure_reason", "unknown")).json().has("output_wait"))
        details.put("cache_duration", "nan").put("cache_speed", "").put("paused_for_cache", "")
        assertFalse(PlaybackFailure.native(status.put("failure_reason", "output_timeout")).json().has("output_wait"))
    }

    @Test fun nativeDecodeErrorCountsReachTheReport() {
        val counts = JSONObject().put("video_hardware", 3).put("video_software", 41).put("audio", 12).put("text", "secret")
        val status = JSONObject().put("failure_reason", "output_timeout").put("failure_stage", "output").put("decode_errors", counts)
        val failure = PlaybackFailure.native(status)
        val report = PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(failure), "reading")
        val kept = report.getJSONObject("decode_errors")
        assertEquals(setOf("video_hardware", "video_software", "audio"), kept.keys().asSequence().toSet())
        assertEquals(41, kept.getInt("video_software"))
        // The counts never change the reason: a lost frame still reaches the reopen.
        assertEquals("output_timeout", report.getString("reason"))
        assertFalse(PlaybackFailure.native(JSONObject().put("failure_reason", "unknown")).json().has("decode_errors"))
    }

    @Test fun providerTransportFailureIsNotAMissingFile() {
        val uri = "content://com.android.externalstorage.documents/tree/1234-ABCD%3A/document/1234-ABCD%3Amovie.mp4"
        assertEquals("storage_provider_failed", PlaybackFailure.from(StorageProviderUnavailable(), "reading").reason)
        assertEquals("usb_reopen", PlaybackFailure.from(java.io.IOException(UsbClaimPolicy.RECONNECT), "resolving").reason)
        val error = java.io.FileNotFoundException("Failed opening content provider: $uri")
        val report = PlaybackFailure.report("MPV_LOCAL_SOURCE_FAILED", error, "reading")
        assertEquals("storage_provider_failed", report.getString("reason"))
        assertEquals("reading", report.getString("stage"))
        assertFalse(report.toString().contains("1234-ABCD"))
        assertEquals("not_found", PlaybackFailure.from(java.io.FileNotFoundException("missing"), "reading").reason)
        assertEquals("access_denied", PlaybackFailure.from(SecurityException("denied"), "reading").reason)
    }
    /** The loopback 502 hid a share that lists a file but refuses to open it. */
    @Test fun smbRefusalIsAccessDeniedAndKeepsItsStatus() {
        val native = PlaybackFailure.native(JSONObject().put("mpv_code", -13).put("http_status", 502)
            .put("error", "MPV playback: loading failed"))
        fun report(status: Int): JSONObject {
            val smb = IOException("Read failed", org.codelibs.jcifs.smb.impl.SmbException(status, false))
            return PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(native), "output", PlaybackFailure.from(smb, "reading"))
        }
        // 3T4AYXQJ: the file is kept from the account, as against the sign-in being refused.
        for ((status, reason) in listOf(0xC0000022.toInt() to "smb_file_denied", 0xC000006D.toInt() to "access_denied")) {
            val refused = report(status)
            assertEquals(reason, refused.getString("reason"))
            assertEquals("reading", refused.getString("stage"))
            assertEquals("SMB 0x%08X".format(status), refused.getString("source_code"))
            assertEquals(0, refused.getInt("http_status"))
            assertEquals("MPV playback: loading failed", refused.getString("native_detail"))
        }
        val busy = report(0xC0000043.toInt()) // SHARING_VIOLATION
        assertEquals("unknown", busy.getString("reason"))
        assertEquals("SMB 0xC0000043", busy.getString("source_code"))
    }
    @Test fun rvmGpuFailureNamesTheEffectAndKeepsItsNativeCause() {
        val detail = "MNN OpenCL backend unavailable; refusing CPU execution; command_queue (-35)"
        val report = PlaybackFailure.report("MPV_RVM_FAILED", IllegalStateException(detail), "reading", PlaybackFailure.http(403))
        assertEquals("ai_gpu_unavailable", report.getString("reason"))
        assertEquals("ai_initialization", report.getString("stage"))
        assertEquals("IllegalStateException", report.getString("exception_type"))
        assertEquals(0, report.getInt("http_status"))
        assertEquals(detail, report.getString("detail"))
        val session = PlaybackFailure.report("MPV_RVM_FAILED", IllegalStateException("MNN OpenCL session creation failed"), "reading")
        assertEquals("ai_gpu_unavailable", session.getString("reason"))
        for (detailGpu in listOf("MNN Vulkan backend unavailable; refusing CPU execution",
            "MNN GPU session creation failed", "AI GPU unavailable: OpenCL and Vulkan initialization failed")) {
            val unavailable = PlaybackFailure.report("MPV_RVM_FAILED", IllegalStateException(detailGpu), "reading")
            assertEquals("ai_gpu_unavailable", unavailable.getString("reason"))
            assertEquals("ai_initialization", unavailable.getString("stage"))
        }
        val inference = PlaybackFailure.report("MPV_RVM_FAILED", IllegalStateException("MNN RVM inference failed"), "reading")
        assertEquals("ai_processing_failed", inference.getString("reason"))
        assertEquals("ai_processing", inference.getString("stage"))
        assertEquals("unknown", PlaybackFailure.report("MPV_LOCAL_SOURCE_FAILED", IllegalStateException(detail), "reading").getString("reason"))
    }

    @Test fun genericLoadFailureKeepsNativeCodeWithoutInventingPermissions() {
        val native = PlaybackFailure.native(JSONObject().put("mpv_code", -13).put("error", "MPV playback: loading failed"))
        val report = PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(native), "output")
        assertEquals("unknown", report.getString("reason"))
        assertEquals(-13, report.getInt("mpv_code"))
        assertEquals(0, report.getInt("http_status"))
        assertTrue(report.getString("detail").contains("loading failed"))
    }

    @Test fun primaryHttpOpenStatusSurvivesTheFramePipelineReport() {
        val status = JSONObject().put("mpv_code", -13).put("failure_reason", "unknown")
            .put("failure_stage", "opening").put("error", "MPV playback: loading failed")
        for ((httpStatus, reason) in listOf(503 to "server_busy", 500 to "http_error", 403 to "access_denied", 404 to "not_found")) {
            val native = PlaybackFailure.native(status.put("http_status", httpStatus))
            val report = PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(native), "output")
            assertEquals(reason, report.getString("reason"))
            assertEquals("opening", report.getString("stage"))
            assertEquals(httpStatus, report.getInt("http_status"))
            assertEquals(-13, report.getInt("mpv_code"))
            assertEquals("MPV playback: loading failed", report.getString("native_detail"))
        }
        assertEquals(0, PlaybackFailure.native(status.put("http_status", 200)).httpStatus)
        assertEquals(0, PlaybackFailure.native(status.put("http_status", 503).put("mpv_code", -17)).httpStatus)
    }

    /** a user's own server saying 503 is busy or not ready; a cloud drive's 503 stays a plain error. */
    @Test fun onlyTheUsersOwnServerIsReportedBusy() {
        assertEquals("server_busy", PlaybackFailure.http(503).reason)
        assertEquals("server_busy", PlaybackFailure.from(MediaServerFailure("Server error", httpStatus = 503)).reason)
        assertEquals("http_error", PlaybackFailure.from(MediaServerFailure("Server error", httpStatus = 500)).reason)
        assertEquals("http_error", PlaybackFailure.cloudHttp(503).reason)
        assertEquals(503, PlaybackFailure.cloudHttp(503).httpStatus)
        assertEquals("http_error", PlaybackFailure.from(CloudFailure(httpStatus = 503)).reason)
        assertEquals("access_denied", PlaybackFailure.cloudHttp(403).reason)
    }

    @Test fun proxyFailureAddsUpstreamCauseAndRetainsNativeFailure() {
        val native = PlaybackFailure.native(JSONObject().put("mpv_code", -17).put("error", "MPV playback: unrecognized file format"))
        val report = PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(native), "output", PlaybackFailure.http(403))
        assertEquals("access_denied", report.getString("reason"))
        assertEquals("reading", report.getString("stage"))
        assertEquals(403, report.getInt("http_status"))
        assertEquals(-17, report.getInt("mpv_code"))
        assertTrue(report.getString("native_detail").contains("unrecognized file format"))
        val output = PlaybackFailure.native(JSONObject().put("mpv_code", -15).put("error", "Video output initialization failed"))
        assertEquals("video_output_failed", PlaybackFailure.report("pipeline", PlaybackFailureException(output), "output", PlaybackFailure.http(403)).getString("reason"))
        val preflight = PlaybackFailure.report("MPV_LOCAL_SOURCE_FAILED", IOException("Media preflight could not read the source"), "parsing", PlaybackFailure.http(403))
        assertEquals("Media preflight could not read the source", preflight.getString("native_detail"))

        val gateway = PlaybackFailure.native(JSONObject().put("mpv_code", -13).put("http_status", 502)
            .put("error", "MPV playback: loading failed"))
        assertEquals(502, PlaybackFailure.report("pipeline", PlaybackFailureException(gateway), "output").getInt("http_status"))
    }

    @Test fun loopbackProxyStatusYieldsToTheLeaseDiagnosis() {
        // LocalStreamServer answers 404 for a revoked token, 416 for an unknown size and 502 for upstream reads.
        for (proxyStatus in listOf(404, 416, 502)) {
            val native = PlaybackFailureException(PlaybackFailure.native(JSONObject().put("mpv_code", -13)
                .put("http_status", proxyStatus).put("error", "MPV playback: loading failed")))
            val upstream = PlaybackFailure.report("pipeline", native, "output", PlaybackFailure.http(503))
            assertEquals("server_busy", upstream.getString("reason"))
            assertEquals(503, upstream.getInt("http_status"))
            assertEquals(-13, upstream.getInt("mpv_code"))
            assertEquals("MPV playback: loading failed", upstream.getString("native_detail"))
            val unexplained = PlaybackFailure.report("pipeline", native, "output",
                PlaybackFailure(stage = "reading", detail = "Stream reset"))
            assertEquals("unknown", unexplained.getString("reason"))
            assertEquals(0, unexplained.getInt("http_status"))
            assertEquals(-13, unexplained.getInt("mpv_code"))
        }
    }

    @Test fun providerReasonAndNestedTransportCauseSurviveWrappers() {
        val login = CloudFailure("cloud_login_required", "Cloud API HTTP 401", httpStatus = 401)
        val report = PlaybackFailure.report("MPV_LOCAL_SOURCE_FAILED", IOException("wrapper", login), "resolving")
        assertEquals("login_required", report.getString("reason"))
        assertEquals("cloud_login_required", report.getString("source_code"))
        assertEquals(401, report.getInt("http_status"))
        val timeout = CloudFailure(cause = SocketTimeoutException("Read timed out"))
        assertEquals("network_timeout", PlaybackFailure.from(timeout, "resolving").reason)
        assertEquals("SocketTimeoutException", PlaybackFailure.from(timeout).exceptionType)
        val shortcut = StrmFailure("STRM_TARGET_UNAVAILABLE", login)
        assertEquals("login_required", PlaybackFailure.report(shortcut.code, shortcut, "resolving").getString("reason"))
        assertEquals("source_missing", PlaybackFailure.from(CloudFailure("cloud_file_missing")).reason)
        assertEquals("cloud_answer_unusable", PlaybackFailure.from(CloudFailure("cloud_answer_unusable", "check info_area")).reason)
        assertEquals("location_expired", PlaybackFailure.from(CloudFailure("cloud_location_expired")).reason)
        // the cloud core's file lookup ran out of time; the panel said "no specific cause".
        val lookup = CloudFailure(detail = "OpenList /stat115 · code 500 stat115.lookup Get \"https://x/y\": context deadline exceeded")
        val named = PlaybackFailure.report("MPV_LOCAL_SOURCE_FAILED", lookup, "resolving")
        assertEquals("cloud_timeout", named.getString("reason"))
        assertEquals("cloud_unavailable", named.getString("source_code"))
        assertEquals("cloud_timeout", PlaybackFailure.from(CloudFailure(detail = "read tcp 1.2.3.4:443: i/o timeout")).reason)
        assertEquals("unknown", PlaybackFailure.from(CloudFailure(detail = "OpenList /stat115 · code 500 something else")).reason)
        // A status the drive did send keeps its own reason.
        assertEquals("http_error", PlaybackFailure.from(CloudFailure(detail = "context deadline exceeded", httpStatus = 502)).reason)
    }

    @Test fun detailsNeverContainSignedAddressesCredentialsOrResponseBodies() {
        val detail = "Open https://user:pass@example.com/video?token=hiddenToken smb://user:pass@nas/private\nCookie: cookieSecret\nAuthorization: Bearer authSecret\npassword=plainSecret"
        val report = PlaybackFailure.report("source", IOException(detail), "resolving").toString()
        for (secret in listOf("hiddenToken", "cookieSecret", "authSecret", "plainSecret", "user:pass", "@nas/private")) assertFalse(secret, report.contains(secret))
        assertFalse(PlaybackFailure.safeDetail("<html><body>private server response</body></html>").contains("private"))
        assertFalse(PlaybackFailure.safeDetail("{\"token\":\"private\"}").contains("private"))
        assertTrue(PlaybackFailure.safeDetail("x".repeat(5000)).length <= 360)
    }

    @Test fun missingIndexIsIncompleteOnlyWhenTheBoxWalkAgrees() {
        val status = org.json.JSONObject().put("state", "failed").put("mpv_code", -17)
            .put("failure_reason", "media_incomplete").put("failure_stage", "parsing").put("error", "MPV playback: unrecognized file format")
        val native = PlaybackFailure.native(status)
        assertEquals("media_incomplete", native.reason)
        assertEquals("parsing", native.stage)
        val agreed = PlaybackFailure.indexChecked(native, Mp4BoxCheck.Result("MP4 box check: end=zero_fill", false, true))
        assertEquals("media_incomplete", agreed.reason)
        assertTrue(agreed.detail.contains("MP4 box check: end=zero_fill"))
        assertEquals("unknown_format", PlaybackFailure.indexChecked(native, Mp4BoxCheck.Result("MP4 box check: index=yes", true, false)).reason)
        assertEquals("unknown_format", PlaybackFailure.indexChecked(native, null).reason)
        val other = native.copy(reason = "decoder_failed")
        assertEquals(other, PlaybackFailure.indexChecked(other, null))
        val unknown = native.copy(reason = "unknown_format")
        val headed = PlaybackFailure.headChecked(unknown, Mp4BoxCheck.Result("File head check: kind=zero", false, false))
        assertEquals("unknown_format", headed.reason)
        assertTrue(headed.detail.endsWith("; File head check: kind=zero"))
        // the right size and nothing in it.
        val blank = Mp4BoxCheck.Result("File head check: kind=zero at_32768=zero", false, false, blank = true)
        assertEquals("media_blank", PlaybackFailure.headChecked(unknown, blank).reason)
        assertEquals("media_blank", PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(PlaybackFailure.headChecked(unknown, blank)),
            "output", PlaybackFailure("stream_interrupted", "reading", "Stream interrupted")).getString("reason"))
        assertEquals(other, PlaybackFailure.headChecked(other, blank))
        // A 7z called .mp4. What the server said of the read does not replace it.
        val archive = Mp4BoxCheck.Result("File head check: kind=7z", false, false, archive = true)
        assertEquals("archive_file", PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(PlaybackFailure.headChecked(unknown, archive)),
            "output", PlaybackFailure("stream_interrupted", "reading", "Stream interrupted")).getString("reason"))
        assertEquals(other, PlaybackFailure.headChecked(other, archive))
        assertTrue(PlaybackFailure.headChecked(unknown, null).detail.endsWith("File head check unavailable: timeout"))
        assertEquals(other, PlaybackFailure.headChecked(other, null))
        // A confirmed incomplete file is not replaced by an upstream diagnosis; an unconfirmed one still is.
        val upstream = PlaybackFailure("stream_interrupted", "reading", "Stream interrupted")
        assertEquals("media_incomplete", PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", PlaybackFailureException(agreed), "output", upstream).getString("reason"))
        assertEquals("stream_interrupted", PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED",
            PlaybackFailureException(PlaybackFailure.indexChecked(native, null)), "output", upstream).getString("reason"))
    }
    @Test fun aRemoteAddressThatCouldNotBeReachedSaysHow() {
        // Connection refused, then only a placeholder on the server; the reason was "unknown".
        fun reason(transport: String) = PlaybackFailure.from(MediaServerFailure("Remote media unavailable", transportError = transport), "resolving").reason
        assertEquals("connection_failed", reason("ConnectException"))
        assertEquals("host_not_found", reason("UnknownHostException"))
        assertEquals("network_timeout", reason("SocketTimeoutException"))
        assertEquals("tls_failed", reason("SSLHandshakeException"))
        assertEquals("connection_failed", reason("SocketException"))
        // An HTTP answer keeps its own reason.
        assertEquals("not_found", PlaybackFailure.from(MediaServerFailure("Remote media unavailable", 404), "resolving").reason)
    }

    @Test fun aFileGoneFromTheShareIsNotFound() {
        for (status in listOf(0xC0000034, 0xC000003A, 0xC000000F)) {
            val smb = IOException("Read failed", org.codelibs.jcifs.smb.impl.SmbException(status.toInt(), false))
            val failure = PlaybackFailure.from(smb)
            assertEquals("not_found", failure.reason)
            assertEquals("SMB 0x%08X".format(status.toInt()), failure.sourceCode)
        }
        val other = PlaybackFailure.from(org.codelibs.jcifs.smb.impl.SmbException(0xC00000B5.toInt(), false))
        assertNotEquals("not_found", other.reason)
    }
    @Test fun driveNetworkAndPermissionFailuresAreNamed() {
        fun reason(error: Throwable, stage: String = "resolving") = PlaybackFailure.from(error, stage).reason
        // a film from the history, on a drive the app may not read yet.
        assertEquals("usb_denied", reason(java.io.IOException(UsbClaimPolicy.DENIED)))
        assertEquals("usb_denied", reason(IllegalStateException("USB access denied")))
        assertEquals("usb_absent", reason(java.io.IOException(UsbClaimPolicy.ABSENT)))
        // the system's own words for a drive that is not plugged in.
        assertEquals("volume_absent", reason(IllegalArgumentException("Failed to determine: java.io.FileNotFoundException: No root for 1A2B-3C4D")))
        assertEquals("volume_absent", reason(java.io.FileNotFoundException("No root for 1A2B-3C4D")))
        assertEquals("not_found", reason(java.io.FileNotFoundException("Missing file for 1A2B-3C4D:film.mp4")))
        for (status in listOf(0xC0000185.toInt(), 0xC000009C.toInt())) {
            val smb = org.codelibs.jcifs.smb.impl.SmbException(status, null)
            assertEquals("drive_read_error", reason(java.io.IOException("read", smb), "reading"))
        }
        assertEquals("cloud_same_name", reason(CloudFailure("cloud_file_ambiguous")))
    }
    /** Distinguish two local subnets from two hosts on the same network. */
    @Test fun aComputerOnAnotherNetworkIsToldFromOneThatIsSwitchedOff() {
        fun failed(server: String, headset: String, port: Int = 445) = "failed to connect to /$server (port $port) from /$headset (port 36294) after 5000ms"
        fun apart(server: String, headset: String, bits: Int? = 24) = SmbNetworks.apart(failed(server, headset)) { bits }
        assertTrue(apart("192.168.45.1", "172.20.15.6", 28))
        assertTrue(apart("192.168.1.5", "192.168.2.7"))
        assertFalse("The same network: switched off", apart("192.168.1.5", "192.168.1.7"))
        assertFalse("A wider home network", apart("192.168.1.5", "192.168.2.7", 22))
        assertFalse("A VPN, or an address nobody knows", apart("192.168.1.5", "10.8.0.2", null))
        assertFalse("Reached through the internet", apart("93.184.216.34", "192.168.1.7"))
        assertFalse(SmbNetworks.apart(failed("192.168.1.5", "192.168.2.7", 8096)) { 24 })
        assertFalse(SmbNetworks.apart("Read timed out") { 24 })
        assertTrue(SmbNetworks.apart("failed to connect to nas.local/192.168.1.5 (port 445) from /172.20.10.2 (port 1) after 5000ms: isConnected failed: EHOSTUNREACH (No route to host)") { 28 })
        // Without an interface of that address nothing is claimed.
        assertFalse(SmbNetworks.apart(failed("192.168.45.1", "172.31.255.254")))
    }
    /** XPA4UJ6D, X7AVUWXU (the words are theirs), KHNWN6GJ, 3T4AYXQJ. */
    @Test fun aComputerAShareAndAFileEachHaveTheirOwnReason() {
        fun reason(error: Throwable, stage: String = "resolving") = PlaybackFailure.from(error, stage).reason
        fun connecting(rest: String) = java.net.ConnectException("failed to connect to /192.168.50.99 (port 445) from /192.168.50.70 (port 55030) after 5000ms$rest")
        fun smb(status: Long, cause: Throwable? = null) = org.codelibs.jcifs.smb.impl.SmbException(status.toInt(), cause)
        val unreachable = connecting(": isConnected failed: EHOSTUNREACH (No route to host)")
        assertEquals("smb_no_answer", reason(smb(0xC0000001, unreachable)))
        assertEquals("smb_no_answer", reason(java.io.IOException("open", java.net.SocketTimeoutException(connecting("").message))))
        assertEquals("smb_no_answer", reason(java.net.ConnectException("failed to connect to nas.local/192.168.50.99 (port 445) after 5000ms: isConnected failed: ETIMEDOUT (Connection timed out)")))
        // It answered, and takes no connection there; or the headset itself has no network.
        assertEquals("connection_failed", reason(connecting(": isConnected failed: ECONNREFUSED (Connection refused)")))
        assertEquals("connection_failed", reason(java.net.ConnectException("failed to connect to /192.168.50.99 (port 445) after 5000ms: connect failed: ENETUNREACH (Network is unreachable)")))
        // Another service on the same computer is not a file share.
        assertEquals("connection_failed", reason(java.net.ConnectException("failed to connect to /192.168.50.99 (port 8096) from /192.168.50.70 (port 1) after 5000ms: isConnected failed: EHOSTUNREACH (No route to host)")))
        assertEquals("smb_share_missing", reason(smb(0xC00000CC)))
        assertEquals("not_found", reason(smb(0xC0000034)))
        assertEquals("smb_file_denied", reason(java.io.IOException("read", smb(0xC0000022)), "reading"))
        assertEquals("The sign-in itself", "access_denied", reason(smb(0xC000006D)))
    }
    /** Q4ZSKWGC. */
    @Test fun aDecoderThatStoppedIsHeldAgainstWhatItClaims() {
        val film = JSONObject().put("video_stream", JSONObject().put("codec", "h264").put("width", "8192").put("height", "4096").put("fps", "59.94"))
        fun claim(size: Boolean, rate: Boolean) = JSONObject().put("hardware", true).put("size_supported", size).put("rate_supported", rate)
            .put("exceeded", !(size && rate)).put("peak_fps", 30)
        fun over(early: Boolean, size: Boolean, rate: Boolean) = PlaybackFailure.stalledDecoder(film, early) { claim(size, rate) }.getBoolean("over")
        assertTrue("Too fast, and it stopped at once", over(early = true, size = true, rate = false))
        assertFalse("Too fast by its own words, and it had been playing", over(early = false, size = true, rate = false))
        assertFalse("Too fast, and no rate to name", PlaybackFailure.stalledDecoder(film, true) { claim(true, false).put("peak_fps", 0) }.getBoolean("over"))
        assertTrue("Too large is too large", over(early = false, size = false, rate = false))
        assertFalse("Within its claim", over(early = true, size = true, rate = true))
        val report = PlaybackFailure.stalledDecoder(film, true) { claim(true, false) }
        assertEquals(8192, report.getJSONObject("video").getInt("width"))
        assertFalse(report.getJSONObject("decoder").getBoolean("rate_supported"))
        assertEquals("No numbers, no claim", 0, PlaybackFailure.stalledDecoder(JSONObject(), true) { claim(true, true) }.length())
        assertFalse(PlaybackFailure.stalledDecoder(film, true) { null }.has("over"))
    }
    /** A 429 from the user's own server; a drive's keeps its own words. */
    @Test fun aServerAskedTooFastIsNamed() {
        assertEquals("server_rate_limited", PlaybackFailure.http(429).reason)
        assertEquals("http_error", PlaybackFailure.cloudHttp(429).reason)
        assertEquals("http_error", PlaybackFailure.cloudHttp(503).reason)
    }
    /** 8640x4320 at 90 a second, refused before the player's record had the size. */
    @Test fun aFilmRefusedForItsSizeKeepsItsNumbers() {
        val status = JSONObject().put("failure_reason", "resolution_unsupported").put("failure_stage", "decoding").put("details", JSONObject())
        assertFalse(PlaybackFailure.native(status.put("refused_video", JSONObject.NULL)).json().has("video"))
        val video = PlaybackFailure.native(status.put("refused_video", JSONObject("{\"codec\":\"hevc\",\"width\":\"8640\",\"height\":\"4320\",\"fps\":\"90.000000\"}")))
            .also { assertEquals("resolution_unsupported", it.reason) }.json().getJSONObject("video")
        assertEquals(listOf("hevc", 8640, 4320, 90.0), listOf(video.getString("codec"), video.getInt("width"), video.getInt("height"), video.getDouble("fps")))
    }
    /** a local file that would not open, and nothing in the log to say why. */
    @Test fun aLocalFileThatDoesNotOpenSaysWhatTheSystemSaid() {
        val native = PlaybackFailure.native(JSONObject().put("mpv_code", -13).put("error", "MPV playback: loading failed"))
        assertTrue(PlaybackFailure.unexplainedFile(native, "/storage/emulated/0/film.mp4") && PlaybackFailure.unexplainedFile(native, "fd://42"))
        assertFalse(PlaybackFailure.unexplainedFile(native, "http://127.0.0.1:1/film.mp4"))
        assertFalse(PlaybackFailure.unexplainedFile(native.copy(reason = "media_damaged"), "/film.mp4"))
        fun check(errno: String) = Mp4BoxCheck.Result("File head check: source=file", false, false, errno = errno)
        for ((errno, reason) in listOf("EACCES" to "file_access_denied", "ENOENT" to "not_found", "EIO" to "drive_read_error", "" to "unknown"))
            assertEquals(reason, PlaybackFailure.fileChecked(native, check(errno)).reason)
        assertTrue(PlaybackFailure.fileChecked(native, null).detail.contains("unavailable"))
        val format = native.copy(reason = "unknown_format")
        assertEquals("file_access_denied", PlaybackFailure.headChecked(format, check("EACCES")).reason)
        assertEquals("unknown_format", PlaybackFailure.headChecked(format, check("")).reason)
    }
}
