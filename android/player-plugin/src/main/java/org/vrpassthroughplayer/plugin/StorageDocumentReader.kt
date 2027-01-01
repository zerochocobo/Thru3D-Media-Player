package org.vrpassthroughplayer.plugin

import android.content.ContentResolver
import android.net.Uri
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.os.RemoteException
import android.provider.OpenableColumns
import java.io.Closeable
import java.io.FileNotFoundException
import java.io.IOException

internal class StorageProviderUnavailable(cause: Throwable? = null) :
    IOException("System storage provider could not open the file", cause)

/** Android 10 wraps a provider RPC failure in FileNotFoundException; it is not ENOENT. */
internal object StorageDocumentReadPolicy {
    fun providerFailure(error: Throwable): Boolean = error is StorageProviderUnavailable ||
        error is FileNotFoundException && error.message.orEmpty().startsWith("Failed opening content provider:")

    /** an IllegalArgumentException from the resolver said nothing about why. The system's
     * own wording tells a removed volume from an address no provider answers for. */
    fun failureKind(error: Throwable): String {
        val text = generateSequence(error) { it.cause }.take(4).joinToString(" ") { it.message.orEmpty() }.lowercase()
        return when {
            text.isBlank() -> "none"
            "no root" in text || "missing root" in text -> "no_root"
            "unknown authority" in text || "failed to find provider" in text -> "no_provider"
            "unknown uri" in text || "unsupported uri" in text || "invalid uri" in text || "not a document" in text -> "bad_address"
            "not a child" in text || "is not a descendant" in text || "is child" in text -> "outside_grant"
            "permission" in text || "denied" in text -> "denied"
            "no such file" in text || "enoent" in text || "not found" in text || "missing file" in text -> "missing"
            "volume" in text || "not mounted" in text || "ejected" in text -> "volume"
            else -> "other"
        }
    }
    /** The USB stick or memory card the address names is not plugged in: "choose another file" was no help. */
    fun volumeAbsent(error: Throwable): Boolean =
        (error is IllegalArgumentException || error is FileNotFoundException) && failureKind(error) == "no_root"

    @Volatile var RESTART_WAITS_MS = longArrayOf(500, 1500)
    /** Called with the wait after which a restarted provider answered. */
    @Volatile var restarted: (Long) -> Unit = {}

    fun <T> open(uri: String, normal: () -> T, direct: () -> T): T {
        try { return normal() }
        catch (initial: FileNotFoundException) {
            if (!providerFailure(initial) || !runCatching {
                    StorageDocumentPolicy.parse(uri).document.path.isNotEmpty()
                }.getOrDefault(false)) throw initial
            // One alternate read-only RPC, same URI/grant. Never guess a filesystem path.
            var last: Exception = try { return direct() } catch (error: Exception) { error }
            // The provider's process died (DeadObjectException 6 ms
            // after the first failure). Android starts it again; ask once it has had time to.
            for (wait in RESTART_WAITS_MS) {
                if (!providerFailure(last)) break
                try { Thread.sleep(wait) } catch (_: InterruptedException) { Thread.currentThread().interrupt(); break }
                last = try { return normal().also { restarted(wait) } } catch (error: Exception) { error }
            }
            if (last !== initial) last.addSuppressed(initial)
            throw last
        }
    }
}

/** The direct provider client stays alive until its file descriptor is no longer read. */
internal class StorageDocumentRead<T : Closeable>(val descriptor: T, private val provider: AutoCloseable? = null) : Closeable {
    private var closed = false
    @Synchronized override fun close() {
        if (closed) return
        closed = true
        try { descriptor.close() } finally { provider?.close() }
    }
}

internal object StorageDocumentReader {
    const val IMPLEMENTATION = "provider_openfile_trace_v1"

    /** Some streaming providers implement openFile but do not provide document metadata. */
    fun displayName(resolver: ContentResolver, uri: Uri): String? = try {
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (column >= 0 && cursor.moveToFirst()) cursor.getString(column) else null
        }
    } catch (_: Exception) { null }

    /** Fixed route, exception class and one of a few fixed kinds; never a URI, label, media name or exception message. */
    private fun trace(stage: String, error: Exception? = null) {
        if (PlaybackPrivacy.diagnostics) android.util.Log.i("ThruStorage", "document_open stage=$stage" +
            (error?.let { " error=${it.javaClass.simpleName} cause=${it.cause?.javaClass?.simpleName ?: "none"} kind=${StorageDocumentReadPolicy.failureKind(it)}" } ?: ""))
    }
    init { StorageDocumentReadPolicy.restarted = { wait -> trace("restart_succeeded_after_${wait}ms") } }
    private fun <T> observed(route: String, action: () -> T): T {
        if (route == "direct") trace("direct_start")
        try {
            return action().also { if (route == "direct") trace("direct_succeeded") }
        } catch (error: Exception) {
            trace("${route}_failed", error)
            throw error
        }
    }
    fun open(resolver: ContentResolver, uri: Uri, cancellation: CancellationSignal? = null): StorageDocumentRead<ParcelFileDescriptor> =
        StorageDocumentReadPolicy.open(uri.toString(), normal = { observed("resolver") {
            StorageDocumentRead(resolver.openFileDescriptor(uri, "r", cancellation) ?: throw FileNotFoundException())
        } }, direct = { observed("direct") {
            cancellation?.throwIfCanceled()
            val client = resolver.acquireContentProviderClient(uri) ?: throw StorageProviderUnavailable()
            try {
                val fd = client.openFile(uri, "r", cancellation) ?: throw StorageProviderUnavailable()
                StorageDocumentRead(fd, client)
            } catch (error: Exception) {
                client.close()
                if (error is RemoteException) throw StorageProviderUnavailable(error)
                throw error
            }
        } })
}
