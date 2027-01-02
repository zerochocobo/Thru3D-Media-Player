package org.vrpassthroughplayer.plugin

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Outline
import android.graphics.PointF
import android.graphics.Rect
import android.graphics.drawable.StateListDrawable
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.text.SpannableString
import android.text.Spanned
import android.text.TextUtils
import android.text.style.ForegroundColorSpan
import android.util.Log
import android.util.LruCache
import android.util.Size
import android.view.Gravity
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.WindowManager
import android.widget.AbsListView
import android.widget.BaseAdapter
import android.widget.FrameLayout
import android.widget.GridView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.roundToInt

/** Thru3D as a Quest system window: a plain Android screen with the video list, a small player and the book brought along.
 *  No engine and no scene run here. */
class QuestPanelActivity : Activity() {
    private val loader = Executors.newFixedThreadPool(3) { Thread(it, "WindowLoader").apply { priority = Thread.MIN_PRIORITY } }
    private val thumbnails = object : LruCache<Any, Bitmap>(48 shl 20) { override fun sizeOf(key: Any, value: Bitmap) = value.byteCount }
    private val network = Executors.newCachedThreadPool { Thread(it, "WindowNetwork") } // a slow server holds up nothing else
    private val remote by lazy { WindowRemote(applicationContext) }
    private var videos = listOf<WindowVideo>()
    private var books = listOf<WindowBookFile>()
    private var folders = listOf<WindowFolder>()
    private var shown = listOf<Entry>()
    /** A film, a book, or a folder of a network source ([place], see WindowListing). */
    private class Entry(val title: String, val video: WindowVideo?, val place: JSONObject? = null, val cover: JSONObject? = null, val book: WindowBookFile? = null) {
        val key: Any get() = video?.takeIf { !it.remote }?.uri ?: book?.uri ?: cover?.toString() ?: title
    }
    private class Level(val title: String, val place: JSONObject) {
        var entries = listOf<Entry>()
        var next: JSONObject? = null
        var loading = false
        var error = ""
        var top = 0
    }
    private val trail = ArrayList<Level>() // the folders open in a network source; empty for the headset's own videos
    private var folder: String? = null // null: everything; else a path, FILMS or BOOKS
    private var asked = false
    private var leaving = false

    private lateinit var style: WindowStyle
    private lateinit var library: View
    private lateinit var rail: WindowRail
    private lateinit var title: TextView
    private lateinit var up: View
    private lateinit var busy: View
    private lateinit var folderField: TextView
    private lateinit var bookField: TextView
    private lateinit var folderRows: LinearLayout
    private lateinit var folderPanel: View
    private lateinit var libraryPopups: WindowPopups
    private lateinit var grid: GridView
    private lateinit var notice: View
    private lateinit var noticeIcon: ImageView
    private lateinit var noticeText: TextView
    private lateinit var noticeAction: TextView

    private lateinit var reader: WindowReader
    private lateinit var tips: WindowTips
    private var arrivingBook: WindowBook? = null
    private var lastBook: WindowBook? = null // the one closed here, to go on with it
    private val read = LinkedHashMap<String, WindowBook>() // the books closed here, by their address

    private lateinit var root: FrameLayout
    private lateinit var stage: View
    private lateinit var header: View
    private lateinit var controls: View
    private lateinit var filmTitle: TextView
    private lateinit var frame: PictureFrame
    private lateinit var picture: View
    private lateinit var failure: TextView
    private lateinit var titleSheet: View
    private lateinit var switchSheet: View
    private lateinit var popups: WindowPopups
    private lateinit var playButton: WindowStyle.Key
    private lateinit var seek: SeekBar
    private lateinit var elapsed: TextView
    private lateinit var total: TextView
    private lateinit var modeButton: WindowStyle.Key
    private lateinit var modePanel: LinearLayout // as WindowLayout
    private lateinit var depthButton: WindowStyle.Named
    private lateinit var captions: WindowCaptionView
    private lateinit var subtitleButton: WindowStyle.Key
    private lateinit var subtitleRows: LinearLayout
    private lateinit var subtitleList: View
    private lateinit var opening: View
    private lateinit var strengthButton: TextView
    private lateinit var strengthValue: TextView
    private lateinit var strengthPanel: View
    private lateinit var strengthBar: SeekBar
    private lateinit var eyeButtons: List<TextView>

