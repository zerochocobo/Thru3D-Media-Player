package org.vrpassthroughplayer.plugin

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLException

/** The decoder owns a native window reference until stop or an acknowledged output switch. */
object PcSurface {
    @JvmStatic fun target(id: Int, token: Long): Boolean {
        val output = when (id) {
            8 -> if (token == 0L) WebBrowserLayerNative.surface(id) else WebBrowserTextureBridge.surface(id, token)
            9 -> WebBrowserDepthBridge.surface(id)
            else -> null
        } ?: return false
        return output.isValid && PcNative.attach(output)
    }
}

private object PcKeys : WrappedSecret("thru3d_pc_v1","paired-pc.bin",256 * 1024)

internal class PcConnection(private val context: () -> Context?) {
    val gamepad = PcGamepad()
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val generation = AtomicInteger()
    private val lock = Any()
    private val cards = linkedMapOf<String, JSONObject>()
    private val held = mutableSetOf<Int>()
    private var pairs = JSONObject() // io thread only
    private var result = JSONObject().put("state","idle")
    private var browser: NsdManager.DiscoveryListener? = null
    private var multicast: WifiManager.MulticastLock? = null
    private var manager: NsdManager? = null
    @Volatile private var current: PcHost? = null
    @Volatile private var playing = false
    @Volatile private var starting = false
    private var nativeOpen = false
    private var closed = false
    private var loaded = false

    private fun publish(epoch: Int, state: String, data: JSONObject = JSONObject()) {
        synchronized(lock) {
            if (generation.get() == epoch) result = data.put("state",state).put("epoch",epoch)
        }
    }

    @Synchronized fun poll(): String = synchronized(lock) {
        result.put("hosts", JSONArray(cards.values.toList()))
        if (playing) {
            result.put("stats", JSONArray(PcNative.stats().toList()))
            result.put("gamepad", gamepad.poll(android.os.SystemClock.uptimeMillis()))
        }
        result.toString()
    }

    private fun card(ip: String, port: Int, name: String, paired: Boolean) {
        if (!PcEndpoint.valid(ip,port)) return
        val id = "$ip:$port"
        synchronized(lock) {
            if (cards.size >= 64 && !cards.containsKey(id)) return
            if (!paired && cards[id]?.optBoolean("paired") == true) return
            cards[id] = JSONObject().put("ip",ip).put("port",port).put("name", name.take(48)).put("paired",paired)
        }
    }

    private fun load(app: Context) {
        if (loaded) return
        pairs = JSONObject(PcKeys.load(app).ifEmpty { "{}" })
        loaded = true
    }

    private fun save(app: Context, id: String, record: JSONObject?) {
        val updated = JSONObject(pairs.toString())
        if (record == null) updated.remove(id) else updated.put(id, record)
        if (!PcKeys.save(app, if (updated.length() == 0) "" else updated.toString())) throw PcProblem("storage")
        pairs = updated
    }

