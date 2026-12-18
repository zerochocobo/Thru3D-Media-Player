package org.vrpassthroughplayer.plugin

/** Native workers check the current policy when committing, rather than when queued. */
internal object PlaybackPrivacy {
    @Volatile var mode = "all"
    val networkHistory: Boolean get() = mode == "all"
    val diagnostics: Boolean get() = mode == "all"
}
