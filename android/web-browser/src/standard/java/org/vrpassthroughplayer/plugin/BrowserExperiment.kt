package org.vrpassthroughplayer.plugin

import android.content.Context
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.WebExtension

/** Ordinary APKs always use the production extension and Gecko's desktop mode. */
@Suppress("UNUSED_PARAMETER")
internal object BrowserExperiment {
    fun assets(context: Context) = "resource://android/assets/web-browser/"
    fun bind(extension: WebExtension) = Unit
    fun navigation(session: GeckoSession, url: String) = Unit
    fun permission(url: String, allowed: Boolean) = Unit
}
