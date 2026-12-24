package org.vrpassthroughplayer.plugin

import java.io.File
import java.io.IOException
import java.io.InterruptedIOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.codelibs.jcifs.smb.impl.SmbException
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.vrpassthroughplayer.plugin.SmbLocate.Found
import org.vrpassthroughplayer.plugin.SmbLocate.Hint
import org.vrpassthroughplayer.plugin.SmbLocate.Source
import org.vrpassthroughplayer.plugin.SmbLocate.Wanted

/** Issue 32: a NAS saved by address, and a router that gives it another one. */
class SmbLocateTest {
    @get:Rule val folder = TemporaryFolder(File("build"))
    private val log: MutableList<String> = Collections.synchronizedList(mutableListOf())
    private var previous: (String) -> Unit = {}
    @Before fun capture() { previous = SmbLanScan.log; SmbLanScan.log = { log.add(it) } }
    @After fun restore() { SmbLanScan.log = previous }

    private fun ip(text: String) = InetAddress.getByName(text)
    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    // --- Packets ---

    @Test fun asksForAHostNameTheWayLlmnrExpects() {
        val query = SmbLocate.hostQuery(0x4c01, "SmartStorage")
        assertArrayEquals(bytes(0x4c, 0x01, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 12) + "SmartStorage".toByteArray() + bytes(0, 0, 1, 0, 1), query)
        assertEquals("SmartStorage", SmbLocate.hostName(" SmartStorage.local "))
        for (label in listOf("", "Anna's Mac", "Living room", "nas.example.com", "a".repeat(64), "NAS/Movies")) assertNull(label, SmbLocate.hostName(label))
    }

    /** The question echoed, then one AAAA and one A record whose names point back at it. */
    private fun hostReply(id: Int = 0x4c01, flags: Int = 0x8000) = SmbLocate.hostQuery(id, "SmartStorage").also {
        it[2] = (flags shr 8).toByte(); it[3] = flags.toByte(); it[7] = 2
    } + bytes(0xc0, 0x0c, 0, 28, 0, 1, 0, 0, 0, 30, 0, 16) + ByteArray(16) + bytes(0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 30, 0, 4, 192, 168, 0, 106)

    @Test fun readsTheAddressAndIgnoresStrangersAndErrors() {
        assertEquals(listOf(ip("192.168.0.106")), SmbLocate.hostAnswers(hostReply(), 0x4c00..0x4c01))
        assertTrue("Another question's reply", SmbLocate.hostAnswers(hostReply(id = 0x4c02), 0x4c00..0x4c01).isEmpty())
        assertTrue("A question, not a reply", SmbLocate.hostAnswers(hostReply(flags = 0), 0x4c00..0x4c01).isEmpty())
        assertTrue("Name error", SmbLocate.hostAnswers(hostReply(flags = 0x8003), 0x4c00..0x4c01).isEmpty())
        val whole = hostReply()
        for (size in 0 until whole.size) assertTrue("Cut at $size", SmbLocate.hostAnswers(whole.copyOf(size), 0x4c00..0x4c01).isEmpty())
    }

    @Test fun asksNetbiosForTheFileServerAndReadsEveryAddress() {
        val query = SmbLanScan.nameRequest(0x5201, "SmartStorage-Living")
        assertArrayEquals(bytes(0x52, 0x01, 0x01, 0x10, 0, 1), query.copyOf(6))
        val name = String(query, 13, 32, Charsets.US_ASCII).chunked(2).map { ((it[0] - 'A') shl 4 or (it[1] - 'A')).toChar() }.joinToString("")
        assertEquals("SMARTSTORAGE-LI ", name) // 15 characters and suffix 0x20
        assertEquals(listOf(0, 0, 0x20, 0, 1), (45..49).map { query[it].toInt() })
        val reply = bytes(0x52, 0x01, 0x85, 0, 0, 0, 0, 1, 0, 0, 0, 0) + query.copyOfRange(12, 46) +
            bytes(0, 0x20, 0, 1, 0, 0, 0, 0, 0, 12, 0, 0, 192, 168, 0, 106, 0, 0, 10, 0, 0, 6)
        assertEquals(listOf(ip("192.168.0.106"), ip("10.0.0.6")), SmbLanScan.nameAnswers(reply, 0x5200..0x5201))
        assertTrue(SmbLanScan.nameAnswers(reply.copyOf(60), 0x5200..0x5201).isEmpty())
    }

