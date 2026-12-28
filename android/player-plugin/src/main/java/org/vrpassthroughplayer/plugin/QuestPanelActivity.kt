package org.vrpassthroughplayer.plugin

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Outline
import android.graphics.PointF
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.graphics.drawable.StateListDrawable
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.SystemClock
import android.provider.Settings
import android.text.TextUtils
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
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

/** Thru3D as a Quest system window: a plain Android screen with the video list and a small player.
 *  No engine and no scene run here. */
class QuestPanelActivity : Activity() {
    private val loader = Executors.newFixedThreadPool(3) { Thread(it, "WindowLoader").apply { priority = Thread.MIN_PRIORITY } }
    private val thumbnails = object : LruCache<Any, Bitmap>(48 shl 20) { override fun sizeOf(key: Any, value: Bitmap) = value.byteCount }
    private val network = Executors.newCachedThreadPool { Thread(it, "WindowNetwork") } // a slow server holds up nothing else
    private val remote by lazy { WindowRemote(applicationContext) }
    private var videos = listOf<WindowVideo>()
    private var folders = listOf<WindowFolder>()
    private var shown = listOf<Entry>()
    /** A film, or a folder of a network source ([place], see WindowListing). */
    private class Entry(val title: String, val video: WindowVideo?, val place: JSONObject? = null, val cover: JSONObject? = null) {
        val key: Any get() = video?.takeIf { !it.remote }?.uri ?: cover?.toString() ?: title
    }
    private class Level(val title: String, val place: JSONObject) {
        var entries = listOf<Entry>()
        var next: JSONObject? = null
        var loading = false
        var error = ""
        var top = 0
    }
    private val trail = ArrayList<Level>() // the folders open in a network source; empty for the headset's own videos
    private var folder: String? = null // null: every video
    private var asked = false
    private var leaving = false

    private lateinit var library: View
    private lateinit var title: TextView
    private lateinit var up: View
    private lateinit var busy: View
    private lateinit var folderList: ListView
    private lateinit var grid: GridView
    private lateinit var notice: View
    private lateinit var noticeText: TextView
    private lateinit var noticeAction: TextView

    private lateinit var root: FrameLayout
    private lateinit var stage: View
    private lateinit var header: View
    private lateinit var controls: View
    private lateinit var filmTitle: TextView
    private lateinit var frame: PictureFrame
    private lateinit var picture: View
    private lateinit var failure: TextView
    private lateinit var playButton: ImageButton
    private lateinit var seek: SeekBar
    private lateinit var elapsed: TextView
    private lateinit var total: TextView
    private lateinit var layouts: LinearLayout
    private lateinit var captions: WindowCaptionView
    private lateinit var subtitleButton: ImageButton
    private lateinit var subtitleRows: LinearLayout
    private lateinit var subtitleList: View
    private lateinit var opening: View
    private lateinit var strengthButton: TextView
    private lateinit var strengthPanel: View
    private lateinit var strengthBar: SeekBar

    private var video: WindowVideo? = null
    private var player: WindowPlayer? = null
    private var status = JSONObject()
    private var layout = WindowLayout.FLAT
    private var layoutChosen = false
    private var converting = false // 2D to 3D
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
    private var lease = "" // the address of a network film's stream
    private var reopened = false // after its stream broke off, once
    private var reopenedAt = 0.0
    private var session = "" // of a media server's film, for its own record
    private var reportedAt = 0L
    private var reportedPaused = false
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
    private val prefs by lazy { getSharedPreferences("window", Context.MODE_PRIVATE) }

