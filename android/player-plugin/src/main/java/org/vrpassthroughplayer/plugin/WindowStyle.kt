package org.vrpassthroughplayer.plugin

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.ClipDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.RippleDrawable
import android.graphics.drawable.StateListDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.SeekBar
import android.widget.TextView
import org.json.JSONObject
import java.util.WeakHashMap
import kotlin.math.pow
import kotlin.math.roundToInt

/** The colours the immersive app's menus draw with, by the names of ui_theme.gd. */
internal data class WindowColors(val panel: Int, val tile: Int, val text: Int, val muted: Int, val accent: Int, val primaryInk: Int, val primaryHover: Int,
                                 val selected: Int, val hover: Int, val track: Int, val knob: Int, val danger: Int) {
    val light get() = luminance(panel) > .179
    /** Without a picture. */
    val empty get() = mix(tile, panel, .45f)

    companion object {
        /** The modern layout's own scheme, until the immersive app has sent another. */
        val PEARL = WindowColors(0xFFEDF2F8.toInt(), 0xFFD3DEED.toInt(), 0xFF182D48.toInt(), 0xFF53667E.toInt(), 0xFF285FC2.toInt(), Color.WHITE, 0xFF174CAA.toInt(),
            0xFFB2C6E8.toInt(), 0xFF9AB4E1.toInt(), 0xFF9AAEC7.toInt(), Color.WHITE, 0xFFB33745.toInt())

        /** Comes with every switch, also without a film. */
        fun parse(text: String?): WindowColors? = runCatching {
            val colors = JSONObject(text.orEmpty()).getJSONObject("colors")
            fun of(role: String) = colors.getString(role).also { require(it.length == 6) }.toInt(16) or 0xFF000000.toInt()
            WindowColors(of("panel"), of("tile"), of("text"), of("muted"), of("accent"), of("primary_ink"), of("primary_hover"), of("selected"), of("hover"), of("track"), of("knob"), of("danger"))
        }.getOrNull()

        fun mix(from: Int, to: Int, share: Float): Int {
            fun part(shift: Int) = ((from ushr shift and 255) + ((to ushr shift and 255) - (from ushr shift and 255)) * share).roundToInt() shl shift
            return 0xFF000000.toInt() or part(16) or part(8) or part(0)
        }
        fun faded(color: Int, alpha: Int) = color and 0xFFFFFF or (alpha shl 24)
        fun luminance(color: Int): Double {
            fun part(shift: Int) = ((color ushr shift and 255) / 255.0).let { if (it <= .04045) it / 12.92 else ((it + .055) / 1.055).pow(2.4) }
            return part(16) * .2126 + part(8) * .7152 + part(0) * .0722
        }
        fun contrast(one: Int, other: Int): Double = (maxOf(luminance(one), luminance(other)) + .05) / (minOf(luminance(one), luminance(other)) + .05)
    }
}

/** The window's controls, drawn as the modern layout draws them (docs/design/MODERN_UI_GUIDELINES_CN.md): one rounded sheet,
 *  capsules for what is chosen, round keys without a face of their own, and one filled key for the main action. */
internal class WindowStyle(private val context: Context, val colors: WindowColors) {
    private val density = context.resources.displayMetrics.density
    fun dp(value: Int) = (value * density).roundToInt()

    fun shape(color: Int, radius: Int) = GradientDrawable().apply { setColor(color); cornerRadius = dp(radius).toFloat() }

    /** A sheet with a little light from above and a fine rim. [alpha] below 255 only over a film. */
    fun sheet(radius: Int, alpha: Int = 255): GradientDrawable {
        val bright = WindowColors.mix(colors.panel, Color.WHITE, if (colors.light) .35f else .035f)
        val low = WindowColors.mix(colors.panel, colors.tile, .45f)
        val rim = WindowColors.faded(colors.track, if (colors.light) 0x8C else 0x73)
        return GradientDrawable(GradientDrawable.Orientation.TL_BR, intArrayOf(bright, colors.panel, low).map { WindowColors.faded(it, alpha) }.toIntArray()).apply {
            cornerRadius = dp(radius).toFloat()
            if (radius > 0) setStroke(dp(1), rim)
        }
    }

