package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.graphics.SurfaceTexture
import android.opengl.GLES11Ext
import android.opengl.GLES20
import java.io.File
import java.lang.reflect.Method
import org.mozilla.geckoview.GeckoRuntimeSettings
import org.mozilla.geckoview.GeckoVRManager

/**
 * WebXR pages (native/xr-layer/web_vr.cpp). Godot's frame thread calls [frame] and [take]; native calls back
 * for the page's picture, which Gecko registers with a class of its own that only reflection reaches.
 */
object WebVrNative {
    init { System.loadLibrary("quest_video_layer") }
    private class Texture(val source: SurfaceTexture, val name: Int)
    private val textures = HashMap<Long, Texture>()
    private var current: SurfaceTexture? = null
    private class Calls(type: Class<*>) {
        val lookup: Method = type.getMethod("lookup", Long::class.javaPrimitiveType)
        val attach: Method = type.getMethod("attachToGLContext", Long::class.javaPrimitiveType, Int::class.javaPrimitiveType)
        val update: Method = type.getMethod("updateTexImage")
        val free: Method = type.getMethod("releaseTexImage")
        init { for (call in listOf(lookup, attach, update, free)) call.isAccessible = true }
    }
    private val calls by lazy { Calls(Class.forName("org.mozilla.gecko.gfx.GeckoSurfaceTexture")) }
    private val matrix = FloatArray(16)

    /** Address of the block shared with Gecko, 0 when it could not be made. */
    @JvmStatic private external fun context(owner: Class<*>): Long
    @JvmStatic external fun frame(instance: Long, session: Long, system: Long, getProc: Long, space: Long, time: Long,
        refresh: Float, floor: Float, hands: FloatArray): Boolean
    /** Address of the projection layer to submit this frame; 0 without one. */
    @JvmStatic external fun take(): Long
    @JvmStatic external fun leave()
    @JvmStatic external fun recenter()
    /** Any thread: no frames will come for a while. */
    @JvmStatic external fun suspend()
    @JvmStatic external fun status(): String

    /** The page's picture on the bound context: the texture's transform, then its GL name. */
    @JvmStatic private fun acquire(handle: Long, egl: Long): FloatArray? {
        val texture = textures[handle] ?: run {
            val source = calls.lookup.invoke(null, handle) as? SurfaceTexture ?: return null
            val name = IntArray(1); GLES20.glGenTextures(1, name, 0)
            calls.attach.invoke(source, egl, name[0])
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, name[0])
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            Texture(source, name[0]).also { textures[handle] = it }
        }
        calls.update.invoke(texture.source)
        current = texture.source
        texture.source.getTransformMatrix(matrix)
        return matrix + texture.name.toFloat()
    }
    @JvmStatic private fun release() { val source = current; current = null; if (source != null) calls.free.invoke(source) }
    /** The session's textures: detaching deletes their GL names, unless Gecko already dropped the texture. */
    @JvmStatic private fun clear() {
        for (texture in textures.values) runCatching { texture.source.detachFromGLContext() }
            .onFailure { GLES20.glDeleteTextures(1, intArrayOf(texture.name), 0) }
        textures.clear(); current = null
    }

    /**
     * Before Gecko starts, and only with the viewer's switch on. Gecko hands out the picture of a WebXR page
     * only without its GPU process, which it decides once, at its start: from the file, not from a setting
     * made later. False leaves [builder] as it was.
     */
    internal fun prepare(owner: Activity, builder: GeckoRuntimeSettings.Builder): Boolean = runCatching {
        val address = context(WebVrNative::class.java)
        check(address != 0L)
        val file = File(owner.filesDir, "browser-web-vr.yaml")
        file.writeText(CONFIG)
        GeckoVRManager.setExternalContext(address)
        builder.configFilePath(file.path)
        true
    }.getOrElse { error -> WebBrowserTrail.mark("web.vr", "refused ${error.javaClass.simpleName}"); false }

    internal const val CONFIG = "prefs:\n  dom.vr.webxr.enabled: true\n  layers.gpu-process.enabled: false\n  webgl.allow-in-parent: true\n"
}
