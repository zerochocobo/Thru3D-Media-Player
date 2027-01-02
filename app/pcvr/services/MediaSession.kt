package org.vrpassthroughplayer.plugin

import java.util.Base64
import java.net.NetworkInterface
import java.net.Inet4Address
import org.json.JSONArray
import org.json.JSONObject

/** Map the DPAPI account record to the same clients as the standalone player. */
internal object MediaSession {
    private fun subnets() = NetworkInterface.getNetworkInterfaces().toList()
        .filter { it.isUp && !it.isLoopback }.flatMap { it.interfaceAddresses }
        .filter { it.address is Inet4Address && it.address.isSiteLocalAddress && it.networkPrefixLength.toInt() in 1..30 }
        .map { MediaServerDiscovery.Subnet(it.address.hostAddress, it.networkPrefixLength.toInt()) }.distinct()

    // Publish loopback results before the LAN pass, even on an offline PC.
    private fun discover(local: Boolean): JSONObject {
        val found = java.util.concurrent.ConcurrentHashMap<String,JSONObject>()
        val addresses = subnets()
        fun publish(row: MediaServerDiscovery.Found) {
            found[row.address] = JSONObject().put("name",row.name).put("base",row.address).put("provider",row.provider)
        }
        if(local) {
            val pool = java.util.concurrent.Executors.newFixedThreadPool(6)
            try {
                val ports = listOf(8096,8005,32400,9999,KomgaClient.DEFAULT_PORT)
                val tasks = ports.map { port -> java.util.concurrent.Callable {
                    MediaServerDiscovery().use { scanner ->
                        for(host in listOf("127.0.0.1")+addresses.take(4).map { it.address }) {
                            val row = scanner.identify("http://"+host+":"+port) ?: continue
                            publish(row)
                            break
                        }
                    }
                } }
                pool.invokeAll(tasks,5,java.util.concurrent.TimeUnit.SECONDS)
            } finally { pool.shutdownNow() }
        } else {
            for (net in addresses.take(3)) {
                MediaServerDiscovery().use { scanner -> scanner.scan(net,::publish) }
            }
        }
        return JSONObject().put("servers",JSONArray(found.toSortedMap().values.toList()))
    }

    private fun plex(a: JSONObject, q: JSONObject): JSONObject {
        val id = a.getString("id")
        return PlexAuth(id).use { auth ->
            if (q.getString("action") == "plex_authorize") {
                val pin = auth.createPin()
                return JSONObject().put("state","plex_link").put("code",pin.code)
                    .put("private", JSONObject().put("id",pin.id).put("code",pin.code).put("seconds",pin.expiresIn)
                        .put("until", System.currentTimeMillis()+pin.expiresIn*1000L))
            }
            val session = q.getJSONObject("private")
            mediaRequire(System.currentTimeMillis()<session.getLong("until"),"Pairing code expired")
            val token = session.optString("token").ifEmpty {
                auth.confirm(PlexAuth.Pin(session.getString("id"),session.getString("code"),session.getInt("seconds")))
            }
            val servers = auth.servers(token)
            mediaRequire(servers.isNotEmpty(),"No Plex servers available")
            val manual = if(a.optString("host").isBlank()) "" else
                MediaServerAddressForm.normalize(a.optBoolean("https"),a.getString("host"),a.optString("port"),"plex").second.base
            val chosen = if (manual.isBlank()) q.optString("server_id") else auth.identify(manual)
            if(chosen.isEmpty() && servers.size>1) {
                return JSONObject().put("state","plex_servers").put("private",session.put("token",token))
                    .put("servers",JSONArray(servers.map { it.publicJson() }))
            }
            val server = servers.firstOrNull { chosen.isEmpty() || chosen==it.id }
                ?: throw MediaServerFailure("Server authentication required")
            val targets = if(manual.isEmpty()) server.connections else listOf(PlexAuth.Connection(manual,true,false))
            val options = PlexAuth.preferredConnections(targets,subnets()).filter { !server.httpsRequired || it.base.startsWith("https://") }
            val name = a.optString("name").ifBlank { server.name }
            val account = PlexConnectionSelector.select(options, {false}, {auth.cancelProbes()}) { connection ->
                mediaRequire(auth.identify(connection.base,2500,3000)==server.id,"Wrong server type")
                auth.probe(MediaServerAccount(id,name,connection.base,server.token,"plex",server.id))
            }
            saved(a,account)
        }
    }

