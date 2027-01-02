package org.vrpassthroughplayer.plugin

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/** The decoder owns a native window reference until stop or an acknowledged output switch. */
object PcSurface {
    @JvmStatic fun targetPicture(): Boolean {
        val input = WebBrowserQualityBridge.surface(9) ?: return false
        return input.isValid && PcNative.attach(input)
    }

    @JvmStatic fun target(id: Int, token: Long): Boolean {
        val output = when (id) {
            8 -> if (token == 0L) WebBrowserLayerNative.surface(id) else WebBrowserTextureBridge.surface(id, token)
            9 -> WebBrowserDepthBridge.surface(id)
            else -> null
        } ?: return false
        return output.isValid && PcNative.attach(output)
    }
}

private const val PC_KEYS_FILE = "paired-pc.bin"
private object PcKeys : WrappedSecret("thru3d_pc_v1",PC_KEYS_FILE,256 * 1024)

internal class PcConnection(private val context: () -> Context?) {
    val gamepad = PcGamepad()
    private val vrPad = PcVrPad()
    private val row = PcRow(android.os.SystemClock::uptimeMillis, { ms, act -> main.postDelayed(act,ms) }) { keys, x, y ->
        if (ps5) Ps5Native.special(keys,x,y) else vrPad.rowKeys(keys)
    }
    val keyboard = PcKeyboard()
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    val ps5Pad = Ps5Pad()
    private val generation = AtomicInteger()
    private val lock = Any()
    private val cards = linkedMapOf<String, JSONObject>()
    private val held = mutableSetOf<Int>()
    private var pairs = JSONObject() // io thread only
    private var pendingVerification: PcPendingVerification? = null // io thread only
    private var result = JSONObject().put("state","idle")
    private var browser: NsdManager.DiscoveryListener? = null
    private var multicast: WifiManager.MulticastLock? = null
    private val radio = PcRadio(context) // io thread only
    private var manager: NsdManager? = null
    @Volatile private var current: PcHost? = null
    @Volatile private var playing = false
    @Volatile private var starting = false
    private var streamTrace: PcTrail.Attempt? = null
    @Volatile private var ps5 = false
    private var nativeOpen = false
    private var wokenIp = "" // io thread only
    private var wokenAt = 0L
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
            val stats = PcNative.stats()
            streamTrace?.audio(stats)
            result.put("stats", JSONArray(stats.toList()))
            result.put("gamepad", gamepad.poll(android.os.SystemClock.uptimeMillis()))
            result.put("gamepad_motors", gamepad.motorCount())
            result.put("gamepad_strengths", JSONArray(gamepad.strengths()))
            if (ps5) Ps5Native.pad().let { result.put("gamepad_parts", ps5Pad.follow(gamepad.lent(),it)).put("console_vibration", it ushr 28) }
        }
        result.toString()
    }

    private fun card(ip: String, port: Int, name: String, paired: Boolean) {
        if (PcEndpoint.valid(ip,port)) put(ip,port,name,paired)
    }

    /** [console] tells which addresses are one paired PS5. */
    private fun put(ip: String, port: Int, name: String, paired: Boolean, power: Ps5Wake.Power? = null, console: Int = -1) {
        val id = "$ip:$port"
        synchronized(lock) {
            if (cards.size >= 64 && !cards.containsKey(id)) return
            if (!paired && cards[id]?.optBoolean("paired") == true) return
            cards[id] = JSONObject().put("ip",ip).put("port",port).put("name", name.take(48)).put("paired",paired)
                .apply {
                    if (power != null) put("power",power.name.lowercase())
                    if (console >= 0) put("console",console)
                }
        }
    }

    private fun load(app: Context, trace: PcTrail.Attempt?) {
        if (loaded) return
        val value = PcKeys.load(app)
        if (trace != null) {
            val result = when {
                value.isNotEmpty() -> "loaded"
                java.io.File(app.noBackupFilesDir,PC_KEYS_FILE).exists() -> "unreadable"
                else -> "empty"
            }
            trace.note("storage read=$result")
        }
        pairs = JSONObject(value.ifEmpty { "{}" })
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

    @Synchronized fun focus(active: Boolean) {
        keyboard.focus(active)
        if (!active) {
            if (ps5 && playing) {
                Ps5Native.xr(0,0,0,0,0)
                Ps5Native.triggers(0,0)
                Ps5Native.motion(floatArrayOf())
                ps5Pad.follow(null)
            }
            gamepad.reset()
            row.clear()
            vrPad.release()
            release()
        }
    }

    /** Buttons are the console's on a PS5 and the flags of Limelight.h on a computer. */
    @Synchronized fun xrController(epoch: Int, buttons: Int, lx: Int, ly: Int, rx: Int, ry: Int) {
        if (!playing || generation.get() != epoch) return
        if (ps5) Ps5Native.xr(buttons,lx,ly,rx,ry) else vrPad.sticks(buttons,lx,ly,rx,ry)
    }

    @Synchronized fun triggerEffects(epoch: Int, left: Int, right: Int): ByteArray {
        if (!playing || generation.get() != epoch) return byteArrayOf()
        if (ps5) return Ps5Native.triggers(left, right) ?: byteArrayOf()
        vrPad.triggers(left, right)
        return byteArrayOf()
    }

    /** The right VR controller as the motion sensors of a DualSense, see [Ps5Native.motion]. */
    @Synchronized fun motion(epoch: Int, numbers: FloatArray): Int =
        if (!playing || !ps5 || generation.get() != epoch) -1 else Ps5Native.motion(numbers)

    /** What both VR controllers should play. A gamepad that is lent plays it itself, which leaves 0. */
    @Synchronized fun rumble(epoch: Int): Int {
        if (!playing || generation.get() != epoch) return 0
        var asked = 0
        val value = when {
            ps5 && gamepad.forwarding() -> Ps5Native.padRumble().let { asked = it ushr 16; it and 0xffff }
            ps5 -> Ps5Native.rumble()
            vrPad.active() || gamepad.forwarding() -> PcNative.rumble()
            else -> 0
        }
        return if (gamepad.shake(value,android.os.SystemClock.uptimeMillis(),asked)) 0 else value
    }

    @Synchronized fun input(epoch: Int, type: Int, x: Int, y: Int, text: String) {
        if (!playing || generation.get() != epoch) return
        if (ps5 && type != 8) {
            if (type == 5) Ps5Native.refreshVideo()
            if (type == 7) row.clear()
            if (type == 13 && (x in 4..7 || x in 12..15)) row.key(x,y != 0)
            if (type == 15) row.touch(x,y)
            if (type == 16) ps5Pad.motion(x == 1)
            return
        }
        // Lending the gamepad also says whether its sensors play.
        if (ps5) ps5Pad.motion(x == 1 && y == 1)
        // Guard the transport too, including the interval before the next status poll.
        if ((type == 0 || type == 1 || type == 2 || type == 6) && (gamepad.forwarding() || vrPad.active())) return
        when (type) {
            9 -> { keyboard.route(x == 1); return }
            // Deliberate physical mouse events are independent of simulated XR pointers.
            10,11,12 -> {
                if (!keyboard.routing()) return
                when (type) {
                    10 -> if (x in -32767..32767 && y in -32767..32767) PcNative.input(6,x,y,null)
                    11 -> if (x in 1..5) {
                        val id = 256 + x
                        val changed = if (y != 0) held.add(id) else held.remove(id)
                        if (changed) PcNative.input(1,x,y,null)
                    }
                    12 -> if (x in -1200..1200 && y in -1200..1200) PcNative.input(12,x,y,null)
                }
                return
            }
            0 -> if (x !in 0..30000 || y !in 0..30000) return
            3 -> { keyboard.panelKey(x, y != 0); return }
            1 -> {
                if (x !in 1..3) return
                val id = type * 256 + x
                if (y != 0) held.add(id) else if (!held.remove(id)) return
            }
            2 -> if (x !in -10..10) return
            4 -> if (text.isEmpty() || text.length > 512) return
            5,6 -> Unit
            7 -> { row.clear(); release(); return }
            8 -> {
                if (x == 1) { release(); vrPad.choose(false) }
                gamepad.request(x == 1)
                return
            }
            13 -> {
                if (vrPad.active() && PcVrPad.rowKey(x)) row.key(x,y != 0)
                return
            }
            // The VR controllers as the gamepad. The computer has one, so the other is unplugged first.
            14 -> {
                if (x == 1) { release(); gamepad.request(false) }
                vrPad.choose(x == 1)
                return
            }
            else -> return
        }
        PcNative.input(type,x,y,if (type == 4) text.toByteArray() else null)
    }

    private fun release() {
        keyboard.releasePanel()
        for (id in held) PcNative.input(id / 256, id % 256, 0, null)
        held.clear()
    }

    private fun console(app: Context, epoch: Int, op: String, request: JSONObject) {
        val book = Ps5Hosts.book(app)
        val ip = request.optString("ip")
        fun stale() = epoch != generation.get()
        if (op in listOf("pair","forget","link")) Ps5Hosts.change(app,book,op,ip,request,::stale)
        if (stale()) return
        if (op == "start") {
            val console = book.find(ip) ?: throw PcProblem("unpaired")
            val keys = android.util.Base64.decode(console.key,android.util.Base64.NO_WRAP)
            val profile = request.optInt("profile")
            require(profile in listOf(0,1,5,6))
            val fps = if (request.optInt("fps",60) == 30) 30 else 60
            radio.hold()
            ps5 = true
            nativeOpen = true
            val login = request.optString("login")
            require(login.isEmpty() || login.matches(Regex("[0-9]{4}")))
            val rate = request.optInt("bitrate_mbps",15).coerceIn(2,50)
            val at = Ps5Hosts.reach(ip,::stale) ?: throw PcProblem("name")
            val wake = Ps5Wake(at,keys,stale = ::stale)
            val power = wake.power()
            val asked = android.os.SystemClock.elapsedRealtime()
            Log.i("Thru3D-PC","PS5 is ${power.name.lowercase()}")
            if (power == Ps5Wake.Power.RESTING && !stale()) {
                publish(epoch,"waking")
                wokenIp = ip
                wokenAt = asked
                val awake = wake.wake(45_000)
                Log.i("Thru3D-PC","PS5 awake=$awake after ${android.os.SystemClock.elapsedRealtime()-asked} ms")
                if (!awake && !stale()) throw PcProblem("asleep")
            }
            if (stale()) return
            val open = { Ps5Native.start(at.hostAddress.orEmpty(),keys,profile,fps,rate*1000,request.optBoolean("hevc",true),login) }
            // Also when the user left while it was waking and is back before Remote Play is.
            val fresh = ip == wokenIp && asked-wokenAt < 60_000
            val opened = if (!fresh) open() else Ps5Wake.persist(45_000,::stale,{
                val stats = PcNative.stats()
                if (stats[3] != 0) stats[3] else if (stats[0] > 0) 1 else 0
            },open,Ps5Native::stop)
            if (stale()) return
            if (fresh) Log.i("Thru3D-PC","PS5 opened=$opened after ${android.os.SystemClock.elapsedRealtime()-asked} ms")
            if (!opened) throw PcProblem("stream")
            synchronized(this) {
                if (!stale()) {
                    playing = true
                    // Without an answer the console is off, elsewhere, or not allowed to wake by network.
                    publish(epoch,"playing",JSONObject().put("name","PS5").put("running",1)
                        .put("silent",power == Ps5Wake.Power.SILENT))
                }
            }
            return
        }
        synchronized(lock) { cards.clear() }
        fun show(address: String, said: Ps5Answer?) {
            val console = book.find(address)
            put(address,9302,Ps5Book.name(said?.name.orEmpty().ifBlank { console?.name.orEmpty() }),console != null,
                said?.power,book.consoles.indexOf(console))
        }
        for (address in book.addresses()) show(address,null)
        val search = op == "scan"
        publish(epoch,if (search) "scanning" else "list")
        var listed = !search
        Ps5Wake.watch(300_000,3000,::stale,
            known = { synchronized(lock) { cards.values.map { it.getString("ip") } } },
            // Only a search shows consoles that are not paired.
            discover = { found -> if (search) runCatching { Ps5Hosts.discover(::stale,found) } },
            looked = { if (!listed) { listed = true; publish(epoch,"list") } },
            look = { address -> Ps5Hosts.look(address,::stale) },
            tell = { address,said -> if (!stale()) {
                // A console that has moved takes its pairing along, and its old address leaves the list.
                if (book.seen(address,said)) {
                    Log.i("Thru3D-PC","PS5 pairings updated saved=${Ps5Hosts.save(app,book)}")
                    synchronized(lock) {
                        cards.values.removeAll { it.getBoolean("paired") && book.find(it.getString("ip")) == null }
                    }
                }
                show(address,said)
            } })
    }

    private fun halt() {
        if (nativeOpen) {
            if (ps5) Ps5Native.stop() else PcNative.stop()
            PcNative.attach(null)
            nativeOpen = false
        }
        ps5 = false
        radio.release()
    }

    @Synchronized fun command(operation: String, args: String): Int {
        if (closed) return -1
        val app = context() ?: return -1
        val params = runCatching { JSONObject(args) }.getOrNull() ?: return -1
        val request = if (operation == "quit") synchronized(lock) {
            PcQuit.target(result, generation.get(), params.optInt("epoch", -1)) ?: return -1
        } else params
        if (operation == "scan" && playing) return -1
        keyboard.route(false)
        gamepad.request(false)
        ps5Pad.follow(null)
        row.clear()
        vrPad.choose(false)
        release()
        playing = false
        streamTrace = null
        val epoch = generation.incrementAndGet()
        val old = current
        main.post { stopScan() }
        if (old != null) Thread({ old.abortRequest() }, "PC-cancel").start()
        if (starting) PcNative.interrupt()
        publish(epoch, if (operation == "stop" || operation == "quit") "stopping" else "checking")
        io.execute {
            if (operation == "stop" && params.optBoolean("rest") && ps5 && nativeOpen)
                Log.i("Thru3D-PC","PS5 rest mode taken=${Ps5Native.rest(3000)}")
            halt()
            // Only the very next command can retry a pending verification.
            // Stop, scan, forget, switching PCs and explicit re-pair all discard it.
            val previous = pendingVerification
            pendingVerification = null
            if (epoch != generation.get()) return@execute
            current = null
            val trace = PcTrail.shared.begin(app.noBackupFilesDir, epoch, operation)
            try {
                if (operation == "stop") { PcNative.attach(null); publish(epoch,"idle"); return@execute }
                if (operation.startsWith("ps5_")) {
                    console(app, epoch, operation.removePrefix("ps5_"), request)
                    return@execute
                }
                load(app,trace)
                val ip = request.optString("ip")
                val port = request.optInt("port",47989)
                val id = "$ip:$port"
                if (operation == "forget") {
                    trace?.note("forget saved=${pairs.has(id)}")
                    save(app,id,null)
                    trace?.note("forget done")
                }
                if (operation == "scan" || operation == "forget") {
                    trace?.note("scan saved_count=${pairs.length()}")
                    synchronized(lock) { cards.clear() }
                    for (key in pairs.keys()) {
                        val item = pairs.getJSONObject(key)
                        card(item.getString("ip"),item.getInt("port"),item.getString("name"),true)
                    }
                    publish(epoch,"scanning")
                    main.post { scan(app,epoch) }
                    return@execute
                }
                // Only an explicit Pair again starts a new challenge over an old
                // record. Leave the old record untouched until verification succeeds.
                val pending = previous?.forRetry(operation,ip,port)
                val saved = if (operation == "repair" || pending != null) null else pairs.optJSONObject(id)
                trace?.note("lookup saved=${pairs.has(id)} reuse=${saved != null} resume_verification=${pending != null}")
                val host = PcHost(ip,port,saved,trace,pending)
                current = host
                if (epoch != generation.get()) return@execute
                host.probe()
                if (operation == "quit") {
                    if (epoch != generation.get()) return@execute
                    host.quit(request.getInt("app")) { generation.get() == epoch }
                    trace?.note("quit verified")
                    publish(epoch,"idle")
                    return@execute
                }
                val data = JSONObject().put("ip",ip).put("port",port).put("name",host.name)
                if (saved == null && pending == null) {
                    if (operation != "pair" && operation != "repair") {
                        card(ip,port,host.name,false)
                        trace?.note("confirm_required")
                        publish(epoch,"confirm",data)
                        return@execute
                    }
                    val pin = PcNative.pin() ?: throw PcProblem("pair")
                    trace?.note("pin_ready")
                    publish(epoch,"pin",JSONObject(data.toString()).put("pin",pin))
                    host.pair(pin)
                }
                if (epoch != generation.get()) return@execute
                val info = host.verified()
                trace?.note("authorized")
                if (epoch != generation.get()) return@execute
                if (saved == null) {
                    trace?.note("storage saving")
                    save(app, id, host.identity.put("ip",ip).put("port",port).put("name",host.name))
                    trace?.note("storage saved")
                    Log.i("Thru3D-PC", "Pairing verified and saved")
                }
                card(ip,port,host.name,true)
                if (operation != "start") {
                    val apps = host.apps()
                    val running = info.optInt("currentgame")
                    trace?.note("apps count=${apps.length()} running=${running != 0}")
                    publish(epoch,"apps",data.put("apps",apps).put("running",running))
                    return@execute
                }
                val profile = streamProfile(request.optInt("profile"),request.optInt("bitrate_mbps",0))
                val appId = request.optInt("app")
                if (appId <= 0) throw PcProblem("launch")
                if (epoch != generation.get()) return@execute
                nativeOpen = true
                trace?.note("wifi_lock ${radio.hold()}")
                starting = true
                val rc = try {
                    host.launch(info,appId,profile.width,profile.height,profile.kbps,
                        request.optBoolean("resume"),profile.hevc)
                } finally { starting = false }
                trace?.note("stream_start rc=$rc")
                if (rc != 0) throw PcProblem("stream")
                synchronized(this) {
                    if (generation.get() == epoch) {
                        streamTrace = trace
                        playing = true
                        publish(epoch,"playing",data.put("running",appId))
                    }
                }
            } catch (e: Throwable) {
                if (operation.startsWith("ps5_")) {
                    halt()
                    val code = (e as? PcProblem)?.code ?: "stream"
                    publish(epoch,"error",JSONObject().put("error",code))
                    return@execute
                }
                val problem = PcPairing.failure(e)
                val stage = current?.stage ?: "setup"
                halt()
                if (epoch != generation.get()) {
                    trace?.note("cancelled stage=$stage reason=${problem.reason}")
                    Log.i("Thru3D-PC", "Cancelled stage=$stage")
                    return@execute
                }
                trace?.note("failed stage=$stage error=${problem.code} reason=${problem.reason}")
                pendingVerification = current?.pendingVerification(problem)
                if (pendingVerification != null) trace?.note("verification_pending retry=same_endpoint")
                val pairing = operation == "pair" || operation == "repair"
                Log.w("Thru3D-PC", "Failed stage=$stage pairing=$pairing error=${problem.code} reason=${problem.reason}")
                val error = JSONObject().put("error",problem.code)
                current?.let { error.put("name",it.name) }
                publish(epoch,"error",error)
            } finally {
                if (epoch != generation.get()) trace?.note("superseded by_epoch=${generation.get()}")
                trace?.checkpoint(app.noBackupFilesDir)
            }
        }
        return epoch
    }

    // Persisted IDs match PcScreen.RESOLUTIONS. Match PcDesktop.RATES at 60 fps.
    data class StreamProfile(val width: Int, val height: Int, val kbps: Int, val hevc: Boolean)
    companion object {
        fun streamProfile(id: Int, mbps: Int = 0): StreamProfile {
            val preset = when (id) {
                1 -> StreamProfile(1280, 720, 10000, false)
                2 -> StreamProfile(2560, 1440, 40000, true)
                3 -> StreamProfile(3840, 2160, 80000, true)
                4 -> StreamProfile(3840, 1080, 44000, true)
                else -> StreamProfile(1920, 1080, 20000, false)
            }
            return if (mbps in 5..150) preset.copy(kbps = mbps * 1000) else preset
        }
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
