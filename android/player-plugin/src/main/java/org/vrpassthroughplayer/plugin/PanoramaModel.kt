package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/** The 360 panorama depth model, downloaded by Godot's panorama_model.gd: one graph for OpenCL headsets,
 * another for Vulkan ones (Quest 2). A headset only ever fetches its own. */
internal object PanoramaModel {
    /** "opencl" or "vulkan"; empty where neither GPU runtime works. Probes them the first time: a worker's call. */
    val backend: String by lazy {
        if (DepthNative.unavailable != null) "" else runCatching { DepthNative.panoramaBackend() }.getOrDefault("")
    }
    @Volatile private var checked = ""

    private fun spec(context: Context): JSONObject =
        context.assets.open("panorama_models.json").bufferedReader().use { JSONObject(it.readText()) }.getJSONObject(backend)

    fun file(context: Context): File = File(File(context.filesDir, "panorama_models"), spec(context).getString("file"))

    /** Its digest is checked once a run. A damaged file is dropped, so that the menu offers the download again. */
    fun verified(context: Context, checkCurrent: () -> Unit): File {
        check(backend.isNotEmpty()) { "Panorama depth has no GPU runtime" }
        val file = file(context)
        if (file.isFile && checked == file.path) return file
        return verify(file, spec(context), checkCurrent).also { checked = it.path }
    }

    fun verify(file: File, spec: JSONObject, checkCurrent: () -> Unit): File {
        check(file.isFile) { "model_missing" }
        val digest = MessageDigest.getInstance("SHA-256")
        if (file.length() == spec.getLong("bytes")) file.inputStream().use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                checkCurrent()
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        if (digest.digest().joinToString("") { "%02x".format(it) } != spec.getString("sha256")) {
            file.delete()
            error("model_missing")
        }
        return file
    }
}