    // --- The server's own name ---

    private fun smb2(status: Int, body: ByteArray): ByteArray {
        val packet = ByteBuffer.allocate(68 + body.size).putInt(64 + body.size).order(ByteOrder.LITTLE_ENDIAN)
        packet.put(bytes(0xfe, 'S'.code, 'M'.code, 'B'.code, 64, 0, 0, 0)).putInt(status)
        packet.position(68)
        return packet.put(body).array()
    }
    private fun challenge(vararg names: Pair<Int, String>, status: Int = 0xC0000016.toInt()): ByteArray {
        var info = ByteArray(0)
        for ((id, value) in names) value.toByteArray(Charsets.UTF_16LE).let { info += bytes(id, 0, it.size, 0) + it }
        info += ByteArray(4)
        val ntlm = ByteBuffer.allocate(56 + info.size).order(ByteOrder.LITTLE_ENDIAN).put("NTLMSSP\u0000".toByteArray()).putInt(2)
        ntlm.position(40); ntlm.putShort(info.size.toShort()).putShort(info.size.toShort()).putInt(56)
        ntlm.position(56); ntlm.put(info)
        return smb2(status, ByteArray(8) + bytes(0xa1, 0x7f, 0x30, 0x7d) + ntlm.array()) // some SPNEGO in front
    }

    @Test fun theServerNamesItselfWithoutALogin() {
        val heard = Collections.synchronizedList(mutableListOf<ByteArray>())
        ServerSocket(0, 4, ip("127.0.0.1")).use { server ->
            thread(isDaemon = true) { runCatching { server.accept().use { socket ->
                val input = java.io.DataInputStream(socket.getInputStream())
                for (reply in listOf(smb2(0, ByteArray(64)), challenge(1 to "SMARTSTORAGE", 2 to "HOME", 3 to "smartstorage.lan"))) {
                    heard.add(ByteArray(input.readInt()).also(input::readFully)); socket.getOutputStream().write(reply)
                }
            } } }
            val identity = SmbIdentity.ask("127.0.0.1", server.localPort, 3000)!!
            assertEquals("SMARTSTORAGE", identity.netbios); assertEquals("smartstorage", identity.dns)
            assertTrue(identity.named("SmartStorage")); assertFalse(identity.named("HOME")); assertFalse(identity.named(""))
        }
        assertEquals(listOf(0, 1), heard.map { it[12].toInt() }) // negotiate, session setup
        assertTrue("Only the NTLM greeting is sent", String(heard[1], Charsets.ISO_8859_1).contains("NTLMSSP\u0000\u0001"))
    }

    @Test fun repliesWithoutANameIdentifyNobody() {
        val good = challenge(1 to "NAS", 3 to "nas").let { it.copyOfRange(4, it.size) }
        assertEquals("NAS", SmbIdentity.challenge(good)!!.computer)
        for (size in 0 until good.size - 4) assertNull("Cut at $size", runCatching { SmbIdentity.challenge(good.copyOf(size)) }.getOrNull()?.takeIf { it.dns == "nas" })
        for (reply in listOf(challenge(), challenge(2 to "HOME"), challenge(1 to "LOCALHOST", 3 to "localhost"), challenge(1 to "NAS", status = 0xC000006D.toInt())))
            assertNull(SmbIdentity.challenge(reply.copyOfRange(4, reply.size)))
        assertTrue("A long label matches its cut NetBIOS name", SmbIdentity("LIVINGROOM-STOR", "").named("LivingRoom-Storage"))
        ServerSocket(0, 1, ip("127.0.0.1")).use { silent -> assertNull(SmbIdentity.ask("127.0.0.1", silent.localPort, 200)) }
    }

    // --- The search ---

