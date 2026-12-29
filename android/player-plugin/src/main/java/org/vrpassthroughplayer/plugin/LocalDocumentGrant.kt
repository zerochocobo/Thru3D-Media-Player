package org.vrpassthroughplayer.plugin

import android.content.Context
import android.content.Intent
import android.net.Uri

/** Same grant policy for the real picker and actual cross-UID diagnostics. */
internal object LocalDocumentGrant {
    fun take(context: Context, uri: Uri, flags: Int, write: Boolean = false): Boolean {
        if (uri.scheme != "content" || flags and Intent.FLAG_GRANT_READ_URI_PERMISSION == 0 ||
            flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION == 0) return false
        if (write && flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION != 0) try {
            // Together with reading; a system that will not keep it still keeps reading, below.
            context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        } catch (_: SecurityException) { }
        return try {
            context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            context.contentResolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission }
        } catch (_: SecurityException) { false }
    }
}
