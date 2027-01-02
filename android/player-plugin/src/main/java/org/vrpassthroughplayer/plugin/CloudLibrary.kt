package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Only display metadata and stable cloud:// paths reach Godot. */
internal object CloudLibrary {
    private lateinit var store: CloudAccountStore
    private lateinit var appContext: Context
    private var saved = JSONArray()
    private var initialized = false
    val providers = CloudDrive.PROVIDERS
    // Both the account browser and local copy picker live in the same player.
    // AccountManager drains these on exit. No keys or private pages live here.
    val hiddenSessions = Hidden115Sessions()
    private val activeStreams = HashMap<String, MutableList<Pair<LocalStreamServer, String>>>()
    private val metadata = HashMap<String, CloudMetadata>()
    private val playbackPages = CloudPlaybackPages()
    private val covers = CloudCoverReads()
    private val playbackCompanions = HashMap<String, CloudPlaybackPages.Playback>()

    @Synchronized fun start(context: Context) {
        if (initialized) return
        try {
            val candidate = CloudAccountStore(context.applicationContext)
            val accounts = candidate.load()
            store = candidate; saved = accounts; appContext = context.applicationContext; initialized = true
        } catch (_: Exception) { throw CloudFailure("cloud_store_unavailable") }
    }
    @Synchronized fun accounts(): JSONArray = JSONArray().also { result ->
        for (i in 0 until saved.length()) {
            val item = saved.getJSONObject(i)
            result.put(JSONObject().put("id", item.getString("id")).put("name", item.getString("name"))
                .put("provider", item.getString("provider")))
        }
    }
    @Synchronized private fun credentials(id: String): JSONObject = (0 until saved.length())
        .map { saved.getJSONObject(it) }.firstOrNull { it.getString("id") == id }
        ?.let { JSONObject(it.toString()) } ?: throw CloudFailure("cloud_login_required")
    @Synchronized private fun drive(account: JSONObject, http: CloudTransport = CloudHttp, folderId: String = ""): CloudClient {
        if (identity(credentials(account.getString("id"))) != identity(account))
            throw CloudFailure("cloud_login_required")
        val cache = metadata.getOrPut(account.getString("id")) { CloudMetadata() }
        return if (OpenListBackend.supported(account.getString("provider"))) {
            val client = OpenListBackend.client(account, http as? CloudCancellation, folderId) // Legacy Baidu cookies need OAuth reauthorization.
            OpenListBackend.start(appContext); client
        } else CloudDrive(account.getString("provider"), account.getString("cookie"), http, cache)
    }

    fun connect(provider: String, name: String, cookie: String, id: String? = null,
        commit: ((() -> Unit) -> Unit) = { it() }) = safe {
        if (provider == CloudDrive.CLIENT115) {
            require(name.isNotBlank())
            val old = id?.let(::credentials)
            require(old == null || old.getString("provider") == provider)
            CloudLoginFailure.at(CloudLoginFailure.Stage.CORE) { OpenListBackend.start(appContext) }
            val candidate = CloudLoginFailure.at(CloudLoginFailure.Stage.MOUNT) { OpenListBackend.create115Client(cookie) }
            CloudLoginFailure.at(CloudLoginFailure.Stage.SAVE) { saveMount(candidate, name, id, commit, old?.getString("mount")) }
            return@safe
        }
        require(provider == CloudDrive.P115 && id != null && name.isNotBlank() && CloudHttp.validCookie(cookie))
        val account = JSONObject().put("id", id).put("provider", provider)
            .put("name", name.trim().take(80)).put("cookie", cookie)
        // Validate the session with a single page, even when the root contains many files.
        CloudLoginFailure.at(CloudLoginFailure.Stage.ROOT) { CloudDrive(provider, cookie).page("/") }
        CloudLoginFailure.at(CloudLoginFailure.Stage.SAVE) {
            commit { synchronized(this) {
                if (credentials(id).getString("provider") != provider) throw CloudFailure()
                val updated = JSONArray()
                for (i in 0 until saved.length()) if (saved.getJSONObject(i).getString("id") != id) updated.put(saved.getJSONObject(i))
                updated.put(account)
                store.save(updated); saved = updated
                revoke(id)
            } }
        }
        CloudAccountChanges.emit()
    }
    private fun identity(account: JSONObject) = account.optString("cookie", account.optString("mount"))

