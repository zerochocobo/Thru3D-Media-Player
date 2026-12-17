package org.vrpassthroughplayer.plugin

import android.annotation.TargetApi
import android.app.Dialog
import android.content.Context
import android.media.AudioManager
import android.media.MediaRoute2Info
import android.media.MediaRouter2
import android.media.RouteDiscoveryPreference
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/** On Space Pro (6.3.1) AudioManager's STREAM_MUSIC belongs to the app. The local
 * system route reports the level the headset buttons actually change. */
internal class SpaceProMediaVolume(private val output: Output) : SystemMediaVolume.Access {
    data class Route(val id: String, val index: Int, val maximum: Int, val fixed: Boolean = false)
    interface Output {
        fun route(): Route
        fun step(from: Route, up: Boolean, current: () -> Boolean): Boolean
        fun appLevel(): Int
        fun restoreAppLevel(level: Int)
        fun close()
    }

    private lateinit var observed: Route
    private var lastAudible = 0

    override fun read(): SystemMediaVolume.Reading {
        observed = output.route()
        val app = output.appLevel()
        if (app > 0) lastAudible = app
        return SystemMediaVolume.Reading(observed.index, 0, observed.maximum, observed.index == 0, observed.fixed)
    }

    override fun write(index: Int, mute: Boolean, showUi: Boolean, current: () -> Boolean): Boolean {
        var from = observed
        val up = index > from.index
        // Never stack key presses against a stale index. Stop on new input, an
        // output change, an unexpected jump or a missing acknowledgement.
        while (from.index != index) {
            if (from.fixed || !current() || !output.step(from, up, current)) return false
            val next = output.route()
            if (next != from.copy(index = from.index + if (up) 1 else -1)) return false
            // Clear an old app mute on the first confirmed manual increase. A drag
            // may already have queued the same target by the time this step lands.
            if (up && showUi && from == observed && output.appLevel() == 0) {
                output.restoreAppLevel(lastAudible)
            }
            from = next
        }
        return true
    }

    override fun close() = output.close()
}

@TargetApi(30)
internal class SpaceProOutput(private val app: Context, private val audio: AudioManager) : SpaceProMediaVolume.Output {
    private val router = MediaRouter2.getInstance(app)
    private val callback = object : MediaRouter2.RouteCallback() {}
    private val main = Handler(Looper.getMainLooper())
    // An unshown, media-only window uses Android's normal volume key handling.
    // Keep these events out of Godot, the focused control and other apps.
    private val keys by lazy {
        val window = checkNotNull(Dialog(app, android.R.style.Theme_Material).window)
        window.setVolumeControlStream(AudioManager.STREAM_MUSIC)
        window.decorView
    }

    init {
        // A passive callback keeps the router's selected route up to date.
        router.registerRouteCallback(app.mainExecutor, callback,
            RouteDiscoveryPreference.Builder(listOf(MediaRoute2Info.FEATURE_LIVE_AUDIO), false).build())
    }

    override fun route(): SpaceProMediaVolume.Route {
        val route = checkNotNull(router.systemController.selectedRoutes.singleOrNull())
        check(route.isSystemRoute && route.volume in 0..route.volumeMax)
        return SpaceProMediaVolume.Route(route.id, route.volume, route.volumeMax,
            route.volumeHandling != MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE || audio.isVolumeFixed)
    }

    override fun step(from: SpaceProMediaVolume.Route, up: Boolean, current: () -> Boolean): Boolean {
        val press = FutureTask {
            if (!current() || route() != from || audio.mode != AudioManager.MODE_NORMAL) return@FutureTask false
            val key = if (up) KeyEvent.KEYCODE_VOLUME_UP else KeyEvent.KEYCODE_VOLUME_DOWN
            keys.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, key))
            keys.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, key))
        }
        if (!main.post(press)) return false
        try {
            if (!press.get(250, TimeUnit.MILLISECONDS)) return false
        } catch (_: TimeoutException) {
            return false
        } finally {
            press.cancel(false)
        }
        // Route updates arrive asynchronously on main. Only the volume worker waits.
        repeat(50) {
            if (route() != from) return true
            Thread.sleep(5)
        }
        return false
    }

    override fun appLevel() = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
    override fun restoreAppLevel(level: Int) {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        // A cold start with the app muted gives us no previous level. Match the player's 50% fallback.
        val target = if (level > 0) level.coerceAtMost(max) else (max + 1) / 2
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
    }

    override fun close() = router.unregisterRouteCallback(callback)
}
