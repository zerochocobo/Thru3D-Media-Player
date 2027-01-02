package org.vrpassthroughplayer.plugin

import android.view.MotionEvent
import android.view.View
import android.view.ViewTreeObserver
import android.view.Window

/** Pointer capture for headsets that never offer a mouse event to the immersive window: that window
 *  has no touchable area, so only captured events (which follow window focus, like keys) can reach it.
 *  Held only while an external mouse is present and the scene wants it. All calls are on the UI thread.
 *
 *  The request goes through the decor view: Godot's own render view refuses capture in XR. The framework
 *  hands captured events to the focused view, and Godot's view would consume them, hence the listener;
 *  without a focused, laid out view they arrive at Window.Callback.dispatchTrackballEvent instead. */
internal class MouseCapture(private val window: Window, private val deliver: (MotionEvent) -> Boolean) {
    private val mice = HashSet<Int>()
    private var requested = false
    private var refused = false // by the scene, which has asked at least once
    private var touchpad = false
    private var focused = window.decorView.hasWindowFocus()
    private var listening: View? = null
    private val focusMoved = ViewTreeObserver.OnGlobalFocusChangeListener { _, next -> listen(next) }

    fun request(enabled: Boolean) { requested = enabled; refused = !enabled; update() }
    /** The touchpad of a PS5 controller that plays: only captured does it tell where its fingers are. */
    fun touchpad(enabled: Boolean) { touchpad = enabled; update() }
    fun focus(active: Boolean) { focused = active; update() }
    fun device(id: Int, mouse: Boolean) { if (if (mouse) mice.add(id) else mice.remove(id)) update() }
    fun owns(id: Int) = id in mice

    fun close() { requested = false; touchpad = false; update() }

    private fun update() {
        val decor = window.decorView
        val want = wanted(requested, focused, mice.size) || (touchpad && focused && !refused)
        if (want == decor.hasPointerCapture()) return
        if (want) decor.requestPointerCapture() else decor.releasePointerCapture()
    }

    /** The system also takes capture away by itself, for example when the window loses focus. */
    fun changed(held: Boolean) {
        val observer = window.decorView.viewTreeObserver
        observer.removeOnGlobalFocusChangeListener(focusMoved)
        if (held) observer.addOnGlobalFocusChangeListener(focusMoved)
        listen(if (held) window.currentFocus else null)
    }

    private fun listen(view: View?) {
        listening?.setOnCapturedPointerListener(null)
        listening = view
        view?.setOnCapturedPointerListener { _, event -> deliver(event) }
    }

    companion object {
        fun wanted(requested: Boolean, focused: Boolean, mice: Int) = requested && focused && mice > 0
    }
}
