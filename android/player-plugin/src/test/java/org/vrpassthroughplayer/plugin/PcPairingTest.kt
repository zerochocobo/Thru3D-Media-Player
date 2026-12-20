package org.vrpassthroughplayer.plugin

import java.net.SocketTimeoutException
import javax.net.ssl.SSLHandshakeException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class PcPairingTest {
    private val uid = "110a4f48-28ac-4ef6-9c32-50b1fd80f31b"
    private val noWait = { fail("Unexpected retry") }
    private fun info(id: String = uid, status: String = "1") =
        JSONObject().put("uniqueid", id).put("PairStatus",status)

    private fun problem(code: String, run: () -> Unit) {
        assertEquals(code, assertThrows(PcProblem::class.java) { run() }.code)
    }

    @Test fun separateNewIdentitiesAndPreserveOldRecordUntilVerified() {
        val first = PcHost("192.168.1.5",47989).identity
        val next = PcHost("192.168.1.5",47989).identity
        assertNotEquals(first.getString("id"), next.getString("id"))
        assertTrue(first.getString("id").matches(Regex("[0-9a-f]{16}")))
        assertSame(first, PcHost("192.168.1.5",47989,first).identity)
    }

    @Test fun transientVerificationOnlyResumesOnRetryOfSamePc() {
        val ip = "192.168.1.5"
        val host = PcHost(ip,47989)
        val tls = PcPairing.failure(SSLHandshakeException("test"))
        assertNull(host.pendingVerification(tls))
        // Only a completed PIN exchange sets peer. No authenticated UID yet.
        host.identity.put("peer","paired-certificate")
        val pending = host.pendingVerification(tls)!!
        for (op in listOf("pair","repair","scan","forget","stop","start","quit")) {
            assertNull(pending.forRetry(op,ip,47989))
        }
        assertNull(pending.forRetry("probe","192.168.1.6",47989))
        assertNull(pending.forRetry("probe",ip,48000))
        val retry = PcHost(ip,47989,pending=pending.forRetry("probe",ip,47989))
        assertSame(host.identity,retry.identity)
        assertThrows(IllegalStateException::class.java) { retry.pair("0000") }
        assertNotNull(retry.pendingVerification(PcProblem("network")))
        for (code in listOf("identity","unpaired","pin_error","protocol","cancelled","storage")) {
            assertNull(retry.pendingVerification(PcProblem(code)))
        }
        assertNull(PcHost(ip,47989,host.identity).pendingVerification(tls))
        retry.identity.put("uid",uid)
        assertNull(retry.pendingVerification(tls))
        retry.identity.remove("uid")
        retry.abortRequest()
        assertNull(retry.pendingVerification(tls))
    }

    @Test fun reportOnlyKnownHandshakeCauses() {
        val secret = "192.168.1.5/?pin=1234"
        fun detail(text: String) = PcPairing.tlsDetail(SSLHandshakeException(secret).apply {
            initCause(javax.net.ssl.SSLProtocolException("$text $secret"))
        })
        assertEquals("internal_error",detail("TLSV1_ALERT_INTERNAL_ERROR"))
        assertEquals("internal_error",detail("Received fatal alert: internal_error"))
        assertEquals("certificate_required",detail("SSL alert number 116"))
        assertEquals("unknown_ca",detail("tlsv1 alert unknown ca"))
        assertEquals("reset",detail("Connection reset by peer"))
        assertEquals("other",detail("some certificate or URL"))
    }

    @Test fun verifiedUidComesFromPinnedConnection() {
        val reply = info()
        assertSame(reply, PcPairing.verify(null,noWait) { reply })
        assertSame(reply, PcPairing.verify(uid.uppercase(),noWait) { reply })
        problem("identity") { PcPairing.verify("another-host",noWait) { reply } }
        problem("identity") { PcPairing.verify("CaseSensitive",noWait) { info("casesensitive") } }
        problem("protocol") { PcPairing.verify(null,noWait) { info("") } }
        problem("protocol") { PcPairing.verify(uid,noWait) { info().apply { remove("PairStatus") } } }
    }

    @Test fun revokedAuthorizationOnPinnedConnection() {
        for (source in listOf("http","xml")) {
            PcPairing.checkStatus(401,false,source)
            PcPairing.checkStatus(200,true,source)
            problem("unpaired") { PcPairing.checkStatus(401,true,source) }
        }
        var calls = 0
        problem("unpaired") { PcPairing.verify(uid,noWait) { calls++; info(status="0") } }
        assertEquals(1,calls)
    }

    @Test fun transientAuthorizationAndNetworkErrorsAfterPinRetryOnlyTheRead() {
        for (error in listOf(PcProblem("unpaired"),SocketTimeoutException(),SSLHandshakeException("transient"))) {
            var calls = 0
            var waits = 0
            val reply = info()
            assertSame(reply, PcPairing.verify(null,{ waits++ }) {
                if (++calls == 1) throw error
                reply
            })
            assertEquals(2,calls)
            assertEquals(1,waits)
        }
        var calls = 0
        problem("unpaired") { PcPairing.verify(null,{}) { calls++; info(status="0") } }
        assertEquals(2,calls)
        calls = 0
        problem("cancelled") {
            PcPairing.verify(null,{ throw PcProblem("cancelled") }) { calls++; info(status="0") }
        }
        assertEquals(1,calls)
    }

    @Test fun neverRetryPinMismatchCancellationOrMalformedReplies() {
        for (reason in listOf("identity","pin_error","cancelled","protocol")) {
            var calls = 0
            problem(reason) { PcPairing.verify(null,noWait) { calls++; throw PcProblem(reason) } }
            assertEquals(1,calls)
        }
        assertEquals("tls",PcPairing.failure(SSLHandshakeException("failure")).code)
        assertEquals("network",PcPairing.failure(SocketTimeoutException()).code)
    }
}
