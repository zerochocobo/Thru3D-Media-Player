package org.vrpassthroughplayer.plugin

import android.os.Build

/** Whether AI Alpha may keep the video on the compositor layer, its mask a layer beneath that the runtime
 * blends by (XR_FB_composition_layer_alpha_blend). Where it may not, Alpha is drawn in the eye buffers. */
internal object LayerAlphaPolicy {
    const val SPACE_PRO = "swan"
    /** PICO Space Pro from this system build: users saw the video's own background left over the room in
     * stereo video, the only Alpha that uses this blend there (December 2026 logs). It is
     * Build.VERSION.INCREMENTAL, the build's date and time. */
    const val SPACE_PRO_BUILD = 20261204022939L

    /** PICO headsets before the 4 Ultra (Neo3, 4, 4 Pro: Android 10 to 12, an XR2 Gen 1): two full-view mask
     * layers take the compositor to 13 ms of a 13.9 ms refresh on VR180 (PICO 4, 2026-12-12), and the user's
     * own test settled it: "below the PICO 4 Ultra, passthrough goes to the eye buffers". */
    const val PICO_GEN2_SDK = 34

    private fun spaceProDecember(manufacturer: String?, brand: String?, device: String?, incremental: String?) =
        UsbClaimPolicy.pico(manufacturer, brand) && device.equals(SPACE_PRO, ignoreCase = true) &&
            (incremental?.toLongOrNull() ?: 0L) >= SPACE_PRO_BUILD

    /** [property] is debug.vrpp.layer.alpha, read in debug builds only: 0 off the mask layer, 1 on it, on any headset. */
    fun allowed(manufacturer: String?, brand: String?, device: String?, incremental: String?, property: String = "", sdk: Int = PICO_GEN2_SDK): Boolean = when (property) {
        "0" -> false
        "1" -> true
        else -> !spaceProDecember(manufacturer, brand, device, incremental) && !(UsbClaimPolicy.pico(manufacturer, brand) && sdk < PICO_GEN2_SDK)
    }

    /** Where the mask layer is off: whether Alpha draws its own compositor picture once a video frame (Space
     * Pro's December system, 30 video fps against 11-13) instead of the eye buffers. The debug property's 0
     * takes this route on any headset. */
    fun picture(manufacturer: String?, brand: String?, device: String?, incremental: String?, property: String = ""): Boolean = when (property) {
        "0" -> true
        "1" -> false
        else -> spaceProDecember(manufacturer, brand, device, incremental)
    }

    /** Whether a frame wider than the output size setting is scaled to it before it is shown. Alpha used to take
     * the decoder's whole picture on every headset. On an XR2 Gen 1 that left 8K60 VR180 at 9-12 headset and 2-10
     * video frames a second, 83 ms of GPU a frame (PICO 4 Pro, 4CANA2DB), so those keep the size they use
     * everywhere else in the eye buffers. On the layer the decoder's picture never passes through here. */
    fun outputSize(alpha: Boolean, layerAlpha: Boolean, firstGeneration: Boolean): Boolean =
        !alpha || firstGeneration && !layerAlpha

    private fun property() = if (BuildConfig.DEBUG) runCatching {
        Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, "debug.vrpp.layer.alpha") as String
    }.getOrDefault("") else ""

    fun allowed(): Boolean = allowed(Build.MANUFACTURER, Build.BRAND, Build.DEVICE, Build.VERSION.INCREMENTAL, property(), Build.VERSION.SDK_INT)
    fun picture(): Boolean = picture(Build.MANUFACTURER, Build.BRAND, Build.DEVICE, Build.VERSION.INCREMENTAL, property())
}
