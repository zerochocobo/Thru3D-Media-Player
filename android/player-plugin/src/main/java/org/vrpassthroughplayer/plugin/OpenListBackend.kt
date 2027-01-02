package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import org.vrpassthroughplayer.cloudcore.Cloudcore
import java.io.File
import java.net.HttpURLConnection
import java.net.URI
import java.util.UUID

/** Mount secrets live in the encrypted core database; account IDs keep cloud paths stable. */
internal object OpenListBackend {
    private val drivers = OpenListAuth.drivers + (CloudDrive.CLIENT115 to "115 Client") + (CloudDrive.WEBDAV to "WebDav") +
        (CloudDrive.THUNDER to "ThunderPlayer") + (CloudDrive.GUANGYA to "GuangyaPlayer") + (CloudDrive.PIKPAK to "PikPakPlayer") +
        (CloudDrive.BITQIU to "BitQiuPlayer") + (CloudDrive.MOBILE139 to "Mobile139Player")
    fun supported(provider: String) = provider in drivers
    @Volatile private var initialized = false
    @Synchronized fun updateDiagnostics(clear: Boolean = false) {
        if (!initialized) return
        if (clear) Cloudcore.configureRequestDiagnostics(false)
        Cloudcore.configureRequestDiagnostics(PlaybackPrivacy.diagnostics)
        Cloudcore.configureReadDiagnostics(BuildConfig.DEBUG && PlaybackPrivacy.diagnostics)
    }
    fun requestDiagnostics(): String = if (initialized && PlaybackPrivacy.diagnostics) Cloudcore.requestDiagnostics() else ""
    @Synchronized fun start(context: Context) {
        if (initialized) return
        try {
            Cloudcore.request("POST", "/thunder-development", JSONObject().put("enabled", true).toString())
            Cloudcore.start(File(context.noBackupFilesDir, "openlist-vr-v1").absolutePath, CloudSecret.key(context))
            Cloudcore.setRequestLogSink { line -> CloudRequestTrail.record(line) }
            initialized = true
            updateDiagnostics()
        } catch (_: Exception) { throw CloudFailure("cloud_store_unavailable") }
    }
    fun request(method: String, route: String, body: JSONObject? = null, cancellation: CloudCancellation? = null): JSONObject {
        val result = try {
            if (cancellation == null) JSONObject(Cloudcore.request(method, route, body?.toString() ?: ""))
            else {
                val key = Cloudcore.newTrackedRequest(cancellation.kind, cancellation.owner.toLong())
                try {
                    cancellation.attachAction { Cloudcore.cancelRequest(key) }
                    JSONObject(Cloudcore.requestCancelable(method, route, body?.toString() ?: "", key))
                } finally { cancellation.detachAction(); Cloudcore.cancelRequest(key) }
            }
        }
        catch (error: Exception) { throw CloudDiagnostics.failure("OpenList $route", error) }
        return CloudDiagnostics.checkCore(result, route)
    }
    // This call bypasses the normal list, search and thumbnail caches. The opaque
    // owner is only attached by Android; the renderer supplies a picker token.
    internal fun hiddenCopyFolders(access: Hidden115Sessions.Access, path: String, folder: String, offset: Int,
                                  call: (JSONObject) -> JSONObject): CopyFolderPage {
        require(!access.locking && offset >= 0 && (path == "/") == folder.isEmpty())
        val data = call(JSONObject().put("mount", access.mount).put("owner", access.owner).put("action", "copy_folders")
            .put("path", path).put("id", folder).put("offset", offset)).getJSONObject("data")
        val rows = data.getJSONArray("items")
        val next = data.getInt("next")
        require(next == -1 || next > offset)
        val entries = JSONArray()
        for (i in 0 until rows.length()) {
            val row = rows.getJSONObject(i)
            val name = row.getString("name")
            val id = row.getString("id")
            require(id.isNotEmpty() && id.all { it in '0'..'9' })
            entries.put(JSONObject().put("title", name).put("path", CloudPaths.child(path, name))
                .put("folder", id).put("hidden", row.getBoolean("hidden")))
        }
        return CopyFolderPage(entries, next)
    }

