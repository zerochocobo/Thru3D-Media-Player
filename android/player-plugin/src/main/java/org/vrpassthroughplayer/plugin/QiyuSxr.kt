package org.vrpassthroughplayer.plugin

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.util.Log
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

/** Hands the eye images to Qualcomm SXR in place of the VR700 runtime's shrunken ones (native/sxr-layer). */
internal object QiyuSxr {
    private const val libraryName = "libsxrapi.so"
    /** Where the OpenXR runtime in this process has its libraries, whichever of those installed that is. */
    private val runtime by lazy {
        runtimeFolder(File("/proc/self/maps").readText()) { File(it, libraryName).isFile } ?: error("No runtime with SXR")
    }
    private val library get() = File(runtime, libraryName)
    private const val librarySha = "c6ca6b141eefbad4f69c3d6d00368ebf3982fc0717d154032609e68c7eaa2bfe"
    var ready = false
        private set

    internal fun runtimeFolder(maps: String, hasSxr: (String) -> Boolean) =
        Regex("""/\S+/lib/arm64(?=/[^/\s]+\.so)""").findAll(maps).map { it.value }.distinct().firstOrNull(hasSxr)

    /** Of the app whose libraries are in [folder]: /data/app/<package>-<random>/lib/arm64. */
    internal fun packageName(folder: String) = folder.removeSuffix("/lib/arm64").substringAfterLast('/').substringBefore('-')

    /**
     * The SHA-256 of what a 64-bit library puts in memory, less the headers: runtime builds differ in the
     * symbols and section names they strip from the same library.
     */
    internal fun loadedSha(library: ByteArray): String {
        val elf = ByteBuffer.wrap(library).order(ByteOrder.LITTLE_ENDIAN)
        val table = elf.getLong(32).toInt()
        val size = elf.getShort(54).toInt()
        val headersEnd = table + size * elf.getShort(56)
        val sha = MessageDigest.getInstance("SHA-256")
        for (segment in table until headersEnd step size) {
            if (elf.getInt(segment) != 1) continue // PT_LOAD
            val offset = elf.getLong(segment + 8).toInt()
            val skip = if (offset == 0) headersEnd else 0
            val length = elf.getLong(segment + 32).toInt() - skip
            sha.update(ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN)
                .putLong(elf.getLong(segment + 16) + skip).putLong(length.toLong()).array())
            sha.update(library, offset + skip, length)
        }
        return sha.digest().joinToString("") { "%02x".format(it) }
    }

    /** The SXR library this was written against. */
    fun supported(): Boolean = runCatching {
        val sha = loadedSha(library.readBytes())
        require(sha == librarySha) { "Unrecognised SXR library $sha" }
        true
    }.onFailure { Log.w("SxrLayer", "Unsupported", it) }.getOrDefault(false)

    /** After [supported]; false until the runtime has loaded SXR. */
    fun prepare(activity: Activity): Boolean {
        if (ready) return true
        ready = runCatching {
            // Monado supplies an app-loader compatibility copy as well as the SDK that submits frames.
            val loaders = linkedSetOf(activity.classLoader, Thread.currentThread().contextClassLoader)
            loaders.add(activity.createPackageContext(packageName(runtime), Context.CONTEXT_INCLUDE_CODE or Context.CONTEXT_IGNORE_SECURITY).classLoader)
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
            install(sdk, library.path)
        }.onFailure { Log.w("SxrLayer", "Keeping the runtime's images", it) }.getOrDefault(false)
        return ready
    }

    private var camera = false

    /**
     * [room]: the frame leaves its transparent parts to the cameras. SXR crashes without their permission.
     * [color]: to the MIX's colour cameras, if they work.
     */
    fun draw(activity: Activity, eyes: Int, rotation: FloatArray, room: Boolean, color: Boolean): Boolean {
        if (!ready) return false
        if (room && !camera) camera = activity.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        return frame(eyes, rotation, room && camera, color)
    }

    @JvmStatic private external fun install(sdk: Class<*>, path: String): Boolean
    @JvmStatic external fun stop()
    @JvmStatic private external fun frame(eyes: Int, rotation: FloatArray, room: Boolean, color: Boolean): Boolean
    @JvmStatic external fun roomFailed(): Boolean
}
