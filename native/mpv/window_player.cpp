#include <android/log.h>
#include <android/native_window_jni.h>
#include <jni.h>
#include <mpv/client.h>
#include <mpv/quest_capture.h>
#include <android/api-level.h>
#include <dlfcn.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include "audio_output_policy.h"
#include "decoder_memory.h"
#include "pgs_bitmap.h"
#include "playback_failure.h"
#include "room_output.h"
#include "system_atmos.h"

void quest_mpv_initialize_android(JNIEnv*, jobject);
namespace {
// Player of the Quest system window: libmpv draws into an ordinary Android surface with its own GL
// context, so it needs neither Godot nor the immersive player's bridge. One Java worker owns it.
// How a film whose two views only a decoder can join is read, as WindowPairing.kt found it (WindowPairing.Kind).
// Each gives full side by side, left eye first. The options are those of the immersive player, mpv_source.cpp.
enum Route { ORDINARY, MVC_MKV, MVC_TS, FRAME_SEQUENTIAL };
constexpr uint64_t kDecoderHook = 1;
struct WindowPlayer {
    mpv_handle* core = nullptr;
    jobject surface = nullptr; // global reference, valid while mpv holds it as "wid"
    ANativeWindow* window = nullptr;
    int width = 0, height = 0; // buffer size mpv currently draws at
    int redraws = 0; // still owed to a paused picture after a size change
    bool loaded = false, ended = false, failed = false;
    std::string error;
    std::string path;
    double start = 0;
    int route = ORDINARY;
    bool both_eyes = false; // the window shows a picture to each eye
    bool prepared = false; // the film is open and its decoder has been set up
    bool spatial = false, single = false; // both views are decoded, should the film be a spatial video; they could not be joined
    int64_t track = 0, track_width = 0; // the video track, and the size of its own pictures
    int refused = 0; // pictures of a spatial video whose eyes the decoder could not tell apart
    quest::PgsImage caption; // of a picture subtitle
    int caption_track = 0, caption_version = 0, caption_read = 0;
    uint64_t owner = 0; // the number mpv knows this player by
    std::shared_ptr<quest::audio::Stage> room; // nothing for plain stereo
};
using PgsRead = int (*)(mpv_handle*, int, int, double, quest_mpv_pgs_callback, void*);
using TextPump = int (*)(mpv_handle*);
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
// Displayed size of the whole frame, container aspect applied, also while only one eye of it is drawn:
// mpv then reports the size of that part.
void displayed(mpv_handle* core, int& width, int& height) {
    mpv_node root{};
    if (mpv_get_property(core, "video-out-params", MPV_FORMAT_NODE, &root) < 0) return;
    int64_t w = 0, h = 0, dw = 0, dh = 0, cw = 0, ch = 0;
    const std::pair<const char*, int64_t*> wanted[] = {{"w", &w}, {"h", &h}, {"dw", &dw}, {"dh", &dh}, {"crop-w", &cw}, {"crop-h", &ch}};
    for (int i = 0; root.format == MPV_FORMAT_NODE_MAP && i < root.u.list->num; ++i) {
        const auto& value = root.u.list->values[i];
        if (value.format != MPV_FORMAT_INT64) continue;
        const std::string key = root.u.list->keys[i];
        for (const auto& [name, target] : wanted) if (key == name) *target = value.u.int64;
    }
    mpv_free_node_contents(&root);
    width = static_cast<int>(cw > 0 && cw < w ? dw * w / cw : dw);
    height = static_cast<int>(ch > 0 && ch < h ? dh * h / ch : dh);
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
// Track titles, subtitles and paths hold any character, which JNI's modified UTF-8 strings do not.
jbyteArray bytes(JNIEnv* env, const void* data, size_t size) {
    auto* out = env->NewByteArray(static_cast<jsize>(size));
    if (out) env->SetByteArrayRegion(out, 0, static_cast<jsize>(size), static_cast<const jbyte*>(data));
    return out;
}
jbyteArray bytes(JNIEnv* env, const std::string& text) { return bytes(env, text.data(), text.size()); }
std::string text(JNIEnv* env, jbyteArray data) {
    std::string out(data ? env->GetArrayLength(data) : 0, '\0');
    if (!out.empty()) env->GetByteArrayRegion(data, 0, static_cast<jsize>(out.size()), reinterpret_cast<jbyte*>(out.data()));
    return out;
}
// The film's main video track, before any decoder exists.
struct Picture { int64_t id = 0, width = 0, height = 0; double fps = 0; std::string codec; };
Picture main_picture(mpv_handle* core) {
    Picture found;
    int64_t count = 0;
    if (mpv_get_property(core, "track-list/count", MPV_FORMAT_INT64, &count) < 0) return found;
    for (int64_t i = 0; i < count && i < 64; ++i) {
        const auto prefix = "track-list/" + std::to_string(i) + "/";
        if (property(core, (prefix + "type").c_str()) != "video" || flag(core, (prefix + "albumart").c_str())) continue;
        const auto width = static_cast<int64_t>(number(core, (prefix + "demux-w").c_str()));
        const auto height = static_cast<int64_t>(number(core, (prefix + "demux-h").c_str()));
        found.fps = std::max(found.fps, number(core, (prefix + "demux-fps").c_str()));
        if (width * height <= found.width * found.height) continue;
        found.id = static_cast<int64_t>(number(core, (prefix + "id").c_str()));
        found.width = width;
        found.height = height;
        found.codec = property(core, (prefix + "codec").c_str());
    }
    return found;
}
// The film is open, its decoder is not. The hardware decoder gets the film's frame rate (see set_decoder_rate in
// mpv_source.cpp: without it, it sizes its clocks from the load it happens to see), and a film it cannot play is
// decoded in software.
void prepare(WindowPlayer& player) {
    auto* core = player.core;
    const auto film = main_picture(core);
    player.track = film.id;
    player.track_width = film.width;
    if (player.room && quest::audio::system_atmos_allowed()) quest::audio::system_atmos(core, true);
    std::string options = "priority=0";
    if (film.fps >= 1.0 && film.fps <= 240.0) {
        char rate[64];
        snprintf(rate, sizeof(rate), ",operating_rate=%d,frame_rate=%.3f", quest::decoder_operating_rate(film.fps, film.codec, film.width, film.height), film.fps);
        options += rate;
    }
    mpv_set_property_string(core, "file-local-options/vd-lavc-o", options.c_str());
    if (player.route == ORDINARY) {
        // Both views of an iPhone's spatial video. MediaCodec hands out one of them, so they are decoded in software;
        // larger ones would not keep up and stay flat. Every other film is left alone by this option.
        player.spatial = player.both_eyes && film.codec == "hevc" && quest::software_can_carry(film.width, film.height);
        mpv_set_property_string(core, "file-local-options/vd-lavc-spatial-video", player.spatial ? "yes" : "no");
        if (quest::remote_untimed_in_software(player.path, android_get_device_api_level(), property(core, "file-format"),
                                              film.codec, film.width, film.height)) {
            mpv_set_property_string(core, "hwdec", "no");
            __android_log_print(ANDROID_LOG_INFO, "Thru3DWindow", "no display times over the network on Android 10: decoding in software");
        }
    }
    __android_log_print(ANDROID_LOG_INFO, "Thru3DWindow", "route=%d decoder %s", player.route, options.c_str());
    player.prepared = true;
}
void drain(WindowPlayer& player) {
    auto* core = player.core;
    for (int i = 0; i < 64; ++i) {
        const auto* event = mpv_wait_event(core, 0);
        if (event->event_id == MPV_EVENT_NONE) break;
        if (event->event_id == MPV_EVENT_HOOK) {
            if (event->reply_userdata == kDecoderHook) prepare(player);
            mpv_hook_continue(core, static_cast<const mpv_event_hook*>(event->data)->id);
        }
        if (event->event_id == MPV_EVENT_LOG_MESSAGE) {
            const auto* log = static_cast<const mpv_event_log_message*>(event->data);
            if (std::string_view(log->prefix) == "vd" && std::string_view(log->text).rfind("Invalid spatial video eye pair", 0) == 0) ++player.refused;
        }
        if (event->event_id == MPV_EVENT_AUDIO_RECONFIG) {
            const auto from = property(core, "audio-params/channels"), to = property(core, "audio-out-params/channels");
            if (!to.empty()) __android_log_print(ANDROID_LOG_INFO, "Thru3DWindow", "sound %s to %s, around=%d", from.c_str(), to.c_str(),
                                                 player.room && player.room->state().renders);
        }
        if (event->event_id == MPV_EVENT_FILE_LOADED) {
            player.loaded = true;
            // A subtitle file is opened with the options of that moment, and is no Matroska or transport stream.
            if (player.route == MVC_MKV || player.route == MVC_TS) mpv_set_property_string(core, "demuxer-lavf-format", "");
        }
        if (event->event_id == MPV_EVENT_END_FILE) {
            const auto* end = static_cast<const mpv_event_end_file*>(event->data);
            if (end->reason == MPV_END_FILE_REASON_ERROR) {
                player.failed = true;
                player.error = mpv_error_string(end->error);
                __android_log_print(ANDROID_LOG_ERROR, "Thru3DWindow", "playback failed: %s", player.error.c_str());
            }
        }
    }
}
// Some spatial videos do not say which view belongs to which eye, and the pair decoder then gives no picture at all.
// One view is always there, flat.
void show_one_view(WindowPlayer& player) {
    auto* core = player.core;
    __android_log_print(ANDROID_LOG_WARN, "Thru3DWindow", "no picture from both views: showing one");
    player.spatial = false;
    player.single = true;
    player.ended = false;
    mpv_set_property_string(core, "file-local-options/vd-lavc-spatial-video", "no");
    mpv_set_property_string(core, "vid", "no"); // a new decoder reads the option
    mpv_set_property_string(core, "vid", std::to_string(player.track).c_str());
    const auto start = std::to_string(player.start);
    const char* command[] = {"seek", start.c_str(), "absolute+exact", nullptr};
    mpv_command_async(core, 0, command);
}
struct Track { int64_t id = 0; bool external = false; std::string title, language, codec, file; };
std::vector<Track> subtitles(mpv_handle* core) {
    std::vector<Track> found;
    mpv_node root{};
    if (mpv_get_property(core, "track-list", MPV_FORMAT_NODE, &root) < 0) return found;
    for (int i = 0; root.format == MPV_FORMAT_NODE_ARRAY && i < root.u.list->num; ++i) {
        const auto& row = root.u.list->values[i];
        if (row.format != MPV_FORMAT_NODE_MAP) continue;
        Track track;
        std::string type, own_language;
        for (int n = 0; n < row.u.list->num; ++n) {
            const auto& value = row.u.list->values[n];
            const std::string key = row.u.list->keys[n];
            if (key == "id" && value.format == MPV_FORMAT_INT64) track.id = value.u.int64;
            else if (key == "external" && value.format == MPV_FORMAT_FLAG) track.external = value.u.flag;
            else if (key == "metadata" && value.format == MPV_FORMAT_NODE_MAP) {
                for (int m = 0; m < value.u.list->num; ++m) if (std::string(value.u.list->keys[m]) == "language" &&
                    value.u.list->values[m].format == MPV_FORMAT_STRING) own_language = value.u.list->values[m].u.string;
            }
            else if (value.format != MPV_FORMAT_STRING) continue;
            else if (key == "type") type = value.u.string;
            else if (key == "title") track.title = value.u.string;
            else if (key == "lang") track.language = value.u.string;
            else if (key == "codec") track.codec = value.u.string;
            else if (key == "external-filename") track.file = value.u.string;
        }
        // sub-add gives no language, and one IDX holds several: its own header still names it.
        if (track.language.empty() && track.codec == "dvd_subtitle") track.language = own_language;
        if (type == "sub" && track.id > 0) found.push_back(std::move(track));
    }
    mpv_free_node_contents(&root);
    return found;
}
void clear_caption(WindowPlayer& player) {
    if (!player.caption.rgba.empty()) { player.caption = {}; ++player.caption_version; }
    player.caption_track = 0;
}
void on_caption(void* opaque, const quest_mpv_pgs_frame* frame) noexcept {
    auto& player = *static_cast<WindowPlayer*>(opaque);
    try {
        if (frame->num_parts == 0) clear_caption(player);
        else if (frame->changed || player.caption_track != frame->track_id || player.caption.rgba.empty() ||
                 player.caption.canvas_width != frame->canvas_width || player.caption.canvas_height != frame->canvas_height) {
            player.caption = quest::compose_pgs(*frame);
            ++player.caption_version;
        }
        player.caption_track = frame->track_id;
    } catch (...) { clear_caption(player); }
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
// The sound of a 5.1 or 7.1 film from around the viewer, as in the immersive player. A window knows neither a scene
// nor where the head looks, so the ring of speakers turns with the head. The output does the rest for each track it
// opens, and everything else is mixed to stereo as before.
void surround(WindowPlayer& player, int ears) {
    const auto number = reinterpret_cast<decltype(&mpv_quest_capture_owner)>(dlsym(RTLD_DEFAULT, "mpv_quest_capture_owner"));
    player.owner = number ? number(player.core) : 0;
    auto room = quest::audio::RoomOutputs::open(player.owner, quest::audio::film_turn);
    if (!room) return;
    quest::audio::RoomOutputs::ears(ears);
    room->ask(std::string(quest::audio::Stage::kAround), std::nullopt);
    // The output asks the room what to do with each layout, so mpv must not mix it down before.
    if (mpv_set_property_string(player.core, "audio-channels", "auto") >= 0) player.room = std::move(room);
    else quest::audio::RoomOutputs::close(player.owner);
}
void end(WindowPlayer& player) {
    if (player.core) mpv_terminate_destroy(player.core);
    if (player.room) quest::audio::RoomOutputs::close(player.owner);
}
WindowPlayer* from(jlong handle) { return reinterpret_cast<WindowPlayer*>(handle); }
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_open(JNIEnv* env, jclass, jobject context, jboolean around, jint ears) {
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
        // The window draws the subtitles over the picture: burnt in, a 3D frame would show each eye half of them.
        option("osd-level", "0"); option("sid", "no"); option("sub-auto", "no"); option("sub-visibility", "no");
        option("cache", "auto"); option("demuxer-max-bytes", "64MiB");
        // A server that answers in parts is asked for the next one; without this the film ends at the first.
        option("curl-max-request-size", "32MiB");
        check(mpv_initialize(core), "initialize");
        check(mpv_hook_add(core, kDecoderHook, "on_preloaded", 0), "decoder hook");
        mpv_request_log_messages(core, "error");
        if (around) surround(*player, ears);
        return reinterpret_cast<jlong>(player.release());
    } catch (const std::exception& error) {
        __android_log_print(ANDROID_LOG_ERROR, "Thru3DWindow", "open failed: %s", error.what());
        end(*player);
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
// spec: the frame grid of a frame-sequential film. cache: MiB read ahead of a network film, 0 for a file.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_load(JNIEnv* env, jclass, jlong handle, jbyteArray path, jdouble start, jint audio,
                                                            jint route, jbyteArray spec, jboolean both_eyes, jint cache) {
    auto* player = from(handle);
    const auto file = text(env, path), grid = text(env, spec);
    if (!player || file.empty()) return false;
    auto* core = player->core;
    // One film per player, so all of this can stay set.
    auto set = [&](const char* name, const char* value) {
        const int result = mpv_set_property_string(core, name, value);
        if (result < 0) __android_log_print(ANDROID_LOG_ERROR, "Thru3DWindow", "%s refused: %s", name, mpv_error_string(result));
        return result >= 0;
    };
    player->path = file;
    player->both_eyes = both_eyes;
    player->route = route;
    bool ready = true;
    if (route == MVC_MKV) // the pre-roll: its decoder may need a few pictures after a seek
        ready = set("demuxer", "lavf") && set("demuxer-lavf-format", "matroska") && set("hr-seek-demuxer-offset", "5") && set("hwdec", "no");
    else if (route == MVC_TS) ready = set("demuxer", "lavf") && set("demuxer-lavf-format", "thru3d_ts_mvc") && set("hwdec", "no");
    else if (route == FRAME_SEQUENTIAL) // a decoder that skips a picture leaves its partner without an eye
        ready = set("vf", ("lavfi=[thru3d_fs3d=" + grid + "]").c_str()) && set("hwdec", "mediacodec-copy") && set("framedrop", "vo");
    if (!ready) return false;
    if (cache > 0) set("demuxer-max-bytes", (std::to_string(cache) + "MiB").c_str());
    // An absolute start is exact.
    if (std::isfinite(start) && start > 0) {
        player->start = start;
        set("start", std::to_string(start).c_str());
    }
    if (audio > 0) set("aid", std::to_string(audio).c_str());
    const char* command[] = {"loadfile", file.c_str(), nullptr};
    return mpv_command(core, command) >= 0;
}
// Asked often until it is true: the film waits for its decoder to be set up.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_prepared(JNIEnv*, jclass, jlong handle) {
    auto* player = from(handle);
    if (!player) return true;
    drain(*player);
    return player->prepared || player->failed;
}
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_status(JNIEnv* env, jclass, jlong handle) {
    auto* player = from(handle);
    if (!player) return bytes(env, "{\"state\":\"failed\"}");
    auto* core = player->core;
    drain(*player);
    // The first frame after a size change can still land in a buffer of the old size. While paused no
    // other frame follows, so ask for one; panscan does nothing here (keepaspect=no) but redraws.
    if (player->redraws > 0) mpv_set_property_string(core, "panscan", --player->redraws ? "0.01" : "0");
    fit(*player);
    player->ended = flag(core, "eof-reached");
    int width = 0, height = 0;
    displayed(core, width, height);
    if (player->spatial && width <= 0 && player->refused >= quest::kSpatialRefusalLimit) show_one_view(*player);
    // The decoder joined both views: its picture holds two of the film's own.
    const bool pair = width > 0 && (player->route != ORDINARY ||
        (player->spatial && player->track_width > 0 && static_cast<int64_t>(number(core, "video-dec-params/w")) == player->track_width * 2));
    const char* state = player->failed ? "failed" : !player->loaded ? "loading" : player->ended ? "ended" :
        flag(core, "pause") ? "paused" : "playing";
    std::string tracks;
    for (const auto& track : subtitles(core))
        tracks += (tracks.empty() ? "{\"id\":" : ",{\"id\":") + std::to_string(track.id) + ",\"external\":" + (track.external ? "true" : "false") +
            ",\"title\":" + quote(track.title) + ",\"language\":" + quote(track.language) + ",\"codec\":" + quote(track.codec) +
            ",\"file\":" + quote(track.file) + "}";
    const std::string json = std::string("{\"state\":\"") + state + "\",\"position\":" + std::to_string(number(core, "time-pos")) +
        ",\"duration\":" + std::to_string(number(core, "duration")) +
        ",\"buffering\":" + (flag(core, "paused-for-cache") || flag(core, "seeking") ? "true" : "false") +
        ",\"pair\":" + (pair ? "true" : "false") + ",\"single\":" + (player->single ? "true" : "false") +
        ",\"width\":" + std::to_string(width) + ",\"height\":" + std::to_string(height) +
        ",\"stereo\":" + quote(property(core, "video-out-params/stereo-in")) +
        ",\"hwdec\":" + quote(property(core, "hwdec-current")) + ",\"codec\":" + quote(property(core, "video-format")) +
        ",\"fps\":" + std::to_string(number(core, "container-fps")) + ",\"audio\":" + quote(property(core, "aid")) +
        ",\"dropped\":" + std::to_string(static_cast<int64_t>(number(core, "frame-drop-count"))) +
        ",\"decoder_dropped\":" + std::to_string(static_cast<int64_t>(number(core, "decoder-frame-drop-count"))) +
        ",\"buffer_width\":" + std::to_string(player->width) + ",\"buffer_height\":" + std::to_string(player->height) +
        ",\"subtitles\":[" + tracks + "],\"error\":" + quote(player->error) + "}";
    return bytes(env, json);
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
// The converted 3D picture reaches the window this much later than mpv believes.
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_audioDelay(JNIEnv*, jclass, jlong handle, jdouble seconds) {
    auto* player = from(handle);
    if (player && std::isfinite(seconds)) mpv_set_property(player->core, "audio-delay", MPV_FORMAT_DOUBLE, &seconds);
}
// layout: 0 the whole frame, 1 the left half of it, 2 the upper half (WindowLayout). For a window that shows
// both eyes the same picture. A paused picture is drawn again by the change itself.
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_oneEye(JNIEnv*, jclass, jlong handle, jint layout) {
    auto* player = from(handle);
    if (player) mpv_set_property_string(player->core, "video-crop",
        layout == 1 ? "50%x100%+0+0" : layout == 2 ? "100%x50%+0+0" : "0x0+0+0");
}
// What the window wants now, width << 32 | height: a stereo view gets a buffer of twice the size.
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_surfaceSize(JNIEnv* env, jclass, jobject surface, jboolean reset) {
    auto* window = surface ? ANativeWindow_fromSurface(env, surface) : nullptr;
    if (!window) return 0;
    if (reset) ANativeWindow_setBuffersGeometry(window, 0, 0, 0); // as mpv does: whatever the window wants
    const int width = ANativeWindow_getWidth(window), height = ANativeWindow_getHeight(window);
    ANativeWindow_release(window);
    return width > 0 && height > 0 ? static_cast<jlong>(width) << 32 | height : 0;
}
// A subtitle file beside the video, once the video is open. It is not selected by this.
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_addSubtitle(JNIEnv* env, jclass, jlong handle, jbyteArray location, jbyteArray title) {
    auto* player = from(handle);
    if (!player) return;
    const auto file = text(env, location), name = text(env, title);
    const char* command[] = {"sub-add", file.c_str(), "auto", name.c_str(), nullptr};
    const int result = mpv_command(player->core, command);
    if (result < 0) __android_log_print(ANDROID_LOG_WARN, "Thru3DWindow", "subtitle file not added: %s", mpv_error_string(result));
}
// track 0: none.
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_subtitle(JNIEnv*, jclass, jlong handle, jint track, jdouble delay) {
    auto* player = from(handle);
    if (!player) return;
    if (std::isfinite(delay)) mpv_set_property(player->core, "sub-delay", MPV_FORMAT_DOUBLE, &delay);
    mpv_set_property_string(player->core, "sid", track > 0 ? std::to_string(track).c_str() : "no");
    clear_caption(*player);
}
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_captionText(JNIEnv* env, jclass, jlong handle) {
    auto* player = from(handle);
    if (!player) return nullptr;
    // While paused only this reads the lines of a track that was just selected.
    static const auto pump = reinterpret_cast<TextPump>(dlsym(RTLD_DEFAULT, "mpv_quest_pump_text_queue"));
    if (pump) pump(player->core);
    return bytes(env, property(player->core, "sub-text"));
}
// A picture subtitle drawn for a picture of this size. place: x, y, width, height. Null while nothing
// changed, empty once it is gone, otherwise premultiplied RGBA.
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_captionPicture(JNIEnv* env, jclass, jlong handle, jint width, jint height, jintArray place) {
    auto* player = from(handle);
    static const auto read = reinterpret_cast<PgsRead>(dlsym(RTLD_DEFAULT, "mpv_quest_get_pgs"));
    if (!player || !read || width < 1 || height < 1 || width > 4096 || height > 4096) return nullptr;
    if (read(player->core, width, height, number(player->core, "time-pos"), on_caption, player) < 0) clear_caption(*player);
    if (player->caption_read == player->caption_version) return nullptr;
    player->caption_read = player->caption_version;
    const auto& image = player->caption;
    const jint box[] = {image.x, image.y, image.width, image.height};
    env->SetIntArrayRegion(place, 0, 4, box);
    return bytes(env, image.rgba.data(), image.rgba.size());
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WindowPlayerNative_close(JNIEnv* env, jclass, jlong handle) {
    auto* player = from(handle);
    if (!player) return;
    detach(env, *player);
    end(*player);
    delete player;
}
