package org.vrpassthroughplayer.plugin

import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Where a console can be reached: an IPv4 or IPv6 address, or a domain name that leads to one. The page
 * it is typed on has the same rules in ps5_address.gd and writes every address down in one way.
 */
internal object Ps5Address {
    private val LABEL = Regex("[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?")
    private val ENDING = Regex("[a-z][a-z0-9-]*[a-z0-9]")
    private val GROUP = Regex("[0-9a-f]{1,4}")

    private fun octets(text: String): List<Int>? = text.split('.').takeIf { it.size == 4 }
        ?.map { s -> s.toIntOrNull()?.takeIf { it in 0..255 && it.toString() == s } ?: return null }

    /** The eight numbers of an IPv6 address, written out or with a gap. */
    private fun groups(text: String): List<Int>? {
        val halves = text.split("::")
        if (halves.size > 2) return null
        val sides = halves.map { half ->
            if (half.isEmpty()) emptyList()
            else half.split(':').map { if (GROUP.matches(it)) it.toInt(16) else return null }
        }
        if (sides.size == 1) return sides[0].takeIf { it.size == 8 }
        val gap = 8 - sides[0].size - sides[1].size
        return if (gap < 1) null else sides[0] + List(gap) { 0 } + sides[1]
    }

    /** In one of the ranges a home network uses. */
    fun home(text: String): Boolean {
        val (a,b) = octets(text) ?: return false
        return a == 10 || a == 172 && b in 16..31 || a == 192 && b == 168
    }

    fun v4(text: String): Boolean {
        val (a,b) = octets(text) ?: return false
        return a in 1..223 && a != 127 && !(a == 169 && b == 254)
    }

    /** Not this device (::1), nor one that only counts on a single network card (fe80) or for a group (ff). */
    private fun v6(text: String): Boolean {
        val first = groups(text)?.first() ?: return false
        return first != 0 && first and 0xffc0 != 0xfe80 && first and 0xff00 != 0xff00
    }

    /** A name on its own, without a dot, is none: those are names of this app's own storage too. */
    fun named(text: String): Boolean {
        val labels = text.split('.')
        return text.length <= 253 && labels.size > 1 && labels.all(LABEL::matches) && ENDING.matches(labels.last())
    }

    fun valid(text: String): Boolean = v4(text) || v6(text) || named(text)

    /** All addresses behind [text], none for an unknown name, IPv4 first: a PS5 may wake up at an IPv6 address
     *  of its own, but refuses the stream there. Looking a name up is given up after [limitMs]. */
    fun all(text: String, limitMs: Long = 5000,
            names: (String) -> Array<InetAddress> = InetAddress::getAllByName): List<InetAddress> {
        if (!valid(text)) return emptyList()
        if (!named(text)) return listOf(InetAddress.getByName(text))
        var found: List<InetAddress> = emptyList()
        // The system has no limit of its own, and the list of consoles waits for this.
        val search = Thread({ found = runCatching { names(text).toList() }.getOrDefault(emptyList()) },"PS5-name")
        search.isDaemon = true
        search.start()
        search.join(limitMs)
        if (search.isAlive) return emptyList()
        return found.filter { !it.isAnyLocalAddress && !it.isLoopbackAddress && !it.isLinkLocalAddress && !it.isMulticastAddress }
            .sortedBy { it is Inet6Address }.take(4)
    }

    /**
     * The address to use now. A name can have an IPv4 address that does not lead home beside an IPv6 one that
     * is passed on: the one where the console [answers] is taken, else one that is [open], else the first.
     */
    fun pick(all: List<InetAddress>, answers: (InetAddress) -> Boolean,
             open: (InetAddress) -> Boolean = ::listens): InetAddress? =
        if (all.size < 2) all.firstOrNull() else all.firstOrNull(answers) ?: all.firstOrNull(open) ?: all.first()

    /** Some routers let the stream through but not the question whether the console is on. */
    private fun listens(address: InetAddress): Boolean =
        runCatching { Socket().use { it.connect(InetSocketAddress(address,9295),1500) } }.isSuccess
}