    internal fun copyTarget(account: JSONObject, path: String, folder: String, name: String,
                            access: Hidden115Sessions.Access? = null): JSONObject {
        val mount = account.getString("mount")
        val provider = account.getString("provider")
        val body = JSONObject().put("mount", mount).put("driver", drivers.getValue(provider)).put("path", path)
            .put("folderID", folder).put("name", name)
        if (access != null) {
            require(provider == CloudDrive.CLIENT115 && !access.locking && access.mount == mount && access.account == account.getString("id"))
            body.put("owner", access.owner)
        }
        return body
    }

    fun createCopyFolder(account: JSONObject, path: String, folder: String, name: String, stop: CloudCancellation,
                         access: Hidden115Sessions.Access? = null): Pair<String, String> {
        val body = copyTarget(account, path, folder, name, access)
        val key = Cloudcore.newTrackedRequest("browse", stop.owner.toLong())
        return try {
            stop.attachAction { Cloudcore.cancelRequest(key) }
            val result = JSONObject(Cloudcore.createUploadFolder(key, body.toString()))
            result.optString("result", "failed") to result.optString("folder")
        } finally {
            stop.detachAction()
            Cloudcore.cancelRequest(key)
        }
    }

    fun copyFile(account: JSONObject, path: String, folder: String, source: CopyInput, stop: CloudCancellation,
                 access: Hidden115Sessions.Access? = null, progress: (Int) -> Unit): String {
        val body = copyTarget(account, path, folder, source.file.name, access)
            .put("size", source.size).put("modified", source.modified)
        val key = Cloudcore.newTrackedRequest("upload", stop.owner.toLong())
        return try {
            stop.attachAction { Cloudcore.cancelRequest(key) }
            val response = Cloudcore.uploadLocal(key, body.toString(), source.file.absolutePath) { progress(it.toInt()) }
            JSONObject(response).optString("result", "failed")
        } catch (_: Exception) {
            "check"
        } finally {
            stop.detachAction()
            Cloudcore.cancelRequest(key)
        }
    }

    fun create115Client(cookie: String, call: (String, String, JSONObject?) -> JSONObject =
        { method, route, body -> request(method, route, body) }): JSONObject {
        require(CloudHttp.validCookie(cookie))
        val fields = cookie.split(';').map { it.trim() }.filter { it.substringBefore('=') in setOf("UID", "CID", "SEID", "KID") }
        val names = fields.map { it.substringBefore('=') }
        require(names.containsAll(listOf("UID", "CID", "SEID")) && names.distinct().size == names.size)
        return create(CloudDrive.CLIENT115, JSONObject().put("cookie", fields.joinToString("; ")).put("root_folder_id", "0"), call)
    }