    /** A face that lights up under the pointer. */
    fun face(color: Int, hover: Int, radius: Int, inset: Int = 0): Drawable {
        val states = StateListDrawable().apply {
            setExitFadeDuration(120)
            addState(intArrayOf(android.R.attr.state_hovered), shape(hover, radius))
            addState(intArrayOf(android.R.attr.state_focused), shape(hover, radius))
            addState(intArrayOf(), shape(color, radius))
        }
        return RippleDrawable(ColorStateList.valueOf(WindowColors.faded(colors.text, 0x2E)), states, shape(Color.WHITE, radius)).apply {
            if (inset > 0) for (layer in 0 until numberOfLayers) setLayerInset(layer, dp(inset), dp(inset), dp(inset), dp(inset))
        }
    }

    fun text(size: Float, color: Int = colors.text, bold: Boolean = false) = TextView(context).apply {
        textSize = size
        setTextColor(color)
        gravity = Gravity.CENTER_VERTICAL
        maxLines = 1
        ellipsize = TextUtils.TruncateAt.END
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    fun row() = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }

    private val tips = WeakHashMap<View, String>()
    /** What WindowTips says under a ray that stays on [view]; names that are cut off need nothing here. */
    fun tip(view: View) = tips[view].orEmpty()
    fun tip(view: View, words: String?) { if (words == null) tips.remove(view) else tips[view] = words }

    fun label(view: View, name: String) {
        view.contentDescription = name
        tip(view, name)
    }

    /** A round key: only its icon until the pointer is on it. */
    fun key(icon: Int, name: String, size: Int = KEY, action: () -> Unit) = Key(context, this).apply {
        setImageResource(icon)
        setPadding(dp(size - ICON) / 2, dp(size - ICON) / 2, dp(size - ICON) / 2, dp(size - ICON) / 2)
        layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
        label(this, name)
        setOnClickListener { action() }
    }

