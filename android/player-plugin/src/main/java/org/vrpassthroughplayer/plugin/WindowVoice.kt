package org.vrpassthroughplayer.plugin

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONObject

/** The reading voice in the window's own process: the same engine and the same downloaded files as in the immersive
 *  app, which has let go of its own by now (quest_hybrid.gd). Nothing is loaded before something is read aloud.
 *  Main thread. [lost]: another app has taken the sound for good. */
internal class WindowVoice(context: Context, private val lost: () -> Unit) : WindowReading.Voice {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var closed = false
    private var on = false
    private var used = false
    private var epoch = 0L
    private var revision = -1L
    private var voice = ""
    private val engine by lazy { SharedNarrationEngine.native { app } }
    private val reader by lazy { used = true; ComicReaderController({ app }, { !closed }, engine) { main.post(::share) } }
    private val focus: MpvAudioFocus by lazy {
        MpvAudioFocus(app) { change ->
            if (change != MpvAudioFocusGate.Change.GAIN) reader.audioFocus(false)
            if (change == MpvAudioFocusGate.Change.LOSS) lost()
        }
    }

    /** Held from the first sentence to the last: music of another app must not start in every pause. */
    private fun share() {
        if (!on || closed) focus.release()
        else if (reader.wantsAudio) reader.audioFocus(focus.acquire(explicit = true))
    }

    /** A cloned voice that was deleted since gives way to the language's own. */
    fun choose(wanted: String, language: String, speed: Double): Boolean {
        if (closed || !NarrationNative.supported()) return false
        reader.setSpeechEnabled(true)
        reader.setSpeed(speed)
        voice = listOfNotNull(wanted, NarrationPolicy.voices[language]?.firstOrNull()).firstOrNull { reader.configure(it, language) } ?: return false
        return true
    }

    override fun begin(): Boolean {
        if (closed || voice.isEmpty()) return false
        revision = -1
        on = reader.begin(++epoch, ocr = false)
        return on
    }
    override fun page(region: Int, key: String, text: String) { reader.text(epoch, region, key, text) }
    override fun read(row: Int) = reader.read(epoch, 0, row, voice, 1.0)
    override fun next(region: Int, row: Int) { reader.queue(epoch, region, row) }

    override fun status(): WindowReading.Status {
        val now = JSONObject(reader.status(epoch, revision)) // without the pages this side has seen
        revision = now.optLong("revision", revision)
        return WindowReading.Status(now.optString("speech"), now.optLong("finished"), focus.state() == "transient",
            "model_missing" in now.optString("speech_error") + now.optString("preparation_error"))
    }

    override fun stop() {
        on = false
        reader.cancelSpeech()
        reader.clear()
    }

    fun close() {
        if (closed) return
        closed = true
        if (!used) return
        focus.release()
        Thread({ reader.close(); engine.close() }, "WindowVoiceClose").start() // a sentence on its way ends first
    }
}
