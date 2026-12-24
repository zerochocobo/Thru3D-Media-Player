package org.vrpassthroughplayer.plugin

import java.io.InterruptedIOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.MulticastSocket
import java.net.NetworkInterface
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock

/** Finds a file server again by its name once its saved address leads nowhere (issue 32: the router had given
 * the NAS another address). Every way the LAN offers is asked at once: DNS, LLMNR, NetBIOS, the services the
 * server was listed by, and whoever has the SMB port open. An answer is only a hint. An address counts once
 * the server there states the wanted name itself, see [SmbIdentity]. Log lines never carry a name or address. */
internal object SmbLocate {
    /** [display]: the saved label, the name the server was listed by. [computer]: the name it gave itself
     * when it last worked, empty for older records. [avoid]: addresses that must not be the answer. */
    data class Wanted(val display: String, val computer: String, val port: Int, val avoid: Set<String>)
    class Found(val address: String, val computer: String)
    /** [named]: the source listed the server under exactly the wanted label. */
    class Hint(val address: InetAddress, val named: Boolean = false)
    /** [waited]: a search that has nothing else left ends without it. */
    class Source(val name: String, val waited: Boolean = true, val run: (emit: (Hint) -> Unit) -> Unit)

    private class Event(val source: String, val hint: Hint? = null, val address: String = "", val identity: SmbIdentity? = null)

    const val BUDGET_MS = 4000L
    private const val IDENTIFY_MS = 1500

    /** Null when nobody proves to be the wanted server in time, or [stop] turns true. */
    fun search(wanted: Wanted, sources: List<Source>, stop: () -> Boolean = { false }, budgetMs: Long = BUDGET_MS,
        reachable: (InetAddress) -> Boolean, identify: (String, Int, Int) -> SmbIdentity? = SmbIdentity::ask): Found? {
        val started = System.nanoTime()
        fun elapsed() = (System.nanoTime() - started) / 1_000_000
        val events = LinkedBlockingQueue<Event>()
        var pending = sources.count { it.waited }
        for (source in sources) daemon {
            runCatching { source.run { events.add(Event(source.name, hint = it)) } }
            if (source.waited) events.add(Event(source.name))
        }
        val origin = HashMap<String, String>()
        val named = HashSet<String>()
        val identities = HashMap<String, SmbIdentity>()
        fun match(address: String): Found? {
            val identity = identities[address] ?: return null
            val same = if (wanted.computer.isNotEmpty()) identity.named(wanted.computer)
                else address in named || identity.named(wanted.display)
            return if (same) Found(address, identity.computer) else null
        }
        try {
            while (pending > 0 && elapsed() < budgetMs && !stop()) {
                val event = events.poll(50, TimeUnit.MILLISECONDS) ?: continue
                val hint = event.hint
                val address = if (hint != null) hint.address.hostAddress.orEmpty() else event.address
                when {
                    hint != null -> {
                        if (address in wanted.avoid || !reachable(hint.address)) continue
                        if (hint.named) named.add(address)
                        if (address !in origin) {
                            origin[address] = event.source
                            pending++
                            daemon { events.add(Event(event.source, address = address, identity = identify(address, wanted.port, IDENTIFY_MS))) }
                        }
                    }
                    else -> { pending--; event.identity?.let { identities[address] = it } }
                }
                match(address)?.let {
                    SmbLanScan.log("smb move: found by ${origin[address]} after ${elapsed()} ms, ${origin.size} asked")
                    return it
                }
            }
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            throw InterruptedIOException("SMB connection cancelled")
        }
        if (!stop()) SmbLanScan.log("smb move: not found after ${elapsed()} ms, ${origin.size} asked, ${identities.size} gave a name")
        return null
    }

    /** What to ask on [lans]. [services] lists servers as (label, address), the way the user found them. */
    fun sources(wanted: Wanted, lans: List<NetworkInterface>, services: () -> List<Pair<String, String>>): List<Source> {
        val names = listOf(wanted.computer, wanted.display).mapNotNull(::hostName).distinctBy { it.lowercase() }
        return buildList {
            // A resolver without an answer can take far longer than the search.
            for (name in names) for (full in listOf(name, "$name.local"))
                add(Source("dns", waited = false) { emit -> InetAddress.getAllByName(full).forEach { emit(Hint(it)) } })
            if (names.isNotEmpty()) {
                add(Source("llmnr") { emit -> llmnr(names, lans) { emit(Hint(it)) } })
                add(Source("netbios") { emit -> netbios(names, lans) { emit(Hint(it)) } })
            }
            add(Source("service") { emit ->
                for ((label, address) in services()) if (label.equals(wanted.display, true)) emit(Hint(InetAddress.getByName(address), named = true))
            })
            if (wanted.port == 445) add(Source("scan") { emit -> SmbLanScan.hosts(lans, 1500).forEach { emit(Hint(InetAddress.getByName(it))) } })
        }
    }