    private val answers = mapOf("192.168.0.20" to "PRINTER", "192.168.0.106" to "SMARTSTORAGE", "192.168.0.107" to "OTHER")
    private val asked: MutableList<String> = Collections.synchronizedList(mutableListOf())
    private fun source(name: String, vararg addresses: String, named: Boolean = false, delayMs: Long = 0, waited: Boolean = true) =
        Source(name, waited) { emit -> Thread.sleep(delayMs); addresses.forEach { emit(Hint(ip(it), named)) } }
    private fun wanted(display: String = "SmartStorage", computer: String = "", avoid: Set<String> = setOf("192.168.0.101")) = Wanted(display, computer, 445, avoid)
    private fun search(wanted: Wanted, vararg sources: Source, stop: () -> Boolean = { false }, budgetMs: Long = 3000) =
        SmbLocate.search(wanted, sources.toList(), stop, budgetMs, reachable = { it.isSiteLocalAddress }) { address, port, _ ->
            asked.add("$address:$port"); answers[address]?.let { SmbIdentity(it, "") }
        }

    @Test fun onlyTheServerCarryingTheNameIsTaken() {
        val found = search(wanted(), source("scan", "192.168.0.20", "192.168.0.107", "192.168.0.106"))!!
        assertEquals("192.168.0.106" to "SMARTSTORAGE", found.address to found.computer)
        assertNull("A wrong answer to the name is not believed", search(wanted(), source("llmnr", "192.168.0.107")))
        assertNull("Nobody there", search(wanted(), source("llmnr", "192.168.0.99")))
        assertTrue(log.toString(), log[0].startsWith("smb move: found by scan after ") && log[1].contains("1 asked, 1 gave a name"))
        assertTrue(log.toString(), log.none { it.contains("192.") || it.contains("SMART", true) || it.contains("OTHER") })
    }

    @Test fun theOldAddressOtherServersAndTheInternetAreNeverAsked() {
        assertNull(search(wanted(avoid = setOf("192.168.0.101", "192.168.0.106")), source("dns", "192.168.0.101", "192.168.0.106", "8.8.8.8")))
        assertTrue(asked.toString(), asked.isEmpty())
    }

    /** An mDNS label is free text; the computer may be called something else. */
    @Test fun aListedLabelCountsUntilTheComputersOwnNameIsKnown() {
        assertEquals("192.168.0.107", search(wanted("Family films"), source("service", "192.168.0.107", named = true))!!.address)
        assertNull(search(wanted("Family films"), source("scan", "192.168.0.107")))
        assertNull(search(wanted("Family films", computer = "SmartStorage"), source("service", "192.168.0.107", named = true)))
        assertEquals("192.168.0.106", search(wanted("Family films", computer = "SmartStorage"), source("scan", "192.168.0.106"))!!.address)
        assertEquals("Known from another source first", "192.168.0.107",
            search(wanted("Family films"), source("scan", "192.168.0.107"), source("service", "192.168.0.107", named = true, delayMs = 150))!!.address)
    }

    @Test fun theSearchEndsWithItsSourcesItsBudgetOrTheOldAddress() {
        fun timed(run: () -> Unit) = System.nanoTime().let { run(); (System.nanoTime() - it) / 1_000_000 }
        assertTrue("A stuck resolver is not waited for", timed { assertNull(search(wanted(), source("scan"), source("dns", delayMs = 2500, waited = false))) } < 1500)
        assertTrue("Budget", timed { assertNull(search(wanted(), source("llmnr", delayMs = 2500), budgetMs = 300)) } < 1500)
        assertTrue("Stopped", timed { assertNull(search(wanted(), source("llmnr", delayMs = 2500), stop = { true })) } < 1000)
        var failure: Throwable? = null
        val worker = thread { try { search(wanted(), source("llmnr", delayMs = 2500)) } catch (error: Throwable) { failure = error } }
        Thread.sleep(100); worker.interrupt(); worker.join(1000)
        assertTrue(failure.toString(), failure is InterruptedIOException)
    }

