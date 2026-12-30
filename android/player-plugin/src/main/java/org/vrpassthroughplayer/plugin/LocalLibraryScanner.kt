package org.vrpassthroughplayer.plugin

import java.io.File
import java.nio.file.AccessDeniedException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.NoSuchFileException
import java.nio.file.attribute.BasicFileAttributes
import java.util.Locale

/** Walks the chosen locations and builds a whole new library. Never opens a video, decodes a
 *  picture or follows a link; reads only NFO files of bounded size. */
internal class LocalLibraryScanner(
    private val previous: LocalLibraryData,
    private val cancelled: () -> Boolean = { false },
    private val pause: () -> Unit = {},
    private val progress: (Progress) -> Unit = {},
    private val now: () -> Long = System::currentTimeMillis,
) {
    data class Progress(val phase: String, val folders: Int, val found: Int, val organized: Int, val total: Int, val path: String)
    class Cancelled : RuntimeException()

    private var folders = 0
    private var found = 0
    private var unsupported = 0
    /** Folders left out for a .nomedia in them, and sub-folders that could not be read: for the diagnostic line only. */
    var hidden = 0; private set
    var unreadable = 0; private set
    /** What the user picked. A .nomedia keeps a folder found on the way out of the library, never one of these. */
    private var chosen = emptySet<String>()

    fun scan(locations: List<String>): LocalLibraryData {
        val roots = merge(locations)
        chosen = clean(locations).toSet()
        val previousAdded = previous.entries.associate { it.path to it.added } + previous.items.associate { it.path to it.added }
        val entries = ArrayList<LocalEntry>()
        val items = ArrayList<LocalItem>()
        val groups = LinkedHashMap<String, LocalGroup>()
        val directories = HashMap<String, Long>()
        val signatures = HashMap<String, Int>()
        val states = ArrayList<LocalLocation>()
        for (root in roots) {
            check()
            val before = entries.size
            val beforeItems = items.size
            val beforeDirectories = HashMap(directories)
            val beforeSignatures = HashMap(signatures)
            val beforeGroups = LinkedHashMap(groups)
            val state = try {
                walk(root, entries, items, groups, directories, signatures) { previousAdded[it] }
                LocalLocation(root, "ok", now())
            } catch (error: Cancelled) { throw error }
            catch (error: Exception) {
                // A location that could not be read keeps what it had; it is not reported as deleted.
                while (entries.size > before) entries.removeAt(entries.size - 1)
                while (items.size > beforeItems) items.removeAt(items.size - 1)
                directories.clear(); directories.putAll(beforeDirectories)
                signatures.clear(); signatures.putAll(beforeSignatures)
                groups.clear(); groups.putAll(beforeGroups)
                val kept = previous.locations.firstOrNull { it.path == root }
                entries.addAll(previous.entries.filter { it.location == root })
                items.addAll(previous.items.filter { it.location == root })
                previous.groups.filter { it.location == root }.forEach { groups.putIfAbsent(it.id, it) }
                // An older version listed fewer kinds of files here, and nobody can look now: a time no folder has asks for it later.
                val unread = previous.version < LocalLibraryData.VERSION
                previous.directories.filterKeys { it == root || it.startsWith("$root/") }.forEach { (k, v) -> directories[k] = if (unread) UNREAD else v }
                previous.signatures.filterKeys { it == root || it.startsWith("$root/") }.forEach { (k, v) -> signatures[k] = v }
                LocalLocation(root, if (error is AccessDeniedException) "denied" else if (error is NoSuchFileException) "missing" else "failed",
                    kept?.scanned ?: 0, error.javaClass.simpleName)
            }
            states.add(state)
        }
        // Organizing: series and seasons keep only members that exist; empty groups go.
        val total = entries.size
        progress(Progress("organize", folders, found, 0, total, ""))
        val used = HashSet<String>()
        entries.forEachIndexed { index, entry ->
            if (index % 256 == 0) { check(); progress(Progress("organize", folders, found, index, total, "")) }
            if (entry.seriesId.isNotEmpty()) used.add(entry.seriesId)
            if (entry.seasonId.isNotEmpty()) used.add(entry.seasonId)
        }
        val kept = groups.values.filter { it.id in used }
        progress(Progress("organize", folders, found, total, total, ""))
        return LocalLibraryData(now(), states, directories, entries, kept, unsupported, signatures, items)
    }

    private fun walk(root: String, entries: MutableList<LocalEntry>, items: MutableList<LocalItem>, groups: MutableMap<String, LocalGroup>,
                     directories: MutableMap<String, Long>, signatures: MutableMap<String, Int>, previousAdded: (String) -> Long?) {
        val rootFile = File(root)
        val rootAttributes = Files.readAttributes(rootFile.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        if (!rootAttributes.isDirectory) throw NoSuchFileException(root)
        val stack = ArrayDeque<Pair<String, LocalContext>>()
        stack.addLast(root to LocalContext(root, rootFile.parentFile?.name.orEmpty(), ""))
        while (stack.isNotEmpty()) {
            check()
            val (path, context) = stack.removeLast()
            val listing = try { list(path) } catch (error: Exception) {
                if (path == root) throw error
                unreadable++
                continue // One unreadable sub-folder does not fail its location.
            }
            if (listing == null) {
                hidden++
                // Folders picked below a hidden one were merged into this location, so they are visited from here.
                for (picked in merge(chosen.filter { it.startsWith("$path/") }).reversed())
                    stack.addLast(picked to LocalContext(root, picked.substringBeforeLast('/').substringAfterLast('/')))
                continue
            }
            directories[path] = listing.second
            val directory = listing.first
            signatures[path] = listing.third
            folders++
            val result = LocalLibraryRecognizer.recognize(directory, context, ::readNfo, previousAdded, now())
            for (group in result.groups) groups.putIfAbsent(group.id, group)?.let { existing ->
                // A series found by name in several folders keeps the first; artwork fills in later.
                if (existing.poster == null && group.poster != null) groups[group.id] = existing.copy(poster = group.poster, backdrop = existing.backdrop ?: group.backdrop)
            }
            entries.addAll(result.entries)
            // Videos already counted; whatever else the library lists in this folder.
            val listed = LocalLibraryFiles.listed(directory.files.map { it.name })
            for (name in listed) {
                val file = directory.file(name) ?: continue
                val itemPath = "$path/${file.name}"
                items.add(LocalItem(itemPath, root, file.modified, file.size, previousAdded(itemPath) ?: now(), LocalLibraryFiles.kind(name) ?: continue))
            }
            found += result.entries.size + listed.size
            progress(Progress("discover", folders, found, 0, 0, path.removePrefix(root.substringBeforeLast('/')).trimStart('/')))
            // Children in reverse so the walk visits them in name order.
            for ((name, child) in result.children.entries.reversed()) stack.addLast("$path/$name" to child)
        }
    }

    /** A directory's media-relevant files and folders, or null when a .nomedia hides it and the user did not pick it. */
    private fun list(path: String): Triple<LocalDirectory, Long, Int>? {
        val directory = File(path)
        val modified = Files.getLastModifiedTime(directory.toPath(), LinkOption.NOFOLLOW_LINKS).toMillis()
        val files = ArrayList<LocalFile>()
        val folders = ArrayList<String>()
        val named = ArrayList<String>()
        var marked = false
        Files.newDirectoryStream(directory.toPath()).use { stream ->
            for (child in stream) {
                check()
                val name = child.fileName.toString()
                if (name == ".nomedia" && path !in chosen) { marked = true; break }
                if (name.startsWith(".")) continue
                val attributes = try { Files.readAttributes(child, BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS) }
                    catch (_: Exception) { continue }
                if (attributes.isSymbolicLink || attributes.isOther) continue
                if (attributes.isDirectory) {
                    if (!skipped(name)) named.add(name)
                    if (!skip("$path/$name", name)) folders.add(name)
                } else if (attributes.isRegularFile && relevant(name))
                    files.add(LocalFile(name, attributes.size(), recorded(attributes)))
            }
        }
        if (marked) return null
        folders.sortWith(compareBy { LocalLibraryNames.sortKey(it) })
        files.sortWith(compareBy { LocalLibraryNames.sortKey(it.name) })
        return Triple(LocalDirectory(path, files, folders), modified, signature(files.map { it.name }, named))
    }

    private fun skip(path: String, name: String): Boolean {
        val lower = name.lowercase(Locale.ROOT)
        if (skipped(name)) return true
        if (lower == "data" || lower == "obb") { if (path.substringBeforeLast('/').endsWith("/Android")) return true }
        if (lower == "bdmv" || lower == "certificate" && File(path).parentFile?.let { File(it, "BDMV").isDirectory } == true) {
            // Blu-ray folders are not supported yet; their STREAM clips are not films of their own.
            if (lower == "bdmv") unsupported++
            return true
        }
        return false
    }


    private fun readNfo(path: String): ByteArray? = runCatching {
        val file = File(path)
        if (file.length() > LocalLibraryNfo.MAX_BYTES) null else file.readBytes()
    }.getOrNull()

    private fun check() {
        if (cancelled()) throw Cancelled()
        pause()
    }

    companion object {
        /** The time kept for a folder that was away when a new version read the library again. */
        const val UNREAD = -1L

        /** The time the index keeps for a file. An edit made inside the app has to record the same one: from
         *  Android 14 on it stops at whole seconds and File.lastModified does not. */
        internal fun recorded(attributes: BasicFileAttributes): Long = attributes.lastModifiedTime().toMillis()
        internal fun recorded(file: File): Long =
            runCatching { recorded(Files.readAttributes(file.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)) }
                .getOrElse { file.lastModified() }

        private val skippedFolders = setOf("extrafanart", "extrathumbs", "metadata", "@eadir", "#recycle", "\$recycle.bin", "lost+found")
        fun skipped(name: String): Boolean = name.lowercase(Locale.ROOT).let { it in skippedFolders || it.endsWith(".trickplay") }
        fun relevant(name: String): Boolean {
            val extension = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
            return extension in setOf("nfo", "jpg", "jpeg", "png", "webp") || DvdFolderImage.index(name) || LocalLibraryRecognizer.isVideo(name) ||
                LocalLibraryFiles.kind(name) != null
        }
        fun signature(files: List<String>, folders: List<String>): Int =
            (files.map { "f:" + it.lowercase(Locale.ROOT) } + folders.map { "d:" + it.lowercase(Locale.ROOT) }).sorted().joinToString("\n").hashCode()
        private fun clean(locations: List<String>) = locations.map { it.trimEnd('/') }.filter { it.isNotEmpty() }.distinct().sorted()
        /** Chosen folders without duplicates: a folder inside another chosen one is covered by it. */
        fun merge(locations: List<String>): List<String> {
            val clean = clean(locations)
            return clean.filter { candidate -> clean.none { other -> other != candidate && candidate.startsWith("$other/") } }
        }
    }
}

/** Compares what the library recorded with the disk, without listing unchanged folders or reading files. */
internal object LocalLibraryChanges {
    data class Summary(val added: Int, val removed: Int, val updated: Int, val unavailable: Int) {
        val total get() = added + removed + updated
    }

    fun check(data: LocalLibraryData, cancelled: () -> Boolean = { false }): Summary {
        var added = 0; var removed = 0; var updated = 0; var unavailable = 0
        val byFolder = data.entries.groupBy { it.folder }
        val itemsByFolder = data.items.groupBy { it.folder }
        val known = data.directories.keys
        // A drive that is unplugged, or a chosen folder that is gone, keeps what it had; a scan says the same.
        val absent = data.locations.map { it.path }.filter { !File(it).isDirectory }
        // A chosen folder read without error but not recorded was left out for its .nomedia by an earlier version.
        added += data.locations.count { it.state == "ok" && it.path !in known && it.path !in absent }
        // Previously skipped comics may already be in folders whose timestamps have not changed.
        if (data.version < LocalLibraryData.VERSION && data.locations.any { it.path !in absent }) updated++
        for ((path, modified) in data.directories) {
            if (cancelled()) break
            if (absent.any { path == it || path.startsWith("$it/") }) { unavailable++; continue }
            val current = try { Files.getLastModifiedTime(File(path).toPath(), LinkOption.NOFOLLOW_LINKS).toMillis() }
                catch (_: NoSuchFileException) { removed += (byFolder[path]?.size ?: 0) + (itemsByFolder[path]?.size ?: 0); continue }
                catch (_: Exception) { unavailable++; continue }
            if (current == modified) continue
            if (modified == LocalLibraryScanner.UNREAD) {
                // Back since an update of the app. Reading the folders once records their times again;
                // one that still cannot be listed must not start an update on every visit.
                if (runCatching { Files.newDirectoryStream(File(path).toPath()).close() }.isSuccess) updated++ else unavailable++
                continue
            }
            // Only a folder whose own time moved is listed, and only names that matter are compared.
            val names = try { Files.newDirectoryStream(File(path).toPath()).use { stream -> stream.map { it.fileName.toString() } } }
                catch (_: Exception) { unavailable++; continue }
            val files = names.filter { !it.startsWith(".") && LocalLibraryScanner.relevant(it) && File(path, it).isFile }
            val folders = names.filter { !it.startsWith(".") && !LocalLibraryScanner.skipped(it) && File(path, it).isDirectory }
            if (data.signatures[path] == LocalLibraryScanner.signature(files, folders)) continue
            val previews = InsvPreflight.hidden(files)
            val videos = (files.filter { it !in previews && LocalLibraryRecognizer.isVideo(it) || DvdFolderImage.index(it) } + LocalLibraryFiles.listed(files)).toSet()
            val recorded = (byFolder[path].orEmpty().map { it.basename } + itemsByFolder[path].orEmpty().map { it.basename }).toSet()
            val newFolders = folders.count { "$path/$it" !in known }
            added += (videos - recorded).size + newFolders
            removed += (recorded - videos).size
            if (videos == recorded && newFolders == 0) updated++ // an NFO or a picture came or went
        }
        for (entry in data.entries) {
            if (cancelled()) break
            if (entry.location in absent) continue
            for (stamp in listOfNotNull(LocalStamp(entry.path, entry.modified, entry.size), entry.nfo, entry.poster, entry.backdrop, entry.thumb)) {
                if (!changed(stamp)) continue
                if (stamp.path != entry.path || File(stamp.path).exists()) updated++
                break
            }
        }
        for (group in data.groups) {
            if (cancelled()) break
            if (group.location in absent) continue
            if (listOfNotNull(group.nfo, group.poster, group.backdrop).any(::changed)) updated++
        }
        return Summary(added, removed, updated, unavailable)
    }

    private fun changed(stamp: LocalStamp): Boolean = try {
        val attributes = Files.readAttributes(File(stamp.path).toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        attributes.size() != stamp.size || LocalLibraryScanner.recorded(attributes) != stamp.modified
    } catch (_: Exception) { true }
}