    /** [on]: the function works, its icon says so with a dot under it. [opened]: its panel is open. Neither changes the hover. */
    @SuppressLint("AppCompatCustomView")
    class Key(context: Context, private val style: WindowStyle) : ImageButton(context) {
        private val pen = Paint(Paint.ANTI_ALIAS_FLAG)
        var on = false
            set(value) { field = value; paint() }
        var opened = false
            set(value) { field = value; paint() }
        init { scaleType = ScaleType.FIT_CENTER; paint() }
        private fun paint() {
            background = style.face(if (opened) style.colors.selected else Color.TRANSPARENT, style.colors.hover, 99)
            imageTintList = ColorStateList.valueOf(if (on && !opened) style.colors.accent else style.colors.text)
            isSelected = on
            invalidate()
        }
        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            if (!on) return
            pen.color = if (opened) style.colors.text else style.colors.accent
            canvas.drawCircle(width / 2f, height - style.dp(6).toFloat(), style.dp(2).toFloat() + .5f, pen)
        }
    }

    /** A key that says its name beside it where there is room. */
    fun named(icon: Int, name: String, action: () -> Unit) = Named(context, this, icon, name).apply {
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(KEY))
        label(this, name)
        setOnClickListener { action() }
    }
    @SuppressLint("AppCompatCustomView", "ViewConstructor")
    class Named(context: Context, private val style: WindowStyle, private val icon: Int, private val name: String) : TextView(context) {
        private val pen = Paint(Paint.ANTI_ALIAS_FLAG).also { it.color = style.colors.accent }
        var on = false
            set(value) { field = value; show() }
        var narrow = false
            set(value) { if (field != value) { field = value; show() } }
        init {
            textSize = 15f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER_VERTICAL
            maxLines = 1
            background = style.face(Color.TRANSPARENT, style.colors.hover, 99)
            show()
        }
        private fun show() {
            val ink = if (on) style.colors.accent else style.colors.text
            isSelected = on
            text = if (narrow) "" else name
            setTextColor(ink)
            style.icon(this, icon, ink, ICON)
            if (narrow) compoundDrawablePadding = 0
            setPadding(style.dp(KEY - ICON) / 2, 0, style.dp(if (narrow) KEY - ICON else 32) / 2, 0)
        }
        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            if (on) canvas.drawCircle(paddingLeft + style.dp(ICON) / 2f, height - style.dp(6).toFloat(), style.dp(2).toFloat() + .5f, pen)
        }
    }

    /** A capsule with an icon before its words. */
    fun capsule(icon: Int, name: String, face: Drawable = face(colors.tile, colors.hover, 99), action: () -> Unit) = text(15f, bold = true).apply {
        text = name
        background = face
        icon(this, icon)
        setPadding(dp(16), 0, dp(18), 0)
        label(this, name)
        setOnClickListener { action() }
    }
    fun icon(view: TextView, icon: Int, tint: Int = colors.text, size: Int = 22, end: Int = 0) {
        fun drawn(id: Int, side: Int) = if (id == 0) null else context.getDrawable(id)?.mutate()?.apply { setBounds(0, 0, dp(side), dp(side)); setTint(tint) }
        view.compoundDrawablePadding = dp(8)
        view.setCompoundDrawablesRelative(drawn(icon, size), null, drawn(end, 18), null)
    }
    /** Only the icon where there is no room for the words. */
    fun narrow(view: TextView, name: String, narrow: Boolean) {
        view.text = if (narrow) "" else name
        view.compoundDrawablePadding = if (narrow) 0 else dp(8)
        view.setPadding(dp(if (narrow) 13 else 16), 0, dp(if (narrow) 13 else 18), 0)
    }

    /** The words that open a panel, while it is open. */
    fun opened(view: View, value: Boolean, rest: Int = colors.tile) { view.background = face(if (value) colors.selected else rest, colors.hover, 99) }

    /** A choice with a picture, for the few that can be drawn. */
    fun tile(icon: Int, name: String, action: () -> Unit) = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        isClickable = true
        contentDescription = name
        addView(ImageView(context).apply { setImageResource(icon); imageTintList = ColorStateList.valueOf(colors.text) }, LinearLayout.LayoutParams(dp(34), dp(34)))
        addView(text(15f).apply { text = name; gravity = Gravity.CENTER; setPadding(dp(4), dp(5), dp(4), 0) })
        setOnClickListener { action() }
    }
    fun choose(tile: LinearLayout, chosen: Boolean) {
        tile.isSelected = chosen
        tile.background = face(if (chosen) colors.selected else Color.TRANSPARENT, colors.hover, 16)
        (tile.getChildAt(1) as TextView).typeface = if (chosen) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
    }

    /** The lower edge of [view] in [parent], which covers it. */
    fun below(view: View, parent: View): Int {
        val at = IntArray(2).also(view::getLocationInWindow)[1]
        return at + view.height - IntArray(2).also(parent::getLocationInWindow)[1]
    }

    /** How much of a film was seen, on the lower edge of its picture. */
    @SuppressLint("ViewConstructor")
    class Line(context: Context, private val style: WindowStyle) : View(context) {
        private val pen = Paint()
        var share = 0f
            set(value) { field = value.takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: 0f; visibility = if (field >= .01f) VISIBLE else GONE; invalidate() }
        override fun onDraw(canvas: Canvas) {
            pen.color = 0x80000000.toInt()
            canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), pen)
            pen.color = style.colors.accent
            canvas.drawRect(0f, 0f, width * share, height.toFloat(), pen)
        }
    }

    /** The one main action of a page. */
    fun primary(name: String, action: () -> Unit) = text(16f, colors.primaryInk, bold = true).apply {
        text = name
        gravity = Gravity.CENTER
        background = face(colors.accent, colors.primaryHover, 99)
        setPadding(dp(30), 0, dp(30), 0)
        setOnClickListener { action() }
    }

    /** One line of a list in a panel. What is chosen has the capsule, the weight and a check. */
    fun choice(name: String, chosen: Boolean, note: String = "", action: () -> Unit): View = row().apply {
        background = face(if (chosen) colors.selected else Color.TRANSPARENT, colors.hover, 14)
        isClickable = true
        isSelected = chosen
        setPadding(dp(16), 0, dp(12), 0)
        addView(text(16f, bold = chosen).apply { text = name }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
        if (note.isNotEmpty()) addView(text(14f, if (chosen) colors.text else colors.muted).apply { text = note; setPadding(dp(12), 0, dp(4), 0) })
        addView(ImageView(context).apply {
            setImageResource(R.drawable.window_check)
            imageTintList = ColorStateList.valueOf(colors.text)
            visibility = if (chosen) View.VISIBLE else View.INVISIBLE
        }, LinearLayout.LayoutParams(dp(20), dp(20)).apply { marginStart = dp(8) })
        setOnClickListener { action() }
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(ROW))
    }

    /** Opens a list where its choice is. */
    fun reveal(list: View, rows: LinearLayout) = list.post {
        val chosen = (0 until rows.childCount).map(rows::getChildAt).firstOrNull { it.isSelected } ?: return@post
        list.scrollTo(0, chosen.top - (list.height - chosen.height) / 2)
    }

    fun slider() = SeekBar(context).apply {
        fun bar(color: Int) = shape(color, 3)
        progressDrawable = LayerDrawable(arrayOf(bar(colors.track), ClipDrawable(bar(colors.accent), Gravity.START, ClipDrawable.HORIZONTAL))).apply {
            setId(0, android.R.id.background)
            setId(1, android.R.id.progress)
            for (layer in 0..1) { setLayerHeight(layer, dp(5)); setLayerGravity(layer, Gravity.CENTER_VERTICAL or Gravity.FILL_HORIZONTAL) }
        }
        thumb = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setSize(dp(20), dp(20))
            setColor(this@WindowStyle.colors.knob)
            setStroke(dp(2), this@WindowStyle.colors.accent)
        }
        background = RippleDrawable(ColorStateList.valueOf(WindowColors.faded(colors.accent, 0x33)), null, null)
        splitTrack = false
        setPadding(dp(14), 0, dp(14), 0)
    }

    fun spinner() = ProgressBar(context).apply {
        indeterminateTintList = ColorStateList.valueOf(colors.accent)
        layoutParams = FrameLayout.LayoutParams(dp(64), dp(64), Gravity.CENTER)
    }

    companion object {
        const val KEY = 52
        const val ICON = 26
        const val ROW = 48
        const val EDGE = 16 // from the window's edge to what floats over a film
    }
}

