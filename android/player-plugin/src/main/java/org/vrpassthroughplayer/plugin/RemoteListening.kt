package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

/** Speech recognition on the viewer's own computer: what is sent, what an answer means and what is kept of it.
 * The format is docs/design/LOCAL_LISTENING_API_CN.md; whisper.cpp's server and Thru3D Media Server both speak it. */
internal object RemoteListening {
    const val BACKEND = "remote"
    const val RATE = 16000
    /** One voice level covers this many samples (Silero). */
    const val WINDOW = 512
    const val CHUNK_SECONDS = 10.0
    /** Without a model on the headset nothing shows before the first answer: ask for less, sooner. */
    const val FIRST_ALONE_SECONDS = 5.0
    /** Bump when the same film would be cut or cleaned differently; recognized text is stored under it. */
    const val CUTTING = 1
    /** Below this nobody speaks. Segmentation uses .3; here doubt must not cost a line. */
    const val SILENT = .1f
    private const val VOICED = .3f
    private const val CLEAR = .5f
    /** Every language the picker lists, by the code that is sent. */
    val languages = setOf("ja", "en", "zh", "ko", "yue", "de", "es", "ar")

    /** Where the computer listens. [model] may be empty: most servers have one and ignore the name. */
    data class Service(val base: String, val model: String, val key: String) {
        val url get() = "$base/audio/transcriptions"
        /** Tells stored text of different computers and models apart. Holds neither address nor key. */
        val id: String get() = hex(MessageDigest.getInstance("SHA-256").digest("remote-$CUTTING|$base|$model".toByteArray())).take(32)
        fun json() = JSONObject().put("base", base).put("model", model).put("key", key)
        companion object {
            private val address = Regex("""https?://[^\s/?#@]+(/[^\s?#]*)?""")
            fun parse(text: String): Service? = runCatching {
                val json = JSONObject(text)
                val base = json.getString("base").trimEnd('/')
                require(base.length <= 400 && address.matches(base))
                val model = json.optString("model").trim(); val key = json.optString("key")
                require(model.length <= 120 && model.none { it < ' ' } && key.length <= 512 && key.all { it in '!'..'~' })
                Service(base, model, key)
            }.getOrNull()
        }
    }
    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

    /** What came back: recognized sentences, or a fixed word for why there are none. */
    sealed class Outcome {
        data class Heard(val sentences: List<Sentence>, val millis: Long) : Outcome()
        /** [wait]: how long the service asked to be left alone, or 0. */
        data class Failed(val reason: String, val wait: Long = 0) : Outcome()
    }
    /** Seconds from the start of the audio that was sent. */
    data class Sentence(val start: Double, val end: Double, val text: String,
                        val noSpeech: Double = 0.0, val confidence: Double = 0.0, val repetition: Double = 0.0)

    fun wav(samples: ShortArray, from: Int, count: Int): ByteArray {
        val bytes = count * 2
        val buffer = ByteBuffer.allocate(44 + bytes).order(ByteOrder.LITTLE_ENDIAN)
        buffer.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(RATE).putInt(RATE * 2).putShort(2).putShort(16).put("data".toByteArray()).putInt(bytes)
        buffer.asShortBuffer().put(samples, from, count)
        return buffer.array()
    }

    /** The form's fields, in the order the specification lists them. The film is never named. */
    fun fields(service: Service, language: String) = listOfNotNull(
        service.model.takeIf { it.isNotEmpty() }?.let { "model" to it }, "language" to language,
        "response_format" to "verbose_json", "timestamp_granularities[]" to "segment", "temperature" to "0")

