package org.vrpassthroughplayer.plugin

import android.annotation.SuppressLint
import android.app.Activity
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.Rect
import android.graphics.RectF
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.roundToInt

/** The window's page for a book: the leaves BookBridge draws, as they look in the immersive app. A press on their left or
 *  right side turns them, one between brings the bars and puts them away. Main thread. */
@SuppressLint("ViewConstructor")
internal class WindowReader(private val activity: Activity, private val style: WindowStyle, private val remote: WindowRemote, private val host: Host) : FrameLayout(activity) {
    interface Host {
        fun closeBook()
        fun openImmersive()
        fun bookChanged()
    }

    private val main = Handler(Looper.getMainLooper())
    private val bridge = BookBridge({ activity.applicationContext }, ::laid, { _, _, _ -> }, { _, _, _ -> }, folder = "window-pages", fetch = ::fetch)
    private var book: WindowBook? = null
    private var session = 0
    private var sessions = 0
    private var copy: File? = null // of a network book, until it is closed
    private var places = emptyList<String>() // where each page starts
    private val count get() = places.size
    private var partial = false
    private var page = 0 // the right one of two, or the only one
    private var leaves = 1
    private var resuming = false // read aloud as soon as it is laid out
    private var voice: WindowVoice? = null
    private var reading: WindowReading? = null
    private val pictures = HashMap<Int, Bitmap?>()
    private val wanted = HashSet<Int>()
    private var barsShown = true
    private var overBars = false // a ray rests on them
    private var narrow = false