    /** A saved password goes to nobody outside the home network, whatever an answer claims. */
    fun onLan(address: InetAddress, lans: List<NetworkInterface>): Boolean = address is Inet4Address && !address.isLoopbackAddress &&
        (address.isSiteLocalAddress || lans.any { lan -> lan.interfaceAddresses.any { own ->
            val prefix = own.networkPrefixLength.toInt()
            own.address is Inet4Address && prefix in 8..30 &&
                (bits(own.address) xor bits(address)) ushr (32 - prefix) == 0
        } })

    /** A label that can be asked for; "Anna's Mac" cannot. */
    fun hostName(label: String): String? = label.trim().removeSuffix(".local").takeIf {
        it.isNotEmpty() && it.toByteArray().size <= 63 && it.none { c -> c.isWhitespace() || c in "./\\:'\"" }
    }

    /** RFC 4795: the machine itself answers for its name, straight back to the asking port. */
    private fun llmnr(names: List<String>, lans: List<NetworkInterface>, emit: (InetAddress) -> Unit) = MulticastSocket().use { socket ->
        val group = InetSocketAddress(InetAddress.getByName("224.0.0.252"), 5355)
        runCatching { socket.timeToLive = 255 }
        val queries = names.mapIndexed { index, name -> hostQuery(0x4c00 + index, name) }
        ask(socket, emit, { reply -> hostAnswers(reply, 0x4c00 until 0x4c00 + names.size) }) {
            // A virtual adapter may refuse; the others still have to be asked.
            for (lan in lans) runCatching {
                socket.networkInterface = lan
                for (query in queries) socket.send(DatagramPacket(query, query.size, group))
            }
        }
    }

    private fun netbios(names: List<String>, lans: List<NetworkInterface>, emit: (InetAddress) -> Unit) = DatagramSocket().use { socket ->
        socket.broadcast = true
        val queries = names.mapIndexed { index, name -> SmbLanScan.nameRequest(0x5200 + index, name) }
        val targets = lans.flatMap { it.interfaceAddresses }.mapNotNull { it.broadcast }.distinct()
        ask(socket, emit, { reply -> SmbLanScan.nameAnswers(reply, 0x5200 until 0x5200 + names.size) }) {
            for (target in targets) for (query in queries) runCatching { socket.send(DatagramPacket(query, query.size, target, 137)) }
        }
    }

    /** Sends twice, UDP on Wi-Fi gets lost, and listens for a second and a half in all. */
    private inline fun ask(socket: DatagramSocket, emit: (InetAddress) -> Unit, answers: (ByteArray) -> List<InetAddress>, send: () -> Unit) {
        val buffer = ByteArray(1500)
        for (listenMs in intArrayOf(400, 1100)) {
            send()
            val end = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(listenMs.toLong())
            while (true) {
                val left = TimeUnit.NANOSECONDS.toMillis(end - System.nanoTime()).toInt()
                if (left <= 0) break
                socket.soTimeout = left
                val packet = DatagramPacket(buffer, buffer.size)
                try { socket.receive(packet) } catch (_: SocketTimeoutException) { break }
                answers(buffer.copyOf(packet.length)).forEach(emit)
            }
        }
    }

    /** One A question; LLMNR shares DNS's format, all flags zero. */
    fun hostQuery(id: Int, name: String): ByteArray {
        val label = name.toByteArray()
        return byteArrayOf((id shr 8).toByte(), id.toByte(), 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, label.size.toByte()) + label + byteArrayOf(0, 0, 1, 0, 1)
    }

    fun hostAnswers(reply: ByteArray, ids: IntRange): List<InetAddress> =
        records(reply, ids, type = 1).filter { it.size == 4 }.map(InetAddress::getByAddress)

    /** Data of the [type] answers in a DNS shaped reply to one of [ids]; empty for anything malformed or refused. */
    fun records(reply: ByteArray, ids: IntRange, type: Int): List<ByteArray> {
        fun u8(at: Int) = reply[at].toInt() and 0xff
        fun u16(at: Int) = u8(at) shl 8 or u8(at + 1)
        fun afterName(from: Int): Int {
            var at = from
            while (at < reply.size) {
                val length = u8(at)
                if (length and 0xc0 == 0xc0) return at + 2
                at += 1 + length
                if (length == 0) return at
            }
            return reply.size
        }
        if (reply.size < 12 || u16(0) !in ids || u8(2) and 0x80 == 0 || u8(3) and 0x0f != 0) return emptyList()
        var at = 12
        repeat(u16(4)) { at = afterName(at) + 4 }
        val found = mutableListOf<ByteArray>()
        repeat(u16(6)) {
            at = afterName(at)
            if (at + 10 > reply.size) return found
            val length = u16(at + 8)
            if (at + 10 + length > reply.size) return found
            if (u16(at) == type) found.add(reply.copyOfRange(at + 10, at + 10 + length))
            at += 10 + length
        }
        return found
    }