    @Test fun onlyHomeNetworkAddressesAreReachable() {
        assertTrue(SmbLocate.onLan(ip("192.168.0.106"), emptyList())); assertTrue(SmbLocate.onLan(ip("10.1.2.3"), emptyList()))
        for (outside in listOf("8.8.8.8", "127.0.0.1", "fd00::5", "100.70.1.1")) assertFalse(outside, SmbLocate.onLan(ip(outside), emptyList()))
    }

    // --- Following one server ---

    private fun home(server: String = "192.168.0.101", name: String = "SmartStorage", alive: (String) -> Boolean, find: (Wanted) -> Found?) =
        SmbHome.of(server, name, "", { wanted, _ -> find(wanted) }) { _, address, _, _ -> if (!alive(address)) throw SocketTimeoutException() }

    @Test fun onlyANamedIpAddressIsFollowed() {
        fun followed(server: String, name: String) = home(server, name, { true }) { null } != null
        assertTrue(followed("192.168.0.101", "SmartStorage")); assertTrue(followed("192.168.0.101:4455/Movies", "SmartStorage"))
        assertFalse("Typed without a name", followed("192.168.0.101", "192.168.0.101"))
        assertFalse(followed("192.168.0.106", "192.168.0.101/Movies")); assertFalse(followed("192.168.0.101", " "))
        assertFalse("Saved by name", followed("SmartStorage", "SmartStorage")); assertFalse(followed("[fe80::1]", "SmartStorage"))
    }

    @Test fun aServerThatAnswersIsNeverSearchedFor() {
        val home = home(alive = { true }) { fail("searched"); null }!!
        repeat(3) { assertEquals("192.168.0.101", home.address(false)) }
        assertNull(home.move()); assertTrue(log.toString(), log.isEmpty())
    }

    /** Opening a file on a server that works must not wait for anything new. */
    @Test fun aWorkingServerIsNotEvenKnockedOnUntilAConnectionBreaks() {
        val knocks = AtomicInteger()
        val home = SmbHome.of("192.168.0.101", "SmartStorage", "", { _, _ -> fail("searched"); null }) { _, _, _, _ -> knocks.incrementAndGet() }!!
        home.address(false); assertEquals(1, knocks.get())
        home.proven()
        val checked = SmbHome::class.java.getDeclaredField("checked").apply { isAccessible = true }
        checked.setLong(home, 1) // long ago
        repeat(5) { assertEquals("192.168.0.101", home.address(false)) }
        assertEquals(1, knocks.get())
        home.doubt(); home.address(false); assertEquals(2, knocks.get())
    }

    @Test fun aBrokenConnectionIsWhatBringsTheKnockBack() {
        val searches = AtomicInteger()
        val library = library { searches.incrementAndGet(); null }
        add(library, "127.0.0.2:1")
        val server = library.servers().single()
        library.readWithLogin(server, "directory") { "listed" }
        repeat(3) { library.connect(server) }
        assertEquals("Trusted after a good read", 0, searches.get())
        library.retire(server.id); library.connect(server)
        assertEquals(1, searches.get())
    }

    /** Two network ports, one name: the address the user chose stays while it answers. */
    @Test fun theOtherPortOfTheSameServerDoesNotReplaceASlowOne() {
        val knocks = AtomicInteger()
        val home = SmbHome.of("192.168.0.101", "SmartStorage", "", { _, _ -> Found("192.168.0.102", "SMARTSTORAGE") }) { _, address, _, _ ->
            assertEquals("192.168.0.101", address)
            if (knocks.incrementAndGet() == 1) Thread.sleep(4000)
        }!!
        assertEquals("192.168.0.101", home.address(false)); assertEquals(2, knocks.get())
        assertNull(home.move()); assertTrue(log.toString(), "smb move: saved address is back" in log)
    }

    @Test fun aSearchThatFailsLeavesTheConnectionAsItWas() {
        val home = home(alive = { false }) { throw SecurityException("no permission") }!!
        assertEquals("192.168.0.101", home.address(false)); assertNull(home.move())
        assertTrue(log.toString(), "smb move: search failed SecurityException" in log)
    }

