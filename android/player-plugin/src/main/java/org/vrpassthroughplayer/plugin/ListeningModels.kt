package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/** Only the two reviewed backends are selectable. Never load a path supplied by a task. */
internal object ListeningModels {
    const val BUILTIN = "moonshine"
    const val SENSE = "sensevoice"
    const val MARKER = "c71f0ce00bec-f449eb28dc56.ready"
    private val files = listOf(
        Asset("sensevoice-c71f0ce00bec.onnx",239233841L,"c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51"),
        Asset("sensevoice-f449eb28dc56.txt",315894L,"f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc")
    )
    private data class Asset(val name: String, val bytes: Long, val sha: String)
    private val bundled = setOf("ja","en")
    private val moonshine = bundled + setOf("zh","de","es","ar")
    // "auto" is retained solely for pre-existing SenseVoice tasks.
    private val senseLanguages = setOf("ja","en","zh","ko","yue","auto")
    val languages = moonshine + senseLanguages
    fun supports(backend: String, language: String) = when (backend) {
        BUILTIN -> language in moonshine
        SENSE -> language in senseLanguages
        else -> false
    }
    fun directory(filesDir: File) = File(filesDir,"listening_models")
    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }
    // Language is already part of the cache key. Pin segmentation and cleanup with the weights.
    val senseId = hex(MessageDigest.getInstance("SHA-256").digest(
        ("sensevoice-silero8-v1|" + files.joinToString("|") { it.sha }).toByteArray()))
    private fun manifest(app: Context): JSONObject {
        val base = app.assets.open("moonshine/model.json").bufferedReader().use { JSONObject(it.readText()) }
        val packs = app.assets.open("listening_packs.json").bufferedReader().use { JSONObject(it.readText()) }
        for (code in moonshine - bundled) base.getJSONObject("models").put(code, packs.getJSONObject(code))
        return base
    }

    // Reuse the private directory from older APKs. Optional weights must pass
    // the same per-file SHA-256 checks before offline, film or live inference.
    fun prepareMoonshine(app: Context, language: String, active: () -> Boolean,
                         progress: (Long,Long) -> Unit = {_,_ ->}): File {
        require(language in moonshine)
        val bundle = manifest(app).getJSONObject("models").getJSONObject(language)
        val directory = File(app.filesDir,"listening/$language")
        val items = bundle.getJSONObject("files")
        val bytes = items.keys().asSequence().sumOf { items.getJSONObject(it).getLong("bytes") }
        var checked = 0L
        progress(0,bytes)
        NarrationModels.ensure(directory,items,{ name ->
            check(language in bundled) { "model_missing" }
            app.assets.open(bundle.getString("directory")+"/"+name)
        },active) {
            checked += it
            progress(checked,bytes)
        }
        return directory
    }
    fun identity(app: Context, backend: String, language: String): String {
        require(supports(backend,language))
        return if (backend == SENSE) senseId else ListeningCueCache.modelIdentity(manifest(app),language)
    }

    fun verify(root: File, active: () -> Boolean): List<File> {
        val ready = File(root,MARKER)
        check(ready.isFile) { "model_missing" }
        return files.map { asset ->
            check(active()) { "Cancelled" }
            val file = File(root,asset.name)
            val digest = MessageDigest.getInstance("SHA-256")
            if (file.isFile && file.length() == asset.bytes) {
                file.inputStream().use { input ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) {
                        check(active()) { "Cancelled" }
                        val n = input.read(buffer)
                        if (n < 0) break
                        digest.update(buffer,0,n)
                    }
                }
            }
            if (hex(digest.digest()) != asset.sha) {
                ready.delete()
                error("model_missing")
            }
            file
        }
    }

    /** Worker only. Do not hold the inference gate while checking files. */
    fun create(app: Context, backend: String, language: String, active: () -> Boolean,
               loading: () -> Unit = {}, progress: (Long,Long) -> Unit = {_,_ ->}): Long {
        require(supports(backend,language))
        val load: () -> Long
        if (backend == SENSE) {
            val (model,tokens) = verify(directory(app.filesDir),active)
            val vad = NarrationAssets.prepareVad(app,active).path
            load = { ListeningNative.createSense(model.path,tokens.path,language,vad) }
        } else {
            val directory = prepareMoonshine(app,language,active,progress)
            val vad = if (ListeningPolicy.segmented(language)) NarrationAssets.prepareVad(app,active).path else ""
            load = { ListeningNative.createAhead(directory.path,language,vad) }
        }
        check(active()) { "Cancelled" }
        loading()
        return synchronized(ListeningWorkGate.lock) {
            check(active()) { "Cancelled" }
            load().also { check(it > 0) }
        }
    }
}
