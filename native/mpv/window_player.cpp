#include <android/log.h>
#include <android/native_window_jni.h>
#include <jni.h>
#include <mpv/client.h>
#include <algorithm>
#include <cmath>
#include <memory>
#include <stdexcept>
#include <string>
#include "audio_output_policy.h"

void quest_mpv_initialize_android(JNIEnv*, jobject);
namespace {
// Player of the Quest system window: libmpv draws into an ordinary Android surface with its own GL
// context, so it needs neither Godot nor the immersive player's bridge. One Java worker owns it.
struct WindowPlayer {
    mpv_handle* core = nullptr;
    jobject surface = nullptr; // global reference, valid while mpv holds it as "wid"
    ANativeWindow* window = nullptr;
    int width = 0, height = 0; // buffer size mpv currently draws at
    int redraws = 0; // still owed to a paused picture after a size change
    bool loaded = false, ended = false, failed = false;
    std::string error;
};
void check(int value, const char* what) {
    if (value < 0) throw std::runtime_error(std::string(what) + ": " + mpv_error_string(value));
}
std::string property(mpv_handle* core, const char* key) {
    char* raw = mpv_get_property_string(core, key);
    std::string value = raw ? raw : "";
    mpv_free(raw);
    return value;
}
double number(mpv_handle* core, const char* key) {
    double value = 0;
    return mpv_get_property(core, key, MPV_FORMAT_DOUBLE, &value) < 0 || !std::isfinite(value) ? 0 : value;
}
bool flag(mpv_handle* core, const char* key) {
    int value = 0;
    return mpv_get_property(core, key, MPV_FORMAT_FLAG, &value) >= 0 && value;
}
std::string quote(const std::string& text) {
    std::string out = "\"";
    for (const unsigned char c : text) {
        if (c == '"' || c == '\\') out += '\\';
        out += c < 0x20 ? ' ' : static_cast<char>(c);
    }
    return out + '"';
}
// Side-by-side and top-bottom composition double the buffer behind an unchanged view, and Android
// reports only the view's size. The producer's own size is the one mpv has to fill.
void fit(WindowPlayer& player) {
    if (!player.window) return;
    const int width = ANativeWindow_getWidth(player.window), height = ANativeWindow_getHeight(player.window);
    if (width <= 0 || height <= 0 || (width == player.width && height == player.height)) return;
    player.width = width;
    player.height = height;
    player.redraws = 2;
    mpv_set_property_string(player.core, "android-surface-size",
        (std::to_string(width) + "x" + std::to_string(height)).c_str());
    __android_log_print(ANDROID_LOG_INFO, "Thru3DWindow", "buffer %dx%d", width, height);
}
void detach(JNIEnv* env, WindowPlayer& player) {
    if (!player.surface) return;
    // Synchronous: mpv has released the EGL surface when this returns, before Android destroys it.
    mpv_set_property_string(player.core, "vo", "null");
    int64_t none = 0;
    mpv_set_option(player.core, "wid", MPV_FORMAT_INT64, &none);
    ANativeWindow_release(player.window);
    env->DeleteGlobalRef(player.surface);
    player.window = nullptr;
    player.surface = nullptr;
    player.width = player.height = 0;
}
WindowPlayer* from(jlong handle) { return reinterpret_cast<WindowPlayer*>(handle); }
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_open(JNIEnv* env, jclass, jobject context) {
    auto player = std::make_unique<WindowPlayer>();
    try {
        quest_mpv_initialize_android(env, context);
        auto* core = player->core = mpv_create();
        if (!core) throw std::runtime_error("mpv unavailable");
        auto option = [&](const char* name, const char* value) { check(mpv_set_option_string(core, name, value), name); };
        option("config", "no"); option("load-scripts", "no"); option("terminal", "no"); option("ytdl", "no");
        option("idle", "yes"); option("keep-open", "yes"); option("pause", "yes");
        // The picture output is chosen when the window's surface arrives.
        option("vo", "null"); option("gpu-context", "android"); option("gpu-api", "opengl");
        option("hwdec", "mediacodec"); option("hwdec-codecs", "all");
        // The window sizes the view to one eye's display aspect; mpv fills the whole packed buffer.
        option("keepaspect", "no"); option("video-crop", "0x0+0+0");
        option("scale", "bilinear"); option("cscale", "bilinear"); option("dscale", "bilinear");
        option("dither", "no"); option("interpolation", "no");
        // Same HDR to SDR curve as the immersive player.
        option("tone-mapping", "mobius"); option("tone-mapping-param", "0.6");
        option("vd-lavc-o", "priority=0"); option("framedrop", "decoder+vo");
        option("ao", "aaudio"); option("audio-pitch-correction", "yes");
        quest::audio::stereo_output(option);
        option("osd-level", "0"); option("sid", "no"); option("sub-auto", "no");
        option("cache", "auto"); option("demuxer-max-bytes", "64MiB");
        check(mpv_initialize(core), "initialize");
        return reinterpret_cast<jlong>(player.release());
    } catch (const std::exception& error) {
        __android_log_print(ANDROID_LOG_ERROR, "Thru3DWindow", "open failed: %s", error.what());
        if (player->core) mpv_terminate_destroy(player->core);
        return 0;
    }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_surface(JNIEnv* env, jclass, jlong handle, jobject surface) {
    auto* player = from(handle);
    if (!player) return false;
    detach(env, *player);
    if (!surface) return true;
    player->window = ANativeWindow_fromSurface(env, surface);
    if (!player->window) return false;
    player->surface = env->NewGlobalRef(surface);
    fit(*player);
    int64_t wid = static_cast<int64_t>(reinterpret_cast<intptr_t>(player->surface));
    if (mpv_set_option(player->core, "wid", MPV_FORMAT_INT64, &wid) >= 0 &&
        mpv_set_property_string(player->core, "vo", "gpu") >= 0) return true;
    detach(env, *player);
    return false;
}
// After the first surface: a null output offers no hardware decoder, so the file would start in software.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_load(JNIEnv* env, jclass, jlong handle, jstring path, jdouble start, jint audio) {
    auto* player = from(handle);
    const char* raw = player && path ? env->GetStringUTFChars(path, nullptr) : nullptr;
    if (!raw) return false;
    // One film per player, so its opening position and audio track can stay set. An absolute start is exact.
    if (std::isfinite(start) && start > 0) mpv_set_property_string(player->core, "start", std::to_string(start).c_str());
    if (audio > 0) mpv_set_property_string(player->core, "aid", std::to_string(audio).c_str());
    const char* command[] = {"loadfile", raw, nullptr};
    const int result = mpv_command(player->core, command);
    env->ReleaseStringUTFChars(path, raw);
    return result >= 0;
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_status(JNIEnv* env, jclass, jlong handle) {
    auto* player = from(handle);
    if (!player) return env->NewStringUTF("{\"state\":\"failed\"}");
    auto* core = player->core;
    for (int i = 0; i < 64; ++i) {
        const auto* event = mpv_wait_event(core, 0);
        if (event->event_id == MPV_EVENT_NONE) break;
        if (event->event_id == MPV_EVENT_FILE_LOADED) player->loaded = true;
        if (event->event_id == MPV_EVENT_END_FILE) {
            const auto* end = static_cast<const mpv_event_end_file*>(event->data);
            if (end->reason == MPV_END_FILE_REASON_ERROR) {
                player->failed = true;
                player->error = mpv_error_string(end->error);
                __android_log_print(ANDROID_LOG_ERROR, "Thru3DWindow", "playback failed: %s", player->error.c_str());
            }
        }
    }
    // The first frame after a size change can still land in a buffer of the old size. While paused no
    // other frame follows, so ask for one; panscan does nothing here (keepaspect=no) but redraws.
    if (player->redraws > 0) mpv_set_property_string(core, "panscan", --player->redraws ? "0.01" : "0");
    fit(*player);
    player->ended = flag(core, "eof-reached");
    // Displayed size: container aspect and rotation are already applied.
    const int width = static_cast<int>(number(core, "video-out-params/dw"));
    const int height = static_cast<int>(number(core, "video-out-params/dh"));
    const char* state = player->failed ? "failed" : !player->loaded ? "loading" : player->ended ? "ended" :
        flag(core, "pause") ? "paused" : "playing";
    const std::string json = std::string("{\"state\":\"") + state + "\",\"position\":" + std::to_string(number(core, "time-pos")) +
        ",\"duration\":" + std::to_string(number(core, "duration")) +
        ",\"buffering\":" + (flag(core, "paused-for-cache") || flag(core, "seeking") ? "true" : "false") +
        ",\"width\":" + std::to_string(width) + ",\"height\":" + std::to_string(height) +
        ",\"stereo\":" + quote(property(core, "video-out-params/stereo-in")) +
        ",\"hwdec\":" + quote(property(core, "hwdec-current")) + ",\"codec\":" + quote(property(core, "video-format")) +
        ",\"fps\":" + std::to_string(number(core, "container-fps")) + ",\"audio\":" + quote(property(core, "aid")) +
        ",\"dropped\":" + std::to_string(static_cast<int64_t>(number(core, "frame-drop-count"))) +
        ",\"decoder_dropped\":" + std::to_string(static_cast<int64_t>(number(core, "decoder-frame-drop-count"))) +
        ",\"buffer_width\":" + std::to_string(player->width) + ",\"buffer_height\":" + std::to_string(player->height) +
        ",\"error\":" + quote(player->error) + "}";
    return env->NewStringUTF(json.c_str());
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_play(JNIEnv*, jclass, jlong handle, jboolean playing) {
    auto* player = from(handle);
    if (!player) return;
    int pause = playing ? 0 : 1;
    mpv_set_property(player->core, "pause", MPV_FORMAT_FLAG, &pause);
}
// mode: 0 the nearest keyframe (timeline), 1 exact, 2 exact step from the current position.
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_seek(JNIEnv*, jclass, jlong handle, jdouble seconds, jint mode) {
    auto* player = from(handle);
    if (!player || !std::isfinite(seconds)) return;
    const auto value = std::to_string(mode == 2 ? seconds : std::max(0.0, seconds));
    const char* flags = mode == 0 ? "absolute+keyframes" : mode == 1 ? "absolute+exact" : "relative+exact";
    const char* command[] = {"seek", value.c_str(), flags, nullptr};
    mpv_command_async(player->core, 0, command);
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_close(JNIEnv* env, jclass, jlong handle) {
    auto* player = from(handle);
    if (!player) return;
    detach(env, *player);
    mpv_terminate_destroy(player->core);
    delete player;
}
