package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.InetAddress
import java.net.Socket

class CastTrailTest {
    private val peer = "127.0.0.1"
    private fun exported(trail: CastTrail) = DiagnosticLogs.redact(trail.section())

    @Test fun saysWhenReceptionWasNeverTurnedOn() {
        assertTrue(CastTrail().section().contains("(cast reception was not turned on)"))
    }

    @Test fun selfRepeatingTrafficIsCountedAndDoesNotPushOutTheAttempt() {
        var clock = 0L
        val trail = CastTrail { ++clock }
        trail.add("receive on")
        trail.from("192.168.1.20", "Play")
        repeat(5000) { trail.seen("192.168.1.20", "description", "okhttp/4.12.0"); trail.seen("192.168.1.30", "search") }
        repeat(3000) { trail.from("192.168.1.20", "refused GetVolume: 402 Invalid Args", repeats = true); trail.from("192.168.1.20", "refused GetMute: 402 Invalid Args", repeats = true) }
        val text = exported(trail)
        assertTrue(text, text.contains("receive on") && text.contains("dlna sender 1: Play"))
        assertTrue(text, text.contains("dlna sender 1: description=5000 ") && text.contains("agent=okhttp/4.12.0"))
        assertTrue(text, text.contains("dlna sender 2: search=5000 "))
        assertTrue(text, text.contains("refused GetVolume: 402 Invalid Args (3000 times, last "))
        assertFalse("addresses stay out of the log", text.contains("192.168."))
    }

    @Test fun turningReceptionOffAndOnKeepsTheirOrder() {
        val trail = CastTrail()
        for (word in listOf("on", "off", "on")) trail.add("receive $word")
        assertEquals(listOf("on", "off", "on"), Regex("receive (\\w+)").findAll(trail.section()).map { it.groupValues[1] }.toList())
    }

    @Test fun bounded() {
        val trail = CastTrail()
        repeat(1000) { trail.add("line $it"); trail.seen("10.0.${it / 250}.${it % 250}", "search") }
        val rows = trail.section().lines()
        assertEquals(200, rows.count { it.contains(" line ") }); assertEquals(32, rows.count { it.startsWith("dlna sender") })
        assertTrue(rows.any { it.endsWith("line 999") })
        trail.from("172.16.0.9", "Play")
        assertTrue(trail.section().contains("dlna sender ?: Play"))
    }

    @Test fun mirrorStateIsReadWhenTheLogIsTakenAndMayFail() {
        val trail = CastTrail(); trail.add("receive on")
        trail.live = { "airplay mirror video_packets=0" }
        assertTrue(trail.section().endsWith("now airplay mirror video_packets=0\n"))
        trail.live = { error("closing") }
        assertFalse(trail.section().contains("now "))
    }

    @Test fun addressShapeNamesTheKindAndNeverTheAddress() {
        assertEquals("address=http host=lan ext=mp4 length=46", CastTrail.shape("http://192.168.0.5/private-title.mp4?token=abc"))
        assertTrue(CastTrail.shape("https://cdn.example.com/a/secret.m3u8").startsWith("address=https host=internet ext=m3u8"))
        assertTrue(CastTrail.shape("http://127.0.0.1:9978/proxy").startsWith("address=http host=loopback ext=none"))
        assertEquals("address=empty", CastTrail.shape(""))
        assertTrue(CastTrail.shape("http://bad host/中文.mp4").startsWith("address=unreadable"))
        assertTrue(CastTrail.shape("file:///sdcard/a.mp4").startsWith("address=file host=none ext=mp4"))
    }

