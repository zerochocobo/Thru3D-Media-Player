package org.vrpassthroughplayer.plugin

import java.io.InterruptedIOException
import java.lang.reflect.Proxy
import java.net.ConnectException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.codelibs.jcifs.smb.Address
import org.codelibs.jcifs.smb.NameServiceClient
import org.codelibs.jcifs.smb.config.PropertyConfiguration
import org.codelibs.jcifs.smb.netbios.UniAddress
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class SmbNamesTest {
    private val log: MutableList<String> = Collections.synchronizedList(mutableListOf())
    private var previous: (String) -> Unit = {}
    @Before fun capture() { previous = SmbLanScan.log; SmbLanScan.log = { log.add(it) } }
    @After fun restore() { SmbLanScan.log = previous }

    private fun ip(text: String) = InetAddress.getByName(text)
    private fun service(vararg addresses: String, asked: AtomicInteger = AtomicInteger()): NameServiceClient =
        Proxy.newProxyInstance(javaClass.classLoader, arrayOf(NameServiceClient::class.java)) { _, method, _ ->
            check(method.name == "getAllByName") { method.name }
            asked.incrementAndGet()
            if (addresses.isEmpty()) throw UnknownHostException("PC-SECRET")
            Array<Address>(addresses.size) { UniAddress(ip(addresses[it])) }
        } as NameServiceClient
    private fun hosts(found: Array<Address>) = found.map { it.toInetAddress().hostAddress }

    @Test fun eightDeadAddressesDoNotHoldUpTheOneThatAnswers() {
        val dead = (1..8).map { "192.0.2.$it" }
        val tried = AtomicInteger()
        val names = SmbNames(service(*(dead + "192.168.1.9").toTypedArray()), "eight-dead/share", 5000) { socket, address, port, ms ->
            tried.incrementAndGet(); assertEquals(445, port)
            if (address.hostAddress != "192.168.1.9") { waitClosed(socket, ms); throw SocketTimeoutException("connect timed out") }
        }
        val started = System.nanoTime()
        assertEquals(listOf("192.168.1.9"), hosts(names.getAllByName("eight-dead", true)))
        assertTrue((System.nanoTime() - started) / 1_000_000 < 3000)
        assertEquals(9, tried.get())
        // The same context does not knock again for its next connection.
        assertEquals(listOf("192.168.1.9"), hosts(names.getAllByName("eight-dead", true)))
        assertEquals(9, tried.get())
        val line = log.single()
        assertTrue(line, line.startsWith("smb name: 9 addresses, 1 answered, first after ") && line.contains("v4/lan ok") && line.contains("v4/public waiting"))
        assertFalse(line, line.contains("192.") || line.contains("eight-dead"))
    }

    @Test fun healthyAddressesKeepTheOrderTheNameServiceGave() {
        val names = SmbNames(service("192.168.1.2", "192.168.1.3"), "ordered", 5000) { _, address, _, _ ->
            if (address.hostAddress == "192.168.1.2") Thread.sleep(40)
        }
        assertEquals(listOf("192.168.1.2", "192.168.1.3"), hosts(names.getAllByName("ordered", true)))
    }

    @Test fun theAddressThatWorkedLeadsNextTimeAndServesThumbnailsWithoutKnocking() {
        val first = SmbNames(service("192.168.2.2", "192.168.2.3"), "again", 5000) { _, address, _, _ ->
            if (address.hostAddress == "192.168.2.2") throw ConnectException("Connection refused")
        }
        assertEquals(listOf("192.168.2.3"), hosts(first.getAllByName("again", true)))
        val later = SmbNames(service("192.168.2.2", "192.168.2.3"), "again", 5000) { _, _, _, _ -> }
        assertEquals(listOf("192.168.2.3", "192.168.2.2"), hosts(later.getAllByName("AGAIN", true)))
        val preview = SmbNames(service("192.168.2.2", "192.168.2.3"), "again", 750, preview = true) { _, _, _, _ -> fail("knocked") }
        assertEquals(listOf("192.168.2.3"), hosts(preview.getAllByName("again", true)))
    }

    @Test fun aNameThatLeadsNowhereIsNamedAndNeverAsksForCredentialsOrAReplay() {
        val tries = AtomicInteger()
        val silent = SmbNames(service("192.0.2.1", "192.0.2.2"), "silent", 50) { _, _, _, _ -> tries.incrementAndGet(); throw SocketTimeoutException() }
        val none = assertThrows(SmbNames.Unanswered::class.java) { silent.getAllByName("silent", true) }
        assertEquals(4, tries.get()) // Two tries each, as one address had.
        val missing = assertThrows(SmbNames.Unanswered::class.java) { SmbNames(service(), "missing", 50).getAllByName("missing", true) }
        for (error in listOf(none, missing)) {
            val wrapped = org.codelibs.jcifs.smb.impl.SmbException("Failed to connect", error)
            assertEquals(SmbClientPolicy.NAME_UNANSWERED, SmbClientPolicy.nameFailure(wrapped))
            assertFalse(SmbClientPolicy.needsCredentials(wrapped))
            assertFalse(SmbRecovery.retryable(wrapped))
        }
        assertNull(SmbClientPolicy.nameFailure(java.io.IOException(SocketTimeoutException())))
        // Another machine's name (a domain controller, a DFS target) keeps the library's own error.
        val other = assertThrows(UnknownHostException::class.java) { SmbNames(service(), "missing", 50).getAllByName("other", true) }
        assertFalse(other is SmbNames.Unanswered)
        assertTrue(log.none { "SECRET" in it || "192." in it })
    }

    @Test fun oneAddressAndDuplicatesGoThroughUntouched() {
        val names = SmbNames(service("192.168.1.5", "192.168.1.5"), "192.168.1.5", 5000) { _, _, _, _ -> fail("knocked") }
        assertEquals(2, names.getAllByName("192.168.1.5", false).size)
        assertEquals(listOf("smb address: ip v4/lan"), log)
    }

    @Test fun cancellingTheListingStopsTheKnocking() {
        val names = SmbNames(service("192.0.2.1", "192.0.2.2"), "cancelled", 5000) { socket, _, _, ms -> waitClosed(socket, ms); throw SocketTimeoutException() }
        var failure: Throwable? = null
        val worker = thread { try { names.getAllByName("cancelled", true) } catch (error: Throwable) { failure = error; assertTrue(Thread.currentThread().isInterrupted) } }
        Thread.sleep(150); worker.interrupt(); worker.join(3000)
        assertFalse(worker.isAlive)
        assertTrue(failure.toString(), failure is InterruptedIOException)
    }

    @Test fun readsTheHostAndPortOfEverySavedForm() {
        for ((saved, host, port) in listOf(Triple("PC/Movies", "PC", 445), Triple("PC:4455/a/b", "PC", 4455),
            Triple("192.168.1.2", "192.168.1.2", 445), Triple("[fe80::1]/s", "[fe80::1]", 445), Triple("[fe80::1]:139", "[fe80::1]", 139))) {
            assertEquals(saved, host, SmbNames.host(saved)); assertEquals(saved, port, SmbNames.port(saved))
        }
    }

    @Test fun namesTheKindOfAnAddressWithoutTheAddress() {
        assertEquals(listOf("v4/lan", "v4/shared", "v4/public", "v4/link", "v6/lan", "v6/link", "v6/public", "v4/loopback"),
            listOf("10.1.2.3", "100.70.1.1", "8.8.8.8", "169.254.1.1", "fd00::5", "fe80::5", "2001:db8::5", "127.0.0.1").map { SmbNames.kind(ip(it)) })
    }

    /** The library itself must ask our name service, and keep our failure as the cause. */
    @Test fun theLibraryConnectsOnlyThroughTheContextsNames() {
        ServerSocket(0, 4, ip("127.0.0.1")).use { server ->
            val accepted = AtomicInteger()
            thread(isDaemon = true) { runCatching { while (true) { server.accept().close(); accepted.incrementAndGet() } } }
            val context = SmbNames.context(PropertyConfiguration(SmbClientPolicy.properties(true)), "localhost:${server.localPort}", false)
            try {
                assertTrue(context.nameServiceClient is SmbNames)
                assertTrue(context.withGuestCredentials().nameServiceClient is SmbNames)
                assertThrows(Exception::class.java) { SmbClientPolicy.file("smb://localhost:${server.localPort}/", context.withGuestCredentials()).use { it.listFiles() } }
                assertTrue(accepted.get() > 0)
            } finally { context.close() }
        }
        val missing = "thru3d-no-such-host.invalid"
        val properties = SmbClientPolicy.properties(true).apply { setProperty("jcifs.resolveOrder", "DNS") }
        val context = SmbNames.context(PropertyConfiguration(properties), missing, false)
        try {
            val error = assertThrows(Exception::class.java) { SmbClientPolicy.file("smb://$missing/", context.withGuestCredentials()).use { it.listFiles() } }
            assertEquals(SmbClientPolicy.failureChain(error), SmbClientPolicy.NAME_UNANSWERED, SmbClientPolicy.nameFailure(error))
        } finally { context.close() }
    }

    @Test fun trailMergesRepeatsAndIsAbsentWhenEmpty() {
        var clock = 0L
        val trail = SmbTrail { clock }
        assertEquals("", trail.section())
        trail.add("smb list root: start"); clock = 1000; trail.add("smb list root: start"); trail.add("smb list: gave up")
        val lines = trail.section().trim().lines()
        assertEquals(3, lines.size)
        assertTrue(lines[1], lines[1].contains("smb list root: start (2 times, last "))
        repeat(300) { trail.add("line $it") }
        assertEquals(201, trail.section().trim().lines().size)
        trail.clear(); assertEquals("", trail.section())
    }

    private fun waitClosed(socket: Socket, ms: Int) { val end = System.nanoTime() + ms * 1_000_000L; while (!socket.isClosed && System.nanoTime() < end) Thread.sleep(10) }
}