    private fun t(english: String, simplified: String) = UiLanguage.tr(activity, english, simplified)
    private fun dp(value: Int) = style.dp(value)
    private fun wrap(gravity: Int) = LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, gravity)

    private val sheets = Sheets()
    private val title = style.text(17f, bold = true).apply { setPadding(dp(4), 0, dp(20), 0) }
    private val titleSheet = style.row().apply {
        background = style.sheet(28)
        isClickable = true
        setPadding(dp(4), dp(4), dp(4), dp(4))
        addView(style.key(R.drawable.window_back, t("Back", "返回"), 48) { host.closeBook() })
        addView(title, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(48)))
    }
    val switch = style.capsule(R.drawable.window_immersive, t("Immersive mode", "沉浸模式"), style.face(Color.TRANSPARENT, style.colors.hover, 24)) { host.openImmersive() }
    private val switchSheet = style.row().apply {
        background = style.sheet(28)
        setPadding(dp(4), dp(4), dp(4), dp(4))
        addView(switch, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(48)))
    }
    private val header = FrameLayout(activity).apply {
        addView(titleSheet, wrap(Gravity.START))
        addView(switchSheet, wrap(Gravity.END))
    }
    private val sizeButton = words("Aa", t("Text size", "文字大小")) { popups.toggle(sizePanel, it) }
    private val speedButton = words("", t("Reading speed", "朗读速度")) { popups.toggle(speedPanel, it) }
    private val readIcon = ImageView(activity).apply { imageTintList = ColorStateList.valueOf(style.colors.primaryInk) }
    private val readSpinner = style.spinner().apply { indeterminateTintList = ColorStateList.valueOf(style.colors.primaryInk) }
    private val readText = style.text(16f, style.colors.primaryInk, bold = true).apply { setPadding(dp(10), 0, 0, 0) }
    private val readButton = style.row().apply {
        background = style.face(style.colors.accent, style.colors.primaryHover, 99)
        isClickable = true
        gravity = Gravity.CENTER
        minimumWidth = dp(148)
        setPadding(dp(22), 0, dp(26), 0)
        addView(FrameLayout(activity).apply { addView(readIcon); addView(readSpinner, LayoutParams(dp(24), dp(24), Gravity.CENTER)) }, LinearLayout.LayoutParams(dp(26), dp(26)))
        addView(readText)
        setOnClickListener { toggleReading() }
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(56)).apply { marginStart = dp(10); marginEnd = dp(10) }
    }
    private val before = style.key(R.drawable.window_back, t("Previous page", "上一页")) { turn(-1) }
    private val after = style.key(R.drawable.window_next, t("Next page", "下一页")) { turn(1) }
    private val controls = FrameLayout(activity).apply {
        background = style.sheet(32)
        isClickable = true
        setPadding(dp(14), dp(8), dp(14), dp(8))
        addView(sizeButton, wrap(Gravity.START or Gravity.CENTER_VERTICAL))
        addView(style.row().apply { addView(before); addView(readButton); addView(after) }, wrap(Gravity.CENTER))
        addView(speedButton, wrap(Gravity.END or Gravity.CENTER_VERTICAL))
    }
    private val popups = WindowPopups(activity, style, above = true, closes = false) { synced() }
    private val sizePanel = popups.add(style.row())
    private val speedPanel = popups.add(style.row())
    private val spinner = style.spinner()
    private val failure = style.text(17f).apply {
        background = style.sheet(28)
        style.icon(this, R.drawable.window_alert, style.colors.danger, 24)
        setPadding(dp(22), dp(16), dp(26), dp(16))
        maxLines = 3
        visibility = GONE
    }
    private val note = style.text(16f).apply {
        background = style.sheet(24)
        elevation = dp(6).toFloat()
        setPadding(dp(22), dp(12), dp(22), dp(12))
        maxLines = 3
        visibility = GONE
    }

    init {
        val edge = dp(WindowStyle.EDGE)
        visibility = GONE
        isClickable = true
        addView(sheets)
        addView(spinner)
        addView(failure, wrap(Gravity.CENTER))
        addView(header, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP).apply { setMargins(edge, edge, edge, 0) })
        addView(controls, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = edge })
        addView(note, wrap(Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { setMargins(edge, 0, edge, edge + dp(84)) })
        addView(popups)
        popups.room = { Rect(controls.left, header.bottom + dp(8), controls.right, controls.top - dp(10)) }
    }

    /** Words in place of an icon, with a panel of their own. */
    private fun words(text: String, name: String, action: (View) -> Unit) = style.text(16f, bold = true).apply {
        this.text = text
        gravity = Gravity.CENTER
        minWidth = dp(WindowStyle.KEY)
        height = dp(WindowStyle.KEY)
        setPadding(dp(12), 0, dp(12), 0)
        background = style.face(Color.TRANSPARENT, style.colors.hover, 99)
        style.label(this, name)
        setOnClickListener { action(it) }
    }

    override fun onMeasure(width: Int, height: Int) {
        val wide = MeasureSpec.getSize(width)
        narrow = wide < dp(880)
        style.narrow(switch, t("Immersive mode", "沉浸模式"), narrow)
        title.maxWidth = wide - dp(if (narrow) 160 else 312)
        controls.layoutParams.width = minOf(wide - 2 * dp(WindowStyle.EDGE), dp(640))
        super.onMeasure(width, height)
    }

    // ---- The book ------------------------------------------------------------------------------

    val isOpen get() = book != null

    fun open(from: WindowBook) {
        close()
        book = from
        resuming = from.reading && from.speech != null
        title.text = from.name.substringBeforeLast('.')
        failure.visibility = GONE
        note.visibility = GONE
        sheets.look(from)
        voice = WindowVoice(activity) { quiet() }.also { reading = WindowReading(pages, it, SystemClock::elapsedRealtime) }
        choices(sizePanel, from.sizes.indices.map { index -> style.text(13f + index * 1.8f, bold = true).apply { text = "A" } }, { from.sizes.lastIndex - book!!.size }) { resize(from.sizes.lastIndex - it) }
        choices(speedPanel, from.speech?.speeds.orEmpty().map { speed -> style.text(15f, bold = true).apply { text = spoken(speed) } }, { book!!.speech!!.speed }, ::accelerate)
        speedButton.visibility = if (from.speech == null) GONE else VISIBLE
        visibility = VISIBLE
        fit()
        lay()
        wakeBars()
    }

    /** As it stands now, for the immersive app. */
    fun book(): WindowBook? = book?.let { open ->
        val now = reading
        if (resuming) open.copy(reading = true) else open.copy(reading = now?.on == true, readingAt = now?.at.orEmpty())
    }

    fun close() {
        if (book == null) return
        resuming = false
        reading?.stop()
        reading = null
        voice?.close()
        voice = null
        bridge.close(session)
        session = 0
        book = null
        places = emptyList()
        pictures.clear()
        wanted.clear()
        sheets.clear()
        popups.close()
        copy?.delete()
        copy = null
        main.removeCallbacksAndMessages(null)
        visibility = GONE
    }

    /** With the window; not to be used again. */
    fun release() {
        close()
        bridge.close()
    }

    private fun lay() {
        val open = book ?: return
        places = emptyList()
        wanted.clear()
        session = ++sessions
        bridge.open(session, open.uri, open.style())
        synced()
    }

    /** On the thread that draws the pages: more of the book is laid out, or nothing could be. */
    private fun laid(id: Int, json: String) {
        val told = JSONObject(json)
        val at = told.optJSONArray("at")?.let { rows -> (0 until rows.length()).map(rows::getString) }.orEmpty()
        main.post {
            val open = book ?: return@post
            if (id != session) return@post
            if (told.optString("state") != "ready" || at.isEmpty()) {
                if (count == 0) fail(told.optString("error")) // else the part on show stays readable
                return@post
            }
            val known = open.known(told.optString("variant"), told.optString("language")) { words(BookPlace.find(at, open.at), at.size) }
            book = known
            if (known.font != open.font) return@post lay() // in the font for its language
            val fresh = count == 0
            places = at
            partial = told.optBoolean("partial")
            told.optString("title").takeIf { it.isNotBlank() }?.let { title.text = it }
            pictures.clear()
            wanted.clear()
            page = spread(BookPlace.find(places, open.at))
            if (reading?.on == true) reading?.renumbered()
            show()
            if (fresh) wakeBars()
            if (resuming) { resuming = false; read(open.readingAt) }
        }
    }

    /** Some of the text around the place. */
    private fun words(from: Int, pages: Int) = (from until minOf(from + 3, pages)).joinToString("") { page ->
        val blocks = JSONObject(bridge.text(session, page).orEmpty().ifEmpty { "{}" }).optJSONArray("blocks") ?: JSONArray()
        (0 until blocks.length()).joinToString("") { blocks.getJSONObject(it).optString("text") }
    }

    private fun fail(code: String) {
        resuming = false
        reading?.stop()
        failure.text = when (code) {
            "BOOK_PROTECTED" -> t("DRM-protected books are not supported", "暂不支持带 DRM 保护的书")
            "BOOK_CACHE_FULL" -> t("Not enough storage", "存储空间不足")
            "BOOK_LOGIN" -> t("Sign in again in immersive mode", "请在沉浸模式中重新登录")
            else -> t("Book could not be opened", "无法打开这本书")
        }
        failure.visibility = VISIBLE
        popups.close()
        synced()
    }

    /** On the same thread; the app's other process has the accounts and the network. */
    private fun fetch(uri: String, cancellation: CloudCancellation): File {
        copy?.takeIf { it.isFile }?.let { return it }
        cancellation.attachAction { Thread({ remote.stopBook() }, "WindowBookStop").start() }
        val answer = try { remote.book(uri) } finally { cancellation.detachAction() }
        val file = File(answer.optString("path").ifEmpty {
            error(when (answer.optString("error")) { "login" -> "BOOK_LOGIN"; "full" -> "BOOK_CACHE_FULL"; else -> "BOOK_UNAVAILABLE" })
        })
        if (cancellation.cancelled) { file.delete(); error("BOOK_UNAVAILABLE") }
        copy = file
        return file
    }

    // ---- Its pages -----------------------------------------------------------------------------

    private fun spread(index: Int) = if (leaves == 1) index else index + index % 2
    private fun opened() = if (leaves == 1) listOf(page) else listOf(page - 1, page)
    private fun first() = opened().first().coerceIn(0, maxOf(0, count - 1))
    private fun turnable(direction: Int) = count > 0 && (page + direction * leaves) in 0..spread(count - 1)

    fun turn(direction: Int) {
        if (count == 0) return
        if (!turnable(direction)) {
            if (direction > 0) tell(if (partial) WindowReading.Stop.PARTIAL else WindowReading.Stop.END)
            return
        }
        go(page + direction * leaves)
        reading?.follow()
    }
    private fun go(index: Int) {
        page = spread(index.coerceIn(0, count - 1))
        book = book?.copy(at = places[first()])
        show()
    }

    /** Two pages side by side where they have room, as they lie in the immersive app. */
    private fun fit() {
        val open = book ?: return
        val fitting = if (!open.single && width >= height * SPREAD) 2 else 1
        if (fitting == leaves) return
        leaves = fitting
        if (count == 0) return
        page = spread(BookPlace.find(places, open.at))
        reading?.mark?.let { (at, _) -> if (at !in opened()) page = spread(at) }
        show()
    }

    /** The open pages on screen as soon as they are drawn, and the ones next to them ahead of time. */
    private fun show() {
        val near = opened() + (1..leaves).map { page + it } + (1..leaves).map { page - leaves + 1 - it }
        pictures.keys.retainAll(near.toSet())
        for (index in near) draw(index)
        if (opened().all { it !in 0 until count || it in pictures }) sheets.show(opened(), opened().map(pictures::get))
        synced()
    }
    private fun draw(index: Int) {
        val edge = sheets.edge
        if (index !in 0 until count || edge == 0 || index in pictures || !wanted.add(index)) return
        val from = session
        bridge.draw(from, index, edge) { made -> main.post {
            if (from != session || edge != sheets.edge || !wanted.remove(index)) return@post
            pictures[index] = made
            if (index in opened()) show()
        } }
    }
    /** The window has another size: the pages are drawn anew, the old pictures stay until then. */
    private fun redraw() {
        fit()
        pictures.clear()
        wanted.clear()
        if (count > 0) show()
    }

    /** What lies open. */
    private inner class Sheets : View(activity) {
        private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        private val mark = Paint(Paint.ANTI_ALIAS_FLAG)
        private var paper = Color.WHITE
        private var numbers = emptyList<Int>()
        private var drawn = emptyList<Bitmap?>()
        private var pressed = 0f
        private val area = RectF()
        /** Of one page, in pixels. */
        val edge get() = minOf(height, (width / leaves) * BookPages.HEIGHT / BookPages.WIDTH)

        init { setOnClickListener { press(pressed / width) } }

        fun look(book: WindowBook) {
            val plain = runCatching { Color.parseColor(JSONObject(book.look).getString("paper")) }.getOrDefault(Color.WHITE)
            fun part(shift: Int) = ((plain ushr shift and 255) * (book.light ushr shift and 255) + 127) / 255 shl shift
            paper = Color.BLACK or part(16) or part(8) or part(0)
            paint.colorFilter = if (book.light == Color.WHITE) null else PorterDuffColorFilter(book.light, PorterDuff.Mode.MULTIPLY)
            mark.color = WindowColors.faded(if (WindowColors.luminance(paper) > .179) 0xFFB26A00.toInt() else 0xFFFFC266.toInt(), 0x26)
        }
        fun show(pages: List<Int>, made: List<Bitmap?>) { numbers = pages; drawn = made; invalidate() }
        fun clear() = show(emptyList(), emptyList())

        override fun onSizeChanged(width: Int, height: Int, oldWidth: Int, oldHeight: Int) { if (book != null) post { redraw() } }
        override fun onTouchEvent(event: MotionEvent): Boolean {
            if (event.actionMasked == MotionEvent.ACTION_DOWN) pressed = event.x
            return super.onTouchEvent(event)
        }

        override fun onDraw(canvas: Canvas) {
            canvas.drawColor(paper)
            if (drawn.isEmpty()) return
            val high = minOf(height, (width / drawn.size) * BookPages.HEIGHT / BookPages.WIDTH)
            val wide = high * BookPages.WIDTH / BookPages.HEIGHT
            val left = (width - wide * drawn.size) / 2
            val top = (height - high) / 2
            val spoken = reading?.mark
            for ((side, picture) in drawn.withIndex()) {
                area.set((left + side * wide).toFloat(), top.toFloat(), (left + (side + 1) * wide).toFloat(), (top + high).toFloat())
                if (picture != null) canvas.drawBitmap(picture, null, area, paint)
                val (page, at) = spoken ?: continue
                if (page != numbers[side]) continue
                val scale = high / BookPages.HEIGHT.toFloat()
                val room = MARK * scale
                area.set(area.left + at[0] * scale - room, area.top + at[1] * scale - room / 2, area.left + at[2] * scale + room, area.top + at[3] * scale + room / 2)
                canvas.drawRoundRect(area, room, room, mark)
            }
            if (drawn.size == 2) canvas.drawRect(width / 2f - .5f, top.toFloat(), width / 2f + .5f, (top + high).toFloat(), mark)
        }
    }

    // ---- Its controls --------------------------------------------------------------------------

    /** [place] is 0 at the left edge, 1 at the right one. */
    private fun press(place: Float) {
        when {
            popups.current != null -> popups.close()
            count == 0 || place in SIDE..1 - SIDE -> if (barsShown && count > 0) showBars(false) else wakeBars()
            else -> turn(if (place < .5f) -1 else 1)
        }
    }

    fun back(): Boolean {
        if (popups.current == null) return false
        popups.close()
        return true
    }

    fun key(event: KeyEvent): Boolean {
        val action: () -> Unit = when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_PAGE_UP -> ({ turn(-1) })
            KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_PAGE_DOWN, KeyEvent.KEYCODE_SPACE -> ({ turn(1) })
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> ::toggleReading
            KeyEvent.KEYCODE_MEDIA_PLAY -> ({ if (reading?.on != true) toggleReading() })
            KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.KEYCODE_MEDIA_STOP -> ::quiet
            else -> return false
        }
        if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) action()
        return true
    }

    private val hideBars = Runnable { if (overBars || popups.current != null || count == 0) wakeBars() else showBars(false) }
    private fun wakeBars() {
        showBars(true)
        main.removeCallbacks(hideBars)
        main.postDelayed(hideBars, BARS_MS)
    }
    private fun showBars(show: Boolean) {
        if (barsShown == show) return
        barsShown = show
        for (bar in listOf(header, controls)) {
            bar.animate().cancel()
            if (show) bar.visibility = VISIBLE
            bar.animate().alpha(if (show) 1f else 0f).setDuration(FADE_MS).withEndAction { if (!barsShown) bar.visibility = INVISIBLE; host.bookChanged() }
        }
    }
    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        noticeRay(event)
        return super.dispatchGenericMotionEvent(event)
    }
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        noticeRay(event)
        return super.dispatchTouchEvent(event)
    }
    /** On the bars a ray holds them; on the page it leaves them alone, or reading would never be free of them. */
    private fun noticeRay(event: MotionEvent) {
        val over = barsShown && listOf(titleSheet, switchSheet, controls).any { bar ->
            val at = IntArray(2).also(bar::getLocationInWindow)
            val mine = IntArray(2).also(::getLocationInWindow)
            event.x + mine[0] >= at[0] && event.x + mine[0] < at[0] + bar.width && event.y + mine[1] >= at[1] && event.y + mine[1] < at[1] + bar.height
        }
        overBars = over && event.actionMasked != MotionEvent.ACTION_HOVER_EXIT && event.actionMasked != MotionEvent.ACTION_UP
        if (over) wakeBars()
    }

    /** The keys and marks as things are now. */
    private fun synced() {
        val open = book ?: return
        val now = reading
        val on = resuming || now?.on == true
        val loading = on && now?.sounding != true
        readIcon.setImageResource(if (on) R.drawable.window_stop else R.drawable.window_voice)
        readIcon.visibility = if (loading) INVISIBLE else VISIBLE
        readSpinner.visibility = if (loading) VISIBLE else GONE
        readText.text = if (loading) t("Preparing…", "正在准备…") else if (on) t("Stop", "停止") else t("Read aloud", "朗读")
        style.label(readButton, if (on) t("Stop reading aloud", "停止朗读") else t("Read aloud", "朗读"))
        speedButton.text = open.speech?.let { spoken(it.speeds[it.speed]) }.orEmpty()
        style.opened(sizeButton, popups.current === sizePanel, Color.TRANSPARENT)
        style.opened(speedButton, popups.current === speedPanel, Color.TRANSPARENT)
        before.visibility = if (turnable(-1)) VISIBLE else INVISIBLE
        after.visibility = if (turnable(1) || partial) VISIBLE else INVISIBLE
        controls.visibility = if (failure.visibility == VISIBLE) GONE else if (barsShown) VISIBLE else INVISIBLE
        spinner.visibility = if (count == 0 && failure.visibility != VISIBLE) VISIBLE else GONE
        if (on) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        sheets.invalidate()
        host.bookChanged()
    }

    private fun spoken(speed: Double) = "$speed×"

    /** A row of round choices, [chosen] is the one that applies now. */
    private fun choices(panel: LinearLayout, faces: List<TextView>, chosen: () -> Int, choose: (Int) -> Unit) {
        panel.removeAllViews()
        fun light() = faces.forEachIndexed { index, view ->
            view.isSelected = index == chosen()
            view.background = style.face(if (view.isSelected) style.colors.selected else Color.TRANSPARENT, style.colors.hover, 99)
        }
        for ((index, view) in faces.withIndex()) {
            view.gravity = Gravity.CENTER
            view.contentDescription = "${index + 1} / ${faces.size}".takeIf { view.text == "A" } ?: view.text
            view.setOnClickListener { choose(index); light() }
            panel.addView(view, LinearLayout.LayoutParams(dp(if (view.text == "A") 46 else 62), dp(WindowStyle.KEY)))
        }
        if (faces.isNotEmpty()) light()
    }

    private fun resize(size: Int) {
        val open = book ?: return
        if (size == open.size) return
        book = open.copy(size = size)
        failure.visibility = GONE
        lay()
    }

    private fun accelerate(speed: Int) {
        val open = book ?: return
        val speech = open.speech?.takeIf { it.speed != speed } ?: return
        book = open.copy(speech = speech.copy(speed = speed))
        val at = reading?.at.orEmpty()
        if (reading?.on == true) read(at) else synced()
    }

    // ---- Reading aloud -------------------------------------------------------------------------

    private fun toggleReading() {
        if (resuming || reading?.on == true) quiet() else if (count > 0) read("")
    }

    /** Silent, and it stays so until someone asks again. */
    fun quiet() {
        if (!resuming && reading?.on != true) return
        resuming = false
        reading?.stop()
        synced()
    }

    private fun read(from: String) {
        val speech = book?.speech
        if (speech == null || voice?.choose(speech.voice, speech.language, speech.speeds[speech.speed]) != true) {
            note(t("Read aloud is not available for this book", "这本书暂不支持朗读"))
            return synced()
        }
        reading?.start(from)
        main.removeCallbacks(ticking)
        main.post(ticking)
    }
    private val ticking = object : Runnable {
        override fun run() {
            val now = reading ?: return
            now.tick()
            if (now.on) main.postDelayed(this, TICK_MS)
        }
    }

    private val pages = object : WindowReading.Book {
        override val count get() = this@WindowReader.count
        override val partial get() = this@WindowReader.partial
        override fun text(page: Int) = bridge.text(session, page).orEmpty()
        override fun key(page: Int) = "window:$session:$count:$page"
        override fun page(at: String) = BookPlace.find(places, at)
        override fun first() = this@WindowReader.first()
        override fun shown(page: Int) = page in opened()
        override fun open(page: Int) = go(page)
        override fun heard(stopped: WindowReading.Stop?) {
            if (stopped != null) tell(stopped)
            synced()
        }
    }

    private fun tell(why: WindowReading.Stop) = note(when (why) {
        WindowReading.Stop.END -> t("The end of the book", "已到书末")
        WindowReading.Stop.PARTIAL -> t("Laying out the rest of the book…", "正在排版后续章节…")
        WindowReading.Stop.FAILED -> t("Read aloud could not start", "朗读未能开始")
        WindowReading.Stop.MISSING -> t("Download the narration model in immersive mode first", "请先在沉浸模式中下载朗读模型")
    })

    private val hideNote = Runnable { note.visibility = GONE; host.bookChanged() }
    private fun note(text: String) {
        note.text = text
        note.visibility = VISIBLE
        main.removeCallbacks(hideNote)
        main.postDelayed(hideNote, NOTE_MS)
        host.bookChanged()
    }

    /** For the tests, see QuestPanelActivity.report. */
    fun report(): JSONObject? = book?.let { open ->
        fun centre(view: View): JSONArray = Rect().let { area -> if (view.isShown && view.getGlobalVisibleRect(area)) JSONArray(listOf(area.centerX(), area.centerY())) else JSONArray() }
        fun row(panel: LinearLayout) = JSONArray((0 until panel.childCount).map { centre(panel.getChildAt(it)) })
        JSONObject().put("name", open.name).put("at", open.at).put("page", page).put("pages", count).put("leaves", leaves).put("partial", partial)
            .put("size", open.size).put("speed", open.speech?.speed).put("bars", barsShown).put("drawn", opened().all { it !in 0 until count || pictures[it] != null }).put("reading", reading?.on == true || resuming).put("sounding", reading?.sounding == true)
            .put("reading_at", reading?.at.orEmpty()).put("reading_page", reading?.mark?.first ?: -1)
            .put("message", if (failure.isShown) failure.text else if (note.isShown) note.text else "").put("loading", spinner.isShown)
            .put("read_button", centre(readButton)).put("before", centre(before)).put("after", centre(after))
            .put("size_button", centre(sizeButton)).put("sizes", row(sizePanel)).put("speed_button", centre(speedButton)).put("speeds", row(speedPanel))
    }

    private companion object {
        const val SPREAD = 1.3 // so much wider than high for two pages
        const val SIDE = .3f // of the window turns the pages
        const val MARK = 14f // around the words read aloud, in the page's own measure
        const val BARS_MS = 5000L
        const val FADE_MS = 180L
        const val NOTE_MS = 4000L
        const val TICK_MS = 100L
    }
}
