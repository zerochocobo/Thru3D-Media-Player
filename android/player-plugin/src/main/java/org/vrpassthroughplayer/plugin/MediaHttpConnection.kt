package org.vrpassthroughplayer.plugin

import java.net.HttpURLConnection
import java.net.URL

/** LocalStreamServer publishes final HTTP bodies on this literal address. */
internal fun URL.isLocalMediaHttp(): Boolean = protocol == "http" && host == "127.0.0.1"

internal fun URL.openMediaConnection(): HttpURLConnection = NetworkProxy.playback.openConnection(this)
