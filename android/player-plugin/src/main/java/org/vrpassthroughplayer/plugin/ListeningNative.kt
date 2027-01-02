package org.vrpassthroughplayer.plugin

internal object ListeningNative {
    init { System.loadLibrary("quest_listening") }
    /** A TinyASR model and what it calls the language; [vad] (Silero) cuts the sound into stretches of speech. */
    @JvmStatic external fun create(directory: String, language: String, vad: String): Long
    @JvmStatic external fun createSense(model: String, tokens: String, language: String, vad: String): Long
    @JvmStatic external fun open(engine: Long, path: String, track: Int, ca: String, start: Double, disc: Boolean, playlist: Int)
    @JvmStatic external fun openWithClock(engine: Long, path: String, track: Int, ca: String, start: Double, disc: Boolean, playlist: Int, origin: Double, directAudio: Boolean, input: ListeningInput? = null)
    @JvmStatic external fun step(engine: Long): String
    /** Reads a film's audio without recognizing it; [vad] measures where somebody speaks. */
    @JvmStatic external fun createReader(vad: String): Long
    /** One more second from a [createReader] engine: 16 kHz samples, and a voice level for every 512 of them. */
    @JvmStatic external fun readAudio(engine: Long, samples: ShortArray, speech: FloatArray): String
    /** Audio for a recognizer made with a Silero path and never opened on a file. */
    @JvmStatic external fun feed(engine: Long, samples: ShortArray, from: Int, count: Int, at: Double, restart: Boolean, finish: Boolean): String
    @JvmStatic external fun audioSpans(engine: Long): LongArray
    @JvmStatic external fun begin(engine: Long)
    @JvmStatic external fun cancel(engine: Long)
    @JvmStatic external fun destroy(engine: Long)
}