    fun connectOAuth(credential: OpenListAuth.Credential, name: String, id: String? = null,
        commit: ((() -> Unit) -> Unit) = { it() }) = safe {
        require(name.isNotBlank() && OpenListAuth.supported(credential.provider))
        CloudLoginFailure.at(CloudLoginFailure.Stage.CORE) { OpenListBackend.start(appContext) }
        val candidate = CloudLoginFailure.at(CloudLoginFailure.Stage.MOUNT) { OpenListBackend.create(credential) }
        CloudLoginFailure.at(CloudLoginFailure.Stage.SAVE) { saveMount(candidate, name, id, commit) }
    }
    fun webDavMetadata(id: String): JSONObject = safe {
        val account = credentials(id)
        require(account.getString("provider") == CloudDrive.WEBDAV)
        JSONObject().put("base", account.getString("base")).put("username", account.optString("username"))
            .put("has_password", account.optBoolean("has_password"))
    }
    fun connectThunder(credential: JSONObject, name: String, id: String? = null,
        commit: ((() -> Unit) -> Unit) = { it() }) = safe {
        require(name.isNotBlank())
        CloudLoginFailure.at(CloudLoginFailure.Stage.CORE) { OpenListBackend.start(appContext) }
        val candidate = CloudLoginFailure.at(CloudLoginFailure.Stage.MOUNT) { OpenListBackend.createThunder(credential) }
        CloudLoginFailure.at(CloudLoginFailure.Stage.SAVE) { saveMount(candidate, name, id, commit) }
    }
    fun connectGuangya(credential: JSONObject, name: String, id: String? = null,
        commit: ((() -> Unit) -> Unit) = { it() }) = safe {
        require(name.isNotBlank())
        CloudLoginFailure.at(CloudLoginFailure.Stage.CORE) { OpenListBackend.start(appContext) }
        val candidate = CloudLoginFailure.at(CloudLoginFailure.Stage.MOUNT) { OpenListBackend.createGuangya(credential) }
        CloudLoginFailure.at(CloudLoginFailure.Stage.SAVE) { saveMount(candidate, name, id, commit) }
    }
    fun connectPikpak(credential: JSONObject, name: String, id: String? = null,
        commit: ((() -> Unit) -> Unit) = { it() }) = safe {
        require(name.isNotBlank())
        CloudLoginFailure.at(CloudLoginFailure.Stage.CORE) { OpenListBackend.start(appContext) }
        val candidate = CloudLoginFailure.at(CloudLoginFailure.Stage.MOUNT) { OpenListBackend.createPikpak(credential) }
        CloudLoginFailure.at(CloudLoginFailure.Stage.SAVE) { saveMount(candidate, name, id, commit) }
    }
    fun connectWebSession(provider: String, addition: JSONObject, name: String, id: String? = null,
        commit: ((() -> Unit) -> Unit) = { it() }) = safe {
        require(CloudDrive.isWebSession(provider) && name.isNotBlank())
        val old = id?.let(::credentials)
        require(old == null || old.getString("provider") == provider)
        val expectedMount = old?.getString("mount")
        CloudLoginFailure.at(CloudLoginFailure.Stage.CORE) { OpenListBackend.start(appContext) }
        val candidate = CloudLoginFailure.at(CloudLoginFailure.Stage.MOUNT) { OpenListBackend.createWebSession(provider, addition) }
        CloudLoginFailure.at(CloudLoginFailure.Stage.SAVE) { saveMount(candidate, name, id, commit, expectedMount) }
    }
    fun connectWebDav(name: String, base: String, username: String, password: String, id: String? = null,
        commit: ((() -> Unit) -> Unit) = { it() }) = safe {
        require(name.isNotBlank())
        val old = id?.let(::credentials)
        require(old == null || old.getString("provider") == CloudDrive.WEBDAV)
        CloudLoginFailure.at(CloudLoginFailure.Stage.CORE) { OpenListBackend.start(appContext) }
        val previous = old?.let(OpenListBackend::webDavConnection)
        val connection = CloudLoginFailure.at(CloudLoginFailure.Stage.REQUEST) { RemoteWebDav.connection(base, username, password, previous) }
        val candidate = CloudLoginFailure.at(CloudLoginFailure.Stage.MOUNT) { OpenListBackend.createWebDav(connection) }
        CloudLoginFailure.at(CloudLoginFailure.Stage.SAVE) { saveMount(candidate, name, id, commit, old?.getString("mount")) }
    }
    private fun saveMount(candidate: JSONObject, name: String, id: String?, commit: ((() -> Unit) -> Unit), expectedMount: String? = null) {
        candidate.put("id", id ?: UUID.randomUUID().toString()).put("name", name.trim().take(80))
        var accepted = false
        var retired = 0
        try {
            commit { synchronized(this) {
                if (id != null) {
                    val old = credentials(id)
                    require(old.getString("provider") == candidate.getString("provider"))
                    if (expectedMount != null) require(old.getString("mount") == expectedMount)
                    retired = old.optInt("core_id")
                }
                val updated = JSONArray()
                for (i in 0 until saved.length()) if (saved.getJSONObject(i).getString("id") != id) updated.put(saved.getJSONObject(i))
                updated.put(candidate)
                store.save(updated); saved = updated; accepted = true
                if (id != null) revoke(id)
            } }
            check(accepted)
        } finally {
            if (!accepted) runCatching { OpenListBackend.remove(candidate.getInt("core_id")) }
        }
        if (retired > 0) runCatching { OpenListBackend.remove(retired) }
        CloudAccountChanges.emit()
    }
    private fun source(account: JSONObject, client: CloudClient, file: CloudFile, objectLookup: Boolean = false): CloudStreamSource {
        val resolve = {
            if (identity(credentials(account.getString("id"))) != identity(account)) throw CloudFailure("cloud_login_required")
            if (objectLookup && client is OpenListBackend.Client) client.resolveArchive(file) else client.resolve(file)
        }
        return (if (OpenListBackend.supported(account.getString("provider")))
            CloudStreamSource(file.size, resolve, linkConnection = OpenListBackend::connection).also { it.received = OpenListBackend::received }
        else CloudStreamSource(file.size, resolve)).also { it.provider = account.getString("provider") }
    }

    fun rename(id: String, name: String) = safe {
        synchronized(this) {
            val updated = CloudAccountChanges.renamed(saved, id, name)
            store.save(updated); saved = updated
        }
        CloudAccountChanges.emit()
    }
    fun remove(id: String) = safe {
        var retired = 0
        synchronized(this) {
            retired = credentials(id).optInt("core_id")
            val updated = JSONArray()
            for (i in 0 until saved.length()) if (saved.getJSONObject(i).getString("id") != id) updated.put(saved.getJSONObject(i))
            store.save(updated); saved = updated; revoke(id)
        }
        if (retired > 0) runCatching { OpenListBackend.start(appContext); OpenListBackend.remove(retired) }
        CloudAccountChanges.emit()
    }
    private fun revoke(id: String, disconnectDav: Boolean = true) {
        synchronized(sortedPages) { sortedPages.remove(id) }
        playbackCompanions.remove(id)?.cancellation?.cancel()
        if (disconnectDav) playbackPages.remove(id)
        if (disconnectDav && pending115Video?.access?.account == id) pending115Video = null
        if (disconnectDav) metadata.remove(id)
        activeStreams.remove(id)?.forEach { (server, url) -> server.revoke(url) }
        if (disconnectDav) CloudWebDav.disconnectClients()
        if (disconnectDav) { IsoMetadataMemory.clear(); DiscPreflight.clear() }
    }
    @Synchronized fun stopStreams() { activeStreams.keys.toList().forEach { revoke(it, false) } }

