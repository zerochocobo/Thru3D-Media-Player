package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLException

/** A media failure, independent of the pipeline event code. Never carries an address or response body. */
internal data class PlaybackFailure(
    val reason: String = "unknown",
    val stage: String = "opening",
    val detail: String = "",
    val httpStatus: Int = 0,
    val mpvCode: Int = 0,
    val sourceCode: String = "",
    val exceptionType: String = "",
    /** Numbers only: the video's container parameters and this device's hardware decoder limits. */
    val video: JSONObject? = null,
    val decoder: JSONObject? = null,
    /** Coarse request context for a media-library open failure. */
    val mediaServer: JSONObject? = null,
    /** Loopback cloud read context: provider label, failing step, error kind, timing. */
    val cloud: JSONObject? = null,
    /** Last MPV cache observation before the output-format deadline. Unavailable properties are omitted. */
    val outputWait: JSONObject? = null,
    /** MPV decode-error counts for this source: video by decoder, and audio. Counts only. */
    val decodeErrors: JSONObject? = null,
) {
    fun json(): JSONObject = JSONObject().put("reason", reason).put("stage", stage)
        .put("detail", safeDetail(detail)).put("http_status", httpStatus).put("mpv_code", mpvCode)
        .put("source_code", safeDetail(sourceCode)).put("exception_type", exceptionType)
        .also {
            if (video != null) it.put("video", video)
            if (decoder != null) it.put("decoder", decoder)
            if (mediaServer != null) it.put("media_server", mediaServer)
            if (cloud != null) it.put("cloud", cloud)
            if (outputWait != null) it.put("output_wait", outputWait)
            if (decodeErrors != null) it.put("decode_errors", decodeErrors)
        }

    companion object {
        // Redact entire addresses, including local proxy tokens and non-HTTP credentials.
        private val address = Regex("(?i)[a-z][a-z0-9+.-]*://[^\\s<>\"']+")
        fun safeDetail(value: String): String {
            if (value.contains(Regex("(?i)<(?:!doctype|html|body)|^\\s*[\\[{]"))) return "Server response omitted"
            return address.replace(CloudDiagnostics.sanitize(value), "[address redacted]")
                .lineSequence().take(3).joinToString(" ").take(360)
        }

        fun http(status: Int, stage: String = "reading"): PlaybackFailure = PlaybackFailure(
            when (status) {
                401, 403 -> "access_denied"
                404 -> "not_found"
                410 -> "link_expired"
                416 -> "invalid_range"
                // a busy server, or one still preparing the film; trying later can work.
                503 -> "server_busy"
                429 -> "server_rate_limited"
                else -> "http_error"
            }, stage, "Upstream HTTP $status", httpStatus = status)

        /** A cloud drive's 503 or 429 is not the user's own server speaking. */
        fun cloudHttp(status: Int, stage: String = "reading"): PlaybackFailure =
            http(status, stage).let { if (it.reason in setOf("server_busy", "server_rate_limited")) it.copy(reason = "http_error") else it }

        fun from(error: Throwable, stage: String = "opening"): PlaybackFailure {
            val chain = generateSequence(error) { it.cause?.takeIf { next -> next !== it } }.take(8).toList()
            chain.filterIsInstance<PlaybackFailureException>().firstOrNull()?.let { return it.failure }
            chain.filterIsInstance<DvdFolderImage.Incomplete>().firstOrNull()?.let {
                return PlaybackFailure("disc_incomplete", stage, it.message.orEmpty(), exceptionType = "Incomplete")
            }
            chain.filterIsInstance<BlurayFolderImage.Incomplete>().firstOrNull()?.let {
                return PlaybackFailure("bluray_incomplete", stage, it.message.orEmpty(), exceptionType = "Incomplete")
            }
            val typed = chain.firstOrNull { it is SocketTimeoutException || it is SSLException || it is UnknownHostException ||
                it is ConnectException || it is SecurityException || it is StorageProviderUnavailable || it is FileNotFoundException }
                ?: chain.firstOrNull { it is CloudFailure || it is MediaServerFailure } ?: error
            val cloud = chain.filterIsInstance<CloudFailure>().firstOrNull()
            val server = chain.filterIsInstance<MediaServerFailure>().firstOrNull()
            val smb = chain.filterIsInstance<org.codelibs.jcifs.smb.impl.SmbException>().firstOrNull()
            val reason = when {
                // Android reports a write the full disk refused as FileNotFoundException (the player's
                // own cache file, shown as "file not found" for a local video that was there).
                chain.any { noSpace(it) } -> "storage_full"
                SmbClientPolicy.fileDenied(error) -> "smb_file_denied"
                SmbClientPolicy.needsCredentials(error) -> "access_denied"
                SmbClientPolicy.shareMissing(error) -> "smb_share_missing"
                // A file moved away on the share; the panel said "no specific cause".
                smb != null && SmbClientPolicy.missing(smb) -> "not_found"
                // both ended in "no specific cause".
                SmbRecovery.full(error) -> "smb_full"
                // the computer answered that its own disk could not read the file.
                SmbClientPolicy.driveError(error) -> "drive_read_error"
                // the computer shares its own hotspot and the headset is on a phone's.
                chain.any { it is IOException && SmbNetworks.apart(it.message.orEmpty()) } -> "smb_other_network"
                chain.any { it is IOException && SmbNetworks.silent(it.message.orEmpty()) } -> "smb_no_answer"
                chain.any { it is DlnaLibrary.ServerMissing } -> "dlna_server_missing"
                server != null && server.httpStatus in 400..599 -> http(server.httpStatus).reason
                typed is SocketTimeoutException -> "network_timeout"
                typed is SSLException -> "tls_failed"
                typed is UnknownHostException -> "host_not_found"
                typed is ConnectException -> "connection_failed"
                typed is SecurityException -> "access_denied"
                // An address kept from an earlier session whose drive this app cannot read now
                // (the system holds it, or it is unplugged). The panel said "no specific cause".
                typed.message == UsbClaimPolicy.RECONNECT -> "usb_reopen"
                // No drive at all, and the panel said it had been reconnected.
                typed.message == UsbClaimPolicy.ABSENT -> "usb_absent"
                chain.any { it.message == UsbClaimPolicy.DENIED } -> "usb_denied"
                StorageDocumentReadPolicy.volumeAbsent(typed) -> "volume_absent"
                StorageDocumentReadPolicy.providerFailure(typed) -> "storage_provider_failed"
                // the system refused the image itself; the panel said "no specific cause".
                DiscDescriptor.refused(typed.message.orEmpty()) -> "file_access_denied"
                typed is FileNotFoundException && stage in setOf("opening", "resolving", "reading", "parsing") -> "not_found"
                cloud?.reason == "cloud_login_required" -> "login_required"
                cloud != null && cloud.httpStatus in 400..599 -> cloudHttp(cloud.httpStatus).reason
                cloud?.reason == "cloud_file_missing" -> "source_missing"
                cloud?.reason == "cloud_file_changed" -> "file_changed"
                // two films of one name in a folder, and nothing that says which was meant.
                cloud?.reason == "cloud_file_ambiguous" -> "cloud_same_name"
                cloud?.reason == "cloud_answer_unusable" -> "cloud_answer_unusable"
                // History opens of a folder the provider can only address by its listed ID.
                cloud?.reason in setOf("cloud_location_expired", "cloud_page_expired") -> "location_expired"
                // 115's file lookup gave no answer in 15 s and the panel said "no specific cause".
                cloud != null && cloud.httpStatus == 0 && cloudTimedOut(cloud.detail.ifBlank { cloud.message.orEmpty() }) -> "cloud_timeout"
                server?.code == "Server unavailable" && server.transportError.isNotEmpty() ->
                    when (MediaServerConnectTrace.transportCategory(server.transportError)) {
                        "TIMEOUT" -> "server_timeout"; "DNS" -> "host_not_found"; "TLS" -> "tls_failed"; else -> "connection_failed"
                    }
                // The remote address refused the connection and the panel said "no specific cause".
                server?.code == "Remote media unavailable" && server.transportError.isNotEmpty() ->
                    when (MediaServerConnectTrace.transportCategory(server.transportError)) {
                        "TIMEOUT" -> "network_timeout"; "DNS" -> "host_not_found"; "TLS" -> "tls_failed"; else -> "connection_failed"
                    }
                server?.code == "Server does not support seeking" -> "range_unsupported"
                server?.code == "Invalid byte range" -> "invalid_range"
                server?.code == "Invalid media response" -> "not_media"
                server?.code == "TLS certificate verification failed" -> "tls_failed"
                server != null && tooManyStreams(server) -> "server_busy"
                server?.code == "Network read timed out" -> "network_timeout"
                server?.code == "Stream interrupted" -> "stream_interrupted"
                else -> "unknown"
            }
            val detail = if (typed is org.json.JSONException) "Invalid server response"
                else if (typed !== cloud && typed !== server) typed.message.orEmpty()
                else cloud?.detail?.ifBlank { cloud.message.orEmpty() } ?: typed.message.orEmpty()
            val named = server?.mediaType.orEmpty().let { if (it.isEmpty() || typed !== server) detail else "$detail, Content-Type $it" }
            return PlaybackFailure(reason, stage, named, server?.httpStatus ?: cloud?.httpStatus ?: 0,
                sourceCode = cloud?.reason ?: server?.code ?: smb?.let { "SMB 0x%08X".format(it.ntStatus) }.orEmpty(),
                exceptionType = typed.javaClass.simpleName)
        }

        /** The cloud core's own wording when a request to the drive ran out of time (Go's net/http and context). */
        fun cloudTimedOut(detail: String): Boolean = detail.lowercase().let {
            "context deadline exceeded" in it || "i/o timeout" in it || "client.timeout exceeded" in it || "tls handshake timeout" in it
        }

        /** ENOSPC from any layer: the errno name or the text libcore and the kernel give it. */
        fun noSpace(error: Throwable): Boolean {
            val text = error.message.orEmpty()
            return "ENOSPC" in text || text.contains("No space left on device", ignoreCase = true)
        }

        fun native(status: JSONObject): PlaybackFailure {
            val code = status.optInt("mpv_code")
            val renderFailed = status.optBoolean("render_failed")
            val httpStatus = status.optInt("http_status").takeIf { code == -13 && !renderFailed && it in 400..599 } ?: 0
            val reason = if (httpStatus != 0) http(httpStatus).reason else
                status.optString("failure_reason").ifBlank { if (renderFailed) "video_output_failed" else when (code) {
                -14 -> "audio_output_failed"
                -15 -> "video_output_failed"
                -16 -> "nothing_to_play"
                -17 -> "unknown_format"
                else -> "unknown"
            } }
            val stage = if (httpStatus != 0) "opening" else status.optString("failure_stage").ifBlank { when (reason) {
                "audio_output_failed", "video_output_failed" -> "output"
                "nothing_to_play", "unknown_format", "media_incomplete" -> "parsing"
                else -> "opening"
            } }
            val details = status.optJSONObject("details")
            val outputWait = if (reason == "output_timeout" && details != null) JSONObject().apply {
                details.optString("cache_duration").toDoubleOrNull()?.takeIf { it.isFinite() && it >= 0 }?.let { put("cache_seconds", it) }
                details.optString("cache_speed").toLongOrNull()?.takeIf { it >= 0 }?.let { put("cache_bytes_per_second", it) }
                when (details.optString("paused_for_cache")) {
                    "yes" -> put("paused_for_cache", true)
                    "no" -> put("paused_for_cache", false)
                }
            }.takeIf { it.length() > 0 } else null
            val decodeErrors = status.optJSONObject("decode_errors")?.let { counts ->
                JSONObject().apply {
                    for (field in listOf("video_hardware", "video_software", "audio"))
                        counts.optInt(field, -1).takeIf { it >= 0 }?.let { put(field, it) }
                }.takeIf { it.length() > 0 }
            }
            val failure = PlaybackFailure(reason, stage, listOf(status.optString("error"), status.optString("render_error"))
                .filter(String::isNotBlank).joinToString("; "), httpStatus = httpStatus, mpvCode = code, outputWait = outputWait,
                decodeErrors = decodeErrors)
            // refused for its size before the player's own record had it; the panel could not name it.
            val stream = DecoderCapacity.stream(details)
                ?: DecoderCapacity.stream(JSONObject().put("video_stream", status.optJSONObject("refused_video"))) ?: return failure
            val decoder = runCatching { DecoderCapacity.describe(stream) }.getOrNull()
            // HEVC Rext (4:2:2 camera footage) started the hardware decoder, which never gave a picture.
            // "Try again" cannot help; name the format instead. Software decoding ("no") is not this case.
            if (stream.hevcRext && details?.optString("hwdec_current") != "no" &&
                failure.reason in setOf("output_timeout", "video_output_failed", "decoder_failed"))
                return failure.copy(reason = "video_profile_unsupported", stage = "decoding", video = stream.json(), decoder = decoder)
            return withCapacity(failure, stream.json(), decoder)
        }

        /** The parser found no MP4 index. Only a box walk that agrees makes it "the file is incomplete";
         * an index that is there, or a walk that could not read, leaves the format unrecognised. */
        fun indexChecked(failure: PlaybackFailure, check: Mp4BoxCheck.Result?): PlaybackFailure {
            if (failure.reason != "media_incomplete") return failure
            val detail = listOf(failure.detail, check?.line.orEmpty()).filter(String::isNotBlank).joinToString("; ")
            return failure.copy(reason = if (check?.incomplete == true) "media_incomplete" else "unknown_format", detail = detail)
        }

        /** The parser recognised no format: add what the file's first bytes look like. Nothing but zeros is no
         * format question: a download or upload that kept the size and not the data. An
         * archive under a film's name is none either (a 7z called .mp4). */
        fun headChecked(failure: PlaybackFailure, check: Mp4BoxCheck.Result?): PlaybackFailure {
            if (failure.reason != "unknown_format") return failure
            if (!check?.errno.isNullOrEmpty()) return fileChecked(failure, check)
            return failure.copy(reason = if (check?.blank == true) "media_blank" else if (check?.archive == true) "archive_file" else failure.reason, detail = listOf(failure.detail, check?.line ?: "File head check unavailable: timeout")
                .filter(String::isNotBlank).joinToString("; "))
        }

        /** A file on the headset that did not open, and no reason given: what the system says of it. */
        fun fileChecked(failure: PlaybackFailure, check: Mp4BoxCheck.Result?): PlaybackFailure {
            val reason = when (check?.errno) {
                "EACCES", "EPERM" -> "file_access_denied"
                "ENOENT" -> "not_found"
                "EIO" -> "drive_read_error"
                else -> failure.reason
            }
            return failure.copy(reason = reason, detail = listOf(failure.detail, check?.line ?: "File head check unavailable: timeout")
                .filter(String::isNotBlank).joinToString("; "))
        }
        /** Opening failed without a reason, and the input was a file of the headset itself. */
        fun unexplainedFile(failure: PlaybackFailure, path: String): Boolean =
            failure.reason == "unknown" && failure.mpvCode == -13 && (path.startsWith("/") || path.startsWith("fd://"))

        /** Name the hardware limit when a decoding/output failure meets a video beyond what this device advertises. */
        fun withCapacity(failure: PlaybackFailure, video: JSONObject, decoder: JSONObject?): PlaybackFailure {
            val exceeded = decoder?.optBoolean("exceeded") == true
            // A rate outside the advertised range cannot identify the cause of a concrete VO error.
            val rateOnly = decoder?.optBoolean("size_supported") == true && !decoder.optBoolean("rate_supported", true)
            val capacityFailure = when (failure.reason) {
                "unknown", "decoder_failed" -> exceeded
                "video_output_failed", "output_timeout" -> exceeded && !rateOnly
                else -> false
            }
            val reason = if (capacityFailure) "decoder_capacity_exceeded" else failure.reason
            return failure.copy(reason = reason, stage = if (reason != failure.reason) "decoding" else failure.stage, video = video, decoder = decoder)
        }

        /**
         * Q4ZSKWGC: the hardware decoder gave three pictures of an 8192x4096 film at 60 a second and then no more,
         * at every opening, and the record did not say what that decoder claims to manage. {video, decoder}, and
         * "over" when it is beyond the claim; [early]: it stopped within the first pictures, where a rate beyond
         * the claim says as much as a size does. {} without the film's own numbers.
         */
        fun stalledDecoder(details: JSONObject?, early: Boolean, describe: (DecoderCapacity.Stream) -> JSONObject? =
            { runCatching { DecoderCapacity.describe(it) }.getOrNull() }): JSONObject {
            val stream = DecoderCapacity.stream(details) ?: return JSONObject()
            val decoder = describe(stream) ?: return JSONObject().put("video", stream.json())
            val sizeFits = decoder.optBoolean("size_supported")
            return JSONObject().put("video", stream.json()).put("decoder", decoder)
                .put("over", decoder.optBoolean("exceeded") && (!sizeFits || early && decoder.optInt("peak_fps") > 0))
        }

        /** Consult only the current video's stream, and keep native errors even when upstream is clearer. */
        fun report(code: String, error: Throwable, stage: String, upstream: PlaybackFailure? = null): JSONObject {
            val failure = from(error, stage)
            // RVM errors belong to the effect, even while the media reader is starting.
            // A stale proxy failure must not replace a GPU initialization failure.
            val original = if (code == "MPV_RVM_FAILED") {
                val gpu = failure.detail.contains("MNN OpenCL backend unavailable") ||
                    failure.detail.contains("MNN OpenCL session creation failed") ||
                    failure.detail.contains("MNN Vulkan backend unavailable") ||
                    failure.detail.contains("MNN GPU session creation failed") ||
                    failure.detail.contains("AI GPU unavailable")
                failure.copy(reason = if (gpu) "ai_gpu_unavailable" else "ai_processing_failed",
                    stage = if (gpu) "ai_initialization" else "ai_processing")
            } else failure
            // Only a LocalStreamServer lease has an upstream diagnosis. Its 404/416/502 then
            // describe the loopback request, never the media server, so they do not classify.
            val proxyStatus = original.mpvCode == -13 && original.httpStatus != 0
            val selected = if (upstream != null && (original.reason == "unknown" || proxyStatus ||
                    original.reason == "unknown_format" && upstream.reason != "unknown")) upstream else original
            return selected.copy(mpvCode = original.mpvCode).json().put("code", code)
                .put("message", safeDetail(original.detail)).put("native_detail", if (selected !== original || original.mpvCode != 0) safeDetail(original.detail) else "")
        }

        fun cancelled(error: Throwable): Boolean = error is InterruptedIOException && error !is SocketTimeoutException ||
            error is java.util.concurrent.CancellationException || (error is PlaybackFailureException && error.failure.reason == "cancelled")
    }
}

internal class PlaybackFailureException(val failure: PlaybackFailure, cause: Throwable? = null) : IOException(failure.detail, cause)