    private val audio by lazy { getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    private val focus by lazy {
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
            .setOnAudioFocusChangeListener { change -> if (change < 0 && change != AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK) setPlaying(false) }
            .build()
    }
    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = setPlaying(false)
    }
    /** The immersive app was opened without this window's button. One of them shows the film, not both. */
    private val taken = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (leaving) return // its button left the film already
            val film = if (video != null) showing()?.copy(playing = false) else last
            leaving = true
            closeVideo()
            finishAndRemoveTask()
            setResult(RESULT_OK, film?.let(::withPassed)?.json(), null)
        }
    }

    private fun t(english: String, simplified: String) = UiLanguage.tr(this, english, simplified)
    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.statusBarColor = PANEL
        window.navigationBarColor = PANEL
        library = buildLibrary()
        stage = buildPlayer().apply { visibility = View.GONE }
        root = FrameLayout(this).apply {
            setBackgroundColor(PANEL)
            addView(library)
            if (WindowSpace.ready) stage.background = null else addView(stage) // else it comes with the picture, over it
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> post { report() } }
        }
        setContentView(root)
        // From Android 16 (Space Pro) the system no longer calls onBackPressed: Back would close the window at once.
        if (Build.VERSION.SDK_INT >= 36) onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT) { @Suppress("DEPRECATION") onBackPressed() }
        listen(screenOff, Intent.ACTION_SCREEN_OFF)
        listen(taken, CLOSE)
        Log.i(TAG, "window ready task=$taskId stereo=${WindowStereo.supported}")
        if (state == null) receive(intent)
    }

    private fun listen(receiver: BroadcastReceiver, action: String) {
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(receiver, IntentFilter(action), RECEIVER_NOT_EXPORTED)
        else registerReceiver(receiver, IntentFilter(action))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val held = held
        receive(intent)
        if (visible) { if (held) begin() else openArriving() }
    }

    private fun receive(intent: Intent) {
        // Reopened from the recent apps: that film was handed over long ago.
        held = false
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        held = intent.getBooleanExtra(HOLD, false)
        val sent = intent.getStringExtra(FILM)
        if (WindowSubtitleRule.parse(sent) != null) prefs.edit().putString(RULE, sent).apply()
        arriving = WindowFilm.parse(sent)
    }

    private fun openArriving() {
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

    override fun onPause() {
        note()
        super.onPause()
    }

    // Another window beside this one takes the input focus, not the picture: only onStop pauses.
    override fun onStop() {
        visible = false
        setPlaying(false)
        note()
        super.onStop()
    }

    /** This window can be closed without its button: the immersive app then only learns where the film stopped. */
    private fun note() {
        if (leaving || !remember) return
        leave((if (video != null) showing() else last)?.copy(playing = false, open = false))
    }

    override fun onDestroy() {
        unregisterReceiver(screenOff)
        unregisterReceiver(taken)
        closeVideo()
        loader.shutdownNow()
        network.execute { remote.close() } // after the film's stream was given back
        network.shutdown()
        File(filesDir, REPORT).delete()
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (popupOpen()) closePopups() else if (video != null) closeVideo() else if (trail.size > 1) goUp() else if (trail.isNotEmpty() || folder != null) select(null) else super.onBackPressed()
    }

    override fun dispatchKeyEvent(event: KeyEvent) = filmKey(event) || super.dispatchKeyEvent(event)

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
        leave(if (video != null) showing() else last)
        try {
            if (!PicoWindow.back(this)) startActivity(Intent(Intent.ACTION_MAIN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .setClassName(packageName, "com.godot.game.GodotAppLauncher").addCategory("com.oculus.intent.category.VR"))
            closeVideo()
            finishAndRemoveTask()
        } catch (error: RuntimeException) {
            leaving = false
            Log.e(TAG, "Could not open the immersive app", error)
        }
    }

    private fun leave(film: WindowFilm?) {
        runCatching { film?.let(::withPassed)?.leave(filesDir, SystemClock.elapsedRealtime()) }.onFailure { Log.w(TAG, "film not handed over", it) }
    }

    private fun withPassed(film: WindowFilm) = film.copy(passed = passed.values.filter { it.uri != film.uri })

    /** What is on screen, as the immersive app would name it. */
    private fun showing(): WindowFilm? {
        val item = video ?: return null
        val seconds = if (target >= 0) target else status.optDouble("position", 0.0)
        val duration = status.optDouble("duration", 0.0)
        // Nothing was read yet: it is still where it came from.
        val position = if (target < 0 && duration <= 0) last?.takeIf { it.uri == item.address }?.positionMs ?: 0 else (seconds * 1000).toLong()
        val shown = subtitles.firstOrNull { it.id == subtitle }
        return WindowFilm(item.address, item.title, position, (duration * 1000).toLong(), wantsPlay,
            subtitle = if (!subtitleChosen) null else WindowSubtitleChoice(if (shown?.external == true) 0 else subtitle, shown?.source.orEmpty()),
            depth = if (convertChosen) converting else null, strength = strengthChosen)
    }

    // ---- Library -------------------------------------------------------------------------------

    private fun buildLibrary(): View {
        title = text(20f, TEXT, bold = true)
        val header = row().apply {
            setPadding(dp(20), dp(12), dp(12), dp(8))
            up = iconButton(R.drawable.window_back, t("Back", "返回")) { goUp() }.apply { visibility = View.GONE }
            addView(up)
            addView(title, LinearLayout.LayoutParams(0, dp(44), 1f))
            addView(iconButton(R.drawable.window_expand, t("Immersive mode", "沉浸模式")) { openImmersive() }.also { it.tag = SWITCH })
        }
        folderList = ListView(this).apply {
            divider = null
            selector = StateListDrawable()
            isVerticalScrollBarEnabled = false
            setPadding(dp(12), 0, dp(4), dp(12))
            clipToPadding = false
            adapter = folderAdapter
        }
        grid = GridView(this).apply {
            columnWidth = dp(224)
            numColumns = GridView.AUTO_FIT
            stretchMode = GridView.STRETCH_COLUMN_WIDTH
            horizontalSpacing = dp(12)
            verticalSpacing = dp(12)
            selector = StateListDrawable()
            setPadding(dp(8), 0, dp(20), dp(16))
            clipToPadding = false
            adapter = videoAdapter
            setOnScrollListener(object : AbsListView.OnScrollListener {
                override fun onScrollStateChanged(view: AbsListView, state: Int) {}
                override fun onScroll(view: AbsListView, first: Int, visible: Int, total: Int) {
                    val level = trail.lastOrNull() ?: return
                    if (total > 0 && first + visible >= total - visible && level.next != null && !level.loading && level.error.isEmpty()) load(level)
                }
            })
        }
        noticeText = text(18f, MUTED).apply { gravity = Gravity.CENTER }
        noticeAction = text(18f, PRIMARY_INK, bold = true).apply {
            text = t("Retry", "重试")
            gravity = Gravity.CENTER
            background = surface(ACCENT, ACCENT, 10)
            setPadding(dp(28), dp(10), dp(28), dp(10))
            setOnClickListener { trail.lastOrNull()?.let(::load) ?: askAccess() }
        }
        notice = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            visibility = View.GONE
            addView(noticeText)
            addView(noticeAction, wrap().apply { topMargin = dp(16) })
        }
        busy = spinner()
        val content = FrameLayout(this).apply { addView(grid); addView(notice); addView(busy) }
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(header)
            addView(row().apply {
                addView(folderList, LinearLayout.LayoutParams(dp(220), ViewGroup.LayoutParams.MATCH_PARENT))
                addView(content, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        }
    }

    private val permission get() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_VIDEO else Manifest.permission.READ_EXTERNAL_STORAGE
    private fun readable() = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED ||
        (Build.VERSION.SDK_INT >= 34 && checkSelfPermission(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) == PackageManager.PERMISSION_GRANTED)

    private fun refresh() {
        if (!readable()) {
            showVideos(emptyList())
            // A film brought here needs no access, and neither do the network sources: ask once the local list is in front.
            if (!asked && player == null && trail.isEmpty()) askAccess()
            return
        }
        loader.execute {
            val found = runCatching { WindowVideos.load(this) }.onFailure { Log.w(TAG, "video list failed", it) }.getOrNull() ?: return@execute
            runOnUiThread { if (!isDestroyed) showVideos(found) }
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

    private fun showVideos(found: List<WindowVideo>) {
        videos = found
        folders = WindowVideos.folders(found)
        if (folder != null && folders.none { it.path == folder }) folder = null
        if (trail.isEmpty()) showLibrary(keepPlace = true)
    }

    /** The headset's own videos, all or those of one folder. */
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
        val video = if (row.has("place")) null else WindowVideo(Uri.parse(row.getString("uri")), "", row.getString("name"), "", row.optLong("duration"), name)
        return Entry(name, video, row.optJSONObject("place"), row.optJSONObject("cover"))
    }

    /** What [trail] and [folder] stand at. */
    private fun showLibrary(keepPlace: Boolean = false) {
        val level = trail.lastOrNull()
        shown = level?.entries ?: videos.filter { folder == null || it.folder == folder }.map { Entry(it.name, it) }
        title.text = level?.title ?: folders.firstOrNull { it.path == folder }?.name ?: t("Local files", "本地文件")
        up.visibility = if (trail.size > 1) View.VISIBLE else View.GONE
        folderAdapter.notifyDataSetChanged()
        videoAdapter.notifyDataSetChanged()
        if (!keepPlace) grid.setSelection(level?.top ?: 0)
        busy.visibility = if (level != null && level.loading && shown.isEmpty()) View.VISIBLE else View.GONE
        val access = level != null || readable()
        notice.visibility = if (shown.isEmpty() && level?.loading != true) View.VISIBLE else View.GONE
        noticeText.text = when {
            !access -> t("Video access needed", "需要视频访问权限")
            level?.error == "login" -> t("Sign in again in immersive mode", "请在沉浸模式中重新登录")
            !level?.error.isNullOrEmpty() -> t("Server unavailable", "服务器不可用")
            trail.size == 1 -> t("Add it in immersive mode first", "请先在沉浸模式中添加")
            else -> t("No media found", "没有找到媒体文件")
        }
        noticeAction.visibility = if (!access || level != null && (level.error.isNotEmpty() || trail.size == 1)) View.VISIBLE else View.GONE
        report()
    }

    private enum class Source(val id: String, val english: String, val simplified: String) {
        SMB("smb", "SMB", "SMB"), DLNA("dlna", "DLNA", "DLNA"), CLOUD("cloud", "Cloud drives", "网盘"), SERVER("server", "Media servers", "媒体服务器")
    }

    /** The headset's videos and the network sources, then the headset's folders while its videos are open. */
    private val folderAdapter = object : BaseAdapter() {
        private fun own() = if (trail.isEmpty()) folders.size else 0
        override fun getCount() = 1 + own() + Source.entries.size
        override fun getItem(position: Int) = position
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, old: View?, parent: ViewGroup): View {
            val view = old as? TextView ?: text(18f, TEXT).apply {
                compoundDrawablePadding = dp(10)
                layoutParams = AbsListView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(48))
            }
            val item = folders.getOrNull(position - 1 - Source.entries.size)?.takeIf { own() > 0 }
            val source = Source.entries.getOrNull(position - 1)
            val current = if (source != null) trail.firstOrNull()?.place?.optString("source") == source.id else trail.isEmpty() && item?.path == folder
            view.setPadding(dp(12), 0, dp(12), 0)
            view.text = if (source != null) t(source.english, source.simplified) else item?.name ?: t("Local files", "本地文件")
            view.background = surface(if (current) SELECTED else Color.TRANSPARENT, if (current) SELECTED else TILE, 10)
            view.setCompoundDrawablesRelative(getDrawable(if (source != null) R.drawable.window_network else if (item == null) R.drawable.window_video else R.drawable.window_folder)?.apply {
                setBounds(0, 0, dp(22), dp(22))
                setTint(if (current) ACCENT else MUTED)
            }, null, null, null)
            view.tooltipText = item?.path
            // On the item itself: only a clickable view lights up under the pointer.
            view.setOnClickListener { if (source != null) openSource(source) else select(item?.path) }
            return view
        }
    }

    private class Card(val picture: ImageView, val length: TextView, val name: TextView) { var key: Any? = null }

    private val videoAdapter = object : BaseAdapter() {
        override fun getCount() = shown.size
        override fun getItem(position: Int) = shown[position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, old: View?, parent: ViewGroup): View {
            val view = old ?: buildCard()
            val card = view.tag as Card
            val item = shown[position]
            val film = item.video
            card.name.text = item.title
            view.tooltipText = item.title
            view.setOnClickListener { if (film != null) openListed(film) else item.place?.let { enter(Level(item.title, it)) } }
            card.length.text = WindowVideos.clock((film?.durationMs ?: 0) / 1000.0)
            card.length.visibility = if ((film?.durationMs ?: 0) > 0) View.VISIBLE else View.GONE
            if (card.key != item.key) {
                card.key = item.key
                val ready = thumbnails[item.key]
                show(card, ready, film == null)
                if (ready == null && (item.cover != null || film?.remote == false)) (if (film?.remote == false) loader else network).execute {
                    if (card.key != item.key) return@execute // scrolled away before its turn
                    val made = runCatching {
                        if (item.cover != null) remote.cover(item.cover) else WindowStereo.oneEye(film!!.name, contentResolver.loadThumbnail(film.uri, Size(480, 270), null))
                    }.getOrNull() ?: return@execute
                    thumbnails.put(item.key, made)
                    runOnUiThread { if (card.key == item.key) show(card, made, film == null) }
                }
            }
            return view
        }
    }

    private fun show(card: Card, thumbnail: Bitmap?, container: Boolean) {
        if (thumbnail != null) {
            card.picture.imageTintList = null
            card.picture.scaleType = ImageView.ScaleType.CENTER_CROP
            card.picture.setImageBitmap(thumbnail)
        } else {
            card.picture.imageTintList = ColorStateList.valueOf(MUTED)
            card.picture.scaleType = ImageView.ScaleType.CENTER
            card.picture.setImageResource(if (container) R.drawable.window_folder else R.drawable.window_video)
        }
    }

    private fun buildCard(): View {
        val picture = ImageView(this).apply { setBackgroundColor(DISABLED) }
        val length = text(14f, Color.WHITE).apply {
            background = GradientDrawable().apply { setColor(0xB0000000.toInt()); cornerRadius = dp(5).toFloat() }
            setPadding(dp(6), dp(1), dp(6), dp(2))
        }
        val name = text(16f, TEXT).apply { setPadding(dp(10), dp(8), dp(10), dp(10)) }
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = surface(TILE, HOVER, 12)
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) = outline.setRoundRect(0, 0, view.width, view.height, dp(12).toFloat())
            }
            clipToOutline = true
            addView(object : FrameLayout(this@QuestPanelActivity) {
                override fun onMeasure(width: Int, height: Int) =
                    super.onMeasure(width, MeasureSpec.makeMeasureSpec(MeasureSpec.getSize(width) * 9 / 16, MeasureSpec.EXACTLY))
            }.apply {
                addView(picture)
                addView(length, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply { setMargins(0, 0, dp(6), dp(6)) })
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(name)
            tag = Card(picture, length, name)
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
        filmTitle = text(18f, TEXT, bold = true)
        header = row().apply {
            setBackgroundColor(BAR)
            isClickable = true
            setPadding(dp(8), dp(8), dp(12), dp(8))
            addView(iconButton(R.drawable.window_back, t("Back", "返回")) { closeVideo() })
            addView(filmTitle, LinearLayout.LayoutParams(0, dp(44), 1f).apply { marginStart = dp(8) })
            addView(iconButton(R.drawable.window_expand, t("Immersive mode", "沉浸模式")) { openImmersive() }.also { it.tag = SWITCH })
        }
        failure = text(18f, TEXT).apply { gravity = Gravity.CENTER; visibility = View.GONE }
        captions = WindowCaptionView(this).apply { addOnLayoutChangeListener { view, _, _, _, _, _, _, _, _ -> player?.canvas(view.width, view.height) } }
        subtitleRows = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(6), dp(6), dp(6), dp(6)) }
        subtitleList = ScrollView(this).apply {
            background = GradientDrawable().apply { setColor(TILE); cornerRadius = dp(12).toFloat() }
            isClickable = true
            visibility = View.GONE
            addView(subtitleRows)
        }
        strengthBar = SeekBar(this).apply {
            min = 5
            max = 250
            progressTintList = ColorStateList.valueOf(ACCENT)
            thumbTintList = ColorStateList.valueOf(ACCENT)
            progressBackgroundTintList = ColorStateList.valueOf(MUTED)
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onStartTrackingTouch(bar: SeekBar) {}
                override fun onProgressChanged(bar: SeekBar, value: Int, user: Boolean) { if (user) setStrength(value / 100f) }
                override fun onStopTrackingTouch(bar: SeekBar) = keepStrength()
            })
        }
        strengthPanel = row().apply {
            background = GradientDrawable().apply { setColor(TILE); cornerRadius = dp(12).toFloat() }
            isClickable = true
            visibility = View.GONE
            setPadding(dp(18), dp(8), dp(14), dp(8))
            addView(text(16f, TEXT).apply { text = t("3D strength", "3D强度") })
            addView(strengthBar, LinearLayout.LayoutParams(0, dp(44), 1f))
        }
        opening = spinner().apply { visibility = View.GONE }
        frame = PictureFrame(this).apply {
            cover = captions
            addView(captions, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            addView(failure, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            addView(opening)
            addView(strengthPanel, FrameLayout.LayoutParams(dp(440), ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply { setMargins(0, dp(12), dp(12), dp(CONTROLS + 12)) })
            addView(subtitleList, FrameLayout.LayoutParams(dp(340), ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply { setMargins(0, dp(HEADER + 12), dp(12), dp(CONTROLS + 12)) })
            setOnClickListener { if (popupOpen()) closePopups() else if (!pressedBare) setPlaying(!wantsPlay) }
        }
        playButton = iconButton(R.drawable.window_play, t("Play", "播放")) { setPlaying(!wantsPlay) }.apply {
            background = surface(ACCENT, ACCENT, 26)
            imageTintList = ColorStateList.valueOf(PRIMARY_INK)
            layoutParams = LinearLayout.LayoutParams(dp(52), dp(52)).apply { marginStart = dp(4); marginEnd = dp(4) }
        }
        elapsed = text(16f, TEXT).apply { gravity = Gravity.CENTER; minWidth = dp(64) }
        total = text(16f, MUTED).apply { gravity = Gravity.CENTER; minWidth = dp(64) }
        seek = SeekBar(this).apply {
            max = 0
            progressTintList = ColorStateList.valueOf(ACCENT)
            thumbTintList = ColorStateList.valueOf(ACCENT)
            progressBackgroundTintList = ColorStateList.valueOf(MUTED)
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
        subtitleButton = iconButton(R.drawable.window_subtitles, t("Subtitles", "字幕")) { strengthPanel.visibility = View.GONE; showSubtitleList(subtitleList.visibility != View.VISIBLE) }.apply { visibility = View.GONE }
        layouts = row().apply {
            background = GradientDrawable().apply { setColor(TILE); cornerRadius = dp(10).toFloat() }
            setPadding(dp(3), dp(3), dp(3), dp(3))
            visibility = if (WindowStereo.supported) View.VISIBLE else View.GONE
            for ((index, label) in listOf("2D", t("2D to 3D", "2D转3D"), t("3D SBS", "3D左右"), t("3D TB", "3D上下")).withIndex()) {
                addView(text(16f, TEXT).apply {
                    text = label
                    gravity = Gravity.CENTER
                    setPadding(dp(12), 0, dp(12), 0)
                    isClickable = true
                    setOnClickListener { layoutChosen = true; convertChosen = true; half = null; setLayout(WindowLayout.entries[if (index == 0) 0 else index - 1], index == 1) }
                }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(40)))
            }
        }
        strengthButton = text(16f, TEXT).apply {
            gravity = Gravity.CENTER
            minWidth = dp(64)
            background = surface(Color.TRANSPARENT, HOVER, 10)
            setPadding(dp(8), 0, dp(8), 0)
            visibility = View.GONE
            label(this, t("3D strength", "3D强度"))
            setOnClickListener {
                showSubtitleList(false)
                strengthPanel.visibility = if (strengthPanel.visibility == View.VISIBLE) View.GONE else View.VISIBLE
                report()
            }
        }
        controls = row().apply {
            setBackgroundColor(BAR)
            isClickable = true
            setPadding(dp(12), dp(8), dp(16), dp(10))
            addView(iconButton(R.drawable.window_back_10, t("Back 10 seconds", "后退10秒")) { step(-10.0) })
            addView(playButton)
            addView(iconButton(R.drawable.window_forward_10, t("Forward 10 seconds", "前进10秒")) { step(10.0) })
            addView(elapsed)
            addView(seek, LinearLayout.LayoutParams(0, dp(44), 1f))
            addView(total)
            addView(subtitleButton)
            addView(layouts, wrap().apply { marginStart = dp(8) })
            addView(strengthButton, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(44)).apply { marginStart = dp(4) })
        }
        // Over the picture: it keeps its size and its surface when they come and go.
        return Stage().apply {
            setBackgroundColor(Color.BLACK)
            isClickable = true
            addView(frame)
            addView(header, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(HEADER), Gravity.TOP))
            addView(controls, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(CONTROLS), Gravity.BOTTOM))
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> liftCaptions() }
        }
    }

    /** Over a PICO OS 6 picture it is a window of its own: what is done to it does not pass the activity. */
    private inner class Stage : FrameLayout(this@QuestPanelActivity) {
        private val back by lazy { android.window.OnBackInvokedCallback { @Suppress("DEPRECATION") onBackPressed() } }
        private var backs: android.window.OnBackInvokedDispatcher? = null
        override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
            if (WindowSpace.ready) noticeRay(event)
            return super.dispatchGenericMotionEvent(event)
        }
        override fun dispatchTouchEvent(event: MotionEvent): Boolean {
            if (WindowSpace.ready) {
                if (event.actionMasked == MotionEvent.ACTION_DOWN) pressedBare = !barsShown
                noticePress()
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
        return super.dispatchGenericMotionEvent(event)
    }
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        noticePress()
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
                ray.onBar = barsShown && listOf(header, controls).any { bar -> Rect().let { bar.getGlobalVisibleRect(it) && it.contains(event.x.toInt(), event.y.toInt()) } }
                if (!came && !ray.onBar && kotlin.math.hypot(event.x - ray.at.x, event.y - ray.at.y) <= dp(TREMBLE)) return
                ray.at.set(event.x, event.y)
                wakeBars()
            }
        }
    }

    private fun barsNeeded() = !wantsPlay || status.optString("state") != "playing" || rays.values.any { it.onBar } || dragging || popupOpen()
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
        liftCaptions()
    }
    /** Lines at the bottom of the picture stay readable above the bar. */
    private fun liftCaptions() {
        val hidden = if (barsShown) frame.top + captions.bottom - controls.top else 0
        captions.translationY = -hidden.coerceAtLeast(0).toFloat()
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
        strengthChosen = null
        reopened = false
        session = if (item.address.startsWith("medialib://") && remember) SystemClock.elapsedRealtimeNanos().toString() else ""
        reportedAt = 0
        target = -1.0
        filmTitle.text = item.title
        failure.visibility = View.GONE
        seek.max = 0
        seek.progress = 0
        elapsed.text = WindowVideos.clock(0.0)
        total.text = WindowVideos.clock(item.durationMs / 1000.0)
        frame.aspect = 16.0 / 9
        val start = (from?.positionMs ?: 0) / 1000.0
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
        val film = WindowPlayer(applicationContext, start, sound, pairing, beside, { if (files === beside) update(item, it) }) { if (video === item) captions.caption = it }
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
        if (url.isNotEmpty()) network.execute { remote.release(listOf(url)) }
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
        val seen = video?.let { item -> status.takeIf { session.isNotEmpty() && it.optDouble("duration", 0.0) > 0 }?.let { seen(item, it).apply { last?.let { at -> put("position_ms", at.positionMs) } } } }
        // Before the decoder closes: over there the film may be going on by then.
        session.takeIf { it.isNotEmpty() }?.let { token -> network.execute {
            seen?.let(remote::watched)
            remote.watched(JSONObject().put("action", "stop").put("token", token))
        } }
        session = ""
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
        closePopups()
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
        label(playButton, if (wantsPlay) t("Pause", "暂停") else t("Play", "播放"))
        if (wantsPlay) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun aim(seconds: Double) {
        target = seconds
        targetUntil = System.nanoTime() + 5_000_000_000L
        seek.progress = (seconds * 1000).toInt()
        elapsed.text = WindowVideos.clock(seconds)
    }

    private fun step(seconds: Double) { player?.step(seconds) }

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
        for (index in 0 until layouts.childCount) (layouts.getChildAt(index) as TextView).apply {
            val current = index == if (converting) 1 else this@QuestPanelActivity.layout.ordinal.let { if (it == 0) 0 else it + 1 }
            background = surface(if (current) SELECTED else Color.TRANSPARENT, if (current) SELECTED else HOVER, 8)
            setTextColor(if (current) ACCENT else TEXT)
            isSelected = current
        }
        strengthButton.visibility = if (converting) View.VISIBLE else View.GONE
        if (!converting) strengthPanel.visibility = View.GONE
        syncStrength()
        fitPicture()
    }

    private fun depthView() = WindowDepthView.parse(prefs.getString(RULE, null)) ?: WindowDepthView()
    private fun syncStrength() {
        val percent = ((strengthChosen ?: depthView().strength) * 100).roundToInt()
        strengthBar.progress = percent
        strengthButton.text = "$percent%"
    }
    private fun setStrength(value: Float) {
        strengthChosen = value
        strengthButton.text = "${(value * 100).roundToInt()}%"
        depth?.strength(value)
    }
    /** For the films opened here later, too; the immersive app takes it over with this one. */
    private fun keepStrength() {
        val chosen = strengthChosen ?: return
        val rule = runCatching { JSONObject(prefs.getString(RULE, null).orEmpty()) }.getOrNull() ?: return
        rule.optJSONObject("depth_view")?.put("strength", chosen.toDouble()) ?: return
        prefs.edit().putString(RULE, rule.toString()).apply()
    }

    private fun popupOpen() = subtitleList.visibility == View.VISIBLE || strengthPanel.visibility == View.VISIBLE
    private fun closePopups() {
        strengthPanel.visibility = View.GONE
        showSubtitleList(false)
    }

    /** Subtitle files are no media: without this access the system does not even list them. */
    private fun allFiles() = LocalStoragePermissions.allFiles(Build.VERSION.SDK_INT, Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager(), true, readable())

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
        subtitleButton.imageTintList = ColorStateList.valueOf(if (subtitle > 0) ACCENT else TEXT)
        if (subtitleList.visibility == View.VISIBLE) showSubtitleList(true)
    }

    private fun showSubtitleList(open: Boolean) {
        subtitleList.visibility = if (open) View.VISIBLE else View.GONE
        subtitleRows.removeAllViews()
        if (!open) return
        fun add(name: String, current: Boolean, action: () -> Unit) = subtitleRows.addView(text(18f, if (current) ACCENT else TEXT).apply {
            text = name
            tooltipText = name
            setPadding(dp(14), 0, dp(14), 0)
            background = surface(if (current) SELECTED else Color.TRANSPARENT, if (current) SELECTED else HOVER, 10)
            isSelected = current
            setOnClickListener { showSubtitleList(false); action() }
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(48)))
        add(t("Off", "关"), subtitle == 0) { subtitleChosen = true; showSubtitle(0) }
        val locale = Locale.forLanguageTag(language())
        for ((index, track) in subtitles.withIndex())
            add(WindowSubtitles.label(track, index + 1, t("Subtitles", "字幕"), locale), track.id == subtitle) { subtitleChosen = true; showSubtitle(track.id) }
        if (!subtitleAccess) add(t("Allow access to all files", "允许访问全部文件"), false) {
            LocalStoragePermissions.openSettings(Build.VERSION.SDK_INT) { action ->
                startActivity(Intent(action).apply { if (action != Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION) data = Uri.fromParts("package", packageName, null) })
            }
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
        watched(item, next, state)
        if (state == "failed") {
            failure.text = if (next.optString("reason") == "login") t("Sign in again in immersive mode", "请在沉浸模式中重新登录") else t("Playback failed", "播放失败")
            failure.visibility = View.VISIBLE
            if (wantsPlay) setPlaying(false)
        }
        if (state == "ended" && before.optString("state") != "ended" && wantsPlay && !advance()) setPlaying(false)
        if (video !== item) return
        val duration = next.optDouble("duration", 0.0)
        val position = next.optDouble("position", 0.0)
        if (reopened && state == "playing" && position > reopenedAt + 10) reopened = false // well again: a later break counts anew
        if (duration > 0) {
            seek.max = (duration * 1000).toInt()
            total.text = WindowVideos.clock(duration)
        }
        // A seek reports the old position until it lands; hold the thumb where the user put it.
        if (target >= 0 && (kotlin.math.abs(position - target) < 1.0 || !next.optBoolean("buffering") && kotlin.math.abs(position - before.optDouble("position")) > 1.0 ||
                System.nanoTime() > targetUntil)) target = -1.0
        if (!dragging && target < 0 && state != "loading") {
            seek.progress = (position * 1000).toInt()
            elapsed.text = WindowVideos.clock(position)
        }
        report()
    }

    /** Every ten seconds, and when it stops or goes on: the server then offers to resume the film on other devices. */
    private fun watched(item: WindowVideo, next: JSONObject, state: String) {
        if (session.isEmpty() || state !in setOf("playing", "paused", "ended") || target >= 0 || next.optBoolean("buffering")) return
        val now = SystemClock.elapsedRealtime()
        if (now - reportedAt < 10_000 && reportedPaused == !wantsPlay) return
        reportedAt = now
        reportedPaused = !wantsPlay
        val request = seen(item, next)
        network.execute { remote.watched(request) }
    }

    private fun seen(item: WindowVideo, next: JSONObject): JSONObject = JSONObject().put("action", "state").put("token", session).put("uri", item.address)
            .put("position_ms", (next.optDouble("position", 0.0) * 1000).toLong()).put("paused", !wantsPlay).put("can_seek", true)

    // ---- Shared drawing ------------------------------------------------------------------------

    private fun row() = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    private fun wrap() = LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)

    private fun spinner() = ProgressBar(this).apply {
        indeterminateTintList = ColorStateList.valueOf(ACCENT)
        layoutParams = FrameLayout.LayoutParams(dp(56), dp(56), Gravity.CENTER)
    }

    private fun text(size: Float, color: Int, bold: Boolean = false) = TextView(this).apply {
        textSize = size
        setTextColor(color)
        gravity = Gravity.CENTER_VERTICAL
        maxLines = 1
        ellipsize = TextUtils.TruncateAt.END
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    private fun surface(color: Int, hover: Int, radius: Int): RippleDrawable {
        fun shape(fill: Int) = GradientDrawable().apply { setColor(fill); cornerRadius = dp(radius).toFloat() }
        return RippleDrawable(ColorStateList.valueOf(0x40FFFFFF), StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_hovered), shape(hover))
            addState(intArrayOf(android.R.attr.state_focused), shape(hover))
            addState(intArrayOf(), shape(color))
        }, shape(Color.WHITE))
    }

    private fun iconButton(icon: Int, name: String, action: () -> Unit) = ImageButton(this).apply {
        setImageResource(icon)
        imageTintList = ColorStateList.valueOf(TEXT)
        scaleType = ImageView.ScaleType.FIT_CENTER
        setPadding(dp(10), dp(10), dp(10), dp(10))
        background = surface(Color.TRANSPARENT, HOVER, 10)
        layoutParams = LinearLayout.LayoutParams(dp(44), dp(44))
        label(this, name)
        setOnClickListener { action() }
    }

    private fun label(view: View, name: String) {
        view.contentDescription = name
        view.tooltipText = name
    }

    private fun centre(view: View): JSONArray = Rect().let { area ->
        if (view.isShown && view.getGlobalVisibleRect(area)) JSONArray(listOf(area.centerX(), area.centerY())) else JSONArray()
    }

    /** For tools/Test-QuestHybridDevice.py: what is on screen and where its switch is. */
    private val writing = AtomicBoolean()
    private fun report() {
        if (!BuildConfig.DEBUG) return
        val button = (if (video != null) stage else library).findViewWithTag<View>(SWITCH) ?: return
        val area = Rect()
        if (!button.getGlobalVisibleRect(area)) return
        val text = JSONObject().put("page", if (video != null) "player" else "library").put("task", taskId).put("videos", videos.size)
            .put("viewport", JSONArray(listOf(window.decorView.width, window.decorView.height)))
            .put("hit_bounds", JSONArray(listOf(area.left, area.top, area.right, area.bottom)))
            .put("switch", JSONArray(listOf(area.centerX(), area.centerY())))
            .put("layout", layout.name).put("stereo_supported", WindowStereo.supported).put("playback", status)
            .put("converting", converting).put("bars", barsShown).put("rays", JSONArray(rays.values.map { it.onBar })).put("play_mode", playMode()).put("film", video?.name).put("depth", depth?.report()).put("layout_buttons", JSONArray((0 until layouts.childCount).map { centre(layouts.getChildAt(it)) }))
            .put("subtitle", subtitle).put("caption", captions.caption.text).put("caption_picture", captions.caption.picture != null)
            .put("subtitle_labels", JSONArray(subtitles.mapIndexed { index, track -> WindowSubtitles.label(track, index + 1, "#", Locale.ENGLISH) }))
            .put("sources", JSONArray((0 until folderList.childCount).map { JSONArray().put((folderList.getChildAt(it) as TextView).text).put(centre(folderList.getChildAt(it))) }))
            .put("title", title.text).put("depth_of_trail", trail.size).put("loading", trail.lastOrNull()?.loading == true).put("notice", if (notice.isShown) noticeText.text else "")
            .put("entries", JSONArray(shown.take(40).map { it.title })).put("cards", JSONArray((0 until grid.childCount).map { centre(grid.getChildAt(it)) })).put("first_card", grid.firstVisiblePosition).put("entry_count", shown.size)
            .put("strength", strengthButton.text).put("strength_button", centre(strengthButton)).put("strength_bar", Rect().let { if (strengthBar.isShown && strengthBar.getGlobalVisibleRect(it)) JSONArray(listOf(it.left, it.top, it.right, it.bottom)) else JSONArray() })
            .put("subtitle_button", centre(subtitleButton)).put("subtitle_rows", JSONArray((0 until subtitleRows.childCount).map { centre(subtitleRows.getChildAt(it)) })).toString()
        if (isDestroyed || !writing.compareAndSet(false, true)) return
        loader.execute {
            runCatching {
                val file = File(filesDir, REPORT)
                file.parentFile?.mkdirs()
                val part = File(file.path + ".tmp")
                part.writeText(text)
                part.renameTo(file)
            }
            writing.set(false)
        }
    }

    companion object {
        const val FILM = "film"
        const val HOLD = "hold" // PICO opens the window twice: nothing yet, the real call follows
        const val CLOSE = "org.vrpassthroughplayer.CLOSE_WINDOW"
        private const val CUT_SECONDS = 5.0
        private const val BARS_MS = 3000L
        private const val FADE_MS = 180L
        private const val TREMBLE = 24 // dp, a ray held still
        private const val HEADER = 60
        private const val CONTROLS = 70
        private const val TAG = "Thru3DWindow"
        private const val SWITCH = "immersive"
        private const val RULE = "subtitle_rule" // the immersive app's settings, all of them
        private const val REPORT = "store_capture/window.json"
        // ui_theme.gd ORIGINAL (Obsidian black).
        private const val PANEL = 0xFF111318.toInt()
        private const val BAR = 0xE6111318.toInt()
        private const val TILE = 0xFF1B1F26.toInt()
        private const val ACCENT = 0xFF8AEDC4.toInt()
        private const val MUTED = 0xFF8F9EB0.toInt()
        private const val TEXT = 0xFFEDF2FA.toInt()
        private const val PRIMARY_INK = 0xFF0B1A16.toInt()
        private const val SELECTED = 0xFF294F45.toInt()
        private const val HOVER = 0xFF3B6E61.toInt()
        private const val DISABLED = 0xFF16181D.toInt()
    }
}
