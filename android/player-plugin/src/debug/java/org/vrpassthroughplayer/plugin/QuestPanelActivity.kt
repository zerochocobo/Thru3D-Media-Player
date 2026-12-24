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
import android.view.KeyEvent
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
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Thru3D as a Quest system window: a plain Android screen with the video list and a small player.
 *  No engine and no scene run here. */
class QuestPanelActivity : Activity() {
    private val loader = Executors.newFixedThreadPool(3) { Thread(it, "WindowLoader").apply { priority = Thread.MIN_PRIORITY } }
    private val thumbnails = object : LruCache<Uri, Bitmap>(48 shl 20) { override fun sizeOf(key: Uri, value: Bitmap) = value.byteCount }
    private var videos = listOf<WindowVideo>()
    private var folders = listOf<WindowFolder>()
    private var shown = listOf<WindowVideo>()
    private var folder: String? = null // null: every video
    private var asked = false
    private var leaving = false

    private lateinit var library: View
    private lateinit var title: TextView
    private lateinit var folderList: ListView
    private lateinit var grid: GridView
    private lateinit var notice: View
    private lateinit var noticeText: TextView
    private lateinit var noticeAction: TextView

    private lateinit var stage: LinearLayout
    private lateinit var filmTitle: TextView
    private lateinit var frame: PictureFrame
    private lateinit var picture: SurfaceView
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
    private var remember = true
    private var files: WindowSubtitleFiles? = null
    private var subtitles = listOf<WindowSubtitle>()
    private var subtitle = 0 // the track shown, 0 for none
    private var subtitleCarried: WindowSubtitleChoice? = null // from the immersive app, until its track is found
    private var subtitleChosen = false // here, by the user: the immersive app then shows the same
    private var subtitleAccess = false // subtitle files beside the videos were readable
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
            setResult(RESULT_OK, film?.json(), null)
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
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(PANEL)
            addView(library)
            addView(stage)
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> post { report() } }
        })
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
        receive(intent)
        if (visible) openArriving()
    }

    private fun receive(intent: Intent) {
        // Reopened from the recent apps: that film was handed over long ago.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val sent = intent.getStringExtra(FILM)
        if (WindowSubtitleRule.parse(sent) != null) prefs.edit().putString(RULE, sent).apply()
        arriving = WindowFilm.parse(sent)
    }

    private fun openArriving() {
        val film = arriving ?: return
        arriving = null
        remember = film.remember
        val path = Uri.parse(film.uri).path ?: return
        openVideo(WindowVideo(Uri.parse(film.uri), path, film.name, path.substringBeforeLast('/'), film.durationMs), film)
    }

    override fun onStart() {
        super.onStart()
        visible = true
        openArriving()
        // Back from the system's settings with the access: the files beside this film can be read now.
        if (player != null && !subtitleAccess && allFiles()) { subtitleAccess = true; player?.findSubtitles() }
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
        File(filesDir, REPORT).delete()
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (subtitleList.visibility == View.VISIBLE) showSubtitleList(false) else if (video != null) closeVideo() else if (folder != null) select(null) else super.onBackPressed()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (video == null) return super.dispatchKeyEvent(event)
        val action: () -> Unit = when (event.keyCode) {
            KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> ({ setPlaying(!wantsPlay) })
            KeyEvent.KEYCODE_MEDIA_PLAY -> ({ setPlaying(true) })
            KeyEvent.KEYCODE_MEDIA_PAUSE -> ({ setPlaying(false) })
            KeyEvent.KEYCODE_DPAD_LEFT -> ({ step(-10.0) })
            KeyEvent.KEYCODE_DPAD_RIGHT -> ({ step(10.0) })
            else -> return super.dispatchKeyEvent(event)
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
            startActivity(Intent(Intent.ACTION_MAIN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .setClassName(packageName, "com.godot.game.GodotAppLauncher").addCategory("com.oculus.intent.category.VR"))
            closeVideo()
            finishAndRemoveTask()
        } catch (error: RuntimeException) {
            leaving = false
            Log.e(TAG, "Could not open the immersive app", error)
        }
    }

    private fun leave(film: WindowFilm?) {
        runCatching { film?.leave(filesDir, SystemClock.elapsedRealtime()) }.onFailure { Log.w(TAG, "film not handed over", it) }
    }

    /** What is on screen, as the immersive app would name it. */
    private fun showing(): WindowFilm? {
        val item = video ?: return null
        val seconds = if (target >= 0) target else status.optDouble("position", 0.0)
        val duration = status.optDouble("duration", 0.0)
        // Nothing was read yet: it is still where it came from.
        val position = if (target < 0 && duration <= 0) last?.takeIf { it.uri == item.address }?.positionMs ?: 0 else (seconds * 1000).toLong()
        val shown = subtitles.firstOrNull { it.id == subtitle }
        return WindowFilm(item.address, item.name, position, (duration * 1000).toLong(), wantsPlay,
            subtitle = if (!subtitleChosen) null else WindowSubtitleChoice(if (shown?.external == true) 0 else subtitle, shown?.source.orEmpty()),
            depth = if (convertChosen) converting else null)
    }

    // ---- Library -------------------------------------------------------------------------------

    private fun buildLibrary(): View {
        title = text(20f, TEXT, bold = true)
        val header = row().apply {
            setPadding(dp(20), dp(12), dp(12), dp(8))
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
        }
        noticeText = text(18f, MUTED).apply { gravity = Gravity.CENTER }
        noticeAction = text(18f, PRIMARY_INK, bold = true).apply {
            text = t("Retry", "重试")
            gravity = Gravity.CENTER
            background = surface(ACCENT, ACCENT, 10)
            setPadding(dp(28), dp(10), dp(28), dp(10))
            setOnClickListener { askAccess() }
        }
        notice = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            visibility = View.GONE
            addView(noticeText)
            addView(noticeAction, wrap().apply { topMargin = dp(16) })
        }
        val content = FrameLayout(this).apply { addView(grid); addView(notice) }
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
            if (!asked) askAccess()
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
        select(folder?.takeIf { path -> folders.any { it.path == path } }, keepPlace = true)
        val allowed = readable()
        notice.visibility = if (found.isEmpty()) View.VISIBLE else View.GONE
        noticeText.text = if (allowed) t("No media found", "没有找到媒体文件") else t("Video access needed", "需要视频访问权限")
        noticeAction.visibility = if (allowed) View.GONE else View.VISIBLE
        report()
    }

    private fun select(path: String?, keepPlace: Boolean = false) {
        folder = path
        shown = if (path == null) videos else videos.filter { it.folder == path }
        title.text = folders.firstOrNull { it.path == path }?.name ?: t("Local files", "本地文件")
        folderAdapter.notifyDataSetChanged()
        videoAdapter.notifyDataSetChanged()
        if (!keepPlace) grid.setSelection(0)
    }

    private val folderAdapter = object : BaseAdapter() {
        override fun getCount() = folders.size + 1
        override fun getItem(position: Int) = position
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, old: View?, parent: ViewGroup): View {
            val view = old as? TextView ?: text(18f, TEXT).apply {
                setPadding(dp(12), 0, dp(12), 0)
                compoundDrawablePadding = dp(10)
                layoutParams = AbsListView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(48))
            }
            val item = if (position == 0) null else folders[position - 1]
            val current = item?.path == folder
            view.text = item?.name ?: t("All", "全部")
            view.background = surface(if (current) SELECTED else Color.TRANSPARENT, if (current) SELECTED else TILE, 10)
            view.setCompoundDrawablesRelative(getDrawable(if (item == null) R.drawable.window_video else R.drawable.window_folder)?.apply {
                setBounds(0, 0, dp(22), dp(22))
                setTint(if (current) ACCENT else MUTED)
            }, null, null, null)
            view.tooltipText = item?.path
            // On the item itself: only a clickable view lights up under the pointer.
            view.setOnClickListener { select(item?.path) }
            return view
        }
    }

    private class Card(val picture: ImageView, val length: TextView, val name: TextView) { var uri: Uri? = null }

    private val videoAdapter = object : BaseAdapter() {
        override fun getCount() = shown.size
        override fun getItem(position: Int) = shown[position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, old: View?, parent: ViewGroup): View {
            val view = old ?: buildCard()
            val card = view.tag as Card
            val item = shown[position]
            card.name.text = item.name
            view.tooltipText = item.name
            view.setOnClickListener { openVideo(item) }
            card.length.text = WindowVideos.clock(item.durationMs / 1000.0)
            card.length.visibility = if (item.durationMs > 0) View.VISIBLE else View.GONE
            if (card.uri != item.uri) {
                card.uri = item.uri
                val ready = thumbnails[item.uri]
                show(card, ready)
                if (ready == null) loader.execute {
                    if (card.uri != item.uri) return@execute // scrolled away before its turn
                    val made = runCatching { WindowStereo.oneEye(item.name, contentResolver.loadThumbnail(item.uri, Size(480, 270), null)) }.getOrNull() ?: return@execute
                    thumbnails.put(item.uri, made)
                    runOnUiThread { if (card.uri == item.uri) show(card, made) }
                }
            }
            return view
        }
    }

    private fun show(card: Card, thumbnail: Bitmap?) {
        if (thumbnail != null) {
            card.picture.imageTintList = null
            card.picture.scaleType = ImageView.ScaleType.CENTER_CROP
            card.picture.setImageBitmap(thumbnail)
        } else {
            card.picture.imageTintList = ColorStateList.valueOf(MUTED)
            card.picture.scaleType = ImageView.ScaleType.CENTER
            card.picture.setImageResource(R.drawable.window_video)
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
        override fun onMeasure(widthSpec: Int, heightSpec: Int) {
            val width = MeasureSpec.getSize(widthSpec)
            val height = MeasureSpec.getSize(heightSpec)
            setMeasuredDimension(width, height)
            val fitted = minOf(width.toDouble(), height * aspect)
            val picture = getChildAt(0) as? SurfaceView
            for (index in 0 until childCount) {
                val child = getChildAt(index)
                if (child === picture || child === cover) child.measure(MeasureSpec.makeMeasureSpec(fitted.toInt().coerceAtLeast(2), MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec((fitted / aspect).toInt().coerceAtLeast(2), MeasureSpec.EXACTLY))
                else measureChildWithMargins(child, widthSpec, 0, heightSpec, 0)
            }
        }
    }

    private fun buildPlayer(): LinearLayout {
        filmTitle = text(18f, TEXT, bold = true)
        val header = row().apply {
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
        frame = PictureFrame(this).apply {
            setBackgroundColor(Color.BLACK)
            cover = captions
            addView(captions, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            addView(failure, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            addView(subtitleList, FrameLayout.LayoutParams(dp(340), ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply { setMargins(0, dp(12), dp(12), dp(12)) })
            setOnClickListener { if (subtitleList.visibility == View.VISIBLE) showSubtitleList(false) else setPlaying(!wantsPlay) }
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
        subtitleButton = iconButton(R.drawable.window_subtitles, t("Subtitles", "字幕")) { showSubtitleList(subtitleList.visibility != View.VISIBLE) }.apply { visibility = View.GONE }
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
        val controls = row().apply {
            setPadding(dp(12), dp(8), dp(16), dp(10))
            addView(iconButton(R.drawable.window_back_10, t("Back 10 seconds", "后退10秒")) { step(-10.0) })
            addView(playButton)
            addView(iconButton(R.drawable.window_forward_10, t("Forward 10 seconds", "前进10秒")) { step(10.0) })
            addView(elapsed)
            addView(seek, LinearLayout.LayoutParams(0, dp(44), 1f))
            addView(total)
            addView(subtitleButton)
            addView(layouts, wrap().apply { marginStart = dp(8) })
        }
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(PANEL)
            isClickable = true
            addView(header)
            addView(frame, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
            addView(controls)
        }
    }

    private fun openVideo(item: WindowVideo, from: WindowFilm? = null) {
        closeVideo()
        last = from
        video = item
        status = JSONObject()
        layoutChosen = from?.layout != null
        half = from?.half
        convertChosen = false
        target = -1.0
        filmTitle.text = item.name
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
        subtitleAccess = allFiles()
        captions.caption = WindowCaption()
        syncSubtitles()
        val beside = WindowSubtitleFiles(applicationContext, File(item.path), from?.subtitle)
        files = beside
        val film = WindowPlayer(applicationContext, item.path, start, from?.audio ?: 0, beside, { update(item, it) }) { if (video === item) captions.caption = it }
        player = film
        film.canvas(captions.width, captions.height)
        attachPicture(film)
        // What the name says already, so a 3D film does not start flat; the picture's shape decides the rest.
        setLayout(if (!WindowStereo.supported) WindowLayout.FLAT else from?.layout ?: WindowStereo.initial(item.name, "", 0, 0), from?.depth == true)
        stage.visibility = View.VISIBLE
        library.visibility = View.INVISIBLE
        setPlaying(from?.playing ?: true)
    }

    /** One view per film: once a view has shown 3D the system keeps its surface while it is hidden, so a
     *  second film would get no surfaceCreated and the last picture of the first one would stay. */
    private fun attachPicture(film: WindowPlayer) {
        picture = SurfaceView(this).apply {
            holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) { pictureSurface = holder.surface; connect(film) } // starts the film
                override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) { depth?.redraw() } // mpv follows the buffer itself
                override fun surfaceDestroyed(holder: SurfaceHolder) { pictureSurface = null; disconnect(film) }
            })
        }
        frame.addView(picture, 0, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
    }

    /** mpv draws into the window itself, or into the converter that draws the window. */
    private fun connect(film: WindowPlayer) {
        val window = pictureSurface ?: return
        if (!converting) return film.surface(window)
        val made = WindowDepth(applicationContext, window, WindowDepthView.parse(prefs.getString(RULE, null)) ?: WindowDepthView(),
            { if (player === film) film.audioDelay(it) }, { if (player === film && converting) setLayout(WindowLayout.FLAT) })
        depth = made
        made.size(status.optInt("width"), status.optInt("height"))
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
        last = showing()?.copy(playing = false, open = false)
        player = null
        setPlaying(false)
        disconnect(old)
        pictureSurface = null
        frame.removeView(picture)
        old.close()
        video = null
        files = null
        captions.caption = WindowCaption()
        showSubtitleList(false)
        stage.visibility = View.GONE
        library.visibility = View.VISIBLE
        report()
    }

    private fun setPlaying(playing: Boolean) {
        val film = player
        if (playing && film != null) {
            if (!visible || audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return
            if (status.optString("state") == "ended") { aim(0.0); film.seekTo(0.0, exact = true) }
        } else audio.abandonAudioFocusRequest(focus)
        wantsPlay = playing && film != null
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
        if (rewire) disconnect(film!!)
        layout = value
        converting = convert && value == WindowLayout.FLAT && WindowStereo.supported
        if (WindowStereo.supported && !WindowStereo.apply(picture, if (converting) WindowLayout.SIDE_BY_SIDE else value)) {
            layout = WindowLayout.FLAT
            converting = false
        }
        if (rewire) connect(film!!)
        for (index in 0 until layouts.childCount) (layouts.getChildAt(index) as TextView).apply {
            val current = index == if (converting) 1 else this@QuestPanelActivity.layout.ordinal.let { if (it == 0) 0 else it + 1 }
            background = surface(if (current) SELECTED else Color.TRANSPARENT, if (current) SELECTED else HOVER, 8)
            setTextColor(if (current) ACCENT else TEXT)
            isSelected = current
        }
        fitPicture()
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
        if (width > 0 && height > 0) frame.aspect = WindowStereo.eyeAspect(video?.name.orEmpty(), layout, width, height, half)
    }

    private fun update(item: WindowVideo, next: JSONObject) {
        if (video !== item) return
        val before = status
        status = next
        val state = next.optString("state")
        val width = next.optInt("width")
        val height = next.optInt("height")
        depth?.size(width, height)
        if (width > 0 && height > 0 && (width != before.optInt("width") || height != before.optInt("height"))) {
            val found = if (layoutChosen || !WindowStereo.supported) layout else WindowStereo.initial(item.name, next.optString("stereo"), width, height)
            if (found != layout) setLayout(found) else fitPicture()
        }
        if (state != before.optString("state") || width != before.optInt("width") || next.optInt("buffer_width") != before.optInt("buffer_width")) {
            Log.i(TAG, "state=$state layout=$layout ${width}x$height buffer=${next.optInt("buffer_width")}x${next.optInt("buffer_height")}" +
                " ${next.optString("codec")} hwdec=${next.optString("hwdec")} fps=${next.optDouble("fps")}")
        }
        findSubtitles(item, next)
        if (state == "failed") {
            failure.text = t("Playback failed", "播放失败")
            failure.visibility = View.VISIBLE
            if (wantsPlay) setPlaying(false)
        }
        if (state == "ended" && before.optString("state") != "ended" && wantsPlay) setPlaying(false)
        val duration = next.optDouble("duration", 0.0)
        val position = next.optDouble("position", 0.0)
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

    // ---- Shared drawing ------------------------------------------------------------------------

    private fun row() = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    private fun wrap() = LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)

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
        val button = (if (video != null) stage else library).findViewWithTag<View>(SWITCH) ?: return
        val area = Rect()
        if (!button.getGlobalVisibleRect(area)) return
        val text = JSONObject().put("page", if (video != null) "player" else "library").put("task", taskId).put("videos", videos.size)
            .put("viewport", JSONArray(listOf(window.decorView.width, window.decorView.height)))
            .put("hit_bounds", JSONArray(listOf(area.left, area.top, area.right, area.bottom)))
            .put("switch", JSONArray(listOf(area.centerX(), area.centerY())))
            .put("layout", layout.name).put("stereo_supported", WindowStereo.supported).put("playback", status)
            .put("converting", converting).put("depth", depth?.report()).put("layout_buttons", JSONArray((0 until layouts.childCount).map { centre(layouts.getChildAt(it)) }))
            .put("subtitle", subtitle).put("caption", captions.caption.text).put("caption_picture", captions.caption.picture != null)
            .put("subtitle_labels", JSONArray(subtitles.mapIndexed { index, track -> WindowSubtitles.label(track, index + 1, "#", Locale.ENGLISH) }))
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
        const val CLOSE = "org.vrpassthroughplayer.CLOSE_WINDOW"
        private const val TAG = "Thru3DWindow"
        private const val SWITCH = "immersive"
        private const val RULE = "subtitle_rule" // the immersive app's settings, all of them
        private const val REPORT = "store_capture/window.json"
        // ui_theme.gd ORIGINAL (Obsidian black).
        private const val PANEL = 0xFF111318.toInt()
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
