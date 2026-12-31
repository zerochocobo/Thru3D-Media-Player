package org.vrpassthroughplayer.plugin

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.codelibs.jcifs.smb.CIFSContext
import org.codelibs.jcifs.smb.config.PropertyConfiguration
import org.codelibs.jcifs.smb.impl.NtlmPasswordAuthenticator
import org.codelibs.jcifs.smb.impl.SmbFile
import org.codelibs.jcifs.smb.impl.SmbRandomAccessFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URI
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.KeyStore
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** SMB2/3 shares through CodeLibs JCIFS. Servers are saved in app-private storage; passwords are
 * AES-GCM encrypted with a non-exportable Android Keystore key. Calls block: use a worker.
 * Playback URIs are smb://<server id>/<share>/<path>; [stream] turns them into a loopback
 * HTTP URL so MPV can seek. */
internal class SmbLibrary(private val store: File, private val nsdManager: () -> NsdManager,
                          private val streams: () -> LocalStreamServer,
                          private val multicast: () -> AutoCloseable? = { null },
                          private val identify: (String, Int, Int) -> SmbIdentity? = SmbIdentity::ask,
                          find: ((SmbLocate.Wanted, () -> Boolean) -> SmbLocate.Found?)? = null) {
    constructor(context: Context, streams: () -> LocalStreamServer) : this(File(context.filesDir, "smb_servers.json"),
        { context.getSystemService(Context.NSD_SERVICE) as NsdManager }, streams, {
            (context.getSystemService(Context.WIFI_SERVICE) as? android.net.wifi.WifiManager)?.createMulticastLock("QuestSmbLocate")
                ?.apply { setReferenceCounted(false); acquire() }?.let { AutoCloseable { it.release() } }
        })

    enum class Login { GUEST, ANONYMOUS, ACCOUNT }

    /** [computer]: the name the server gave itself when it last worked, see [SmbHome]. */
    data class Server(val id: String, val name: String, val host: String, val domain: String,
                      val user: String, val password: String, val anonymous: Boolean = false, val computer: String = "") {
        val login get() = when {
            user.isNotEmpty() -> Login.ACCOUNT
            anonymous -> Login.ANONYMOUS
            else -> Login.GUEST
        }

        fun newContext(preview: Boolean = false, home: SmbHome? = null): CIFSContext {
            val properties = SmbClientPolicy.properties(login != Login.ACCOUNT)
            if (preview) {
                properties.setProperty("jcifs.client.responseTimeout", "1100")
                properties.setProperty("jcifs.client.connTimeout", "750")
                // An idle connection only: pages follow each other within seconds and share one login.
                properties.setProperty("jcifs.client.soTimeout", "10000")
                properties.setProperty("jcifs.client.maxRequestRetries", "1")
            }
            // Splits name@domain and domain\name by itself.
            val account = NtlmPasswordAuthenticator(domain, user, password).takeIf { login == Login.ACCOUNT }
            val base = SmbNames.context(PropertyConfiguration(properties), host, preview, home, account?.userDomain.orEmpty())
            return when (login) {
                Login.GUEST -> base.withGuestCredentials()
                Login.ANONYMOUS -> base.withAnonymousCredentials()
                Login.ACCOUNT -> base.withCredentials(account)
            }
        }
    }

    // An alternate login must never inherit a session from the rejected one.
    private val contexts = HashMap<String, MutableMap<Login, SmbConnection<CIFSContext>>>()
    /** Previews have connections of their own: short timeouts, and never in the way of browsing. */
    private val previews = HashMap<String, MutableMap<Login, SmbConnection<CIFSContext>>>()
    // By record and address: one that moved is found under both, an edited record starts afresh.
    private val homes = HashMap<Pair<String, String>, SmbHome>()
    private val find = find ?: ::locate
    /** Servers asked for their own name since the app started. */
    private val introduced = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()

    private fun records() = if (store.isFile) JSONArray(store.readText()) else JSONArray()

    @Synchronized fun servers(): List<Server> {
        val array = records()
        return (0 until array.length()).map { array.getJSONObject(it) }.map {
            Server(it.getString("id"), it.optString("name"), it.getString("host"), it.optString("domain"),
                it.optString("user"), it.optString("password_sealed").takeIf(String::isNotEmpty)?.let(::unseal) ?: "",
                it.optBoolean("anonymous"), it.optString("computer"))
        }
    }

    /** Public view: never includes passwords. */
    fun serversJson(): JSONArray = JSONArray().apply {
        for (s in servers()) put(JSONObject().put("id", s.id).put("name", s.name).put("host", s.host)
            .put("user", s.user).put("has_password", s.password.isNotEmpty()))
    }

    /** Adds or replaces (same id) a server. An empty password keeps the saved one. */
    @Synchronized fun save(request: JSONObject): String {
        val host = SmbClientPolicy.address(request.getString("host"))
        val id = request.optString("id").ifEmpty { UUID.randomUUID().toString() }
        val saved = servers()
        val previous = saved.firstOrNull { it.id == id }
        val password = request.optString("password").ifEmpty { previous?.password ?: "" }
        val user = request.optString("user")
        val anonymous = user.isEmpty() && previous?.login == Login.ANONYMOUS && previous.host.equals(host, true)
        val updated = saved.filter { it.id != id } + Server(id, request.optString("name").ifEmpty { host }, host,
            request.optString("domain"), user, password, anonymous,
            previous?.computer?.takeIf { previous.host.equals(host, true) }.orEmpty())
        write(updated)
        closeConnections(id)
        return id
    }

    @Synchronized fun remove(id: String) { write(servers().filter { it.id != id }); closeConnections(id) }

    @Volatile private var revision = UUID.randomUUID().toString()

    @Synchronized fun copyTargets() = servers().map {
        CopyEndpoint(it.id, it.name, "smb", revision, '/' in it.host)
    }

    fun copyFolders(dest: CopyEndpoint, path: String): JSONArray {
        check(dest.revision == revision)
        return browse(dest.id, path).also { check(dest.revision == revision) }
    }

    fun createCopyFolder(dest: CopyEndpoint, path: String, name: String, stop: CloudCancellation): String {
        val server = synchronized(this) {
            check(dest.revision == revision)
            server(dest.id)
        }
        return SmbFileCopy.createFolder(connection(server).get(), server.host, path, name) {
            stop.checkActive()
            check(dest.revision == revision)
        }
    }

    fun copyFile(dest: CopyEndpoint, path: String, source: CopyInput, stop: CloudCancellation,
                 progress: (Int) -> Unit, replace: Long = -1): String {
        val (host, pool) = synchronized(this) {
            check(dest.revision == revision)
            val server = server(dest.id)
            server.host to connection(server)
        }
        return SmbFileCopy.run(pool.get(), host, path, source, {
            stop.checkActive()
            check(dest.revision == revision)
        }, progress, replace)
    }

    private fun write(list: List<Server>) {
        val array = JSONArray()
        for (s in list) array.put(record(s))
        writeRecords(array)
        revision = UUID.randomUUID().toString()
    }

    private fun record(s: Server) = JSONObject().put("id", s.id).put("name", s.name).put("host", s.host).put("domain", s.domain)
        .put("user", s.user).put("anonymous", s.login == Login.ANONYMOUS)
        .put("password_sealed", if (s.password.isEmpty()) "" else seal(s.password))
        .apply { if (s.computer.isNotEmpty()) put("computer", s.computer) }

    private fun writeRecords(array: JSONArray) {
        val temporary = File(store.parentFile, store.name + ".tmp")
        temporary.writeText(array.toString())
        Files.move(temporary.toPath(), store.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    }

    private fun server(id: String) = servers().firstOrNull { it.id == id } ?: error("Unknown SMB server")

    internal fun cifs(server: Server): CIFSContext = connection(server).get()

    private fun connection(server: Server): SmbConnection<CIFSContext> = synchronized(contexts) {
        contexts.getOrPut(server.id) { mutableMapOf() }.getOrPut(server.login) {
            val home = home(server)
            SmbConnection(create = { server.newContext(home = home).also { pools.incrementAndGet() } }, dispose = { home?.doubt(); closeLater(it) },
                spare = { giveBackOthers(server) }, release = ::closeLater)
        }
    }

    /** Pools open or still closing: what a refusal for too many connections is judged by in a log. */
    private val pools = java.util.concurrent.atomic.AtomicInteger()

    /** Previews and other logins of this computer, whichever record they were opened from. */
    private fun giveBackOthers(server: Server) {
        fun computer(host: String) = host.substringBefore('/').lowercase()
        val ids = servers().filter { computer(it.host) == computer(server.host) }.map { it.id } + server.id
        val (kept, shown) = synchronized(contexts) {
            ids.flatMap { id -> contexts[id].orEmpty().entries.filter { id != server.id || it.key != server.login }.map { it.value } } to
                ids.flatMap { previews[it].orEmpty().values }
        }
        SmbLanScan.log("smb full: pools=${pools.get()} reading=${connection(server).busy} others=${kept.size} others_reading=${kept.count { it.busy }} previews=${shown.size}")
        kept.forEach { it.giveBack() }
        shown.forEach { it.giveBack() }
    }

    private fun previewConnection(server: Server): SmbConnection<CIFSContext> = synchronized(contexts) {
        previews.getOrPut(server.id) { mutableMapOf() }.getOrPut(server.login) {
            val home = home(server)
            SmbConnection(create = { server.newContext(preview = true, home = home).also { pools.incrementAndGet() } }, dispose = ::closeLater)
        }
    }

    /** Null for a server that is not followed when its address changes. */
    private fun home(server: Server): SmbHome? = synchronized(homes) {
        val key = server.id to SmbNames.host(server.host)
        homes[key] ?: SmbHome.of(server.host, server.name, server.computer, { wanted, stop ->
            // Another saved server is never this one, even if both still carry the maker's default name.
            find(wanted.copy(avoid = wanted.avoid + addresses(except = server.id)), stop)
        })?.also { homes[key] = it }
    }

    @Synchronized private fun addresses(except: String): Set<String> = records().let { all ->
        (0 until all.length()).map { all.getJSONObject(it) }.filter { it.getString("id") != except }.map { SmbNames.host(it.getString("host")) }.toSet()
    }

    private fun locate(wanted: SmbLocate.Wanted, stop: () -> Boolean): SmbLocate.Found? {
        val lans = DlnaClient.lanInterfaces()
        if (lans.isEmpty()) return null
        return runCatching { multicast() }.getOrNull().use {
            SmbLocate.search(wanted, SmbLocate.sources(wanted, lans) { services(wanted.display) }, stop,
                reachable = { SmbLocate.onLan(it, lans) }, identify = identify)
        }
    }

    /** After a successful read: keep the address the server was found at, or learn its own name for next time. */
    private fun settle(server: Server) {
        val home = home(server) ?: return
        home.proven()
        home.move()?.let { (from, to) ->
            synchronized(homes) { homes[server.id to to] = home }
            // The read has succeeded; full storage only means searching again after a restart.
            runCatching { rememberAddress(server.id, from, to, home.computer) }
        }
        if (home.computer.isEmpty() && introduced.add("${server.id} ${home.current}")) SmbLocate.daemon {
            val address = home.current
            identify(address, SmbNames.port(server.host), 2000)?.computer?.takeIf(String::isNotEmpty)?.let { name ->
                if (home.current == address) { home.computer = name; rememberAddress(server.id, address, address, name) }
            }
        }
    }

    /** The same server, so an in-progress copy or a listed file stays valid. A record edited meanwhile wins. */
    @Synchronized private fun rememberAddress(id: String, from: String, to: String, computer: String) {
        val array = records()
        val row = (0 until array.length()).map { array.getJSONObject(it) }
            .firstOrNull { it.getString("id") == id && SmbNames.host(it.getString("host")) == from } ?: return
        row.put("host", to + row.getString("host").removePrefix(from)).put("computer", computer)
        writeRecords(array)
        if (from != to) SmbLanScan.log("smb move: saved the new address")
    }

    /** The saved address, for noticing that a read has just replaced it. */
    @Synchronized fun host(id: String): String = records().let { all ->
        (0 until all.length()).map { all.getJSONObject(it) }.firstOrNull { it.getString("id") == id }?.optString("host").orEmpty()
    }

    private fun closeConnections(id: String) {
        synchronized(homes) { homes.keys.removeAll { it.first == id } }
        synchronized(contexts) { listOfNotNull(contexts.remove(id), previews.remove(id)) }.forEach { pool -> pool.values.forEach { it.close() } }
    }

    /** Closing a pool whose server went silent can block on its transport; never on a request thread. */
    private fun closeLater(context: CIFSContext) {
        Thread({ try { runCatching { context.close() } } finally { pools.decrementAndGet() } }, "QuestSmbClose").apply { isDaemon = true }.start()
    }

    /** A listing outlived its deadline: drop the pool so the next request reconnects. */
    fun retire(id: String) {
        synchronized(contexts) { contexts[id]?.values?.toList() }?.forEach { it.retireCurrent() }
    }

    /** Only read-only entry points may try the other passwordless identity. */
    internal fun <T> readWithLogin(server: Server, stage: String, discovered: Boolean = false, read: (Server) -> T): T {
        fun checkActive() {
            if (Thread.currentThread().isInterrupted) throw java.io.InterruptedIOException("SMB connection cancelled")
        }
        fun attempt(candidate: Server): T {
            checkActive()
            val label = "smb stage=$stage saved=${!discovered} login=${candidate.login}"
            try {
                val result = read(candidate)
                checkActive()
                if (discovered || candidate.login != server.login || stage != "file")
                    SmbLanScan.log("$label ready")
                return result
            } catch (error: Exception) {
                SmbLanScan.log("$label failed ${SmbClientPolicy.failureChain(error)}")
                throw error
            }
        }
        var selected = server
        val result = try { attempt(server) } catch (error: Exception) {
            if (server.login == Login.ACCOUNT || !SmbClientPolicy.needsCredentials(error)) throw error
            selected = server.copy(anonymous = !server.anonymous)
            attempt(selected)
        }
        if (discovered || selected.login != server.login) rememberLogin(selected, discovered)
        // The read has succeeded; nothing after it may spoil that.
        runCatching { settle(server) }
        return result
    }

    /** Do not recreate a removed server or overwrite credentials edited during a slow listing. */
    @Synchronized private fun rememberLogin(selected: Server, discovered: Boolean) {
        if (Thread.currentThread().isInterrupted) throw java.io.InterruptedIOException("SMB connection cancelled")
        val array = records()
        val rows = (0 until array.length()).map { array.getJSONObject(it) }
        if (discovered) {
            check(rows.none { it.getString("id") == selected.id || it.getString("host").equals(selected.host, true) }) {
                "SMB server already saved. Refresh to retry"
            }
            writeRecords(array.put(record(selected)))
            revision = UUID.randomUUID().toString()
        } else {
            val row = rows.firstOrNull { it.getString("id") == selected.id && it.getString("host") == selected.host &&
                it.optString("user").isEmpty() } ?: throw java.io.InterruptedIOException("SMB account changed")
            // A learned preference does not change the destination of an in-progress copy.
            row.put("anonymous", selected.anonymous)
            writeRecords(array)
        }
    }

    /** path "" lists shares; otherwise "share/dir/...". Folders first, then video files. */
    fun browse(id: String, path: String, subtitlesOnly: Boolean = false): JSONArray {
        val server = server(id)
        val stage = if (path.isEmpty() && '/' !in server.host) "shares" else "directory"
        return readWithLogin(server, stage) { browse(it, path, subtitlesOnly) }
    }

    /** Probe a selected discovery result before saving it. Never replace an existing account. */
    fun connectDiscovered(request: JSONObject, probeId: String): JSONObject {
        val host = SmbClientPolicy.address(request.getString("host"))
        val existing = servers().firstOrNull { it.host.equals(host, ignoreCase = true) }
        val candidate = existing ?: Server(probeId, request.optString("name").ifEmpty { host }, host, "", "", "")
        try {
            val entries = readWithLogin(candidate, "shares", discovered = existing == null) { browse(it, "", false) }
            return JSONObject().put("server_id", candidate.id).put("path", "")
                .put("entries", entries).put("servers", serversJson())
        } finally {
            if (existing == null) closeConnections(candidate.id)
        }
    }

    private fun browse(server: Server, path: String, subtitlesOnly: Boolean): JSONArray {
        val id = server.id
        val scope = revision
        val clean = path.trim('/')
        val url = "smb://${server.host}/" + if (clean.isEmpty()) "" else "$clean/"
        return connection(server).read { current ->
            val entries = JSONArray()
            SmbClientPolicy.file(url, current).use { directory ->
                val children = directory.listFiles()
                try {
                    // A folder's name ends in a slash here: it is nobody's main file.
                    val names = children.map { it.name }
                    val left = InsvPreflight.hidden(names) + MediaKinds.macCompanions(names)
                    for (child in children.sortedWith(compareBy({ !it.isDirectory }, { it.name.lowercase() }))) {
                        val name = child.name.trimEnd('/')
                        if (!child.isDirectory && name in left) continue
                        if (child.isDirectory && name.startsWith('.')) continue
                        if (clean.isEmpty() && '/' !in server.host && name.endsWith("$")) continue // hidden shares
                        val childPath = if (clean.isEmpty()) name else "$clean/$name"
                        if (child.isDirectory) entries.put(JSONObject().put("id", childPath).put("title", name).put("container", true)
                            .put("modified", child.lastModified().takeIf { it > 0 } ?: -1)
                            .put("delete_uri", "smb://$id/$childPath").put("can_delete", clean.isNotEmpty() && child.attributes and 0x401 == 0 && runCatching { MediaDeletePolicy.smbPath(childPath, true) }.isSuccess)
                            .put("delete_reason", "File deletion unavailable for this source")
                            .apply { if (BlurayFolderImage.named(name) && !subtitlesOnly) put("disc_uri", "smb://$id/$childPath") })
                        else if (if (subtitlesOnly) SidecarSubtitles.supportedFile(name) else MediaKinds.listedFileName(name)) {
                            val kind = MediaKinds.fileNameKind(name)
                            entries.put(JSONObject().put("id", childPath).put("title", name).put("kind", kind)
                                .put("move_scope", scope)
                                .put("container", false).put("size", child.length()).put("uri", if (subtitlesOnly) URI("smb", id, "/$childPath", null).mediaAsciiString() else "smb://$id/$childPath")
                                .put("modified", child.lastModified().takeIf { it > 0 } ?: -1)
                                .put("can_delete", child.attributes and org.codelibs.jcifs.smb.SmbConstants.ATTR_READONLY == 0 && runCatching { MediaDeletePolicy.smbPath(childPath) }.isSuccess)
                                .put("can_rename", child.attributes and 0x401 == 0 && runCatching { MediaDeletePolicy.smbPath(childPath, forRename = true) }.isSuccess)
                                .put("delete_reason", "File is read-only"))
                        }
                    }
                } finally { children.forEach { runCatching { it.close() } } }
            }
            entries
        }
    }

    fun moveFile(request: JSONObject, authorize: () -> Unit): JSONObject {
        val rest = request.getString("uri").removePrefix("smb://")
        val id = rest.substringBefore('/')
        val source = MediaDeletePolicy.smbPath(rest.substringAfter('/'), forRename = true)
        val scope = request.getString("move_scope")
        check(scope == revision) { MediaFileMove.CHANGED }
        val account = server(id)
        val context = cifs(account)
        val share = source.substringBefore('/')
        fun checkAccount() {
            authorize()
            check(scope == revision) { MediaFileMove.CHANGED }
        }
        fun remote(path: String, directory: Boolean = false): SmbFile {
            checkAccount()
            require(path.substringBefore('/') == share && path.split('/').all { part ->
                part.isNotEmpty() && !part.endsWith('.') && !part.endsWith(' ') &&
                    part.none { c -> c in "\\:?*" || c.isISOControl() }
            })
            return SmbClientPolicy.file("smb://${account.host}/" + path + if (directory) "/" else "", context)
        }
        val store = object : MediaFileMove.Store {
            override fun uri(path: String) = "smb://$id/$path"
            override fun directory(path: String, create: Boolean) {
                var prefix = ""
                for (part in path.split('/')) {
                    prefix = if (prefix.isEmpty()) part else "$prefix/$part"
                    if (create && prefix == path) remote(prefix, true).use { if (!it.exists()) it.mkdir() }
                    remote(prefix, true).use {
                        check(it.exists() && it.isDirectory && it.attributes and 0x400 == 0) { MediaFileMove.FAILED }
                    }
                }
            }
            override fun stamp(path: String) = remote(path).use {
                if (!it.exists()) null else {
                    check(it.isFile && it.attributes and 0x401 == 0) { "File is read-only" }
                    MediaFileMove.Stamp(it.length(), it.lastModified())
                }
            }
            override fun move(from: String, to: String, expected: MediaFileMove.Stamp) {
                remote(from).use { file -> remote(to).use { destination ->
                    checkAccount()
                    file.renameTo(destination, false)
                } }
            }
        }
        return MediaFileMove.run(store, source, request, ::checkAccount)
    }

    fun renameFile(request: JSONObject, prepare: Boolean): JSONObject {
        val rest = request.getString("uri").removePrefix("smb://")
        val id = rest.substringBefore('/')
        val server = server(id)
        val path = MediaDeletePolicy.smbPath(rest.substringAfter('/'), forRename = true)
        val parent = path.substringBeforeLast('/')
        val name = path.substringAfterLast('/')
        val context = cifs(server)
        val directoryUrl = "smb://${server.host}/$parent/"
        fun sibling(name: String): SmbFile = SmbClientPolicy.file(directoryUrl + name, context)
        val names = SmbClientPolicy.file(directoryUrl, context).use { directory ->
            val children = directory.listFiles()
            try { children.filter { it.isFile && it.attributes and 0x400 == 0 }.map { it.name.trimEnd('/') } }
            finally { children.forEach { it.close() } }
        }
        val bundle = RenameBundle(name, request.getString("new_name"), names,
            request.optBoolean("include_same_name", true), allowHashAndPercent = true)
        for (move in bundle.moves) sibling(move.to).use {
            check(!it.exists()) { "A file with that name already exists" }
        }
        val expected = HashMap<String, Pair<Long, Long>>()
        val fingerprint = bundle.fingerprint { name ->
            MediaDeletePolicy.smbPath("$parent/$name", true)
            sibling(name).use { child ->
                check(child.isFile && child.attributes and 0x401 == 0) { "File is read-only" }
                (child.length() to child.lastModified()).also { expected[name] = it }
            }
        }
        sibling(name).use { MediaDeletePolicy.unchanged(it.length(), it.lastModified(), request.getLong("size"), request.getLong("modified")) }
        val preview = bundle.preview().apply {
            for (i in 0 until length()) getJSONObject(i).apply {
                put("old_uri", "smb://$id/$parent/${getString("from")}")
                put("new_uri", "smb://$id/$parent/${getString("to")}")
                put("size", expected.getValue(getString("from")).first)
            }
        }
        if (prepare) return JSONObject().put("preview", true).put("plan", fingerprint).put("moves", preview)
        check(fingerprint == request.optString("plan")) { "Folder changed; check its contents again" }
        return bundle.execute(inspect = { move ->
            fun state(name: String): Pair<Boolean, Boolean> = sibling(name).use { child ->
                val exists = child.exists()
                exists to (exists && child.isFile && (child.length() to child.lastModified()) == expected.getValue(move.from))
            }
            val old = state(move.from); val new = state(move.to)
            if (old.second && !new.first) 0 else if (new.second && !old.first) 1 else -1
        }) { from, to ->
            sibling(from).use { source ->
                sibling(to).use { destination -> source.renameTo(destination) }
            }
        }.put("moves", preview).put("new_uri", "smb://$id/$parent/${bundle.moves[0].to}").put("new_title", bundle.moves[0].to)
    }

    fun deleteFile(request: JSONObject, inspect: Boolean, prepare: Boolean = false): JSONObject {
        val uri = request.getString("uri")
        require(uri.startsWith("smb://"))
        val rest = uri.removePrefix("smb://")
        val server = server(rest.substringBefore('/'))
        val folder = request.optBoolean("folder")
        val path = MediaDeletePolicy.smbPath(rest.substringAfter('/'), folder)
        SmbClientPolicy.file("smb://${server.host}/$path", cifs(server)).use { file ->
            if (inspect) return JSONObject().put("exists", file.exists())
            if (folder) {
                val entries = ArrayList<DeleteTree.Entry>()
                fun visit(current: SmbFile, relative: String, depth: Int) {
                    check(depth <= 64 && entries.size < DeleteTree.LIMIT) { "Folder too large to delete" }
                    check(current.attributes and 0x401 == 0) { "Folder contains unsupported links" }
                    val directory = current.isDirectory
                    if (relative.isNotEmpty()) MediaDeletePolicy.smbPath("$path/$relative", true)
                    entries.add(DeleteTree.Entry(relative, directory, if (directory) 0 else current.length(), current.lastModified()))
                    if (directory) {
                        val children = current.listFiles()
                        try { children.forEach { child ->
                            val name = child.name.trimEnd('/')
                            require(name.isNotEmpty() && name !in setOf(".", "..") && !name.contains('/'))
                            visit(child, if (relative.isEmpty()) name else "$relative/$name", depth + 1)
                        } } finally { children.forEach { it.close() } }
                    }
                }
                check(file.isDirectory) { "Folder changed; check its contents again" }
                visit(file, "", 0)
                val plan = DeleteTree(entries)
                if (prepare) return plan.summary()
                plan.verify(request)
                var removed = 0
                for (entry in entries.sortedByDescending { it.path.count { c -> c == '/' } * 2 + if (it.path.isEmpty()) -1 else 0 }) {
                    val childPath = path + if (entry.path.isEmpty()) "" else "/${entry.path}"
                    try { SmbClientPolicy.file("smb://${server.host}/$childPath", cifs(server)).use { child ->
                        check(child.attributes and 0x401 == 0)
                        org.codelibs.jcifs.smb.impl.SingleMediaDelete.delete(child, entry.folder)
                    } } catch (_: Exception) {
                        return JSONObject().put("state", "uncertain").put("partial", removed > 0)
                            .put("error", if (removed > 0) "Some contents were deleted; check the folder" else "Delete result needs checking")
                    }
                    removed++
                }
                return JSONObject().put("deleted", true)
            }
            check(file.isFile && file.attributes and org.codelibs.jcifs.smb.SmbConstants.ATTR_READONLY == 0) { "File is read-only" }
            MediaDeletePolicy.unchanged(file.length(), file.lastModified(), request.getLong("size"), request.getLong("modified"))
            org.codelibs.jcifs.smb.impl.SingleMediaDelete.delete(file)
        }
        // A fresh locator bypasses JCIFS's positive existence cache.
        SmbClientPolicy.file("smb://${server.host}/$path", cifs(server)).use { check(!it.exists()) { "Delete result needs checking" } }
        return JSONObject().put("deleted", true)
    }

    /** Sibling "<stem>*.m4a" tracks of an smb:// video, each as a loopback stream (see [SidecarAudio]). */
    fun sidecarAudio(uri: String): List<SidecarAudio.Track> {
        val rest = uri.removePrefix("smb://")
        val server = server(rest.substringBefore('/'))
        val path = rest.substringAfter('/')
        val folder = path.substringBeforeLast('/', "")
        if (folder.isEmpty() && !server.host.contains('/')) return emptyList()
        val video = path.substringAfterLast('/')
        val names = SmbClientPolicy.file("smb://${server.host}/" + if (folder.isEmpty()) "" else "$folder/", cifs(server)).use { directory ->
            directory.list().map { it.trimEnd('/') }
        }
        return SidecarAudio.select(video, names).map {
            SidecarAudio.Track(stream("smb://${rest.substringBefore('/')}/" + listOf(folder, it).filter(String::isNotEmpty).joinToString("/")), SidecarAudio.title(video, it))
        }
    }

    fun insvFolder(uri: String): InsvFolder = InsvFolder(uri.substringAfterLast('/'), {
        val rest = uri.removePrefix("smb://")
        val server = server(rest.substringBefore('/'))
        val folder = rest.substringAfter('/').substringBeforeLast('/', "")
        if (folder.isEmpty() && !server.host.contains('/')) emptyList()
        else SmbClientPolicy.file("smb://${server.host}/" + if (folder.isEmpty()) "" else "$folder/", cifs(server)).use { directory ->
            directory.list().filterNot { it.endsWith('/') }
        }
    }) { name -> SidecarAudio.Track(streams().publish(ReadAheadSource(source(uri.substringBeforeLast('/') + "/" + name)), name), name) }

    fun subtitleTarget(uri: String): SubtitleExport.Target? {
        val rest = uri.removePrefix("smb://")
        val dest = copyTargets().singleOrNull { it.id == rest.substringBefore('/') } ?: return null
        val path = rest.substringAfter('/', "")
        val parent = "/" + path.substringBeforeLast('/', "")
        if (!LocalFileCopy.validPath("/$path", true) || (!dest.directShare && parent == "/")) return null
        fun publish(source: CopyInput, stop: CloudCancellation, replace: Long): String {
            val server = synchronized(this) {
                if (dest.revision != revision) throw SubtitleExport.Failure("export_changed")
                server(dest.id)
            }
            stop.checkActive()
            SmbClientPolicy.file("smb://${server.host}/$path", cifs(server)).use {
                if (!it.isFile || it.attributes and 0x400 != 0) throw SubtitleExport.Failure("export_changed")
            }
            return copyFile(dest, parent, source, stop, {}, replace)
        }
        return SubtitleExport.Target(path.substringAfterLast('/'), ::publish) { source, stop -> publish(source, stop, -1) }
    }

    fun sidecarSubtitles(uri: String, skip: (SidecarSubtitles.Track) -> Boolean, danmaku: SidecarDanmaku): List<SidecarSubtitles.Track> {
        val rest = uri.removePrefix("smb://")
        val server = server(rest.substringBefore('/'))
        val path = rest.substringAfter('/')
        val folder = path.substringBeforeLast('/', "")
        if (folder.isEmpty() && !server.host.contains('/')) return emptyList()
        val directory = "smb://${server.host}/" + if (folder.isEmpty()) "" else "$folder/"
        return smbSubtitleTracks(path.substringAfterLast('/'), directory, connection(server), skip, danmaku) { source, name ->
            streams().publish(source, name)
        }
    }

    fun subtitleFiles(uri: String): List<String> {
        val rest = uri.removePrefix("smb://")
        val selected = server(rest.substringBefore('/'))
        val folder = rest.substringAfter('/').substringBeforeLast('/', "")
        require(folder.isNotEmpty() || selected.host.contains('/'))
        return SmbClientPolicy.file("smb://${selected.host}/" + if (folder.isEmpty()) "" else "$folder/", cifs(selected)).use {
            SidecarSubtitles.files(it.list().toList())
        }
    }

    fun openSubtitleFile(uri: String, name: String): SidecarSubtitles.Track {
        require(name in subtitleFiles(uri))
        return SidecarSubtitles.Track(stream(uri.substringBeforeLast('/') + "/" + name), name)
    }

    /** smb://<server id>/<share>/<path> -> loopback HTTP URL with Range support. */
    fun strmTarget(uri: String, origin: String): String = StrmFile.smbTarget(uri,
        servers().map { it.id to it.host }, origin.removePrefix("smb://").substringBefore('/'))

    fun readStrm(uri: String): ByteArray = StrmFile.read(source(uri))

    fun strmOrigin(uri: String): String {
        val rest = uri.removePrefix("smb://")
        val host = server(rest.substringBefore('/')).host
        val path = listOf(host.substringAfter('/', ""), rest.substringAfter('/')).filter(String::isNotEmpty).joinToString("/")
        return URI("smb", host.substringBefore('/'), "/$path", null).mediaAsciiString()
    }

    fun stream(uri: String): String = streams().publish(source(uri), uri.substringAfterLast('/'))

    /** A VIDEO_TS folder, named by its VIDEO_TS.IFO, read as one disc image. */
    fun discSource(uri: String): DvdFolderSource {
        val rest = uri.removePrefix("smb://")
        val server = server(rest.substringBefore('/'))
        val folder = rest.substringAfter('/').substringBeforeLast('/', "")
        require(folder.isNotEmpty() || server.host.contains('/'))
        val url = "smb://${server.host}/" + if (folder.isEmpty()) "" else "$folder/"
        val files = connection(server).read { current ->
            SmbClientPolicy.file(url, current).use { directory ->
                val children = directory.listFiles()
                try { children.filter { !it.isDirectory }.map { it.name.trimEnd('/') to it.length() } }
                finally { children.forEach { runCatching { it.close() } } }
            }
        }
        return DvdFolderSource.of(files) { name -> source(uri.substringBeforeLast('/') + "/" + name) }
    }

    /** A BDMV folder, named by its own path, read as one Blu-ray image. */
    fun blurayFolder(uri: String): BlurayFolderImage.Folder {
        val rest = uri.removePrefix("smb://")
        val server = server(rest.substringBefore('/'))
        val folder = rest.substringAfter('/').trimEnd('/')
        return object : BlurayFolderImage.Folder {
            override fun list(path: String): List<BlurayFolderImage.Item>? {
                val url = "smb://${server.host}/$folder/" + if (path.isEmpty()) "" else "$path/"
                return connection(server).read { current ->
                    SmbClientPolicy.file(url, current).use { directory ->
                        if (!directory.exists() || !directory.isDirectory) return@read null
                        val children = directory.listFiles()
                        try { children.map { BlurayFolderImage.Item(it.name.trimEnd('/'), if (it.isDirectory) 0 else it.length(), it.isDirectory) } }
                        finally { children.forEach { runCatching { it.close() } } }
                    }
                }
            }
            override fun open(path: String) = source("smb://${rest.substringBefore('/')}/$folder/$path")
        }
    }

    fun pdfStream(uri: String): Pair<String, Long> {
        val source = source(uri)
        return try { streams().publish(source, "document.pdf") to source.size }
        catch (error: Exception) { source.close(); throw error }
    }

    private fun source(uri: String): StreamSource {
        val rest = uri.removePrefix("smb://")
        val server = server(rest.substringBefore('/'))
        val path = rest.substringAfter('/')
        val url = "smb://${server.host}/$path"
        // Recents and favorites can open an old guest record without browsing it first.
        // Some servers list and measure a file for one passwordless identity and let only the other read it
        // so probe one byte while the alternate identity is still available.
        return readWithLogin(server, "file") { candidate ->
            smbStreamSource(url, connection(candidate)).also { if (candidate.login != Login.ACCOUNT) checkReadable(it) }
        }
    }

    fun thumbnailReader(uri: String): StreamSource.Reader {
        val rest = uri.removePrefix("smb://")
        val path = rest.substringAfter('/', "")
        require(path.split('/').none { it.isEmpty() || it == "." || it == ".." } && '\\' !in path)
        val server = server(rest.substringBefore('/'))
        // One login for a page of previews instead of one per picture.
        return readWithLogin(server, "file") { candidate ->
            smbPreviewReader(previewConnection(candidate)) { smbReader("smb://${server.host}/$path", it) }
        }
    }

    /** SMB hosts seen within [timeoutMs]: mDNS _smb._tcp (NAS, macOS, Samba), WS-Discovery, which
     * Windows uses instead of mDNS, and a TCP 445 sweep of the local subnet for Windows machines
     * that keep WS-Discovery off (Public network, publication service stopped). Hosts without a
     * name are named over NetBIOS. [{name, host}] */
    fun discover(timeoutMs: Long = 2500): JSONArray {
        val wsdHosts = java.util.concurrent.ConcurrentLinkedQueue<Pair<String, String>>()
        val windows = Thread { wsdHosts.addAll(wsDiscovery(timeoutMs.toInt())) }.apply { start() }
        val open = java.util.concurrent.ConcurrentLinkedQueue<String>()
        val sweep = Thread { open.addAll(SmbLanScan.hosts(DlnaClient.lanInterfaces(), timeoutMs.toInt())) }.apply { start() }
        val found = mdns(timeoutMs)
        windows.join(timeoutMs + 1000)
        sweep.join(timeoutMs + 1000)
        val seen = (0 until found.length()).map { found.getJSONObject(it).getString("host") }.toHashSet()
        val mdnsCount = seen.size
        val extra = LinkedHashMap<String, String>()
        for ((host, name) in wsdHosts.toList()) if (host !in seen) extra.putIfAbsent(host, name)
        for (host in open.toList()) if (host !in seen) extra.putIfAbsent(host, host)
        val names = SmbLanScan.names(extra.filter { it.key == it.value }.keys, 800)
        for ((host, name) in extra) found.put(JSONObject().put("name", names[host] ?: name).put("host", host))
        SmbLanScan.log("smb discover: mdns $mdnsCount, wsd ${wsdHosts.size}, 445 ${open.size}, listed ${found.length()}")
        return found
    }

    /** Servers announcing themselves as [label] now, as (label, address). */
    private fun services(label: String): List<Pair<String, String>> {
        val windows = java.util.concurrent.ConcurrentLinkedQueue<Pair<String, String>>()
        val asking = Thread { windows.addAll(wsDiscovery(1500)) }.apply { isDaemon = true; start() }
        val found = runCatching { mdns(1500, label) }.getOrElse { JSONArray() }
        asking.join(1000)
        return (0 until found.length()).map { found.getJSONObject(it) }.map { it.getString("name") to it.getString("host") } +
            windows.map { (host, name) -> name to host }
    }

    /** WS-Discovery Probe (UDP 3702): Windows computers answer with their address; the share list
     * itself is read over SMB once the user connects. Pairs of (host, display name). */
    private fun wsDiscovery(timeoutMs: Int): List<Pair<String, String>> {
        val result = LinkedHashMap<String, String>()
        val probe = ("""<?xml version="1.0" encoding="utf-8"?><soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope" """ +
            """xmlns:wsa="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:wsd="http://schemas.xmlsoap.org/ws/2005/04/discovery" """ +
            """xmlns:wsdp="http://schemas.xmlsoap.org/ws/2006/02/devprof" xmlns:pub="http://schemas.microsoft.com/windows/pub/2005/07">""" +
            """<soap:Header><wsa:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</wsa:To>""" +
            """<wsa:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</wsa:Action>""" +
            """<wsa:MessageID>urn:uuid:${UUID.randomUUID()}</wsa:MessageID></soap:Header>""" +
            """<soap:Body><wsd:Probe><wsd:Types>wsdp:Device pub:Computer</wsd:Types></wsd:Probe></soap:Body></soap:Envelope>""").toByteArray()
        runCatching {
            java.net.MulticastSocket().use { socket ->
                socket.soTimeout = 300
                val group = java.net.InetAddress.getByName("239.255.255.250")
                for (lan in DlnaClient.lanInterfaces().ifEmpty { listOf(null) }) {
                    if (lan != null) runCatching { socket.networkInterface = lan }
                    repeat(2) { runCatching { socket.send(java.net.DatagramPacket(probe, probe.size, group, 3702)) } }
                }
                val deadline = System.currentTimeMillis() + timeoutMs
                val buffer = ByteArray(16384)
                while (System.currentTimeMillis() < deadline) {
                    val packet = java.net.DatagramPacket(buffer, buffer.size)
                    try { socket.receive(packet) } catch (_: java.net.SocketTimeoutException) { continue }
                    val text = String(packet.data, 0, packet.length)
                    // Only computers (pub:Computer) host Windows file shares; printers etc. also answer.
                    if (!text.contains("Computer")) continue
                    val host = packet.address.hostAddress ?: continue
                    val name = Regex("pub:Computer>([^<]+)<").find(text)?.groupValues?.get(1)?.substringBefore('/')?.trim()
                    result.putIfAbsent(host, name?.takeIf { it.isNotEmpty() } ?: host)
                }
            }
        }
        return result.map { it.key to it.value }
    }

    /** mDNS _smb._tcp hosts seen within [timeoutMs]: [{name, host}]. [only]: resolve just this label. */
    private fun mdns(timeoutMs: Long, only: String? = null): JSONArray {
        val nsd = nsdManager()
        val found = JSONArray()
        val seen = HashSet<String>()
        val pending = mutableListOf<NsdServiceInfo>()
        val listener = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(info: NsdServiceInfo) { synchronized(pending) { pending.add(info) } }
            override fun onServiceLost(info: NsdServiceInfo) {}
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) {}
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
        }
        nsd.discoverServices("_smb._tcp.", NsdManager.PROTOCOL_DNS_SD, listener)
        Thread.sleep(timeoutMs)
        try { nsd.stopServiceDiscovery(listener) } catch (_: Throwable) {}
        for (info in synchronized(pending) { pending.toList() }.filter { only == null || it.serviceName.equals(only, true) }) {
            val latch = CountDownLatch(1)
            @Suppress("DEPRECATION")
            nsd.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(service: NsdServiceInfo, code: Int) { latch.countDown() }
                override fun onServiceResolved(service: NsdServiceInfo) {
                    @Suppress("DEPRECATION") val host = service.host?.hostAddress
                    if (host != null && seen.add(host)) synchronized(found) { found.put(JSONObject().put("name", service.serviceName).put("host", host)) }
                    latch.countDown()
                }
            })
            latch.await(2, TimeUnit.SECONDS)
        }
        return found
    }

    private fun key(): SecretKey {
        val keystore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keystore.getEntry(KEY, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(KEY, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun seal(text: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        return Base64.encodeToString(cipher.iv + cipher.doFinal(text.toByteArray()), Base64.NO_WRAP)
    }
    private fun unseal(sealed: String): String = try {
        val bytes = Base64.decode(sealed, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
        }
        String(cipher.doFinal(bytes, 12, bytes.size - 12))
    } catch (_: Throwable) { "" } // Key lost (e.g. backup restore): the user re-enters the password.

    companion object { private const val KEY = "quest_player_smb" }
}

internal fun smbSubtitleTracks(video: String, directory: String, connection: SmbConnection<CIFSContext>,
                               skip: (SidecarSubtitles.Track) -> Boolean = { false },
                               danmaku: SidecarDanmaku? = null,
                               publish: (StreamSource, String) -> String): List<SidecarSubtitles.Track> {
    fun url(path: String): String = directory + if (path.isEmpty()) "" else "$path/"
    return SidecarSubtitles.forDirectoryVideo(video, skip = skip, danmaku = danmaku,
        list = { path ->
            connection.read { current -> SmbClientPolicy.file(url(path), current).use { it.list().toList() } }
        },
        isDirectory = { _, entry -> entry.endsWith('/') },
        open = { path, name ->
            val source = smbStreamSource(url(path) + name, connection)
            if (source.size <= 0) null else SidecarSubtitles.Track(publish(source, name), name)
        })
}

private fun smbStreamSource(url: String, connection: SmbConnection<CIFSContext>): SmbStreamSource {
    val size = connection.read { current -> SmbClientPolicy.file(url, current).use { it.length() } }
    return SmbStreamSource(url, connection, size)
}

/** Throws what reading the file's first byte throws. */
internal fun checkReadable(source: StreamSource) {
    if (source.size <= 0) return
    val reader = source.open()
    try { reader.read(0, ByteArray(1), 1) } finally { runCatching { reader.close() } }
}

/** Each reader opens its own SMB handle, so a fork reads the same file independently. */
internal class SmbStreamSource(private val url: String, private val connection: SmbConnection<CIFSContext>,
                               override val size: Long) : StreamSource {
    override fun open(): StreamSource.Reader = SmbRecoveringReader(connection) { smbReader(url, it) }
    override val forkable get() = true
    override val requestPerRead get() = true
    override fun fork(): StreamSource = SmbStreamSource(url, connection, size)
}

/** Opens now, so that a refused login is known here. A broken connection is dropped for the next preview;
 *  this one only fails, its time is short. */
internal fun <T : Any> smbPreviewReader(connection: SmbConnection<T>, open: (T) -> StreamSource.Reader): StreamSource.Reader {
    val (context, handle) = connection.read { it to open(it) }
    return object : StreamSource.Reader {
        private val closed = java.util.concurrent.atomic.AtomicBoolean()
        override fun read(offset: Long, buffer: ByteArray, length: Int): Int =
            try { handle.read(offset, buffer, length) } catch (error: Exception) {
                // Closed under its own read: a page left, not a server gone.
                if (!closed.get() && SmbRecovery.retryable(error)) connection.invalidate(context)
                throw error
            }
        override fun close() { if (closed.compareAndSet(false, true)) handle.close() }
    }
}

private fun smbReader(url: String, context: CIFSContext): StreamSource.Reader {
    val file = SmbClientPolicy.file(url, context)
    val reader = try { SmbRandomAccessFile(file, "r") }
        catch (error: Exception) { runCatching { file.close() }; throw error }
    return object : StreamSource.Reader {
        override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
            reader.seek(offset)
            return reader.read(buffer, 0, length)
        }
        override fun close() { try { reader.close() } finally { file.close() } }
    }
}
