package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.widget.Toast

/** A single destination, never a generic URL or intent bridge for web content. */
internal object QuestNetflix {
    private const val SHELL = "com.oculus.vrshell"
    private const val BROWSER = "com.oculus.browser"

    // VR Shell follows the Horizon OS release. Android SDK_INT does not.
    fun supportedVersions(shell: String?, browser: String?): Boolean {
        fun major(version: String?) = version?.substringBefore('.')?.toIntOrNull() ?: 0
        return major(shell) >= 74 && major(browser) >= 32
    }

    private fun launcher() = ComponentName(SHELL, "$SHELL.MainActivity")

    @Suppress("DEPRECATION")
    fun available(host: Activity): Boolean = runCatching {
        val pm = host.packageManager
        val shell = pm.getActivityInfo(launcher(), 0)
        shell.enabled && shell.exported && shell.applicationInfo.enabled &&
            pm.getApplicationInfo(BROWSER, 0).enabled &&
            supportedVersions(pm.getPackageInfo(SHELL, 0).versionName, pm.getPackageInfo(BROWSER, 0).versionName)
    }.getOrDefault(false)

    fun open(host: Activity, failure: String): Boolean {
        if (!host.isFinishing && !host.isDestroyed && available(host)) {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse("systemux://browser"))
                .setComponent(launcher())
                .putExtra("uri", "https://www.netflix.com/")
            try {
                host.startActivity(intent)
                return true
            } catch (_: android.content.ActivityNotFoundException) {
                // The system app may have changed since the capability check.
            } catch (_: SecurityException) {
                // The device policy can prohibit launching another app.
            }
        }
        host.runOnUiThread { Toast.makeText(host, failure, Toast.LENGTH_SHORT).show() }
        return false
    }
}
