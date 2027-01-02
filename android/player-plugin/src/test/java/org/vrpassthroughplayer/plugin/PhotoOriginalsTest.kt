package org.vrpassthroughplayer.plugin

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class PhotoOriginalsTest {
    private val uri = "smb://server/share/trip/one.jpg"
    private var clock = 1_700_000_000_000L
    /** Stands in for the symbolic link where the test machine may not make one. */
    private var links = 0
    private fun store(cache: File, free: Long = 1L shl 40, limit: Long = 1000, link: Boolean = true) = PhotoOriginals(cache, 100, { free },
        { target, path -> links++; if (link) Files.createSymbolicLink(path.toPath(), target.toPath()) else error("refused") }, { clock += 1000; clock })
        .apply { setLimit(limit) }
    private fun inFolder(body: (File) -> Unit) {
        val cache = Files.createTempDirectory("photo-originals").toFile()
        try { body(cache) } finally { cache.deleteRecursively() }
    }
    private fun read(cache: File, id: Int, bytes: Int): File = File(cache, "photos/$id/source").apply {
        parentFile!!.mkdirs(); writeBytes(ByteArray(bytes) { id.toByte() })
    }
    private fun empty(cache: File, id: Int) = File(cache, "photos/$id/source").apply { parentFile!!.mkdirs() }
    private fun close(file: File) { file.parentFile!!.deleteRecursively() }
    private fun PhotoOriginals.view(cache: File, id: Int, uri: String, bytes: Int, modified: Long = 7) {
        allow(uri, PhotoOriginals.Facts(bytes.toLong(), modified))
        val source = read(cache, id, bytes); keep(uri, source); assertEquals(bytes.toLong(), source.length()); close(source)
    }

    @Test fun aPictureSeenOnceOpensAgainAfterARestart() = inFolder { cache ->
        store(cache).view(cache, 1, uri, 300)
        val again = store(cache)
        again.allow(uri, PhotoOriginals.Facts(300, 7))
        val target = empty(cache, 2)
        assertTrue(again.lend(uri, target))
        assertArrayEquals(ByteArray(300) { 1 }, target.readBytes())
        close(target)
        assertEquals(1L to 300L, again.usage())
        assertTrue("Nothing readable in the names", File(cache, PhotoOriginals.NAME).list()!!.none { "one" in it || "trip" in it || "server" in it })
    }

    @Test fun whereLinksAreRefusedThePictureGetsACopy() = inFolder { cache ->
        val store = store(cache, link = false)
        store.allow(uri, PhotoOriginals.Facts(300, 7))
        val first = read(cache, 1, 300); store.keep(uri, first)
        assertEquals(300L, first.length()); close(first)
        val target = empty(cache, 2)
        assertTrue(store.lend(uri, target)); assertEquals(300L, target.length())
        assertTrue(links >= 2); close(target)
        assertEquals(1L to 300L, store.usage())
    }

    @Test fun aChangedPictureIsReadAgain() = inFolder { cache ->
        for (facts in listOf(PhotoOriginals.Facts(301, 7), PhotoOriginals.Facts(300, 9000))) {
            val store = store(cache); store.view(cache, 1, uri, 300)
            store.allow(uri, facts)
            assertFalse(store.lend(uri, empty(cache, 2)))
            assertEquals("The old version is given up", 0L to 0L, store.usage())
        }
        val store = store(cache); store.view(cache, 1, uri, 300, 5000)
        store.allow(uri, PhotoOriginals.Facts(300, 6000))
        val target = empty(cache, 3)
        assertTrue("A date rounded to the second is the same", store.lend(uri, target)); close(target)
    }

    @Test fun aServersSmallerVersionIsNotKept() = inFolder { cache ->
        val store = store(cache)
        store.allow(uri, PhotoOriginals.Facts(900, 7)); store.keep(uri, read(cache, 1, 300))
        assertEquals(0L to 0L, store.usage())
    }

    @Test fun withoutAListingTheServerSizeDecides() = inFolder { cache ->
        val store = store(cache); store.view(cache, 1, uri, 300)
        store.allow(uri, PhotoOriginals.Facts(0, 0))
        val target = empty(cache, 2)
        assertFalse("Nothing to compare yet", store.lend(uri, target))
        assertTrue(store.lend(uri, target, 300)); close(target)
        assertFalse(store.lend(uri, empty(cache, 3), 299))
    }

    @Test fun onlyAllowedNetworkPicturesAreKept() = inFolder { cache ->
        val store = store(cache)
        store.keep(uri, read(cache, 1, 300))
        for (other in listOf("file:///sdcard/a.jpg", "usb://a/b.jpg", "http://host/a.jpg", "comic://a/1")) store.view(cache, 2, other, 300)
        assertEquals(0L to 0L, store.usage())
        store.view(cache, 3, uri, 300)
        store.allow(uri, null)
        assertFalse("The history policy also stops reading", store.lend(uri, empty(cache, 4)))
        assertEquals(1L to 300L, store.usage())
    }

    @Test fun theLeastRecentlyViewedLeavesFirst() = inFolder { cache ->
        val store = store(cache)
        for (i in 1..3) store.view(cache, i, "smb://a/$i.jpg", 300)
        val target = empty(cache, 9)
        store.allow("smb://a/1.jpg", PhotoOriginals.Facts(300, 7)); assertTrue(store.lend("smb://a/1.jpg", target)); close(target)
        store.view(cache, 4, "smb://a/4.jpg", 300)
        assertEquals(3L to 900L, store.usage())
        fun has(i: Int): Boolean { val at = empty(cache, 20 + i); return store.lend("smb://a/$i.jpg", at).also { close(at) } }
        assertTrue(has(1)); assertFalse(has(2)); assertTrue(has(3)); assertTrue(has(4))
        store.setLimit(300)
        assertEquals(1L to 300L, store.usage()); assertTrue(has(4))
        store.setLimit(0)
        assertEquals(0L to 0L, store.usage())
        store.view(cache, 5, "smb://a/5.jpg", 300)
        assertEquals("Off keeps nothing", 0L to 0L, store.usage())
    }

    @Test fun roomIsLeftOnTheHeadset() = inFolder { cache ->
        val full = store(cache, free = 50); full.view(cache, 1, uri, 300)
        assertEquals(0L to 0L, full.usage())
        val store = store(cache); store.view(cache, 1, uri, 300); store.view(cache, 2, "cloud://a/2.jpg", 300)
        val tight = store(cache, free = 50, limit = 1000)
        assertEquals("Short of space it gives some back", 1L to 300L, tight.usage())
        store.view(cache, 3, "cloud://a/big.jpg", 1001)
        assertEquals(1L to 300L, store.usage())
    }

    /** Needs real links: a machine without the right to make them has nothing on show in the store. */
    @Test fun aPictureOnShowIsNeitherReplacedNorCleared() = inFolder { cache ->
        val probe = File(cache, "probe")
        if (runCatching { Files.createSymbolicLink(probe.toPath(), cache.toPath()) }.isFailure) return@inFolder
        probe.delete()
        val store = store(cache)
        store.allow(uri, PhotoOriginals.Facts(300, 7))
        val shown = read(cache, 1, 300); store.keep(uri, shown)
        assertTrue(Files.isSymbolicLink(shown.toPath()))
        store.clear(); store.setLimit(0); store.usage(); store.clear()
        assertEquals(300, shown.readBytes().size)
        close(shown)
        store.clear()
        assertEquals(0L to 0L, store.usage())
    }

    @Test fun aDamagedOrCutFileIsForgotten() = inFolder { cache ->
        val store = store(cache); store.view(cache, 1, uri, 300)
        store.forget(uri)
        assertEquals(0L to 0L, store.usage())
        store.view(cache, 1, uri, 300)
        File(cache, PhotoOriginals.NAME).listFiles()!!.single().writeBytes(ByteArray(10))
        assertFalse(store.lend(uri, empty(cache, 2)))
        store.view(cache, 1, uri, 300)
        File(cache, PhotoOriginals.NAME).listFiles()!!.single().writeBytes(ByteArray(10))
        assertEquals("Also at the next start", 0L to 0L, store(cache).usage())
    }

    @Test fun theCleanupAtStartLeavesThem() = inFolder { cache ->
        val store = store(cache); store.view(cache, 1, uri, 300)
        PhotoCache.clear(cache, emptySet(), leftovers = true); PhotoCache.clear(cache, emptySet())
        assertEquals(1L to 300L, store.usage())
        assertEquals("They are counted on their own", 0L to 0L, PhotoCache.usage(cache))
    }
}
