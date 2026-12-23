package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Base64
import java.util.UUID
import kotlin.math.sqrt

/** The voices on disk, the choice of samples and a sample's level, by the headset's own rules. Reading the
 *  recording, the encoder and playback are the player's. A refusal is a code the shared panels already know. */
internal class WindowsVoices {
    companion object {
        private val presets = NarrationPolicy.voices.values.flatten().toSet()
        private fun store(q: JSONObject) = File(q.getString("folder")).let { require(it.isAbsolute); PersonalVoiceStore(it) }
        /** The engine knows the presets by name. A voice of the user's own comes with its codes. */
        fun codes(q: JSONObject): JSONArray? {
            val voice = q.getString("voice")
            if (voice in presets) return null
            return JSONArray(store(q).load(voice).toList())
        }
    }
    private var found: VoiceSpeechCandidates? = null

    fun dispatch(q: JSONObject): JSONObject = try { run(q.getString("op").removePrefix("voice_"), q) }
        catch (error: Exception) { refusal(q, error) }

    private fun refusal(q: JSONObject, error: Exception): JSONObject {
        val word = error.message.orEmpty()
        val stage = if (word.startsWith("voice_model_")) "model_verifying" else q.optString("stage")
        val code = VoiceClonePolicy.failureCode(q.optString("operation"), stage, error)
        return JSONObject().put("failed", code).put("detail", VoiceClonePolicy.diagnostic(error)).put("message",
            if (word == "voice_model_missing") "Narration model not installed" else VoiceClonePolicy.failureMessage(code))
    }

    private fun run(op: String, q: JSONObject): JSONObject = when (op) {
        "list" -> { tidy(File(q.getString("folder"))); listed(q) }
        "rename" -> { patient { store(q).rename(q.getString("id"), q.getString("name")) }; listed(q) }
        "delete" -> { patient { store(q).delete(q.getString("id")) }; listed(q) }
        "save" -> scratch(q) { folder ->
            val wav = file(folder, "reference.wav", q.getString("wav")); val codes = file(folder, "codes.bin", q.getString("codes"))
            val saved = patient { store(q).save(q.getString("name"), wav, codes) }
            listed(q).put("saved", saved)
        }
        "failed" -> throw IllegalStateException(q.optString("word"))
        "track" -> JSONObject().put("track", VoiceClonePolicy.audioTrack(q.optInt("audio_id"), q.getJSONObject("details")))
        "scan" -> {
            val start = q.getDouble("start"); val end = q.getDouble("end")
            VoiceSpeechCandidates.range(start, end, 600.0, q.optDouble("duration", 0.0))
            found = VoiceSpeechCandidates(start, end, q.getInt("track"))
            JSONObject().put("next", start)
        }
        "frames" -> frames(q.getJSONArray("frames"))
        "manual" -> {
            VoiceSpeechCandidates.range(q.getDouble("start"), q.getDouble("end"), 10.0, q.optDouble("duration", 0.0))
            rows(JSONArray().put(VoiceSpeechCandidates.candidate(q.getDouble("start"), q.getDouble("end"), q.getInt("track"), true)))
        }
        "trim" -> rows(VoiceSpeechCandidates.trim(q.getJSONArray("rows"), q.getString("key"), q.getDouble("start"), q.getDouble("end")))
        "captions" -> rows(VoiceClonePolicy.candidates(q.getJSONArray("cues"), q.optInt("line")))
        "sample" -> scratch(q) { sample(it, q) }
        "lines" -> {
            val language = q.getString("language")
            val text = if (q.has("text")) NarrationPolicy.speechText(q.getString("text"), language) else VoiceClonePreviewText.text(language)
            check(text.isNotBlank()) { "voice_synthesis_failed" }
            WindowsSpeech.pieces(text, language, q.getString("voice"), if (q.has("codes")) scratch(q) {
                JSONArray(PersonalVoiceStore.codes(file(it, "codes.bin", q.getString("codes"))).toList()) } else codes(q))
        }
        else -> error("voice_unavailable")
    }

