package org.vrpassthroughplayer.plugin

import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.opengl.Matrix
import android.view.Surface
import java.nio.ByteBuffer

/** Draws both eyes side by side into the encoder's surface. Every call belongs to one thread.
 * The context is its own: nothing here is shared with Godot or the player. */
internal class SpatialClipGl(private val external: Boolean) {
    private var display: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var context: EGLContext = EGL14.EGL_NO_CONTEXT
    private var config: EGLConfig? = null
    private var idle: EGLSurface = EGL14.EGL_NO_SURFACE
    private var window: EGLSurface = EGL14.EGL_NO_SURFACE
    private var program = 0
    private var warpAt = 0
    private var cropAt = 0
    private var small = IntArray(2) // framebuffer, texture
    private val target get() = if (external) GLES11Ext.GL_TEXTURE_EXTERNAL_OES else GLES30.GL_TEXTURE_2D
    val textures = IntArray(2)
    /** Texture transform of each eye's current picture. CPU pictures carry their row order here. */
    val crops = Array(2) { FloatArray(16).also { Matrix.setIdentityM(it,0) } }
    private val uploaded = arrayOfNulls<Pair<Int,Int>>(2)

    fun open() {
        display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        check(display != EGL14.EGL_NO_DISPLAY && EGL14.eglInitialize(display,IntArray(1),0,IntArray(1),0)) { "egl" }
        val found = arrayOfNulls<EGLConfig>(1)
        val count = IntArray(1)
        val wanted = intArrayOf(EGL14.EGL_RED_SIZE,8, EGL14.EGL_GREEN_SIZE,8, EGL14.EGL_BLUE_SIZE,8, EGL14.EGL_ALPHA_SIZE,8,
            EGL14.EGL_RENDERABLE_TYPE,EGLExt.EGL_OPENGL_ES3_BIT_KHR, EGL14.EGL_SURFACE_TYPE,EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
            RECORDABLE,1, EGL14.EGL_NONE)
        check(EGL14.eglChooseConfig(display,wanted,0,found,0,1,count,0) && count[0] > 0) { "egl_config" }
        config = found[0]
        context = EGL14.eglCreateContext(display,config,EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION,3,EGL14.EGL_NONE),0)
        check(context != EGL14.EGL_NO_CONTEXT) { "egl_context" }
        idle = EGL14.eglCreatePbufferSurface(display,config,intArrayOf(EGL14.EGL_WIDTH,16,EGL14.EGL_HEIGHT,16,EGL14.EGL_NONE),0)
        check(idle != EGL14.EGL_NO_SURFACE && EGL14.eglMakeCurrent(display,idle,idle,context)) { "egl_surface" }
        program = link(VERTEX,if (external) "#extension GL_OES_EGL_image_external_essl3 : require\n" else "",
            if (external) "samplerExternalOES" else "sampler2D")
        warpAt = GLES30.glGetUniformLocation(program,"warp")
        cropAt = GLES30.glGetUniformLocation(program,"crop")
        GLES30.glGenTextures(2,textures,0)
        for (texture in textures) {
            GLES30.glBindTexture(target,texture)
            GLES30.glTexParameteri(target,GLES30.GL_TEXTURE_MIN_FILTER,GLES30.GL_LINEAR)
            GLES30.glTexParameteri(target,GLES30.GL_TEXTURE_MAG_FILTER,GLES30.GL_LINEAR)
            GLES30.glTexParameteri(target,GLES30.GL_TEXTURE_WRAP_S,GLES30.GL_CLAMP_TO_EDGE)
            GLES30.glTexParameteri(target,GLES30.GL_TEXTURE_WRAP_T,GLES30.GL_CLAMP_TO_EDGE)
        }
        check(GLES30.glGetError() == GLES30.GL_NO_ERROR) { "gl" }
    }

    /** Tightly packed RGB or RGBA rows. [topFirst] says which edge the first row is. */
    fun upload(eye: Int, pixels: ByteBuffer, w: Int, h: Int, channels: Int, topFirst: Boolean) {
        if (display == EGL14.EGL_NO_DISPLAY) return // a last picture after closing
        require(channels in 3..4 && pixels.remaining() >= w*h*channels)
        val layout = if (channels == 4) GLES30.GL_RGBA else GLES30.GL_RGB
        GLES30.glBindTexture(target,textures[eye])
        GLES30.glPixelStorei(GLES30.GL_UNPACK_ALIGNMENT,1)
        if (uploaded[eye] != w to h) {
            GLES30.glTexImage2D(target,0,layout,w,h,0,layout,GLES30.GL_UNSIGNED_BYTE,pixels)
            uploaded[eye] = w to h
        } else GLES30.glTexSubImage2D(target,0,0,0,w,h,layout,GLES30.GL_UNSIGNED_BYTE,pixels)
        Matrix.setIdentityM(crops[eye],0)
        if (topFirst) {
            crops[eye][5] = -1f
            crops[eye][13] = 1f
        }
    }

    fun attach(surface: Surface) {
        detach()
        window = EGL14.eglCreateWindowSurface(display,config,surface,intArrayOf(EGL14.EGL_NONE),0)
        check(window != EGL14.EGL_NO_SURFACE) { "encoder_surface" }
    }

    fun detach() {
        if (window == EGL14.EGL_NO_SURFACE) return
        EGL14.eglMakeCurrent(display,idle,idle,context)
        EGL14.eglDestroySurface(display,window)
        window = EGL14.EGL_NO_SURFACE
    }

    private fun eyes(warps: Array<FloatArray>, count: Int, w: Int, h: Int) {
        GLES30.glUseProgram(program)
        GLES30.glDisable(GLES30.GL_BLEND)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        for (eye in 0 until count) {
            GLES30.glViewport(eye*w,0,w,h)
            GLES30.glBindTexture(target,textures[eye])
            GLES30.glUniformMatrix3fv(warpAt,1,false,warps[eye],0)
            GLES30.glUniformMatrix4fv(cropAt,1,false,crops[eye],0)
            GLES30.glDrawArrays(GLES30.GL_TRIANGLES,0,3)
        }
    }

    /** One pair into the encoder. [w] and [h] are one eye. */
    fun draw(warps: Array<FloatArray>, w: Int, h: Int, timeNs: Long): Boolean {
        check(EGL14.eglMakeCurrent(display,window,window,context)) { "encoder_surface" }
        // The two triangles never overlap an eye's edge, each is clipped by its viewport.
        GLES30.glEnable(GLES30.GL_SCISSOR_TEST)
        GLES30.glScissor(0,0,2*w,h)
        eyes(warps,2,w,h)
        EGLExt.eglPresentationTimeANDROID(display,window,timeNs)
        val sent = EGL14.eglSwapBuffers(display,window)
        EGL14.eglMakeCurrent(display,idle,idle,context)
        return sent
    }

    /** The left eye as top-first RGB, the same small picture a saved photo leaves behind. */
    fun thumbnail(warps: Array<FloatArray>, edge: Int): ByteArray {
        if (small[0] == 0) {
            GLES30.glGenFramebuffers(1,small,0)
            GLES30.glGenTextures(1,small,1)
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D,small[1])
            GLES30.glTexImage2D(GLES30.GL_TEXTURE_2D,0,GLES30.GL_RGBA,edge,edge,0,GLES30.GL_RGBA,GLES30.GL_UNSIGNED_BYTE,null)
            GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER,small[0])
            GLES30.glFramebufferTexture2D(GLES30.GL_FRAMEBUFFER,GLES30.GL_COLOR_ATTACHMENT0,GLES30.GL_TEXTURE_2D,small[1],0)
        }
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER,small[0])
        GLES30.glDisable(GLES30.GL_SCISSOR_TEST)
        eyes(warps,1,edge,edge)
        val pixels = ByteBuffer.allocateDirect(edge*edge*4)
        GLES30.glPixelStorei(GLES30.GL_PACK_ALIGNMENT,1)
        GLES30.glReadPixels(0,0,edge,edge,GLES30.GL_RGBA,GLES30.GL_UNSIGNED_BYTE,pixels)
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER,0)
        val rgb = ByteArray(edge*edge*3)
        for (y in 0 until edge) for (x in 0 until edge) for (c in 0..2)
            rgb[(y*edge+x)*3+c] = pixels[((edge-1-y)*edge+x)*4+c]
        return rgb
    }

    fun close() {
        if (display == EGL14.EGL_NO_DISPLAY) return
        detach()
        if (context != EGL14.EGL_NO_CONTEXT) {
            GLES30.glDeleteTextures(2,textures,0)
            if (small[0] != 0) {
                GLES30.glDeleteFramebuffers(1,small,0)
                GLES30.glDeleteTextures(1,small,1)
            }
            if (program != 0) GLES30.glDeleteProgram(program)
        }
        EGL14.eglMakeCurrent(display,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_CONTEXT)
        if (idle != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display,idle)
        if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display,context)
        // The process display stays initialized: Godot renders on it.
        EGL14.eglReleaseThread()
        display = EGL14.EGL_NO_DISPLAY
        context = EGL14.EGL_NO_CONTEXT
        idle = EGL14.EGL_NO_SURFACE
    }

    private fun link(vertex: String, extension: String, sampler: String): Int {
        fun shader(kind: Int, source: String): Int {
            val id = GLES30.glCreateShader(kind)
            GLES30.glShaderSource(id,source)
            GLES30.glCompileShader(id)
            val ok = IntArray(1)
            GLES30.glGetShaderiv(id,GLES30.GL_COMPILE_STATUS,ok,0)
            check(ok[0] == GLES30.GL_TRUE) { "shader ${GLES30.glGetShaderInfoLog(id)}" }
            return id
        }
        val v = shader(GLES30.GL_VERTEX_SHADER,vertex)
        val f = shader(GLES30.GL_FRAGMENT_SHADER,"#version 300 es\n$extension"+FRAGMENT.replace("SAMPLER",sampler))
        val id = GLES30.glCreateProgram()
        GLES30.glAttachShader(id,v)
        GLES30.glAttachShader(id,f)
        GLES30.glLinkProgram(id)
        GLES30.glDeleteShader(v)
        GLES30.glDeleteShader(f)
        val ok = IntArray(1)
        GLES30.glGetProgramiv(id,GLES30.GL_LINK_STATUS,ok,0)
        check(ok[0] == GLES30.GL_TRUE) { "shader_link" }
        return id
    }

    private companion object {
        const val RECORDABLE = 0x3142 // EGL_RECORDABLE_ANDROID
        // One oversized triangle. The mapping stays linear before the division,
        // so the vertex stage can carry it for the whole eye.
        const val VERTEX = """#version 300 es
uniform mat3 warp;
uniform mat4 crop;
out highp vec3 at;
void main() {
    vec2 uv = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
    vec3 q = warp*vec3(uv, 1.0);
    vec4 t = crop*vec4(q.xy, 0.0, q.z);
    at = vec3(t.xy, q.z);
    gl_Position = vec4(uv*2.0-1.0, 0.0, 1.0);
}
"""
        const val FRAGMENT = """precision highp float;
uniform SAMPLER picture;
in highp vec3 at;
out vec4 color;
void main() {
    color = vec4(texture(picture, at.xy/at.z).rgb, 1.0);
}
"""
    }
}