    private val sortedPages = HashMap<String, CloudSortedPages>()
    fun searchScopes(provider: String): JSONArray = JSONArray().also {
        if (CloudDrive.isWebSession(provider)) return@also
        it.put("current")
        if (provider in setOf(CloudDrive.ONEDRIVE, CloudDrive.BAIDU)) it.put("tree")
        if (provider in setOf(CloudDrive.OPEN115, CloudDrive.CLIENT115, CloudDrive.ONEDRIVE, CloudDrive.BAIDU)) it.put("all")
    }
    fun search(path: String, query: String, scope: String, kind: String, cursor: String, refresh: Boolean, http: CloudTransport = CloudHttp): JSONObject = covers.foreground {
        val (id, remote) = split(path)
        val account = credentials(id)
        require(query.isNotBlank() && query.codePointCount(0, query.length) <= 128 && kind in setOf("all", "video", "image", "folder", "subtitle")) { "Invalid search" }
        require((0 until searchScopes(account.getString("provider")).length()).any { searchScopes(account.getString("provider")).getString(it) == scope }) { "Search scope unavailable" }
        // Legacy cookie accounts retain current-directory search through their bounded metadata cache.
        val data = if (OpenListBackend.supported(account.getString("provider"))) {
            OpenListBackend.start(appContext)
            OpenListBackend.client(account).search(remote, query.trim(), scope, kind, cursor, refresh, http as? CloudCancellation)
        } else legacySearch.search(id, identity(account), drive(account, http), remote, query.trim(), kind, cursor, refresh)
        if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
        val entries = JSONArray()
        val content = data.getJSONArray("content")
        val rows = (0 until content.length()).map(content::getJSONObject)
        val left = searchCompanions(rows)
        for (row in rows) if (row !in left) searchEntry(row, path, kind)?.let { entries.put(it) }
        JSONObject().put("path", path).put("query", query.trim()).put("scope", scope).put("kind", kind)
            .put("cursor", cursor).put("next_cursor", data.optString("next_cursor")).put("limited", data.optBoolean("limited"))
            .put("entries", entries).put("search_scopes", searchScopes(account.getString("provider")))
    }
    /** The macOS companions among search results, each beside its own file in the same folder. */
    internal fun searchCompanions(rows: List<JSONObject>): Set<JSONObject> = rows.filter { !it.getBoolean("is_dir") }
        .groupBy { it.optString("path").substringBeforeLast('/', "") }.values
        .flatMapTo(HashSet()) { files -> MediaKinds.macCompanions(files.map { it.getString("name") }).let { left -> files.filter { it.getString("name") in left } } }
    internal fun searchEntry(item: JSONObject, path: String, kind: String): JSONObject? {
        val name = item.getString("name")
        if (item.getBoolean("is_dir") && name.startsWith('.') ||
            item.optString("path").substringBeforeLast('/', "").split('/').any { it.startsWith('.') }) return null
        if (kind == "subtitle") {
            if (item.getBoolean("is_dir") || !SidecarSubtitles.supportedFile(name)) return null
        } else if (!item.getBoolean("is_dir") && !MediaKinds.listedFileName(name)) return null
        val remotePath = item.optString("path")
        val location = if (remotePath.isEmpty()) "" else CloudPaths.child(remotePath.substringBeforeLast('/').ifEmpty { "/" }, name)
        return JSONObject().put("title", name).put("container", item.getBoolean("is_dir"))
            .put("kind", if (kind == "subtitle") "subtitle" else MediaKinds.fileNameKind(name)).put("search_token", item.getString("token"))
            .put("search_path", path).put("relative_path", location).put("size", item.optLong("size"))
    }
    private val legacySearch = CloudDirectorySearch()
    fun resolveSearch(path: String, token: String, cancellation: CloudCancellation? = null): JSONObject = covers.foreground {
        val (id, remote) = split(path); val account = credentials(id)
        val data = if (OpenListBackend.supported(account.getString("provider"))) OpenListBackend.client(account).resolveSearch(remote, token, cancellation)
            else legacySearch.resolve(id, identity(account), token)
        if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
        val name = data.getString("name"); val destination = data.getString("path")
        require(CloudPaths.child(destination.substringBeforeLast('/').ifEmpty { "/" }, name) == destination)
        val full = "/$id" + destination
        JSONObject().put("title", name).put("id", full).put("container", data.getBoolean("is_dir"))
            .put("cloud_id", data.optString("id")).put("sort_orders", sortOrders(account.getString("provider")))
            .put("kind", MediaKinds.fileNameKind(name)).put("uri", if (data.getBoolean("is_dir")) "" else CloudPaths.uri(full))
    }
    private fun sourceOnly(provider: String) = provider == CloudDrive.GUANGYA
    fun sortOrders(provider: String): JSONArray {
        if (sourceOnly(provider)) return JSONArray(listOf("source"))
        if (CloudDrive.namedByCore(provider)) return JSONArray(CloudDrive.coreOrders(provider) + "source")
        val orders = (CloudSortedPages.ORDERS + "source").filter { provider != CloudDrive.QUARK || !it.startsWith("size_") }.toMutableList()
        if (provider == CloudDrive.CLIENT115) orders.addAll(CloudSortedPages.CREATION_ORDERS)
        if (provider == CloudDrive.WEBDAV) return JSONArray(orders + orders.map { "mixed_$it" })
        if (CloudDrive.direct115(provider)) return JSONArray(orders + orders.filterNot { it == "source" }.map { "mixed_$it" })
        return JSONArray(orders)
    }
    fun effectiveOrder(provider: String, order: String): String =
        if (sourceOnly(provider) || (CloudDrive.direct115(provider) && order == "mixed_source") ||
            CloudDrive.namedByCore(provider) && order !in CloudDrive.coreOrders(provider)) "source"
        else if (provider == CloudDrive.QUARK && order.startsWith("size_")) "name_asc" else order

    fun browse(path: String, refresh: Boolean, offset: Int = 0, http: CloudTransport = CloudHttp, order: String = "", folderId: String = "", subtitlesOnly: Boolean = false, requestedSize: Int = CloudDrive.PAGE_SIZE): JSONObject = safe {
        val entries = JSONArray()
        var nextOffset = -1
        var total = -1
        var pageSize = CloudDrive.PAGE_SIZE
        var rawCount = 0
        var skippedRows = 0
        var rawIds = emptyList<String>()
        var actualOrder = order
        var provider = ""
        var freshness = ListingFreshness.UNKNOWN
        if (path.isEmpty() || path == "/") {
            val accounts = accounts()
            for (i in 0 until accounts.length()) {
                val account = accounts.getJSONObject(i)
                entries.put(JSONObject().put("id", "/" + account.getString("id")).put("title", account.getString("name")).put("container", true)
                    .put("provider", account.getString("provider")).put("sort_orders", sortOrders(account.getString("provider"))))
            }
        } else {
            val (id, remote) = split(path)
            val account = credentials(id)
            provider = account.getString("provider")
            actualOrder = effectiveOrder(provider, order)
            val client = drive(account, http, folderId)
            val page = if (requestedSize != CloudDrive.PAGE_SIZE) client.sizedPage(remote, offset, refresh, actualOrder.ifEmpty { "source" }, requestedSize) else if (actualOrder.isEmpty()) client.page(remote, offset, refresh) else
                synchronized(sortedPages) { sortedPages.getOrPut(id) { CloudSortedPages() } }.page(client, remote, offset, refresh, actualOrder)
            if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
            nextOffset = page.nextOffset
            total = page.total
            pageSize = page.pageSize
            rawCount = page.rawCount
            skippedRows = rawCount - page.files.size
            rawIds = page.rawIds
            freshness = page.freshness
            synchronized(this) {
                if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
                if (Thread.currentThread().isInterrupted || (http as? CloudCancellation)?.cancelled == true) throw CloudFailure()
                if (!subtitlesOnly) playbackPages.replace(id, identity(account), remote, page.files,
                    offset == 0 && page.nextOffset < 0 && skippedRows == 0, folderId, offset, actualOrder, refresh)
            }
            // Within the page: what belongs to a file on another page stays in sight.
            val left = page.files.filter { !it.folder }.map { it.name }.let { InsvPreflight.hidden(it) + MediaKinds.macCompanions(it) }
            for (file in page.files) {
                if (!file.folder && file.name in left) continue
                directoryEntry(path, file, client, subtitlesOnly)?.let { entries.put(it) }
            }
            if (provider == CloudDrive.THUNDER && !subtitlesOnly && http is CloudCancellation && PlaybackPrivacy.diagnostics) {
                val depth = if (remote == "/") 0 else remote.count { it == '/' }
                http.mark(CloudDiagnostics.thunderPage(depth, offset, page, entries))
            }
        }
        JSONObject().put("path", path).put("offset", offset).put("order", actualOrder).put("order_fallback", actualOrder != order).put("next_offset", nextOffset)
            .put("total", total).put("page_size", pageSize).put("raw_count", rawCount).put("raw_ids", JSONArray(rawIds))
            .put("freshness", freshness.wire)
            .put("complete", freshness == ListingFreshness.FRESH && !subtitlesOnly && skippedRows == 0 &&
                offset == 0 && nextOffset < 0 && (total < 0 || rawCount == total))
            .put("direct_jump", CloudPaging.direct(provider)).put("entries", entries)
            .apply { if (provider.isNotEmpty()) put("search_scopes", searchScopes(provider)).put("sort_orders", sortOrders(provider)) }
    }