    fun account(a: JSONObject): MediaServerAccount {
        val base = a.getString("url")
        val id = a.getString("id")
        require(id.matches(Regex("[a-zA-Z0-9-]{1,128}")))
        return MediaServerAccount(id, a.optString("name").ifBlank { java.net.URI(base).authority }, base, a.optString("token"),
            a.getString("provider"), a.optString("uid"), a.optString("username").trim(), MediaServerAccount.clientName(a.optString("client")))
    }

    private fun saved(a: JSONObject, account: MediaServerAccount): JSONObject {
        val parts = MediaServerAddressForm.split(account.base)
        a.remove("password")
        a.remove("previous")
        a.put("host",parts.host).put("https",parts.https).put("port",parts.port)
            .put("url",account.base).put("uid",account.userId).put("token",account.key)
            .put("name",account.name).put("client",account.client).put("username",account.username)
        MediaServerHttp(account).use { http -> a.put("capabilities",mediaClient(account,http).capabilities()) }
        return JSONObject().put("account",a)
    }

    fun run(input: JSONObject): JSONObject {
        val query = input.getJSONObject("query")
        return try { handle(input) } catch(e: MediaServerFailure) {
            if(query.optBoolean("form")) JSONObject().put("form_error",e.code).put("server_message",e.serverMessage)
            else JSONObject().put("state","error").put("error",e.code).put("http_status",e.httpStatus)
        }
    }

    /** A server that says the questions come too fast (429) is asked again after a pause, as MediaServerLibrary does.
     *  The player gives an opening 25 s, so the pauses together may take ten. */
    private fun <T> unhurried(ask: () -> T): T {
        var waited = 0L
        for (usual in longArrayOf(1000, 2000, 3000)) {
            try { return ask() } catch (e: MediaServerFailure) {
                val pause = maxOf(usual, e.retryAfterMs)
                if (e.httpStatus != 429 || waited + pause > 10_000) throw e
                Thread.sleep(pause)
                waited += pause
            }
        }
        return ask()
    }

