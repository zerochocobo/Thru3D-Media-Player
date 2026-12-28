package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI

// Values passed here are enum labels, process-local sequence numbers and timings only.
internal object CloudRequestTrail {
    private fun preferences(context: android.content.Context) =
        context.getSharedPreferences("cloud_request_diagnostics", android.content.Context.MODE_PRIVATE)

    fun clear(context: android.content.Context) {
        preferences(context).edit().putLong("since_ms", System.currentTimeMillis() + 1).apply()
    }
    fun history(context: android.content.Context): String {
        if (!PlaybackPrivacy.diagnostics) return ""
        val since = preferences(context).getLong("since_ms", 0) / 1000.0
        val lines = runCatching { DiagnosticLogs.logcat(null, "-t", "384", "-v", "epoch", "Thru3DCloud:I", "*:S") }.getOrDefault("")
        return merged(lines.lineSequence().filter {
            val time = it.trimStart().substringBefore(' ').toDoubleOrNull()
            time != null && time >= since && "Thru3DCloud" in it
        }.toList(), since)
    }
    /** The system log rolls over within seconds on a busy headset (of one playback's
     * steps only the cancel was left). Lines it no longer holds come from the app's own copy. */
    private const val KEPT = 256
    private val kept = java.util.ArrayDeque<Pair<Double, String>>()
    internal fun merged(system: List<String>, since: Double): String {
        val own = synchronized(kept) { kept.toList() }.filter { (time, line) ->
            time >= since && system.none { it.endsWith("Thru3DCloud: $line") }
        }.map { (time, line) -> time to "%14.3f kept I Thru3DCloud: %s".format(java.util.Locale.ROOT, time, line) }
        if (own.isEmpty()) return system.joinToString("\n")
        val stamped = system.map { (it.trimStart().substringBefore(' ').toDoubleOrNull() ?: 0.0) to it }
        return (stamped + own).sortedBy { it.first }.joinToString("\n") { it.second }
    }
    internal fun keep(line: String, seconds: Double = System.currentTimeMillis() / 1000.0) = synchronized(kept) {
        kept.addLast(seconds to line)
        while (kept.size > KEPT) kept.removeFirst()
    }
    fun baiduBufferingHistory(cloudHistory: String): String {
        val first = cloudHistory.lineSequence().filter { "baidu_read layer=" in it }
            .mapNotNull { line ->
                val stamp = line.trimStart().substringBefore(' ')
                stamp.toDoubleOrNull() ?: runCatching { java.time.Instant.parse(stamp).toEpochMilli() / 1000.0 }.getOrNull()
            }.minOrNull() ?: return ""
        val log = runCatching {
            DiagnosticLogs.logcat(android.os.Process.myPid(), "-t", "30000", "-v", "epoch", "QuestMpvSource:I", "*:S")
        }.getOrDefault("")
        return log.lineSequence().filter { line ->
            ("[cplayer] Enter buffering " in line || "[cplayer] End buffering " in line) &&
                (line.trimStart().substringBefore(' ').toDoubleOrNull() ?: 0.0) >= first
        }.toList().takeLast(128).joinToString("\n")
    }
    fun record(line: String) {
        if (!PlaybackPrivacy.diagnostics) return
        keep(line)
        runCatching { android.util.Log.i("Thru3DCloud", line) }
    }
}

/** Error DTOs contain bounded, redacted diagnostics, never a response body or stack trace. */
internal object CloudDiagnostics {
    /** Counts before and after the library filter, never folder names, paths or object IDs. */
    fun thunderPage(depth: Int, offset: Int, page: CloudPage, entries: JSONArray): String {
        var folders = 0
        var videos = 0
        for (i in 0 until entries.length()) {
            val entry = entries.getJSONObject(i)
            if (entry.optBoolean("container")) folders++ else if (entry.optString("kind") == "video") videos++
        }
        return "thunder_list depth=$depth offset=$offset rows=${page.rawCount} folders=${page.files.count { it.folder }}" +
            " listed_folders=$folders listed_videos=$videos more=${page.nextOffset >= 0} freshness=${page.freshness.wire}"
    }

