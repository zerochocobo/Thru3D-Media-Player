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
    /** 32 bytes of keys, 6 of the console's hardware id, then its name; null when it refused. */
    external fun pair(ip: String, account: ByteArray, pin: Int): ByteArray?
    /** [profile] is a place in Screen.RESOLUTIONS: 0 1080p, 1 720p, 5 540p, 6 360p. [fps] is 60 or 30. */
    external fun start(ip: String, keys: ByteArray, profile: Int, fps: Int, kbps: Int, hevc: Boolean, login: String): Boolean
    external fun stop()
    /** Puts the console in rest mode. False when it has not ended the session within [limit] ms. */
    external fun rest(limit: Int): Boolean
    /** The keys of the row under the picture that are down, one bit each, and where the finger is on the
     * touchpad: 0..1919, 0..1078, or -1 for none. */
    external fun special(keys: Int, x: Int, y: Int)
    external fun refreshVideo()
    external fun xr(buttons: Int, leftX: Int, leftY: Int, rightX: Int, rightY: Int)
    external fun triggers(left: Int, right: Int): ByteArray?
    /** 0..255 each: heavy motor << 8 | light motor, or with bit 16 set left hand << 8 | right hand. */
    external fun rumble(): Int
    /** The same for a gamepad connected to the headset: how strong it is on average since the last look, by
     * the vibration strength set on the console. Bits 16 to 23: how strong the game's own wave was. */
    external fun padRumble(): Int
    /** What the console wants of the gamepad: its light as RGB, valid with bit 24, and from bit 28 on the
     * vibration strength: 1 strong, 2 medium, 3 weak, 0 off. */
    external fun pad(): Int
    /** The gamepad's own sensors: turning x y z (rad/s), pull x y z (g), at [us] of their clock; empty for none. */
    external fun sensors(numbers: FloatArray, us: Long)
    /** The gamepad's own touchpad: pressed, and two fingers as in [special]. */
    external fun touchpad(pressed: Boolean, x: Int, y: Int, x2: Int, y2: Int)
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

    fun book(app: Context) = Ps5Book(Ps5Keys.load(app))

    fun save(app: Context, book: Ps5Book): Boolean = Ps5Keys.save(app,book.text())

    /** The address [text] leads to now, null for a name that is unknown. */
    fun reach(text: String, stale: () -> Boolean): InetAddress? = Ps5Address.pick(Ps5Address.all(text),{ at ->
        Ps5Wake(at,ByteArray(0),stale = stale).power() != Ps5Wake.Power.SILENT
    })

    /** What the console at [text] says, wherever that leads. */
    fun look(text: String, stale: () -> Boolean): Ps5Answer = Ps5Address.all(text).firstNotNullOfOrNull { at ->
        runCatching { Ps5Wake(at,ByteArray(0),stale = stale).look() }.getOrNull()?.takeIf { it.power != Ps5Wake.Power.SILENT }
    } ?: Ps5Answer(Ps5Wake.Power.SILENT)

    fun change(app: Context, book: Ps5Book, op: String, ip: String, request: JSONObject, stale: () -> Boolean) {
        if (!Ps5Address.valid(ip)) throw PcProblem("address")
        if (op == "forget") {
            book.forget(ip)
        } else if (op == "link") {
            if (!book.link(ip,request.optString("from"))) throw PcProblem("unpaired")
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
            val at = reach(ip,stale)?.hostAddress ?: throw PcProblem("address")
            val told = Ps5Native.pair(at,id,pin.toInt()) ?: throw PcProblem("pair")
            book.pair(ip,Base64.encodeToString(told.copyOf(32), Base64.NO_WRAP),
                told.copyOfRange(32,38).joinToString("") { "%02x".format(it) },String(told,38,told.size-38))
            // A manually entered account is trusted only after the console accepts it.
            rememberAccount(app, Base64.encodeToString(id, Base64.NO_WRAP))
        }
        if (!save(app,book)) throw PcProblem("storage")
    }

    fun discover(cancelled: () -> Boolean, found: (String, Ps5Answer?) -> Unit) {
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
                if (Ps5Address.v4(ip) && Ps5Wake.field(text,"host-type").equals("PS5",ignoreCase = true))
                    found(ip,Ps5Wake.answer(text)?.copy(around = true))
            }
        }
    }
}
