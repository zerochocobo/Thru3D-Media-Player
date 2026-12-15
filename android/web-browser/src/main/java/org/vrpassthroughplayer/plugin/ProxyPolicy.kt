package org.vrpassthroughplayer.plugin

import java.net.HttpURLConnection
import java.net.IDN
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URL

/** An HTTP forward proxy, fixed for the lifetime of an application process.
 * Match target hostnames as written. Never resolve an internet name just to decide its route. */
class ProxyPolicy private constructor(
    val host: String, val port: Int, val bypassLan: Boolean, private val exclusions: List<String>
) {
    val enabled = host.isNotEmpty()
    val url = if (enabled) "http://" + bracket(host) + ":" + port else ""
    private val proxy by lazy {
        Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved(host, port))
    }
    private val excluded = exclusions.filterNot { '/' in it }.toSet()
    private val networks = exclusions.filter { '/' in it }.map(::Network)
    private class Network(rule: String) {
        private val bytes = requireNotNull(literal(rule.substringBefore('/'))).address
        private val prefix = rule.substringAfter('/').toInt()
        fun contains(ip: ByteArray): Boolean {
            if (ip.size != bytes.size) return false
            for (i in 0 until (prefix + 7) / 8) {
                val mask = 0xff shl (8 - (prefix - i * 8).coerceAtMost(8))
                if ((ip[i].toInt() xor bytes[i].toInt()) and mask != 0) return false
            }
            return true
        }
    }

    val geckoBypass = (listOf("localhost", "127.0.0.0/8", "[::1]") +
        if (bypassLan) listOf("<local>", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
            "169.254.0.0/16", "[fc00::]/7", "[fe80::]/10") + LOCAL_DOMAINS else emptyList())
        .plus(exclusions.map { bracket(it.substringBefore('/')) + it.dropWhile { c -> c != '/' } })
        .joinToString(",")
    val pythonBypass = (listOf("localhost", "127.0.0.1", "::1") +
        (if (bypassLan) LOCAL_DOMAINS else emptyList()) + exclusions).joinToString(",")

    /** null preserves the platform's default selection. Explicit exclusions bypass even a Wi-Fi proxy. */
    fun proxyFor(target: URL): Proxy? {
        if (target.protocol != "http" && target.protocol != "https") return null
        val name = target.host.removeSurrounding("[", "]").trimEnd('.').lowercase()
        if (name == "localhost" || name.endsWith(".localhost")) return Proxy.NO_PROXY
        val ip = literal(name)
        if (ip != null && (ip.isLoopbackAddress || ip.isAnyLocalAddress)) return Proxy.NO_PROXY
        if (!enabled) return null
        if (ip != null) {
            if (bypassLan && (ip.isSiteLocalAddress || ip.isLinkLocalAddress ||
                    (ip.address.size == 16 && (ip.address[0].toInt() and 0xfe) == 0xfc))) return Proxy.NO_PROXY
            if (ip.hostAddress in excluded || networks.any { it.contains(ip.address) }) return Proxy.NO_PROXY
        } else {
            val ascii = if (name.all { it.code < 128 }) name else runCatching { IDN.toASCII(name).lowercase() }.getOrDefault(name)
            if (bypassLan && ('.' !in ascii || LOCAL_DOMAINS.any { ascii == it || ascii.endsWith("." + it) })) return Proxy.NO_PROXY
            if (excluded.any { ascii == it || ascii.endsWith("." + it) }) return Proxy.NO_PROXY
        }
        return proxy
    }

    fun proxyUrlFor(location: String): String {
        if (!enabled || !(location.startsWith("http://", true) || location.startsWith("https://", true))) return ""
        // Malformed remote URLs should not accidentally opt out of the requested proxy.
        return if (runCatching { proxyFor(URL(location)) }.getOrNull() == Proxy.NO_PROXY) "" else url
    }

    /** Call again after each redirect. The caller owns redirect and credential handling. */
    fun openConnection(target: URL): HttpURLConnection {
        val route = proxyFor(target)
        return (if (route == null) target.openConnection() else target.openConnection(route)) as HttpURLConnection
    }

    companion object {
        private val LOCAL_DOMAINS = listOf("local", "lan", "home", "internal", "home.arpa")
        val DEFAULT = ProxyPolicy("", 0, true, emptyList())
        private fun bracket(host: String) = if (':' in host) "[$host]" else host
        private fun literal(name: String): InetAddress? {
            if (name.isEmpty()) return null
            if (':' in name) {
                if (!name.all { it in '0'..'9' || it in 'a'..'f' || it == ':' || it == '.' }) return null
            } else if (!name.all { it in '0'..'9' || it == '.' }) return null
            return runCatching { InetAddress.getByName(name) }.getOrNull()
        }

        internal fun normalizeHost(input: String): String {
            val raw = input.trim().lowercase()
            require(raw.length in 1..253 && raw.none { it.isISOControl() }) { "host" }
            if (':' in raw) {
                val name = raw.removeSurrounding("[", "]")
                val ip = literal(name) ?: throw IllegalArgumentException("host")
                return ip.hostAddress ?: throw IllegalArgumentException("host")
            }
            val ascii = runCatching { IDN.toASCII(raw, IDN.USE_STD3_ASCII_RULES).lowercase().removeSuffix(".") }
                .getOrElse { throw IllegalArgumentException("host") }
            require(ascii.length in 1..253 && ascii.split('.').all { it.length in 1..63 }) { "host" }
            if (ascii.all { it in '0'..'9' || it == '.' }) {
                val parts = ascii.split('.')
                require(parts.size == 4 && parts.all {
                    it.length <= 3 && (it.length == 1 || it[0] != '0') && it.toIntOrNull() in 0..255
                }) { "host" }
            }
            return ascii
        }

        internal fun exclusions(value: String): List<String> {
            require(value.length <= 1024) { "bypass" }
            val entries = value.split(Regex("[,，\\s]+")).filter(String::isNotEmpty)
            require(entries.size <= 32) { "bypass" }
            return entries.map {
                if ('/' in it) return@map normalizeNetwork(it)
                val name = if (it.startsWith("*.")) it.substring(2) else it.removePrefix(".")
                runCatching { normalizeHost(name) }.getOrElse { throw IllegalArgumentException("bypass") }
            }.distinct()
        }

        /** Accept network addresses only, so Gecko, the extractor and the player see the same range. */
        private fun normalizeNetwork(value: String): String {
            val host = runCatching { normalizeHost(value.substringBefore('/')) }.getOrNull()
                ?: throw IllegalArgumentException("bypass")
            val ip = literal(host) ?: throw IllegalArgumentException("bypass")
            val bits = value.substringAfter('/').toIntOrNull() ?: throw IllegalArgumentException("bypass")
            val bytes = ip.address
            require(bits in 1..bytes.size * 8 && value.substringAfter('/') == bits.toString()) { "bypass" }
            require(bytes.indices.all { i ->
                val hostBits = (8 + i * 8 - bits).coerceIn(0, 8)
                bytes[i].toInt() and ((1 shl hostBits) - 1) == 0
            }) { "bypass" }
            return "$host/$bits"
        }

        fun create(host: String, port: Int, bypassLan: Boolean = true, bypassHosts: String = ""): ProxyPolicy {
            require(port in 1..65535) { "port" }
            return ProxyPolicy(normalizeHost(host), port, bypassLan, exclusions(bypassHosts))
        }
    }
}