/** Panels that belong to a key, one at a time, over everything else of the page: above the middle of the key or
 *  below its right end, as far as the window lets them. [closes]: a press beside the panel closes it and does nothing else. */
internal class WindowPopups(context: Context, private val style: WindowStyle, private val above: Boolean, private val closes: Boolean,
                            private val changed: () -> Unit) : FrameLayout(context) {
    var current: View? = null
        private set
    private var anchor: View? = null
    /** Where they may stand, in pixels of this view. */
    var room: () -> Rect = { Rect(0, 0, width, height) }

    /** Takes [panel] for its own, closed. */
    fun <T : View> add(panel: T, padding: Int = 8): T = panel.apply {
        background = style.sheet(24)
        elevation = style.dp(10).toFloat()
        isClickable = true
        clipToOutline = true
        visibility = View.GONE
        setPadding(style.dp(padding), style.dp(padding), style.dp(padding), style.dp(padding))
        this@WindowPopups.addView(this, LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }

    fun toggle(panel: View, at: View) = if (current === panel) close() else open(panel, at)
    fun open(panel: View, at: View) {
        current?.takeIf { it !== panel }?.visibility = View.GONE
        current = panel
        anchor = at
        panel.visibility = View.VISIBLE
        panel.alpha = 0f
        panel.translationY = style.dp(if (above) 8 else -8).toFloat()
        panel.animate().alpha(1f).translationY(0f).setDuration(140)
        listen()
    }
    fun close() {
        val panel = current ?: return
        panel.animate().cancel()
        panel.visibility = View.GONE
        current = null
        anchor = null
        listen()
    }
    private fun listen() {
        if (closes) { setOnClickListener { close() }; isClickable = current != null }
        requestLayout()
        changed()
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        val panel = current ?: return
        val key = anchor ?: return
        val at = Rect(0, 0, key.width, key.height)
        val mine = IntArray(2).also(::getLocationInWindow)
        IntArray(2).also(key::getLocationInWindow).let { at.offset(it[0] - mine[0], it[1] - mine[1]) }
        val room = room()
        val wide = panel.layoutParams.width.let { if (it > 0) minOf(it, room.width()) else room.width() }
        panel.measure(MeasureSpec.makeMeasureSpec(wide, if (panel.layoutParams.width > 0) MeasureSpec.EXACTLY else MeasureSpec.AT_MOST),
            MeasureSpec.makeMeasureSpec(room.height().coerceAtLeast(0), MeasureSpec.AT_MOST))
        val x = (if (above) at.centerX() - panel.measuredWidth / 2 else at.right - panel.measuredWidth).coerceIn(room.left, maxOf(room.left, room.right - panel.measuredWidth))
        val y = if (above) room.bottom - panel.measuredHeight else room.top
        panel.layout(x, y, x + panel.measuredWidth, y + panel.measuredHeight)
    }
}