    private fun handle(input: JSONObject): JSONObject {
        val a = input.getJSONObject("account")
        val q = input.getJSONObject("query")
        val action = q.getString("action")
        val provider = a.getString("provider")
        if (action=="discover") return discover(q.optBoolean("local"))
        require(provider in setOf("emby","jellyfin","fnos","plex","xbvr","komga","stash"))
        if(provider=="plex" && action.startsWith("plex_")) return plex(a,q)
        val base = if (action in setOf("login", "endpoint"))
            MediaServerAddressForm.normalize(a.optBoolean("https"), a.getString("host"), a.optString("port"), provider).second.base
        else a.getString("url")
        if (action == "endpoint") return JSONObject().put("url", base)
        val id = a.getString("id")
        require(id.matches(Regex("[a-zA-Z0-9-]{1,128}")))
        if (action == "login") {
            require(!a.has("token"))
            val previous = a.remove("previous") as? JSONObject
            if (previous != null) {
                require(previous.getString("url") == base && previous.getString("provider") == provider &&
                    previous.getString("id") == id && previous.getString("username") == a.getString("username"))
                a.put("token", previous.getString("token")).put("uid", previous.getString("uid"))
            }
        }
        val name = a.optString("name").ifBlank { java.net.URI(base).authority }
        var account = MediaServerAccount(id, name, base, a.optString("token"), provider, a.optString("uid"),
            a.optString("username").trim(), MediaServerAccount.clientName(a.optString("client")))
        val emby = provider in setOf("emby","jellyfin","fnos")
        if (action=="login" && !a.has("token")) {
            mediaRequire(provider!="plex","Server authentication required")
            account = if(emby) MediaServerHttp(account).use { EmbyClient(account,it).login(account.username,a.getString("password")) }
                else account.copy(key=a.optString("password"))
        }
        if(emby || provider=="plex") require(account.key.length in 1..4096 && account.key.all { it.code in 33..126 && it.code !in setOf(34,92) })
        return MediaServerHttp(account).use { http ->
            val client = mediaClient(account, http)
            if(client is StashClient) (a.optJSONArray("loans") ?: JSONArray()).objects().forEach { StashPrimary.adopt(account,it) }
            val item = q.optString("scene_id")
            when (action) {
                "login" -> {
                    client.probe()
                    saved(a,account)
                }
                "komga_open", "komga_page" -> {
                    val (owner,bookId)=KomgaUri.parse(q.getString("uri"),true)
                    mediaRequire(owner==id && client is KomgaClient,"Book unavailable")
                    if (action=="komga_open") {
                        val komga=client as KomgaClient
                        val raw=komga.rawBook(bookId)
                        val detail=komga.book(raw)
                        mediaRequire(detail.optBoolean("ready") && detail.optString("uri")==q.getString("uri"),"Book unavailable")
                        PlaybackPrivacy.mode=if(q.optBoolean("history")) "all" else "none"
                        val progress=KomgaPlace.resume(account,http,raw)
                        progress.remove("locator")
                        progress.keys().forEach { detail.put(it,progress.get(it)) }
                        KomgaReading.direction(komga,raw)?.let { detail.put("reading_direction",it) }
                        detail.put("profile",raw.getJSONObject("media").getString("mediaProfile"))
                            .put("komga_at",KomgaReading.restorePage(progress,q.optJSONObject("settings") ?: JSONObject(),detail.getInt("page_count")))
                    } else {
                        val image=KomgaReading.pageBytes(account,http,bookId,q.getInt("page"))
                        JSONObject().put("page_data",Base64.getEncoder().encodeToString(image))
                    }
                }
                // PCVR_SHARED_MEDIA_ACTIONS
                "cover_animation" -> {
                    // Only what moves is brought over whole. A still is known from its first bytes.
                    val c=http.open(client.image(item,q.optString("image_type","Primary"),q.optInt("image_index",q.optInt("index")),
                        q.optString("image_tag",q.optString("tag")),q.optInt("max_width",512).coerceIn(64,2048),original=true),
                        accept="image/webp,image/png,image/jpeg,*/*;q=0.5")
                    val copy=java.io.File.createTempFile("thru3d-art-",".tmp")
                    try {
                        val found=c.inputStream.use { MediaArtworkFile.copyAnimation(it,c.contentLengthLong,copy) }
                        JSONObject().put("scene_id",item).apply { if(found) put("image",Base64.getEncoder().encodeToString(copy.readBytes())) }
                    } finally { copy.delete(); http.release(c) }
                }
                "cover" -> {
                    val type=q.optString("image_type","Primary")
                    val width=q.optInt("max_width",q.optInt("width",512)).coerceIn(64,2048)
                    val bytes=client.readImage(item,type,q.optInt("image_index",q.optInt("index")),
                        q.optString("image_tag",q.optString("tag")),width) { http.picture(it,8388608) }
                    JSONObject().put("image",Base64.getEncoder().encodeToString(bytes))
                }
                "photo" -> {
                    // The original: the artwork addresses resize it and lose stereo and EXIF.
                    val (owner,photo)=MediaLibraryUri.photoIdentity(q.getString("uri"))
                    require(owner==id)
                    val link=client.photo(photo)
                    require(account.accepts(link.url) && !link.remote)
                    JSONObject().put("url",link.url.toASCIIString()).put("headers",playbackHeaders(account)).put("name",link.basename)
                }
                "stream" -> {
                    val (owner, scene, source) = MediaLibraryUri.identity(q.getString("uri"))
                    require(owner == id)
                    // Another original of the same folder, by its file name.
                    val beside = q.optString("beside")
                    val link = (if (beside.isEmpty()) unhurried { client.stream(scene, source) } else client.beside(scene, beside))
                        ?: return@use JSONObject()
                    // A remote path may not inherit a server's credential headers.
                    val media = if (link.remote) requireNotNull(link.server) else link
                    require(account.accepts(media.url) && !media.remote)
                    val c = media.playback
                    // Keep the authenticated server URL strictly separate. The reader
                    // disables automatic redirects, cookies and Windows authentication.
                    val direct = if (link.remote && link.headers.isEmpty() &&
                        link.url.scheme in setOf("http", "https") && link.url.rawUserInfo == null &&
                        link.url.rawFragment == null && !link.url.host.isNullOrEmpty() &&
                        (link.url.host.equals(media.url.host, true) ||
                            (link.url.host.contains('.') && link.url.host.any { it.isLetter() } &&
                                !link.url.host.endsWith(".localhost",true) && !link.url.host.endsWith(".local",true))))
                        link.url.toASCIIString().takeIf { it.length <= 8192 } else null
                    JSONObject().put("url", media.url.toASCIIString()).put("headers", playbackHeaders(account)).put("name", link.basename)
                        .apply { if (direct != null) put("direct",direct) }
                        .apply { if (beside.isEmpty()) put("captions", captions(client, scene, link, account)).put("sounds", sounds(client, scene, link, account)) }
                        .apply { if(c!=null && provider in setOf("emby","jellyfin")) put("report", JSONObject().put("source",c.mediaSourceId)
                            .put("session",c.playSessionId).put("item",c.itemId)) }
                        .apply { if(c?.activity!=null) put("report", JSONObject().put("item",c.itemId).put("activity",c.activity)) }
                        .apply { if(client is StashClient) put("loan", StashPrimary.loan(account,scene) ?: JSONObject().put("scene",scene)) }
                }
                "stash_primary" -> {
                    mediaRequire(client is StashClient,"Video unavailable")
                    (client as StashClient).makePrimary(q.getString("scene"),q.getString("own"),q.getString("shown"))
                    JSONObject()
                }
                "komga_turn" -> {
                    mediaRequire(client is KomgaClient,"Book unavailable")
                    KomgaPlace(q.getString("uri"),q.getString("profile")).send(account,http,q.getString("at"),q.optBoolean("end"),
                        java.time.Instant.ofEpochMilli(q.getLong("modified"))) { true }
                    JSONObject()
                }
                "report" -> {
                    val suffix = q.getString("suffix")
                    require(suffix in setOf("", "/Progress", "/Stopped"))
                    reportPlayback(account, http, "Sessions/Playing" + suffix, q.getJSONObject("body"))
                    JSONObject()
                }
                else -> error("Unknown media action")
            }
        }
    }

    /** Sound files a server keeps beside the film, by file name. */
    private fun sounds(client: MediaLibraryClient, scene: String, link: MediaStreamLink, account: MediaServerAccount) = JSONArray().apply {
        for (sound in runCatching { client.audio(scene, link) }.getOrDefault(emptyList()).take(4))
            if (account.accepts(sound.url)) put(JSONObject().put("url", sound.url.toASCIIString()).put("title", sound.title))
    }

    /** The subtitle files a server keeps beside the film; those inside it are the reader's own. */
    private fun captions(client: MediaLibraryClient, scene: String, link: MediaStreamLink, account: MediaServerAccount) = JSONArray().apply {
        // The pictures come after the text: a film starts with one of them only where there is no text.
        for (caption in runCatching { client.subtitles(scene, link) }.getOrDefault(emptyList()).take(8) + link.pictures.take(8))
            if (account.accepts(caption.url)) put(JSONObject().put("url", caption.url.toASCIIString()).put("title", caption.title)
                .put("language", caption.language).put("extension", caption.extension))
    }
}
