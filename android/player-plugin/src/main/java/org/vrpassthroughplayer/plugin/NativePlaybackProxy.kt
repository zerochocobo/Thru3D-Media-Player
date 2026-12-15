package org.vrpassthroughplayer.plugin

import androidx.annotation.Keep

/** Called once per input by independent FFmpeg readers, on their JNI caller's thread. */
@Keep
internal object NativePlaybackProxy {
    @JvmStatic fun forInput(path: String): String = NetworkProxy.playback.proxyUrlFor(path)
}
