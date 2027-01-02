package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/** Only the two reviewed backends are selectable. Never load a path supplied by a task. */
internal object ListeningModels {
    const val BUILTIN = "tinyasr"
    /** What [BUILTIN] was called up to 0.20.17; queued films may still name it. */
    const val EARLIER = "moonshine"
    const val SENSE = "sensevoice"
    /** The viewer's own computer (RemoteListening); nothing to download. */
    const val REMOTE = RemoteListening.BACKEND
    const val REMOTE_ID = "remote-"
    const val MARKER = "c71f0ce00bec-f449eb28dc56.ready"
    private val files = listOf(
        Asset("sensevoice-c71f0ce00bec.onnx",239233841L,"c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51"),
        Asset("sensevoice-f449eb28dc56.txt",315894L,"f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc")
    )
    private data class Asset(val name: String, val bytes: Long, val sha: String)
    private val code = Regex("[a-z]{2,3}(-[A-Z][a-z]{3})?")
    // "auto" is retained solely for pre-existing SenseVoice tasks.
    private val senseLanguages = setOf("ja","en","zh","ko","yue","auto")
    fun names(language: String) = language.matches(code)
    /** The languages of [BUILTIN] are those of listening_packs.json: one that is not listed ends as "model_missing". */
    fun supports(backend: String, language: String) = when (backend) {
        BUILTIN -> names(language)
        SENSE -> language in senseLanguages
        REMOTE -> language in RemoteListening.languages
        else -> false
    }
    fun directory(filesDir: File) = File(filesDir,"listening_models")
    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }
    // Language is already part of the cache key. Pin segmentation and cleanup with the weights.
    val senseId = hex(MessageDigest.getInstance("SHA-256").digest(
        ("sensevoice-silero8-v1|" + files.joinToString("|") { it.sha }).toByteArray()))
    /** What a language needs: the folder of its model, and what that model calls it. Languages share models. */
    class Pack(val directory: String, val code: String, val files: JSONObject) {
        /** Only what this language uses, so another language joining the model changes nothing. */
        val identity get() = hex(MessageDigest.getInstance("SHA-256").digest(("tinyasr-silero8-v1|" + code + "|" +
            listOf("encoder.onnx", "decoder.onnx", "joiner.$code.onnx").joinToString("|") { files.getJSONObject(it).getString("sha256") }).toByteArray()))
        companion object {
            fun of(catalog: JSONObject, language: String): Pack {
                val pack = catalog.optJSONObject(language) ?: error("model_missing")
                return Pack(pack.getString("directory"), pack.getString("code"), pack.getJSONObject("files"))
            }
        }
    }
    private fun pack(app: Context, language: String) =
        Pack.of(app.assets.open("listening_packs.json").bufferedReader().use { JSONObject(it.readText()) }, language)
    class Model(val folder: File, val code: String)
    /** The downloaded recognizer of one language (Godot's listening_packs.gd), for films, casts and screen mirroring.
     * Every file passes its SHA-256 check before every use. */
    fun prepare(app: Context, language: String, active: () -> Boolean, progress: (Long,Long) -> Unit = {_,_ ->}): Model {
        val pack = pack(app,language)
        val files = pack.files
        val bytes = files.keys().asSequence().sumOf { files.getJSONObject(it).getLong("bytes") }
        val folder = File(app.filesDir,"listening_live/${pack.directory}")
        var checked = 0L
        progress(0,bytes)
        NarrationModels.downloaded(folder,files,active) {
            checked += it
            progress(checked,bytes)
        }
        return Model(folder,pack.code)
    }
    fun identity(app: Context, backend: String, language: String): String {
        require(supports(backend,language))
        if (backend == REMOTE) return REMOTE_ID + (RemoteListeningClient.service(app)?.id ?: error("service_missing"))
        return if (backend == SENSE) senseId else pack(app,language).identity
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

    /** Reads a film for the viewer's computer. The voice detector comes with the app. */
    fun createReader(app: Context, active: () -> Boolean): Long {
        val vad = NarrationAssets.prepareVad(app,active).path
        check(active()) { "Cancelled" }
        return ListeningNative.createReader(vad).also { check(it > 0) }
    }

    /** Worker only. Do not hold the inference gate while checking files. */
    fun create(app: Context, backend: String, language: String, active: () -> Boolean,
               loading: () -> Unit = {}, progress: (Long,Long) -> Unit = {_,_ ->}): Long {
        require(supports(backend,language) && backend != REMOTE)
        val load: () -> Long
        if (backend == SENSE) {
            val (model,tokens) = verify(directory(app.filesDir),active)
            val vad = NarrationAssets.prepareVad(app,active).path
            load = { ListeningNative.createSense(model.path,tokens.path,language,vad) }
        } else {
            val model = prepare(app,language,active,progress)
            val vad = NarrationAssets.prepareVad(app,active).path
            load = { ListeningNative.create(model.folder.path,model.code,vad) }
        }
        check(active()) { "Cancelled" }
        loading()
        return synchronized(ListeningWorkGate.lock) {
            check(active()) { "Cancelled" }
            load().also { check(it > 0) }
        }
    }
}
