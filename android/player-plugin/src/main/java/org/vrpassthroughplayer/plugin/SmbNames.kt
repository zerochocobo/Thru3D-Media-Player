package org.vrpassthroughplayer.plugin

import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import org.codelibs.jcifs.smb.Address
import org.codelibs.jcifs.smb.Configuration
import org.codelibs.jcifs.smb.NameServiceClient
import org.codelibs.jcifs.smb.context.BaseContext

/** A computer name can stand for several addresses: IPv6 ones, virtual adapters, stale records. JCIFS tries
 * them one after another, a whole connect timeout each (TRUYX4PC: eight dead ones, 40 s, long after the menu
 * gave up at 25 s, and every refresh began again at the first). Knock on all of them together and hand JCIFS
 * only those that answered. An IP address, or a name with one address, goes through untouched, except the
 * address of a server that [home] follows when it moves.
 *
 * [loginDomain] is what JCIFS takes for a company domain: "outlook.com" of a Microsoft account typed as
 * name@outlook.com. It looks for that domain's controller before it goes to the server itself, and the mail
 * service's eight public addresses never answer SMB: 40 s (TRUYX4PC, 2GBYP8MC). A controller is on the
 * local network or a VPN, so a login domain with public addresses only is treated as having none.
 *
 * Log lines carry counts, address kinds and times, never a name or an address. */
internal class SmbNames(private val base: NameServiceClient, server: String, private val timeoutMs: Int,
    private val preview: Boolean = false, private val home: SmbHome? = null, internal val loginDomain: String = "",
    private val connect: (Socket, InetAddress, Int, Int) -> Unit = { socket, address, port, ms -> socket.connect(InetSocketAddress(address, port), ms) },
) : NameServiceClient by base {
    /** The saved server's own name led nowhere: not found, or none of its addresses answered. */
    class Unanswered(message: String) : UnknownHostException(message)

    private class Result(val index: Int, val ok: Boolean, val text: String)
    private class Chosen(val name: String, val addresses: Array<Address>, val at: Long)

    private val host = host(server)
    private val port = port(server)
    @Volatile private var chosen: Chosen? = null

    override fun getAllByName(name: String, possibleNTDomainOrWorkgroup: Boolean): Array<Address> {
        if (home?.owns(name) == true) home.address(preview).let { if (it != name) return base.getAllByName(it, possibleNTDomainOrWorkgroup) }
        chosen?.takeIf { it.name == name && elapsed(it.at) < KEEP_MS }?.let { return it.addresses.copyOf() }
        val own = name.equals(host, true)
        val started = System.nanoTime()
        val found = try { base.getAllByName(name, possibleNTDomainOrWorkgroup) } catch (error: UnknownHostException) {
            if (!own) throw error
            note("smb name: not found after ${elapsed(started)} ms")
            throw Unanswered("SMB server name not found").apply { initCause(error) }
        }
        val inet = found.map { runCatching { it.toInetAddress() }.getOrNull() }
        if (!own && loginDomain.isNotEmpty() && name.equals(loginDomain, true) && inet.all { it != null && kind(it).endsWith("/public") }) {
            note("smb login domain: public addresses only, not contacted")
            throw UnknownHostException("No domain controller for the login domain")
        }
        val distinct = found.indices.filter { inet[it] != null }.distinctBy { inet[it]!!.hostAddress }.take(MAX_ADDRESSES)
        if (distinct.size < 2) {
            if (own) note("smb address: ${if (literal(name)) "ip" else "name"} ${inet.firstOrNull()?.let(::kind) ?: "unknown"}")
            return found
        }
        val key = name.lowercase()
        val last = lastGood[key]
        // The address that worked before first, otherwise the order the name service gave.
        val order = distinct.sortedBy { if (inet[it]!!.hostAddress == last) 0 else 1 }
        // A thumbnail opens a context of its own and has little time: go straight to the known one.
        if (preview && inet[order[0]]!!.hostAddress == last) return arrayOf(found[order[0]])
        val answered = race(order.map { inet[it]!! }, if (own) port else SMB_PORT)
        if (answered.isEmpty()) {
            lastGood.remove(key)
            throw if (own) Unanswered("SMB server name does not answer") else UnknownHostException("No address answered")
        }
        lastGood[key] = inet[order[answered[0]]]!!.hostAddress.orEmpty()
        return answered.map { found[order[it]] }.toTypedArray().also { chosen = Chosen(name, it, System.nanoTime()) }.copyOf()
    }

    /** Indices of [addresses] that accepted a connection, in the given order. Returns [GRACE_MS] after the
     * first success, so a healthy earlier address keeps its place, or once every one has failed. */
    private fun race(addresses: List<InetAddress>, port: Int): List<Int> {
        val started = System.nanoTime()
        val rounds = if (preview) 1 else ROUNDS
        val results = LinkedBlockingQueue<Result>()
        val open = ConcurrentLinkedQueue<Socket>()
        val done = java.util.concurrent.atomic.AtomicBoolean()
        addresses.forEachIndexed { index, address ->
            Thread({
                var text = "stopped"
                for (round in 1..rounds) {
                    if (done.get()) break
                    val at = System.nanoTime()
                    try {
                        Socket().use { socket ->
                            open.add(socket)
                            if (done.get()) return@use
                            connect(socket, address, port, timeoutMs)
                        }
                        if (!done.get()) results.add(Result(index, true, "ok ${elapsed(at)}"))
                        return@Thread
                    } catch (error: Exception) {
                        text = "${failure(error)} ${elapsed(at)}"
                        if (error is ConnectException && failure(error) == "refused") break // The machine is there; its SMB port is not.
                    }
                }
                results.add(Result(index, false, text))
            }, "QuestSmbName").apply { isDaemon = true }.start()
        }
        val outcome = arrayOfNulls<Result>(addresses.size)
        var firstMs = -1L
        try {
            var end = started + TimeUnit.MILLISECONDS.toNanos(rounds * timeoutMs + 1000L)
            repeat(addresses.size) {
                val result = results.poll((end - System.nanoTime()).coerceAtLeast(0), TimeUnit.NANOSECONDS) ?: return@repeat
                outcome[result.index] = result
                if (result.ok && firstMs < 0) {
                    firstMs = elapsed(started)
                    end = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(GRACE_MS)
                }
            }
        } catch (_: InterruptedException) {
            note("smb name: ${addresses.size} addresses, cancelled after ${elapsed(started)} ms")
            Thread.currentThread().interrupt()
            throw InterruptedIOException("SMB connection cancelled")
        } finally {
            done.set(true)
            open.forEach { runCatching { it.close() } }
        }
        val answered = outcome.indices.filter { outcome[it]?.ok == true }
        note("smb name: ${addresses.size} addresses, ${answered.size} answered" + (if (firstMs >= 0) ", first after $firstMs ms" else ", gave up after ${elapsed(started)} ms") +
            ": " + addresses.indices.joinToString(", ") { "${kind(addresses[it])} ${outcome[it]?.text ?: "waiting"}" })
        return answered
    }

    private fun note(line: String) { if (!preview) SmbLanScan.log(line) }

    companion object {
        private const val SMB_PORT = 445
        private const val MAX_ADDRESSES = 16
        /** A computer that is waking up misses the first knock; one address gets two tries as well. */
        private const val ROUNDS = 2
        private const val GRACE_MS = 150L
        private const val KEEP_MS = 30_000L
        private val lastGood = ConcurrentHashMap<String, String>()

        fun context(configuration: Configuration, server: String, preview: Boolean, home: SmbHome? = null, loginDomain: String = ""): BaseContext =
            NamedContext(configuration, server, preview, home, loginDomain)

        private fun elapsed(since: Long) = (System.nanoTime() - since) / 1_000_000

        /** "PC", "PC:4455/share", "192.168.1.2", "[fe80::1]/share". */
        fun host(server: String): String = server.substringBefore('/').let { if (it.startsWith('[')) it.substringBefore(']') + "]" else if (it.count { c -> c == ':' } == 1) it.substringBefore(':') else it }
        fun port(server: String): Int = server.substringBefore('/').removePrefix(host(server)).removePrefix(":").toIntOrNull() ?: SMB_PORT
        fun literal(name: String) = ':' in name || Regex("""\d{1,3}(\.\d{1,3}){3}""").matches(name)

        fun kind(address: InetAddress): String {
            val bytes = address.address
            val v4 = address is Inet4Address
            return (if (v4) "v4" else "v6") + when {
                address.isLoopbackAddress -> "/loopback"
                address.isLinkLocalAddress -> "/link"
                address.isSiteLocalAddress || !v4 && bytes[0].toInt() and 0xfe == 0xfc -> "/lan"
                v4 && bytes[0].toInt() == 100 && bytes[1].toInt() and 0xc0 == 0x40 -> "/shared"
                else -> "/public"
            }
        }

        private fun failure(error: Exception): String = when {
            error is SocketTimeoutException -> "timeout"
            error.message.orEmpty().contains("refused", true) -> "refused"
            error.message.orEmpty().contains("unreach", true) || error is java.net.NoRouteToHostException -> "unreachable"
            else -> error.javaClass.simpleName
        }
    }

    /** JCIFS asks its context for the name service on every new connection. */
    private class NamedContext(configuration: Configuration, server: String, preview: Boolean, home: SmbHome?, loginDomain: String) : BaseContext(configuration) {
        // Null while BaseContext's own constructor runs.
        private val names: NameServiceClient? = SmbNames(super.getNameServiceClient(), server, configuration.connTimeout, preview, home, loginDomain)
        override fun getNameServiceClient(): NameServiceClient? = names ?: super.getNameServiceClient()
    }
}

