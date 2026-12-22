package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.security.SecureRandom
import java.util.Base64

/** One receiver per service process. Only the control pipe can start it. */
internal class WindowsAirplay : AirplayNative.Listener, AutoCloseable {
    private val leases = CastMirrorLease()
    private val queue = AirplayPackets(16 * 1024 * 1024)
    private var native = 0L
    private var accepting = false
    private var code = ""
    private var port = 0
    private var samples = 480
    private var origin = 0L
    private var clock = 0L
    private var foreground = true
    private var problem = ""
    private fun end() {
        leases.current?.let { leases.release("AirPlay",it.epoch) }
        queue.clear()
        origin = 0L
        clock = 0L
        code = ""
    }

    @Synchronized override fun event(kind: String, value: String) {
        if (!accepting) return
        when (kind) {
            "port" -> port = value.toIntOrNull() ?: 0
            "pin" -> code = value.take(8).filter { it in '0'..'9' }
            "mirror_start" -> if (leases.claim("AirPlay") != null) {
                code = ""
                problem = ""
                if (!foreground) queue.idle()
            }
            "mirror_stop" -> end()
            "client_refused" -> problem = "Start screen mirroring again"
            "audio_format" -> samples = value.substringAfter(':').toIntOrNull() ?: 480
        }
    }

    @Synchronized override fun packet(video: Boolean, bytes: ByteArray, ns: Long, codec: Int) {
        if (accepting && leases.current != null)
            queue.offer(AirplayPackets.Packet(video,bytes,ns,codec))
    }

    private fun start(requireCode: Boolean, identity: String) {
        close()
        if (!AirplayNative.available) return
        val id = if (identity.matches(Regex("[0-9a-f]{12}"))) {
            ByteArray(6) { identity.substring(it*2,it*2+2).toInt(16).toByte() }
        } else ByteArray(6).also { SecureRandom().nextBytes(it) }
        id[0] = ((id[0].toInt() or 2) and 254).toByte()
        synchronized(this) {
            port = 0
            samples = 480
            accepting = true
            problem = ""
        }
        // The public receiver ID is stable. Pairing secrets remain in memory.
        native = runCatching { AirplayNative.start(this,"Thru3D",id,"",requireCode) }.getOrDefault(0)
        if (native==0L || port !in 1..65535) close()
    }

    override fun close() {
        synchronized(this) { accepting = false; end() }
        // stop joins the callbacks. Never wait while holding the packet monitor.
        if (native!=0L) AirplayNative.stop(native)
        native = 0L
    }

    fun dispatch(request: JSONObject): JSONObject {
        when(request.getString("op")) {
            "air_start" -> start(request.getBoolean("password"), request.optString("identity"))
            "air_stop" -> { close(); return JSONObject() }
            "air_poll" -> Unit
            else -> error("Unknown receiver action")
        }
        return poll(request.optBoolean("foreground",true))
    }

    @Synchronized private fun poll(visible: Boolean): JSONObject {
        val out = JSONObject()
        if (native==0L) return out.put("state","failed").put("receiver_error","AirPlay receiver unavailable")
        if (foreground!=visible) {
            foreground = visible
            if (visible) queue.live() else queue.idle()
        }
        val active = leases.current?.epoch ?: 0L
        out.put("state","ready").put("port",port).put("active",active).put("pin",if (visible) code else "")
            .put("error",problem)
        if (active==0L) return out
        val frames = JSONArray()
        val encoder = Base64.getEncoder()
        val now = System.nanoTime()
        while (frames.length()<96) {
            val p = queue.take() ?: break
            val key = p.video && AirplayPackets.nals(p.data).any { p.data[it.first].toInt() and 31 == 5 }
            if (clock==0L) {
                if (!key) continue
                origin = p.ns
                clock = now
            }
            val ms = (p.ns-origin)/1_000_000
            val age = (now-clock)/1_000_000-ms
            if (!p.video && (age>200 || age< -1000)) continue
            if (p.video && (age>1000 || age< -1000)) clock = now-ms*1_000_000
            val cfg = when {
                key -> queue.config
                !p.video && p.codec!=0 -> runCatching { MirrorAudioFormat.aacConfig(p.codec,samples,44100,2) }
                    .getOrNull() ?: continue
                else -> byteArrayOf()
            }
            frames.put(JSONArray().put(p.codec).put(ms.coerceAtLeast(0))
                .put(encoder.encodeToString(cfg)).put(encoder.encodeToString(p.data)))
        }
        return out.put("packets",frames)
    }
}
