package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.util.Log
import android.view.SurfaceView
import android.view.View

internal enum class WindowLayout { FLAT, SIDE_BY_SIDE, TOP_BOTTOM }

/** How a packed 3D frame is shown in the window. Same markers and shape rules as media_naming.gd,
 *  reduced to what a flat window can show. */
internal object WindowStereo {
    data class Stated(val layout: WindowLayout?, val half: Boolean?, val swapped: Boolean, val wide: Boolean,
                      val round: Boolean = false, val generic: Boolean = false, val sequential: Boolean = false)

    private const val SBS = "full[-_ ]?sbs|lrf?|sbsf?|hsbs|3dhf?|half[-_ ]?sbs|left[-_ ]*(?:by[-_ ]*)?right|(?:half[-_ ]*)?side[-_ ]*by[-_ ]*side"
    private const val TB = "full[-_ ]?(?:tb|ou)|tbf?|ouf?|3dvf?|hou|htb|top[-_ ]*(?:by[-_ ]*)?bottom|(?:half[-_ ]*)?over[-_ ]*under|half[-_ ]?(?:ou|tb)"
    private const val HALF = "hsbs|3dh|half[-_ ]?sbs|half[-_ ]*side[-_ ]*by[-_ ]*side|hou|htb|3dv|half[-_ ]?(?:ou|tb)|half[-_ ]*over[-_ ]*under"
    private const val FULL = "lrf|rlf|sbsf|tbf|btf|ouf|3dhf|3dvf|full[-_ ]?(?:sbs|tb|ou)"
    private const val WIDE = "180|vr180|180x180|360|vr360|fisheye(?:\\d{3})?|f180|180f|rf52|mkx200|mkx220|mkx22|vrca220"
    private const val SEQUENTIAL = "fs3d|frame[-_ ]*seq(?:uential)?(?:[-_ ]*3d)?"

    private fun marker(words: String) = Regex("(?:^|[_\\-\\s.\\[\\]()])(?:$words)(?=$|[_\\-\\s.\\[\\]()])", RegexOption.IGNORE_CASE)
    private val sbs = marker("$SBS|3d")
    private val rl = marker("rlf?")
    private val tb = marker(TB)
    private val bt = marker("btf?")
    private val half = marker(HALF)
    private val full = marker(FULL)
    private val wide = marker(WIDE)
    private val mono = marker("2d|mono")
    private val round = marker("360|vr360")
    private val axis = marker(SBS)
    private val sequential = marker(SEQUENTIAL)

    fun fromName(file: String): Stated {
        val name = file.substringAfterLast('/').let { if (it.substringAfterLast('.', "").length in 2..4) it.substringBeforeLast('.') else it }
        fun has(marker: Regex) = marker.containsMatchIn(name)
        // Alternating frames are no packing: flat, unless the decoder joins them (WindowPairing).
        if (has(sequential)) return Stated(WindowLayout.FLAT, null, has(rl), false, sequential = true)
        val layout = when {
            has(tb) || has(bt) -> WindowLayout.TOP_BOTTOM
            has(rl) || has(sbs) -> WindowLayout.SIDE_BY_SIDE
            has(mono) -> WindowLayout.FLAT
            else -> null
        }
        return Stated(layout, if (has(half)) true else if (has(full)) false else null, has(bt) || has(rl), has(wide), has(round),
            // "3D" alone does not say how the eyes are packed.
            layout == WindowLayout.SIDE_BY_SIDE && !has(axis) && !has(rl))
    }

