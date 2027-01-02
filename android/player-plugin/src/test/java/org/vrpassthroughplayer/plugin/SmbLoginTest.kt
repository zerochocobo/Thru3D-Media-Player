package org.vrpassthroughplayer.plugin

import org.codelibs.jcifs.smb.impl.SmbException
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.vrpassthroughplayer.plugin.SmbLibrary.Login
import org.vrpassthroughplayer.plugin.SmbLibrary.Server
import java.io.File
import java.io.IOException
import java.io.InterruptedIOException
import java.net.SocketTimeoutException
import java.net.URI

class SmbLoginTest {
    @get:Rule val folder = TemporaryFolder(File("build"))
    private val store get() = File(folder.root, "servers.json")
    private fun library(streams: () -> LocalStreamServer = { error("Unexpected playback") }) =
        SmbLibrary(store, { error("Unexpected discovery") }, streams)
    private val guest = Server("id", "Movies", "nas", "", "", "")
    private fun denied() = SmbException(0xc000006d.toInt(), false)
    private fun saveRequest(host: String = "nas", user: String = "") =
        JSONObject().put("host", host).put("id", guest.id).put("user", user)

    @Test fun discoveryPersistsOnlyTheSuccessfulIdentityAndUsesItForPreviews() {
        val calls = mutableListOf<Login>()
        val result = library().readWithLogin(guest, "shares", discovered = true) {
            assertFalse(store.exists())
            calls.add(it.login)
            if (it.login == Login.GUEST) throw IOException("rejected", denied())
            "Movies"
        }
        assertEquals("Movies", result)
        assertEquals(listOf(Login.GUEST, Login.ANONYMOUS), calls)
        val saved = library().servers().single()
        assertEquals(Login.ANONYMOUS, saved.login)
        assertEquals(guest.id, saved.id)
        for (preview in listOf(false, true)) {
            val context = saved.newContext(preview)
            try {
                assertTrue(context.credentials.isAnonymous)
                assertFalse(context.credentials.isGuest)
            } finally { context.close() }
        }
        assertFalse(library().serversJson().getJSONObject(0).has("password_sealed"))
    }

    @Test fun successfulGuestIncludingEmptyListingNeedsNoSecondAttempt() {
        val calls = mutableListOf<Login>()
        library().readWithLogin(guest, "shares", discovered = true) { calls.add(it.login); JSONArray() }
        assertEquals(listOf(Login.GUEST), calls)
        assertEquals(Login.GUEST, library().servers().single().login)
    }

    @Test fun legacyRecordLearnsAnonymousAndCanRecoverIfServerChangesBack() {
        store.writeText(JSONArray().put(saveRequest("nas/Movies")).toString())
        val lib = library()
        val dest = lib.copyTargets().single()
        val calls = mutableListOf<Login>()
        lib.readWithLogin(lib.servers().single(), "directory") {
            calls.add(it.login)
            if (it.login == Login.GUEST) throw SmbException(0xc0000022.toInt(), false)
        }
        assertEquals(dest.revision, lib.copyTargets().single().revision)
        val reopened = library()
        reopened.readWithLogin(reopened.servers().single(), "file") {
            calls.add(it.login)
            if (it.login == Login.ANONYMOUS) throw denied()
        }
        assertEquals(listOf(Login.GUEST, Login.ANONYMOUS, Login.ANONYMOUS, Login.GUEST), calls)
        assertEquals(Login.GUEST, library().servers().single().login)
    }

    /** Both identities can read metadata, but only one can read the file. */
    private fun file(refused: Exception?, onOpen: Boolean, closed: MutableList<String>, length: Long = 9) = object : StreamSource {
        override val size = length
        override fun open(): StreamSource.Reader {
            if (onOpen) refused?.let { throw it }
            return object : StreamSource.Reader {
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int { refused?.let { throw it }; return length }
                override fun close() { closed.add("reader") }
            }
        }
    }

    @Test fun aFileOnlyTheOtherIdentityMayReadIsFoundOutWhenItOpens() {
        for (onOpen in listOf(true, false)) {
            store.delete()
            store.writeText(JSONArray().put(saveRequest("nas/Movies")).toString())
            val lib = library()
            val calls = mutableListOf<Login>(); val closed = mutableListOf<String>()
            lib.readWithLogin(lib.servers().single(), "file") { candidate ->
                calls.add(candidate.login)
                val refused = if (candidate.login == Login.GUEST) SmbException(0xc0000022.toInt(), false) else null
                file(refused, onOpen, closed).also(::checkReadable)
            }
            assertEquals(listOf(Login.GUEST, Login.ANONYMOUS), calls)
            assertEquals("Every opened reader is closed", if (onOpen) 1 else 2, closed.size)
            assertEquals("The one that can read is kept", Login.ANONYMOUS, library().servers().single().login)
        }
        checkReadable(file(SmbException(0xc0000022.toInt(), false), true, mutableListOf(), length = 0)) // nothing to read
    }

    @Test fun aFileNeitherMayReadStaysRefusedAndKeepsTheLogin() {
        store.writeText(JSONArray().put(saveRequest("nas/Movies")).toString())
        val lib = library()
        val failure = assertThrows(SmbException::class.java) {
            lib.readWithLogin(lib.servers().single(), "file") {
                file(SmbException(0xc0000022.toInt(), false), true, mutableListOf()).also(::checkReadable)
            }
        }
        assertEquals("smb_file_denied", PlaybackFailure.from(failure).reason)
        assertEquals(Login.GUEST, library().servers().single().login)
    }

