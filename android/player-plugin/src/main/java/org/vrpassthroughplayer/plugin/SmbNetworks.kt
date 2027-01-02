package org.vrpassthroughplayer.plugin

import java.net.InetAddress
import java.net.NetworkInterface

/** Tells a computer that is switched off from one the headset cannot reach at all, by the words and the two addresses of a
 * connection that failed. */
internal object SmbNetworks {
    private val refused = Regex("failed to connect to [^ ]*/(\\d+\\.\\d+\\.\\d+\\.\\d+) \\(port 445\\) from [^ ]*/(\\d+\\.\\d+\\.\\d+\\.\\d+) ")

    /** [link] gives the prefix length of the headset's own address, null when it belongs to a VPN or is not known. */
    fun apart(message: String, link: (String) -> Int? = ::prefix): Boolean {
        val (server, headset) = refused.find(message)?.destructured ?: return false
        val there = home(server) ?: return false
        val here = home(headset) ?: return false
        val bits = link(headset)?.takeIf { it in 8..30 } ?: return false
        return (there xor here) ushr (32 - bits) != 0
    }

    /** XPA4UJ6D, X7AVUWXU: nothing at that address takes the connection: switched off, asleep, or living at another
     * address now. A refusal is an answer, and a headset without a network is its own trouble. */
    fun silent(message: String): Boolean = tried.find(message)?.groupValues?.get(1)?.let {
        it.isEmpty() || "EHOSTUNREACH" in it || "ETIMEDOUT" in it
    } ?: false
    private val tried = Regex("failed to connect to [^ ]+ \\(port 445\\)(?: from [^ ]+ \\(port \\d+\\))? after \\d+ms(.*)$")

    /** A private IPv4 address as a number. An office may route between two of those, so this only explains a connection that failed. */
    private fun home(address: String): Int? {
        val parts = address.split('.').map { it.toIntOrNull()?.takeIf { part -> part in 0..255 } ?: return null }
        val own = parts[0] == 10 || parts[0] == 192 && parts[1] == 168 || parts[0] == 172 && parts[1] in 16..31
        return if (own) parts.fold(0) { value, part -> (value shl 8) or part } else null
    }

    private fun prefix(address: String): Int? = runCatching {
        val own = InetAddress.getByName(address)
        val face = NetworkInterface.getByInetAddress(own) ?: return null
        if (face.isPointToPoint || face.isVirtual) return null
        face.interfaceAddresses.firstOrNull { it.address == own }?.networkPrefixLength?.toInt()
    }.getOrNull()
}
