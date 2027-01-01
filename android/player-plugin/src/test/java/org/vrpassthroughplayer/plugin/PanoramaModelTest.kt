package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.security.MessageDigest

class PanoramaModelTest {
    @get:Rule val temporary = TemporaryFolder()
    private val bytes = "panorama graph".toByteArray()
    private val spec = JSONObject().put("bytes", bytes.size)
        .put("sha256", MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) })

    @Test fun onlyTheIntactDownloadIsUsed() {
        val file = temporary.newFolder().resolve("pano.mnn")
        fun problem() = runCatching { PanoramaModel.verify(file, spec) {} }.exceptionOrNull()?.message
        assertEquals("model_missing", problem())
        file.writeBytes(ByteArray(bytes.size) { 42 })
        assertEquals("model_missing", problem()); assertFalse(file.exists())
        file.writeBytes(bytes)
        assertNull(problem())
        assertThrows(IllegalStateException::class.java) { PanoramaModel.verify(file, spec) { error("Cancelled") } }
        assertTrue(file.exists())
    }

    /** What Godot downloads is what the engines check. */
    @Test fun downloadListsMatchTheManifests() {
        val root = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "third_party/narration").isDirectory }
        fun read(path: String) = JSONObject(File(root, path).readText())
        fun same(expected: JSONObject, actual: JSONObject) {
            assertEquals(expected.keys().asSequence().toSet(), actual.keys().asSequence().toSet())
            for (name in expected.keys()) for (field in listOf("bytes", "sha256"))
                assertEquals(name, expected.getJSONObject(name).get(field), actual.getJSONObject(name).get(field))
        }
        val voices = read("app/godot/i18n/narration_packs.json")
        for ((code, file) in mapOf("narration" to "model", "clone" to "clone_model")) {
            val manifest = read("third_party/narration/$file.json")
            same(manifest.getJSONObject("files"), voices.getJSONObject(code).getJSONObject("files"))
            assertEquals(manifest.getString("directory"), "narration/" + voices.getJSONObject(code).getString("directory"))
        }
        val listening = read("app/godot/i18n/listening_packs.json")
        val moonshine = read("third_party/moonshine/model.json").getJSONObject("models")
        for (code in listOf("ja", "en", "zh"))
            same(moonshine.getJSONObject(code).getJSONObject("files"), listening.getJSONObject(code).getJSONObject("files"))
        val live = read("app/godot/i18n/live_caption_packs.json")
        val tinyasr = read("third_party/tinyasr/model.json").getJSONObject("models")
        assertEquals(setOf("en", "ja", "zh"), live.keys().asSequence().toSet())
        for (code in live.keys()) {
            val pinned = tinyasr.getJSONObject(code)
            val files = live.getJSONObject(code).getJSONObject("files")
            assertEquals(listOf(pinned.getString("file")), files.keys().asSequence().toList())
            same(JSONObject().put(pinned.getString("file"), pinned), files)
        }
        val panorama = read("app/godot/i18n/panorama_models.json")
        assertEquals(read("models/manifest/da360_panorama.json").getString("mnn_sha256"), panorama.getJSONObject("opencl").getString("sha256"))
        assertEquals(read("models/manifest/da360_panorama_vulkan.json").getString("mnn_sha256"), panorama.getJSONObject("vulkan").getString("sha256"))
    }
}