    @Test fun oneSearchServesEveryConnectionAndIsReportedOnce() {
        val searches = AtomicInteger()
        val home = home(alive = { it != "192.168.0.101" }) { wanted ->
            assertEquals(setOf("192.168.0.101"), wanted.avoid); searches.incrementAndGet(); Thread.sleep(150); Found("192.168.0.106", "SMARTSTORAGE")
        }!!
        assertEquals("A thumbnail does not wait", "192.168.0.101", home.address(true))
        val used = Collections.synchronizedList(mutableListOf<String>())
        (1..4).map { thread { used.add(home.address(false)) } }.forEach { it.join(4000) }
        assertEquals(List(4) { "192.168.0.106" }, used); assertEquals(1, searches.get())
        assertEquals("192.168.0.106", home.address(true)); assertEquals("SMARTSTORAGE", home.computer)
        assertTrue("Open files still name the old address", home.owns("192.168.0.101") && home.owns("192.168.0.106"))
        assertEquals("192.168.0.101" to "192.168.0.106", home.move()); assertNull(home.move())
    }

    @Test fun aServerWakingUpKeepsItsAddress() {
        val home = SmbHome.of("192.168.0.101", "SmartStorage", "", { _, stop ->
            val end = System.nanoTime() + 3_000_000_000; while (!stop() && System.nanoTime() < end) Thread.sleep(10)
            assertTrue("The late answer ends the search", stop()); null
        }) { _, _, _, _ -> Thread.sleep(1500) }!!
        assertEquals("192.168.0.101", home.address(false)); assertNull(home.move())
    }

    @Test fun closingTheListingEndsTheWait() {
        val home = home(alive = { false }) { Thread.sleep(5000); null }!!
        var failure: Throwable? = null
        val worker = thread { try { home.address(false) } catch (error: Throwable) { failure = error; assertTrue(Thread.currentThread().isInterrupted) } }
        Thread.sleep(200); worker.interrupt(); worker.join(1500)
        assertFalse(worker.isAlive); assertTrue(failure.toString(), failure is InterruptedIOException)
    }

    // --- The saved record ---

    private val store get() = File(folder.root, "servers.json")
    private fun library(identify: (String) -> SmbIdentity? = { null }, find: (Wanted) -> Found?) =
        SmbLibrary(store, { error("Unexpected discovery") }, { error("Unexpected playback") }, identify = { address, _, _ -> identify(address) }, find = { wanted, _ -> find(wanted) })
    private fun record() = org.json.JSONArray(store.readText()).getJSONObject(0)
    /** What JCIFS asks before it connects. Nothing listens on 127.0.0.2. */
    private fun SmbLibrary.connect(server: SmbLibrary.Server) = cifs(server).nameServiceClient.getAllByName(SmbNames.host(server.host), true).map { it.hostAddress }
    private fun add(library: SmbLibrary, host: String, name: String = "SmartStorage", id: String = "") =
        library.save(JSONObject().put("id", id).put("host", host).put("name", name).put("user", ""))

    @Test fun theNewAddressIsSavedAfterItWorkedAndNothingElseChanges() {
        val library = library { Found("127.0.0.1", "SMARTSTORAGE") }
        val id = add(library, "127.0.0.2:1/Movies")
        val before = record(); val copy = library.copyTargets().single()
        assertThrows(IOException::class.java) {
            library.readWithLogin(library.servers().single(), "directory") { assertEquals(listOf("127.0.0.1"), library.connect(it)); throw SocketTimeoutException() }
        }
        assertEquals("A failed read changes nothing", "127.0.0.2:1/Movies", library.host(id))
        library.readWithLogin(library.servers().single(), "directory") { library.connect(it) }
        assertEquals("127.0.0.1:1/Movies", library.host(id))
        val after = record()
        assertEquals("SMARTSTORAGE", after.getString("computer"))
        for (key in before.keys().asSequence().filter { it != "host" }) assertEquals(key, before.get(key).toString(), after.get(key).toString())
        assertEquals("The same destination", copy.revision, library.copyTargets().single().revision)
        assertEquals("127.0.0.1:1/Movies", library.serversJson().getJSONObject(0).getString("host"))
        assertFalse("Not for the menu", library.serversJson().getJSONObject(0).has("computer"))
        assertEquals("An open file goes on at the new address", listOf("127.0.0.1"), library.connect(library.servers().single().copy(host = "127.0.0.2:1/Movies")))
        assertTrue(log.toString(), "smb move: saved the new address" in log && log.none { it.contains("127.") || it.contains("SMART", true) })
    }

