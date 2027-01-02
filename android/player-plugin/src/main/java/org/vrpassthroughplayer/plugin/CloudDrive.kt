package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.net.HttpCookie
import java.net.URI

internal class CloudFile(val name: String, val folder: Boolean, val size: Long, val id: String, val pickCode: String = "", val modified: Long = -1, val objectId: String = id, val canDelete: Boolean = false, val canRename: Boolean = false, val created: Long? = null,
    /** The drive keeps a small picture of this file. Only the core knows where. */
    val thumb: Boolean = false)
internal class CloudLink(val url: String, val headers: (URI) -> Map<String, String>)
internal data class CloudPage(val files: List<CloudFile>, val nextOffset: Int, val total: Int = -1,
    val pageSize: Int = CloudDrive.PAGE_SIZE, val rawCount: Int = files.size,
    val rawIds: List<String> = files.map { "id:" + it.objectId.ifEmpty { it.id } },
    val freshness: ListingFreshness = ListingFreshness.UNKNOWN)

internal fun JSONObject.cloudObjectId(key: String): String {
    val value = opt(key)
    return if (value is String || value is Number) value.toString() else ""
}

// Only for raw_ids in the load-all cursor. A skipped slot cannot collide with an opaque
// provider ID or a usable path, and must never become a CloudFile or a file operation target.
internal fun cloudPageKey(id: String, pathName: String?, offset: Int, index: Int): String = when {
    id.isNotEmpty() -> "id:$id"
    pathName != null -> "name:$pathName"
    else -> "skip:$offset:$index"
}

internal enum class ListingFreshness(val wire: String) {
    FRESH("fresh"), CACHED("cached"), UNKNOWN("unknown");

    companion object {
        fun fromCacheHit(value: Any?): ListingFreshness = when (value) {
            true -> CACHED
            false -> FRESH
            else -> UNKNOWN
        }
    }
}