    @Suppress("DEPRECATION")
    private fun scan(app: Context, epoch: Int) {
        if (generation.get() != epoch) return
        stopScan()
        val nsd = app.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
        manager = nsd
        val pending = ArrayDeque<NsdServiceInfo>()
        var resolving = false
        fun resolve() {
            if (generation.get() != epoch || browser == null || resolving || pending.isEmpty()) return
            resolving = true
            val info = pending.removeFirst()
            val listener = object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, code: Int) {
                    main.post { resolving = false; resolve() }
                }
                override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                    main.post {
                        if (generation.get() == epoch && browser != null) {
                            card(serviceInfo.host?.hostAddress.orEmpty(), serviceInfo.port, serviceInfo.serviceName, false)
                        }
                        resolving = false
                        resolve()
                    }
                }
            }
            try { nsd.resolveService(info,listener) } catch (_: Exception) { listener.onResolveFailed(info,0) }
        }
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) {
                main.post { if (browser === this) { stopScan(); publish(epoch,"list") } }
            }
            override fun onServiceLost(service: NsdServiceInfo) {}
            override fun onServiceFound(service: NsdServiceInfo) {
                main.post {
                    if (browser === this && pending.size < 32) { pending.addLast(service); resolve() }
                }
            }
        }
        browser = listener
        try {
            val wifi = app.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            multicast = wifi?.createMulticastLock("Thru3D:PC")?.apply { setReferenceCounted(false); acquire() }
            nsd.discoverServices("_nvstream._tcp.", NsdManager.PROTOCOL_DNS_SD,listener)
        } catch (_: Exception) { listener.onStartDiscoveryFailed("",0) }
        main.postDelayed({ if (browser === listener) { stopScan(); publish(epoch,"list") } }, 6000)
    }

    private fun stopScan() {
        browser?.let { runCatching { manager?.stopServiceDiscovery(it) } }
        browser = null
        multicast?.let { runCatching { it.release() } }
        multicast = null
    }

    @Synchronized fun input(epoch: Int, type: Int, x: Int, y: Int, text: String) {
        if (!playing || generation.get() != epoch) return
        // Guard the transport too, including the interval before the next status poll.
        if ((type == 0 || type == 1 || type == 2 || type == 6) && gamepad.forwarding()) return
        when (type) {
            0 -> if (x !in 0..30000 || y !in 0..30000) return
            1,3 -> {
                if (x !in 1..(if (type == 1) 3 else 255)) return
                val id = type * 256 + x
                if (y != 0) held.add(id) else if (!held.remove(id)) return
            }
            2 -> if (x !in -10..10) return
            4 -> if (text.isEmpty() || text.length > 512) return
            5,6 -> Unit
            7 -> { release(); return }
            8 -> {
                if (x == 1) release()
                gamepad.request(x == 1)
                return
            }
            else -> return
        }
        PcNative.input(type,x,y,if (type == 4) text.toByteArray() else null)
    }

    private fun release() {
        for (id in held) PcNative.input(id / 256, id % 256, 0, null)
        held.clear()
    }

    private fun halt() {
        if (nativeOpen) {
            PcNative.stop()
            PcNative.attach(null)
            nativeOpen = false
        }
    }

    @Synchronized fun command(operation: String, args: String): Int {
        if (closed) return -1
        val app = context() ?: return -1
        val request = runCatching { JSONObject(args) }.getOrNull() ?: return -1
        if (operation == "scan" && playing) return -1
        gamepad.request(false)
        release()
        playing = false
        val epoch = generation.incrementAndGet()
        val old = current
        main.post { stopScan() }
        if (old != null) Thread({ old.cancel() }, "PC-cancel").start()
        if (starting) PcNative.interrupt()
        publish(epoch, if (operation == "stop") "stopping" else "checking")
        io.execute {
            halt()
            if (epoch != generation.get()) return@execute
            current = null
            try {
                if (operation == "stop") { PcNative.attach(null); publish(epoch,"idle"); return@execute }
                load(app)
                val ip = request.optString("ip")
                val port = request.optInt("port",47989)
                val id = "$ip:$port"
                if (operation == "forget") save(app,id,null)
                if (operation == "scan" || operation == "forget") {
                    synchronized(lock) { cards.clear() }
                    for (key in pairs.keys()) {
                        val item = pairs.getJSONObject(key)
                        card(item.getString("ip"),item.getInt("port"),item.getString("name"),true)
                    }
                    publish(epoch,"scanning")
                    main.post { scan(app,epoch) }
                    return@execute
                }
                val host = PcHost(ip,port)
                current = host
                if (epoch != generation.get()) return@execute
                host.probe()
                val data = JSONObject().put("ip",ip).put("port",port).put("name",host.name)
                val saved = pairs.optJSONObject(id)
                if (saved != null) {
                    host.identity = saved
                    if (saved.optString("uid") != host.uid) throw PcProblem("identity")
                } else if (operation == "pair") {
                    val pin = PcNative.pin() ?: throw PcProblem("pair")
                    publish(epoch,"pin",JSONObject(data.toString()).put("pin",pin))
                    host.pair(pin)
                    if (epoch != generation.get()) return@execute
                    save(app, id, host.identity.put("ip",ip).put("port",port).put("name",host.name))
                } else {
                    card(ip,port,host.name,false)
                    publish(epoch,"confirm",data)
                    return@execute
                }
                card(ip,port,host.name,true)
                if (operation != "start") {
                    val apps = host.apps()
                    val running = host.verified().optInt("currentgame")
                    publish(epoch,"apps",data.put("apps",apps).put("running",running))
                    return@execute
                }
                val profile = request.optInt("profile")
                val width = when(profile) { 1 -> 1280; 2 -> 2560; 3 -> 3840; else -> 1920 }
                val height = width * 9 / 16
                val appId = request.optInt("app")
                if (appId <= 0) throw PcProblem("launch")
                if (epoch != generation.get()) return@execute
                nativeOpen = true
                starting = true
                val rc = try {
                    host.launch(appId,width,height,when(profile) { 1 -> 8000; 2 -> 30000; 3 -> 50000; else -> 15000 },
                        request.optBoolean("resume"),profile >= 2)
                } finally { starting = false }
                if (rc != 0) throw PcProblem("stream")
                synchronized(this) {
                    if (generation.get() == epoch) {
                        playing = true
                        publish(epoch,"playing",data)
                    }
                }
            } catch (e: Throwable) {
                val problem = when(e) {
                    is PcProblem -> e.code
                    is SSLException -> "identity"
                    is java.io.IOException -> "network"
                    is UnsatisfiedLinkError -> "unavailable"
                    else -> "protocol"
                }
                halt()
                publish(epoch,"error",JSONObject().put("error",problem))
            }
        }
        return epoch
    }

    @Synchronized fun pause() {
        if (playing || starting) command("stop","{}")
        main.post { stopScan() }
    }

    @Synchronized fun close() {
        if (closed) return
        command("stop","{}")
        closed = true
        io.shutdown()
    }
}