    @Test fun settingsThatCannotBeWrittenDoNotSpoilTheRead() {
        val library = library { Found("127.0.0.1", "SMARTSTORAGE") }
        val id = add(library, "127.0.0.2:1")
        val blocked = File(folder.root, "servers.json.tmp").apply { assertTrue(mkdir()) }
        assertEquals("listed", library.readWithLogin(library.servers().single(), "directory") { library.connect(it); "listed" })
        assertEquals("127.0.0.2:1", library.host(id))
        assertEquals("Still followed in this session", listOf("127.0.0.1"), library.connect(library.servers().single()))
        assertTrue(blocked.delete())
        val uncaught = AtomicInteger(); val handler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { _, _ -> uncaught.incrementAndGet() }
        try { SmbLocate.daemon { throw IOException("full") }; Thread.sleep(100) } finally { Thread.setDefaultUncaughtExceptionHandler(handler) }
        assertEquals(0, uncaught.get())
    }

    @Test fun aRefusedLoginAtTheNewAddressChangesNothing() {
        val library = library { Found("127.0.0.1", "SMARTSTORAGE") }
        val id = add(library, "127.0.0.2:1")
        assertThrows(SmbException::class.java) { library.readWithLogin(library.servers().single(), "shares") { library.connect(it); throw SmbException(0xc000006d.toInt(), false) } }
        assertEquals("127.0.0.2:1", library.host(id))
    }

    @Test fun anotherSavedServerIsNeverTheAnswer() {
        var avoided = emptySet<String>()
        val library = library { avoided = it.avoid; null }
        val id = add(library, "127.0.0.2:1"); add(library, "192.168.0.106/Movies", "DiskStation")
        assertEquals(listOf("127.0.0.2"), library.connect(library.servers().single { it.id == id }))
        assertEquals(setOf("127.0.0.2", "192.168.0.106"), avoided)
    }

    @Test fun anEditedOrRemovedRecordWinsOverALateSuccess() {
        for (remove in listOf(false, true)) {
            val library = library { Found("127.0.0.1", "SMARTSTORAGE") }
            store.delete(); val id = add(library, "127.0.0.2:1")
            library.readWithLogin(library.servers().single(), "directory") {
                library.connect(it)
                if (remove) library.remove(id) else add(library, "192.168.0.50", id = id)
            }
            assertEquals(if (remove) "" else "192.168.0.50", library.host(id))
        }
    }

    @Test fun theServersOwnNameIsLearnedOnceAndForgottenWithItsAddress() {
        val questions = AtomicInteger()
        val library = library({ questions.incrementAndGet(); SmbIdentity("SMARTSTORAGE", "") }) { null }
        fun computer() = record().optString("computer")
        val id = add(library, "192.168.0.101", "Family films")
        repeat(3) { library.readWithLogin(library.servers().single(), "directory") { "listed" } }
        val end = System.nanoTime() + 3_000_000_000; while (computer().isEmpty() && System.nanoTime() < end) Thread.sleep(10)
        assertEquals("SMARTSTORAGE", computer()); assertEquals(1, questions.get())
        add(library, "192.168.0.101", "Films", id); assertEquals("A new label keeps it", "SMARTSTORAGE", computer())
        add(library, "192.168.0.50", "Films", id); assertEquals("A new address may be another machine", "", computer())
        store.delete(); add(library, "192.168.0.101", "")
        library.readWithLogin(library.servers().single(), "directory") { "listed" }; Thread.sleep(100)
        assertEquals("An address saved without a name stays as typed", 1, questions.get()); assertEquals("", computer())
    }

