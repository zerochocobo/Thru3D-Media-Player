package org.vrpassthroughplayer.plugin

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.util.Log
import java.io.File
import java.security.MessageDigest

/** Hands the eye images to Qualcomm SXR in place of the VR700 runtime's shrunken ones (native/sxr-layer). */
internal object QiyuSxr {
    private const val runtime = "org.freedesktop.monado.openxr_runtime.in_process"
    private const val librarySha = "31bef47e8aead6684df1d47d174a85a72c5ebcb1a3fe3538d67501e4bad51236"
    var ready = false
        private set

    private fun library(activity: Activity) =
        File(activity.packageManager.getApplicationInfo(runtime, 0).nativeLibraryDir, "libsxrapi.so")

    /** The SXR library this was written against. */
    fun supported(activity: Activity): Boolean = runCatching {
        val sha = MessageDigest.getInstance("SHA-256").digest(library(activity).readBytes()).joinToString("") { "%02x".format(it) }
        require(sha == librarySha) { "Unrecognised SXR library $sha" }
        true
    }.onFailure { Log.w("SxrLayer", "Unsupported", it) }.getOrDefault(false)

    /** After [supported]; false until the runtime has loaded SXR. */
    fun prepare(activity: Activity): Boolean {
        if (ready) return true
        ready = runCatching {
            // Monado supplies an app-loader compatibility copy as well as the SDK that submits frames.
            val loaders = linkedSetOf(activity.classLoader, Thread.currentThread().contextClassLoader)
            loaders.add(activity.createPackageContext(runtime, Context.CONTEXT_INCLUDE_CODE or Context.CONTEXT_IGNORE_SECURITY).classLoader)
            loaders.addAll(Thread.getAllStackTraces().keys.map { it.contextClassLoader })
            for (loader in loaders.toList()) {
                val bridge = runCatching {
                    Class.forName("org.freedesktop.monado.openxr_runtime.Vr700ClassLoader", false, loader)
                        .getDeclaredField("installedBridgeLoader").apply { isAccessible = true }.get(null) as? ClassLoader
                }.getOrNull()
                if (bridge != null) loaders.add(bridge)
            }
            val sdk = loaders.firstNotNullOfOrNull { loader ->
                runCatching {
                    Class.forName("com.qualcomm.sxrapi.SxrApi", false, loader).takeIf {
                        it.getMethod("isNativeLoaded").invoke(null) == true
                    }
                }.getOrNull()
            } ?: error("SXR SDK is unavailable")
            System.loadLibrary("quest_sxr_layer")
            install(sdk, library(activity).absolutePath)
        }.onFailure { Log.w("SxrLayer", "Keeping the runtime's images", it) }.getOrDefault(false)
        return ready
    }

    private var camera = false

    /** [room]: the frame leaves its transparent parts to the cameras. SXR crashes without their permission. */
    fun draw(activity: Activity, eyes: Int, rotation: FloatArray, room: Boolean): Boolean {
        if (!ready) return false
        if (room && !camera) camera = activity.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        return frame(eyes, rotation, room && camera)
    }

    @JvmStatic private external fun install(sdk: Class<*>, path: String): Boolean
    @JvmStatic external fun stop()
    @JvmStatic private external fun frame(eyes: Int, rotation: FloatArray, room: Boolean): Boolean
    @JvmStatic external fun roomFailed(): Boolean
}
