package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.attribute.BasicFileAttributes
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Single file, same filesystem. Neither the trash nor the restore path calls deleteFile. */
internal object MediaFileMove {
    const val BIN = ".thru3d_deleted"
    const val CHANGED = "File changed; refresh the folder"
    const val EXISTS = "A file with that name already exists"
    const val FAILED = "Move failed. Check the folder"
    const val UNKNOWN = "Move result unknown. Check both folders"

    data class Stamp(val size: Long, val modified: Long, val key: String = "")
    interface Store {
        fun directory(path: String, create: Boolean)
        fun stamp(path: String): Stamp?
        fun move(from: String, to: String, expected: Stamp)
        fun uri(path: String): String
    }

    fun run(store: Store, source: String, request: JSONObject, authorize: () -> Unit): JSONObject {
        val op = request.getString("operation")
        val parent = source.substringBeforeLast('/')
        val name = source.substringAfterLast('/')
        require(name == request.getString("title") && validName(name) && MediaKinds.renameableFileName(name)) { CHANGED }
        val restore = op == "restore"
        val root = if (restore) {
            require(parent.substringAfterLast('/') == BIN) { CHANGED }
            parent.substringBeforeLast('/')
        } else parent
        require(root.isNotEmpty() && root.split('/').none { it.startsWith('.') }) { CHANGED }
        val target = when (op) {
            "trash" -> {
                // Whatever the lists can delete one by one. Discs and link files are left where they are.
                require(name.substringAfterLast('.').lowercase() !in setOf("iso", "strm", "ifo", "img", "bdmv")) { CHANGED }
                "$parent/$BIN"
            }
            "restore" -> root
            "move" -> request.getString("destination").also { dir ->
                require(dir.isNotEmpty() && dir != parent && dir.split('/').none { it.startsWith('.') }) { CHANGED }
            }
            else -> error(FAILED)
        }
        val original = if (restore) request.optString("original_name", name) else name
        require(validName(original) && (name == original ||
            name.endsWith("_$original") && name.removeSuffix(original).matches(Regex("[0-9]{8}-[0-9]{6}(-[0-9]+)?_")))) { CHANGED }

        authorize()
        store.directory(parent, false)
        val before = store.stamp(source) ?: error(CHANGED)
        require(before.size > 0 && before.modified > 0) { CHANGED }
        MediaDeletePolicy.unchanged(before.size, before.modified, request.getLong("size"), request.getLong("modified"))
        require(request.getLong("modified") > 0 && request.optString("move_key").let { it.isEmpty() || it == before.key }) { CHANGED }
        store.directory(target, op == "trash")
        var file = "$target/$original"
        if (store.stamp(file) != null) {
            check(op == "trash") { EXISTS }
            val prefix = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.ROOT).format(Date())
            file = "$target/${prefix}_$name"
            var serial = 0
            while (store.stamp(file) != null) {
                check(++serial <= 100) { EXISTS }
                file = "$target/$prefix-${serial}_$name"
            }
        }
        authorize()
        check(store.stamp(source) == before) { CHANGED }
        try {
            store.move(source, file, before)
        } catch (failure: Exception) {
            // A lost SMB reply is not evidence of failure. Inspect once, never resend.
            val state = runCatching { store.stamp(source) to store.stamp(file) }.getOrNull() ?: error(UNKNOWN)
            if (state.first == before) throw failure
            if (state.first != null || state.second != before) error(UNKNOWN)
        }
        val after = runCatching {
            check(store.stamp(source) == null)
            store.stamp(file)
        }.getOrNull() ?: error(UNKNOWN)
        // Shared storage can expose a new file key at the new path. Keep that key for undo.
        check(after.size == before.size && after.modified == before.modified) { UNKNOWN }
        return JSONObject().put("state", "ready").put("new_uri", store.uri(file))
            .put("new_title", file.substringAfterLast('/')).put("size", after.size)
            .put("modified", after.modified).put("move_key", after.key)
    }

    private fun validName(name: String) = name.isNotEmpty() && !name.startsWith('.') &&
        name.none { it.isISOControl() || it == '/' || it == '\\' }

    /** Reserve a brand-new destination exclusively. Android shared storage may reject
     * RENAME_NOREPLACE. Os.rename never copies a large file across filesystems. */
    class Local(private val root: File, private val rename: (String, String) -> Unit,
                private val toUri: (File) -> String) : Store {
        private fun attributes(path: File) = Files.readAttributes(path.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        private fun checked(path: String): File {
            val file = File(path)
            require(file.absoluteFile.invariantSeparatorsPath == path && file.canonicalFile.invariantSeparatorsPath == path &&
                file.toPath().startsWith(root.toPath()) && !("$path/").contains("/Android/")) { CHANGED }
            return file
        }
        override fun uri(path: String) = toUri(checked(path))
        override fun directory(path: String, create: Boolean) {
            val folder = checked(path)
            if (create && !folder.exists()) check(folder.mkdir() || folder.isDirectory) { FAILED }
            check(attributes(checked(path)).isDirectory && folder.canWrite()) { FAILED }
        }
        override fun stamp(path: String): Stamp? {
            val file = checked(path)
            val a = try { attributes(file) } catch (_: java.nio.file.NoSuchFileException) { return null }
            check(a.isRegularFile) { CHANGED }
            // The time the listing gives: from Android 14 on the attributes stop at whole seconds, and
            // every move was refused as a changed file.
            return Stamp(a.size(), file.lastModified(), a.fileKey()?.toString().orEmpty())
        }
        override fun move(from: String, to: String, expected: Stamp) {
            val destination = checked(to)
            check(destination.createNewFile()) { EXISTS }
            val reservation = attributes(destination).fileKey()
            try {
                check(stamp(from) == expected && attributes(checked(to)).let {
                    it.isRegularFile && it.size() == 0L && it.fileKey() == reservation
                }) { CHANGED }
                rename(from, to)
            } catch (failure: Exception) {
                // Only clean an empty reservation we still own. Never unlink a media file.
                runCatching {
                    if (reservation != null && attributes(checked(to)).let {
                        it.isRegularFile && it.size() == 0L && it.fileKey() == reservation
                    }) Files.delete(destination.toPath())
                }
                throw failure
            }
        }
    }
}
