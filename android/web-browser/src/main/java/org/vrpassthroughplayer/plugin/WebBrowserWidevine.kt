package org.vrpassthroughplayer.plugin

import android.media.MediaDrm
import android.media.NotProvisionedException
import android.os.SystemClock
import java.net.URI
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Whether this headset already holds the Widevine device certificate Gecko plays with.
 *
 * Youku serves 1080p only on its Widevine route, and a page sent there on a headset without the
 * certificate first has to fetch one from www.googleapis.com. Where that host is unreachable the
 * video never starts, which is worse than the clear 720p the page would otherwise get. So the page
 * is moved to that route only once a session opens here without provisioning.
 */
internal object WebBrowserWidevine {
    private val scheme = UUID(-0x121074568629b532L, -0x5c37d8232ae2de13L)
    private const val RECHECK_MS = 30_000L
    @Volatile private var provisioned = false
    @Volatile private var checkedAt = Long.MIN_VALUE
    private val checking = AtomicBoolean()

    /** Youku documents, the only ones moved to the Widevine route. */
    fun youku(url: String): Boolean = try {
        val address = URI(url)
        address.scheme == "https" && address.port == -1 && address.userInfo == null &&
            address.host?.lowercase().let { it == "youku.com" || it?.endsWith(".youku.com") == true }
    } catch (_: Exception) { false }

    /** Cached answer; a negative one is looked at again in the background, off the caller's thread. */
    fun ready(probe: () -> Boolean = ::opens, now: Long = SystemClock.elapsedRealtime(), run: (() -> Unit) -> Unit = ::background): Boolean {
        if (!provisioned && (checkedAt == Long.MIN_VALUE || now - checkedAt >= RECHECK_MS) && checking.compareAndSet(false, true)) {
            checkedAt = now
            run {
                try { if (probe()) provisioned = true } catch (_: Throwable) {} finally { checking.set(false) }
            }
        }
        return provisioned
    }

    internal fun reset() { provisioned = false; checkedAt = Long.MIN_VALUE; checking.set(false) }

    private fun background(task: () -> Unit) {
        Thread(task, "BrowserWidevineCheck").apply { isDaemon = true }.start()
    }

    /** Gecko's bridge opens its sessions at L3; a missing certificate shows as NotProvisionedException. */
    private fun opens(): Boolean {
        val drm = try { MediaDrm(scheme) } catch (_: Exception) { return false }
        return try {
            runCatching { drm.setPropertyString("securityLevel", "L3") }
            drm.closeSession(drm.openSession()); true
        } catch (_: NotProvisionedException) { false } catch (_: Exception) { false } finally { runCatching { drm.close() } }
    }
}