    fun body(boundary: String, wav: ByteArray, fields: List<Pair<String, String>>): ByteArray {
        val out = ByteArrayOutputStream(wav.size + 1024)
        fun put(text: String) = out.write(text.toByteArray())
        for ((name, value) in fields) put("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n")
        put("--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        out.write(wav); put("\r\n--$boundary--\r\n")
        return out.toByteArray()
    }

    /** Reads an answer with HTTP [code]. [retryAfter] is that header, in seconds. */
    fun answer(code: Int, text: String, retryAfter: String?, millis: Long): Outcome {
        val wait = (retryAfter?.trim()?.toLongOrNull()?.coerceIn(1, 600) ?: 0) * 1000
        when {
            code == 401 || code == 403 -> return Outcome.Failed("refused")
            code == 429 || code == 503 -> return Outcome.Failed("busy", wait)
            code >= 500 -> return Outcome.Failed("server")
            code !in 200..299 -> return Outcome.Failed("wrong")
        }
        val json = runCatching { JSONObject(text) }.getOrNull() ?: return Outcome.Failed("wrong")
        val rows = json.optJSONArray("segments")
        if (rows == null) return if (json.has("text") && json.optString("text").isBlank()) Outcome.Heard(emptyList(), millis)
            else Outcome.Failed(if (json.has("text")) "untimed" else "wrong")
        val sentences = ArrayList<Sentence>()
        for (i in 0 until minOf(rows.length(), 256)) {
            val row = rows.optJSONObject(i) ?: return Outcome.Failed("wrong")
            val words = row.optString("text").trim()
            if (words.isEmpty()) continue
            val start = row.optDouble("start"); val end = row.optDouble("end")
            if (!start.isFinite() || !end.isFinite()) return Outcome.Failed("untimed")
            sentences.add(Sentence(start, end, words, number(row, "no_speech_prob"), number(row, "avg_logprob"), number(row, "compression_ratio")))
        }
        return Outcome.Heard(sentences.sortedBy { it.start }, millis)
    }
    private fun number(row: JSONObject, name: String) = row.optDouble(name, 0.0).let { if (it.isFinite()) it else 0.0 }

    /** The likeliest voice between two times of the audio that was sent, by its levels. */
    private fun voice(levels: FloatArray, from: Double, to: Double): Float {
        val first = (from * RATE / WINDOW).toInt().coerceAtLeast(0)
        val last = (to * RATE / WINDOW).toInt().coerceAtMost(levels.size - 1)
        var highest = if (levels.isEmpty() || first > last) 1f else 0f // Nothing measured: give the line the benefit of the doubt.
        for (i in first..last) highest = maxOf(highest, levels[i])
        return highest
    }
    /** Whether somebody may be speaking there. Music alone passes for a voice in a window here and there (measured:
     * 1 of 312 at [VOICED], 11 at [SILENT]); a whisper does so faintly but for a good part of its line. */
    private fun spoken(levels: FloatArray, from: Double, to: Double): Boolean {
        val first = (from * RATE / WINDOW).toInt().coerceAtLeast(0)
        val last = (to * RATE / WINDOW).toInt().coerceAtMost(levels.size - 1)
        if (levels.isEmpty() || first > last) return true // Nothing measured: give the line the benefit of the doubt.
        val line = (first..last).map { levels[it] }
        return line.count { it >= VOICED } >= 3 || line.count { it >= SILENT } * 5 >= line.size
    }
    /** Servers stretch a line over the music around it, up to ten seconds of it. Where the voice is clear, its own
     * beginning and end count; time to read comes later, in [readable]. */
    private fun snug(row: Sentence, levels: FloatArray): Sentence {
        // Under loud music the voice comes and goes, and never clearly.
        val (begin, finish) = stretch(levels, row, CLEAR, 6, 4) ?: stretch(levels, row, VOICED, 16, 6) ?: return row
        val start = (begin * WINDOW / RATE.toDouble() - .2).let { if (it - row.start > .5) it else row.start }
        val end = finish * WINDOW / RATE.toDouble() + .4
        return row.copy(start = start, end = if (row.end - end > .5) end else row.end)
    }
    /** From the first to the last voice inside [row], in windows. Less than [least] of them, with no more than [gap]
     * between two, are music. */
    private fun stretch(levels: FloatArray, row: Sentence, level: Float, gap: Int, least: Int): Pair<Int, Int>? {
        val from = (row.start * RATE / WINDOW).toInt().coerceAtLeast(0)
        val to = minOf((row.end * RATE / WINDOW).toInt(), levels.size - 1)
        var begin = -1; var finish = -1; var first = -1; var last = -1; var count = 0
        for (i in from..to + 1) {
            if (first >= 0 && (i > to || i - last > gap)) {
                if (count >= least) { if (begin < 0) begin = first; finish = last + 1 }
                first = -1; count = 0
            }
            if (i <= to && levels[i] >= level) { if (first < 0) first = i; last = i; count++ }
        }
        return if (begin < 0) null else begin to finish
    }
    private val ended = Regex("""(?:[.!?…]+["”’)]*\s+|[。！？]+[”」』）]*\s*)(?=\S)""")
    private val titles = setOf("mr.", "mrs.", "ms.", "dr.", "st.", "vs.", "sr.", "sra.", "srta.", "hr.", "fr.", "nr.", "z.", "b.")
    /** Whisper may leave the first words of a sentence on the line before it ("…arrives. I told the | captain…").
     * Where the voice really pauses nearby they go back to their sentence, and the pause parts the two. */
    private fun mended(heard: List<Sentence>, levels: FloatArray): List<Sentence> {
        val rows = heard.toMutableList()
        for (i in 0 until rows.size - 1) {
            val a = rows[i]; val b = rows[i + 1]
            if (b.start - a.end > .3) continue
            val stop = ended.findAll(a.text).lastOrNull() ?: continue
            val before = a.text.substring(0, stop.range.last + 1).trim(); val rest = a.text.substring(stop.range.last + 1)
            val wide = rest.any { it.code in 0x2E80..0xD7FF }
            if (rest.last() in ".!?…。！？" || before.substringAfterLast(' ').lowercase() in titles || (if (wide) rest.length > 8 else rest.count { it == ' ' } > 5)) continue
            val pause = pause(levels, a.end) ?: continue
            if (pause.start <= a.start || pause.endInclusive >= b.end) continue
            rows[i] = a.copy(text = before, end = pause.start)
            rows[i + 1] = b.copy(text = rest.trimEnd() + (if (wide) "" else " ") + b.text, start = pause.endInclusive)
        }
        return rows
    }
    /** The quiet of at least a fifth of a second nearest to [time], between two voices, or null. */
    private fun pause(levels: FloatArray, time: Double): ClosedFloatingPointRange<Double>? {
        val second = RATE / WINDOW.toDouble()
        val from = ((time - 1.5) * second).toInt().coerceAtLeast(0); val to = ((time + 1.5) * second).toInt().coerceAtMost(levels.size - 1)
        var best: ClosedFloatingPointRange<Double>? = null; var first = -1; var spoken = false
        for (i in from..to) {
            if (levels[i] < VOICED) { if (first < 0) first = i; continue }
            if (spoken && first >= 0 && i - first >= 6) {
                val found = first / second..i / second
                if (best == null || away(found, time) < away(best, time)) best = found
            }
            spoken = true; first = -1
        }
        return best
    }
    private fun away(range: ClosedFloatingPointRange<Double>, time: Double) = if (time in range) 0.0 else minOf(Math.abs(range.start - time), Math.abs(range.endInclusive - time))
    /** Lines last as long as the voice; "はい" would be gone in a fifth of a second. Each of [rows], in order, stays long
     * enough to be read, at least a second, unless the next one begins. For the screen only: what is stored keeps
     * its own times, and the next line may not be known yet. */
    fun readable(rows: List<ListeningPolicy.Cue>) = rows.mapIndexed { i, cue ->
        val wide = cue.text.any { it.code in 0x2E80..0xD7FF }
        val end = minOf(cue.start + maxOf(1.0, cue.text.length / if (wide) 7.0 else 17.0), rows.getOrNull(i + 1)?.start ?: Double.MAX_VALUE)
        if (end > cue.end) cue.copy(end = end) else cue
    }
    /** Longest that [readable] may keep a line past its end. */
    const val READING = 15.0
    fun silent(levels: FloatArray) = levels.isNotEmpty() && levels.all { it < SILENT }

    /** Sentences worth showing, and where the next piece of audio begins. */
    data class Cut(val sentences: List<Sentence>, val next: Double, val dropped: Int)

    /**
     * Recognition of music invents lines: they end past the audio, or sit where nobody speaks. A sentence that reaches
     * the end is probably cut in half: it is left out and the next piece starts just before it, so nothing has to be
     * compared word by word. [last]: the film ends here.
     */
    fun cut(heard: List<Sentence>, levels: FloatArray, length: Double, last: Boolean): Cut {
        val kept = ArrayList<Sentence>()
        var dropped = 0
        var tail = -1.0
        for (row in mended(heard, levels)) {
            val invented = row.noSpeech > .6 && row.confidence < -1 || row.repetition > 2.4
            val end = minOf(row.end, length)
            if (invented || row.start < 0 || end <= row.start || !spoken(levels, row.start - .2, end + .2)) { dropped++; continue }
            if (row.end > length + 1) {
                // Runs past what was sent. With a voice at the end it is a line cut short; otherwise it never was one.
                if (voice(levels, length - .5, length) >= VOICED) { tail = row.start; kept.add(row.copy(end = end)) } else dropped++
                break
            }
            kept.add(snug(if (end == row.end) row else row.copy(end = end), levels))
        }
        if (last) return Cut(kept, length, dropped)
        if (tail < 0 && kept.isNotEmpty() && kept.last().end > length - .5) tail = kept.last().start
        // A word begun in the last moments may not have been answered at all.
        if (tail < 0) onset(levels, length)?.let { if (it > (kept.lastOrNull()?.end ?: 0.0) - .2) tail = it }
        val next = tail - .3
        if (tail < 0 || next < minOf(LEAST, length * .4)) return Cut(kept, length, dropped) // Long speech without a pause: take it as it is.
        return Cut(kept.filter { it.start < tail - .01 }, next, dropped)
    }
    private const val LEAST = 3.0

    /** Where the voice that is still speaking at the end began, or null when it is quiet there. */
    private fun onset(levels: FloatArray, length: Double): Double? {
        val end = minOf(levels.size, (length * RATE / WINDOW).toInt()) - 1
        if (end < 0 || (maxOf(0, end - 2)..end).none { levels[it] >= VOICED }) return null
        var first = end; var quiet = 0; var i = end
        while (i >= 0 && quiet < 10) { if (levels[i] >= VOICED) { first = i; quiet = 0 } else quiet++; i-- }
        return first * WINDOW / RATE.toDouble()
    }

    /** Whether the computer is worth asking. One per address for as long as the app runs, across films. */
    class Health(private val now: () -> Long = System::nanoTime) {
        /** A fixed word for what last went wrong, or empty. */
        @Volatile var problem = ""; private set
        private var until = Long.MIN_VALUE
        private var strikes = 0
        private var refused = false
        @Synchronized fun allows() = !refused && (until == Long.MIN_VALUE || now() - until >= 0)
        @Synchronized fun succeeded() { problem = ""; strikes = 0; until = Long.MIN_VALUE; refused = false }
        @Synchronized fun failed(outcome: Outcome.Failed) {
            when (outcome.reason) {
                "refused" -> refused = true
                "offline", "wrong", "untimed", "busy" -> strikes = STRIKES
                else -> strikes++
            }
            if (strikes < STRIKES && !refused) return
            problem = outcome.reason
            // The next failure after a rest counts at once; a computer that is off is asked once a minute.
            strikes = STRIKES
            until = now() + (if (outcome.wait > 0) outcome.wait else REST_MS) * 1_000_000
        }
    }
    private const val STRIKES = 3
    const val REST_MS = 60_000L
}