    fun create(credential: OpenListAuth.Credential) = create(credential.provider, credential.addition())
    fun createThunder(credential: JSONObject): JSONObject {
        return create(CloudDrive.THUNDER, ThunderAuth.credential(credential))
    }
    fun createGuangya(credential: JSONObject): JSONObject = create(CloudDrive.GUANGYA, GuangyaWebLogin.addition(credential))
    fun createPikpak(credential: JSONObject): JSONObject = create(CloudDrive.PIKPAK, PikpakWebLogin.addition(credential))
    /** Copy only the headers needed by this driver. Other browser/session data stays out of the mount. */
    fun createWebSession(provider: String, addition: JSONObject,
        call: (String, String, JSONObject?) -> JSONObject = { method, route, body -> request(method, route, body) }): JSONObject {
        val headers = CloudLoginFailure.at(CloudLoginFailure.Stage.CREDENTIAL) {
            fun field(key: String, limit: Int): String {
                val value = addition.opt(key)
                require(value is String && value.isNotBlank() && value.length <= limit && value.all { it.code in 32..126 })
                return value
            }
            when (provider) {
                CloudDrive.BITQIU -> {
                    val cookie = field("cookie", 16384)
                    require(cookie.split(';').all { '=' in it && it.substringBefore('=').trim().isNotEmpty() })
                    JSONObject().put("cookie", cookie).put("user_agent", field("user_agent", 512))
                        .put("user_platform", field("user_platform", 128))
                }
                CloudDrive.MOBILE139 -> JSONObject().put("authorization", field("authorization", 16384))
                else -> throw IllegalArgumentException()
            }
        }
        return create(provider, headers, call)
    }
    fun createWebDav(connection: RemoteWebDav.Connection): JSONObject =
        create(CloudDrive.WEBDAV, connection.addition()).apply {
            val fields = connection.metadata()
            fields.keys().forEach { put(it, fields.get(it)) }
        }
    fun webDavConnection(account: JSONObject): RemoteWebDav.Connection {
        require(account.getString("provider") == CloudDrive.WEBDAV && account.getInt("core_id") > 0)
        val storage = request("GET", "/account?id=" + account.getInt("core_id")).getJSONObject("data")
        require(storage.getString("mount_path") == account.getString("mount") && storage.getString("driver") == "WebDav")
        return RemoteWebDav.fromAddition(JSONObject(storage.getString("addition")))
    }
    private fun create(provider: String, addition: JSONObject,
        call: (String, String, JSONObject?) -> JSONObject = { method, route, body -> request(method, route, body) }): JSONObject {
        val mount = "/" + UUID.randomUUID().toString()
        val body = JSONObject().put("mount_path", mount).put("driver", drivers.getValue(provider))
            .put("addition", addition.toString()).put("cache_expiration", 5)
            .put("web_proxy", true).put("webdav_policy", "native_proxy").put("down_proxy_url", "").put("disabled", false)
        var id = 0
        var stage = CloudLoginFailure.Stage.MOUNT
        try {
            id = call("POST", "/create", body).getJSONObject("data").getInt("id")
            require(id > 0)
            val account = JSONObject().put("core_id", id).put("mount", mount).put("provider", provider)
            stage = CloudLoginFailure.Stage.ROOT
            Client(mount, provider, call = call).page("/")
            return account
        } catch (error: Exception) {
            // CreateStorage persists failed initializations too. Remove only this attempted mount.
            if (id <= 0) runCatching {
                val all = call("GET", "/accounts?page=1&per_page=10000", null).getJSONObject("data").getJSONArray("content")
                for (i in 0 until all.length()) if (all.getJSONObject(i).optString("mount_path") == mount) id = all.getJSONObject(i).getInt("id")
            }
            if (id > 0) runCatching { call("POST", "/delete?id=$id", null) }
            throw CloudLoginFailure(stage, error)
        }
    }
    fun remove(id: Int) { require(id > 0); request("POST", "/delete?id=$id") }
    fun client(account: JSONObject, cancellation: CloudCancellation? = null, folderId: String = ""): Client {
        if (!supported(account.optString("provider")) || !account.has("mount") || account.optInt("core_id") <= 0)
            throw CloudFailure("cloud_login_required")
        return Client(account.getString("mount"), account.getString("provider"), folderId) { method, route, body ->
            request(method, route, body, cancellation)
        }
    }

