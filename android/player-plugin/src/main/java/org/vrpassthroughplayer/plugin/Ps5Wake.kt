package org.vrpassthroughplayer.plugin

import java.net.BindException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.SocketTimeoutException

/**
 * Asks a console whether it is on, and wakes it from rest mode with the key its own pairing left on
 * this headset. Runs on the serial connection thread; [stale] ends every wait when the user leaves.
 */
internal class Ps5Wake(
    private val address: InetAddress,
    keys: ByteArray,
    private val port: Int = 9302,
    private val stale: () -> Boolean,
) {
    enum class Power { ON, RESTING, SILENT }

    private val credential = credential(keys)

    /** A console on the network answers within milliseconds, so three questions cost nothing. */
    fun power(): Power = socket { socket ->
        repeat(3) { if (!stale()) ask(socket)?.let { return@socket it } }
        Power.SILENT
    }

    /** True once the console says it is on. It stops answering while it starts, about ten seconds. */
    fun wake(limitMs: Long): Boolean = socket { socket ->
        val call = credential?.let { wakeup(it) } ?: return@socket false
        val until = now() + limitMs
        var called = Long.MIN_VALUE / 2
        while (!stale() && now() < until) {
            when (ask(socket)) {
                Power.ON -> return@socket true
                Power.RESTING -> if (now() - called >= 3000) {
                    called = now()
                    runCatching { socket.send(DatagramPacket(call,call.size,address,port)) }
                }
                else -> Unit
            }
            rest(300,stale)
        }
        false
    }

    private fun ask(socket: DatagramSocket): Power? {
        runCatching { socket.send(DatagramPacket(SEARCH,SEARCH.size,address,port)) }
        val until = now() + 400
        val buffer = ByteArray(2048)
        while (!stale() && now() < until) {
            val reply = DatagramPacket(buffer,buffer.size)
            try { socket.receive(reply) } catch (_: SocketTimeoutException) { continue } catch (_: java.io.IOException) { return null }
            if (reply.address == address) power(String(buffer,0,reply.length))?.let { return it }
        }
        return null
    }

    private fun <T> socket(use: (DatagramSocket) -> T): T {
        // The official ports first. Any other works too when they are taken.
        for (local in 9303..9319) {
            val socket = try { DatagramSocket(local) } catch (_: BindException) { continue }
            return socket.use { it.soTimeout = 100; use(it) }
        }
        return DatagramSocket(InetSocketAddress(0)).use { it.soTimeout = 100; use(it) }
    }

    companion object {
        private val SEARCH = "SRCH * HTTP/1.1\ndevice-discovery-protocol-version:00030010\n\u0000".toByteArray()
        /** Asking again cannot help: a login code is needed, unusable sound, another Remote Play version. */
        private val FINAL = setOf(-402,-403,-426)

        private fun now() = System.nanoTime() / 1_000_000

        /**
         * Keeps telling whether each console is on while the list is up. [discover] looks around the
         * network; a console that did not answer it is asked by address before it counts as away.
         */
        fun watch(limitMs: Long, everyMs: Long, stale: () -> Boolean, known: () -> Collection<String>,
                  discover: ((String, Power?) -> Unit) -> Unit, looked: () -> Unit, power: (String) -> Power,
                  tell: (String, Power) -> Unit) {
            val until = now() + limitMs
            while (true) {
                val heard = HashSet<String>()
                discover { ip, state -> if (!stale() && state != null) { heard += ip; tell(ip,state) } }
                if (stale()) return
                looked()
                for (ip in known()) if (ip !in heard) {
                    val state = power(ip)
                    if (stale()) return
                    tell(ip,state)
                }
                if (now() >= until) return
                rest(everyMs,stale)
                if (stale()) return
            }
        }

        fun rest(ms: Long, stale: () -> Boolean) {
            val until = now() + ms
            while (!stale() && now() < until) Thread.sleep(50)
        }

        /** The registration key is hexadecimal text padded with zeros; the console wants it in decimal. */
        fun credential(keys: ByteArray): String? =
            String(keys.copyOf(16).takeWhile { it.toInt() != 0 }.toByteArray(),Charsets.US_ASCII)
                .toULongOrNull(16)?.toString()

        fun wakeup(credential: String) = ("WAKEUP * HTTP/1.1\nclient-type:vr\nauth-type:R\nmodel:w\napp-type:r\n" +
            "user-credential:$credential\ndevice-discovery-protocol-version:00030010\n\u0000").toByteArray()

        fun power(reply: String): Power? = when (reply.lineSequence().first().split(' ').getOrNull(1)) {
            "200" -> Power.ON
            "620" -> Power.RESTING
            else -> null
        }

        /**
         * A console that has just woken says it is on ten to twenty seconds before Remote Play accepts
         * anyone. [state] is 0 while connecting, above once the picture arrives, below when refused.
         * False when it stayed closed; a stale wait returns whatever it had, for the caller to drop.
         */
        fun persist(limitMs: Long, stale: () -> Boolean, state: () -> Int, start: () -> Boolean,
                    stop: () -> Unit, pauseMs: Long = 1500): Boolean {
            val until = now() + limitMs
            while (true) {
                if (!start()) return false
                var seen = state()
                while (seen == 0 && !stale() && now() < until) { Thread.sleep(50); seen = state() }
                if (seen > 0) return true
                if (stale() || seen in FINAL || now() >= until) return false
                stop()
                rest(pauseMs,stale)
                if (stale()) return false
            }
        }
    }
}
