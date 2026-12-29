package org.vrpassthroughplayer.plugin

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.provider.DocumentsContract
import java.nio.file.AccessDeniedException
import java.nio.file.NoSuchFileException
import java.util.concurrent.ConcurrentHashMap

/** All resolver work runs on library/playback workers. Deleting and renaming are only reached through StorageDocumentTree. */
internal class LocalStorageDocuments(managed: () -> Boolean = { false }, private val context: () -> Context?) : StorageDocumentTree.Provider {
    private val temporary = ConcurrentHashMap.newKeySet<String>()
    private val temporaryWritable = ConcurrentHashMap.newKeySet<String>()
    private val queries = ConcurrentHashMap.newKeySet<CancellationSignal>()
    fun cancelQueries() { queries.toList().forEach { it.cancel() } }
    val tree = StorageDocumentTree(this, managed)
    private fun resolver() = context()?.contentResolver ?: error("Storage device unavailable")
    override fun grants(): List<String> = (resolver().persistedUriPermissions.filter { it.isReadPermission }.map { it.uri.toString() } + temporary).distinct()
    override fun writable(tree: String) = tree in temporaryWritable || resolver().persistedUriPermissions.any {
        it.isWritePermission && runCatching { StorageDocumentPolicy.tree(StorageDocumentPolicy.parse(it.uri.toString()).tree) == tree }.getOrDefault(false) }
    private fun document(uri: String) = StorageDocumentPolicy.parse(uri).let {
        DocumentsContract.buildDocumentUriUsingTree(Uri.parse(StorageDocumentPolicy.tree(it.tree)), it.document.text) }
    override fun delete(uri: String) = check(DocumentsContract.deleteDocument(resolver(), document(uri))) { "Delete result needs checking" }
    override fun rename(uri: String, name: String): String {
        val renamed = DocumentsContract.renameDocument(resolver(), document(uri), name) ?: error("Rename failed; check the folder")
        return StorageDocumentPolicy.parse(renamed.toString()).let { StorageDocumentPolicy.document(it.tree, it.document) }
    }
    fun accept(uri: Uri, flags: Int, expectedVolume: String): Boolean {
        val at = StorageDocumentPolicy.parse(uri.toString())
        require(at.tree.volume.equals(expectedVolume, true)) { "Select a folder on this storage device" }
        if (flags and Intent.FLAG_GRANT_READ_URI_PERMISSION == 0) throw AccessDeniedException("document")
        val doc = StorageDocumentPolicy.document(at.tree, at.tree)
        val metadata = query(doc, false).firstOrNull { it.id == at.tree.text && it.directory }
            ?: throw NoSuchFileException("document")
        check(metadata.directory)
        query(doc, true) // Preflight the actual grant before reporting success.
        val persistent = context()?.let { LocalDocumentGrant.take(it, uri, flags, write = true) } == true
        temporary.add(StorageDocumentPolicy.tree(at.tree))
        if (flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION != 0) temporaryWritable.add(StorageDocumentPolicy.tree(at.tree))
        if (PlaybackPrivacy.diagnostics) android.util.Log.i("ThruStorage", "directory_grant persistent=$persistent writable=${writable(StorageDocumentPolicy.tree(at.tree))}")
        return persistent
    }
    override fun query(uri: String, children: Boolean): List<StorageDocumentTree.Entry> {
        val at = StorageDocumentPolicy.parse(uri)
        val base = Uri.parse(StorageDocumentPolicy.tree(at.tree))
        val target = if (children) DocumentsContract.buildChildDocumentsUriUsingTree(base, at.document.text)
            else DocumentsContract.buildDocumentUriUsingTree(base, at.document.text)
        val fields = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE, DocumentsContract.Document.COLUMN_SIZE, DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            DocumentsContract.Document.COLUMN_FLAGS)
        val cancellation = CancellationSignal()
        queries.add(cancellation)
        return try { resolver().query(target, fields, null, null, null, cancellation)?.use { cursor ->
            buildList { while (cursor.moveToNext()) {
                cancellation.throwIfCanceled()
                val flags = if (cursor.isNull(5)) 0 else cursor.getInt(5)
                if (flags and DocumentsContract.Document.FLAG_VIRTUAL_DOCUMENT != 0) continue
                val id = cursor.getString(0) ?: continue
                val name = cursor.getString(1) ?: continue
                add(StorageDocumentTree.Entry(id, name, cursor.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR,
                    if (cursor.isNull(3)) -1 else cursor.getLong(3), if (cursor.isNull(4)) -1 else cursor.getLong(4),
                    flags and DocumentsContract.Document.FLAG_SUPPORTS_DELETE != 0, flags and DocumentsContract.Document.FLAG_SUPPORTS_RENAME != 0))
            } }
        } ?: error("Storage folder could not be read") } finally { queries.remove(cancellation) }
    }
    fun siblings(uri: String) = StorageDocumentPolicy.parent(uri)?.let { tree.directory(it, false) } ?: org.json.JSONArray()
    fun owns(uri: String) = runCatching { StorageDocumentPolicy.parse(uri); true }.getOrDefault(false)
    fun initialUri(volume: String): Uri = DocumentsContract.buildDocumentUri(StorageDocumentPolicy.AUTHORITY, "$volume:")
}