    @Test fun rendererRecordsHowAnOfferEnded() {
        var clock = 0L
        val trail = CastTrail()
        val r = DlnaRenderer(trail) { clock }
        fun set() = r.action("AVTransport", "SetAVTransportURI", mapOf("InstanceID" to "0", "CurrentURI" to "http://192.168.0.5/a.mp4"), peer)
        fun play() = r.action("AVTransport", "Play", mapOf("InstanceID" to "0", "Speed" to "1"), peer)
        set(); clock += 60000; r.poll()
        assertTrue(trail.section().contains("dlna offer 1 expired: the sender never sent Play"))
        set(); play(); clock += 60000; r.poll()
        assertTrue(trail.section().contains("dlna offer 2 expired: not opened in the headset"))
        set(); play(); r.accept(3)
        r.publish(JSONObject().put("token", 3).put("state", "PLAYING"))
        r.publish(JSONObject().put("token", 3).put("state", "STOPPED").put("error", true))
        repeat(3) { r.publish(JSONObject().put("token", 3).put("state", "STOPPED").put("error", true)) }
        r.finish(3)
        assertEquals(listOf("offer 3 opened in the player", "player playing", "player failed", "offer 3 ended"),
            trail.section().lines().mapNotNull { it.substringAfter(" dlna ", "").ifEmpty { null } }.takeLast(4))
    }

    @Test fun receiverRecordsAWholeAttemptOverHttp() {
        val trail = CastTrail()
        val receiver = DlnaReceiver("uuid:test", renderer = DlnaRenderer(trail = trail), trail = trail)
        try {
            receiver.start(InetAddress.getByName(peer), discovery = false)
            val limit = System.currentTimeMillis() + 5000
            while (receiver.port == 0 && System.currentTimeMillis() < limit) Thread.sleep(10)
            fun send(text: String): String = Socket(peer, receiver.port).use { it.soTimeout = 5000
                it.getOutputStream().write(text.toByteArray()); it.getOutputStream().flush(); it.getInputStream().readBytes().toString(Charsets.UTF_8) }
            fun soap(action: String, args: String): String {
                val type = DlnaReceiver.serviceType("AVTransport")
                val body = DlnaReceiver.envelope("<u:$action xmlns:u=\"$type\"><InstanceID>0</InstanceID>$args</u:$action>")
                return send("POST /AVTransport/control HTTP/1.1\r\nUSER-AGENT: TestSender/1.0\r\nSOAPACTION: \"$type#$action\"\r\nCONTENT-LENGTH: ${body.toByteArray().size}\r\n\r\n$body")
            }
            assertTrue(send("GET /device.xml HTTP/1.1\r\nUSER-AGENT: TestSender/1.0\r\n\r\n").startsWith("HTTP/1.1 200"))
            assertTrue(soap("SetAVTransportURI", "<CurrentURI>http://127.0.0.1/secret-title.mp4</CurrentURI>").startsWith("HTTP/1.1 500"))
            assertTrue(soap("SetAVTransportURI", "<CurrentURI>http://192.168.0.5/secret-title.mp4</CurrentURI>").startsWith("HTTP/1.1 200"))
            assertTrue(soap("Play", "<Speed>1</Speed>").startsWith("HTTP/1.1 200"))
            assertTrue(soap("GetTransportInfo", "").startsWith("HTTP/1.1 200"))
            send("nonsense\r\n\r\n")
            val text = exported(trail)
            assertTrue(text, text.contains("dlna sender 1: broken=1 description=1 poll=1 "))
            assertTrue(text, text.contains("agent=TestSender/1.0"))
            assertTrue(text, text.contains("dlna sender 1: SetAVTransportURI address=http host=loopback ext=mp4"))
            assertTrue(text, text.contains("dlna sender 1: refused SetAVTransportURI: 716 Resource not found"))
            assertTrue(text, text.contains("dlna sender 1: SetAVTransportURI address=http host=lan ext=mp4"))
            assertTrue(text, text.contains("dlna sender 1: Play"))
            for (secret in listOf("secret-title", "192.168.0.5", peer)) assertFalse(text, text.contains(secret))
        } finally { receiver.close() }
        assertTrue(trail.section().contains("dlna stopped"))
    }
}
