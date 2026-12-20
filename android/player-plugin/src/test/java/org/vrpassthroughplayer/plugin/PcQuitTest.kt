package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.SocketTimeoutException

class PcQuitTest {
    private fun info(id: String) = JSONObject().put("currentgame", id)
    private fun reply(value: String = "1") = JSONObject().put("cancel", value)
    private fun problem(code: String, run: () -> Unit) {
        assertEquals(code, assertThrows(PcProblem::class.java) { run() }.code)
    }

    @Test fun onlyTheConfirmedStreamOrAppListCanSupplyTheTarget() {
        val status = JSONObject().put("ip","192.168.1.7").put("port",48000)
            .put("epoch",7).put("running",42)
        for (state in listOf("playing","apps")) {
            status.put("state",state)
            val target = PcQuit.target(status,7,7)!!
            assertEquals("192.168.1.7",target.getString("ip"))
            assertEquals(48000,target.getInt("port"))
            assertEquals(42,target.getInt("app"))
            assertNull(PcQuit.target(status,7,6))
            assertNull(PcQuit.target(status,8,8))
        }
        for (state in listOf("checking","stopping","idle","error","pin")) {
            assertNull(PcQuit.target(status.put("state",state),7,7))
        }
        assertNull(PcQuit.target(status.put("state","apps").put("running",0),7,7))
        problem("unpaired") { PcHost("192.168.1.7",48000).quit(42) { true } }
    }

    @Test fun verifiesBeforeAndAfterExactlyOneCancel() {
        val calls = mutableListOf<String>()
        PcQuit.end(42, {
            calls.add("verify")
            info(if (calls.size == 1) "42" else "0")
        }) { calls.add("cancel"); reply() }
        assertEquals(listOf("verify","cancel","verify"), calls)
    }

    @Test fun neverCancelUnverifiedChangedOrEndedApps() {
        val unexpected = { error("Unexpected /cancel") }
        PcQuit.end(42, { info("0") }, unexpected)
        problem("busy") { PcQuit.end(42, { info("43") }, unexpected) }
        problem("identity") { PcQuit.end(42, { throw PcProblem("identity") }, unexpected) }
        problem("quit") { PcQuit.end(0, { info("42") }, unexpected) }
        for (bad in listOf(JSONObject(),info("bad"),info("-1"))) {
            problem("protocol") { PcQuit.end(42, { bad }, unexpected) }
        }
    }

    @Test fun neverAssumeSuccessOrRepeatAnAmbiguousRequest() {
        for (bad in listOf(JSONObject(),reply("0"),reply("invalid"))) {
            problem("quit") { PcQuit.end(42, { info("42") }) { bad } }
        }
        for (after in listOf(info("42"),info("43"),JSONObject())) {
            var requests = 0
            problem(if (after.has("currentgame")) "quit" else "protocol") {
                PcQuit.end(42, { if (requests == 0) info("42") else after }) { requests++; reply() }
            }
            assertEquals(1, requests)
        }
        var attempts = 0
        assertThrows(SocketTimeoutException::class.java) {
            PcQuit.end(42, { info("42") }) { attempts++; throw SocketTimeoutException() }
        }
        assertEquals(1, attempts)
    }
}
