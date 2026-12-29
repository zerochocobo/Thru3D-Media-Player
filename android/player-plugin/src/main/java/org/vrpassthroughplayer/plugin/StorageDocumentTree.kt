package org.vrpassthroughplayer.plugin

import java.net.URI
import java.net.URLEncoder
import java.nio.file.AccessDeniedException
import java.nio.file.NoSuchFileException
import org.json.JSONArray
import org.json.JSONObject

/** External-storage document identities. A tree grant never authorizes another volume or parent. */
internal object StorageDocumentPolicy {
    const val AUTHORITY = "com.android.externalstorage.documents"
    data class Id(val volume: String, val path: String) {
        val text get() = "$volume:$path"
        fun contains(other: Id) = volume.equals(other.volume, true) &&
            (path.isEmpty() || path == other.path || other.path.startsWith("$path/"))
    }
    data class Location(val tree: Id, val document: Id)
    fun id(text: String): Id {
        val split = text.indexOf(':')
        require(split > 0)
        val volume = text.substring(0, split)
        val path = text.substring(split + 1)
        require(Regex("[A-Za-z0-9-]{1,64}").matches(volume))
        require(path.isEmpty() || path.split('/').all { it.isNotEmpty() && it !in listOf(".", "..") && it.none { c -> c == '\\' || c.code < 32 } })
        return Id(volume, path)
    }
    fun parse(text: String): Location {
        val uri = URI(text)
        require(uri.scheme == "content" && uri.rawAuthority == AUTHORITY && uri.rawQuery == null && uri.rawFragment == null)
        val parts = uri.rawPath.split('/')
        require(parts.size in listOf(3, 5) && parts[0].isEmpty() && parts[1] == "tree")
        fun decode(value: String) = URI("content://x/$value").path.removePrefix("/")
        val tree = id(decode(parts[2]))
        val doc = if (parts.size == 3) tree else {
            require(parts[3] == "document"); id(decode(parts[4]))
        }
        require(tree.contains(doc))
        return Location(tree, doc)
    }
    private fun encoded(value: String) = URLEncoder.encode(value, "UTF-8").replace("+", "%20")
    fun tree(id: Id) = "content://$AUTHORITY/tree/${encoded(id.text)}"
    fun document(tree: Id, document: Id): String {
        require(tree.contains(document))
        return tree(tree) + "/document/" + encoded(document.text)
    }
    fun parent(uri: String): String? {
        val at = parse(uri)
        if (at.tree == at.document) return null
        return document(at.tree, Id(at.document.volume, at.document.path.substringBeforeLast('/', "")))
    }
    fun relative(origin: String, value: String): String {
        val at = parse(origin)
        require(!value.startsWith('/') && '\\' !in value)
        val parts = at.document.path.substringBeforeLast('/', "").split('/').filter(String::isNotEmpty).toMutableList()
        val minimum = at.tree.path.split('/').count(String::isNotEmpty)
        for (part in value.split('/')) when (part) {
            "", "." -> Unit
            ".." -> { require(parts.size > minimum); parts.removeAt(parts.lastIndex) }
            else -> { require(part.none { it.code < 32 }); parts.add(part) }
        }
        return document(at.tree, id(at.document.volume + ":" + parts.joinToString("/")))
    }
}

/** Provider-independent tree browser. A file may be deleted or renamed (user decision 2026-12-29) where the system says
 *  the drive takes it, the grant covers writing, and file management is on ([managed]). */
