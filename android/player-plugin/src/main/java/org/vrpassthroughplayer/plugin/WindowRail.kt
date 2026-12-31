package org.vrpassthroughplayer.plugin

import android.animation.ValueAnimator
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Outline
import android.graphics.Paint
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/** The sources as one capsule, the window's form of modern_ui/source_rail.gd: icons at rest; a pointer that stays, or a
 *  source just chosen, draws it down over the empty strip below until every icon has its name. Its top edge, its columns
 *  and its icons never move. */
internal class WindowRail(context: Context, private val style: WindowStyle, sources: List<Source>, private val chosen: (Int) -> Unit) : FrameLayout(context) {
    class Source(val name: String, val full: String, val icon: Int, val solid: Int)

    private var open = 0f // 0 to 1
    private var wanted = false
    private val rest = style.dp(REST)
    private val tall = style.dp(TALL)
    private val low get() = (rest + (tall - rest) * open).toInt() // the capsule's lower edge
    private val items: List<Item>
    private val mark = ImageView(context).apply { setImageResource(R.drawable.window_logo) }
    private val plate = style.sheet(REST / 2)
    private var motion: ValueAnimator? = null
    private var coming = false // it opens as soon as the pointer has stayed
    private val opens = Runnable { coming = false; want(true) }
    private val closes = Runnable { want(false) }

    init {
        setWillNotDraw(false)
        elevation = style.dp(3).toFloat()
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) { outline.setRoundRect(0, 0, view.width, low, rest / 2f); outline.alpha = .5f + .5f * open }
        }
        val row = LinearLayout(context).apply { setPadding(style.dp(4), 0, style.dp(4), 0) }
        row.addView(mark, LinearLayout.LayoutParams(style.dp(34), style.dp(34)).apply { setMargins(style.dp(14), (rest - style.dp(34)) / 2, style.dp(10), 0) })
        items = sources.mapIndexed { index, source -> Item(source).apply { setOnClickListener { chosen(index); confirm() } } }
        for (item in items) row.addView(item, LinearLayout.LayoutParams(style.dp(PITCH), tall))
        addView(row, LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, tall))
    }

    var current = 0
        set(value) { field = value; items.forEachIndexed { index, item -> item.show(index == value) } }

    /** Without the mark where the window is narrow. */
    fun narrow(value: Boolean) { mark.visibility = if (value) View.GONE else View.VISIBLE }
    fun names(): List<Pair<String, View>> = items.map { it.source.name to it }

    private fun stay() { coming = false; removeCallbacks(opens) }
    /** The names once, also for eyes, which do not hover. */
    private fun confirm() {
        stay()
        want(true)
        removeCallbacks(closes)
        postDelayed(closes, SHOWN_MS)
    }

    private fun want(value: Boolean) {
        if (wanted == value) return
        wanted = value
        motion?.cancel()
        motion = ValueAnimator.ofFloat(open, if (value) 1f else 0f).setDuration(MOVE_MS).apply {
            addUpdateListener {
                open = it.animatedValue as Float
                items.forEach { item -> item.pose() }
                invalidate()
                invalidateOutline()
            }
            start()
        }
    }

    override fun dispatchHoverEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE -> if (event.y <= low) {
                removeCallbacks(closes)
                if (!wanted && !coming) { coming = true; postDelayed(opens, ENTER_MS) }
            } else leave()
            MotionEvent.ACTION_HOVER_EXIT -> leave()
        }
        return super.dispatchHoverEvent(event)
    }
    private fun leave() {
        stay()
        removeCallbacks(closes)
        postDelayed(closes, LEAVE_MS)
    }

    /** What is not drawn does not take the press either. */
    override fun dispatchTouchEvent(event: MotionEvent) = if (event.actionMasked == MotionEvent.ACTION_DOWN && event.y > low) false else super.dispatchTouchEvent(event)

    override fun onDraw(canvas: Canvas) {
        plate.setBounds(0, 0, width, low)
        plate.draw(canvas)
    }

    override fun onDetachedFromWindow() {
        stay()
        removeCallbacks(closes)
        motion?.cancel()
        super.onDetachedFromWindow()
    }

    private inner class Item(val source: Source) : FrameLayout(context) {
        private val glyph = ImageView(context)
        private val name: TextView = style.text(13f).apply {
            text = source.name
            gravity = Gravity.CENTER
            alpha = 0f
            includeFontPadding = false
            setAutoSizeTextTypeUniformWithConfiguration(9, 13, 1, TypedValue.COMPLEX_UNIT_SP)
        }
        private val pen = Paint(Paint.ANTI_ALIAS_FLAG)
        private var current = false

        init {
            setWillNotDraw(false)
            contentDescription = source.full
            addView(glyph, LayoutParams(style.dp(28), style.dp(28), Gravity.CENTER_HORIZONTAL).apply { topMargin = (rest - style.dp(28)) / 2 })
            addView(name, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, style.dp(21)).apply { topMargin = style.dp(43); marginStart = style.dp(4); marginEnd = style.dp(4) })
            show(false)
        }

        /** The source being shown is the one solid pill of the capsule. */
        fun show(value: Boolean) {
            current = value
            isSelected = value
            glyph.setImageResource(if (value) source.solid else source.icon)
            val ink = if (value) style.colors.panel else style.colors.text
            glyph.imageTintList = ColorStateList.valueOf(ink)
            name.setTextColor(ink)
            invalidate()
        }
        fun pose() { name.alpha = ((open - .35f) / .65f).coerceIn(0f, 1f); invalidate() }

        override fun drawableStateChanged() { super.drawableStateChanged(); invalidate() }
        override fun onDraw(canvas: Canvas) {
            val lit = isHovered || isFocused || isPressed
            if (!current && !lit) return
            pen.color = if (!current) style.colors.hover else if (lit) WindowColors.mix(style.colors.text, style.colors.accent, .22f) else style.colors.text
            val inset = style.dp(4).toFloat()
            canvas.drawRoundRect(inset / 2, inset, width - inset / 2, low - inset, rest / 2f - inset, rest / 2f - inset, pen)
        }
    }

    companion object {
        const val TOP = 12 // from the window's edge
        const val REST = 56
        const val TALL = 72
        private const val PITCH = 68
        private const val ENTER_MS = 200L // a pass across it opens nothing
        private const val LEAVE_MS = 500L // leaving it for a neighbour closes nothing
        private const val SHOWN_MS = 1500L
        private const val MOVE_MS = 160L
    }
}
