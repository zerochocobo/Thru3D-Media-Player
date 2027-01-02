package org.vrpassthroughplayer.plugin

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.security.MessageDigest

/** Originals of pictures viewed from a server or a cloud drive, kept between openings so that a folder seen once
 * opens without the network. Files are named after a hash of the address: no path, account or title is written.
 * The user sets [limit]; the least recently viewed leave first. Whether a picture may be kept at all is the
 * history policy's decision, told per address by [allow] before it is opened. */
internal class PhotoOriginals(
    cache: File,
    private val reserve: Long = 1024L * 1024 * 1024, // left free on the headset whatever the limit says
    private val freeSpace: (File) -> Long = { it.usableSpace },
    private val link: (File, File) -> Unit = { target, path -> Files.createSymbolicLink(path.toPath(), target.toPath()) },
    private val now: () -> Long = System::currentTimeMillis,
) {
    /** What the folder listing says about a picture; not positive: unknown. */
    data class Facts(val size: Long, val modified: Long)
    private class Entry(val file: File, val size: Long, val modified: Long, var used: Long) {
        val borrowers = mutableSetOf<File>()
        /** A viewer's folder still points here. It is gone once the viewer has let the picture go. */
        fun lent(): Boolean { borrowers.removeAll { !Files.isSymbolicLink(it.toPath()) }; return borrowers.isNotEmpty() }
    }

    private val root = File(cache, NAME)
    private var limit = 0L
    private var entries: HashMap<String, Entry>? = null
    private val allowed = object : LinkedHashMap<String, Facts>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Facts>?) = size > 256
    }

    /** Called from the render thread: never waits for the files. */
    fun allow(uri: String, facts: Facts?) = synchronized(allowed) {
        if (facts != null && uri.substringBefore("://", "") in SCHEMES) allowed[uri] = facts else allowed.remove(uri)
        Unit
    }
    private fun facts(uri: String): Facts? = synchronized(allowed) { allowed[uri] }

    /** Zero keeps nothing and empties the store. */
    @Synchronized fun setLimit(bytes: Long) { limit = bytes.coerceAtLeast(0); prune() }

    /** Puts the kept original at [target]. The listing's facts decide whether it is still the same picture; without
     * any, [length] does, the size its server has just reported. False: it has to be read from there. */
    @Synchronized fun lend(uri: String, target: File, length: Long = -1): Boolean {
        val facts = facts(uri) ?: return false
        if (limit <= 0) return false
        val known = index()
        val key = key(uri)
        val entry = known[key] ?: return false
        if (entry.file.length() != entry.size) { discard(known, key); return false }
        val size = if (facts.size > 0) facts.size else length
        if (size <= 0 && facts.modified <= 0) return false
        // Two listings of one file may round its date differently.
        val dated = facts.modified > 0 && entry.modified > 0 && kotlin.math.abs(facts.modified - entry.modified) >= 2000
        if ((size > 0 && size != entry.size) || dated) {
            discard(known, key); return false
        }
        entry.used = now(); entry.file.setLastModified(entry.used)
        return place(entry, target)
    }

    /** Keeps the complete original at [source], which goes on being readable there. */
    @Synchronized fun keep(uri: String, source: File) {
        val facts = facts(uri) ?: return
        val size = source.length()
        // Not the file the folder lists: a server's own smaller version of it.
        if (facts.size > 0 && facts.size != size) return
        if (limit <= 0 || size !in 1..limit || freeSpace(source) < reserve) return
        val known = index()
        val key = key(uri)
        discard(known, key)
        if (known.containsKey(key)) return // the older version is on show
        root.mkdirs()
        val file = File(root, "$key.$size.${facts.modified.coerceAtLeast(0)}$SUFFIX")
        if (!source.renameTo(file)) return
        val entry = Entry(file, size, facts.modified.coerceAtLeast(0), now())
        file.setLastModified(entry.used)
        if (!place(entry, source)) { file.renameTo(source); return }
        known[key] = entry
        prune()
    }

    /** It does not decode: the next opening reads it from the server again. */
    @Synchronized fun forget(uri: String) { discard(index(), key(uri), true) }

    /** Everything that is not on show. */
    @Synchronized fun clear() {
        val known = rescan()
        known.keys.toList().forEach { discard(known, it) }
    }

    /** Files and bytes on disk now: the system may have taken some. */
    @Synchronized fun usage(): Pair<Long, Long> = rescan().let { known -> known.size.toLong() to known.values.sumOf { it.size } }

    private fun rescan(): HashMap<String, Entry> {
        val borrowers = entries.orEmpty().mapValues { it.value.borrowers }
        entries = null
        return index().also { known -> borrowers.forEach { (key, from) -> known[key]?.borrowers?.addAll(from) } }
    }

    private fun place(entry: Entry, target: File): Boolean {
        target.delete()
        if (runCatching { link(entry.file, target) }.isSuccess && target.length() == entry.size) { entry.borrowers.add(target); return true }
        // Where the system refuses links the picture gets its own copy.
        target.delete()
        return runCatching { entry.file.copyTo(target, true) }.isSuccess && target.length() == entry.size
    }

    private fun discard(known: HashMap<String, Entry>, key: String, always: Boolean = false) {
        val entry = known[key] ?: return
        if (!always && entry.lent()) return
        known.remove(key); entry.file.delete()
    }

    private fun prune() {
        val known = index()
        var total = known.values.sumOf { it.size }
        val room = if (limit <= 0) 0 else minOf(limit, total + freeSpace(root.parentFile ?: root) - reserve)
        for ((key, entry) in known.entries.sortedBy { it.value.used }.map { it.toPair() }) {
            if (total <= room) break
            discard(known, key)
            if (!known.containsKey(key)) total -= entry.size
        }
    }

    private fun index(): HashMap<String, Entry> = entries ?: HashMap<String, Entry>().also { found ->
        root.listFiles()?.sortedBy { it.lastModified() }?.forEach { file ->
            val parts = file.name.removeSuffix(SUFFIX).split('.')
            val size = parts.getOrNull(1)?.toLongOrNull(); val modified = parts.getOrNull(2)?.toLongOrNull()
            val whole = file.name.endsWith(SUFFIX) && parts.size == 3 && size != null && modified != null &&
                Files.isRegularFile(file.toPath(), NOFOLLOW_LINKS) && file.length() == size
            if (whole) found.put(parts[0], Entry(file, size, modified, file.lastModified()))?.file?.delete()
            else file.delete() // cut short by a crash
        }
        entries = found
    }

    private fun key(uri: String): String = MessageDigest.getInstance("SHA-256").digest(uri.toByteArray())
        .take(20).joinToString("") { "%02x".format(it) }

    companion object {
        const val NAME = "photo-originals"
        private const val SUFFIX = ".original"
        /** Places read over a network. Anything else is on the headset already, or has a lasting store of its own. */
        private val SCHEMES = setOf("smb", "cloud", "medialib", "dlna")
    }
}