    /** Provider metadata contains literal names, not URLs with query/fragment delimiters. */
    internal fun directoryEntry(path: String, file: CloudFile, client: CloudClient, subtitlesOnly: Boolean = false): JSONObject? {
        if (file.folder && file.name.startsWith('.')) return null
        if (!file.folder && !(if (subtitlesOnly) SidecarSubtitles.supportedFile(file.name) else MediaKinds.listedFileName(file.name))) return null
        val child = CloudPaths.child(path, file.name)
        return JSONObject().put("id", child).put("title", file.name).put("container", file.folder)
            .put("size", file.size).put("modified", file.modified).put("can_delete", client.canDelete && file.canDelete)
            .put("can_rename", client.canRename && file.canRename)
            .put("cloud_id", file.objectId).put("delete_effect", if (client.canDelete) "recycle" else "")
            .put("delete_reason", "File deletion unavailable for this source").apply {
                if (file.created != null) put("created", file.created)
                if (file.thumb && !file.folder && !subtitlesOnly) put("thumb", true)
                if (file.folder && (client.canDelete || client.canRename)) put("delete_uri", CloudPaths.uri(child))
                if (file.folder && !subtitlesOnly && BlurayFolderImage.named(file.name)) put("disc_uri", CloudPaths.uri(child))
                if (!file.folder) put("uri", CloudPaths.uri(child)).put("kind", MediaKinds.fileNameKind(file.name))
            }
    }
    @Synchronized fun copyTargets(localPicker: Boolean = false): List<CopyEndpoint> = (0 until saved.length()).mapNotNull { index ->
        val account = saved.getJSONObject(index)
        val provider = account.getString("provider")
        if (provider !in LocalFileCopy.providers || account.optInt("core_id") <= 0 || !account.has("mount")) null
        else {
            val id = account.getString("id")
            val mount = account.getString("mount")
            val access = if (localPicker && provider == CloudDrive.CLIENT115) hiddenSessions.current(id, mount) else null
            if (access?.locking == true) null else CopyEndpoint(id, account.getString("name"), provider, mount, access = access)
        }
    }

    private fun copyAccount(dest: CopyEndpoint) = credentials(dest.id).also {
        check(dest.provider in LocalFileCopy.providers && it.getString("provider") == dest.provider &&
            it.getString("mount") == dest.revision && it.getInt("core_id") > 0)
        if (dest.provider == CloudDrive.CLIENT115) check(dest.validFor(hiddenSessions))
    }

    fun copyFolders(dest: CopyEndpoint, path: String, folder: String, offset: Int, stop: CloudCancellation): CopyFolderPage {
        val account = copyAccount(dest)
        val page = if (dest.access != null) {
            OpenListBackend.start(appContext)
            hiddenSessions.withCopy(dest.access, stop) {
                OpenListBackend.hiddenCopyFolders(dest.access, path, folder, offset) { body ->
                    OpenListBackend.request("POST", "/hidden115", body, stop)
                }
            }
        } else {
            val ordinary = drive(account, stop, folder).page(path, offset, offset == 0)
            val entries = JSONArray()
            ordinary.files.filter { it.folder }.forEach {
                entries.put(JSONObject().put("title", it.name).put("path", it.id).put("folder", it.objectId))
            }
            CopyFolderPage(entries, ordinary.nextOffset)
        }
        stop.checkActive()
        copyAccount(dest)
        return page
    }

    fun copyFile(dest: CopyEndpoint, path: String, folder: String, source: CopyInput, stop: CloudCancellation,
                 progress: (Int) -> Unit): String = withCopyAccount(dest, stop) {
        OpenListBackend.copyFile(it, path, folder, source, stop, dest.access, progress)
    }

    fun createCopyFolder(dest: CopyEndpoint, path: String, folder: String, name: String,
                         stop: CloudCancellation): Pair<String, String> = withCopyAccount(dest, stop) {
        OpenListBackend.createCopyFolder(it, path, folder, name, stop, dest.access)
    }

    private fun <T> withCopyAccount(dest: CopyEndpoint, stop: CloudCancellation, operation: (JSONObject) -> T): T {
        val account = copyAccount(dest)
        OpenListBackend.start(appContext)
        val cancelOnChange: () -> Unit = { if (runCatching { copyAccount(dest) }.isFailure) stop.cancel() }
        CloudAccountChanges.subscribe(cancelOnChange)
        try {
            copyAccount(dest)
            stop.checkActive()
            return hiddenSessions.withCopy(dest.access, stop) { operation(account) }
        } finally {
            CloudAccountChanges.unsubscribe(cancelOnChange)
            synchronized(sortedPages) { sortedPages.remove(dest.id) }
            synchronized(this) { metadata[dest.id]?.invalidate("/"); playbackPages.remove(dest.id) }
        }
    }