internal class StorageDocumentTree(private val provider: Provider, private val managed: () -> Boolean = { false }) {
    data class Entry(val id: String, val name: String, val directory: Boolean, val size: Long = -1, val modified: Long = -1,
        val canDelete: Boolean = false, val canRename: Boolean = false)
    interface Provider {
        fun grants(): List<String>
        fun query(uri: String, children: Boolean): List<Entry>
        /** Whether the grant for [tree] covers writing; those given before 2026-12-29 were for reading only. */
        fun writable(tree: String): Boolean = false
        fun delete(uri: String) { throw AccessDeniedException("document") }
        /** Returns where the document is afterwards. */
        fun rename(uri: String, name: String): String = throw AccessDeniedException("document")
    }
    fun grants(volume: String): List<StorageDocumentPolicy.Id> = provider.grants().mapNotNull {
        runCatching { StorageDocumentPolicy.parse(it).tree }.getOrNull()?.takeIf { root -> root.volume.equals(volume, true) }
    }.distinct().sortedBy { it.path.length }.fold(mutableListOf()) { roots, next ->
        if (roots.none { it.contains(next) }) roots.add(next)
        roots
    }
    fun authorized(uri: String): Boolean = runCatching {
        val at = StorageDocumentPolicy.parse(uri)
        provider.grants().any { runCatching { StorageDocumentPolicy.parse(it).tree == at.tree }.getOrDefault(false) }
    }.getOrDefault(false)
    fun directory(uri: String, mediaOnly: Boolean = true): JSONArray {
        if (!authorized(uri)) throw AccessDeniedException("document")
        val at = StorageDocumentPolicy.parse(uri)
        val rows = provider.query(uri, true)
        // Only from the list: whoever asks for every file is looking for the other lens (CZ4TUZ3R).
        val previews = if (mediaOnly) InsvPreflight.hidden(rows.map { it.name }) else emptySet()
        val entries = rows.filter { row ->
            val child = runCatching { StorageDocumentPolicy.id(row.id) }.getOrNull()
            child != null && at.document.contains(child) && child != at.document &&
                child.path.substringBeforeLast('/', "") == at.document.path && validName(row.name) &&
                !row.name.startsWith('.') && row.name !in previews && (row.directory || !mediaOnly || MediaKinds.listedFileName(row.name))
        }.sortedWith(compareBy({ !it.directory }, { it.name.lowercase() }))
        return JSONArray().apply { entries.forEach { put(row(at.tree, it)) } }
    }
    /** A selected subfolder stays explicit: it is never silently presented as the disk root. */
    fun root(volume: String, mediaOnly: Boolean = true): JSONArray {
        val roots = grants(volume)
        if (roots.isEmpty()) throw AccessDeniedException("document")
        roots.firstOrNull { it.path.isEmpty() }?.let { return directory(StorageDocumentPolicy.document(it, it), mediaOnly) }
        return JSONArray().apply { roots.forEach { tree ->
            val uri = StorageDocumentPolicy.document(tree, tree)
            val entry = provider.query(uri, false).firstOrNull { it.id == tree.text && it.directory }
                ?: throw NoSuchFileException("document")
            put(row(tree, entry))
        } }
    }
    fun filePath(path: String, root: String, volume: String, mediaOnly: Boolean = true): JSONArray {
        val relative = path.removePrefix(root.trimEnd('/')).trimStart('/')
        if (relative.isEmpty()) return root(volume, mediaOnly)
        val doc = StorageDocumentPolicy.id("$volume:$relative")
        val tree = grants(volume).firstOrNull { it.contains(doc) } ?: throw AccessDeniedException("document")
        return directory(StorageDocumentPolicy.document(tree, doc), mediaOnly)
    }
    /** What was granted itself stays, and so do the folders apps keep their data in. */
    private fun editable(tree: StorageDocumentPolicy.Id, document: StorageDocumentPolicy.Id) =
        document != tree && document.path.isNotEmpty() && !"/${document.path}/".contains("/Android/")
    private class Target(val at: StorageDocumentPolicy.Location, val parent: String, val siblings: List<Entry>) {
        val entry get() = siblings.firstOrNull { it.id == at.document.text }
    }
    private fun target(uri: String): Target {
        if (!authorized(uri)) throw IllegalStateException(DENIED)
        val at = StorageDocumentPolicy.parse(uri)
        require(editable(at.tree, at.document)) { "File deletion unavailable for this source" }
        val parent = requireNotNull(StorageDocumentPolicy.parent(uri))
        return Target(at, parent, provider.query(parent, true))
    }
    private fun writable(target: Target) =
        check(managed() && provider.writable(StorageDocumentPolicy.tree(target.at.tree))) { DENIED }

    /** As LocalVideoLibrary.deleteFile does it for a path: what is asked for must still be what was listed. */
    fun delete(request: JSONObject, inspect: Boolean, prepare: Boolean = false): JSONObject {
        val uri = request.getString("uri")
        val target = target(uri)
        val entry = target.entry
        if (inspect) return JSONObject().put("exists", entry != null)
        writable(target)
        val folder = request.optBoolean("folder")
        checkNotNull(entry) { "File changed; refresh the folder" }
        check(entry.canDelete) { DENIED }
        if (folder) {
            check(entry.directory) { "Folder changed; check its contents again" }
            val plan = contents(target.at.tree, entry)
            if (prepare) return plan.summary()
            plan.verify(request)
            var removed = 0
            // Everything in a folder before the folder. The system deletes a folder with whatever is in it: only an
            // empty one is given to it, so that nothing goes that was not counted.
            for (item in plan.entries.sortedByDescending { if (it.path.isEmpty()) -1 else it.path.count { c -> c == '/' } * 2 + if (it.folder) 0 else 1 }) {
                val location = StorageDocumentPolicy.document(target.at.tree, inside(target.at.document, item.path))
                try {
                    if (item.folder) check(provider.query(location, true).isEmpty())
                    provider.delete(location)
                } catch (_: Exception) {
                    return JSONObject().put("partial", removed > 0).put("state", "uncertain")
                        .put("error", if (removed > 0) "Some contents were deleted; check the folder" else "Delete result needs checking")
                }
                removed++
            }
        } else {
            require(!entry.directory && MediaKinds.supportedFileName(entry.name)) { "File deletion unavailable for this source" }
            MediaDeletePolicy.unchanged(entry.size, entry.modified, request.getLong("size"), request.getLong("modified"))
            provider.delete(uri)
        }
        check(target(uri).entry == null) { "Delete result needs checking" }
        return JSONObject().put("deleted", true)
    }
    private fun inside(folder: StorageDocumentPolicy.Id, path: String) =
        if (path.isEmpty()) folder else StorageDocumentPolicy.Id(folder.volume, folder.path + "/" + path)
    private fun contents(tree: StorageDocumentPolicy.Id, root: Entry): DeleteTree {
        val top = StorageDocumentPolicy.id(root.id)
        val entries = ArrayList<DeleteTree.Entry>()
        fun visit(entry: Entry, path: String, depth: Int) {
            check(depth <= 64 && entries.size < DeleteTree.LIMIT) { "Folder too large to delete" }
            entries.add(DeleteTree.Entry(path, entry.directory, if (entry.directory) 0 else entry.size, entry.modified))
            if (!entry.directory) return
            for (child in provider.query(StorageDocumentPolicy.document(tree, inside(top, path)), true)) {
                val next = if (path.isEmpty()) child.name else path + "/" + child.name
                check(validName(child.name) && child.id == inside(top, next).text) { "Folder contains unsupported links" }
                visit(child, next, depth + 1)
            }
        }
        visit(root, "", 0)
        return DeleteTree(entries)
    }

