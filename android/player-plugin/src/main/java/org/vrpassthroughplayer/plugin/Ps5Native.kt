package org.vrpassthroughplayer.plugin

import android.content.Context
import android.util.Base64
import org.json.JSONObject
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.SocketTimeoutException

internal object Ps5Native {
    init { System.loadLibrary("quest_pc_stream") }
    external fun pair(ip: String, account: ByteArray, pin: Int): ByteArray?
    external fun start(ip: String, keys: ByteArray, profile: Int, kbps: Int, hevc: Boolean, login: String): Boolean
    external fun stop()
    external fun special(button: Int)
    external fun refreshVideo()
    external fun xr(buttons: Int, leftX: Int, leftY: Int, rightX: Int, rightY: Int)
    external fun triggers(left: Int, right: Int): ByteArray?
    /** 0..255 each: heavy motor << 8 | light motor, or with bit 16 set left hand << 8 | right hand. */
    external fun rumble(): Int
    /** Turning x y z (rad/s), acceleration x y z (g), lying x y z w; empty for none. Returns the count of
     * the games' recentre requests, -1 without a console. */
    external fun motion(numbers: FloatArray): Int
}

private object Ps5Keys : WrappedSecret("thru3d_ps5_v1", "paired-ps5.bin", 65536)

/** Called on the same serial executor that owns the decoder and console lifecycle. */
internal object Ps5Hosts {
    // Separate from the per-host Remote Play keys. Never put access tokens or link codes here.
    private object LastAccount : WrappedSecret("thru3d_ps5_account_v1", "ps5-account.bin", 16)
    private val accountPattern = Regex("[A-Za-z0-9+/]{11}=")

    fun rememberedAccount(app: Context): String =
        LastAccount.load(app).takeIf { accountPattern.matches(it) }.orEmpty()

    fun rememberAccount(app: Context, id: String): Boolean =
        accountPattern.matches(id) && LastAccount.save(app, id)

    fun valid(ip: String): Boolean {
        val octets = ip.split('.')
        if (octets.size != 4 || octets.any { it.toIntOrNull()?.toString() != it || it.toInt() !in 0..255 }) return false
        return when (octets[0]) {
            "10" -> true
            "172" -> octets[1].toInt() in 16..31
            "192" -> octets[1] == "168"
            else -> false
        }
    }

    fun saved(app: Context) = JSONObject(Ps5Keys.load(app).ifEmpty { "{}" })

    fun change(app: Context, hosts: JSONObject, ip: String, request: JSONObject) {
        if (!valid(ip)) throw PcProblem("address")
        if (request.optString("op") == "forget") {
            hosts.remove(ip)
        } else {
            val account = request.optString("account").trim()
            val id = if (account.matches(Regex("[0-9]{1,20}"))) {
                val number = account.toULongOrNull() ?: throw PcProblem("account")
                ByteArray(8) { (number shr (8 * it)).toByte() }
            } else {
                runCatching { Base64.decode(account, Base64.NO_WRAP) }.getOrNull()
            }
            if (id?.size != 8) throw PcProblem("account")
            val pin = request.optString("pin")
            if (!pin.matches(Regex("[0-9]{8}"))) throw PcProblem("pair")
            val keys = Ps5Native.pair(ip,id,pin.toInt()) ?: throw PcProblem("pair")
            hosts.put(ip,Base64.encodeToString(keys, Base64.NO_WRAP))
            // A manually entered account is trusted only after the console accepts it.
            rememberAccount(app, Base64.encodeToString(id, Base64.NO_WRAP))
        }
        if (!Ps5Keys.save(app,hosts.toString())) throw PcProblem("storage")
    }

    fun discover(cancelled: () -> Boolean, found: (String, Ps5Wake.Power?) -> Unit) {
        val query = "SRCH * HTTP/1.1\ndevice-discovery-protocol-version:00030010\n".toByteArray()
        DatagramSocket().use { socket ->
            socket.broadcast = true
            socket.soTimeout = 120
            socket.send(DatagramPacket(query,query.size,InetAddress.getByName("255.255.255.255"),9302))
            val until = android.os.SystemClock.elapsedRealtime() + 1100
            val buffer = ByteArray(2048)
            while (!cancelled() && android.os.SystemClock.elapsedRealtime() < until) {
                val reply = DatagramPacket(buffer,buffer.size)
                try { socket.receive(reply) } catch (_: SocketTimeoutException) { continue }
                val ip = reply.address.hostAddress ?: continue
                val text = String(buffer,0,reply.length)
                if (valid(ip) && text.lineSequence().any {
                        it.trim().equals("host-type:PS5", ignoreCase = true)
                    }) found(ip,Ps5Wake.power(text))
            }
        }
    }
}