    internal class Client(private val mount: String, private val provider: String, private val folderId: String = "",
        private val stream: (String) -> String = { Cloudcore.stream(it) },
        private val now: () -> Long = { System.nanoTime() / 1_000_000 },
        private val call: (String, String, JSONObject?) -> JSONObject = { method, route, body -> request(method, route, body) }) : CloudClient {
        override val canDelete = CloudDrive.direct115(provider)
        override val canRename = CloudDrive.direct115(provider)
        private data class Found(val file: CloudFile, val expires: Long, val stream: String)
        private var freshlyFound: Found? = null
        init { require(mount.matches(Regex("/[0-9a-f-]{36}"))) }
        private fun absolutePath(remote: String): String {
            require(remote.startsWith('/') && remote.split('/').none { it == "." || it == ".." || '\u0000' in it || '\\' in it }) {
                "directory.request: invalid remote path"
            }
            return mount + if (remote == "/") "" else remote
        }
        override fun page(path: String, offset: Int, refresh: Boolean): CloudPage = readPage(path, offset, refresh, "source")
        override fun orderedPage(path: String, offset: Int, refresh: Boolean, order: String): CloudPage = readPage(path, offset, refresh, order)

        override fun sizedPage(path: String, offset: Int, refresh: Boolean, order: String, size: Int): CloudPage =
            readPage(path, offset, refresh, order, CloudPaging.size(provider, size))

        private fun readPage(path: String, offset: Int, refresh: Boolean, order: String, pageSize: Int = CloudDrive.PAGE_SIZE): CloudPage {
            require(offset >= 0 && offset <= Int.MAX_VALUE - pageSize &&
                (canDelete || offset % pageSize == 0)) { "directory.request: invalid page offset" }
            require(CloudSortedPages.validOrder(order) && (!order.startsWith("mixed_") || provider in setOf(CloudDrive.OPEN115, CloudDrive.CLIENT115, CloudDrive.WEBDAV))) { "directory.request: invalid sort order" }
            val byCreation = order.removePrefix("mixed_") in CloudSortedPages.CREATION_ORDERS
            require(!byCreation || provider == CloudDrive.CLIENT115) { "directory.request: creation time order unavailable" }
            require(!CloudDrive.namedByCore(provider) || order == "source" || order in CloudDrive.coreOrders(provider)) { "directory.request: invalid sort order" }
            absolutePath(path)
            val started = System.nanoTime()
            val data = if (canDelete) call("POST", "/list115", JSONObject().put("mount", mount).put("path", path)
                .put("page_size", pageSize).put("offset", offset).put("refresh", refresh).put("order", order).put("folder_id", folderId)).getJSONObject("data")
            else call("POST", "/directory", JSONObject().put("mount", mount).put("path", path).put("folder_id", folderId)
                .put("page_size", pageSize).put("offset", offset).put("order", order).put("refresh", refresh)).getJSONObject("data")
            val items = data.optJSONArray("content") ?: org.json.JSONArray()
            val total = data.getInt("total")
            if (canDelete && BuildConfig.DEBUG && PlaybackPrivacy.diagnostics) runCatching {
                val timing = data.optJSONObject("paging")
                val folder = timing?.optString("folder")?.takeIf { it in setOf("provided_id", "path_lookup", "memory", "root") } ?: "unknown"
                android.util.Log.i("QuestCloudPaging", "provider=115 mode=native limit=$pageSize offset=$offset rows=${items.length()} total=$total " +
                    "folder=$folder cache_hit=${timing?.optBoolean("cache_hit") ?: false} resolve_ms=${timing?.optLong("resolve_ms", -1) ?: -1} " +
                    "list_ms=${timing?.optLong("list_ms", -1) ?: -1} elapsed_ms=${(System.nanoTime() - started) / 1_000_000}")
            }
            if (total < -1 || items.length() > pageSize || canDelete && (total < 0 || offset > total ||
                offset.toLong() + items.length() > total || items.length() == 0 && offset < total))
                throw CloudFailure(detail = "directory.page: offset=$offset, total=$total, rows=${items.length()}")
            val ids = List(items.length()) { items.optJSONObject(it)?.cloudObjectId("id").orEmpty() }
            val slots = arrayOfNulls<CloudFile>(items.length())
            val pathOnly = HashMap<String, Int>()
            for (i in ids.indices) {
                val item = items.optJSONObject(i) ?: continue
                val name = item.opt("name") as? String ?: continue
                val directory = try { item.getBoolean("is_dir") } catch (_: org.json.JSONException) { continue }
                if (!CloudPaths.validName(name)) continue
                if (ids[i].isEmpty()) {
                    // 115 needs an object ID. Path-based drivers such as WebDAV can use
                    // a unique name, but picking either of two indistinguishable rows is unsafe.
                    if (canDelete) continue
                    val previous = pathOnly.putIfAbsent(name, i)
                    if (previous != null) {
                        slots[previous] = null
                        continue
                    }
                }
                val child = CloudPaths.child(path, name)
                slots[i] = CloudFile(name, directory, item.optLong("size"), child,
                    modified = if (item.has("modified_ms")) item.optLong("modified_ms", -1) else runCatching { java.time.OffsetDateTime.parse(item.optString("modified")).toInstant().toEpochMilli() }.getOrDefault(-1),
                    objectId = if (item.isNull("id")) child else ids[i], canDelete = canDelete && item.optBoolean("can_delete"),
                    canRename = canRename && item.optBoolean("can_rename"),
                    created = if (byCreation) item.optLong("created_ms", -1) else null,
                    thumb = !directory && item.optBoolean("thumb"))
            }
            val files = slots.filterNotNull()
            // A drive can hold different objects under one name (115; Quark in ). Keep their
            // metadata visible; the row key still detects a row the provider sent twice, and find()
            // rejects ambiguous paths.
            if (files.map(::rowKey).toSet().size != files.size) throw CloudFailure(detail = "directory.page: provider repeated a row")
            val next = if (canDelete) { if (offset + items.length() < total) offset + items.length() else -1 } else data.getInt("next_offset")
            if (!canDelete && next != -1 && next != offset + pageSize) throw CloudFailure(detail = "directory.page: invalid continuation")
            val cacheHit = if (canDelete) data.optJSONObject("paging")?.opt("cache_hit") else data.opt("cache_hit")
            return CloudPage(files, next, total, pageSize, items.length(),
                ids.mapIndexed { i, id -> cloudPageKey(id, slots[i]?.name, offset, i) },
                ListingFreshness.fromCacheHit(cacheHit))
        }
        /** The small picture the drive keeps of a listed file. Null: it has none worth showing. A failure says
         * nothing about the file. */
        fun thumbnail(file: CloudFile): ByteArray? {
            val data = call("POST", "/thumbnail", JSONObject().put("mount", mount).put("id", file.objectId)
                .put("size", file.size).put("modified_ms", file.modified)).getJSONObject("data")
            return when (val result = data.optString("result")) {
                "ready" -> java.util.Base64.getDecoder().decode(data.getString("picture"))
                "none" -> null
                else -> throw CloudThumbnailFailure(result)
            }
        }
        /** 115 object IDs are unique. Elsewhere the ID may be absent, so the name stays part of the key:
         * two rows are one repeated row only when both match (no valid name holds a slash). */
        private fun rowKey(file: CloudFile) = if (canDelete) file.objectId else file.objectId + "/" + file.name
        override fun list(path: String): List<CloudFile> {
            val files = ArrayList<CloudFile>()
            val seen = HashSet<String>()
            var offset = 0
            repeat(5000) {
                val page = page(path, offset)
                page.files.forEach { if (!seen.add(rowKey(it))) throw CloudFailure() }
                files.addAll(page.files)
                if (page.nextOffset < 0) return files
                offset = page.nextOffset
            }
            throw CloudFailure("cloud_folder_too_large")
        }
        fun search(path: String, query: String, scope: String, kind: String, cursor: String, refresh: Boolean, cancellation: CloudCancellation? = null): JSONObject {
            require(!CloudDrive.isWebSession(provider)) { "Search scope unavailable" }
            absolutePath(path)
            val body = JSONObject().put("mount", mount).put("path", path).put("query", query)
                .put("scope", scope).put("kind", kind).put("cursor", cursor).put("refresh", refresh)
            return (if (cancellation == null) call("POST", "/search", body) else request("POST", "/search", body, cancellation)).getJSONObject("data")
        }
        fun resolveSearch(path: String, token: String, cancellation: CloudCancellation? = null): JSONObject {
            require(!CloudDrive.isWebSession(provider)) { "Search scope unavailable" }
            absolutePath(path)
            val body = JSONObject().put("mount", mount).put("token", token)
            return (if (cancellation == null) call("POST", "/searchresolve", body) else request("POST", "/searchresolve", body, cancellation)).getJSONObject("data")
        }
        override fun find(path: String): CloudFile = find(path, "")
        /** These open a file by its ID; the others by its path, where the core takes the first file of that name. */
        private val opensById = provider == CloudDrive.THUNDER || provider == CloudDrive.GUANGYA || provider == CloudDrive.PIKPAK ||
            CloudDrive.isWebSession(provider)
        /** [chosen] is the object ID of the row the viewer pressed: it decides between files of one name, and nothing else. */
        private fun find(path: String, chosen: String): CloudFile {
            if (canDelete) {
                synchronized(this) { freshlyFound = null }
                return find115(path)
            }
            val matches = list(path.substringBeforeLast('/').ifEmpty { "/" })
                .filter { it.name == path.substringAfterLast('/') }
                .let { all -> all.filter { opensById && all.size > 1 && chosen.isNotEmpty() && !it.folder && it.objectId == chosen }.ifEmpty { all } }
            if (matches.size > 1) throw CloudFailure("cloud_file_ambiguous")
            return matches.singleOrNull()?.takeIf { !it.folder } ?: throw CloudFailure("cloud_file_missing")
        }
        override fun findForPlayback(path: String, selected: CloudFile?): CloudFile {
            if (!canDelete) return find(path, selected?.takeIf { it.id == path && !it.folder }?.objectId.orEmpty())
            val id = selected?.takeIf { it.id == path && !it.folder && it.objectId.matches(Regex("[1-9][0-9]{0,127}")) }?.objectId.orEmpty()
            return find115(path, id)
        }
        override fun companions(path: String, pageFiles: List<CloudFile>): List<CloudFile> {
            if (!canDelete) return super.companions(path, pageFiles)
            absolutePath(path)
            val started = System.nanoTime()
            val data = call("POST", "/companions115", JSONObject().put("mount", mount).put("path", path).put("folder_id", folderId)).getJSONObject("data")
            val rows = data.getJSONArray("content")
            playbackTiming("companion_search rows=${rows.length()} elapsed_ms=${(System.nanoTime() - started) / 1_000_000}")
            val parent = path.substringBeforeLast('/').ifEmpty { "/" }
            return (0 until rows.length()).map { i ->
                val item = rows.getJSONObject(i)
                val name = item.getString("name")
                require(CloudPaths.validName(name))
                CloudFile(name, item.getBoolean("is_dir"), item.optLong("size"), CloudPaths.child(parent, name),
                    modified = item.optLong("modified_ms", -1), objectId = item.getString("id"))
            }
        }
        private fun find115(path: String, id: String = ""): CloudFile {
            absolutePath(path)
            val started = System.nanoTime()
            playbackTiming("locate_start parent_hint=${folderId.isNotEmpty()}")
            val response = call("POST", "/stat115", JSONObject().put("mount", mount).put("path", path).put("id", id).put("folder_id", folderId))
            val mode = response.optJSONObject("lookup")?.optString("folder")?.takeIf { it in setOf("object_id", "exact_path", "folder_child") } ?: "unknown"
            playbackTiming("locate folder=$mode elapsed_ms=${(System.nanoTime() - started) / 1_000_000}")
            val item = response.getJSONObject("data")
            if (item.getBoolean("is_dir")) throw CloudFailure("cloud_file_missing")
            val file = CloudFile(item.getString("name"), false, item.optLong("size"), path,
                modified = item.optLong("modified_ms", -1), objectId = item.getString("id"),
                canDelete = item.optBoolean("can_delete"), canRename = item.optBoolean("can_rename"))
            if (file.name != path.substringAfterLast('/') || id.isNotEmpty() && file.objectId != id) throw CloudFailure("cloud_file_changed")
            synchronized(this) { freshlyFound = Found(file, now() + 10_000, response.getString("stream")) }
            return file
        }
        override fun remove(path: String, file: CloudFile) {
            check(canDelete && file.canDelete && path != "/" && file.id == path)
            call("POST", "/remove115", JSONObject().put("mount", mount).put("path", path).put("id", file.objectId)
                .put("folder", file.folder).put("size", file.size).put("modified", file.modified).put("folder_id", folderId))
        }
        override fun rename(path: String, file: CloudFile, newName: String) {
            check(canRename && file.canRename && path != "/" && file.id == path)
            call("POST", "/rename115", JSONObject().put("mount", mount).put("path", path).put("id", file.objectId)
                .put("folder", file.folder).put("size", file.size).put("modified", file.modified).put("new_name", newName).put("folder_id", folderId))
        }
        override fun freshMatches(parent: String, queries: List<String>): List<CloudFile>? {
            if (!canDelete) return null
            absolutePath(parent)
            val rows = call("POST", "/matches115", JSONObject().put("mount", mount).put("path", parent)
                .put("folder_id", folderId).put("queries", org.json.JSONArray(queries))).getJSONObject("data").getJSONArray("content")
            return (0 until rows.length()).map { i ->
                val item = rows.getJSONObject(i)
                val name = item.getString("name")
                require(CloudPaths.validName(name))
                CloudFile(name, item.getBoolean("is_dir"), item.optLong("size"), CloudPaths.child(parent, name),
                    modified = item.optLong("modified_ms", -1), objectId = item.getString("id"),
                    canDelete = item.optBoolean("can_delete"), canRename = item.optBoolean("can_rename"))
            }
        }
        override fun containsObject(file: CloudFile): Boolean? {
            if (!canDelete) return null
            absolutePath(file.id)
            return call("POST", "/exists115", JSONObject().put("mount", mount).put("path", file.id).put("id", file.objectId))
                .getJSONObject("data").getBoolean("exists")
        }
        override fun resolve(file: CloudFile): CloudLink {
            require(!file.folder && file.size > 0)
            // Reuse the existing identity-bound proxy: transient CDN disconnects
            // become 502, allowing CloudStreamSource's single exact-range retry.
            if (opensById) return resolveArchive(file)
            // Consume a single recent find() result instead of searching the same path twice.
            // Listed companions and subsequent link refreshes still verify identity afresh.
            var receipt = synchronized(this) {
                val found = freshlyFound
                freshlyFound = null
                found?.takeIf { it.file === file && it.expires > now() }
            }
            val reused = receipt != null
            if (canDelete && receipt == null) {
                val fresh = find115(file.id, file.objectId)
                if (fresh.objectId != file.objectId || fresh.size != file.size) throw CloudFailure("cloud_file_changed")
                receipt = synchronized(this) { freshlyFound.also { freshlyFound = null } }
            }
            if (canDelete) playbackTiming("prepare reused_lookup=$reused")
            val location = if (canDelete) receipt?.stream ?: throw CloudFailure() else stream(absolutePath(file.id))
            val origin = URI(location)
            return CloudLink(location) { emptyMap() }.also { require(origin.host == "127.0.0.1" && origin.scheme == "http") }
        }
        fun resolveArchive(file: CloudFile): CloudLink {
            if (canDelete) return resolve(file) // Consume the existing verified 115 receipt.
            require(!file.folder && file.size > 0)
            val receipt=synchronized(this){freshlyFound.also {freshlyFound=null}}
            if (receipt!=null && receipt.file === file) return CloudLink(receipt.stream){emptyMap()}
            absolutePath(file.id)
            val data=call("POST","/archive-stream",JSONObject().put("mount",mount).put("path",file.id)
                .put("id",file.objectId).put("size",file.size).put("modified",file.modified)).getJSONObject("data")
            val location=data.getString("stream");val origin=URI(location)
            require(origin.host=="127.0.0.1" && origin.scheme=="http")
            return CloudLink(location){emptyMap()}
        }
        /** [resolvePath]: with no known object, let the core walk the path once (cold video/photo
         * opens on ID-addressed drives such as Quark); archive pages keep their no-scan lookup. */
        fun findArchiveForPlayback(path: String, selected: CloudFile?, resolvePath: Boolean = false): CloudFile {
            if (canDelete) return findForPlayback(path,selected)
            absolutePath(path)
            val known=selected?.takeIf {it.id==path && !it.folder}
            val data=call("POST","/archive-stream",JSONObject().put("mount",mount).put("path",path)
                .put("id",known?.objectId.orEmpty()).put("size",known?.size ?: 0).put("modified",known?.modified ?: -1)
                .put("resolve_path",resolvePath && known==null)).getJSONObject("data")
            val file=CloudFile(data.getString("name"),false,data.getLong("size"),path,
                objectId=data.getString("id"),modified=data.optLong("modified",-1))
            val stream=data.getString("stream");val origin=URI(stream)
            require(origin.host=="127.0.0.1" && origin.scheme=="http" && file.name==path.substringAfterLast('/') && file.size>0)
            synchronized(this){freshlyFound=Found(file,Long.MAX_VALUE,stream)}
            return file
        }
        private fun playbackTiming(fields: String) {
            if (BuildConfig.DEBUG && PlaybackPrivacy.diagnostics) runCatching {
                android.util.Log.i("QuestCloudPlayback", "provider=115 $fields")
            }
        }
    }
    /** The Go proxy owns all provider redirects. Kotlin only connects to this exact capability URL. */
    /** Body bytes the drive has sent so far for the file behind a playback stream URL; -1 when unknown. */
    fun received(stream: String): Long =
        JSONObject(Cloudcore.request("POST", "/playback-received", JSONObject().put("stream", stream).toString())).optLong("bytes", -1)
    fun connection(uri: URI, link: CloudLink): HttpURLConnection {
        if (uri.toASCIIString() != link.url || uri.host != "127.0.0.1" || uri.scheme != "http" ||
            uri.rawUserInfo != null || uri.port !in 1..65535) throw CloudFailure()
        return CancellableMediaConnection.open(uri)
    }
}
