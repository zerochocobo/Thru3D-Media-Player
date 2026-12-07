package org.vrpassthroughplayer.plugin

import android.os.Build

/** Whether AI Alpha may keep the video on the compositor layer, its mask a layer beneath that the runtime
 * blends by (XR_FB_composition_layer_alpha_blend). Where it may not, Alpha is drawn in the eye buffers. */
internal object LayerAlphaPolicy {
    const val SPACE_PRO = "swan"
    /** PICO Space Pro from this system build: users saw the video's own background left over the room in
     * stereo video, the only Alpha that uses this blend there (logs YAFATXKF and 4KFWG4XZ, 2026-12). It is
     * Build.VERSION.INCREMENTAL, the build's date and time. */
    const val SPACE_PRO_BUILD = 20261204022939L

    /** [property] is debug.vrpp.layer.alpha, read in debug builds only: 0 the eye buffers, 1 the layer, on any headset. */
    fun allowed(manufacturer: String?, brand: String?, device: String?, incremental: String?, property: String = ""): Boolean = when (property) {
        "0" -> false
        "1" -> true
        else -> !(UsbClaimPolicy.pico(manufacturer, brand) && device.equals(SPACE_PRO, ignoreCase = true) &&
            (incremental?.toLongOrNull() ?: 0L) >= SPACE_PRO_BUILD)
    }

    fun allowed(): Boolean = allowed(Build.MANUFACTURER, Build.BRAND, Build.DEVICE, Build.VERSION.INCREMENTAL,
        if (BuildConfig.DEBUG) runCatching {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, "debug.vrpp.layer.alpha") as String
        }.getOrDefault("") else "")
}