    private fun bits(address: InetAddress): Int = address.address.fold(0) { all, byte -> all shl 8 or (byte.toInt() and 0xff) }
    /** Nothing here may take the app down: an exception nobody catches on a thread ends it on Android. */
    internal fun daemon(run: () -> Unit) = Thread({ runCatching(run) }, "QuestSmbLocate").apply { isDaemon = true }.start()
}

/** Where a server saved by its IP address and a name is now. All connections to one saved server share this,
 * so listing, playback and thumbnails move together and only one of them searches. A server saved by a name,
 * or by an address the user typed without naming it, has none and connects exactly as saved. */
internal class SmbHome private constructor(address: String, private val port: Int, private val label: String, @Volatile var computer: String,
    private val find: (SmbLocate.Wanted, stop: () -> Boolean) -> SmbLocate.Found?,
    private val knock: (Socket, String, Int, Int) -> Unit) {
    private val known = ConcurrentHashMap.newKeySet<String>().apply { add(address) }
    private val turn = ReentrantLock()
    private var checked = 0L
    private var saved = address
    @Volatile private var working = false
    /** The address to use, which may already differ from the saved one. */
    @Volatile var current = address; private set

    fun owns(address: String) = address in known

    /** The address has just served a read. Until a connection breaks, nothing is asked or waited for. */
    fun proven() { working = true }
    fun doubt() { working = false }

    /** [quick]: a thumbnail has no time to look around. */
    fun address(quick: Boolean): String {
        if (quick || working) return current
        try { turn.lockInterruptibly() } catch (_: InterruptedException) { cancelled() }
        try {
            if (checked != 0L && (System.nanoTime() - checked) / 1_000_000 < KEEP_MS) return current
            // Whatever goes wrong in here, the connection is made the way it always was.
            val found = try { look() } catch (error: InterruptedIOException) { throw error } catch (error: Exception) {
                SmbLanScan.log("smb move: search failed ${error.javaClass.simpleName}")
                null
            }
            found?.let { known.add(it.address); computer = it.computer; current = it.address }
            checked = System.nanoTime()
            return current
        } finally { turn.unlock() }
    }

    /** The saved address first. It keeps its chance while the search runs: a NAS may only be waking up. */
    private fun look(): SmbLocate.Found? {
        val old = current
        val answer = LinkedBlockingQueue<Boolean>()
        val answered = java.util.concurrent.atomic.AtomicBoolean()
        val socket = Socket()
        SmbLocate.daemon {
            val ok = runCatching { knock(socket, old, port, KNOCK_MS) }.isSuccess
            answered.set(ok); answer.add(ok)
        }
        try {
            if (answer.poll(HEAD_START_MS, TimeUnit.MILLISECONDS) == true) return null
            SmbLanScan.log("smb move: saved address silent, searching")
            val found = find(SmbLocate.Wanted(label, computer, port, setOf(old)), answered::get) ?: return null
            // The network works by now, so ask the old address once more: a server with two network ports
            // carries its name at both, and the one the user saved stays in use as long as it answers.
            val back = answered.get() || runCatching { Socket().use { knock(it, old, port, LAST_CHANCE_MS) } }.isSuccess
            if (Thread.currentThread().isInterrupted) cancelled()
            if (back) SmbLanScan.log("smb move: saved address is back")
            return if (back) null else found
        } catch (_: InterruptedException) { cancelled() }
        finally { runCatching { socket.close() } }
    }

    /** The new address, once: after it has really served something, so a wrong lead never reaches the settings. */
    @Synchronized fun move(): Pair<String, String>? {
        val now = current
        return if (now == saved) null else (saved to now).also { saved = now }
    }

    private fun cancelled(): Nothing { Thread.currentThread().interrupt(); throw InterruptedIOException("SMB connection cancelled") }

    companion object {
        private const val HEAD_START_MS = 1200L
        private const val KNOCK_MS = 5000
        private const val LAST_CHANCE_MS = 1000
        private const val KEEP_MS = 30_000L
        private val IP = Regex("""\d{1,3}(\.\d{1,3}){3}""")

        fun of(server: String, name: String, computer: String, find: (SmbLocate.Wanted, () -> Boolean) -> SmbLocate.Found?,
            knock: (Socket, String, Int, Int) -> Unit = { socket, address, port, ms -> socket.connect(InetSocketAddress(address, port), ms) }): SmbHome? {
            val host = SmbNames.host(server)
            if (!IP.matches(host) || name.isBlank() || SmbNames.literal(SmbNames.host(name.trim()))) return null
            return SmbHome(host, SmbNames.port(server), name.trim(), computer, find, knock)
        }
    }
}