    private val header = Regex("(?im)(cookie|set-cookie|authorization|addition)[\"']?\\s*[:=][^\\r\\n]*")
    private val secret = Regex("(?i)(\"?(?:access_token|refresh_token|token|password|passwd|client_secret|secret|sign|signature|UID|CID|SEID|KID|Os_SSo_Sid|RMKEY|user[_-]platform)\"?\\s*[:=]\\s*)(?:\"[^\"\\r\\n]*\"|'[^'\\r\\n]*'|[^\\s,;}&]+)")
    private val url = Regex("(?i)https?://[^\\s<>\"']+")
    fun sanitize(value: String): String {
        val headers = header.replace(value) { "${it.groupValues[1]}: [redacted]" }
        val secrets = secret.replace(headers) { "${it.groupValues[1]}[redacted]" }
        return url.replace(secrets) {
            val host = runCatching { URI(it.value).host }.getOrNull()
            if (host.isNullOrBlank()) "[URL redacted]" else "https://$host/[redacted]"
        }.map { if (it.isISOControl() && it != '\n' && it != '\t') ' ' else it }.joinToString("").trim().let {
            if (it.length > 4096) it.take(4096) + "…" else it
        }
    }
    fun failure(stage: String, error: Exception): CloudFailure {
        if (error is CloudFailure) return error
        // JSON exceptions may quote the entire payload. Only their type is diagnostic.
        val message = if (error is org.json.JSONException) "Invalid cloud response" else error.message.orEmpty()
        // A bare Kotlin require failure is otherwise indistinguishable from a transport error.
        // Retain one application source location, never a full stack or filesystem path.
        val location = if (error is IllegalArgumentException) error.stackTrace.firstOrNull {
            it.className.startsWith("org.vrpassthroughplayer.plugin.")
        }?.let { " @ ${it.className.substringAfterLast('.')}.${it.methodName}:${it.lineNumber}" }.orEmpty() else ""
        // A mount whose provider declined the token refresh fails to initialise inside the core,
        // which reaches here as an exception rather than a JSON result (see checkCore).
        val reason = if (signInNeeded(message.lowercase())) "cloud_login_required" else "cloud_unavailable"
        return CloudFailure(reason, "$stage: ${error.javaClass.simpleName}: $message$location", cause = error)
    }
    /** The drivers' two wordings for a sign-in the provider no longer accepts. CWJ7SFTX: Quark answers the refresh
     *  with an empty token, which the panel showed as "no specific cause". */
    private fun signInNeeded(text: String) = "sign in required" in text || "empty token returned from official api" in text
    /** 115's own numbers for the same thing. */
    val signInCodes = setOf("99", "911", "990001", "40101032")
    fun checkCore(result: JSONObject, route: String): JSONObject {
        val code = result.optInt("code")
        if (code == 200) return result
        if (route == "/remove115" && result.opt("delete_started") == false)
            throw CloudDeleteRejected(if (result.optString("delete_reason") == "changed")
                "Cloud file changed. Refresh the folder" else "File deletion failed")
        val message = result.optString("message")
        if (message in setOf("Search expired. Search again", "Search scope unavailable", "Search result limit reached", "Folder too large to search", "Invalid search"))
            throw IllegalStateException(message)
        val detail = result.optString("error_detail").ifBlank { message }
        if (result.optString("error_reason") in setOf("cloud_login_required", "cloud_membership_required"))
            throw CloudFailure(result.getString("error_reason"), "OpenList $route · code $code", apiCode = code.takeIf { it != 0 })
        if (result.optString("error_reason") in setOf("cloud_page_expired", "cloud_location_expired", "cloud_metadata_limit"))
            throw CloudFailure(result.getString("error_reason"), detail, apiCode = code.takeIf { it != 0 })
        // Moved or deleted since it was listed or played: not a connection failure.
        if (result.optString("error_reason") in setOf("cloud_file_missing", "cloud_answer_unusable"))
            throw CloudFailure(result.getString("error_reason"), "OpenList $route · code $code\n$detail", apiCode = code.takeIf { it != 0 })
        // Drivers report these provider rejections as text; the screens need them as reasons.
        val reason = detail.lowercase().let {
            when {
                "membership required" in it -> "cloud_membership_required"
                // Token drivers say this only when the provider declined the refresh, never for an outage.
                signInNeeded(it) -> "cloud_login_required"
                else -> ""
            }
        }
        if (reason.isNotEmpty())
            throw CloudFailure(reason, "OpenList $route · code $code\n$detail", apiCode = code.takeIf { it != 0 })
        throw CloudFailure(detail = "OpenList $route · code $code\n$detail", apiCode = code.takeIf { it != 0 })
    }
    fun providerFailure(json: JSONObject): CloudFailure {
        val codes = listOf("errno", "errNo", "code").mapNotNull { key ->
            json.opt(key)?.takeIf { it.toString().matches(Regex("-?[0-9]+")) }?.toString()
        }
        val code = codes.firstOrNull { it != "0" } ?: codes.firstOrNull().orEmpty()
        val message = listOf("error", "errmsg", "msg", "message").firstNotNullOfOrNull { key ->
            (json.opt(key) as? String)?.takeIf { it.isNotBlank() }
        }.orEmpty()
        val reason = if (code in signInCodes) "cloud_login_required" else "cloud_unavailable"
        return CloudFailure(reason, "115 code: ${code.ifEmpty { "unknown" }}, message: $message", apiCode = code.toIntOrNull())
    }
    fun response(error: Exception, stage: String): JSONObject {
        val failure = failure(stage, error)
        return JSONObject().put("state", "error").put("error", failure.message)
            .put("error_reason", failure.reason).put("error_detail", failure.detail)
    }
}
