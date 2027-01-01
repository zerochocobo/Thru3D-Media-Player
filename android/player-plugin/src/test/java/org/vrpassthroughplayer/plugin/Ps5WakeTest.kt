package org.vrpassthroughplayer.plugin

import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Assert.*
import org.junit.Test

class Ps5WakeTest {
    private val here = InetAddress.getByName("127.0.0.1")
    private val keys = "1a2b3c4d".toByteArray().copyOf(32)

    /** A console on this computer: rests until it gets the right key, then is silent and comes on. */
    private inner class Console(var power: Int, val startsMs: Long = 0, val key: String = "439041101") : AutoCloseable {
        val socket = DatagramSocket(0,here)
        val heard = CopyOnWriteArrayList<String>()
        @Volatile private var onAt = 0L
        private val thread = Thread {
            val buffer = ByteArray(2048)
            while (!socket.isClosed) {
                val packet = DatagramPacket(buffer,buffer.size)
                try { socket.receive(packet) } catch (_: Exception) { break }
                val text = String(buffer,0,packet.length)
                heard += text
                if (text.startsWith("WAKEUP") && "user-credential:$key\n" in text && onAt == 0L)
                    onAt = System.nanoTime()/1_000_000 + startsMs
                if (!text.startsWith("SRCH")) continue
                if (onAt > 0L) { if (System.nanoTime()/1_000_000 < onAt) continue else power = 200 }
                if (power == 0) continue
                val reply = "HTTP/1.1 $power ${if (power == 200) "Ok" else "Server Standby"}\nhost-type:PS5\n".toByteArray()
                socket.send(DatagramPacket(reply,reply.size,packet.socketAddress))
            }
        }.apply { isDaemon = true; start() }
        fun calls() = heard.count { it.startsWith("WAKEUP") }
        override fun close() { socket.close(); thread.join(1000) }
    }

    @Test fun theKeyIsReadAsHexadecimalText() {
        assertEquals("439041101", Ps5Wake.credential(keys))
        assertEquals("18446744073709551615", Ps5Wake.credential("ffffffffffffffff".toByteArray()))
        assertNull(Ps5Wake.credential(ByteArray(32)))
        assertNull(Ps5Wake.credential("not a key".toByteArray()))
    }

    @Test fun repliesTellOnFromResting() {
        assertEquals(Ps5Wake.Power.ON, Ps5Wake.power("HTTP/1.1 200 Ok\nhost-type:PS5\n"))
        assertEquals(Ps5Wake.Power.RESTING, Ps5Wake.power("HTTP/1.1 620 Server Standby\nhost-type:PS5\n"))
        assertNull(Ps5Wake.power("HTTP/1.1 403 Forbidden\n"))
        assertNull(Ps5Wake.power(""))
    }

    @Test fun repliesTellWhichConsoleItIs() {
        val said = Ps5Wake.answer("HTTP/1.1 200 Ok\r\nhost-id:5C9666A1B2C3\r\nhost-type:PS5\r\nhost-name:PS5-123\r\n")
        assertEquals(Ps5Answer(Ps5Wake.Power.ON,"5C9666A1B2C3","PS5-123"), said)
        assertEquals(Ps5Answer(Ps5Wake.Power.RESTING), Ps5Wake.answer("HTTP/1.1 620 Server Standby\nhost-type:PS5\n"))
        assertNull(Ps5Wake.answer("HTTP/1.1 403 Forbidden\nhost-id:5C9666A1B2C3\n"))
    }

    @Test fun aConsoleThatIsOnIsLeftAlone() = Console(200).use {
        assertEquals(Ps5Wake.Power.ON, Ps5Wake(here,keys,it.socket.localPort) { false }.power())
        assertEquals(0, it.calls())
    }

    @Test fun aRestingConsoleIsWokenOnceAndWaitedFor() = Console(620,1200).use {
        val wake = Ps5Wake(here,keys,it.socket.localPort) { false }
        assertEquals(Ps5Wake.Power.RESTING, wake.power())
        assertEquals(0, it.calls())
        assertTrue(wake.wake(8000))
        assertEquals(1, it.calls())
        assertTrue("client-type:vr\nauth-type:R\nmodel:w\napp-type:r\n" in it.heard.first { t -> t.startsWith("WAKEUP") })
    }

    @Test fun aConsoleThatStaysAsleepIsGivenUp() = Console(620,key = "1").use {
        assertFalse(Ps5Wake(here,keys,it.socket.localPort) { false }.wake(900))
        assertEquals(1, it.calls())
        // Nothing usable was stored: do not send a made-up key.
        assertFalse(Ps5Wake(here,ByteArray(32),it.socket.localPort) { false }.wake(900))
        assertEquals(1, it.calls())
    }

    @Test fun noAnswerIsNotTakenForSleep() = Console(0).use {
        assertEquals(Ps5Wake.Power.SILENT, Ps5Wake(here,keys,it.socket.localPort) { false }.power())
        assertEquals(0, it.calls())
    }

    @Test fun leavingEndsTheWaitAtOnce() = Console(620,key = "1").use {
        val start = System.nanoTime()
        assertFalse(Ps5Wake(here,keys,it.socket.localPort) { System.nanoTime()-start > 300_000_000 }.wake(20_000))
        assertTrue((System.nanoTime()-start)/1_000_000 < 2000)
    }

    @Test fun theListFollowsWhatEachConsoleSays() {
        val told = mutableListOf<String>()
        var rounds = 0
        var listed = 0
        Ps5Wake.watch(5000,10,{ rounds >= 3 },{ listOf("a","b") },
            { found -> if (++rounds == 1) { found("a",Ps5Answer(Ps5Wake.Power.RESTING)); found("c",null) } },
            { ++listed },{ Ps5Answer(if (it == "a") Ps5Wake.Power.ON else Ps5Wake.Power.SILENT) },
            { ip,said -> told += "$ip ${said.power}" })
        // "a" answered the first search, so it is not asked again; later it has been switched on.
        assertEquals(listOf("a RESTING","b SILENT","a ON","b SILENT"), told)
        assertEquals(2, listed)
        // It also ends by itself when the list is left open.
        var asked = 0
        Ps5Wake.watch(60,20,{ false },{ listOf("a") },{},{},{ ++asked; Ps5Answer(Ps5Wake.Power.ON) },{ _,_ -> })
        assertTrue(asked in 2..5)
    }

    @Test fun refusedUntilRemotePlayIsUp() {
        var starts = 0
        var stops = 0
        val open = { ++starts; true }
        val stop = { ++stops; Unit }
        assertTrue(Ps5Wake.persist(5000,{ false },{ if (starts < 3) -428 else 1 },open,stop,20))
        assertEquals(3, starts)
        assertEquals(2, stops)
        // A login code will not come by itself.
        starts = 0; stops = 0
        assertFalse(Ps5Wake.persist(5000,{ false },{ -402 },open,stop,20))
        assertEquals(1, starts)
        assertEquals(0, stops)
        // It never comes up.
        assertFalse(Ps5Wake.persist(200,{ false },{ -428 },open,stop,20))
        // The user left in the pause: no further attempt.
        starts = 0
        assertFalse(Ps5Wake.persist(5000,{ starts > 0 },{ -428 },open,stop,20))
        assertEquals(1, starts)
        assertFalse(Ps5Wake.persist(5000,{ false },{ 0 },{ false },stop,20))
    }
}