    private fun rows(rows: JSONArray) = JSONObject().put("candidates", rows)
    private fun listed(q: JSONObject) = JSONObject().put("voices", store(q).list())

    /** The shared store and level code work on files. These live for one request, beside the voices. */
    private fun <T> scratch(q: JSONObject, use: (File) -> T): T {
        val folder = File(File(q.getString("folder")), ".sample-" + UUID.randomUUID())
        check(folder.mkdirs()) { "voice_storage" }
        try { return use(folder) } finally { folder.deleteRecursively() }
    }
    private fun file(folder: File, name: String, data: String) = File(folder, name).also { it.writeBytes(Base64.getDecoder().decode(data)) }
    /** Windows keeps a file that is being read, and reading aloud may be loading this very voice. */
    private fun <T> patient(change: () -> T): T {
        val until = System.nanoTime() + 1_500_000_000L
        while (true) {
            try { return change() } catch (error: Exception) {
                val held = error is java.nio.file.FileSystemException || error is IllegalStateException
                if (!held || System.nanoTime() > until) throw error
            }
            Thread.sleep(40)
        }
    }

    /** A player that was killed can leave one behind. Another player may be using a new one. */
    private fun tidy(root: File) {
        val old = System.currentTimeMillis() - 3600_000
        root.listFiles()?.filter { it.isDirectory && (it.name.startsWith(".sample-") || it.name.startsWith(".saving-")) && it.lastModified() < old }
            ?.forEach { it.deleteRecursively() }
        root.listFiles()?.filter { it.isDirectory && !it.name.startsWith(".") && !File(it, "voice.json").exists() && it.lastModified() < old }
            ?.forEach { it.deleteRecursively() }
    }

    /** Speech probability, level and peak of every 32 ms, as the reader sent them. */
    private fun frames(packets: JSONArray): JSONObject {
        val segments = checkNotNull(found) { "voice_unavailable" }
        var candidates = JSONArray(); var finished = false
        for (i in 0 until packets.length()) {
            val data = ByteBuffer.wrap(Base64.getDecoder().decode(packets.getString(i))).order(ByteOrder.LITTLE_ENDIAN)
            val start = data.getDouble(); val count = data.getInt(); finished = data.getInt() != 0
            require(count in 0..32 && data.remaining() == count * 12)
            val columns = List(3) { FloatArray(count) { data.getFloat() } }
            candidates = segments.accept(start, columns[0], columns[1], columns[2], finished)
        }
        if (finished) candidates = JSONArray((0 until candidates.length()).map { candidates.getJSONObject(it) }.sortedByDescending { it.optDouble("score", 0.0) })
        return rows(candidates).put("next", segments.through).put("eof", finished)
    }

    /** What is auditioned, encoded and saved is one and the same prepared recording. */
    private fun sample(folder: File, q: JSONObject): JSONObject {
        val centre = q.has("dialogue")
        val prepared = VoiceReferencePcm.prepare(VoiceClonePolicy.readWav(file(folder, "reference.wav", q.getString(if (centre) "dialogue" else "wav"))))
        val ready = File(folder, "prepared.wav"); VoiceReferencePcm.write(ready, prepared.pcm)
        val wave = JSONArray(); val stride = prepared.pcm.size / 32
        repeat(32) { i -> var power = 0.0; for (k in i * stride until (i + 1) * stride) power += prepared.pcm[k] * prepared.pcm[k]; wave.put(sqrt(power / stride)) }
        return JSONObject().put("wav", Base64.getEncoder().encodeToString(ready.readBytes())).put("waveform", wave).put("levels", JSONObject()
            .put("reference_input_db", prepared.inputDb).put("reference_output_db", prepared.outputDb).put("reference_gain_db", prepared.gainDb)
            .put("reference_center", centre).put("reference_crest_db", prepared.crestDb).put("reference_target_db", prepared.targetDb))
    }
}