    fun renameFile(request: JSONObject, prepare: Boolean, authorized: () -> Unit): JSONObject {
        val (id, remote) = split(CloudPaths.path(request.getString("uri")))
        val account = credentials(id)
        val client = drive(account, folderId = playbackPages.folderId(id, identity(account), remote.substringBeforeLast('/').ifEmpty { "/" }))
        return try {
            val result = CloudRename(client) {
                authorized()
                if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
            }.run(remote, request, prepare)
            if (result.has("new_path")) result.put("new_uri", CloudPaths.uri("/$id" + result.getString("new_path"))).remove("new_path")
            result.optJSONArray("moves")?.let { moves ->
                for (i in 0 until moves.length()) moves.getJSONObject(i).apply {
                    put("old_uri", CloudPaths.uri("/$id" + getString("old_path"))); remove("old_path")
                    put("new_uri", CloudPaths.uri("/$id" + getString("new_path"))); remove("new_path")
                }
            }
            result
        } finally {
            if (!prepare) {
                synchronized(sortedPages) { sortedPages.remove(id) }
                synchronized(this) { metadata[id]?.invalidate("/"); playbackPages.remove(id); playbackCompanions.remove(id) }
            }
        }
    }
    fun deleteFile(request: JSONObject, inspect: Boolean, prepare: Boolean, authorized: () -> Unit): JSONObject {
        val (id, remote) = split(CloudPaths.path(request.getString("uri")))
        val account = credentials(id)
        val client = drive(account, folderId = playbackPages.folderId(id, identity(account), remote.substringBeforeLast('/').ifEmpty { "/" }))
        require(remote != "/" && client.canDelete) { "File deletion unavailable for this source" }
        return try {
            CloudDeletion(client) {
                authorized()
                if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
            }.run(remote, request, inspect, prepare)
        } finally {
            if (!inspect && !prepare) {
                synchronized(sortedPages) { sortedPages.remove(id) }
                synchronized(this) { metadata[id]?.invalidate("/"); playbackPages.remove(id); playbackCompanions.remove(id) }
            }
        }
    }
    /** Independent PDF byte source: account validation remains active even for cached blocks. */
    fun pdfSource(uri: String, cancellation: CloudCancellation, hint: JSONObject = JSONObject()): PdfNetworkSource = safe {
        val transport = CloudCancellation()
        cancellation.attachAction { transport.cancel() }
        val (id, remote) = split(CloudPaths.path(uri))
        val account = credentials(id)
        val companions = playbackPages.forVideo(id, identity(account), remote)
        val client = drive(account, transport, companions.folderId)
        val selected = PdfSourceIdentity.selected(uri, remote, hint)
            ?: companions.files.singleOrNull { it.id == remote && !it.folder }
        // Reuse the archive provider route: stable object-bound link and no playback switch.
        val file = if (client is OpenListBackend.Client) client.findArchiveForPlayback(remote, selected)
            else client.findForPlayback(remote, selected)
        val source = source(account, client, file, true).boundedRanges(PdfReadCache.BLOCK_BYTES.toLong()).forPdfReading()
        try {
            cancellation.attachAction { source.close(); transport.cancel() }
            source.prepare()
            val validate = {
                if (cancellation.cancelled) throw CloudFailure()
                if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
            }
            validate()
            PdfNetworkSource(source, validate).also { it.identity = PdfSourceIdentity.from(uri, file) }
        } catch (error: Exception) { source.close(); throw error }
    }

    /** One object located by the browsed page, its provider ID or one bounded lookup. Listing the
     * parent to find it took 12–25 s per file in a 1,000-photo Baidu folder; it stays only as the
     * fallback when a path-only open (history, no browsed page) has no provider lookup. */
    private fun locate(client: CloudClient, remote: String, selected: CloudFile?, listFallback: Boolean = true): CloudFile {
        if (client is OpenListBackend.Client) {
            try { return client.findArchiveForPlayback(remote, selected, resolvePath = listFallback) }
            catch (error: CloudFailure) {
                if (!listFallback || error.reason != "cloud_location_expired") throw error
                if (PlaybackPrivacy.diagnostics) android.util.Log.i("Thru3DCloudPlayback", "locate_by_id=refused known=${selected != null} " +
                    (Regex("check=[a-z_]{1,24}").find(error.detail)?.value ?: "check=unknown"))
            }
        }
        return client.findForPlayback(remote, selected)
    }

