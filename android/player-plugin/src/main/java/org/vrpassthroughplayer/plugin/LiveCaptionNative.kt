package org.vrpassthroughplayer.plugin

/** The recognizer of screen mirroring (native/narration/live_captions_jni.cpp). A handle belongs to one thread. */
internal object LiveCaptionNative {
    init { System.loadLibrary("quest_listening") }
    @JvmStatic external fun create(model: String, language: String, vad: String): Long
    /** UTF-8 JSON of the stretches of speech that ended in this PCM: [{"seconds", "words": [[{"text", "join"}]]}]. */
    @JvmStatic external fun recognize(engine: Long, pcm: ByteArray, rate: Int, channels: Int, reset: Boolean): ByteArray
    @JvmStatic external fun destroy(engine: Long)
}
