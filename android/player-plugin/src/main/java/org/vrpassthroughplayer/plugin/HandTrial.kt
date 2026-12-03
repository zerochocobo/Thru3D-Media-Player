package org.vrpassthroughplayer.plugin

import java.io.File

/** One launch with the runtime's own hand ray and pinch (XR_EXT_hand_interaction) on PICO, where it
 * stays off by default. OpenXR extensions are fixed when the instance is created, so the trial is a
 * restart: [arm] leaves a request the native wrapper consumes at the next start, before OpenXR
 * (consume_hand_trial in native/xr-layer/layer_extensions.cpp). Nothing else is kept: any later
 * launch, crash or forced stop starts without the extension again. */
internal object HandTrial {
    const val REQUEST = "hand_trial_request"

    /** Where the native wrapper looks; it cannot ask Android, so it derives the files directory. */
    fun nativeDirectory(uid: Int, packageName: String) = File("/data/user/${uid / 100000}/$packageName/files")

    /** Writes the request as the boot-clock milliseconds of now; false leaves no request behind. */
    fun arm(filesDir: File, uid: Int, packageName: String, elapsedRealtimeMs: Long): Boolean =
        filesDir.absolutePath == nativeDirectory(uid, packageName).path && write(filesDir, elapsedRealtimeMs)

    fun write(filesDir: File, elapsedRealtimeMs: Long): Boolean {
        val request = File(filesDir, REQUEST)
        val staged = File(filesDir, "$REQUEST.tmp")
        return runCatching {
            staged.writeText(elapsedRealtimeMs.toString())
            staged.renameTo(request) || run { staged.delete(); false }
        }.getOrElse { staged.delete(); request.delete(); false }
    }

    fun disarm(filesDir: File) { runCatching { File(filesDir, REQUEST).delete() } }

    /** Android 16: PICO OS 6 (Space Pro). On PICO 4 / 4 Ultra (Android 14) the trial lost the
     * controllers and the runtime's pinch flickered (log TW55YY5H), so they are not offered it.
     * `adb shell setprop debug.vrpp.hand_trial 1` offers it anywhere, `0` nowhere. */
    const val OS6_API = 36

    fun offered(manufacturer: String?, brand: String?, api: Int, property: String?): Boolean = when (property) {
        "1" -> true
        "0" -> false
        else -> UsbClaimPolicy.pico(manufacturer, brand) && api >= OS6_API
    }
}