    /** The drive's own small picture of a listed file. It comes from a picture server and costs no download
     * address, so a paused film keeps its connection. Browsing and opening still go first. */
    fun thumbnail(job: LocalThumbnailPrefetch.Work): ByteArray? {
        val request = job.request
        val (id, remote) = split(CloudPaths.path(request.uri))
        return job.givingWay(covers, CloudCancellation("cover", job.id)) { stop ->
            val account = credentials(id)
            val page = playbackPages.forVideo(id, identity(account), remote)
            val file = page.pictured(remote, request) ?: return@givingWay job.skip()
            val client = drive(account, stop, page.folderId) as? OpenListBackend.Client ?: return@givingWay job.skip()
            stop.checkActive()
            client.thumbnail(file).also { if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required") }
        }
    }

    /** Only an unambiguous member of the last page may be read. Never use the
     * path-only fallback, discover siblings or publish a player stream. */
    fun coverBytes(job: LocalThumbnailPrefetch.Work): ByteArray? {
        val request = job.request
        val (id, remote) = split(CloudPaths.path(request.uri))
        val stop = CloudCancellation("cover", job.id)
        return job.interruptible(stop::cancel) {
            covers.ifIdle(stop) {
                val account = credentials(id)
                // MediaSources revokes the URL on close, but the record can outlive the lease.
                if (synchronized(this) { activeStreams.values.any { urls -> urls.any { (server, url) -> server.hasSource(url) } } })
                    return@ifIdle null
                val page = playbackPages.forVideo(id, identity(account), remote)
                val selected = page.cover(remote, request) ?: return@ifIdle null
                val client = drive(account, stop, page.folderId)
                if (client.canDelete && !selected.objectId.matches(Regex("[1-9][0-9]{0,127}"))) return@ifIdle null
                job.stage = "cloud_lookup"
                stop.checkActive()
                // Legacy 115 already supplied the pick code in this row. find() could list again.
                val file = if (client is OpenListBackend.Client) client.findArchiveForPlayback(remote, selected)
                    else selected
                if (file.size != selected.size || file.name != selected.name ||
                    (selected.modified > 0 && file.modified > 0 && selected.modified != file.modified)) return@ifIdle null
                stop.checkActive()
                source(account, client, file, objectLookup = true).forCoverReading().use { source ->
                    source.prepare()
                    source.open().use { reader ->
                        stop.attachAction(reader::close)
                        try {
                            val bytes = LocalThumbnailPrefetch.readPhotoBytes(reader, file.size, job)
                            stop.checkActive()
                            if (identity(credentials(id)) != identity(account)) return@ifIdle null
                            bytes
                        } finally { stop.detachAction() }
                    }
                }
            }
        }
    }

    /** Photos, preloads and previews each keep their own lease beside video and one another. */
    fun photoDownload(uri: String, server: LocalStreamServer): String = audioDownload(uri, server)

    /** Independent download lease: browsing photos or starting another video must not revoke it. */
    fun audioDownload(uri: String, server: LocalStreamServer, rangeWindow: Long = Long.MAX_VALUE, archiveReading: Boolean = false,
        archiveCache: SmallRarCache? = null): String = safe {
        val (id, remote) = split(CloudPaths.path(uri))
        val account = credentials(id)
        val companions = playbackPages.forVideo(id, identity(account), remote)
        val client = drive(account, folderId = companions.folderId)
        // Archives keep their bounded lookup: a big comic folder must not fall back to a full listing.
        val file = locate(client, remote, companions.files.singleOrNull { it.id == remote && !it.folder }, listFallback = !archiveReading)
        val source = source(account, client, file, objectLookup = true)
        if(rangeWindow<Long.MAX_VALUE)source.boundedRanges(rangeWindow)
        if(archiveReading)source.forArchiveReading()
        var published: StreamSource = source
        try {
            source.prepare()
            val validate = {
                if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
            }
            if (archiveReading && archiveCache != null) published = archiveCache.prepare(source, file.name, validate)
            synchronized(this) {
                validate()
                if (archiveCache?.cancelled == true) throw CloudFailure()
                server.publish(published, file.name)
            }
        } catch (error: Exception) { published.close(); if (published !== source) source.close(); throw error }
    }

    private fun <T> preparePlayback(cancellation: CloudCancellation?, work: (CloudCancellation) -> T): T =
        if (cancellation == null) work(CloudCancellation("playback")) else cancellation.prepare(work)

    // One pending selection, never a copy of the unlocked directory.
    private var pending115Video: Unlocked115Video? = null

    @Synchronized fun client115Mount(id: String): String? {
        for (i in 0 until saved.length()) {
            val row = saved.getJSONObject(i)
            if (row.optString("id") == id && row.optString("provider") == CloudDrive.CLIENT115)
                return row.optString("mount").takeIf { it.isNotBlank() }
        }
        return null
    }

    fun hidden115(access: Hidden115Sessions.Access, action: String, key: String = "", item: String = ""): JSONObject {
        val (accountId, mount, owner) = access
        require(client115Mount(accountId) == mount)
        OpenListBackend.start(appContext)
        val request = JSONObject().put("mount", mount).put("owner", owner).put("action", action).put("id", item)
        if (action == "unlock") request.put("key", key)
        val response = OpenListBackend.request("POST", "/hidden115", request).getJSONObject("data")
        if (action == "close") return JSONObject()
        synchronized(this) {
            require(credentials(accountId).getString("mount") == mount)
            if (!response.has("stream")) return response
            val video = Unlocked115Video(access, response)
            pending115Video = video
            return video.selection()
        }
    }

    private fun openUnlocked115(video: Unlocked115Video, server: LocalStreamServer, transport: CloudCancellation): String {
        val (accountId, mount) = video.access
        val source = CloudStreamSource(video.size, {
            if (credentials(accountId).optString("mount") != mount) throw CloudFailure("cloud_login_required")
            CloudLink(video.stream) { emptyMap() }
        }, linkConnection = OpenListBackend::connection).also { it.provider = CloudDrive.CLIENT115; it.received = OpenListBackend::received }
        try {
            source.prepare()
            synchronized(this) {
                transport.checkActive()
                if (credentials(accountId).optString("mount") != mount) throw CloudFailure("cloud_login_required")
                if (!video.usable(hiddenSessions)) throw CloudFailure("cloud_file_missing")
                stopStreams()
                val url = server.publish(source, video.name)
                activeStreams.getOrPut(accountId) { ArrayList() }.add(server to url)
                return url
            }
        } catch (e: Exception) { source.close(); throw e }
    }

    /** The viewer's own choice among files of one name; see [CloudPlaybackPages.choose]. */
    fun choose(uri: String, objectId: String) {
        val (id, remote) = runCatching { split(CloudPaths.path(uri)) }.getOrNull() ?: return
        playbackPages.choose(id, remote, objectId.take(256))
    }

    fun playable(uri: String, server: LocalStreamServer, cancellation: CloudCancellation? = null): String = safe {
        preparePlayback(cancellation) { transport ->
            val selected = synchronized(this) {
                pending115Video?.takeIf { it.uri == uri }?.also { pending115Video = null }
            }
            if (selected != null && selected.usable(hiddenSessions)) return@preparePlayback openUnlocked115(selected, server, transport)
            if (uri.startsWith("cloud://hidden115-")) throw CloudFailure("cloud_file_missing")
            // Each step that can wait on the drive leaves a mark: which one a slow open stopped at.
            transport.mark("account")
            val (id, remote) = split(CloudPaths.path(uri))
            val account = credentials(id)
            if (account.optString("provider") == CloudDrive.CLIENT115) {
                val access = hiddenSessions.current(id, account.getString("mount"))
                if (access != null) {
                    // Recent files use a stable public URI even while ordinary
                    // listings are isolated from an unlocked 115 session.
                    val video = Unlocked115Video.replay(access, remote) { body ->
                        OpenListBackend.request("POST", "/hidden115", body, transport).getJSONObject("data")
                    }
                    return@preparePlayback openUnlocked115(video, server, transport)
                }
            }
            transport.mark("folder")
            val companions = playbackPages.forVideo(id, identity(account), remote)
            transport.mark("drive")
            val client = drive(account, transport, companions.folderId)
            transport.mark("locate")
            val file = locate(client, remote, companions.files.singleOrNull { it.id == remote && !it.folder })
            val media = IsoMetadataMemory.key(identity(account), id, file.objectId, file.size, file.modified)
            // A whole-film task of this very film is still reading it: one source for both, as while it played before.
            val direct115 = CloudDrive.direct115(account.optString("provider")) && file.objectId.isNotEmpty()
            if (direct115) synchronized(this) {
                if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
                transport.checkActive()
                server.retainShared(media, activeStreams.values.flatten().filter { it.first === server }.map { it.second })?.let { url ->
                    if (PlaybackPrivacy.diagnostics) android.util.Log.i("Thru3DCloudPlayback", "shared_with_task=true")
                    stopStreams()
                    activeStreams.getOrPut(id) { ArrayList() }.add(server to url)
                    playbackCompanions[id] = CloudPlaybackPages.Playback(remote, identity(account), companions, file)
                    return@preparePlayback url
                }
            }
            val source = source(account, client, file, objectLookup = true)
            if (source.provider == CloudDrive.BAIDU) source.baiduPlaybackTrace = BaiduPlaybackReadTrace()
            if (direct115) source.mediaKey = media
            try {
                transport.mark("link")
                source.prepare()
                transport.mark("publish")
                synchronized(this) {
                    if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
                    transport.checkActive()
                    stopStreams()
                    val url = server.publish(source, file.name, media)
                    activeStreams.getOrPut(id) { ArrayList() }.add(server to url)
                    playbackCompanions[id] = CloudPlaybackPages.Playback(remote, identity(account), companions, file)
                    url
                }
            } catch (error: Exception) { source.close(); throw error }
        }
    }

    /** Derived input retains the same object-bound resolver and logout boundary. */
    @Synchronized fun playbackView(parent: String, layout: Mp4PlaybackLayout, server: LocalStreamServer): String? {
        val owner = activeStreams.entries.firstOrNull { (_, streams) -> streams.any { it.first === server && it.second == parent } } ?: return null
        val url = server.playbackView(parent, layout) ?: return null
        owner.value.removeAll { it.first === server && !server.hasSource(it.second) }
        owner.value.add(server to url)
        return url
    }
    fun subtitleTarget(uri: String): SubtitleExport.Target {
        val (id, remote) = split(CloudPaths.path(uri))
        val selected = companionSelection(id, credentials(id), remote)
        val target = copyTargets().singleOrNull { it.id == id }
        // No drive here can swap one file for another safely: a taken name is left alone.
        return SubtitleExport.Target(remote.substringAfterLast('/'), dated = true) { source, stop ->
            val dest = target ?: throw SubtitleExport.Failure("export_drive")
            val parent = remote.substringBeforeLast('/').ifEmpty { "/" }
            // A film that is not open in the player (a finished task in the toolbox) is looked
            // up afresh by its path; the playing one is still held to the object that was opened.
            if (selected == null) return@Target withCopyAccount(dest, stop) { account ->
                val hint = playbackPages.folderId(id, identity(account), parent)
                val folder = SubtitleExport.cloudFolder(remote, hint) { drive(account, stop, it) }
                stop.checkActive()
                OpenListBackend.copyFile(account, parent, folder, source, stop) {}
            }
            val video = selected.video ?: throw SubtitleExport.Failure("export_changed")
            fun checkPlayback() {
                stop.checkActive()
                if (selected.cancellation.cancelled || selected !== companionSelection(id, credentials(id), remote) ||
                    video.id != remote || video.name != remote.substringAfterLast('/')) throw SubtitleExport.Failure("export_changed")
            }
            checkPlayback()
            withCopyAccount(dest, stop) { account ->
                val folder = SubtitleExport.cloudFolder(video, selected.page.folderId) { drive(account, stop, it) }
                checkPlayback()
                OpenListBackend.copyFile(account, parent, folder, source, stop) {}
            }
        }
    }

    fun sidecarSubtitles(uri: String, server: LocalStreamServer, skip: (SidecarSubtitles.Track) -> Boolean,
                         danmaku: SidecarDanmaku): List<SidecarSubtitles.Track> = safe {
        val (id, remote) = split(CloudPaths.path(uri))
        val account = credentials(id)
        val selected = companionSelection(id, account, remote) ?: return@safe emptyList()
        val client = drive(account, selected.cancellation, selected.page.folderId)
        SidecarSubtitles.forCloud(remote, selected.automatic(client), skip, danmaku) { publishCompanion(account, client, it, server, selected) }
    }
    fun sidecarAudio(uri: String, server: LocalStreamServer): List<SidecarAudio.Track> = safe {
        val (id, remote) = split(CloudPaths.path(uri))
        val account = credentials(id)
        val selected = companionSelection(id, account, remote) ?: return@safe emptyList()
        val client = drive(account, selected.cancellation, selected.page.folderId)
        SidecarAudio.forCloud(remote, selected.automatic(client)) { publishCompanion(account, client, it, server, selected) }
    }
    /** The recording open now and the files beside it: those on the page it was opened from, or one asked for by name. */
    fun insvFolder(uri: String, server: LocalStreamServer): InsvFolder {
        val (id, remote) = split(CloudPaths.path(uri))
        val parent = remote.substringBeforeLast('/').ifEmpty { "/" }
        fun files(name: String?, page: List<CloudFile>) = page.filter { !it.folder && it.size > 0 && (name == null || it.name == name) }
        return InsvFolder(remote.substringAfterLast('/'), {
            safe { files(null, companionSelection(id, credentials(id), remote)?.page?.files.orEmpty()).map { it.name } }
        }) { name ->
            safe {
                val account = credentials(id)
                companionSelection(id, account, remote)?.let { selected ->
                    val client = drive(account, selected.cancellation, selected.page.folderId)
                    val file = files(name, selected.page.files).singleOrNull() ?: client.find(CloudPaths.child(parent, name))
                    SidecarAudio.Track(publishCompanion(account, client, file, server, selected), name)
                }
            }
        }
    }
    /** A VIDEO_TS folder, named by its VIDEO_TS.IFO, as one disc image under the video's lease. */
    fun discPlayable(uri: String, server: LocalStreamServer, cancellation: CloudCancellation? = null): String = safe {
        preparePlayback(cancellation) { transport ->
            val (id, remote) = split(CloudPaths.path(uri))
            val account = credentials(id)
            val parent = remote.substringBeforeLast('/').ifEmpty { "/" }
            val companions = playbackPages.forVideo(id, identity(account), remote)
            val client = drive(account, transport, companions.folderId)
            val files = (if (companions.complete) companions.files else client.list(parent)).filter { !it.folder }
            val disc = DvdFolderSource.of(files.map { it.name to it.size }, onVerifying = { opening ->
                cancellation?.attachAction { transport.cancel(); opening.close() }
            }) { name ->
                val file = client.findForPlayback(CloudPaths.child(parent, name), files.single { it.name == name })
                source(account, client, file).also { part ->
                    try { part.prepare() } catch (error: Exception) { part.close(); throw error }
                }
            }
            try {
                synchronized(this) {
                    if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
                    transport.checkActive()
                    stopStreams()
                    val url = server.publish(disc, "video.iso", IsoMetadataMemory.key(identity(account), id, remote, disc.identity))
                    activeStreams.getOrPut(id) { ArrayList() }.add(server to url)
                    playbackCompanions[id] = CloudPlaybackPages.Playback(remote, identity(account), companions)
                    url
                }
            } catch (error: Exception) { disc.close(); throw error }
        }
    }

    /** A BDMV folder as one Blu-ray image under the video's lease; [uri] names the folder itself. */
    fun blurayPlayable(uri: String, server: LocalStreamServer, cancellation: CloudCancellation? = null): String = safe {
        preparePlayback(cancellation) { transport ->
            val (id, remote) = split(CloudPaths.path(uri))
            val account = credentials(id)
            // Drives that list by object ID get each folder's own ID: BDMV's from the displayed page,
            // its subfolders' from the BDMV listing. Files are opened by a client of their folder.
            val folders = HashMap<String, String>()
            folders[""] = playbackPages.childFolderId(id, identity(account), remote)
            val clients = HashMap<String, CloudClient>()
            fun client(path: String): CloudClient = synchronized(clients) {
                clients.getOrPut(path) { drive(account, transport, synchronized(folders) { folders[path].orEmpty() }) }
            }
            val listed = HashMap<String, CloudFile>()
            // Paths inside BDMV may be nested ("PLAYLIST/00001.mpls"); cloud paths join one name at a time.
            fun inside(path: String) = path.split('/').filter { it.isNotEmpty() }.fold(remote) { at, name -> CloudPaths.child(at, name) }
            val folder = object : BlurayFolderImage.Folder {
                override fun list(path: String): List<BlurayFolderImage.Item>? {
                    // Only folders seen in a listing are asked for, so a failure here is a real error.
                    val files = client(path).list(inside(path))
                    val prefix = if (path.isEmpty()) "" else "$path/"
                    synchronized(folders) { files.filter { it.folder }.forEach { folders[prefix + it.name] = it.objectId.ifEmpty { it.id } } }
                    synchronized(listed) { files.filter { !it.folder }.forEach { listed[prefix + it.name] = it } }
                    return files.map { BlurayFolderImage.Item(it.name, it.size, it.folder) }
                }
                override fun open(path: String): StreamSource {
                    val file = synchronized(listed) { listed.getValue(path) }
                    val owner = client(path.substringBeforeLast('/', ""))
                    return source(account, owner, owner.findForPlayback(inside(path), file)).also { part ->
                        try { part.prepare() } catch (error: Exception) { part.close(); throw error }
                    }
                }
            }
            val disc = BlurayFolderSource.of(folder, IsoMetadataMemory.key(identity(account), id, remote))
            try {
                synchronized(this) {
                    if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
                    transport.checkActive()
                    stopStreams()
                    val url = server.publish(disc, "video.iso", IsoMetadataMemory.key(identity(account), id, remote, disc.identity))
                    activeStreams.getOrPut(id) { ArrayList() }.add(server to url)
                    url
                }
            } catch (error: Exception) { disc.close(); throw error }
        }
    }

    fun subtitleFiles(uri: String): List<String> = safe {
        val (id, remote) = split(CloudPaths.path(uri))
        companionSelection(id, credentials(id), remote)?.subtitleNames() ?: emptyList()
    }
    fun openSubtitleFile(uri: String, name: String, server: LocalStreamServer): SidecarSubtitles.Track = safe {
        require(SidecarSubtitles.supportedFile(name))
        val (id, remote) = split(CloudPaths.path(uri))
        val account = credentials(id)
        val selected = companionSelection(id, account, remote) ?: throw CloudFailure("cloud_file_missing")
        val client = drive(account, selected.cancellation, selected.page.folderId)
        val file = selected.subtitle(name, client)
        SidecarSubtitles.Track(publishCompanion(account, client, file, server, selected), name)
    }
    @Synchronized private fun companionSelection(id: String, account: JSONObject, remote: String): CloudPlaybackPages.Playback? =
        playbackCompanions[id]?.takeIf { it.path == remote && it.identity == identity(account) }
    private fun publishCompanion(account: JSONObject, client: CloudClient, file: CloudFile, server: LocalStreamServer, selected: CloudPlaybackPages.Playback): String {
        val id = account.getString("id")
        val source = source(account, client, file)
        return try {
            source.prepare()
            synchronized(this) {
                if (identity(credentials(id)) != identity(account)) throw CloudFailure("cloud_login_required")
                // Add to the current video's leases; playable() would revoke the video stream.
                if (playbackCompanions[id] !== selected || selected.cancellation.cancelled) throw CloudFailure()
                val url = server.publish(source, file.name)
                activeStreams.getOrPut(id) { ArrayList() }.add(server to url)
                url
            }
        } catch (error: Exception) { source.close(); throw error }
    }
    private fun split(path: String): Pair<String, String> {
        val normalized = if ('/' !in path.removePrefix("/")) "$path/" else path
        val valid = CloudPaths.path(CloudPaths.uri(normalized))
        val id = valid.removePrefix("/").substringBefore('/')
        return id to valid.removePrefix("/$id").ifEmpty { "/" }
    }
    val dav: CloudDavFiles = object : CloudDavFiles {
        override fun stat(path: String): DavEntry = safe {
            if (path == "/") return@safe DavEntry("/", "Quest Cloud", true)
            val (id, remote) = split(path)
            val account = credentials(id)
            if (remote == "/") return@safe DavEntry(path, account.getString("name"), true)
            val parent = remote.substringBeforeLast('/').ifEmpty { "/" }
            val client = drive(account, folderId = playbackPages.folderId(id, identity(account), parent))
            val files = client.freshMatches(parent, listOf(remote.substringAfterLast('/'))) ?: client.list(parent)
            val matches = files.filter { it.name == remote.substringAfterLast('/') }
            if (matches.size > 1) throw CloudFailure("cloud_file_ambiguous")
            val item = matches.singleOrNull() ?: throw CloudFailure("cloud_file_missing")
            DavEntry(path, item.name, item.folder, item.size)
        }
        override fun list(path: String): List<DavEntry> = safe {
            if (path == "/") {
                val accounts = accounts()
                return@safe (0 until accounts.length()).map { accounts.getJSONObject(it) }.map {
                    DavEntry("/" + it.getString("id"), it.getString("name"), true)
                }
            }
            val (id, remote) = split(path)
            drive(credentials(id)).list(remote).map { DavEntry(CloudPaths.child(path, it.name), it.name, it.folder, it.size) }
        }
        override fun source(path: String): StreamSource = fileSource(path, CloudHttp)
    }
    fun fileSource(path: String, transport: CloudTransport): StreamSource = safe {
        val (id, remote) = split(path)
        val account = credentials(id)
        val client = drive(account, transport, folderId = playbackPages.folderId(id, identity(account), remote.substringBeforeLast('/').ifEmpty { "/" }))
        val file = client.find(remote)
        source(account, client, file)
    }
    private fun <T> safe(block: () -> T): T = try { covers.foreground(block) }
        catch (error: CloudFailure) { throw error }
        catch (error: CloudLoginFailure) { throw error }
        catch (error: Exception) { throw CloudDiagnostics.failure("cloud.library", error) }
}