    @Test fun rememberedLoginSurvivesRenameButNotChangeOfHostOrUser() {
        val lib = library()
        lib.readWithLogin(guest, "shares", discovered = true) { if (!it.anonymous) throw denied() }
        lib.save(saveRequest().put("name", "New label"))
        assertEquals(Login.ANONYMOUS, lib.servers().single().login)
        lib.save(saveRequest("different"))
        assertEquals(Login.GUEST, lib.servers().single().login)
        lib.readWithLogin(lib.servers().single(), "shares") { if (!it.anonymous) throw denied() }
        lib.save(saveRequest("different", "viewer"))
        assertEquals(Login.ACCOUNT, lib.servers().single().login)
        lib.save(saveRequest("different"))
        assertEquals(Login.GUEST, lib.servers().single().login)
    }

    @Test fun noAnonymousRetryForAccountsMissingSharesOrTimeouts() {
        val account = guest.copy(user = "viewer", anonymous = true)
        assertEquals(Login.ACCOUNT, account.login)
        for ((candidate, failure) in listOf(account to denied(), guest to SocketTimeoutException(),
                guest to SmbException(0xc00000cc.toInt(), false))) {
            var calls = 0
            val thrown = assertThrows(Exception::class.java) {
                library().readWithLogin(candidate, "directory") { calls++; throw failure }
            }
            assertSame(failure, thrown)
            assertEquals(1, calls)
        }
        assertFalse(store.exists())
    }

    @Test fun twoRejectionsPromptOnceButTransportFailureRemainsATransportError() {
        for (last in listOf(denied(), SocketTimeoutException())) {
            var calls = 0
            val thrown = assertThrows(Exception::class.java) {
                library().readWithLogin(guest, "shares", discovered = true) {
                    calls++
                    throw if (it.login == Login.GUEST) denied() else last
                }
            }
            assertEquals(2, calls)
            assertSame(last, thrown)
            assertEquals(last is SmbException, SmbClientPolicy.needsCredentials(thrown))
            assertFalse(store.exists())
        }
    }

    @Test fun cancelledRequestCannotRetryOrRememberALateSuccess() {
        for (cancelOn in listOf(Login.GUEST, Login.ANONYMOUS)) {
            val calls = mutableListOf<Login>()
            try {
                assertThrows(InterruptedIOException::class.java) {
                    library().readWithLogin(guest, "shares", discovered = true) {
                        calls.add(it.login)
                        if (it.login == cancelOn) Thread.currentThread().interrupt()
                        if (!it.anonymous) throw denied()
                    }
                }
            } finally { Thread.interrupted() }
            assertEquals(cancelOn, calls.last())
            assertFalse(store.exists())
        }
    }

    @Test fun staleSuccessCannotOverwriteAnEditedOrRemovedAccount() {
        val lib = library()
        for (remove in listOf(false, true)) {
            lib.save(saveRequest())
            assertThrows(InterruptedIOException::class.java) {
                lib.readWithLogin(lib.servers().single(), "directory") {
                    if (!it.anonymous) throw denied()
                    if (remove) lib.remove(guest.id) else lib.save(saveRequest(user = "viewer"))
                }
            }
            if (remove) assertTrue(lib.servers().isEmpty())
            else assertEquals("viewer", lib.servers().single().user)
        }
    }

    /** Optional read-only local fixture rejects named guests and accepts only anonymous sessions. */
    private fun anonymousHost(): String {
        val host = System.getenv("VRPP_SMB_ANONYMOUS_FIXTURE").orEmpty()
        assumeTrue(host.matches(Regex("127[.]0[.]0[.]1:[0-9]+")))
        return host
    }

    @Test fun anonymousOnlyLoopbackDiscoverySavesAndOpensTheListedShare() {
        val host = anonymousHost()
        val lib = library()
        val reply = lib.connectDiscovered(JSONObject().put("host", host), "probe")
        val entries = reply.getJSONArray("entries")
        val share = (0 until entries.length()).map { entries.getJSONObject(it).getString("id") }
            .single { it.equals("fixture", ignoreCase = true) }
        assertEquals("probe", reply.getString("server_id"))
        assertEquals(Login.ANONYMOUS, library().servers().single().login)
        try {
            assertEquals("sample.mp4", lib.browse("probe", share).getJSONObject(0).getString("title"))
        } finally { lib.retire("probe") }
    }

    @Test fun anonymousOnlyLoopbackListsAndReopensFileAndThumbnail() {
        val address = "${anonymousHost()}/fixture"
        val lib = library()
        val id = lib.save(saveRequest(address))
        val items = lib.browse(id, "")
        assertEquals(Login.ANONYMOUS, lib.servers().single().login)
        val sample = (0 until items.length()).map { items.getJSONObject(it) }.single { it.getString("title") == "sample.mp4" }
        val uri = sample.getString("uri")
        val expected = ByteArray(256) { it.toByte() }
        LocalStreamServer().use { streams ->
            val reopened = library { streams }
            try {
                assertArrayEquals(expected, URI(reopened.stream(uri)).toURL().readBytes())
                reopened.thumbnailReader(uri).use { reader ->
                    val bytes = ByteArray(16)
                    assertEquals(16, reader.read(7, bytes, bytes.size))
                    assertArrayEquals(expected.copyOfRange(7, 23), bytes)
                }
            } finally { reopened.retire(id); lib.retire(id) }
        }
    }
}