/** What SMB did this session, for the diagnostic log. Kept apart from logcat, which had dropped the whole
 * attempt by the time the log was sent (M8E6HHT4). Never pass a host, share, file or user name. */
internal class SmbTrail(private val now: () -> Long = System::currentTimeMillis) {
    private class Line(val first: Long, val text: String) { var last = first; var count = 1 }
    private val lines = java.util.ArrayDeque<Line>()

    @Synchronized fun add(text: String) {
        val at = now()
        lines.peekLast()?.takeIf { it.text == text }?.let { it.count++; it.last = at; return }
        lines.addLast(Line(at, text))
        while (lines.size > LINES) lines.removeFirst()
    }
    @Synchronized fun clear() = lines.clear()
    @Synchronized fun section(): String = if (lines.isEmpty()) "" else buildString {
        append("== SMB (this session, oldest first; no names or addresses) ==\n")
        lines.forEach {
            append(clock(it.first)).append(' ').append(it.text)
            if (it.count > 1) append(" (").append(it.count).append(" times, last ").append(clock(it.last)).append(')')
            append('\n')
        }
    }
    private fun clock(ms: Long) = java.text.SimpleDateFormat("HH:mm:ss.SSS", java.util.Locale.US).format(java.util.Date(ms))

    companion object { val shared = SmbTrail(); private const val LINES = 200 }
}
