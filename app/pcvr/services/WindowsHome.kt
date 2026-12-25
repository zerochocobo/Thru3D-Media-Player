package org.vrpassthroughplayer.plugin

import java.net.Inet4Address
import java.net.NetworkInterface
import org.json.JSONObject

/** Where a file server saved by its address is now, once that address leads nowhere, by the headset's own search.
 * Windows asks every name service itself when a name is looked up, so only that and the scan are needed here. */
internal object WindowsHome {
    private fun lans() = NetworkInterface.getNetworkInterfaces().toList().filter {
        it.isUp && !it.isLoopback && it.inetAddresses.toList().any { address -> address is Inet4Address }
    }

    fun find(q: JSONObject): JSONObject {
        val server = q.getString("host")
        val avoid = q.optJSONArray("avoid")?.let { rows -> (0 until rows.length()).map(rows::getString).toSet() }.orEmpty()
        val home = SmbHome.of(server, q.getString("name"), q.optString("computer"), { wanted, stop ->
            val lans = lans()
            // Another saved server is never this one, even if both still carry the maker's default name.
            SmbLocate.search(wanted.copy(avoid = wanted.avoid + avoid),
                SmbLocate.sources(wanted, lans) { emptyList() }.filter { it.name == "dns" || it.name == "scan" }, stop,
                reachable = { SmbLocate.onLan(it, lans) })
        }) ?: return JSONObject().put("host", server)
        val address = home.address(false)
        return JSONObject().put("host", address + server.removePrefix(SmbNames.host(server))).put("computer", home.computer)
    }

    /** The name a server gives itself, for finding it by later. No account is sent. */
    fun name(q: JSONObject): JSONObject = JSONObject().put("computer",
        SmbIdentity.ask(SmbNames.host(q.getString("host")), SmbNames.port(q.getString("host")), 2000)?.computer.orEmpty())
}
