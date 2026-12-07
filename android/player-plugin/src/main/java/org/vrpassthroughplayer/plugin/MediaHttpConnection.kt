package org.vrpassthroughplayer.plugin

import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL

/** LocalStreamServer publishes final HTTP bodies on this literal address. */
internal fun URL.isLocalMediaHttp(): Boolean = protocol == "http" && host == "127.0.0.1"

internal fun URL.openMediaConnection(): HttpURLConnection {
    if (isLocalMediaHttp()) {
        return openConnection(Proxy.NO_PROXY) as HttpURLConnection
    }
    return openConnection() as HttpURLConnection
}
