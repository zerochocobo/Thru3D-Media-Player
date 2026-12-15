package org.vrpassthroughplayer.plugin

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.DataInputStream
import java.io.File
import java.util.UUID

/** Publish a completed private sketch only after the user explicitly asks for a GLB. */
internal object DrawingExport {
    private val leaf = Regex("drawing-[0-9a-f]{32}\\.glb")
    private const val MAX_BYTES = 128L * 1024 * 1024

    internal fun source(files: File, path: String): File? = runCatching {
        val file = File(path).canonicalFile
        require(file.parentFile == File(files.canonicalFile, "doodles") && leaf.matches(file.name))
        require(file.isFile && file.length() in 28L..MAX_BYTES)
        DataInputStream(file.inputStream()).use { input ->
            require(input.readInt() == 0x676c5446 && Integer.reverseBytes(input.readInt()) == 2)
            require(Integer.reverseBytes(input.readInt()).toLong() == file.length())
            val jsonLength = Integer.reverseBytes(input.readInt())
            require(jsonLength in 4..(file.length().toInt() - 20) && jsonLength % 4 == 0)
            require(input.readInt() == 0x4a534f4e)
        }
        file
    }.getOrNull()

    fun save(context: Context, path: String): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false
        val file = source(context.filesDir, path) ?: return false
        val resolver = context.contentResolver
        return runCatching {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, "Drawing-${UUID.randomUUID()}.glb")
                put(MediaStore.MediaColumns.MIME_TYPE, "model/gltf-binary")
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Thru3D/Drawings/")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = checkNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values))
            try {
                val size = file.length()
                checkNotNull(resolver.openOutputStream(uri)).use { sink ->
                    file.inputStream().use { check(it.copyTo(sink) == size) }
                }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                check(resolver.update(uri, values, null, null) == 1)
            } catch (error: Exception) {
                resolver.delete(uri, null, null)
                throw error
            }
        }.isSuccess
    }
}