    fun rename(request: JSONObject, prepare: Boolean): JSONObject {
        val target = target(request.getString("uri"))
        writable(target)
        val entry = checkNotNull(target.entry) { "File changed; refresh the folder" }
        check(!entry.directory && entry.canRename) { DENIED }
        MediaDeletePolicy.unchanged(entry.size, entry.modified, request.getLong("size"), request.getLong("modified"))
        val files = target.siblings.filter { !it.directory && it.canRename }.associateBy { it.name }
        val bundle = RenameBundle(entry.name, request.getString("new_name"), files.keys, request.optBoolean("include_same_name", true))
        val taken = target.siblings.map { it.name.lowercase(java.util.Locale.ROOT) }.toSet()
        check(bundle.moves.none { it.to.lowercase(java.util.Locale.ROOT) in taken }) { "A file with that name already exists" }
        val fingerprint = bundle.fingerprint { files.getValue(it).let { file -> file.size to file.modified } }
        fun location(name: String) = StorageDocumentPolicy.relative(request.getString("uri"), name)
        val preview = bundle.preview().apply {
            for (i in 0 until length()) getJSONObject(i).apply {
                put("old_uri", location(getString("from"))); put("new_uri", location(getString("to")))
                put("size", files.getValue(getString("from")).size)
            }
        }
        if (prepare) return JSONObject().put("preview", true).put("plan", fingerprint).put("moves", preview)
        check(fingerprint == request.optString("plan")) { "Folder changed; check its contents again" }
        return bundle.execute(inspect = { move ->
            val now = provider.query(target.parent, true).associateBy { it.name }
            val same = files.getValue(move.from)
            fun matches(name: String) = now[name]?.let { !it.directory && it.size == same.size && it.modified == same.modified } == true
            if (matches(move.from) && move.to !in now) 0 else if (matches(move.to) && move.from !in now) 1 else -1
        }) { from, to ->
            // Where the name is taken after all the system picks another one instead of refusing.
            val now = provider.rename(location(from), to)
            if (now != location(to)) { runCatching { provider.rename(now, from) }; throw IllegalStateException("Rename failed; check the folder") }
        }.put("moves", preview).put("new_uri", location(bundle.moves[0].to)).put("new_title", bundle.moves[0].to)
    }
    private companion object { const val DENIED = "File deletion permission denied" }
    private fun validName(name: String) = name.isNotEmpty() && name !in listOf(".", "..") && name.none { it == '/' || it == '\\' || it.code < 32 }
    private fun row(tree: StorageDocumentPolicy.Id, entry: Entry): JSONObject {
        val document = StorageDocumentPolicy.id(entry.id)
        val uri = StorageDocumentPolicy.document(tree, document)
        val editable = entry.canDelete && editable(tree, document)
        val granted = editable && provider.writable(StorageDocumentPolicy.tree(tree))
        return JSONObject().put("id", uri).put("uri", uri).put("title", entry.name).put("container", entry.directory)
            .put("size", entry.size).put("modified", entry.modified).put("kind", if (entry.directory) "folder" else MediaKinds.fileNameKind(entry.name))
            .put("read_only", !editable).put("management_available", granted).put("write_grant_needed", editable && !granted)
            .put("delete_uri", uri).put("can_delete", granted && managed())
            .put("can_rename", granted && managed() && !entry.directory && entry.canRename && MediaKinds.renameableFileName(entry.name))
            .put("delete_reason", DENIED)
            .apply { if (entry.directory && BlurayFolderImage.named(entry.name)) put("disc_uri", uri) }
    }
}