    private var video: WindowVideo? = null
    private var player: WindowPlayer? = null
    private var status = JSONObject()
    private var layout = WindowLayout.FLAT
    private var layoutChosen = false
    private var converting = false // 2D to 3D
    private var unconverted = WindowLayout.FLAT // what the film returns to without it
    private var convertChosen = false // here, by the user: the immersive app then does the same
    private var depth: WindowDepth? = null
    private var pictureSurface: Surface? = null
    private var wantsPlay = false
    private var visible = false
    private var dragging = false
    private var target = -1.0 // seconds asked for by the timeline until playback reports from there
    private var targetUntil = 0L
    private var arriving: WindowFilm? = null // from the immersive app, until this window is visible
    private var last: WindowFilm? = null // the film shown last, for the way back
    private var half: Boolean? = null
    private var handedOver: WindowFilm? = null // the film as the immersive app sent it, for its two views
    private var joined: Boolean? = null // see WindowStereo.shown
    private var sequential: Boolean? = null // its frames alternate between the eyes; null: not looked at yet
    private var remember = true
    private var strengthChosen: Float? = null // here, for this film
    private var eyesChosen: Int? = null // here, for the whole app
    private var lease = "" // the address of a network film's stream
    private var reopened = false // after its stream broke off, once
    private var reopenedAt = 0.0
    private val reports = Executors.newSingleThreadExecutor { Thread(it, "WindowReports") }
    private var progress: WindowProgress? = null
    private var files: WindowSubtitleFiles? = null
    private var queue: WindowQueue? = null // the films after this one
    private var listing = false // the next page of it
    private val passed = LinkedHashMap<String, WindowFilm.Passed>() // where the films closed here stopped
    private var barsShown = true
    /** The last press found a PICO OS 6 picture without bars. Eyes do not hover, so a pinch is what brings them; it only does that. */
    private var pressedBare = false
    private class Ray(val at: PointF) { var onBar = false }
    private val rays = HashMap<Int, Ray>() // over this window, by device: each hand has its own
    private val hideBars = Runnable { if (barsNeeded()) wakeBars() else showBars(false) }
    private var subtitles = listOf<WindowSubtitle>()
    private var subtitle = 0 // the track shown, 0 for none
    private var subtitleCarried: WindowSubtitleChoice? = null // from the immersive app, until its track is found
    private var subtitleChosen = false // here, by the user: the immersive app then shows the same
    private var subtitleAccess = false // subtitle files beside the videos were readable
    private var held = false
    private val arrival = WindowArrival()
    private var interrupted = false // it played when the system hid the window that had just opened
    private val callBack: Runnable = Runnable {
        val now = SystemClock.elapsedRealtime()
        if (visible || leaving || isFinishing || isDestroyed || !getSystemService(PowerManager::class.java).isInteractive || immersiveInFront() || !arrival.callBack(now)) return@Runnable
        // A warning, so that it is in the diagnostic log: that has only those of this process.
        Log.w(TAG, "the system hid the window that just opened, calling it back held=$held")
        startActivity(Intent(this, QuestPanelActivity::class.java).setAction(Intent.ACTION_MAIN).putExtra(AGAIN, true)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        waitForReturn()
    }
    private val prefs by lazy { getSharedPreferences("window", Context.MODE_PRIVATE) }

    private val audio by lazy { getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    private val focus by lazy {
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
            .setOnAudioFocusChangeListener { change -> if (change < 0 && change != AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK) setPlaying(false) }
            .build()
    }
    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) { setPlaying(false); reader.quiet() }
    }
    /** The immersive app was opened without this window's button. One of them shows the film, not both. */
    private val taken = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (leaving) return // its button left the film already
            val film = if (video != null) showing()?.copy(playing = false) else last
            val left = WindowLeft(film?.let(::withPassed), book()?.copy(reading = false)?.back(), readBefore())
            leaving = true
            closeVideo()
            finish() // see openImmersive
            setResult(RESULT_OK, if (left.empty) null else left.json(), null)
        }
    }

    private fun t(english: String, simplified: String) = UiLanguage.tr(this, english, simplified)
    private fun dp(value: Int) = style.dp(value)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (state == null) receive(intent)
        root = FrameLayout(this).apply {
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> post { report() } }
        }
        build()
        setContentView(root)
        // From Android 16 (Space Pro) the system no longer calls onBackPressed: Back would close the window at once.
        if (Build.VERSION.SDK_INT >= 36) onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT) { @Suppress("DEPRECATION") onBackPressed() }
        listen(screenOff, Intent.ACTION_SCREEN_OFF)
        listen(taken, CLOSE)
        Log.i(TAG, "window ready task=$taskId stereo=${WindowStereo.supported}")
    }

    /** All pages, in the colours the immersive app has now. */
    private fun build() {
        if (::reader.isInitialized) reader.release()
        style = WindowStyle(this, colors())
        window.statusBarColor = style.colors.panel
        window.navigationBarColor = style.colors.panel
        library = buildLibrary()
        stage = buildPlayer().apply { visibility = View.GONE }
        reader = WindowReader(this, style, remote, object : WindowReader.Host {
            override fun closeBook() = this@QuestPanelActivity.closeBook()
            override fun openImmersive() = this@QuestPanelActivity.openImmersive()
            override fun bookChanged() = report()
        }).apply { switch.tag = SWITCH }
        if (::tips.isInitialized) tips.hide()
        tips = WindowTips(root, style) { report() }
        root.removeAllViews()
        root.background = style.sheet(0)
        root.addView(library)
        root.addView(reader)
        if (WindowSpace.ready) stage.background = null else root.addView(stage) // else it comes with the picture, over it
    }
    private fun colors() = WindowColors.parse(prefs.getString(RULE, null)) ?: WindowColors.PEARL


    private fun listen(receiver: BroadcastReceiver, action: String) {
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(receiver, IntentFilter(action), RECEIVER_NOT_EXPORTED)
        else registerReceiver(receiver, IntentFilter(action))
    }

    private fun waitForReturn() { root.removeCallbacks(callBack); root.postDelayed(callBack, WindowArrival.WAIT_MS) }
    private fun immersiveInFront() = getSystemService(ActivityManager::class.java).runningAppProcesses.orEmpty()
        .any { it.processName == packageName && it.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(AGAIN, false)) { // its own call: the film it was given is still here
            val waiting = held
            held = false
            if (visible && waiting) begin()
            return
        }
        setIntent(intent)
        val held = held
        receive(intent)
        // The film or book on screen keeps its colours, unless another one takes its place now.
        if (colors() != style.colors && (video == null && !reader.isOpen || arriving != null || arrivingBook != null)) {
            closeVideo()
            closeBook()
            build()
            showLibrary(keepPlace = true)
        }
        if (visible && !this.held) { if (held) begin() else openArriving() }
    }

    private fun receive(intent: Intent) {
        // Reopened from the recent apps: that film was handed over long ago.
        held = false
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        held = intent.getBooleanExtra(HOLD, false)
        if (held) { arrival.opened(SystemClock.elapsedRealtime()); interrupted = false }
        val sent = intent.getStringExtra(FILM)
        // The settings stay here; which book was read does not.
        if (sent != null && WindowSubtitleRule.parse(sent) != null) prefs.edit().putString(RULE, JSONObject(sent).apply { remove("book") }.toString()).apply().also { eyesChosen = null }
        arriving = WindowFilm.parse(sent)
        arrivingBook = WindowBook.parse(sent)
    }

    private fun openArriving() {
        arrivingBook?.let { arrivingBook = null; openBook(it) }
        val film = arriving ?: return
        arriving = null
        remember = film.remember
        val item = WindowVideo.of(film.uri, film.name, film.durationMs) ?: return
        queue = null
        openVideo(item, film)
        loader.execute {
            val left = WindowQueue.read(filesDir) ?: return@execute
            runOnUiThread { if (queue == null && video === item) queue = left }
        }
    }

    override fun onStart() {
        super.onStart()
        visible = true
        if (!held) begin()
    }

    private fun begin() {
        openArriving()
        // Back from the system's settings with the access: the files beside this film can be read now.
        if (player != null && video?.remote == false && !subtitleAccess && allFiles()) { subtitleAccess = true; player?.findSubtitles() }
        refresh()
    }

    override fun onResume() {
        super.onResume()
        if (interrupted) { interrupted = false; setPlaying(true) }
    }

    override fun onPause() {
        note()
        super.onPause()
    }

    // Another window beside this one takes the input focus, not the picture: only onStop pauses.
    override fun onStop() {
        visible = false
        if (!leaving && !isFinishing && arrival.early(SystemClock.elapsedRealtime())) { interrupted = interrupted || wantsPlay; waitForReturn() }
        setPlaying(false)
        reader.quiet()
        note()
        super.onStop()
    }

    /** This window can be closed without its button: the immersive app then only learns where the film and the book stopped. */
    private fun note() {
        if (leaving) return
        leave((if (video != null) showing() else last)?.copy(playing = false, open = false)?.takeIf { remember }, book()?.copy(open = false)?.takeIf { it.remember })
    }

    override fun onDestroy() {
        unregisterReceiver(screenOff)
        unregisterReceiver(taken)
        closeVideo()
        reader.release()
        root.removeCallbacks(callBack)
        loader.shutdownNow()
        reports.execute { remote.close() }
        reports.shutdown()
        network.shutdown()
        File(filesDir, REPORT).delete()
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (popups.current != null) popups.close() else if (libraryPopups.current != null) libraryPopups.close() else if (video != null) closeVideo() else if (reader.isOpen) { if (!reader.back()) closeBook() } else if (trail.size > 1) goUp() else if (trail.isNotEmpty() || folder != null) select(null) else super.onBackPressed()
    }

    override fun dispatchKeyEvent(event: KeyEvent) = filmKey(event) || reader.isOpen && reader.key(event) || super.dispatchKeyEvent(event)

    private fun filmKey(event: KeyEvent): Boolean {
        if (video == null) return false
        wakeBars()
        val action: () -> Unit = when (event.keyCode) {
            KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> ({ setPlaying(!wantsPlay) })
            KeyEvent.KEYCODE_MEDIA_PLAY -> ({ setPlaying(true) })
            KeyEvent.KEYCODE_MEDIA_PAUSE -> ({ setPlaying(false) })
            KeyEvent.KEYCODE_DPAD_LEFT -> ({ step(-10.0) })
            KeyEvent.KEYCODE_DPAD_RIGHT -> ({ step(10.0) })
            else -> return false
        }
        if (event.action == KeyEvent.ACTION_DOWN && (event.repeatCount == 0 || event.keyCode in setOf(KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT))) action()
        return true
    }

    /** Back to the immersive app. Home keeps this window until the VR activity covers it. */
    private fun openImmersive() {
        if (leaving) return
        leaving = true
        leave(if (video != null) showing() else last, book())
        reader.quiet()
        try {
            if (!PicoWindow.back(this)) startActivity(Intent(Intent.ACTION_MAIN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .setClassName(packageName, "com.godot.game.GodotAppLauncher").addCategory("com.oculus.intent.category.VR"))
            closeVideo()
            // The headset removes this window's task by itself, and with it every service of the app that is declared
            // stopWithTask: none that the immersive app starts may be. The manifest keeps the window out of the recent apps.
            finish()
        } catch (error: RuntimeException) {
            leaving = false
            Log.e(TAG, "Could not open the immersive app", error)
        }
    }

    private fun leave(film: WindowFilm?, book: WindowBook?) {
        val left = WindowLeft(film?.let(::withPassed), book?.back(), readBefore(), eyesChosen)
        if (left.empty) return
        runCatching { left.leave(filesDir, SystemClock.elapsedRealtime()) }.onFailure { Log.w(TAG, "film or book not handed over", it) }
    }

    private fun withPassed(film: WindowFilm) = film.copy(passed = passed.values.filter { it.uri != film.uri })

    /** What is on screen, as the immersive app would name it. */
    private fun showing(): WindowFilm? {
        val item = video ?: return null
        val seconds = if (target >= 0) target else status.optDouble("position", 0.0)
        val duration = status.optDouble("duration", 0.0)
        // Nothing was read yet: it is still where it came from.
        val position = progress?.confirmedMs ?: if (target < 0 && duration <= 0) last?.takeIf { it.uri == item.address }?.positionMs ?: 0 else (seconds * 1000).toLong()
        val shown = subtitles.firstOrNull { it.id == subtitle }
        return WindowFilm(item.address, item.title, position, (duration * 1000).toLong(), wantsPlay,
            subtitle = if (!subtitleChosen) null else WindowSubtitleChoice(if (shown?.external == true) 0 else subtitle, shown?.source.orEmpty()),
            depth = if (convertChosen) converting else null, strength = strengthChosen)
    }

    // ---- Book ----------------------------------------------------------------------------------

    private fun openBook(book: WindowBook) {
        closeVideo()
        lastBook = null
        reader.open(book)
        library.visibility = View.INVISIBLE
        report()
    }
    private fun openListed(file: WindowBookFile) {
        val at = read[file.uri]?.at ?: WindowBook.place(filesDir, file.uri)
        openBook(WindowBook.listed(prefs.getString(RULE, null), file.uri, file.name, at) ?: return)
    }
    private fun closeBook() {
        val closed = book()?.copy(open = false, reading = false) ?: return
        lastBook = closed
        if (!reader.isOpen) return
        read.remove(closed.uri)
        read[closed.uri] = closed
        keepType(closed)
        reader.close()
        library.visibility = View.VISIBLE
        showLibrary(keepPlace = true)
        if (!asked && !readable()) library.post { if (visible && !isFinishing) refresh() }
    }
    private fun book() = reader.book() ?: lastBook
    /** Where the others stopped, the last one last; only those the history may know. */
    private fun readBefore() = JSONArray(read.values.filter { it.remember && it.uri != book()?.uri }.map { JSONObject().put("uri", it.uri).put("name", it.name).put("at", it.at) })
    /** The size and the speed chosen here are those of the books opened later, too; the immersive app takes them over as well. */
    private fun keepType(book: WindowBook) = changeRule { rule ->
        rule.optJSONObject("books")?.put("size", book.size)?.optJSONObject("speech")?.let { speech -> book.speech?.let { speech.put("speed", it.speed) } }
    }

    // ---- Library -------------------------------------------------------------------------------

    private fun buildLibrary(): View {
        rail = WindowRail(this, style, Source.entries.map { WindowRail.Source(t(it.short, it.shortSimplified), t(it.english, it.simplified), it.icon, it.solid) }) { index ->
            Source.entries[index].let { if (it == Source.LOCAL) select(null) else openSource(it) }
        }
        val switch = style.capsule(R.drawable.window_immersive, t("Immersive mode", "沉浸模式"), style.face(style.colors.tile, style.colors.hover, 24)) { openImmersive() }.apply { tag = SWITCH }
        up = style.key(R.drawable.window_back, t("Back", "返回"), 48) { goUp() }.apply { visibility = View.GONE; (layoutParams as LinearLayout.LayoutParams).apply { marginStart = dp(-12); marginEnd = dp(4) } }
        title = style.text(20f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.START }
        folderField = style.capsule(R.drawable.window_folder, t("All", "全部")) { listFolders() }.apply { style.icon(this, R.drawable.window_folder, end = R.drawable.window_chevron); style.tip(this, null); maxWidth = dp(280) }
        bookField = style.capsule(R.drawable.window_book, t("Continue reading", "继续阅读")) { lastBook?.let { openBook(it.copy(open = true)) } }.apply { visibility = View.GONE }
        val heading = style.row().apply {
            setPadding(dp(MARGIN), 0, dp(MARGIN), 0)
            addView(up)
            addView(title, LinearLayout.LayoutParams(0, dp(48), 1f).apply { marginEnd = dp(16) })
            addView(bookField, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(44)).apply { marginEnd = dp(10) })
            addView(folderField, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(44)))
        }
        grid = GridView(this).apply {
            columnWidth = dp(208)
            numColumns = GridView.AUTO_FIT
            stretchMode = GridView.STRETCH_COLUMN_WIDTH
            horizontalSpacing = dp(16)
            verticalSpacing = dp(16)
            selector = StateListDrawable()
            setPadding(dp(MARGIN), dp(8), dp(MARGIN), dp(MARGIN))
            clipToPadding = false
            scrollBarStyle = View.SCROLLBARS_OUTSIDE_OVERLAY
            scrollBarSize = dp(5)
            if (Build.VERSION.SDK_INT >= 29) { verticalScrollbarThumbDrawable = style.shape(style.colors.track, 3); verticalScrollbarTrackDrawable = null }
            adapter = videoAdapter
            setOnScrollListener(object : AbsListView.OnScrollListener {
                override fun onScrollStateChanged(view: AbsListView, state: Int) {}
                override fun onScroll(view: AbsListView, first: Int, visible: Int, total: Int) {
                    val level = trail.lastOrNull() ?: return
                    if (total > 0 && first + visible >= total - visible && level.next != null && !level.loading && level.error.isEmpty()) load(level)
                }
            })
        }
        noticeIcon = ImageView(this).apply {
            background = style.shape(style.colors.tile, 48)
            imageTintList = ColorStateList.valueOf(style.colors.muted)
            setPadding(dp(24), dp(24), dp(24), dp(24))
        }
        noticeText = style.text(18f).apply { gravity = Gravity.CENTER; maxLines = 3 }
        noticeAction = style.primary(t("Retry", "重试")) { trail.lastOrNull()?.let(::load) ?: if (folder == BOOKS) askAllFiles() else askAccess() }
        notice = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            visibility = View.GONE
            setPadding(dp(MARGIN), 0, dp(MARGIN), dp(40))
            addView(noticeIcon, LinearLayout.LayoutParams(dp(88), dp(88)))
            addView(noticeText, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(16) })
            addView(noticeAction, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(48)).apply { topMargin = dp(20) })
        }
        busy = style.spinner()
        val content = FrameLayout(this).apply { addView(grid); addView(notice); addView(busy) }
        folderRows = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val page = Page(this) { width, _ ->
            rail.narrow(width < dp(700))
            style.narrow(switch, t("Immersive mode", "沉浸模式"), width < dp(880))
        }
        libraryPopups = WindowPopups(this, style, above = false, closes = true) { style.opened(folderField, libraryPopups.current != null); report() }
        folderPanel = libraryPopups.add(ScrollView(this).apply { isVerticalScrollBarEnabled = false; addView(folderRows) })
        folderPanel.layoutParams.width = dp(320)
        libraryPopups.room = { Rect(dp(MARGIN), style.below(folderField, libraryPopups) + dp(8), libraryPopups.width - dp(MARGIN), libraryPopups.height - dp(WindowStyle.EDGE)) }
        return page.apply {
            addView(LinearLayout(this@QuestPanelActivity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(0, dp(WindowRail.TOP + WindowRail.TALL), 0, 0)
                addView(heading, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(52)))
                addView(content, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
            })
            addView(switch, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(48), Gravity.TOP or Gravity.END).apply { setMargins(0, dp(WindowRail.TOP + (WindowRail.REST - 48) / 2), dp(MARGIN), 0) })
            addView(rail, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = dp(WindowRail.TOP) })
            addView(libraryPopups)
        }
    }

    /** Fits its parts to the window's size before they are measured. */
    private class Page(context: Context, private val fit: (Int, Int) -> Unit) : FrameLayout(context) {
        override fun onMeasure(width: Int, height: Int) {
            fit(MeasureSpec.getSize(width), MeasureSpec.getSize(height))
            super.onMeasure(width, height)
        }
    }

    private fun listFolders() {
        folderRows.removeAllViews()
        fun add(name: String, count: String, path: String?) = folderRows.addView(style.choice(name, path == folder, count) { libraryPopups.close(); select(path) }.apply { if (path?.startsWith('/') == true) style.tip(this, path) })
        add(t("All", "全部"), "${local(null).size}", null)
        if (bookish()) for (kind in listOf(FILMS, BOOKS)) add(kindName(kind), if (kind == BOOKS && !allFiles()) "" else "${local(kind).size}", kind)
        for (item in folders) add(item.name, "${item.count}", item.path)
        libraryPopups.toggle(folderPanel, folderField)
        style.reveal(folderPanel, folderRows)
    }

    private val permission get() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_VIDEO else Manifest.permission.READ_EXTERNAL_STORAGE
    private fun readable() = manager || checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED ||
        (Build.VERSION.SDK_INT >= 34 && checkSelfPermission(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) == PackageManager.PERMISSION_GRANTED)

    private fun refresh() {
        if (!readable()) {
            showFiles(emptyList(), emptyList())
            // A film or book brought here needs no access, and neither do the network sources: ask once the local list is in front.
            if (!asked && player == null && !reader.isOpen && trail.isEmpty()) askAccess()
            return
        }
        loader.execute {
            val found = runCatching { WindowVideos.load(this) }.onFailure { Log.w(TAG, "video list failed", it) }.getOrNull() ?: return@execute
            val texts = if (!allFiles()) emptyList() else runCatching { WindowVideos.books(this) }.onFailure { Log.w(TAG, "book list failed", it) }.getOrDefault(emptyList())
            runOnUiThread { if (!isDestroyed) showFiles(found, texts) }
        }
    }

    /** The system stops showing its question after two refusals; the app's settings page still grants it. */
    private fun askAccess() {
        if (asked && !shouldShowRequestPermissionRationale(permission)) {
            runCatching { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))) }
            return
        }
        asked = true
        requestPermissions(arrayOf(permission), 1)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        refresh()
    }

    private fun showFiles(films: List<WindowVideo>, texts: List<WindowBookFile>) {
        videos = films
        books = texts
        folders = WindowVideos.folders(films.map { it.folder } + texts.map { it.folder })
        if (folder?.startsWith('/') == true && folders.none { it.path == folder }) folder = null
        if (trail.isEmpty()) showLibrary(keepPlace = true)
    }

    /** The headset's own files, newest first: everything, one kind, or those of one folder. */
    private fun local(from: String?): List<Entry> {
        val films = if (from == BOOKS) emptyList() else videos.filter { from == null || from == FILMS || it.folder == from }.map { it.modified to Entry(it.name, it) }
        val texts = if (from == FILMS) emptyList() else books.filter { if (from == null || from == BOOKS) !it.aside else it.folder == from }.map { it.modified to Entry(it.title, null, book = it) }
        return (films + texts).sortedByDescending { it.first }.map { it.second }
    }
    /** Books have their own line in the list of folders: when there are some, or the system hides them from this app. */
    private fun bookish() = books.isNotEmpty() || !allFiles()
    private fun kindName(kind: String) = if (kind == BOOKS) t("Books", "书籍") else t("Videos", "视频")

    /** The headset's own files, see [local]. */
    private fun select(path: String?) {
        trail.clear()
        folder = path
        showLibrary()
    }

    private fun openSource(source: Source) {
        trail.clear()
        enter(Level(t(source.english, source.simplified), JSONObject().put("source", source.id)))
    }
    private fun enter(level: Level) {
        trail.lastOrNull()?.top = grid.firstVisiblePosition
        trail.add(level)
        load(level)
    }
    private fun goUp() {
        if (trail.size < 2) return select(null)
        trail.removeAt(trail.lastIndex)
        showLibrary()
    }

    /** The first page of a folder, or its next one. */
    private fun load(level: Level) {
        if (level.loading) return
        val more = level.next
        level.loading = true
        level.error = ""
        if (trail.lastOrNull() === level) showLibrary(keepPlace = more != null)
        network.execute {
            val page = remote.list(more ?: level.place)
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                level.loading = false
                level.error = page.optString("error")
                if (level.error.isEmpty()) {
                    val rows = page.optJSONArray("entries") ?: JSONArray()
                    level.entries = (if (more == null) emptyList() else level.entries) + (0 until rows.length()).map { entry(rows.getJSONObject(it)) }
                    level.next = page.optJSONObject("next")
                }
                if (trail.lastOrNull() === level) showLibrary(keepPlace = more != null)
            }
        }
    }
    private fun entry(row: JSONObject): Entry {
        val name = row.getString("title")
        if (row.optBoolean("book")) return WindowBookFile(row.getString("uri"), row.getString("name")).let { Entry(it.title, null, book = it) }
        val video = if (row.has("place")) null else WindowVideo(Uri.parse(row.getString("uri")), "", row.getString("name"), "", row.optLong("duration"), name, row.optLong("position_ms"))
        return Entry(name, video, row.optJSONObject("place"), row.optJSONObject("cover"))
    }

    /** What [trail] and [folder] stand at. */
    private fun showLibrary(keepPlace: Boolean = false) {
        val level = trail.lastOrNull()
        shown = level?.entries ?: local(folder)
        val source = source()
        rail.current = source.ordinal
        title.text = path()
        up.visibility = if (trail.size > 1) View.VISIBLE else View.GONE
        folderField.visibility = if (level == null && (folders.size > 1 || folder != null || bookish())) View.VISIBLE else View.GONE
        bookField.visibility = if (lastBook != null) View.VISIBLE else View.GONE
        style.tip(bookField, lastBook?.name)
        folderField.text = folders.firstOrNull { it.path == folder }?.name ?: folder?.let(::kindName) ?: t("All", "全部")
        if (!keepPlace) libraryPopups.close()
        videoAdapter.notifyDataSetChanged()
        if (!keepPlace) grid.setSelection(level?.top ?: 0)
        busy.visibility = if (level != null && level.loading && shown.isEmpty()) View.VISIBLE else View.GONE
        val locked = level == null && folder == BOOKS && !allFiles()
        val access = level != null || readable() && !locked
        val broken = !level?.error.isNullOrEmpty()
        notice.visibility = if (shown.isEmpty() && level?.loading != true) View.VISIBLE else View.GONE
        noticeText.text = when {
            locked -> t("All files access needed", "需要“全部文件”访问权限")
            !access -> t("Video access needed", "需要视频访问权限")
            level?.error == "login" -> t("Sign in again in immersive mode", "请在沉浸模式中重新登录")
            broken -> t("Server unavailable", "服务器不可用")
            trail.size == 1 -> t("Add it in immersive mode first", "请先在沉浸模式中添加")
            else -> t("No media found", "没有找到媒体文件")
        }
        noticeIcon.setImageResource(if (broken) R.drawable.window_alert else if (trail.size > 1) R.drawable.window_folder else if (level == null && folder == BOOKS) R.drawable.window_book else source.icon)
        noticeAction.text = if (access) t("Retry", "重试") else t("Allow", "允许")
        noticeAction.visibility = if (!access || level != null && (broken || trail.size == 1)) View.VISIBLE else View.GONE
        report()
    }

    private fun source() = trail.firstOrNull()?.place?.optString("source")?.let { id -> Source.entries.firstOrNull { it.id == id } } ?: Source.LOCAL
    /** Where the list is: the way there in a quieter colour. */
    private fun path(): CharSequence {
        val names = trail.map { it.title }.ifEmpty { listOf(t("Local files", "本地文件")) }
        val before = names.dropLast(1).joinToString("") { "$it  ›  " }
        return SpannableString(before + names.last()).apply { setSpan(ForegroundColorSpan(style.colors.muted), 0, before.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE) }
    }

    private enum class Source(val id: String, val short: String, val shortSimplified: String, val english: String, val simplified: String, val icon: Int, val solid: Int) {
        LOCAL("", "Local", "本地", "Local files", "本地文件", R.drawable.window_device, R.drawable.window_device_solid),
        SMB("smb", "SMB", "SMB", "SMB", "SMB", R.drawable.window_server, R.drawable.window_server_solid),
        DLNA("dlna", "DLNA", "DLNA", "DLNA", "DLNA", R.drawable.window_nearby, R.drawable.window_nearby_solid),
        CLOUD("cloud", "Cloud", "网盘", "Cloud drives", "网盘", R.drawable.window_cloud, R.drawable.window_cloud_solid),
        SERVER("server", "Servers", "服务器", "Media servers", "媒体服务器", R.drawable.window_library, R.drawable.window_library_solid)
    }

    private class Card(val picture: ImageView, val length: TextView, val name: TextView, val seen: WindowStyle.Line) { var key: Any? = null }

    private val videoAdapter = object : BaseAdapter() {
        override fun getCount() = shown.size
        override fun getItem(position: Int) = shown[position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, old: View?, parent: ViewGroup): View {
            val view = old ?: buildCard()
            val card = view.tag as Card
            val item = shown[position]
            val film = item.video
            val book = item.book
            card.name.text = item.title
            // Under a picture the name starts at its edge, under a bare icon it stands below it.
            card.name.gravity = if (film == null && book == null && item.cover == null) Gravity.CENTER else Gravity.CENTER_VERTICAL
            view.setOnClickListener { if (film != null) openListed(film) else if (book != null) openListed(book) else item.place?.let { enter(Level(item.title, it)) } }
            card.length.text = book?.name?.substringAfterLast('.')?.uppercase(Locale.ROOT) ?: WindowVideos.clock((film?.durationMs ?: 0) / 1000.0)
            card.length.visibility = if (book != null || (film?.durationMs ?: 0) > 0) View.VISIBLE else View.GONE
            card.seen.share = if (film == null) 0f else passed[film.address]?.let { it.positionMs.toFloat() / it.durationMs } ?: if (film.durationMs > 0) film.positionMs.toFloat() / film.durationMs else 0f
            if (card.key != item.key) {
                card.key = item.key
                val ready = thumbnails[item.key]
                show(card, ready, item)
                val art = book != null && book.path.isNotEmpty() && LocalLibraryArt.bookHasArt(book.name)
                if (ready == null && (item.cover != null || film?.remote == false || art)) (if (film?.remote == false || art) loader else network).execute {
                    if (card.key != item.key) return@execute // scrolled away before its turn
                    val made = runCatching {
                        if (art) LocalLibraryArt.book(File(book!!.path))?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }
                        else if (item.cover != null) remote.cover(item.cover) else WindowStereo.oneEye(film!!.name, contentResolver.loadThumbnail(film.uri, Size(480, 270), null))
                    }.getOrNull() ?: return@execute
                    thumbnails.put(item.key, made)
                    runOnUiThread { if (card.key == item.key) show(card, made, item) }
                }
            }
            return view
        }
    }

    private fun show(card: Card, thumbnail: Bitmap?, item: Entry) {
        val bare = item.video == null && item.cover == null && item.book == null
        card.picture.setBackgroundColor(if (bare) Color.TRANSPARENT else style.colors.tile)
        if (thumbnail != null) {
            card.picture.imageTintList = null
            // A book's cover stands upright, whole.
            card.picture.scaleType = if (item.book != null) ImageView.ScaleType.FIT_CENTER else ImageView.ScaleType.CENTER_CROP
            (if (item.book != null) dp(6) else 0).let { card.picture.setPadding(it, it, it, it) }
            card.picture.setImageBitmap(thumbnail)
        } else {
            card.picture.imageTintList = ColorStateList.valueOf(if (bare) style.colors.text else style.colors.muted)
            card.picture.scaleType = ImageView.ScaleType.FIT_CENTER
            (if (bare) dp(26) else dp(42)).let { card.picture.setPadding(it, it, it, it) }
            card.picture.setImageResource(if (item.book != null) R.drawable.window_book else if (item.video != null) R.drawable.window_video else if (trail.size == 1) source().icon else R.drawable.window_folder)
        }
    }

    private fun buildCard(): View {
        fun rounded(radius: Int) = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) = outline.setRoundRect(0, 0, view.width, view.height, dp(radius).toFloat())
        }
        val picture = ImageView(this)
        val length = style.text(13f, Color.WHITE).apply {
            background = style.shape(0xB8000000.toInt(), 8)
            setPadding(dp(7), dp(1), dp(7), dp(2))
        }
        val name = style.text(16f).apply { setPadding(dp(8), 0, dp(8), 0) }
        val seen = WindowStyle.Line(this, style)
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = style.face(style.colors.empty, style.colors.hover, 18)
            outlineProvider = rounded(18)
            clipToOutline = true
            setPadding(dp(5), dp(5), dp(5), 0)
            addView(object : FrameLayout(this@QuestPanelActivity) {
                override fun onMeasure(width: Int, height: Int) =
                    super.onMeasure(width, MeasureSpec.makeMeasureSpec(MeasureSpec.getSize(width) * 9 / 16, MeasureSpec.EXACTLY))
            }.apply {
                outlineProvider = rounded(13)
                clipToOutline = true
                addView(picture)
                addView(length, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply { setMargins(0, 0, dp(8), dp(9)) })
                addView(seen, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(4), Gravity.BOTTOM))
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(name, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(42)))
            tag = Card(picture, length, name, seen)
        }
    }

    // ---- Player --------------------------------------------------------------------------------

    /** Centres its picture at the shape one eye sees. */
    private class PictureFrame(context: Context) : FrameLayout(context) {
        var aspect = 16.0 / 9
            set(value) { if (field != value && value.isFinite() && value > 0) { field = value; requestLayout() } }
        /** Exactly over the picture. */
        var cover: View? = null
        var picture: View? = null
        override fun onMeasure(widthSpec: Int, heightSpec: Int) {
            val width = MeasureSpec.getSize(widthSpec)
            val height = MeasureSpec.getSize(heightSpec)
            setMeasuredDimension(width, height)
            val fitted = minOf(width.toDouble(), height * aspect)
            for (index in 0 until childCount) {
                val child = getChildAt(index)
                if (child === picture || child === cover) child.measure(MeasureSpec.makeMeasureSpec(fitted.toInt().coerceAtLeast(2), MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec((fitted / aspect).toInt().coerceAtLeast(2), MeasureSpec.EXACTLY))
                else measureChildWithMargins(child, widthSpec, 0, heightSpec, 0)
            }
        }
    }

    private fun buildPlayer(): View {
        // Over the picture: sheets of their own, so what is between them stays the film.
        filmTitle = style.text(17f, bold = true).apply { setPadding(dp(4), 0, dp(20), 0) }
        titleSheet = style.row().apply {
            background = style.sheet(28, OVER_FILM)
            isClickable = true
            setPadding(dp(4), dp(4), dp(4), dp(4))
            addView(style.key(R.drawable.window_back, t("Back", "返回"), 48) { closeVideo() })
            addView(filmTitle, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(48)))
        }
        val switch = style.capsule(R.drawable.window_immersive, t("Immersive mode", "沉浸模式"), style.face(Color.TRANSPARENT, style.colors.hover, 24)) { openImmersive() }.apply { tag = SWITCH }
        switchSheet = style.row().apply {
            background = style.sheet(28, OVER_FILM)
            setPadding(dp(4), dp(4), dp(4), dp(4))
            addView(switch, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(48)))
        }
        header = FrameLayout(this).apply {
            addView(titleSheet, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.START))
            addView(switchSheet, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.END))
        }
        failure = style.text(17f).apply {
            background = style.sheet(28, OVER_FILM)
            style.icon(this, R.drawable.window_alert, style.colors.danger, 24)
            setPadding(dp(22), dp(16), dp(26), dp(16))
            visibility = View.GONE
        }
        opening = FrameLayout(this).apply {
            background = style.shape(WindowColors.faded(style.colors.panel, 0xD9), 40)
            visibility = View.GONE
            addView(style.spinner(), FrameLayout.LayoutParams(dp(48), dp(48), Gravity.CENTER))
        }
        captions = WindowCaptionView(this).apply { addOnLayoutChangeListener { view, _, _, _, _, _, _, _, _ -> player?.canvas(view.width, view.height) } }
        frame = PictureFrame(this).apply {
            cover = captions
            addView(captions, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            addView(failure, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            addView(opening, FrameLayout.LayoutParams(dp(80), dp(80), Gravity.CENTER))
            setOnClickListener { if (popups.current != null) popups.close() else if (!pressedBare) setPlaying(!wantsPlay) }
        }

        // What belongs to the picture stands left and right of the keys that play it.
        subtitleButton = style.key(R.drawable.window_subtitles, t("Subtitles", "字幕")) { listSubtitles(); popups.toggle(subtitleList, subtitleButton); style.reveal(subtitleList, subtitleRows) }.apply { visibility = View.GONE }
        modeButton = style.key(R.drawable.window_mode, t("Video mode", "视频模式")) { popups.toggle(modePanel, modeButton) }
        depthButton = style.named(R.drawable.window_depth, t("2D to 3D", "2D转3D")) {
            val on = !converting
            if (on) unconverted = layout
            choose(if (on) WindowLayout.FLAT else unconverted, on)
        }
        strengthButton = style.text(15f, bold = true).apply {
            gravity = Gravity.CENTER
            minWidth = dp(64)
            background = style.face(Color.TRANSPARENT, style.colors.hover, 99)
            visibility = View.GONE
            style.label(this, t("3D strength", "3D强度"))
            setOnClickListener { popups.toggle(strengthPanel, strengthButton) }
        }
        playButton = style.key(R.drawable.window_play, t("Play", "播放"), 60) { setPlaying(!wantsPlay) }.apply {
            background = style.face(style.colors.accent, style.colors.primaryHover, 99)
            imageTintList = ColorStateList.valueOf(style.colors.primaryInk)
            layoutParams = LinearLayout.LayoutParams(dp(60), dp(60)).apply { marginStart = dp(12); marginEnd = dp(12) }
        }
        fun group(vararg views: View) = style.row().apply { views.forEach(::addView) }
        val keys = FrameLayout(this).apply {
            fun put(views: View, side: Int) = addView(views, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, side or Gravity.CENTER_VERTICAL))
            put(group(subtitleButton, modeButton), Gravity.START)
            put(group(style.key(R.drawable.window_back_10, t("Back 10 seconds", "后退10秒")) { step(-10.0) }, playButton,
                style.key(R.drawable.window_forward_10, t("Forward 10 seconds", "前进10秒")) { step(10.0) }), Gravity.CENTER_HORIZONTAL)
            put(group(strengthButton, depthButton), Gravity.END)
        }
        strengthButton.layoutParams.height = dp(WindowStyle.KEY)
        for (view in listOf(modeButton, depthButton)) view.visibility = if (WindowStereo.supported) View.VISIBLE else View.GONE
        elapsed = style.text(15f).apply { gravity = Gravity.CENTER; minWidth = dp(64); fontFeatureSettings = "tnum" }
        total = style.text(15f, style.colors.muted).apply { gravity = Gravity.CENTER; minWidth = dp(64); fontFeatureSettings = "tnum" }
        seek = style.slider().apply {
            max = 0
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onStartTrackingTouch(bar: SeekBar) { dragging = true }
                override fun onProgressChanged(bar: SeekBar, value: Int, user: Boolean) { if (user) elapsed.text = WindowVideos.clock(value / 1000.0) }
                override fun onStopTrackingTouch(bar: SeekBar) {
                    dragging = false
                    aim(bar.progress / 1000.0)
                    player?.seekTo(target)
                }
            })
        }
        controls = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = style.sheet(32, OVER_FILM)
            isClickable = true
            addView(keys, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(style.row().apply {
                addView(elapsed)
                addView(seek, LinearLayout.LayoutParams(0, dp(36), 1f))
                addView(total)
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(36)))
        }

        popups = WindowPopups(this, style, above = true, closes = false) {
            subtitleButton.opened = popups.current === subtitleList
            modeButton.opened = popups.current === modePanel
            style.opened(strengthButton, popups.current === strengthPanel, Color.TRANSPARENT)
            wakeBars()
            report()
        }
        subtitleRows = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        subtitleList = popups.add(ScrollView(this).apply { isVerticalScrollBarEnabled = false; addView(subtitleRows) })
        subtitleList.layoutParams.width = dp(340)
        modePanel = popups.add(LinearLayout(this).apply {
            for ((index, name) in listOf("2D", t("3D SBS", "3D左右"), t("3D TB", "3D上下")).withIndex()) addView(style.tile(modes[index], name) { popups.close(); choose(WindowLayout.entries[index], false) },
                LinearLayout.LayoutParams(dp(112), dp(88)).apply { if (index > 0) marginStart = dp(6) })
        })
        strengthBar = style.slider().apply {
            min = 5
            max = 300
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onStartTrackingTouch(bar: SeekBar) {}
                override fun onProgressChanged(bar: SeekBar, value: Int, user: Boolean) { if (user) setStrength(value / 100f) }
                override fun onStopTrackingTouch(bar: SeekBar) = keepStrength()
            })
        }
        strengthValue = style.text(16f, bold = true).apply { gravity = Gravity.END or Gravity.CENTER_VERTICAL; minWidth = dp(52) }
        // As in the immersive app (depth_eyes.gd), in its words.
        eyeButtons = listOf(
            Triple("Both eyes", "双眼", t("Both eyes' pictures move, half each. The stretched strips beside people are at their narrowest.", "左右眼画面各移动一半，人物旁边拉伸的部分最窄。")),
            Triple("Left eye", "左眼", t("Only the left eye's picture moves, and the right eye sees the original. The stretched strips are twice as wide, in the left eye only.", "只移动左眼画面，右眼看到原画面。拉伸的部分宽一倍，只出现在左眼。")),
            Triple("Right eye", "右眼", t("Only the right eye's picture moves, and the left eye sees the original. The stretched strips are twice as wide, in the right eye only.", "只移动右眼画面，左眼看到原画面。拉伸的部分宽一倍，只出现在右眼。")),
        ).mapIndexed { index, (english, simplified, hint) ->
            style.text(15f).apply {
                text = t(english, simplified)
                gravity = Gravity.CENTER
                setPadding(dp(6), 0, dp(6), 0)
                style.tip(this, hint)
                setOnClickListener { setEyes(index) }
            }
        }
        strengthPanel = popups.add(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(style.row().apply {
                addView(style.text(16f).apply { text = t("3D strength", "3D强度"); setPadding(dp(12), 0, dp(4), 0) })
                addView(strengthBar, LinearLayout.LayoutParams(0, dp(48), 1f))
                addView(strengthValue, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(48)).apply { marginEnd = dp(12) })
            })
            addView(style.row().apply {
                addView(style.text(16f).apply { text = t("3D shift", "立体变动"); setPadding(dp(12), 0, dp(8), 0) })
                for (button in eyeButtons) addView(button, LinearLayout.LayoutParams(0, dp(48), 1f))
            })
        })
        strengthPanel.layoutParams.width = dp(520)
        popups.room = { Rect(controls.left, header.bottom + dp(8), controls.right, controls.top - dp(10)) }

        val edge = dp(WindowStyle.EDGE)
        // It keeps the picture's size and surface when they come and go.
        return Stage { width, height ->
            val low = height < dp(480)
            val wide = width - 2 * edge
            style.narrow(switch, t("Immersive mode", "沉浸模式"), width < dp(880))
            filmTitle.maxWidth = wide - dp(if (width < dp(880)) 128 else 280)
            depthButton.narrow = width < dp(720)
            controls.layoutParams.width = minOf(wide, dp(960))
            controls.setPadding(dp(14), dp(if (low) 4 else 10), dp(14), dp(if (low) 2 else 8))
            playButton.layoutParams.height = dp(if (low) 52 else 60)
            playButton.layoutParams.width = playButton.layoutParams.height
        }.apply {
            setBackgroundColor(Color.BLACK)
            isClickable = true
            addView(frame)
            addView(header, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP).apply { setMargins(edge, edge, edge, 0) })
            addView(controls, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = edge })
            addView(popups)
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> liftCaptions() }
        }
    }

    /** Over a PICO OS 6 picture it is a window of its own: what is done to it does not pass the activity. */
    private inner class Stage(private val fit: (Int, Int) -> Unit) : FrameLayout(this@QuestPanelActivity) {
        private val tips = WindowTips(this, style) { report() }
        override fun onMeasure(width: Int, height: Int) {
            fit(MeasureSpec.getSize(width), MeasureSpec.getSize(height))
            super.onMeasure(width, height)
        }
        private val back by lazy { android.window.OnBackInvokedCallback { @Suppress("DEPRECATION") onBackPressed() } }
        private var backs: android.window.OnBackInvokedDispatcher? = null
        override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
            if (WindowSpace.ready) { noticeRay(event); tips.pointed(event) }
            return super.dispatchGenericMotionEvent(event)
        }
        override fun dispatchTouchEvent(event: MotionEvent): Boolean {
            if (WindowSpace.ready) {
                if (event.actionMasked == MotionEvent.ACTION_DOWN) pressedBare = !barsShown
                noticePress()
                tips.touched(event)
            }
            return super.dispatchTouchEvent(event)
        }
        override fun dispatchKeyEvent(event: KeyEvent): Boolean {
            if (WindowSpace.ready && filmKey(event)) return true
            return super.dispatchKeyEvent(event)
        }
        override fun onAttachedToWindow() {
            super.onAttachedToWindow()
            if (WindowSpace.ready && Build.VERSION.SDK_INT >= 33) backs = findOnBackInvokedDispatcher()?.also { it.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, back) }
        }
        override fun onDetachedFromWindow() {
            if (Build.VERSION.SDK_INT >= 33) { backs?.unregisterOnBackInvokedCallback(back); backs = null }
            super.onDetachedFromWindow()
        }
    }

    // The bars leave while a film plays. A ray that comes to the window or moves on it brings them back; one that
    // only rests on the picture does not hold them.

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        noticeRay(event)
        tips.pointed(event)
        return super.dispatchGenericMotionEvent(event)
    }
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        noticePress()
        tips.touched(event)
        return super.dispatchTouchEvent(event)
    }

    private fun noticeRay(event: MotionEvent) {
        if (video != null && event.isFromSource(InputDevice.SOURCE_CLASS_POINTER)) pointed(event)
    }
    private fun noticePress() {
        rays.clear() // no hovering while one presses
        if (video != null) wakeBars()
    }

    private fun pointed(event: MotionEvent) {
        when (event.actionMasked) {
            // Also sent each time the other hand's ray moves: its place stays known.
            MotionEvent.ACTION_HOVER_EXIT -> rays[event.deviceId]?.takeIf { it.onBar }?.let { it.onBar = false; wakeBars() }
            MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE, MotionEvent.ACTION_SCROLL -> {
                var came = event.actionMasked == MotionEvent.ACTION_SCROLL
                val ray = rays.getOrPut(event.deviceId) { came = true; Ray(PointF(event.x, event.y)) }
                ray.onBar = barsShown && listOf(titleSheet, switchSheet, controls).any { bar -> Rect().let { bar.getGlobalVisibleRect(it) && it.contains(event.x.toInt(), event.y.toInt()) } }
                if (!came && !ray.onBar && kotlin.math.hypot(event.x - ray.at.x, event.y - ray.at.y) <= dp(TREMBLE)) return
                ray.at.set(event.x, event.y)
                wakeBars()
            }
        }
    }

    private fun barsNeeded() = !wantsPlay || status.optString("state") != "playing" || rays.values.any { it.onBar } || dragging || popups.current != null
    private fun wakeBars() {
        showBars(true)
        stage.removeCallbacks(hideBars)
        stage.postDelayed(hideBars, BARS_MS)
    }
    private fun showBars(show: Boolean) {
        if (barsShown == show) return
        barsShown = show
        for (bar in listOf(header, controls)) {
            bar.animate().cancel()
            if (show) bar.visibility = View.VISIBLE
            // Hidden ones must not take a press.
            bar.animate().alpha(if (show) 1f else 0f).setDuration(FADE_MS).withEndAction { if (!barsShown) bar.visibility = View.INVISIBLE; report() }
        }
        liftCaptions(FADE_MS)
    }
    /** Lines at the bottom of the picture stay readable above the bar, and move with it. */
    private fun liftCaptions(fade: Long = 0) {
        val hidden = if (barsShown) frame.top + captions.bottom - controls.top else 0
        captions.animate().translationY(-hidden.coerceAtLeast(0).toFloat()).setDuration(fade)
    }

    private fun openListed(film: WindowVideo) {
        queue = WindowQueue(shown.mapNotNull { it.video?.queued() }, trail.lastOrNull()?.next)
        openVideo(film)
    }

    private fun playMode() = runCatching { JSONObject(prefs.getString(RULE, null).orEmpty()).optString("play_mode") }.getOrDefault("")

    /** The film has ended. False when nothing follows. */
    private fun advance(): Boolean {
        val now = video ?: return false
        val mode = playMode()
        val list = queue
        val step = if (mode == "repeat_one") WindowQueue.Step(now.queued()) else list?.after(now.address, mode) ?: return false
        val next = step.film
        if (next != null) {
            if (next.address == now.address) setPlaying(true) else openNext(WindowVideo.of(next.address, next.name, next.durationMs, next.title) ?: return false)
            return true
        }
        val page = step.page ?: return false
        listing = true
        syncOpening()
        network.execute {
            val answer = remote.list(page)
            runOnUiThread {
                if (isDestroyed || video !== now || !listing) return@runOnUiThread
                listing = false
                syncOpening()
                val rows = answer.optJSONArray("entries")
                if (rows != null && !answer.has("error")) list?.append((0 until rows.length()).mapNotNull { entry(rows.getJSONObject(it)).video?.queued() }, answer.optJSONObject("next"))
                if (wantsPlay && (rows == null || !advance())) setPlaying(false)
            }
        }
        return true
    }

    /** A film that follows by itself is watched as the one before it. */
    private fun openNext(next: WindowVideo) {
        val convert = converting
        Log.i(TAG, "next film")
        openVideo(next, WindowFilm(next.address, next.name, 0, playing = true, layout = layout.takeIf { layoutChosen && it != WindowLayout.FLAT }, half = half, depth = convert,
            subtitle = if (subtitleChosen && subtitle == 0) WindowSubtitleChoice(0) else null))
        if (convert) convertChosen = true
    }

    private fun openVideo(item: WindowVideo, from: WindowFilm? = null) {
        closeVideo()
        closeBook()
        last = from
        video = item
        status = JSONObject()
        // A pair the decoder over there made says nothing about the file: this window's decoder decides. Flat was the viewer's choice.
        layoutChosen = from?.layout != null && (!from.paired || from.layout == WindowLayout.FLAT)
        half = from?.half
        handedOver = from
        joined = null
        sequential = from?.sequential
        convertChosen = false
        unconverted = WindowLayout.FLAT
        strengthChosen = null
        reopened = false
        progress = if (item.address.startsWith("medialib://") && remember) WindowProgress(item.address, SystemClock.elapsedRealtimeNanos().toString()) else null
        target = -1.0
        filmTitle.text = item.title
        failure.visibility = View.GONE
        seek.max = 0
        seek.progress = 0
        elapsed.text = WindowVideos.clock(0.0)
        total.text = WindowVideos.clock(item.durationMs / 1000.0)
        frame.aspect = 16.0 / 9
        val start = (from?.positionMs ?: progress?.resume(item.positionMs, passed[item.address]) ?: 0L) / 1000.0
        if (start > 0) {
            seek.max = (item.durationMs).toInt()
            aim(start)
        }
        subtitles = emptyList()
        subtitle = 0
        subtitleCarried = from?.subtitle
        subtitleChosen = false
        subtitleAccess = item.remote || allFiles()
        captions.caption = WindowCaption()
        syncSubtitles()
        val film = makePlayer(item, start, from?.audio ?: 0, from?.subtitle)
        film.canvas(captions.width, captions.height)
        attachPicture(film)
        // What the name says already, so a 3D film does not start flat; the picture's shape decides the rest.
        setLayout((if (WindowStereo.supported) from?.layout else if (from?.paired == true && from.sequential != true) WindowLayout.FLAT else from?.packed ?: from?.layout)
            ?: WindowStereo.initial(item.name, "", 0, 0, WindowStereo.supported), from?.depth == true)
        stage.visibility = View.VISIBLE
        library.visibility = View.INVISIBLE
        setPlaying(from?.playing ?: true)
        syncOpening()
        wakeBars()
    }

    private fun makePlayer(item: WindowVideo, start: Double, sound: Int, carried: WindowSubtitleChoice?): WindowPlayer {
        val beside = if (!item.remote) WindowSubtitleFiles(applicationContext, File(item.path), carried)
            else WindowSubtitleFiles(applicationContext, null, carried, { remote.subtitles(item.address, lease) }, { remote.release(listOf(it)) })
        files = beside
        val pairing = WindowPairing(applicationContext, item.address, item.name, sequential, handedOver?.swapped == true)
        val film = WindowPlayer(applicationContext, start, sound, surround(), pairing, beside, { if (files === beside) update(item, it) }) { if (video === item) captions.caption = it }
        player = film
        if (!item.remote) film.source(item.path) else network.execute {
            val answer = remote.open(item.address)
            val url = answer.optString("url")
            runOnUiThread {
                if (player !== film) { if (url.isNotEmpty()) network.execute { remote.release(listOf(url)) } }
                else if (url.isEmpty()) update(item, JSONObject().put("state", "failed").put("reason", answer.optString("error")))
                else { lease = url; film.source(url) }
            }
        }
        return film
    }

    /** The stream of a network film broke off: once more from where it stood. */
    private fun reopen(item: WindowVideo, before: JSONObject) {
        reopened = true
        Log.i(TAG, "reopening the stream")
        reopenedAt = restart(item, before)
    }

    /** Opens the film anew where it is; the position in seconds. */
    private fun restart(item: WindowVideo, before: JSONObject): Double {
        val choice = subtitles.firstOrNull { it.id == subtitle }.let { WindowSubtitleChoice(if (it?.external == true) 0 else subtitle, it?.source.orEmpty()) }
        val at = if (target >= 0) target else before.optDouble("position", 0.0)
        val old = player ?: return at
        disconnect(old)
        root.removeView(picture)
        frame.removeView(picture)
        pictureSurface = null
        old.close()
        giveBack()
        subtitles = emptyList()
        subtitle = 0
        subtitleCarried = choice
        aim(at)
        val film = makePlayer(item, at, before.optString("audio").toIntOrNull() ?: 0, choice)
        film.canvas(captions.width, captions.height)
        attachPicture(film)
        setLayout(layout, converting)
        film.play(wantsPlay)
        return at
    }
    private fun giveBack() {
        val url = lease
        lease = ""
        // Releasing the stream drops the metadata needed to accept the last position.
        if (url.isNotEmpty()) reports.execute { remote.release(listOf(url)) }
    }

    private fun syncOpening() {
        val state = status.optString("state")
        opening.visibility = if (video != null && (listing || state in setOf("", "loading") || status.optBoolean("buffering") && video?.remote == true && wantsPlay)) View.VISIBLE else View.GONE
    }

    /** One view per film: once a view has shown 3D the system keeps its surface while it is hidden, so a
     *  second film would get no surfaceCreated and the last picture of the first one would stay. */
    private fun attachPicture(film: WindowPlayer) {
        if (WindowSpace.ready) {
            picture = WindowSpace.picture(this, stage) { surface ->
                pictureSurface = surface
                if (surface == null) disconnect(film) else connect(film)
            }
            WindowSpace.shape(picture, frame.aspect)
            root.addView(picture)
            return
        }
        picture = SurfaceView(this).apply {
            holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) { pictureSurface = holder.surface; connect(film) } // starts the film
                override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) { depth?.redraw() } // mpv follows the buffer itself
                override fun surfaceDestroyed(holder: SurfaceHolder) { pictureSurface = null; disconnect(film) }
            })
        }
        frame.picture = picture
        frame.addView(picture, 0, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
    }

    /** mpv draws into the window itself, or into the converter that draws the window. */
    private fun connect(film: WindowPlayer) {
        val window = pictureSurface ?: return
        if (!converting) return film.surface(window)
        val made = WindowDepth(applicationContext, window, depthView().let { it.copy(strength = strengthChosen ?: it.strength) },
            { if (player === film) film.audioDelay(it) }, { if (player === film && converting) setLayout(WindowLayout.FLAT) })
        depth = made
        made.size(pictureWidth(status), status.optInt("height"))
        film.surface(made.input)
    }

    private fun disconnect(film: WindowPlayer) {
        film.surface(null)
        val old = depth ?: return
        depth = null
        old.close()
        film.audioDelay(0.0)
    }

    private fun closeVideo() {
        val old = player ?: return
        last = showing()?.copy(playing = false, open = false)?.also { if (remember && it.durationMs > 0) passed[it.uri] = WindowFilm.Passed(it.uri, it.positionMs, it.durationMs) }
        listing = false
        progress?.takeIf { it.confirmedMs != null }?.let { viewing -> reports.execute { remote.watched(viewing.stop()) } }
        progress = null
        player = null
        setPlaying(false)
        disconnect(old)
        pictureSurface = null
        root.removeView(picture)
        frame.removeView(picture)
        old.close()
        giveBack()
        video = null
        files = null
        captions.caption = WindowCaption()
        popups.close()
        syncOpening()
        stage.removeCallbacks(hideBars)
        rays.clear()
        stage.visibility = View.GONE
        library.visibility = View.VISIBLE
        if (!asked && !readable()) library.post { if (visible && !isFinishing) refresh() }
        report()
    }

    private fun setPlaying(playing: Boolean) {
        val film = player
        if (playing && film != null) {
            if (!visible || audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return
            if (status.optString("state") == "ended") { aim(0.0); film.seekTo(0.0, exact = true) }
        } else audio.abandonAudioFocusRequest(focus)
        wantsPlay = playing && film != null
        if (film != null) wakeBars()
        film?.play(wantsPlay)
        playButton.setImageResource(if (wantsPlay) R.drawable.window_pause else R.drawable.window_play)
        style.label(playButton, if (wantsPlay) t("Pause", "暂停") else t("Play", "播放"))
        if (wantsPlay) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun aim(seconds: Double) {
        progress?.seeking()
        target = seconds
        targetUntil = System.nanoTime() + 5_000_000_000L
        seek.progress = (seconds * 1000).toInt()
        elapsed.text = WindowVideos.clock(seconds)
    }

    private fun step(seconds: Double) {
        progress?.seeking()
        player?.step(seconds)
    }

    private fun setLayout(value: WindowLayout, convert: Boolean = false) {
        val film = player
        val rewire = pictureSurface != null && film != null && (convert || depth != null)
        if (rewire) disconnect(film)
        layout = value
        converting = convert && value == WindowLayout.FLAT && WindowStereo.supported
        if (WindowStereo.supported && !WindowStereo.apply(picture, if (converting) WindowLayout.SIDE_BY_SIDE else value)) {
            layout = WindowLayout.FLAT
            converting = false
        }
        // Of two joined views a flat window shows the left one.
        film?.oneEye(if (joined == true && (layout == WindowLayout.FLAT || !WindowStereo.supported)) WindowLayout.SIDE_BY_SIDE
            else if (WindowStereo.supported) WindowLayout.FLAT else value)
        if (rewire) connect(film)
        syncModes()
        syncStrength()
        fitPicture()
    }

    private val modes = listOf(R.drawable.window_flat, R.drawable.window_side_by_side, R.drawable.window_top_bottom)
    private fun syncModes() {
        modeButton.setImageResource(if (layout == WindowLayout.FLAT) R.drawable.window_mode else modes[layout.ordinal])
        depthButton.on = converting
        strengthButton.visibility = if (converting) View.VISIBLE else View.GONE
        if (!converting && popups.current === strengthPanel) popups.close()
        for (index in 0 until modePanel.childCount) style.choose(modePanel.getChildAt(index) as LinearLayout, index == layout.ordinal && !converting)
    }
    /** The viewer's own choice. */
    private fun choose(value: WindowLayout, convert: Boolean) {
        layoutChosen = true
        convertChosen = true
        half = null
        setLayout(value, convert)
    }

    /** The film that came from the immersive app keeps the choice made for it there. */
    private fun surround() = (WindowSound.parse(prefs.getString(RULE, null)) ?: WindowSound()).let { it.copy(around = handedOver?.around ?: it.around) }

    private fun depthView() = WindowDepthView.parse(prefs.getString(RULE, null)) ?: WindowDepthView()
    private fun syncStrength() {
        val percent = ((strengthChosen ?: depthView().strength) * 100).roundToInt()
        strengthBar.progress = percent
        strengthButton.text = "$percent%"
        strengthValue.text = "$percent%"
        syncEyes()
    }
    private fun syncEyes() {
        for ((index, button) in eyeButtons.withIndex()) {
            button.isSelected = index == depthView().eyes
            style.opened(button, button.isSelected, Color.TRANSPARENT)
        }
    }
    /** One choice for everything made 3D: the immersive app takes it over, with or without a film. */
    private fun setEyes(value: Int) {
        changeRule { rule -> (rule.optJSONObject("depth_view") ?: return@changeRule).put("eyes", value) }
        eyesChosen = value
        depth?.eyes(value)
        syncEyes()
        report()
    }
    private fun setStrength(value: Float) {
        strengthChosen = value
        strengthButton.text = "${(value * 100).roundToInt()}%"
        strengthValue.text = strengthButton.text
        depth?.strength(value)
    }
    /** For the films opened here later, too; the immersive app takes it over with this one. */
    private fun keepStrength() {
        val chosen = strengthChosen ?: return
        changeRule { it.optJSONObject("depth_view")?.put("strength", chosen.toDouble()) }
    }
    private fun changeRule(change: (JSONObject) -> Unit) {
        val rule = runCatching { JSONObject(prefs.getString(RULE, null).orEmpty()) }.getOrNull() ?: return
        change(rule)
        prefs.edit().putString(RULE, rule.toString()).apply()
    }

    /** Subtitle files and books are no media: without this access the system does not even list them. */
    private fun allFiles() = LocalStoragePermissions.allFiles(Build.VERSION.SDK_INT, manager, true, readable())
    private val manager get() = Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager()

    private fun findSubtitles(item: WindowVideo, next: JSONObject) {
        val found = WindowSubtitles.read(next, files?.sources.orEmpty())
        if (found != subtitles) {
            subtitles = found
            syncSubtitles()
        }
        if (!next.optBoolean("subtitles_ready") || subtitleChosen || subtitle > 0) return
        val carried = subtitleCarried
        val start = if (carried != null) WindowSubtitles.find(carried, found) ?: return // a file may still become readable
            else WindowSubtitles.automatic(item.name, found, WindowSubtitleRule.parse(prefs.getString(RULE, null)) ?: WindowSubtitleRule())
        if (start > 0) showSubtitle(start, carried?.delay ?: 0.0)
    }

    private fun language(): String = when (val choice = UiLanguage.current(this)) { "zh" -> "zh-Hans"; "zh_Hant" -> "zh-Hant"; else -> choice }

    private fun showSubtitle(id: Int, delay: Double = 0.0) {
        subtitle = id
        player?.subtitle(id, subtitles.any { it.id == id && it.picture }, delay)
        syncSubtitles()
    }

    private fun syncSubtitles() {
        subtitleButton.visibility = if (subtitles.isEmpty() && subtitleAccess) View.GONE else View.VISIBLE
        subtitleButton.on = subtitle > 0
        if (popups.current === subtitleList) { if (subtitleButton.visibility == View.VISIBLE) listSubtitles() else popups.close() }
    }

    private fun listSubtitles() {
        subtitleRows.removeAllViews()
        fun add(name: String, chosen: Boolean, action: () -> Unit) = subtitleRows.addView(style.choice(name, chosen) { popups.close(); action() })
        add(t("Off", "关"), subtitle == 0) { subtitleChosen = true; showSubtitle(0) }
        val locale = Locale.forLanguageTag(language())
        for ((index, track) in subtitles.withIndex())
            add(WindowSubtitles.label(track, index + 1, t("Subtitles", "字幕"), locale), track.id == subtitle) { subtitleChosen = true; showSubtitle(track.id) }
        if (!subtitleAccess) add(t("Allow access to all files", "允许访问全部文件"), false, ::askAllFiles)
    }
    private fun askAllFiles() {
        LocalStoragePermissions.openSettings(Build.VERSION.SDK_INT) { action ->
            startActivity(Intent(action).apply { if (action != Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION) data = Uri.fromParts("package", packageName, null) })
        }
    }

    private fun fitPicture() {
        val width = status.optInt("width")
        val height = status.optInt("height")
        if (width <= 0 || height <= 0) return
        frame.aspect = if (joined == true) pictureWidth(status).toDouble() / height
            else WindowStereo.eyeAspect(video?.name.orEmpty(), layout, width, height, half)
        WindowSpace.shape(picture, frame.aspect)
    }
    /** Of joined views each eye's own picture. */
    private fun pictureWidth(from: JSONObject) = from.optInt("width").let { if (joined == true) it / 2 else it }

    private fun update(item: WindowVideo, next: JSONObject) {
        if (video !== item) return
        val before = status
        status = next
        val state = next.optString("state")
        val width = next.optInt("width")
        val height = next.optInt("height")
        if (width > 0 && height > 0 && (width != before.optInt("width") || height != before.optInt("height") || next.optBoolean("pair") != before.optBoolean("pair"))) {
            val had = joined
            joined = if (next.optBoolean("pair")) true else if (next.optBoolean("single") || handedOver?.paired == true) false else null
            val found = WindowStereo.shown(layout.takeIf { layoutChosen }, joined, item.name, next.optString("stereo"), width, height, WindowStereo.supported)
            if (found != layout || joined != had) setLayout(found, converting && found == WindowLayout.FLAT) else fitPicture()
        }
        depth?.size(pictureWidth(next), height)
        if (state != before.optString("state") || width != before.optInt("width") || next.optInt("buffer_width") != before.optInt("buffer_width")) {
            Log.i(TAG, "state=$state layout=$layout ${width}x$height buffer=${next.optInt("buffer_width")}x${next.optInt("buffer_height")}" +
                " ${next.optString("codec")} hwdec=${next.optString("hwdec")} fps=${next.optDouble("fps")}")
        }
        findSubtitles(item, next)
        syncOpening()
        if (sequential == null && joined == null && !item.remote && width > 0) {
            sequential = false
            if (!layoutChosen && layout == WindowLayout.FLAT &&
                WindowPairing.couldAlternate(next.optString("codec"), next.optString("stereo"), next.optDouble("fps", 0.0), width, height))
                player?.findAlternating {
                    if (video !== item || converting) return@findAlternating
                    Log.i(TAG, "frames alternate between the eyes")
                    sequential = true
                    restart(item, status)
                }
        }
        // A stream that breaks off mostly looks like the end of the film to the player, only too early.
        val cut = state == "ended" && next.optDouble("position", 0.0) < next.optDouble("duration", 0.0) - CUT_SECONDS
        if ((state == "failed" || cut) && item.remote && !reopened && before.optDouble("duration") > 0) {
            status = before
            return reopen(item, if (cut) next else before)
        }
        val position = next.optDouble("position", 0.0)
        if (target >= 0 && (kotlin.math.abs(position - target) < 1.0 || !next.optBoolean("buffering") && kotlin.math.abs(position - before.optDouble("position")) > 1.0 ||
                System.nanoTime() > targetUntil)) target = -1.0
        progress?.sample(next, target >= 0)?.let { request -> reports.execute { remote.watched(request) } }
        if (state == "failed") {
            failure.text = if (next.optString("reason") == "login") t("Sign in again in immersive mode", "请在沉浸模式中重新登录") else t("Playback failed", "播放失败")
            failure.visibility = View.VISIBLE
            if (wantsPlay) setPlaying(false)
        }
        if (state == "ended" && before.optString("state") != "ended" && wantsPlay && !advance()) setPlaying(false)
        if (video !== item) return
        val duration = next.optDouble("duration", 0.0)
        if (reopened && state == "playing" && position > reopenedAt + 10) reopened = false // well again: a later break counts anew
        if (duration > 0) {
            seek.max = (duration * 1000).toInt()
            total.text = WindowVideos.clock(duration)
        }
        if (!dragging && target < 0 && state != "loading") {
            seek.progress = (position * 1000).toInt()
            elapsed.text = WindowVideos.clock(position)
        }
        report()
    }

    // ---- For the device tests ----------------------------------------------------------------

    private fun centre(view: View): JSONArray = Rect().let { area ->
        if (view.isShown && view.getGlobalVisibleRect(area)) JSONArray(listOf(area.centerX(), area.centerY())) else JSONArray()
    }

    /** For tools/Test-QuestHybridDevice.py: what is on screen and where its switch is. */
    private val latest = AtomicReference<String?>()
    private fun report() {
        if (!BuildConfig.DEBUG) return
        val button = (if (video != null) stage else if (reader.isOpen) reader else library).findViewWithTag<View>(SWITCH) ?: return
        val area = Rect()
        if (!button.getGlobalVisibleRect(area)) return
        val text = JSONObject().put("tip", tips.text).put("up", centre(up)).put("title_cut", (title.layout?.getEllipsisCount(0) ?: 0) > 0).put("page", if (video != null) "player" else if (reader.isOpen) "book" else "library").put("book", reader.report()).put("book_field", centre(bookField)).put("task", taskId).put("videos", videos.size).put("books", books.size)
            .put("viewport", JSONArray(listOf(window.decorView.width, window.decorView.height)))
            .put("hit_bounds", JSONArray(listOf(area.left, area.top, area.right, area.bottom)))
            .put("switch", JSONArray(listOf(area.centerX(), area.centerY())))
            .put("layout", layout.name).put("stereo_supported", WindowStereo.supported).put("playback", status)
            .put("converting", converting).put("bars", barsShown).put("rays", JSONArray(rays.values.map { it.onBar })).put("play_mode", playMode()).put("film", video?.name).put("depth", depth?.report()).put("mode_button", centre(modeButton)).put("depth_button", centre(depthButton))
            .put("layout_buttons", JSONArray((0 until modePanel.childCount).map { centre(modePanel.getChildAt(it)) }))
            .put("subtitle", subtitle).put("caption", captions.caption.text).put("caption_picture", captions.caption.picture != null)
            .put("subtitle_labels", JSONArray(subtitles.mapIndexed { index, track -> WindowSubtitles.label(track, index + 1, "#", Locale.ENGLISH) }))
            .put("sources", JSONArray(rail.names().map { (name, view) -> JSONArray().put(name).put(centre(view)) }))
            .put("folder_field", centre(folderField)).put("folder_rows", JSONArray((0 until folderRows.childCount).map { centre(folderRows.getChildAt(it)) }))
            .put("title", title.text).put("depth_of_trail", trail.size).put("loading", trail.lastOrNull()?.loading == true).put("notice", if (notice.isShown) noticeText.text else "")
            .put("entries", JSONArray(shown.take(40).map { it.title })).put("cards", JSONArray((0 until grid.childCount).map { centre(grid.getChildAt(it)) })).put("first_card", grid.firstVisiblePosition).put("entry_count", shown.size)
            .put("eyes", depthView().eyes).put("eye_buttons", JSONArray(eyeButtons.map(::centre)))
            .put("strength", strengthButton.text).put("strength_button", centre(strengthButton)).put("strength_bar", Rect().let { if (strengthBar.isShown && strengthBar.getGlobalVisibleRect(it)) JSONArray(listOf(it.left, it.top, it.right, it.bottom)) else JSONArray() })
            .put("subtitle_button", centre(subtitleButton)).put("subtitle_rows", JSONArray((0 until subtitleRows.childCount).map { centre(subtitleRows.getChildAt(it)) })).toString()
        if (isDestroyed || latest.getAndSet(text) != null) return // the one on its way takes this along
        loader.execute {
            runCatching { synchronized(latest) {
                val text = latest.getAndSet(null) ?: return@execute
                val file = File(filesDir, REPORT)
                file.parentFile?.mkdirs()
                val part = File(file.path + ".tmp")
                part.writeText(text)
                part.renameTo(file)
            } }
        }
    }

    companion object {
        const val FILM = "film"
        const val HOLD = "hold" // PICO opens the window twice: nothing yet, the real call follows
        private const val AGAIN = "again" // this window's own call, see WindowArrival
        const val CLOSE = "org.vrpassthroughplayer.CLOSE_WINDOW"
        private const val CUT_SECONDS = 5.0
        private const val BARS_MS = 3000L
        private const val FADE_MS = 180L
        private const val TREMBLE = 24 // dp, a ray held still
        private const val TAG = "Thru3DWindow"
        private const val SWITCH = "immersive"
        private const val RULE = "subtitle_rule" // the immersive app's settings, all of them
        private const val REPORT = "store_capture/window.json"
        private const val FILMS = "films" // in place of a folder's path
        private const val BOOKS = "books"
        private const val MARGIN = 24 // the library page, left and right
        private const val OVER_FILM = 0xF2 // so much of the sheets over a film is their own colour
    }
}
