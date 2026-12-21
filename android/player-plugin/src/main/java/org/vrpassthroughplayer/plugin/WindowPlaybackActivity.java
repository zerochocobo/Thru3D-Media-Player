package org.vrpassthroughplayer.plugin;

import android.app.Activity;
import android.content.Intent;
import android.graphics.SurfaceTexture;
import android.opengl.GLES11Ext;
import android.opengl.GLES20;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import androidx.annotation.Keep;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.MediaItem;
import androidx.media3.common.Player;
import androidx.media3.common.VideoSize;
import androidx.media3.exoplayer.ExoPlayer;
import org.godotengine.godot.GodotActivity;
import org.godotengine.godot.xr.XRMode;
import org.json.JSONObject;

import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;

/** Private, non-XR window for the item currently owned by the immersive player. */
@Keep
public final class WindowPlaybackActivity extends GodotActivity {
    static final int REQUEST = 28543;
    private static volatile WeakReference<WindowPlaybackActivity> active = new WeakReference<>(null);
    private final Handler main = new Handler(Looper.getMainLooper());
    private final AtomicBoolean frame = new AtomicBoolean();
    private final float[] matrix = new float[16];
    private final int[] previous = new int[1];
    private volatile String snapshot = "{}";
    private ExoPlayer player;
    private SurfaceTexture decoder;
    private Surface surface;
    private int texture;
    private boolean resume;
    private boolean started;

    public static void open(Activity host, String source, String title, long position,
                            boolean playing, boolean muted, double speed, String language) {
        host.startActivityForResult(new Intent(host, WindowPlaybackActivity.class)
                .putExtra("source", source).putExtra("title", title).putExtra("position", position)
                .putExtra("playing", playing).putExtra("muted", muted).putExtra("speed", speed)
                .putExtra("language", language), REQUEST);
    }

    @Override public List<String> getCommandLine() {
        List<String> args = new ArrayList<>(super.getCommandLine());
        args.remove(XRMode.OPENXR.cmdLineArg);
        args.addAll(List.of(XRMode.REGULAR.cmdLineArg, "--xr-mode", "off", "--", "--window-playback"));
        return args;
    }

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        Intent input = getIntent();
        String source = input.getStringExtra("source");
        if (source == null) { finish(); return; }
        player = new ExoPlayer.Builder(this).build();
        player.setAudioAttributes(AudioAttributes.DEFAULT, true);
        player.setVolume(input.getBooleanExtra("muted", false) ? 0f : 1f);
        player.setPlaybackSpeed((float) input.getDoubleExtra("speed", 1.0));
        player.setMediaItem(MediaItem.fromUri(source), input.getLongExtra("position", 0));
        resume = input.getBooleanExtra("playing", false);
        active = new WeakReference<>(this);
    }

    @Override protected void onStart() {
        super.onStart();
        if (player == null) return;
        started = true;
        if (surface != null) player.setPlayWhenReady(resume);
        poll.run();
    }

    @Override protected void onStop() {
        started = false;
        main.removeCallbacks(poll);
        if (player != null && surface != null) {
            resume = player.getPlayWhenReady();
            player.pause();
        }
        super.onStop();
    }

    @Override public void finish() {
        if (player != null && player.getPlayerError() == null && surface != null) {
            boolean playing = started ? player.getPlayWhenReady() : resume;
            setResult(RESULT_OK, new Intent().putExtra("position", player.getCurrentPosition())
                    .putExtra("playing", playing && player.getPlaybackState() != Player.STATE_ENDED)
                    .putExtra("muted", player.getVolume() == 0));
            player.pause();
        }
        super.finish();
    }

    @Override protected void onDestroy() {
        active.clear();
        main.removeCallbacksAndMessages(null);
        if (player != null) player.release();
        player = null;
        if (surface != null) surface.release();
        if (decoder != null) decoder.release();
        super.onDestroy();
    }

    private final Runnable poll = new Runnable() {
        @Override public void run() {
            if (!started || player == null) return;
            VideoSize size = player.getVideoSize();
            try {
                snapshot = new JSONObject().put("title", getIntent().getStringExtra("title"))
                        .put("language", getIntent().getStringExtra("language"))
                        .put("position_ms", player.getCurrentPosition())
                        .put("duration_ms", Math.max(0, player.getDuration()))
                        .put("width", Math.round(size.width * size.pixelWidthHeightRatio))
                        .put("height", size.height).put("muted", player.getVolume() == 0)
                        .put("playing", player.getPlayWhenReady() && player.getPlaybackState() != Player.STATE_ENDED)
                        .put("failed", player.getPlayerError() != null).toString();
            } catch (org.json.JSONException ignored) { }
            getWindow().getDecorView().setKeepScreenOn(player.isPlaying());
            main.postDelayed(this, 200);
        }
    };

    public static String stateJson() {
        WindowPlaybackActivity app = active.get();
        return app == null ? "{}" : app.snapshot;
    }

    public static void command(String action, int position) {
        WindowPlaybackActivity app = active.get();
        if (app == null) return;
        app.main.post(() -> {
            ExoPlayer p = app.player;
            if (p == null || app.isFinishing()) return;
            switch (action) {
                case "return": app.finish(); break;
                case "mute": p.setVolume(p.getVolume() == 0 ? 1 : 0); break;
                case "seek": p.seekTo(position); break;
                case "play":
                    if (p.getPlaybackState() == Player.STATE_ENDED) { p.seekTo(0); p.play(); }
                    else if (p.getPlayWhenReady()) p.pause();
                    else p.play();
                    break;
            }
        });
    }

    // Godot owns the GL context. Keep its external texture binding intact.
    public static float[] updateFrame(int id) {
        WindowPlaybackActivity app = active.get();
        if (app == null || id <= 0) return null;
        GLES20.glGetIntegerv(GLES11Ext.GL_TEXTURE_BINDING_EXTERNAL_OES, app.previous, 0);
        try {
            if (app.decoder == null || app.texture != id) {
                SurfaceTexture old = app.decoder;
                app.texture = id;
                app.frame.set(false);
                SurfaceTexture next = new SurfaceTexture(id);
                next.setOnFrameAvailableListener(unused -> app.frame.set(true), app.main);
                app.decoder = next;
                app.main.post(() -> {
                    if (app.player == null) { next.release(); return; }
                    Surface prior = app.surface;
                    app.surface = new Surface(next);
                    app.player.setVideoSurface(app.surface);
                    if (prior == null) {
                        app.player.prepare();
                        app.player.setPlayWhenReady(app.started && app.resume);
                    } else prior.release();
                    if (old != null) old.release();
                });
            }
            if (!app.frame.getAndSet(false)) return null;
            app.decoder.updateTexImage();
            app.decoder.getTransformMatrix(app.matrix);
            return app.matrix;
        } finally {
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, app.previous[0]);
        }
    }
}
