package org.vrpassthroughplayer.plugin

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.util.UUID

/** Only reached by the explicit export button. Never inherit a source name or its metadata. */
internal object PhotoSplatExport {
    fun save(context: Context, bytes: ByteArray): Boolean = runCatching {
        require(bytes.size in 32..(300_000 * 32) && bytes.size % 32 == 0)
        val name = "Portrait-${UUID.randomUUID()}.splat"
        val folder = "Thru3D/Portraits"
        if (Build.VERSION.SDK_INT >= 29) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/octet-stream")
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/" + folder)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = checkNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values))
            try {
                checkNotNull(resolver.openOutputStream(uri)).use { it.write(bytes) }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                check(resolver.update(uri, values, null, null) == 1)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), folder)
            check(dir.isDirectory || dir.mkdirs())
            val output = File(dir, name)
            check(output.createNewFile())
            try {
                output.writeBytes(bytes)
            } catch (e: Exception) {
                output.delete()
                throw e
            }
        }
    }.isSuccess
}
