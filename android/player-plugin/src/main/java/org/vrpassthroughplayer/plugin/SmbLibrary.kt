package org.vrpassthroughplayer.plugin

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.codelibs.jcifs.smb.CIFSContext
import org.codelibs.jcifs.smb.config.PropertyConfiguration
import org.codelibs.jcifs.smb.context.BaseContext
import org.codelibs.jcifs.smb.impl.NtlmPasswordAuthenticator
import org.codelibs.jcifs.smb.impl.SmbFile
import org.codelibs.jcifs.smb.impl.SmbRandomAccessFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URI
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
internal class SmbLibrary(private val context: Context, private val streams: () -> LocalStreamServer) {
    data class Server(val id: String, val name: String, val host: String, val domain: String,
                      val user: String, val password: String)

    private val store = File(context.filesDir, "smb_servers.json")
    private val contexts = HashMap<String, SmbConnection<CIFSContext>>()

    @Synchronized fun servers(): List<Server> {
        if (!store.isFile) return emptyList()
        val array = JSONArray(store.readText())
        return (0 until array.length()).map { array.getJSONObject(it) }.map {
            Server(it.getString("id"), it.optString("name"), it.getString("host"), it.optString("domain"),
                it.optString("user"), it.optString("password_sealed").takeIf(String::isNotEmpty)?.let(::unseal) ?: "")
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
        val previous = servers().firstOrNull { it.id == id }
        val password = request.optString("password").ifEmpty { previous?.password ?: "" }
        val updated = servers().filter { it.id != id } + Server(id, request.optString("name").ifEmpty { host }, host,
            request.optString("domain"), request.optString("user"), password)
        write(updated)
        synchronized(contexts) { contexts.remove(id) }?.close()
        return id
    }

    @Synchronized fun remove(id: String) { write(servers().filter { it.id != id }); synchronized(contexts) { contexts.remove(id) }?.close() }

    private fun write(list: List<Server>) {
        val array = JSONArray()
        for (s in list) array.put(JSONObject().put("id", s.id).put("name", s.name).put("host", s.host).put("domain", s.domain)
            .put("user", s.user).put("password_sealed", if (s.password.isEmpty()) "" else seal(s.password)))
        val temporary = File(store.parentFile, store.name + ".tmp")
        temporary.writeText(array.toString())
        check(temporary.renameTo(store)) { "SMB server list write failed" }
    }

    private fun server(id: String) = servers().firstOrNull { it.id == id } ?: error("Unknown SMB server")

    private fun cifs(server: Server): CIFSContext = connection(server).get()

    private fun connection(server: Server): SmbConnection<CIFSContext> = synchronized(contexts) {
        contexts.getOrPut(server.id) {
            SmbConnection(create = {
                val properties = SmbClientPolicy.properties(server.user.isEmpty())
                val base = BaseContext(PropertyConfiguration(properties))
                if (server.user.isEmpty()) base.withGuestCredentials()
                else base.withCredentials(NtlmPasswordAuthenticator(server.domain, server.user, server.password))
            }, dispose = ::closeLater)
        }
    }

    /** Closing a pool whose server went silent can block on its transport; never on a request thread. */
    private fun closeLater(context: CIFSContext) {
        Thread({ runCatching { context.close() } }, "QuestSmbClose").apply { isDaemon = true }.start()
    }

    /** A listing outlived its deadline: drop the pool so the next request reconnects. */
    fun retire(id: String) { synchronized(contexts) { contexts[id] }?.retireCurrent() }

    /** path "" lists shares; otherwise "share/dir/...". Folders first, then video files. */
    fun browse(id: String, path: String, subtitlesOnly: Boolean = false): JSONArray = browse(server(id), path, subtitlesOnly)

    /** Probe a selected discovery result before saving it. Never replace an existing account. */
    fun connectDiscovered(request: JSONObject, probeId: String): JSONObject {
        val host = SmbClientPolicy.address(request.getString("host"))
        val existing = servers().firstOrNull { it.host.equals(host, ignoreCase = true) }
        val candidate = existing ?: Server(probeId, request.optString("name").ifEmpty { host }, host, "", "", "")
        try {
            val entries = browse(candidate, "", false)
            if (Thread.currentThread().isInterrupted) throw java.io.InterruptedIOException("SMB connection cancelled")
            if (existing == null) save(JSONObject().put("id", candidate.id).put("name", candidate.name).put("host", host))
            return JSONObject().put("server_id", candidate.id).put("path", "")
                .put("entries", entries).put("servers", serversJson())
        } finally {
            if (existing == null) synchronized(contexts) { contexts.remove(candidate.id) }?.close()
        }
    }

    private fun browse(server: Server, path: String, subtitlesOnly: Boolean): JSONArray {
        val id = server.id
        val clean = path.trim('/')
        val url = "smb://${server.host}/" + if (clean.isEmpty()) "" else "$clean/"
        return connection(server).read { current ->
            val entries = JSONArray()
            SmbClientPolicy.file(url, current).use { directory ->
                val children = directory.listFiles()
                try {
                    for (child in children.sortedWith(compareBy({ !it.isDirectory }, { it.name.lowercase() }))) {
                        val name = child.name.trimEnd('/')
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

    fun sidecarSubtitles(uri: String): List<SidecarSubtitles.Track> {
        val rest = uri.removePrefix("smb://")
        val server = server(rest.substringBefore('/'))
        val path = rest.substringAfter('/')
        val folder = path.substringBeforeLast('/', "")
        if (folder.isEmpty() && !server.host.contains('/')) return emptyList()
        val directory = "smb://${server.host}/" + if (folder.isEmpty()) "" else "$folder/"
        return smbSubtitleTracks(path.substringAfterLast('/'), directory, connection(server)) { source, name ->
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
        return smbStreamSource(url, connection(server))
    }

    fun thumbnailReader(uri: String): StreamSource.Reader {
        val rest = uri.removePrefix("smb://")
        val path = rest.substringAfter('/', "")
        require(path.split('/').none { it.isEmpty() || it == "." || it == ".." } && '\\' !in path)
        val server = server(rest.substringBefore('/'))
        // A preview never waits on the browsing executor or retires its transport.
        val properties = SmbClientPolicy.properties(server.user.isEmpty()).apply {
            setProperty("jcifs.client.responseTimeout", "1100")
            setProperty("jcifs.client.connTimeout", "750")
            setProperty("jcifs.client.soTimeout", "1100")
            setProperty("jcifs.client.maxRequestRetries", "1")
        }
        val base = BaseContext(PropertyConfiguration(properties))
        val context = if (server.user.isEmpty()) base.withGuestCredentials()
            else base.withCredentials(NtlmPasswordAuthenticator(server.domain, server.user, server.password))
        val handle = try { smbReader("smb://${server.host}/$path", context) }
            catch (error: Exception) { runCatching { context.close() }; throw error }
        return object : StreamSource.Reader by handle {
            private val closed = java.util.concurrent.atomic.AtomicBoolean()
            override fun close() {
                if (closed.compareAndSet(false, true)) try { handle.close() } finally { context.close() }
            }
        }
    }

    /** SMB hosts seen within [timeoutMs]: mDNS _smb._tcp (NAS, macOS, Samba), WS-Discovery, which
     * Windows uses instead of mDNS, and a TCP 445 sweep of the local subnet for Windows machines
     * that keep WS-Discovery off (Public network, publication service stopped). Hosts without a
     * name are named over NetBIOS. [{name, host}] */
    fun discover(timeoutMs: Long = 2500): JSONArray {
        val windows = Thread { wsdHosts.clear(); wsdHosts.addAll(wsDiscovery(timeoutMs.toInt())) }.apply { start() }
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
    private val wsdHosts = java.util.concurrent.ConcurrentLinkedQueue<Pair<String, String>>()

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

    /** mDNS _smb._tcp hosts seen within [timeoutMs]: [{name, host}]. */
    private fun mdns(timeoutMs: Long): JSONArray {
        val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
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
        for (info in synchronized(pending) { pending.toList() }) {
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
                               publish: (StreamSource, String) -> String): List<SidecarSubtitles.Track> {
    fun url(path: String): String = directory + if (path.isEmpty()) "" else "$path/"
    return SidecarSubtitles.forDirectoryVideo(video,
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

/** Each reader opens its own SMB handle, so a fork reads the same file independently. */
internal class SmbStreamSource(private val url: String, private val connection: SmbConnection<CIFSContext>,
                               override val size: Long) : StreamSource {
    override fun open(): StreamSource.Reader = SmbRecoveringReader(connection) { smbReader(url, it) }
    override val forkable get() = true
    override fun fork(): StreamSource = SmbStreamSource(url, connection, size)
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