/** Read-only legacy 115 adapter. Baidu accounts use OpenList OAuth exclusively. */
internal class CloudDrive(val provider: String, private val cookie: String, private val http: CloudTransport = CloudHttp,
    private val metadata: CloudMetadata = CloudMetadata()) : CloudClient {
    init { require(provider == P115 && CloudHttp.validCookie(cookie)) }
    private fun request(operation: String, url: String, form: Map<String,String>?): CloudResponse {
        val token = http as? CloudCancellation
        val owner = token?.let { "${it.kind}=${it.owner}" } ?: "background=0"
        val rid = requestNumber.incrementAndGet()
        val fields = "legacy_rid=$rid $owner account=${metadata.diagnosticNumber} driver=115_cookie op=$operation"
        val started = System.nanoTime()
        CloudRequestTrail.record("$fields stage=http_send attempt=1")
        var outcome = "error"
        try {
            return http.request(url, cookie, form).also { outcome = "finished" }
        } catch (e: Exception) {
            if (token?.cancelled == true) outcome = "cancelled"
            else if (generateSequence<Throwable>(e) { it.cause }.any { it is java.net.SocketTimeoutException }) outcome = "timeout"
            throw e
        } finally { CloudRequestTrail.record("$fields stage=$outcome elapsed_ms=${(System.nanoTime()-started)/1_000_000}") }
    }
    private fun get(url: String, values: Map<String, String> = emptyMap()) = request("directory", CloudHttp.query(url, values), null)
    private fun checked(response: CloudResponse): JSONObject {
        val json = response.json
        if (json.opt("state") != true && json.opt("state")?.toString() != "1") {
            throw CloudDiagnostics.providerFailure(json)
        }
        return json
    }

    override fun list(path: String): List<CloudFile> {
        val result = ArrayList<CloudFile>()
        visit(path) { result.addAll(it); false }
        return result
    }
    override fun page(path: String, offset: Int, refresh: Boolean): CloudPage = readPage(path, offset, refresh, "source")
    override fun orderedPage(path: String, offset: Int, refresh: Boolean, order: String): CloudPage = readPage(path, offset, refresh, order)
    private fun readPage(path: String, offset: Int, refresh: Boolean, order: String): CloudPage {
        require(path.startsWith('/') && path.split('/').none { it == "." || it == ".." || '\u0000' in it || '\\' in it }) { "directory.request: invalid remote path" }
        require(offset >= 0 && offset <= Int.MAX_VALUE - PAGE_SIZE) { "directory.request: invalid page offset" }
        require(order == "source" || order in CloudSortedPages.ORDERS) { "directory.request: invalid sort order" }
        if (Thread.currentThread().isInterrupted) throw CloudFailure()
        if (refresh) metadata.invalidate(path)
        metadata.page(path, offset, order)?.let { return it.copy(freshness = ListingFreshness.CACHED) }
        val page = page115(path, offset, order)
        val keys = page.files.map { (if (it.folder) "d" else "f") + it.id }
        if (keys.toSet().size != keys.size) throw CloudFailure()
        // An endpoint ignoring offset must not create an endless series of identical pages.
        if (offset > 0 && page.files.isNotEmpty()) {
            val previous = metadata.previous(path, offset, order)
            if (previous != null && previous.files.map { (if (it.folder) "d" else "f") + it.id } == keys) throw CloudFailure()
        }
        if (Thread.currentThread().isInterrupted) throw CloudFailure()
        page.files.forEach { metadata.put(CloudPaths.child(path, it.name), it) }
        metadata.put(path, offset, page, order)
        return page
    }
    private fun page115(path: String, offset: Int, order: String): CloudPage {
        val folder = if (path == "/") "0" else metadata.file(path)?.takeIf { it.folder }?.id
            ?: checked(get("https://webapi.115.com/files/getid", mapOf("path" to path))).get("id").toString()
        if (folder == "0" && path != "/") throw CloudFailure("cloud_file_missing")
        if (path != "/") metadata.put(path, CloudFile(path.substringAfterLast('/'), true, 0, folder))
        val result = ArrayList<CloudFile>()
        val query = mutableMapOf("cid" to folder, "offset" to "$offset", "limit" to "$PAGE_SIZE",
            "show_dir" to "1", "count_folders" to "1", "cur" to "1", "format" to "json")
        if (order != "source") {
            query["fc_mix"] = "0"
            query["o"] = when (order.substringBefore('_')) { "size" -> "file_size"; "modified" -> "user_utime"; else -> "file_name" }
            query["asc"] = if (order.endsWith("desc")) "0" else "1"
        }
        val json = checked(get("https://webapi.115.com/files", query))
        val items = json.getJSONArray("data")
        if (json.has("offset") && json.getInt("offset") != offset) throw CloudFailure()
        if (items.length() > PAGE_SIZE) throw CloudFailure()
        val rawIds = ArrayList<String>(items.length())
        for (i in 0 until items.length()) {
            val item = items.optJSONObject(i)
            // A malformed file ID must not turn the parent cid into a folder entry.
            val directory = item == null || item.isNull("fid") || item.opt("fid") == ""
            val id = item?.cloudObjectId(if (directory) "cid" else "fid").orEmpty()
            rawIds.add(cloudPageKey(id, null, offset, i))
            if (item == null || id.isEmpty()) continue
            val name = item.opt("n") as? String ?: ""
            if (!CloudPaths.validName(name)) continue
            result.add(CloudFile(name, directory, item.optLong("s"), id, item.optString("pc"), item.optLong("te", -1).takeIf { it > 0 }?.times(1000) ?: -1))
        }
        val next = offset + items.length()
        val count = json.getInt("count")
        if (items.length() == 0 && offset < count) throw CloudFailure()
        if (count < 0 || offset > count || next > count) throw CloudFailure(detail = "directory.page: inconsistent total or offset")
        return CloudPage(result, if (next < count) next else -1, count,
            rawCount = items.length(), rawIds = rawIds, freshness = ListingFreshness.FRESH)
    }
    private fun visit(path: String, accept: (List<CloudFile>) -> Boolean) {
        var offset = 0
        val seen = HashSet<String>()
        repeat(5000) {
            val page = page(path, offset)
            for (file in page.files) if (!seen.add((if (file.folder) "d" else "f") + file.id)) throw CloudFailure()
            if (accept(page.files) || page.nextOffset < 0) return
            offset = page.nextOffset
        }
        throw CloudFailure("cloud_folder_too_large")
    }

    override fun find(path: String): CloudFile {
        metadata.file(path)?.takeIf { !it.folder }?.let { return it }
        var found: CloudFile? = null
        visit(path.substringBeforeLast('/').ifEmpty { "/" }) { files ->
            found = files.firstOrNull { !it.folder && it.name == path.substringAfterLast('/') }
            found != null
        }
        return found ?: throw CloudFailure("cloud_file_missing")
    }

    override fun resolve(file: CloudFile): CloudLink {
        if (file.folder || file.size <= 0) throw CloudFailure("cloud_file_missing")
        return run {
            // The plain web endpoint is capped at 200 MB. Use the RSA app endpoint for original videos.
            val response = request("link", "https://proapi.115.com/app/chrome/downurl",
                mapOf("data" to Cloud115Cipher.encrypt(JSONObject().put("pickcode", file.pickCode).toString())))
            val json = checked(response)
            val files = JSONObject(Cloud115Cipher.decrypt(json.getString("data")))
            val entry = files.optJSONObject(file.id) ?: throw CloudFailure("cloud_file_missing")
            if (entry.getLong("file_size") != file.size) throw CloudFailure("cloud_file_changed")
            val url = secureMediaUrl(entry.getJSONObject("url").getString("url"), provider)
            val origin = URI(url)
            val downloadCookies = response.cookies.flatMap { runCatching { HttpCookie.parse(it) }.getOrDefault(emptyList()) }
                .filter { it.name !in setOf("UID", "CID", "SEID", "KID") && !it.hasExpired() }
                .joinToString("; ") { "${it.name}=${it.value}" }
            CloudLink(url) { target -> mediaHeaders().also {
                if (target.host == origin.host && CloudHttp.validCookie(downloadCookies)) it["Cookie"] = downloadCookies
            } }
        }
    }
    private fun mediaHeaders() = mutableMapOf("User-Agent" to CloudHttp.UA,
        "Referer" to "https://115.com/")

    companion object {
        private val requestNumber = java.util.concurrent.atomic.AtomicLong()
        const val PAGE_SIZE = 48
        const val P115 = "115"
        const val BAIDU = "baidu"
        const val OPEN115 = "115_open"
        const val CLIENT115 = "115_client"
        fun direct115(provider: String?) = provider == OPEN115 || provider == CLIENT115
        fun cookie115(provider: String) = provider == P115 || provider == CLIENT115
        const val ONEDRIVE = "onedrive"
        const val ALIYUN = "aliyun_open"
        const val QUARK = "quark_open"
        const val OPEN123 = "123_open"
        const val WEBDAV = "webdav"
        const val THUNDER = "thunder"
        const val GUANGYA = "guangya"
        const val PIKPAK = "pikpak"
        const val BITQIU = "bitqiu"
        const val MOBILE139 = "mobile139"
        fun isWebSession(provider: String) = provider == BITQIU || provider == MOBILE139
        /** Services that list in an order of their own and take no other: the core reads a folder whole to list it by name. */
        fun namedByCore(provider: String) = isWebSession(provider) || provider in setOf(OPEN123, PIKPAK, THUNDER)
        /** The orders the core makes for such a service. PikPak's rows carry the time they were last changed. */
        fun coreOrders(provider: String): Set<String> =
            if (provider == PIKPAK) CloudSortedPages.NAME_ORDERS + CloudSortedPages.TIME_ORDERS else CloudSortedPages.NAME_ORDERS
        val PROVIDERS = linkedMapOf(OPEN115 to "115", CLIENT115 to "115 Client", BAIDU to "百度网盘", ALIYUN to "阿里云盘", QUARK to "夸克网盘", OPEN123 to "123云盘", ONEDRIVE to "OneDrive", WEBDAV to "WebDAV", THUNDER to "迅雷云盘（测试版）", GUANGYA to "光鸭云盘", PIKPAK to "PikPak（测试版）",
            BITQIU to "比特球云盘（测试版）", MOBILE139 to "移动云盘（测试版）")
        // Candidate providers remain outside the Release provider list.
        val TRIAL_PROVIDERS = linkedMapOf<String, String>()
        fun providerName(provider: String) = PROVIDERS[provider] ?: TRIAL_PROVIDERS.getValue(provider)
        private val mediaDomains = mapOf(P115 to listOf("115.com", "115cdn.com", "115cdn.net"),
            BAIDU to listOf("baidu.com", "baidupcs.com"))
        fun within(host: String?, domain: String): Boolean = host == domain || host?.endsWith(".$domain") == true
        // Both initial links and every CDN redirect must use the same policy.
        fun allowedMediaUri(uri: URI, provider: String? = null): Boolean {
            val allowed = if (provider == null) mediaDomains.values.flatten() else mediaDomains[provider].orEmpty()
            return uri.scheme == "https" && uri.port in setOf(-1, 443) && uri.rawUserInfo == null &&
                allowed.any { within(uri.host, it) }
        }
        fun secureMediaUrl(value: String, provider: String): String {
            val original = URI(value)
            val uri = if (original.scheme == "http") URI("https:" + value.substringAfter(':')) else original
            if (!allowedMediaUri(uri, provider)) throw CloudFailure()
            return uri.toASCIIString()
        }
    }
}