    /** Opt-in, read-only: who on this LAN gives a name, and does asking for it lead back? SMB_LAN_SCAN=1. */
    @Test fun liveSearchFindsLanServersByTheirOwnName() {
        assumeTrue(System.getenv("SMB_LAN_SCAN") == "1")
        SmbLanScan.log = { println(it) }
        val lans = DlnaClient.lanInterfaces()
        println("this computer: ${SmbIdentity.ask("127.0.0.1", 445, 2000)?.let { it.netbios.isNotEmpty() to it.dns.isNotEmpty() }}")
        for ((index, address) in SmbLanScan.hosts(lans, 2000).withIndex()) {
            val identity = SmbIdentity.ask(address, 445, 2000)
            println("server $index: ${if (identity == null) "no name" else "named"}")
            if (identity == null) continue
            val wanted = Wanted(identity.computer, "", 445, emptySet())
            for (source in SmbLocate.sources(wanted, lans) { emptyList() }) {
                val started = System.nanoTime()
                val found = SmbLocate.search(wanted, listOf(Source(source.name, true, source.run)), reachable = { SmbLocate.onLan(it, lans) })
                println("  ${source.name}: ${if (found == null) "nothing" else if (found.address == address) "same server" else "other address"} ${(System.nanoTime() - started) / 1_000_000} ms")
            }
        }
    }

    /** Opt-in: the whole LLMNR round trip, with a small answerer here that lies about one address. SMB_LAN_SCAN=1. */
    @Test fun liveLlmnrAnswerIsReceivedOnEveryAdapterButNotBelievedByItself() {
        assumeTrue(System.getenv("SMB_LAN_SCAN") == "1")
        val lans = DlnaClient.lanInterfaces()
        val here = lans.flatMap { it.inetAddresses.toList() }.first { it is java.net.Inet4Address && it.isSiteLocalAddress }
        java.net.MulticastSocket(5355).use { answerer ->
            for (lan in lans) runCatching { answerer.joinGroup(java.net.InetSocketAddress(ip("224.0.0.252"), 5355), lan) }
            val heard = AtomicInteger()
            thread(isDaemon = true) { runCatching { while (true) {
                val packet = java.net.DatagramPacket(ByteArray(1500), 1500); answerer.receive(packet)
                val query = packet.data.copyOf(packet.length)
                if (query[2].toInt() and 0x80 != 0 || !String(query, Charsets.ISO_8859_1).contains("SmartStorage")) continue
                heard.incrementAndGet()
                val reply = query + bytes(0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 30, 0, 4) + here.address
                reply[2] = 0x80.toByte(); reply[7] = 1
                answerer.send(java.net.DatagramPacket(reply, reply.size, packet.socketAddress))
            } } }
            fun find(computer: String) = Wanted("SmartStorage", computer, 445, emptySet()).let { wanted ->
                SmbLocate.search(wanted, SmbLocate.sources(wanted, lans) { emptyList() }.filter { it.name == "llmnr" }, reachable = { SmbLocate.onLan(it, lans) })
            }
            assertNull("The machine there is not SmartStorage", find(""))
            assertEquals(here.hostAddress, find(SmbIdentity.ask("127.0.0.1", 445, 2000)!!.computer)!!.address)
            assertTrue("${heard.get()} of ${lans.size}", heard.get() >= 2)
        }
    }

    /** Opt-in: JCIFS itself, from an address that leads nowhere to this computer's own file sharing, as a guest. */
    @Test fun liveConnectionMovesToThisComputer() {
        assumeTrue(System.getenv("SMB_LAN_SCAN") == "1")
        SmbLanScan.log = { println(it) }
        val own = SmbIdentity.ask("127.0.0.1", 445, 2000)!!.computer
        for (name in listOf(own, "no-such-nas-3207")) {
            store.delete()
            val library = SmbLibrary(store, { error("No NSD here") }, { error("Unexpected playback") })
            val id = add(library, "192.0.2.1", name)
            val started = System.nanoTime()
            val failure = runCatching { library.browse(id, "") }.exceptionOrNull()
            println("${if (name == own) "own name" else "unknown name"}: ${(System.nanoTime() - started) / 1_000_000} ms, " +
                "${failure?.let(SmbClientPolicy::failureChain) ?: "listed"}, moved=${library.host(id) != "192.0.2.1"}")
        }
    }
}
