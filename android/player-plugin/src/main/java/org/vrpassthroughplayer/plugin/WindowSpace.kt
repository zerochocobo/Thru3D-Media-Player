package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.view.Surface
import android.view.View
import java.util.function.Consumer

/** The picture of a PICO OS 6 window, which can give each eye its own half (android/pico-window). Only the PICO
 *  packages carry it, so it is looked up; everywhere else the window keeps its SurfaceView. */
internal object WindowSpace {
    private const val HOME = "org.vrpassthroughplayer.window."
    private val type by lazy {
        runCatching {
            val ready = Class.forName(HOME + "SpaceWindow").getMethod("getReady").invoke(null) as Boolean
            if (ready) Class.forName(HOME + "SpacePicture") else null
        }.getOrNull()
    }
    val ready get() = type != null

    /** Takes [layer] with it and shows it over the picture. */
    fun picture(activity: Activity, layer: View, changed: (Surface?) -> Unit): View =
        checkNotNull(type).getConstructor(Activity::class.java, View::class.java, Consumer::class.java).newInstance(activity, layer, Consumer<Surface?>(changed)) as View

    fun shape(view: View, aspect: Double) {
        if (type?.isInstance(view) == true) view.javaClass.getMethod("shape", Double::class.javaPrimitiveType).invoke(view, aspect)
    }

    /** False when [view] is not such a picture. */
    fun packed(view: View, layout: WindowLayout): Boolean {
        if (type?.isInstance(view) != true) return false
        view.javaClass.getMethod("packed", Int::class.javaPrimitiveType).invoke(view, layout.ordinal) // MONO 0, SIDE_BY_SIDE 1, TOP_BOTTOM 2
        return true
    }
}
