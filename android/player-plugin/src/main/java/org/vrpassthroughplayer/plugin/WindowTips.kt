package org.vrpassthroughplayer.plugin

import android.graphics.Rect
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView

/** Under a ray that stays: the whole of a name that had to be cut, or what a key without words does. The system's own tips do
 *  not come up here: they start waiting again with every tremble of the ray, and the other hand's ray takes them away. */
internal class WindowTips(private val host: FrameLayout, private val style: WindowStyle, private val changed: () -> Unit) {
    private class Ray { var target: View? = null; var gone: Runnable? = null }

    private val rays = HashMap<Int, Ray>() // by device: each hand has its own
    private var owner: Ray? = null // the one that came to something new last
    private var shown: View? = null
    private var pressed: View? = null
    private val bubble = style.text(15f).apply {
        background = style.sheet(14)
        elevation = style.dp(8).toFloat()
        maxLines = 5
        setPadding(style.dp(14), style.dp(8), style.dp(14), style.dp(9))
    }
    private val come = Runnable { (pressed ?: owner?.target)?.let(::show) }
    val text get() = if (shown == null) "" else bubble.text.toString()

    fun pointed(event: MotionEvent) {
        if (!event.isFromSource(InputDevice.SOURCE_CLASS_POINTER)) return
        val ray = rays.getOrPut(event.deviceId) { Ray() }
        when (event.actionMasked) {
            MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE -> {
                ray.gone?.let(host::removeCallbacks)
                ray.gone = null
                val target = under(event)
                if (target !== ray.target) {
                    ray.target = target
                    owner = ray
                    await(SHOW_MS)
                } else if (ray === owner && shown === target && target != null && said(target) != text) show(target) // it says something else now
            }
            // Also sent each time the other hand's ray moves: it has left only when it does not come back.
            MotionEvent.ACTION_HOVER_EXIT -> if (ray.gone == null) ray.gone = Runnable {
                rays.values.remove(ray)
                if (ray === owner) { owner = null; hide() }
            }.also { host.postDelayed(it, LEAVE_MS) }
            MotionEvent.ACTION_SCROLL -> { ray.target = null; hide() }
        }
    }

    /** Pressing takes the tip away; held down it comes for eyes, which do not hover. */
    fun touched(event: MotionEvent) {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> { pressed = under(event); await(HOLD_MS) }
            MotionEvent.ACTION_MOVE -> if (pressed != null && under(event) !== pressed) { pressed = null; hide() }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { pressed = null; hide() }
        }
    }

    fun hide() {
        host.removeCallbacks(come)
        if (shown == null) return
        shown = null
        bubble.animate().cancel()
        host.overlay.remove(bubble)
        changed()
    }

    private fun await(after: Long) {
        hide()
        host.postDelayed(come, after)
    }

    private fun show(target: View) {
        val words = if (target.isShown) said(target) else ""
        val from = Rect()
        if (words.isEmpty() || !(cut(target).firstOrNull() ?: target).getGlobalVisibleRect(from)) return hide()
        val mine = Rect().also(host::getGlobalVisibleRect)
        from.offset(-mine.left, -mine.top)
        val edge = style.dp(10)
        bubble.text = words
        bubble.measure(View.MeasureSpec.makeMeasureSpec(minOf(host.width - 2 * edge, style.dp(WIDEST)), View.MeasureSpec.AT_MOST), View.MeasureSpec.makeMeasureSpec(host.height, View.MeasureSpec.AT_MOST))
        val wide = bubble.measuredWidth
        val high = bubble.measuredHeight
        val x = (from.centerX() - wide / 2).coerceIn(edge, maxOf(edge, host.width - edge - wide))
        val below = from.bottom + style.dp(6)
        val y = if (below + high + edge <= host.height) below else (from.top - style.dp(6) - high).coerceAtLeast(edge)
        bubble.layout(x, y, x + wide, y + high)
        if (shown == null) {
            bubble.alpha = 0f
            host.overlay.add(bubble)
            bubble.animate().alpha(1f).setDuration(100)
        }
        shown = target
        changed()
    }

    private fun under(event: MotionEvent): View? {
        val mine = IntArray(2).also(host::getLocationInWindow)
        return under(host, event.x - mine[0], event.y - mine[1])
    }

    /** What a press there would mean, or the words there. */
    private fun under(view: View, x: Float, y: Float): View? {
        if (view.visibility != View.VISIBLE || view.alpha < .5f || x < 0 || y < 0 || x >= view.width || y >= view.height) return null
        if (view is ViewGroup) for (index in view.childCount - 1 downTo 0) {
            val child = view.getChildAt(index)
            val found = under(child, x + view.scrollX - child.x, y + view.scrollY - child.y) ?: continue
            return if (found.isClickable || !view.isClickable) found else view
        }
        return view.takeIf { it.isClickable || it is TextView && it.text.isNotEmpty() }
    }

    private fun said(target: View): String {
        val cut = cut(target)
        val tip = style.tip(target)
        if (tip.isNotEmpty() && (cut.isNotEmpty() || !reads(target, tip))) return tip
        return cut.joinToString("\n") { it.text }
    }

    private fun reads(view: View, words: String): Boolean = view.visibility == View.VISIBLE &&
        (view is TextView && view.text.toString() == words || view is ViewGroup && (0 until view.childCount).any { reads(view.getChildAt(it), words) })

    /** The words of [view] that end in dots; a key inside it answers for its own. */
    private fun cut(view: View): List<TextView> = when {
        view.visibility != View.VISIBLE || view.alpha < .5f -> emptyList()
        view is TextView -> listOf(view).filter { text -> text.layout?.let { lines -> (0 until lines.lineCount).any { lines.getEllipsisCount(it) > 0 } } == true }
        view is ViewGroup -> (0 until view.childCount).map(view::getChildAt).filter { !it.isClickable }.flatMap(::cut)
        else -> emptyList()
    }

    private companion object {
        const val SHOW_MS = 350L
        const val HOLD_MS = 550L
        const val LEAVE_MS = 200L
        const val WIDEST = 560
    }
}