    /** The layout a film opens with. [container] is mpv's stereo-in name; [stereo] whether each eye gets its own picture. */
    fun initial(name: String, container: String, width: Int, height: Int, stereo: Boolean = true): WindowLayout {
        val stated = fromName(name)
        // The system composes left/top as the left eye and cannot exchange them.
        if (stereo && (stated.swapped || container in setOf("sbsr", "sbs2r", "abr", "ab2r"))) return WindowLayout.FLAT
        if (stated.layout != null && !stated.generic) return stated.layout
        if (container in setOf("sbsl", "sbs2l", "sbsr", "sbs2r")) return WindowLayout.SIDE_BY_SIDE
        if (container in setOf("abl", "ab2l", "abr", "ab2r")) return WindowLayout.TOP_BOTTOM
        if (stated.generic) return WindowLayout.SIDE_BY_SIDE
        if (width <= 0 || height <= 0) return WindowLayout.FLAT
        val aspect = width.toDouble() / height
        return when {
            width == height * 2 && !stated.round -> WindowLayout.SIDE_BY_SIDE // VR180 pair
            aspect >= 3.2 -> WindowLayout.SIDE_BY_SIDE
            width >= 2880 && aspect in 0.96..1.04 -> WindowLayout.TOP_BOTTOM // 360 pair
            else -> WindowLayout.FLAT
        }
    }

    /** The same once the film has a picture. [joined]: its decoder made one picture of two views, or false, gives only one
     *  of them, whatever the name says; null for every other film. [chosen]: what the viewer picked, here or before. */
    fun shown(chosen: WindowLayout?, joined: Boolean?, name: String, container: String, width: Int, height: Int, stereo: Boolean = true): WindowLayout = when (joined) {
        true -> if (chosen == WindowLayout.FLAT) WindowLayout.FLAT else WindowLayout.SIDE_BY_SIDE
        false -> WindowLayout.FLAT
        null -> chosen ?: initial(name, container, width, height, stereo)
    }

    /** Width over height of the picture one eye sees. [half] is the viewer's own answer to whether each eye is squeezed. */
    fun eyeAspect(name: String, layout: WindowLayout, width: Int, height: Int, half: Boolean? = null): Double {
        val frame = width.toDouble() / height
        if (layout == WindowLayout.FLAT) return frame
        val stated = fromName(name)
        // A flat frame of ordinary shape squeezes each eye into half of it.
        val squeezed = half ?: stated.half ?: (!stated.wide && width != height * 2 && frame >= 1.2 && frame < 3.2)
        return if (squeezed) frame else if (layout == WindowLayout.SIDE_BY_SIDE) frame / 2 else frame * 2
    }

    /** The left eye of a packed 3D picture, for the video list. */
    fun oneEye(name: String, picture: Bitmap): Bitmap {
        val layout = initial(name, "", picture.width, picture.height, supported)
        if (layout == WindowLayout.FLAT) return picture
        val side = layout == WindowLayout.SIDE_BY_SIDE
        val eye = Bitmap.createBitmap(picture, 0, 0, if (side) picture.width / 2 else picture.width, if (side) picture.height else picture.height / 2)
        val width = (eye.height * eyeAspect(name, layout, picture.width, picture.height)).toInt().coerceAtLeast(1)
        return Bitmap.createScaledBitmap(eye, width, eye.height, true)
    }

    // metavr.view.SurfaceViewExt, Horizon OS SDK 207+. The system then doubles the buffer behind the
    // view and shows each half to one eye; the view keeps the size of one eye's picture.
    private val compose by lazy {
        runCatching { Class.forName("metavr.view.SurfaceViewExt").getMethod("setStereoComposition", SurfaceView::class.java, Int::class.javaPrimitiveType) }.getOrNull()
    }
    /** Without it (PICO OS 5) the window shows one eye of a 3D film, flat. */
    val supported get() = compose != null || WindowSpace.ready

    fun apply(view: View, layout: WindowLayout): Boolean = WindowSpace.packed(view, layout) || try {
        compose?.invoke(null, view, layout.ordinal) // MONO 0, SIDE_BY_SIDE 1, TOP_BOTTOM 2
        compose != null
    } catch (error: ReflectiveOperationException) {
        Log.w("Thru3DWindow", "stereo composition refused", error)
        false
    }
}
