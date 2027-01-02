#include <jni.h>
#include "video_output_policy.h"
#include "network_read_policy.h"
#include "playback_proxy_jni.h"
#include "log_module_trail.h"
#include <cstdio>
#include <mpv/client.h>
#include <mpv/render_gl.h>
#include <mpv/quest_frame.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <android/log.h>
#include <android/hardware_buffer.h>
#include <media/NdkImage.h>
#include <media/NdkMediaCodec.h>
#include <android/api-level.h>
#include <sys/system_properties.h>
#include <dlfcn.h>
#include <array>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <condition_variable>
#include <limits>
#include "live/live_capture.h"
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>
#include <vector>
#include "json_quote.h"
#include "pgs_bitmap.h"
#include "frame_geometry.h"
#include "mvhevc_views.h"
#include "dovi/fel_gpu.h"
#include "playback_failure.h"
#include "decoder_memory.h"
#include "late_frames.h"
#include "disc_probe.h"
#include "mkv_mvc_probe.h"
#include "ts_mvc_probe.h"
#include "fs3d_probe.h"
#include "insv/insv_film.h"
#include "reverse/reverse_player.h"
#include "reverse/reverse_pictures.h"
#include <android/data_space.h>
#include <android/native_window_jni.h>
#include "whisper_audio.h"
#include "headphone_surround.h"
#include "system_atmos.h"
#include "room_output.h"
#include "capture_audio_layout.h"
#include "audio_layout_state.h"
#include "audio_output_policy.h"

void quest_mpv_initialize_android(JNIEnv*, jobject);

namespace {
std::atomic<bool> playback_privacy{false};
bool valid_subtitle_delay(double seconds) {
    return std::isfinite(seconds) && std::abs(seconds) <= 60.0;
}
void require(bool ok, const char* action) { if (!ok) throw std::runtime_error(action); }
void checked(int result, const char* action) {
    if (result < 0) throw std::runtime_error(std::string(action) + ": " + mpv_error_string(result));
}
std::string quote(const std::string& value) {
    return quest::json_quote(value);
}
std::vector<std::pair<std::string, std::string>> read_extra_tracks(JNIEnv* env, jobjectArray files) {
    std::vector<std::pair<std::string, std::string>> extra;
    const jsize items = files ? env->GetArrayLength(files) : 0;
    require(items % 2 == 0 && items <= 16, "MPV extra track list must be location/title pairs");
    for (jsize i = 0; i < items; i += 2) {
        std::array<std::string, 2> pair;
        for (int k = 0; k < 2; ++k) {
            auto* item = static_cast<jstring>(env->GetObjectArrayElement(files, i + k));
            require(item != nullptr, "MPV extra track entry missing");
            const char* chars = env->GetStringUTFChars(item, nullptr); require(chars != nullptr, "MPV extra track text unavailable");
            pair[k] = chars; env->ReleaseStringUTFChars(item, chars); env->DeleteLocalRef(item);
        }
        const auto& where = pair[0];
        const bool ok = (!where.empty() && where.front() == '/') ||
            (where.rfind("fd://", 0) == 0 && where.size() > 5 && where.find_first_not_of("0123456789", 5) == std::string::npos) ||
            ((where.rfind("http://", 0) == 0 || where.rfind("https://", 0) == 0) && where.find_first_of(" \r\n") == std::string::npos);
        require(ok && where.size() <= 32768 && pair[1].size() <= 4096, "MPV extra track location/title invalid");
        extra.emplace_back(std::move(pair[0]), std::move(pair[1]));
    }
    return extra;
}
// libmpv's default User-Agent is a bare "libmpv", which media servers also see from other
// players' thumbnail probes. Identify the player itself; "libmpv" stays for HTTP-stack matching.
std::once_flag user_agent_once;
std::string user_agent = "Thru3D (Android; libmpv)";
std::string package_version(JNIEnv* env, jobject context) {
    std::string version;
    jclass context_class = env->GetObjectClass(context);
    jobject manager = env->CallObjectMethod(context,
        env->GetMethodID(context_class, "getPackageManager", "()Landroid/content/pm/PackageManager;"));
    auto* name = static_cast<jstring>(env->CallObjectMethod(context,
        env->GetMethodID(context_class, "getPackageName", "()Ljava/lang/String;")));
    if (!env->ExceptionCheck() && manager && name) {
        jobject info = env->CallObjectMethod(manager, env->GetMethodID(env->GetObjectClass(manager),
            "getPackageInfo", "(Ljava/lang/String;I)Landroid/content/pm/PackageInfo;"), name, 0);
        if (!env->ExceptionCheck() && info) {
            auto* text = static_cast<jstring>(env->GetObjectField(info,
                env->GetFieldID(env->GetObjectClass(info), "versionName", "Ljava/lang/String;")));
            if (!env->ExceptionCheck() && text) {
                if (const char* chars = env->GetStringUTFChars(text, nullptr)) { version = chars; env->ReleaseStringUTFChars(text, chars); }
            }
        }
    }
    if (env->ExceptionCheck()) env->ExceptionClear();
    return version.find_first_of(" \r\n()") == std::string::npos ? version : "";
}
constexpr uint64_t kDecoderRateHook = 90;

// Multi-layer HEVC (spatial video, Dolby Vision Profile 20) goes to the headset's video/x-mvhevc
// hardware decoder where it has one (Quest 3: c2.qti.mvhevc.decoder, research/mvhevc_probe), in place
// of the base-view decoder or the software pair decoder. 0: no such decoder. '1': a Dolby Vision
// Profile 20 stream goes to the Dolby decoder, which applies the RPU. '2': the headset's Dolby decoder
// does not list Profile 20 (or there is none), every multi-layer stream stays on the MV-HEVC one.
// Debug builds: adb shell setprop debug.vrpp.mvhevc.hw 0 turns it off, 2 forces the second mode.
char mvhevc_hardware() {
    static const char found = [] {
        // Not on the XR2 Gen 1 headsets (Quest 2, Quest Pro, PICO Neo3, PICO 4: board "kona"), whatever
        // their codec list says; every newer chip is asked.
        char board[PROP_VALUE_MAX] = {};
        __system_property_get("ro.board.platform", board);
        AMediaCodec* views = std::string_view(board) == "kona" ? nullptr : AMediaCodec_createDecoderByType("video/x-mvhevc");
        if (!views) {
            __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "MV-HEVC hardware decoder absent (board %s)", board);
            return '\0';
        }
        AMediaCodec_delete(views);
        // The Dolby decoder must list Profile 20 itself (Quest 3 does, PICO Space Pro lists 5 and 8 only);
        // MpvVideoBridge reads the codec list and leaves the answer in the environment before any open.
        const char* listed = getenv("THRU3D_DOLBY_MULTIVIEW");
        const bool dolby = listed && listed[0] == '1';
        __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "MV-HEVC hardware decoder present (board %s, Dolby Vision Profile 20 decoder: %s)", board, dolby ? "yes" : "no");
        return dolby ? '1' : '2';
    }();
#ifndef NDEBUG
    char value[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.mvhevc.hw", value) > 0) {
        if (value[0] == '0') return '\0';
        if (value[0] == '2' && found) return '2';
    }
#endif
    return found;
}

std::string property(mpv_handle* core, const char* key);

// Whether HEVC larger than the GPU slots may play here (quest::tall_hevc_device). Debug builds:
// adb shell setprop debug.vrpp.mpv.tall_hevc 0 turns it off, 1 lets any headset try.
bool takes_tall_hevc() {
#ifndef NDEBUG
    char forced[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.mpv.tall_hevc", forced) > 0) return forced[0] == '1';
#endif
    char manufacturer[PROP_VALUE_MAX] = {}, brand[PROP_VALUE_MAX] = {}, device[PROP_VALUE_MAX] = {};
    __system_property_get("ro.product.manufacturer", manufacturer);
    __system_property_get("ro.product.brand", brand);
    __system_property_get("ro.product.device", device);
    return quest::tall_hevc_device(manufacturer, brand, device);
}

// The largest real video track of an opened file, before any decoder exists; 0x0 when unknown.
struct MainVideoTrack { int64_t width = 0, height = 0; std::string codec; };
MainVideoTrack main_video_track(mpv_handle* core) {
    int64_t count = 0;
    MainVideoTrack main;
    if (mpv_get_property(core, "track-list/count", MPV_FORMAT_INT64, &count) < 0) return main;
    for (int64_t i = 0; i < count && i < 64; ++i) {
        const auto prefix = "track-list/" + std::to_string(i) + "/";
        if (property(core, (prefix + "type").c_str()) != "video") continue;
        int albumart = 0;
        if (mpv_get_property(core, (prefix + "albumart").c_str(), MPV_FORMAT_FLAG, &albumart) >= 0 && albumart) continue;
        int64_t w = 0, h = 0;
        if (mpv_get_property(core, (prefix + "demux-w").c_str(), MPV_FORMAT_INT64, &w) >= 0 &&
            mpv_get_property(core, (prefix + "demux-h").c_str(), MPV_FORMAT_INT64, &h) >= 0 && w * h > main.width * main.height) {
            main = {w, h, property(core, (prefix + "codec").c_str())};
        }
    }
    return main;
}

// MediaCodec KEY_OPERATING_RATE for this file (decoder_operating_rate, from the fastest video track),
// plus KEY_FRAME_RATE (exact). Unknown rates leave both unset; priority stays real time.
void set_decoder_rate(mpv_handle* core, quest::FelStream* fel) {
    int64_t count = 0;
    double fps = 0.0;
    bool profile7 = false;
    if (mpv_get_property(core, "track-list/count", MPV_FORMAT_INT64, &count) >= 0) {
        for (int64_t i = 0; i < count && i < 64; ++i) {
            const auto prefix = "track-list/" + std::to_string(i) + "/";
            if (property(core, (prefix + "type").c_str()) != "video") continue;
            int albumart = 0;
            if (mpv_get_property(core, (prefix + "albumart").c_str(), MPV_FORMAT_FLAG, &albumart) >= 0 && albumart) continue;
            if (fel && property(core, (prefix + "dolby-vision-profile").c_str()) == "7") profile7 = true;
            double rate = 0.0;
            if (mpv_get_property(core, (prefix + "demux-fps").c_str(), MPV_FORMAT_DOUBLE, &rate) >= 0 &&
                std::isfinite(rate) && rate > fps) fps = rate;
        }
    }
    std::string options = "priority=0";
    const auto main = main_video_track(core);
    int rate = quest::decoder_operating_rate(fps, main.codec, main.width, main.height);
#ifndef NDEBUG
    // Device probes of the decoder fallback: force a rate the decoder cannot sustain.
    char forced[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.mpv.operating_rate", forced) > 0 && atoi(forced) > 0) rate = atoi(forced);
    // FFmpeg patch 0007 then emulates a decoder refusing the hints, exercising its retry.
    char reject[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.mpv.reject_hints", reject) > 0 && reject[0] == '1') setenv("THRU3D_MEDIACODEC_REJECT_HINTS", "1", 1);
    else unsetenv("THRU3D_MEDIACODEC_REJECT_HINTS");
    // FFmpeg patch 0009 then never takes an output buffer: the decoder fills up without a frame,
    // exercising the feed-stall bound and MPV's fallback.
    char stall[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.mpv.emulate_decoder_stall", stall) > 0 && stall[0] == '1') setenv("THRU3D_MEDIACODEC_EMULATE_STALL", "1", 1);
    else unsetenv("THRU3D_MEDIACODEC_EMULATE_STALL");
    // FFmpeg patch 0010 then skips non-reference pictures even while the decoder keeps up, so the
    // skip can be checked on a headset whose decoder never falls behind.
    char skip[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.mpv.skip_nonref", skip) > 0 && skip[0] == '1') setenv("THRU3D_MEDIACODEC_SKIP_NONREF", "1", 1);
    else unsetenv("THRU3D_MEDIACODEC_SKIP_NONREF");
#endif
    // FFmpeg patch 0015 then asks for the video/x-mvhevc decoder for multi-layer HEVC; "2" keeps a
    // Dolby Vision Profile 20 stream on it too, "1" gives that one to the Dolby decoder.
    if (const char views[2] = {mvhevc_hardware(), 0}; views[0]) setenv("THRU3D_MEDIACODEC_MVHEVC", views, 1);
    else unsetenv("THRU3D_MEDIACODEC_MVHEVC");
    if (rate > 0) options += ",operating_rate=" + std::to_string(rate);
    // MediaCodec KEY_FRAME_RATE, the exact rate (FFmpeg patch 0012): PICO OS 6's system video
    // enhancement asks about each decoder and read 0 fps from operating-rate alone (2026-12 logs).
    if (fps >= 1.0 && fps <= 240.0) {
        char exact[32];
        snprintf(exact, sizeof(exact), ",frame_rate=%.3f", fps);
        options += exact;
    }
    if (fel && profile7) {
        int cookie = fel->attach();
        if (cookie) options += ",quest_fel_session=" + std::to_string(cookie);
        // The BL and EL random access points in a remux need not coincide.
        // Give the EL a GOP of preroll for exact seeks. Fast seeks retain
        // the user's ordinary keyframe selection and can start on BL alone.
        if (cookie) {
            // Raw M2TS seeks land on a PES near the requested time, not on
            // the preceding CLPI entry. Allow for the decoder to discard up
            // to a BL GOP before the next independent EL access point.
            const bool transport = property(core, "file-format") == "mpegts";
            mpv_set_property_string(core, "file-local-options/hr-seek-demuxer-offset",
                                    transport ? "3.0" : "1.0");
        }
    }
    mpv_set_property_string(core, "file-local-options/vd-lavc-o", options.c_str());
    __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Decoder options %s", options.c_str());
}

std::string property(mpv_handle* core, const char* key) {
    char* text = mpv_get_property_string(core, key);
    std::string value = text ? text : ""; mpv_free(text); return value;
}
std::string capture_metadata(mpv_handle* core) {
    auto value = property(core, "metadata/by-key/thru3d_mode");
    if (value.empty()) value = property(core, "metadata/by-key/THRU3D_MODE");
    return value.size() <= 4096 ? value : "";
}
bool hidden_lead(mpv_handle* core) { return !property(core, "metadata/by-key/thru3d_lead").empty(); }
std::string seconds_property(mpv_handle* core, const char* key) {
    double value = 0;
    if (mpv_get_property(core, key, MPV_FORMAT_DOUBLE, &value) < 0 || !std::isfinite(value)) return "";
    return std::to_string(value);
}
std::string media_position(mpv_handle* core, const char* key) {
    double value = 0;
    if (mpv_get_property(core, key, MPV_FORMAT_DOUBLE, &value) < 0 ||
        !std::isfinite(value) || std::abs(value) > static_cast<double>(std::numeric_limits<int64_t>::max()/1000000)) return "null";
    // Negative startup values are allowed by MPV's AO-delay-aware property.
    return std::to_string(static_cast<int64_t>(std::llround(value*1000000)));
}
const mpv_node* member(const mpv_node& node, const char* key) {
    if (node.format != MPV_FORMAT_NODE_MAP) return nullptr;
    for (int i = 0; i < node.u.list->num; ++i)
        if (std::string(node.u.list->keys[i]) == key) return &node.u.list->values[i];
    return nullptr;
}
std::string node_text(const mpv_node& node, const char* key) {
    const auto* value = member(node, key);
    return value && value->format == MPV_FORMAT_STRING ? value->u.string : "";
}
/** sub-add gives the tracks of a file no language, and one IDX holds several: its own header still names it. */
std::string track_language(const mpv_node& track) {
    auto language = node_text(track, "lang");
    const auto* metadata = language.empty() && node_text(track, "codec") == "dvd_subtitle" ? member(track, "metadata") : nullptr;
    return metadata && metadata->format == MPV_FORMAT_NODE_MAP ? node_text(*metadata, "language") : language;
}
bool node_flag(const mpv_node& node, const char* key) {
    const auto* value = member(node, key);
    return value && value->format == MPV_FORMAT_FLAG && value->u.flag;
}
// Integer track fields (channel count, sample rate) for the player's info page; 0 when absent.
int64_t node_integer(const mpv_node& node, const char* key) {
    const auto* value = member(node, key);
    return value && value->format == MPV_FORMAT_INT64 ? value->u.int64 : 0;
}
quest::AbandonedHardware& abandoned_hardware() {
    static quest::AbandonedHardware memory;
    return memory;
}
struct OwnedNode { mpv_node value{}; ~OwnedNode() { mpv_free_node_contents(&value); } };
struct ActiveFlag {
    std::atomic<bool>& flag;
    explicit ActiveFlag(std::atomic<bool>& value) : flag(value) { flag.store(true); }
    ~ActiveFlag() { flag.store(false); }
};
bool extension_available() {
    auto version = reinterpret_cast<uint32_t (*)()>(dlsym(RTLD_DEFAULT, "mpv_quest_source_frame_api_version"));
    return version && version() == QUEST_MPV_SOURCE_FRAME_API_VERSION;
}
using Phase = quest::SourceSlotPhase;
struct Slot {
    GLuint color = 0, fbo = 0;
    GLsync fence = nullptr;
    Phase phase = Phase::free;
    uint64_t token = 0;
    bool allow_repeat = false;
    bool fel_composited = false;
    int out_width = 0, out_height = 0; // color size; smaller than the source when output is capped
    quest_mpv_source_frame ticket{};
    quest_mpv_spatial_metadata spatial{};
    // Direct mode: the decoder's own image (exported by MPV, owned here) instead of an RGBA copy;
    // `color` is then only MPV's tiny render target. Deleted when the slot is dropped or retired.
    AImage* image = nullptr;
    AHardwareBuffer* buffer = nullptr;
    int buffer_width = 0, buffer_height = 0;
};
void drop_image(Slot& slot) {
    if (slot.image) AImage_delete(slot.image);
    slot.image = nullptr; slot.buffer = nullptr; slot.buffer_width = slot.buffer_height = 0;
}
bool slot_fence_complete(const Slot& slot) {
    const auto result = glClientWaitSync(slot.fence, 0, 0);
    require(result != GL_WAIT_FAILED, "MPV source slot fence poll failed");
    return result == GL_ALREADY_SIGNALED || result == GL_CONDITION_SATISFIED;
}

// Adapted from JZW5614's Dream Pro community fork (https://github.com/JZW5614/Thru3D-Media-Player-for-dream-pro,
// d47eb9d5b): the JNI acquire takes the newest ready slot even before its producer fence signals and makes the
// owner context wait on the GPU instead of skipping the frame. On for QIYU's VR700 runtime only (main.gd ->
// setAcquireWait); Quest 2 showed neither gain nor cost (2026-11-30). debug.vrpp.mpv.acquire_wait=1/0 overrides.
std::atomic<bool> acquire_wait_runtime{false};
bool acquire_wait_enabled() {
    char value[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.mpv.acquire_wait", value) > 0) return value[0] == '1';
    return acquire_wait_runtime.load();
}
thread_local bool in_acquire_jni = false;
struct AcquireJniScope final {
    const bool previous = in_acquire_jni;
    AcquireJniScope() { in_acquire_jni = true; }
    ~AcquireJniScope() { in_acquire_jni = previous; }
};

// MPV ordinary APIs belong exclusively to control_thread. Render APIs and all
// producer GL operations belong exclusively to render_thread. Neither a callback
// nor the render thread waits for a control-thread operation to return.
struct Source final {
    std::atomic<uint64_t> capture_owner{0};
    const EGLDisplay display = eglGetCurrentDisplay();
    const EGLContext owner_context = eglGetCurrentContext();
    const std::thread::id owner_thread = std::this_thread::get_id();
    const std::string path;
    const bool hardware, audio, exact_start;
    const int start_ms;
    const bool network_interleave_compat;
    const std::chrono::steady_clock::time_point created_at = std::chrono::steady_clock::now();
    std::atomic<int64_t> initialized_us{-1}, renderer_ready_us{-1}, load_submitted_us{-1}, file_loaded_us{-1}, first_published_us{-1};
    int64_t startup_us() const {
        return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - created_at).count();
    }
    // Extra audio tracks beside the video (location, title), e.g. a clone-voice M4A. Added unselected
    // once the file loads; a track that fails to open is logged and skipped.
    const std::vector<std::pair<std::string, std::string>> audio_files;
    bool required_primary_audio = false; // fixed before start(); split A/V, not optional dubbing
    bool live_mirror = false;
    bool silent = false; // fixed before start(): the sound is timed by the null output, not played
    // Preflight confirmed two-PID MVC in a transport stream; only then is its pairing demuxer named.
    bool ts_mvc = false;
    // Frame-sequential 3D. fs3d: the preflight's frame grid ("start=..:fps=..:first=.."); the decoder
    // then returns pictures to memory and the pairing filter joins each eye pair into full side by
    // side, the same left-first packing the MVC route delivers. fs3d_detect: an ordinary open of a
    // local file may look, off the playback path, for the file's own frame-sequential signal.
    std::string fs3d;
    bool fs3d_detect = false;
    bool fs3d_checked = false; // control thread
    std::thread fs3d_thread;
    std::shared_ptr<quest::DiscProbe> fs3d_control;
    const std::vector<std::pair<std::string, std::string>> subtitle_files;
    std::atomic<bool> closing{false}, abandoned{false}, done{false}, render_ready{false};
    // Diagnostics only: where a close is waiting, so a source that never finishes closing
    // (it keeps its registry slot) names the step that hangs. Never read by playback logic.
    std::atomic<int64_t> close_requested_us{-1};
    std::atomic<const char*> close_stage{"open"}, render_stage{"open"};
    void note_close_requested() { int64_t unset = -1; close_requested_us.compare_exchange_strong(unset, startup_us()); }
    std::atomic<bool> render_failed{false}, render_pending{true}, force_redraw{false};
    std::atomic<bool> force_texture_redraw{false};
    std::atomic<bool> core_eof{false};
    std::atomic<bool> seek_in_progress{false}, render_in_progress{false};
    std::atomic<uint64_t> stale_seek_frames_discarded{0};
    std::atomic<uint64_t> seek_retry_floor{0}, seek_render_failure_floor{0}, seek_render_retries{0};
    std::atomic<uint64_t> dimensions{0}, last_epoch{0}, epoch_floor{0};
    std::atomic<int> source_rotation{0}; // output-frame rotation; RGBA bakes it once, decoder images do not
    std::atomic<uint64_t> rendered{0}, skipped{0}, published{0}, acquired{0}, released{0};
    std::atomic<uint64_t> ready_server_waits{0};
    const bool acquire_wait = acquire_wait_enabled();
    std::atomic<uint64_t> superseded_decoder_images{0}, decoder_recycle_waits{0};
    std::atomic<uint64_t> producer_render_us{0}, producer_slow_renders{0}; // frame renders on the producer thread
    std::atomic<uint64_t> seeks_started{0}, seeks_completed{0}, invalid_frames{0};
    std::atomic<uint64_t> listening_cache_refreshes{0};
    // The last rejected ticket, so a source that never publishes can be diagnosed.
    std::atomic<uint64_t> invalid_flags{0}, invalid_frame_id{0};
    std::atomic<int64_t> invalid_pts_us{0};
    std::atomic<uint64_t> audio_commands_applied{0};
    // RVM sessions cap presented source frames (0 = every frame). Decimation uses
    // each frame's scheduled display time, before its full-size render.
    std::atomic<int> max_fps{0};
    std::atomic<bool> cadence_reset{true};
    std::atomic<uint64_t> cadence_skipped{0}, cadence_untimed{0};
    // Output width cap (0 = source size). MPV scales into the smaller color in its single pass,
    // cutting the per-frame RGBA write, the bridge copy and Godot's sampling bandwidth.
    std::atomic<int> max_output_width{0};
    // Direct mode (Alpha): publish MPV's exported MediaCodec images; no full-resolution RGBA render.
    std::atomic<bool> direct{false};
    // MV-HEVC probe (render thread): views per decoder image once known, and the pair drawing.
    int probe_views = 0; int64_t probe_draw_us = 0; uint64_t probe_draws = 0;
    quest::MvhevcViews probe_view_draw;
    // P7 uses two independent codecs, never the multiview decoder. The
    // ordinary compositor surface cannot carry the second texture.
    const bool fel_device = quest::fel_supported();
    const bool tall_device = takes_tall_hevc();
    std::atomic<bool> fel_reopen{false};
    quest::FelStream fel;
    quest::FelGpu fel_gpu;
    // FFmpeg patch 0002 parses this stream's Profile 20 RPUs for the view draw (set from its log line).
    std::atomic<bool> dolby_views{false}; bool dolby_views_missing = false;
    std::atomic<uint64_t> probe_joined_frames{0};
    bool hardware_remembered_abandoned = false; // create(): this open starts in software
    std::atomic<bool> multiview{false}; // this file's video went to the two-view hardware decoder
    // Frames are handed out in order, the oldest not yet taken first, instead of only the newest: a consumer that
    // runs a little late now and then (2D->3D beside its inference) lost the frame before the newest each time,
    // 113 of 2533 frames of a 60 fps file on a Quest 3. More than ORDERED_BACKLOG frames behind, the oldest go.
    std::atomic<bool> ordered{false};
    std::atomic<uint64_t> ordered_late{0}, ordered_dropped{0};
    static constexpr int ORDERED_BACKLOG = 2;
    // Normal playback: export the decoder image only where the output cap leaves it full size;
    // a wider source keeps the scaled RGBA render. Alpha exports at full size whatever the cap.
    std::atomic<bool> direct_keeps_cap{false};
    std::atomic<bool> dolby_profile5{false};
    // MediaCodec decoders that opened with Profile 5 RPU parsing (one per decoder init).
    std::atomic<int> dolby_rpu_decoders{0};
    quest::LogModuleTrail log_modules;
    // A second client reads the core's log on its own thread: when the control thread is stuck in a
    // libmpv call, this still shows the module the core thread stopped in (names and milestones only).
    quest::LogModuleTrail core_log;
    quest::ControlCall control_call;
    mpv_handle* watch = nullptr;
    std::thread watch_thread;
    std::atomic<bool> watch_stop{false};
    // Once HDR is observed, keep MPV's full color pass for this source session.
    // This also covers HDR10, HLG and the HDR-compatible base of Dolby Profile 8.
    std::atomic<bool> hdr_source{false};
    // A layer session whose decoder fell back to software: mediacodec_embed cannot show its frames.
    std::atomic<bool> software_fallback{false};
    bool software_decoder = false; // event thread: MPV fell back to its software decoder on the layer
    // Event thread: when MPV last abandoned a decoder mid-stream (startup_us), -1 before that.
    // Images the abandoned MediaCodec already handed out have no buffer any more.
    std::atomic<int64_t> decoder_abandoned_us{-1};
    std::atomic<int> abandoned_images_dropped{0};
    // MPV started decoding afresh at an audio timestamp jump (see quest::playback_reset).
    std::atomic<int64_t> playback_reset_us{-1};
    std::atomic<int> reset_images_dropped{0};
    std::atomic<bool> interleave_suspect{false};
    std::atomic<bool> server_busy{false}; // the opening request got a 503 or 409 and is being asked again
    std::atomic<int64_t> received_bytes{-1}; // what the player's relay has received for this source; -1 when it is not read through it
    std::atomic<bool> color_conversion_ready{false};
    std::atomic<uint64_t> dolby_frames{0};
    std::atomic<bool> cadence_target_ns{false};
    uint64_t subtitle_requests = 0, desired_subtitle_command = 0; // commands_mutex
    uint64_t subtitle_command_applied = 0, subtitle_sequence = 0; // control thread
    std::vector<int64_t> subtitle_track_ids; // commands_mutex
    int desired_subtitle_id = 0;
    bool subtitle_dirty = false;
    double desired_subtitle_delay = 0.0, subtitle_delay_applied = 0.0;
    uint64_t desired_subtitle_delay_command = 0;
    bool subtitle_delay_dirty = false;
    // Optional text-only companion. Its commands never invalidate the primary cue.
    int desired_secondary_id = 0, secondary_id_applied = 0;
    double desired_secondary_delay = 0.0, secondary_delay_applied = 0.0;
    uint64_t secondary_requests = 0, desired_secondary_command = 0, secondary_command_applied = 0;
    bool secondary_dirty = false;
    std::vector<int64_t> text_subtitle_track_ids;
    std::string secondary_narration_queue = "{}";
    int64_t secondary_queue_poll_ns = 0;
    uint64_t secondary_queue_sequence = 0, secondary_queue_epoch = 0, secondary_queue_command = 0;
    std::string secondary_queue_track;
    struct SubtitleFile { uint64_t request = 0; std::string location, title; int replace_id = 0; };
    SubtitleFile pending_subtitle_file; // commands_mutex; one optional file at a time
    uint64_t subtitle_file_requests = 0;
    bool subtitle_file_busy = false;
    bool companions_queued = false; // commands_mutex; once per playback
    std::vector<std::pair<std::string, std::string>> pending_audio_files, pending_caption_files;
    uint64_t subtitle_file_completed = 0; // status_mutex
    int64_t subtitle_file_track = 0; // 0 means the optional load failed
    // Alpha plan B: the layer holds each frame until its mask is ready; audio waits as long. commands_mutex
    double desired_audio_delay = 0.0; bool audio_delay_dirty = false;
    std::string subtitle_snapshot; // status_mutex
    uint64_t published_subtitle_sequence = 0; // status_mutex
    int64_t published_subtitle_ns = 0; // status_mutex
    std::atomic<int64_t> narration_poll_ns{0};
    std::string narration_queue = "{}"; // status_mutex; never in ordinary player diagnostics
    int64_t queue_poll_ns = 0;
    uint64_t queue_sequence = 0, queue_epoch = 0, queue_command = 0;
    std::string queue_track;
    using PgsRead = int (*)(mpv_handle*, int, int, double, quest_mpv_pgs_callback, void*);
    PgsRead pgs_read = nullptr; // control thread; optional independently versioned API
    std::atomic<double> caption_eye_shape{0.0}; // one eye's picture of a full-size 3D film; see pgs_canvas
    quest::PgsImage pgs_image; // control thread only
    uint64_t pgs_version = 0, pgs_epoch = 0, pgs_command = 0;
    int pgs_track = 0;
    bool pgs_copy_failed = false;
    std::vector<uint8_t> published_pgs_pixels; // status_mutex
    uint64_t published_pgs_version = 0; // status_mutex
    std::mutex frames_mutex, commands_mutex, status_mutex, wait_mutex;
    std::condition_variable wake;
    // The render bridge may hold all five of its slots as borrowed Alpha colors while MPV renders
    // ahead; slots allocate lazily, so playback that copies uses about three.
    std::array<Slot, 7> slots;
    uint64_t token_sequence = 0, last_acquired_token = 0; // guarded by frames_mutex
    uint64_t last_acquired_id = 0, last_acquired_epoch = 0;
    quest_mpv_source_frame final_ticket{}; // frames_mutex; resolved by a retained render after core EOF
    bool awaiting_seek_event = false; // control thread only
    bool desired_play = false, playing_dirty = false;
    double desired_speed = 1.0; bool speed_dirty = false; // commands_mutex; last request wins
    double desired_listening_cache = 0.0; bool listening_cache_dirty = false;
    // No reading ahead while held (an internet speed test needs the line to itself). read_hold_active belongs to the source thread.
    bool desired_read_hold = false, read_hold_dirty = false, read_hold_active = false;
    int pending_steps = 0; // commands_mutex; frames to move on while paused
    // Set from the first step until playback resumes: the frame cadence cap must not drop a stepped
    // frame, and the sound of the moment it takes stays off.
    std::atomic<bool> step_mode{false};
    std::atomic<uint64_t> frame_steps{0};
    quest::FrameStepWatch step_watch; // control thread only
#ifndef NDEBUG
    // One outstanding forward step, only for the bounded offline motion probe.
    bool debug_step_pending = false; // commands_mutex
    std::atomic<bool> debug_step_active{false};
    std::atomic<uint64_t> debug_steps_applied{0}, debug_step_images{0};
#endif
    int64_t pending_seek_ms = -1;
    bool pending_seek_exact = true; // commands_mutex; coalesced with the target
    bool pending_seek_forward = false; // commands_mutex; a speed-mode skip forward (see forward_keyframe_seek)
    std::atomic<uint64_t> forward_keyframe_seeks{0};
    std::atomic<bool> last_seek_exact{true};
    std::vector<int64_t> audio_track_ids; // commands_mutex; from actual MPV track-list
    int desired_audio_id = -1; double desired_volume = 100; bool desired_mute = false, audio_dirty = false;
    int desired_file_step = 0; bool desired_whisper = false; uint64_t whisper_request = 0; bool whisper_dirty = false; // commands_mutex
    int whisper_level = 0, file_volume_step = 0; uint64_t whisper_serial = 0; std::string whisper_error; // control thread
    std::string desired_surround, surround_folder; bool surround_dirty = false; uint64_t surround_request = 0; // commands_mutex
    bool surround_active = false; uint64_t surround_serial = 0; std::string surround_error, recorded_layout; // control thread
    std::shared_ptr<quest::audio::Stage> room; // set before the control loop starts
    quest::audio::LayoutState audio_layouts; // control thread, scoped to this file
    int capture_layout_track = 0;
    std::string last_audio_route;
    double narration_gain = 1.0; bool narration_gain_dirty = false; // temporary; never changes aid/base volume
    uint64_t snapshot_sequence = 0; // control thread only
    std::string http_proxy; // Immutable after create. The handle owns only this one network source.
    std::string state = "opening", details = "{}", refused_video = "null", error, render_error, tls_ca_file, failure_reason, failure_stage;
    int mpv_failure_code = 0; // status_mutex
    int failure_http_status = 0; // status_mutex
    quest::PlaybackFailure source_failure; // control thread, opening hints only
    bool hls_loopback_seen = false; // control thread; MPV patch 0011 met a sender-loopback HLS reference
    double pixel_aspect = 1.0; // status_mutex; output coordinates remain packed source pixels
    std::string stereo_mode; // status_mutex; MPV's demuxed stereo-in, never inferred from title
    std::atomic<bool> hardware_decoding{false};
    /** Insta360 recording: the panorama is drawn here from MPV's lens picture and the film's other one. In layer
     * mode the layer copy draws it instead, and this only passes seeks on. Immutable after create. */
    std::shared_ptr<quest::insv::Film> insv;
    int insv_width = 0; // the panorama's width in the eye buffers' path; half as high
    bool insv_hold = false; // source thread: MPV is paused until the second lens has data again
    /** Playing backwards. The control thread takes the video track from MPV, so its decoder leaves the surface, and
     * gives it back before the seek that ends it. To everything else this source is paused at the place it was left,
     * and nothing here runs unless the viewer asks for it. Off the compositor's layer the pictures come through a
     * queue, which the render thread empties into its slots. */
    quest::reverse::State reverse_state;
    struct ReverseWish { bool start = false; int64_t start_ms = -1, seek_ms = -1; bool playing = false, playing_dirty = false; std::string path; };
    ReverseWish reverse_wish;                           // commands_mutex
    std::atomic<bool> reversing{false};                 // from the request on
    std::unique_ptr<quest::reverse::Player> backwards;  // control thread, as all below
    std::string backwards_track;
    bool backwards_hold = false;                        // MPV reads nothing ahead meanwhile
    std::shared_ptr<quest::reverse::Pictures> backwards_pictures; // frames_mutex; null on the layer
    uint64_t backwards_frame = 0;                       // frames_mutex: the last picture's number
    int64_t backwards_failed_us = -1;
    int64_t restoring_until_us = -1;                    // MPV has the video track again and shows nothing yet
    std::thread control_thread, render_thread;
    // Layer mode: MediaCodec decodes straight into this OpenXR swapchain surface (vo=mediacodec_embed)
    // and the runtime compositor shows it. There is no render thread and no frame image: each
    // playback restart (open, seek) and a few position updates per second publish a frame
    // identity only, so the owner's pair/seek/EOF bookkeeping runs unchanged.
    jobject layer_surface = nullptr; // global reference, deleted with the source
    bool software_layer = false;
    bool iso_input = false;
    int iso_playlist = -1; // explicit DVD/Blu-ray title; -1 keeps the longest, -2 plays the disc menu
    int network_cache_mib = 256; // forward demux cache; the bridge raises it only with memory to spare
    int layer_width = 4096, layer_height = 4096;
    JavaVM* vm = nullptr;
    bool layer() const { return layer_surface != nullptr; }
    uint64_t layer_token = 0, layer_frame = 0; // frames_mutex
    int64_t layer_pts_us = -1;                 // frames_mutex
    std::chrono::steady_clock::time_point layer_published_at{}; // control thread
    double layer_published_position = -1;                       // control thread

    Source(std::string file, bool hw, bool with_audio, int position,
           std::vector<std::pair<std::string, std::string>> extra_audio = {},
           std::vector<std::pair<std::string, std::string>> extra_subtitles = {}, bool precise_start = true,
           jobject surface = nullptr, JavaVM* java = nullptr,
           bool software = false, int surface_width = 4096, int surface_height = 4096, bool disc_input = false,
           std::string ca_file = {}, bool interleave_compat = false)
        : path(std::move(file)), hardware(hw), audio(with_audio), exact_start(precise_start), start_ms(position), network_interleave_compat(interleave_compat),
          audio_files(std::move(extra_audio)), subtitle_files(std::move(extra_subtitles)), last_seek_exact(precise_start),
          layer_surface(surface), software_layer(software), iso_input(disc_input), layer_width(surface_width), layer_height(surface_height), vm(java) {
        tls_ca_file = std::move(ca_file);
        require(display != EGL_NO_DISPLAY && owner_context != EGL_NO_CONTEXT,
                "MPV source must start in the Godot GLES owner context");
    }
    void start() { control_thread = std::thread([this] { control(); }); }
    ~Source() {
        closing.store(true); abandoned.store(true); wake.notify_all();
        if (control_thread.joinable()) control_thread.join();
        // Started by the control thread, so only looked at once that thread has ended.
        if (fs3d_control) fs3d_control->cancelled.store(true);
        if (fs3d_thread.joinable()) fs3d_thread.join();
        // MPV no longer renders into the surface: the core was destroyed by the control thread.
        if (layer_surface && vm) {
            JNIEnv* env = nullptr; bool attached = false;
            if (vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_EDETACHED) {
                attached = vm->AttachCurrentThread(&env, nullptr) == JNI_OK;
            }
            if (env) env->DeleteGlobalRef(layer_surface);
            if (attached) vm->DetachCurrentThread();
        }
    }
    /** Whether this film can be played backwards; the owner checks the source and the effects. */
    bool reversible() const {
        return !software_layer && !iso_input && !insv && !live_mirror && fs3d.empty() && hardware_decoding.load() &&
            dimensions.load() && source_rotation.load() == 0 && !dolby_profile5.load() && !dolby_views.load() &&
            !fel_reopen.load() && !multiview.load() && !software_fallback.load() && !fel.available();
    }
    /** The time of the picture the owner took last. */
    int64_t shown_us() {
        std::lock_guard<std::mutex> lock(frames_mutex);
        if (layer()) return layer_pts_us;
        for (const auto& slot : slots) if (slot.token == last_acquired_token && slot.ticket.frame_id == last_acquired_id) return slot.ticket.media_pts_us;
        return -1;
    }
    void begin_backwards(mpv_handle* core, int64_t from_ms, bool play, const std::string& view) {
        checked(mpv_set_property_string(core, "pause", "yes"), "MPV pause before playing backwards");
        double here = 0;
        if (from_ms < 0) from_ms = mpv_get_property(core, "time-pos", MPV_FORMAT_DOUBLE, &here) >= 0 && std::isfinite(here) ?
            static_cast<int64_t>(std::ceil(std::max(here, 0.0) * 1000.0)) : reverse_state.position_us.load() / 1000;
        if (backwards) { backwards->seek(from_ms * 1000); backwards->play(play); return; }
        quest::reverse::Config wish;
        wish.path = view.empty() ? path : view; wish.authorities = tls_ca_file; wish.proxy = http_proxy;
        wish.from_us = from_ms * 1000; wish.playing = play;
        double number = 0;
        if (mpv_get_property(core, "demuxer-start-time", MPV_FORMAT_DOUBLE, &number) >= 0 && std::isfinite(number))
            wish.zero_us = static_cast<int64_t>(std::llround(number * 1e6));
        if (mpv_get_property(core, "container-fps", MPV_FORMAT_DOUBLE, &number) >= 0 && std::isfinite(number)) wish.fps = number;
        const auto transfer = property(core, "video-params/gamma");
        if (!layer()) {
            // MPV's own pictures there are SDR.
            if (transfer == "pq" || transfer == "hlg") wish.tone = transfer == "pq" ? quest::reverse::Tone::pq : quest::reverse::Tone::hlg;
            if (mpv_get_property(core, "video-params/max-luma", MPV_FORMAT_DOUBLE, &number) >= 0 && std::isfinite(number) && number > 203) wish.peak_nits = number;
        } else if (transfer == "pq" || transfer == "hlg")
            wish.data_space = ADATASPACE_STANDARD_BT2020 | ADATASPACE_RANGE_FULL | (transfer == "pq" ? ADATASPACE_TRANSFER_ST2084 : ADATASPACE_TRANSFER_HLG);
        snapshot(core); // paused, as it stays until the end
        ANativeWindow* window = nullptr;
        std::shared_ptr<quest::reverse::Pictures> pictures;
        if (!layer()) {
            const auto packed = dimensions.load();
            pictures = std::make_shared<quest::reverse::Pictures>(static_cast<int>(packed >> 32), static_cast<int>(packed & 0xffffffffu));
            window = pictures->window();
        } else {
            JNIEnv* env = nullptr; bool attached = false;
            if (vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_EDETACHED)
                attached = vm->AttachCurrentThread(&env, nullptr) == JNI_OK;
            if (env) window = ANativeWindow_fromSurface(env, layer_surface);
            if (attached) vm->DetachCurrentThread();
        }
        backwards_failed_us = -1;
        backwards_track = property(core, "vid");
        if (!window || backwards_track.empty() || backwards_track == "no" || mpv_set_property_string(core, "vid", "no") < 0) {
            if (window) ANativeWindow_release(window);
            backwards_track.clear();
            reverse_state.fault = static_cast<int>(quest::reverse::Fault::surface);
            reverse_state.phase = static_cast<int>(quest::reverse::Phase::failed);
            backwards_failed_us = startup_us();
            return;
        }
        if (pictures) {
            // The renderer still has MPV's last picture, and with it the decoder that is to go. Two 8K decoders at
            // once take all the memory a headset has.
            letting_go.store(true);
            for (int tries = 0; tries < 250 && letting_go.load() && !closing.load(); ++tries) {
                wake.notify_all();
                std::this_thread::sleep_for(std::chrono::milliseconds(2));
            }
            std::lock_guard<std::mutex> lock(frames_mutex); backwards_pictures = pictures;
        }
        backwards = std::make_unique<quest::reverse::Player>(window, wish, reverse_state);
    }
    /** The player first, whose surface the queue is. The render thread lets go of its own share by itself. */
    void drop_backwards() {
        backwards.reset();
        std::lock_guard<std::mutex> lock(frames_mutex);
        backwards_pictures.reset();
    }
    /** MPV gets the surface and its video track back; the seek that follows shows its first picture. */
    void end_backwards(mpv_handle* core) {
        drop_backwards();
        reverse_state.phase = static_cast<int>(quest::reverse::Phase::off);
        backwards_failed_us = -1;
        if (!backwards_track.empty()) {
            checked(mpv_set_property_string(core, "vid", backwards_track.c_str()), "MPV video after playing backwards");
            backwards_track.clear();
            restoring_until_us = startup_us() + 5000000;
        }
        reversing.store(false);
    }
    /** Layer mode: announce the frame now on the surface (a new epoch after each seek). */
    void publish_layer(mpv_handle* core, bool restart) {
        double position = 0;
        if (mpv_get_property(core, "time-pos", MPV_FORMAT_DOUBLE, &position) < 0 || !std::isfinite(position)) return;
        if (software_layer) {
            double shown = 0;
            if (mpv_get_property(core, "video-pts", MPV_FORMAT_DOUBLE, &shown) >= 0 && std::isfinite(shown) && shown >= 0)
                position = shown;
        }
        // The 200 ms poll compares MPV's own value: a paused source just before zero is not a new frame.
        const double reported = position;
        position = quest::shown_position(position);
        if (!dimensions.load()) return;
        // Profile 5 shows wrong on the layer (green IPT-PQ): never announce it, so Godot reopens on
        // the eye buffers before any of these frames is shown. A rotated source keeps its coded
        // orientation on the surface; the frame names the rotation and Godot turns the layer.
        if (dolby_profile5.load()) return;
        std::lock_guard<std::mutex> lock(frames_mutex);
        // seek() raised the floor before the command ran; the restart that follows starts it.
        if (!restart && last_epoch.load() < epoch_floor.load()) return;
        last_epoch.store(std::max<uint64_t>({last_epoch.load(), epoch_floor.load(), 1}));
        layer_pts_us = static_cast<int64_t>(std::llround(position * 1e6));
        ++layer_frame; layer_token = ++token_sequence; published.fetch_add(1); rendered.fetch_add(1);
        int64_t unset = -1; first_published_us.compare_exchange_strong(unset, startup_us());
        layer_published_at = std::chrono::steady_clock::now(); layer_published_position = reported;
    }
    /** A local H.264/HEVC file at a frame-sequential frame rate that opened as 2D: read a few of
     * its packets on a side thread for a frame packing SEI. Playback never waits for it; a tagged
     * file changes the reported stereo mode to "al"/"ar" and the owner decides what to do. */
    void detect_frame_sequential(mpv_handle* core, int64_t width, int64_t height, const std::string& stereo) {
        if (fs3d_checked) return;
        fs3d_checked = true;
        if (!fs3d_detect || !fs3d.empty() || software_layer || iso_input || live_mirror) return;
        if (!stereo.empty() && stereo != "mono" && stereo != "no") return;
        const bool descriptor = path.rfind("fd://", 0) == 0;
        if (!descriptor && (path.empty() || path.front() != '/')) return;
        const auto codec = property(core, "current-tracks/video/codec");
        if (codec != "h264" && codec != "hevc") return;
        double fps = 0;
        if (mpv_get_property(core, "container-fps", MPV_FORMAT_DOUBLE, &fps) < 0 || !(fps >= 47.0 && fps <= 121.0)) return;
        if (width > 1920 || height > 1088) return;
        fs3d_control = std::make_shared<quest::DiscProbe>(quest::DiscProbe::Clock::now() + std::chrono::seconds(10));
        const std::string file = descriptor ? "/proc/self/fd/" + path.substr(5) : path;
        fs3d_thread = std::thread([this, file, control = fs3d_control] {
            try {
                const auto info = quest::probe_fs3d(file, tls_ca_file, *control, true);
                if (!info.tagged || control->cancelled.load()) return;
                { std::lock_guard<std::mutex> lock(status_mutex); stereo_mode = info.right_first ? "ar" : "al"; }
                __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Frame-sequential stereo signalled by the file (%s, %s eye first)",
                                    info.tag.c_str(), info.right_first ? "right" : "left");
            } catch (const std::exception&) {} // unreadable: the file keeps playing as it opened
        });
    }
    void owner() const {
        require(eglGetCurrentDisplay() == display && eglGetCurrentContext() == owner_context &&
                std::this_thread::get_id() == owner_thread, "MPV lease requires its Godot owner thread/context");
    }
    static void callback(void* opaque) noexcept {
        auto* source = static_cast<Source*>(opaque);
        source->render_pending.store(true); source->wake.notify_one();
    }
    static void* resolve(void* library, const char* name) {
        void* symbol = reinterpret_cast<void*>(eglGetProcAddress(name));
        return symbol ? symbol : dlsym(library, name);
    }
    void set_state(std::string value, std::string failure = "", int code = 0, std::string reason = "",
                   std::string stage = "", int http_status = 0) {
        std::lock_guard<std::mutex> lock(status_mutex);
        state = std::move(value);
        if (!failure.empty()) {
            error = std::move(failure); mpv_failure_code = code;
            failure_reason = std::move(reason); failure_stage = std::move(stage);
            failure_http_status = http_status;
        }
    }
    void clear_pgs() {
        if (!pgs_image.rgba.empty()) { pgs_image = {}; ++pgs_version; }
        pgs_track = 0;
    }
    static void pgs_callback(void* opaque, const quest_mpv_pgs_frame* frame) noexcept {
        auto* source = static_cast<Source*>(opaque);
        try {
            const bool changed = frame->changed || source->pgs_track != frame->track_id ||
                source->pgs_epoch != source->last_epoch.load() || source->pgs_command != source->subtitle_command_applied ||
                source->pgs_image.canvas_width != frame->canvas_width || source->pgs_image.canvas_height != frame->canvas_height ||
                (frame->num_parts > 0 && source->pgs_image.rgba.empty());
            if (frame->num_parts == 0) source->clear_pgs();
            else if (changed) { source->pgs_image = quest::compose_pgs(*frame); ++source->pgs_version; }
            source->pgs_track = frame->track_id;
            source->pgs_epoch = source->last_epoch.load();
            source->pgs_command = source->subtitle_command_applied;
        } catch (...) { source->clear_pgs(); source->pgs_copy_failed = true; }
    }
    void update_pgs(mpv_handle* core, bool valid) {
        double pts = 0;
        const auto packed = dimensions.load();
        const auto codec = property(core, "current-tracks/sub/codec");
        if (!pgs_read || !valid || !packed ||
            (codec != "hdmv_pgs_subtitle" && codec != "dvd_subtitle") ||
            mpv_get_property(core, "time-pos", MPV_FORMAT_DOUBLE, &pts) < 0 || !std::isfinite(pts) || pts < 0) {
            clear_pgs(); return;
        }
        const int width = static_cast<int>(packed >> 32), height = static_cast<int>(packed & 0xffffffffu);
        const auto canvas = quest::pgs_canvas(width, height, caption_eye_shape.load());
        pgs_copy_failed = false;
        if (pgs_read(core, canvas.width, canvas.height, pts, pgs_callback, this) < 0 || pgs_copy_failed) clear_pgs();
    }
    int add_subtitle_file(mpv_handle* core, const SubtitleFile& file) {
        const bool selected = file.replace_id > 0 && property(core, "sid") == std::to_string(file.replace_id);
        const bool secondary_selected = file.replace_id > 0 && property(core, "secondary-sid") == std::to_string(file.replace_id);
        const char* add[] = {"sub-add", file.location.c_str(), "auto", file.title.c_str(), nullptr};
        const int result = mpv_command(core, add);
        int64_t id = 0;
        OwnedNode tracks;
        if (result >= 0 && mpv_get_property(core, "track-list", MPV_FORMAT_NODE, &tracks.value) >= 0 && tracks.value.format == MPV_FORMAT_NODE_ARRAY) {
            for (int i = 0; i < tracks.value.u.list->num; ++i) {
                const auto& track = tracks.value.u.list->values[i];
                const auto* value = member(track, "id");
                if (node_text(track, "type") != "sub" || node_text(track, "external-filename") != file.location ||
                    !value || value->format != MPV_FORMAT_INT64 || value->u.int64 <= 0) continue;
                const auto codec = node_text(track, "codec");
                const bool supported = codec == "subrip" || codec == "ass" || codec == "ssa" || codec == "webvtt" ||
                    codec == "sami" || codec == "microdvd" || codec == "subviewer" || codec == "text" || codec == "ttml" ||
                    codec == "hdmv_pgs_subtitle" || codec == "dvd_subtitle";
                if (supported) { if (!id) id = value->u.int64; } // the first language of an IDX
                else {
                    const auto unwanted = std::to_string(value->u.int64);
                    const char* remove[] = {"sub-remove", unwanted.c_str(), nullptr};
                    mpv_command(core, remove);
                }
            }
        }
        // Add and validate first: a failed encoding change leaves the original track intact.
        if (id > 0 && file.replace_id > 0) {
            if (selected) mpv_set_property_string(core, "sid", std::to_string(id).c_str());
            if (secondary_selected) mpv_set_property_string(core, "secondary-sid", std::to_string(id).c_str());
            const auto old = std::to_string(file.replace_id);
            const char* remove[] = {"sub-remove", old.c_str(), nullptr};
            mpv_command(core, remove);
        }
        { std::lock_guard<std::mutex> lock(status_mutex); subtitle_file_completed = file.request; subtitle_file_track = id; }
        { std::lock_guard<std::mutex> lock(commands_mutex); subtitle_file_busy = false; }
        return static_cast<int>(id);
    }
    void clear_recorded_layout(mpv_handle* core) {
        if (!capture_layout_track) return;
        const char* remove[] = {"af", "remove", "@thru_capture_layout", nullptr};
        mpv_command(core, remove);
        capture_layout_track = 0; recorded_layout.clear();
    }
    void snapshot(mpv_handle* core) {
        const auto aid = property(core, "current-tracks/audio/id");
        const int active = quest::audio::Layout::number(aid);
        if (capture_layout_track != active) clear_recorded_layout(core);
        const auto capture_mode = capture_metadata(core);
        std::string input_layout, source_roles;
        const auto decoded_layout = active ? property(core, "audio-params/channels") : "";
        const auto* observed = audio_layouts.track(active);
        const auto* rejected = audio_layouts.failure(active);
        const auto* diagnostic = rejected ? rejected : observed;
        if (diagnostic) source_roles = diagnostic->roles;
        const auto layout_status = diagnostic ? diagnostic->status : "";
        const auto sample_format = diagnostic ? diagnostic->format : "";
        const auto layout_order = diagnostic ? diagnostic->order : "";
        // A captured mask is global metadata but applies only to our embedded
        // "Live audio" track. Adding an external dub must not inherit its af.
        std::string recorded_mask;
        if (!capture_mode.empty()) {
            recorded_mask = property(core, "metadata/by-key/THRU3D_AUDIO_CHANNEL_MASK");
            if (recorded_mask.empty()) recorded_mask = property(core, "metadata/by-key/thru3d_audio_channel_mask");
        }
        // All property reads happen before taking the status lock.
        const auto codec = property(core, "video-codec"), hwdec = property(core, "hwdec-current");
        const auto duration = property(core, "duration");
        const auto seekable = property(core, "seekable"), partial = property(core, "partially-seekable");
        const auto file_size = property(core, "file-size");
        const auto matrix = property(core, "video-params/colormatrix"), range = property(core, "video-params/colorlevels");
        const auto transfer = property(core, "video-params/gamma");
        const auto paused = insv_hold ? std::string("no") : property(core, "pause"); // reported as the buffering it is
        const auto audio_codec = property(core, "audio-codec"), ao = property(core, "current-ao");
        const auto volume = property(core, "volume"), mute = property(core, "mute");
        const auto rate = property(core, "audio-params/samplerate"), channels = property(core, "audio-params/channel-count");
        // A room takes every channel and leaves two for the ears.
        const bool in_room = room && room->state().renders;
        const auto output_channels = in_room ? std::string("2") : property(core, "audio-out-params/channel-count"), output_layout = in_room ? std::string("stereo") : property(core, "audio-out-params/channels");
        const auto avsync = property(core, "avsync"), cache_pause = insv_hold ? std::string("yes") : property(core, "paused-for-cache");
        const auto decoder_drops = property(core, "decoder-frame-drop-count");
        // Layer mode has no frame tickets: the frames MPV released to the surface, minus its drops.
        const auto frame_number = property(core, "estimated-frame-number"), vo_drops = property(core, "frame-drop-count");
        const auto vo_delayed = property(core, "vo-delayed-frame-count");
        std::string tracks_json = "["; std::vector<int64_t> track_ids;
        std::string subtitles_json = "["; std::vector<int64_t> subtitle_ids, text_subtitle_ids;
        OwnedNode tracks;
        if (mpv_get_property(core, "track-list", MPV_FORMAT_NODE, &tracks.value) >= 0 && tracks.value.format == MPV_FORMAT_NODE_ARRAY) {
            for (int i = 0; i < tracks.value.u.list->num; ++i) {
                const auto& track = tracks.value.u.list->values[i]; const auto* id = member(track, "id");
                const auto type = node_text(track, "type");
                if ((type != "audio" && type != "sub") || !id || id->format != MPV_FORMAT_INT64 || id->u.int64 <= 0) continue;
                auto& ids = type == "audio" ? track_ids : subtitle_ids;
                auto& list = type == "audio" ? tracks_json : subtitles_json;
                if (!ids.empty()) list += ',';
                ids.push_back(id->u.int64);
                const auto text_codec = node_text(track, "codec");
                if (type == "sub" && (text_codec == "subrip" || text_codec == "ass" || text_codec == "ssa" ||
                    text_codec == "webvtt" || text_codec == "mov_text" || text_codec == "text" || text_codec == "sami" ||
                    text_codec == "microdvd" || text_codec == "subviewer" || text_codec == "ttml")) text_subtitle_ids.push_back(id->u.int64);
                const auto* stream_index = member(track, "ff-index");
                list += "{\"id\":" + std::to_string(id->u.int64) + ",\"title\":" + quote(node_text(track, "title")) +
                    ",\"stream_index\":" + std::to_string(stream_index && stream_index->format == MPV_FORMAT_INT64 ? stream_index->u.int64 : -1) +
                    ",\"language\":" + quote(track_language(track)) + ",\"codec\":" + quote(node_text(track, "codec")) +
                    ",\"filename\":" + quote(node_text(track, "external-filename")) +
                    ",\"profile\":" + quote(node_text(track, "codec-profile")) +
                    ",\"channels\":" + std::to_string(node_integer(track, "demux-channel-count")) +
                    ",\"samplerate\":" + std::to_string(node_integer(track, "demux-samplerate")) +
                    ",\"external\":" + (node_flag(track, "external") ? "true" : "false");
                if (type == "audio") {
                    const auto* decoded = audio_layouts.track(static_cast<int>(id->u.int64));
                    const bool current = active == id->u.int64;
                    const auto order = node_text(track, "thru-order");
                    auto name = quest::audio::input_layout(decoded, current ? decoded_layout : "",
                                                           order, node_text(track, "demux-channels"));
                    if (current && !recorded_mask.empty() && quest::capture::recorded_audio_track(
                            node_flag(track, "external"), node_integer(track, "ff-index"),
                            node_text(track, "title"), text_codec, order)) {
                        const int count = quest::audio::Layout::number(channels);
                        const auto filter = quest::capture::audio_layout_filter(recorded_mask, count);
                        if (!filter.empty()) {
                            if (!capture_layout_track) {
                                // Ahead of every other filter: it names the speakers the rest works on.
                                const char* add[] = {"af", "pre", filter.c_str(), nullptr};
                                if (mpv_command(core, add) >= 0) capture_layout_track = active;
                            }
                            if (capture_layout_track) name = recorded_layout = quest::capture::recorded_layout_name(recorded_mask);
                        }
                    }
                    if (current) input_layout = name;
                    list += ",\"layout\":" + quote(name);
                    if (decoded && decoded->rejected()) list += ",\"layout_supported\":false";
                    if (const auto* program = member(track, "program-id"); program && program->format == MPV_FORMAT_INT64)
                        list += ",\"program_id\":" + std::to_string(program->u.int64);
                    if (node_flag(track, "hearing-impaired")) list += ",\"hearing_impaired\":true";
                    if (node_flag(track, "original")) list += ",\"original\":true";
                    if (node_flag(track, "default")) list += ",\"default\":true";
                    if (node_flag(track, "commentary")) list += ",\"commentary\":true";
                    if (node_flag(track, "visual-impaired")) list += ",\"visual_impaired\":true";
                }
                list += '}';
            }
        }
        tracks_json += ']';
        subtitles_json += ']';
        if (diagnostic) {
            const auto route = std::to_string(diagnostic->track) + " " + layout_status + " " + source_roles +
                " " + sample_format + " " + std::to_string(diagnostic->rate) + " " + output_layout;
            if (!playback_privacy.load() && route != last_audio_route) {
                __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource",
                    "Audio track=%d order=%s roles=%s status=%s reason=%s rate=%d format=%s output=%s",
                    diagnostic->track, layout_order.c_str(), source_roles.c_str(), layout_status.c_str(),
                    diagnostic->reason.c_str(), diagnostic->rate, sample_format.c_str(), output_layout.c_str());
                last_audio_route = route;
            }
        }
        { std::lock_guard<std::mutex> lock(commands_mutex); audio_track_ids = std::move(track_ids); subtitle_track_ids = std::move(subtitle_ids); text_subtitle_track_ids = std::move(text_subtitle_ids); }
        const auto subtitle_id = property(core, "current-tracks/sub/id");
        const bool subtitle_timeline_valid = !awaiting_seek_event && !seek_in_progress.load() && last_epoch.load() >= epoch_floor.load();
        const auto subtitle_text = subtitle_timeline_valid ? property(core, "sub-text") : "";
        const auto subtitle_start = seconds_property(core, "sub-start"), subtitle_end = seconds_property(core, "sub-end");
        update_narration_queue(core, subtitle_id, subtitle_timeline_valid);
        const auto secondary_id = secondary_id_applied > 0 ? property(core, "current-tracks/sub2/id") : "";
        const bool secondary_active = !secondary_id.empty() && secondary_id != "no" && secondary_id != "0";
        const auto secondary_text = secondary_active && subtitle_timeline_valid ? property(core, "secondary-sub-text") : "";
        const auto secondary_start = secondary_active ? seconds_property(core, "secondary-sub-start") : "";
        const auto secondary_end = secondary_active ? seconds_property(core, "secondary-sub-end") : "";
        if (secondary_active) update_narration_queue(core, secondary_id, subtitle_timeline_valid, 1);
        else { std::lock_guard<std::mutex> lock(status_mutex); secondary_narration_queue = "{}"; secondary_queue_poll_ns = 0; }
        update_pgs(core, subtitle_timeline_valid);
        const auto bitmap_json = "{\"version\":" + std::to_string(pgs_version) +
            ",\"visible\":" + (!pgs_image.rgba.empty() ? "true" : "false") +
            ",\"x\":" + std::to_string(pgs_image.x) + ",\"y\":" + std::to_string(pgs_image.y) +
            ",\"width\":" + std::to_string(pgs_image.width) + ",\"height\":" + std::to_string(pgs_image.height) +
            ",\"canvas_width\":" + std::to_string(pgs_image.canvas_width) + ",\"canvas_height\":" + std::to_string(pgs_image.canvas_height) + "}";
        // Pair the position and its monotonic anchor after the potentially slow
        // metadata/bitmap reads. Both consumers must extrapolate the same clock.
        const auto audio_delay = property(core, "audio-delay");
        const auto audio_before = std::chrono::steady_clock::now();
        const auto audio_pts = media_position(core, "audio-pts");
        const auto audio_after = std::chrono::steady_clock::now();
        const auto audio_observed_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(audio_before.time_since_epoch() + (audio_after - audio_before) / 2).count();
        const auto position = property(core, "time-pos");
        const auto observed_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
        const auto eof = property(core, "eof-reached");
        const auto secondary_json = "{\"sequence\":" + std::to_string(subtitle_sequence + 1) +
            ",\"command_id\":" + std::to_string(secondary_command_applied) + ",\"track_id\":" + quote(secondary_id) +
            ",\"delay_seconds\":" + std::to_string(secondary_delay_applied) + ",\"text\":" + quote(secondary_text) +
            ",\"start_seconds\":" + quote(secondary_start) + ",\"end_seconds\":" + quote(secondary_end) +
            ",\"position_seconds\":" + quote(position) + ",\"source_epoch\":" + std::to_string(last_epoch.load()) +
            ",\"timeline_valid\":" + (subtitle_timeline_valid ? "true" : "false") + "}";
        const auto subtitle_json = "{\"sequence\":" + std::to_string(++subtitle_sequence) +
            ",\"command_id\":" + std::to_string(subtitle_command_applied) + ",\"track_id\":" + quote(subtitle_id) +
            ",\"delay_seconds\":" + std::to_string(subtitle_delay_applied) +
            ",\"text\":" + quote(subtitle_text) + ",\"start_seconds\":" + quote(subtitle_start) +
            ",\"bitmap\":" + bitmap_json + ",\"secondary\":" + secondary_json +
            ",\"end_seconds\":" + quote(subtitle_end) + ",\"position_seconds\":" + quote(position) +
            ",\"source_epoch\":" + std::to_string(last_epoch.load()) +
            ",\"timeline_valid\":" + (subtitle_timeline_valid ? "true" : "false") +
            ",\"observed_monotonic_ns\":" + std::to_string(observed_ns) +
            ",\"clock_scope\":\"MPV_playback_observation_not_same_video_frame_ticket\",\"rendered_into_video\":false}";
        core_eof.store(eof == "yes" && !awaiting_seek_event && last_epoch.load() >= epoch_floor.load());
        // Container parameters of the selected video, so a failure can name what the decoder was given.
        const auto video_stream = "{\"codec\":" + quote(property(core, "current-tracks/video/codec")) +
            ",\"width\":" + quote(property(core, "current-tracks/video/demux-w")) +
            ",\"height\":" + quote(property(core, "current-tracks/video/demux-h")) +
            ",\"fps\":" + quote(property(core, "current-tracks/video/demux-fps")) +
            ",\"profile\":" + quote(property(core, "current-tracks/video/codec-profile")) + "}";
        const auto json = "{\"codec\":" + quote(codec) + ",\"hwdec_current\":" + quote(hwdec) +
            ",\"video_stream\":" + video_stream +
            ",\"dolby_vision_profile\":" + quote(property(core, "current-tracks/video/dolby-vision-profile")) +
            ",\"dolby_vision_el_type\":" + quote(fel.layer_type()) +
            ",\"fel_enabled\":" + (fel_device && hardware ? "true" : "false") +
            ",\"dolby_profile5\":" + (dolby_profile5.load() ? "true" : "false") +
            ",\"dolby_color_path\":" + quote(fel.available() && fel.frames.load() ? "GPU_P7_FEL_to_SDR" :
                dolby_profile5.load() ? "GPU_RPU_RGBA16F_PQ_to_SDR" : "existing") +
            ",\"fel_frames\":" + std::to_string(fel.frames.load()) +
            ",\"fel_base_frames\":" + std::to_string(fel.missed.load()) +
            ",\"hdr_source\":" + (hdr_source.load() ? "true" : "false") +
            ",\"sdr_color_conversion\":" + (!layer() && needs_color_conversion() ? "true" : "false") +
            ",\"color_conversion_ready\":" + (color_conversion_ready.load() ? "true" : "false") +
            ",\"dolby_rendered_frames\":" + std::to_string(dolby_frames.load()) +
            ",\"dolby_rpu_decoders\":" + std::to_string(dolby_rpu_decoders.load()) +
            ",\"capture_mode\":" + quote(capture_mode) +
            ",\"capture_audio_layout_applied\":" + (capture_layout_track?"true":"false") +
            ",\"position_seconds\":" + quote(position) + ",\"duration_seconds\":" + quote(duration) +
            ",\"demuxer_start_time\":" + quote(property(core, "demuxer-start-time")) +
            ",\"cache_seconds\":" + quote(property(core, "cache-secs")) +
            ",\"listening_cache_refreshes\":" + quote(std::to_string(listening_cache_refreshes.load())) +
            ",\"readahead_seconds\":" + quote(property(core, "demuxer-readahead-secs")) +
            ",\"cache_duration\":" + quote(property(core, "demuxer-cache-duration")) +
            // "yes" once mpv itself stopped reading (buffer full or end of file): a zero rate then is not a stalled source.
            ",\"cache_idle\":" + quote(property(core, "demuxer-cache-idle")) +
            ",\"container_fps\":" + quote(property(core, "container-fps")) +
            ",\"file_format\":" + quote(property(core, "file-format")) +
            ",\"seekable\":" + quote(seekable) + ",\"partially_seekable\":" + quote(partial) + ",\"file_size\":" + quote(file_size) +
            ",\"paused\":" + quote(paused) + ",\"color_matrix\":" + quote(matrix) +
            ",\"color_range\":" + quote(range) + ",\"color_transfer\":" + quote(transfer) +
            ",\"audio_codec\":" + quote(audio_codec) + ",\"audio_output\":" + quote(ao) +
            ",\"audio_pts_us\":" + audio_pts + ",\"video_pts_us\":" + media_position(core, "video-pts") +
            ",\"audio_observed_monotonic_ns\":" + std::to_string(audio_observed_ns) + ",\"audio_delay_seconds\":" + quote(audio_delay) +
            ",\"audio_clock_available\":" + (audio_pts == "null" ? "false" : "true") +
            ",\"audio_track_id\":" + quote(aid) + ",\"audio_tracks\":" + tracks_json +
            ",\"audio_input_layout\":" + quote(input_layout) + ",\"audio_input_order\":" + quote(layout_order) +
            ",\"audio_input_roles\":" + quote(source_roles) + ",\"audio_layout_status\":" + quote(layout_status) +
            ",\"audio_sample_format\":" + quote(sample_format) +
            ",\"required_primary_audio\":" + (required_primary_audio ? "true" : "false") +
            ",\"audio_failure\":" + audio_layouts.failure_json(active) +
            ",\"subtitle_tracks\":" + subtitles_json + ",\"subtitle\":" + subtitle_json +
            ",\"pgs_supported\":" + (pgs_read ? "true" : "false") +
            ",\"playback_speed\":" + quote(property(core, "speed")) + ",\"volume\":" + quote(volume) + ",\"mute\":" + quote(mute) + ",\"audio_samplerate\":" + quote(rate) +
            ",\"audio_channels\":" + quote(channels) + ",\"audio_output_channels\":" + quote(output_channels) +
            ",\"audio_output_layout\":" + quote(output_layout) + ",\"avsync_seconds\":" + quote(avsync) +
            ",\"whisper_level\":" + std::to_string(whisper_level) + ",\"whisper_serial\":" + std::to_string(whisper_serial) +
            ",\"file_volume_step\":" + std::to_string(file_volume_step) +
            ",\"whisper_error\":" + quote(whisper_error) +
            ",\"surround_available\":" + (quest::audio::HeadphoneSurround::available(recorded_layout.empty() ? decoded_layout : recorded_layout) ? "true" : "false") +
            ",\"surround_active\":" + (surround_active ? "true" : "false") + ",\"surround_serial\":" + std::to_string(surround_serial) +
            ",\"surround_error\":" + quote(surround_error) + ",\"surround_load\":" + std::to_string(in_room ? room->load() : 0) +
            ",\"paused_for_cache\":" + quote(cache_pause) + ",\"cache_speed\":" + quote(property(core, "cache-speed")) + ",\"decoder_frame_drop_count\":" + quote(decoder_drops) +
            ",\"estimated_frame_number\":" + quote(frame_number) + ",\"vo_frame_drop_count\":" + quote(vo_drops) +
            ",\"vo_delayed_frame_count\":" + quote(vo_delayed) + ",\"framedrop\":" + quote(property(core, "framedrop")) +
            ",\"snapshot_sequence\":" + std::to_string(++snapshot_sequence) +
            ",\"observed_monotonic_ns\":" + std::to_string(observed_ns) +
            ",\"clock_observation_scope\":\"MPV_audio_pts_including_AO_delay;_not_same_render_source_ticket_or_Godot_presentation\",\"eof_reached\":" + quote(eof) + "}";
        std::lock_guard<std::mutex> lock(status_mutex); details = json; subtitle_snapshot = subtitle_json;
        if (published_pgs_version != pgs_version) {
            published_pgs_pixels = pgs_image.rgba; published_pgs_version = pgs_version;
        }
        published_subtitle_sequence = subtitle_sequence;
        published_subtitle_ns = observed_ns;
        if (!codec.empty() && state != "failed") state = eof == "yes" ? "ended" : (paused == "yes" ? "paused" : "playing");
    }
    void update_narration_queue(mpv_handle* core, const std::string& track, bool valid, int slot = 0) {
        auto& queue_poll_ns = slot ? secondary_queue_poll_ns : this->queue_poll_ns;
        auto& queue_sequence = slot ? secondary_queue_sequence : this->queue_sequence;
        auto& queue_epoch = slot ? secondary_queue_epoch : this->queue_epoch;
        auto& queue_command = slot ? secondary_queue_command : this->queue_command;
        auto& queue_track = slot ? secondary_queue_track : this->queue_track;
        auto& narration_queue = slot ? secondary_narration_queue : this->narration_queue;
        const auto subtitle_command_applied = slot ? secondary_command_applied : this->subtitle_command_applied;
        const auto subtitle_delay_applied = slot ? secondary_delay_applied : this->subtitle_delay_applied;
        const auto started = std::chrono::steady_clock::now();
        const auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(started.time_since_epoch()).count();
        if (ns - narration_poll_ns.load() > 2000000000LL) return;
        const auto epoch = last_epoch.load();
        if (!valid || track.empty() || track == "no") {
            std::lock_guard<std::mutex> lock(status_mutex); narration_queue = "{}";
            queue_poll_ns = 0; return;
        }
        if (ns - queue_poll_ns < 250000000 && queue_epoch == epoch &&
            queue_command == subtitle_command_applied && queue_track == track) return;
        queue_poll_ns = ns; queue_epoch = epoch; queue_command = subtitle_command_applied; queue_track = track;
        // Public API of the pinned MPV revision: already decoded text, including
        // future events from the SAME demuxer. No file open, read, seek or decoder.
        using QueuePump = int (*)(mpv_handle*);
        static const auto pump = reinterpret_cast<QueuePump>(dlsym(RTLD_DEFAULT, "mpv_quest_pump_text_queue"));
        static const auto queue_api = reinterpret_cast<uint32_t (*)()>(dlsym(RTLD_DEFAULT, "mpv_quest_text_queue_api_version"));
        const bool queue_supported = pump && queue_api && queue_api() == QUEST_MPV_TEXT_QUEUE_API_VERSION;
        if (queue_supported && slot == 0) pump(core);
        OwnedNode lines;
        const bool supported = queue_supported && mpv_get_property(core, slot ? "secondary-sub-lines" : "sub-lines", MPV_FORMAT_NODE, &lines.value) >= 0 &&
            lines.value.format == MPV_FORMAT_NODE_ARRAY;
        double position = 0;
        const bool positioned = mpv_get_property(core, "time-pos", MPV_FORMAT_DOUBLE, &position) >= 0 && std::isfinite(position);
        std::string cues = "["; int count = 0; bool limited = false; double ahead = 0;
        if (supported && positioned) for (int i = 0; i < lines.value.u.list->num; ++i) {
            const auto& line = lines.value.u.list->values[i];
            const auto* start = member(line, "start"); const auto* end = member(line, "end");
            const auto text = node_text(line, "text");
            if (!start || !end || start->format != MPV_FORMAT_DOUBLE || end->format != MPV_FORMAT_DOUBLE ||
                !std::isfinite(start->u.double_) || !std::isfinite(end->u.double_) ||
                start->u.double_ < 0 || end->u.double_ <= start->u.double_ || text.empty()) continue;
            if (end->u.double_ < position - subtitle_delay_applied - 8 || start->u.double_ > position - subtitle_delay_applied + 45) continue;
            if (count >= 256 || text.size() > 8192 || cues.size() + text.size()*6 > 262144) { limited = true; continue; }
            if (count++) cues += ',';
            cues += "{\"start\":" + std::to_string(start->u.double_) + ",\"end\":" + std::to_string(end->u.double_) + ",\"text\":" + quote(text) + "}";
            ahead = std::max(ahead, start->u.double_ + subtitle_delay_applied - position);
        }
        cues += ']';
        const auto us = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-started).count();
        const auto json = "{\"sequence\":" + std::to_string(++queue_sequence) + ",\"track_id\":" + quote(track) +
            ",\"source_epoch\":" + std::to_string(epoch) + ",\"command_id\":" + std::to_string(subtitle_command_applied) +
            ",\"observed_monotonic_ns\":" + std::to_string(ns) + ",\"supported\":" + (supported ? "true" : "false") +
            ",\"limited\":" + (limited ? "true" : "false") + ",\"ahead_seconds\":" + std::to_string(ahead) +
            ",\"read_us\":" + std::to_string(us) + ",\"cues\":" + cues + "}";
        std::lock_guard<std::mutex> lock(status_mutex); narration_queue = json;
    }
    bool needs_color_conversion() const { return dolby_profile5.load() || hdr_source.load(); }
    void configure_color_conversion(mpv_handle* core) {
        if (!needs_color_conversion() || color_conversion_ready.load()) return;
        // Reuse the established Profile 5 full-precision MPV GPU path for PQ/HLG.
        // Its SDR RGBA output feeds both the displayed color and RVM model input.
        // SDR keeps its existing fast pass; Android compositor surfaces keep their
        // own HDR handling (this option only affects MPV's GPU renderer).
        checked(mpv_set_property_string(core, "gpu-dumb-mode", "no"), "HDR to SDR color mode");
        color_conversion_ready.store(true);
        force_redraw.store(true); wake.notify_one();
    }
    /** Whether this film may be larger than the GPU slots hold: HEVC on the hardware of a headset measured to take it. */
    bool tall_hevc(mpv_handle* core) const {
        return tall_device && hardware && !hardware_remembered_abandoned && !software_layer && !iso_input && !insv &&
            property(core, "current-tracks/video/codec") == "hevc";
    }
    /** 8640x4320 at 90 a second, refused by the decoder first and by its size after. The report had no numbers. */
    void refuse_size(mpv_handle* core, int64_t width, int64_t height) {
        const auto json = "{\"codec\":" + quote(property(core, "current-tracks/video/codec")) +
            ",\"width\":" + quote(std::to_string(width)) + ",\"height\":" + quote(std::to_string(height)) +
            ",\"fps\":" + quote(property(core, "container-fps")) + "}";
        std::lock_guard<std::mutex> lock(status_mutex); refused_video = json;
    }
    bool format(mpv_handle* core) {
        int64_t width = 0, height = 0;
        const int w = mpv_get_property(core, "video-out-params/w", MPV_FORMAT_INT64, &width);
        const int h = mpv_get_property(core, "video-out-params/h", MPV_FORMAT_INT64, &height);
        // VIDEO_RECONFIG can announce a temporarily empty output while the
        // hardware decoder/filter chain starts. Retry on the control thread.
        if (w == MPV_ERROR_PROPERTY_UNAVAILABLE || h == MPV_ERROR_PROPERTY_UNAVAILABLE) return false;
        checked(w, "MPV output width"); checked(h, "MPV output height");
        int64_t rotate = 0;
        const int rotation_result = mpv_get_property(core, "video-out-params/rotate", MPV_FORMAT_INT64, &rotate);
        if (rotation_result != MPV_ERROR_PROPERTY_UNAVAILABLE) checked(rotation_result, "MPV output rotation");
        require(rotate >= -360 && rotate <= 360, "MPV source rotation out of range");
        const int rotation = quest::frame_rotation(static_cast<int>(rotate));
        // Software decoding of a picture only the hardware can carry ends here, with the size as its reason.
        if (!quest::source_dimensions_supported(width, height, tall_hevc(core) && property(core, "hwdec-current").find("mediacodec") == 0)) {
            refuse_size(core, width, height);
            throw std::runtime_error(quest::kSourceDimensionsExceeded);
        }
        // Before publishing dimensions, select the color path for the decoded
        // transfer function, not just the Dolby profile/container label.
        if (property(core, "current-tracks/video/dolby-vision-profile") == "5")
            dolby_profile5.store(true);
        if (quest::needs_sdr_color_conversion(property(core, "video-params/gamma"), false) ||
            quest::needs_sdr_color_conversion(property(core, "video-out-params/gamma"), false))
            hdr_source.store(true);
        configure_color_conversion(core);
        const uint64_t size = (static_cast<uint64_t>(width) << 32) | static_cast<uint32_t>(height);
        double par = 1.0;
        if (mpv_get_property(core, "video-out-params/par", MPV_FORMAT_DOUBLE, &par) < 0 ||
            !std::isfinite(par) || par <= 0.0 || par > 16.0) par = 1.0;
        // The owned MVC adapter always returns full, left-first SBS (including
        // base-right input). This mpv pin's lavf path does not transfer FFmpeg's
        // Stereo3D side data to mp_image_params, so its property can say mono.
        // Only the validated MVC route supplies this explicit packing contract.
        const auto stereo = software_layer ? std::string("sbsl") : property(core, "video-out-params/stereo-in");
        // Paired frame-sequential pictures are memory frames whichever decoder made them: there is
        // no decoder image to hand out.
        hardware_decoding.store(fs3d.empty() && property(core, "hwdec-current").find("mediacodec") == 0);
        {
            std::lock_guard<std::mutex> lock(status_mutex);
            pixel_aspect = par;
            // The side thread's finding outlives a repeated format announcement.
            if (!(stereo_mode == "al" || stereo_mode == "ar") || software_layer) stereo_mode = stereo;
        }
        detect_frame_sequential(core, width, height, stereo);
        const auto previous = dimensions.load();
        require(previous == 0 || previous == size, quest::kSourceSizeChanged);
        require(previous == 0 || source_rotation.load() == rotation, quest::kSourceRotationChanged);
        source_rotation.store(rotation);
        dimensions.store(size); wake.notify_one();
        return true;
    }
    /** The hardware decoder with its pictures copied back to memory; software when it is unavailable
     * (MPV falls back by itself). adb shell setprop debug.vrpp.fs3d.hwdec no compares the two. */
    static const char* fs3d_decoder() {
        static char choice[PROP_VALUE_MAX] = {};
        if (__system_property_get("debug.vrpp.fs3d.hwdec", choice) > 0 && std::string(choice) == "no") return "no";
        return "mediacodec-copy";
    }
    void control() noexcept {
        mpv_handle* core = nullptr;
        control_call.enter("setup", startup_us());
        try {
            core = mpv_create(); require(core != nullptr, "MPV source create failed");
            auto option = [&](const char* key, const char* value) { checked(mpv_set_option_string(core, key, value), key); };
            option("config", "no"); option("load-scripts", "no"); option("terminal", "no");
            // No yt-dlp ships with the app; on a failed open the built-in hook only spawns doomed
            // subprocesses, and Space Pro crashed (fdsan) inside that spawn window three times.
            option("ytdl", "no");
            // A Matroska track can carry crop margins (276 rows top and bottom of a
            // 3840x2160 HDR film). The layer path shows the whole decoded picture regardless; the
            // eye-buffer path refused the cropped frame as a format change. An empty rectangle
            // overrides the container crop, so both paths show the picture as decoded.
            option("video-crop", "0x0+0+0");
            if (iso_input) {
                option("demuxer", "lavf"); option("demuxer-lavf-format", "bd_mvc");
                // Blu-ray AVC access points can need recovery frames after a seek.
                // Pre-roll AVC and MVC titles, then let exact seeking discard
                // frames before the requested time. Speed seeks use the MVC
                // decoder's recovery gate without this exact-seek pre-roll.
                option("hr-seek-demuxer-offset", "5");
            }
            if (software_layer && !iso_input) {
                if (!fs3d.empty()) {
                    // Frame-sequential: an ordinary file through its ordinary demuxer; only the
                    // decoded pictures take a different way (the pairing filter below).
                } else if (ts_mvc) {
                    // Confirmed MVC transport stream only; every other .ts/.mts/.m2ts keeps mpv's
                    // normal demux. Its seeks restart at a random-access point: no pre-roll needed.
                    option("demuxer", "lavf"); option("demuxer-lavf-format", "thru3d_ts_mvc");
                } else {
                    // Confirmed MVC MKV only; ordinary MKV keeps mpv's normal demux.
                    option("demuxer", "lavf"); option("demuxer-lavf-format", "matroska");
                    option("hr-seek-demuxer-offset", "5");
                }
            }
            if (layer()) {
                // The decoder renders into the compositor's surface; MPV only paces the releases.
                if (software_layer) {
                    option("vo", "gpu"); option("gpu-context", "android"); option("gpu-api", "opengl");
                    option("hwdec", fs3d.empty() ? "no" : fs3d_decoder()); option("video-sync", "audio");
                    option("android-surface-size", (std::to_string(layer_width) + "x" + std::to_string(layer_height)).c_str());
                } else {
                    option("vo", "mediacodec_embed"); option("hwdec", "mediacodec");
                }
                int64_t wid = static_cast<int64_t>(reinterpret_cast<intptr_t>(layer_surface));
                checked(mpv_set_option(core, "wid", MPV_FORMAT_INT64, &wid), "wid");
            } else {
                // A source whose MediaCodec decoder was given up on earlier in this process starts in software.
                const bool remembered = hardware && fs3d.empty() && abandoned_hardware().contains(path);
                hardware_remembered_abandoned = remembered;
                if (remembered) __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Hardware decoder was abandoned for this source earlier; decoding in software");
                option("vo", "libmpv"); option("hwdec", !fs3d.empty() ? fs3d_decoder() : hardware && !remembered ? "mediacodec" : "no");
            }
            if (!fs3d.empty()) option("vf", ("lavfi=[thru3d_fs3d=" + fs3d + "]").c_str());
            option("hwdec-codecs", "all");
            // Keep single-track Dolby Vision intact for our independent EL
            // surface. The default mpv virtual track would use the BL window.
            if (fel_device && hardware) option("quest-fel", "yes");
            // With an MV-HEVC hardware decoder the hardware returns both views: spatial video stays off
            // the software pair decoder, unless this open decodes in software anyway.
            option("vd-lavc-spatial-video", hardware && mvhevc_hardware() && !hardware_remembered_abandoned ? "no" : "yes");
            // Configure MediaCodec as ExoPlayer based players (Skybox, Pigasus) do: real-time
            // priority (KEY_PRIORITY, FFmpeg patch 0007) here, and the video's own frame rate as
            // KEY_OPERATING_RATE per file (decoder_rate_hook). Without them the Qualcomm decoder
            // sizes its clocks from observed load; a Quest 3 tester saw 8K60 stutter only in the
            // highest-bitrate motion (~40 Mbit/s) of a clip those players show smoothly.
            option("vd-lavc-o", "priority=0");
            // Behind audio, let the decoder skip pictures nothing references (FFmpeg patch 0010 does
            // it for MediaCodec), not only the VO drop decoded ones: a decoder slower than the source
            // (Snapdragon 865 class at 8K 59.94) otherwise drifts further behind for good and shows
            // a few frames a second.
            // Hardware layer: the VO only hands decoded buffers to the surface, so dropping late ones saves
            // nothing. MPV drops them one frame (16.7 ms at 60) late but asks the decoder to skip only at
            // about 27 ms; a decoder slightly too slow settles between the two and nearly every decoded
            // picture was thrown away (Space Pro, 8K60 AV1: 17 of 60 shown). Show them late instead.
            // The eye buffers do draw each picture: there LateFrames decides while playing.
            const char* framedrop = layer() && !software_layer ? "decoder" : "decoder+vo";
            bool late_frames_follow = !layer() && hardware && !hardware_remembered_abandoned && fs3d.empty() && !insv && !live_mirror;
#ifndef NDEBUG
            char decoder_drop[PROP_VALUE_MAX] = {};
            if (__system_property_get("debug.vrpp.mpv.decoder_framedrop", decoder_drop) > 0 && decoder_drop[0] == '0') { framedrop = "vo"; late_frames_follow = false; }
            char vo_drop[PROP_VALUE_MAX] = {};
            if (__system_property_get("debug.vrpp.mpv.vo_framedrop", vo_drop) > 0 && vo_drop[0] == '1') { framedrop = "decoder+vo"; late_frames_follow = false; }
#endif
            // A skipped picture would leave its partner without an eye: when behind, drop whole pairs.
            if (!fs3d.empty()) framedrop = "vo";
            option("framedrop", framedrop);
            // Godot restores the per-eye display aspect. MPV must fill the packed FBO;
            // letterboxing here would change the eye rectangles before the VR shader splits them.
            option("keepaspect", "no");
            option("audio-pitch-correction", "yes");
            option("audio", audio ? "auto" : "no"); option("pause", "yes"); option("idle", "yes"); option("keep-open", "yes");
            // Initial/continued playback must use the same policy as subsequent seeks.
            // Explicit seek flags below still allow an independent bookmark override.
            option("hr-seek", exact_start ? "yes" : "no");
            if (audio) { option("ao", silent ? "null" : "aaudio"); option("aaudio-performance-mode", "low-latency"); }
            if (audio) {
                // Ask mpv to mix for headphones before AAudio (issue 18). This does not
                // enable ad-lavc-downmix. Keep system mixing as a diagnostic A/B only.
                char system_mix[PROP_VALUE_MAX] = {};
                if (__system_property_get("debug.vrpp.audio.system_mix", system_mix) <= 0 || system_mix[0] != '1')
                    quest::audio::stereo_output(option);
            }
            // Network sources: a deep read-ahead absorbs Wi-Fi jitter for 8K bitrates.
            option("cache", "auto"); option("demuxer-readahead-secs", "20");
            // 256 MiB holds only ~20 s of 100 Mbit/s 8K; a deeper reserve rides out CDN dips.
            option("demuxer-max-bytes", (std::to_string(network_cache_mib) + "MiB").c_str());
            if (insv && (path.rfind("http://", 0) == 0 || path.rfind("https://", 0) == 0)) {
                // As far ahead as the second lens's reader, so that bytes of a shared file are fetched once.
                const auto seconds = std::to_string(quest::insv::network_ahead_seconds(network_cache_mib));
                option("cache-secs", seconds.c_str()); option("demuxer-readahead-secs", seconds.c_str());
            }
            if (path.rfind("http://127.0.0.1:", 0) == 0 && path.find("?thru3d_interleaved=1") != std::string::npos) {
                // Only our verified playback view: build a small time reserve
                // before output so a bitrate peak does not immediately underrun.
                option("cache-pause-initial", "yes"); option("cache-pause-wait", "5");
            }
            // Enabled only after the bounded MP4 index probe identified <=128 MiB
            // of almost the entire audio track before video, never for ordinary interleaving.
            {
                std::string lavf;
                if (network_interleave_compat) lavf = "interleaved_read=no";
                if (iso_input && iso_playlist != -2 && fel_device && hardware)
                    lavf += (lavf.empty() ? "" : ",") + std::string("export_fel=1");
                if (iso_input && iso_playlist >= 0) lavf += (lavf.empty() ? "" : ",") + std::string("playlist=") + std::to_string(iso_playlist);
                if (iso_input && iso_playlist == -2) lavf += (lavf.empty() ? "" : ",") + std::string("menu=1");
                if (!lavf.empty()) option("demuxer-lavf-o", lavf.c_str());
            }
            if (iso_input && iso_playlist == -2) {
                // DVD still menus contain one MPEG picture. MediaCodec may
                // retain it waiting for another picture; software presents it
                // immediately. Keep acceleration for HD Blu-ray menu codecs.
                option("hwdec-codecs", "h264,hevc,vc1");
                // Menu graphics follow navigation reads: keep reading close to what
                // is shown, and a still menu is waiting, not buffering.
                option("cache", "no"); option("cache-pause", "no");
                // Disc menu headers already describe the streams. A still DVD
                // waits for pointer input, so probing must not read past it.
                option("demuxer-lavf-probe-info", "no");
                option("demuxer-readahead-secs", "0.5"); option("demuxer-max-bytes", "16MiB");
            }
            option("network-timeout", "30");
            // MPV patch 0011 reads loopback HLS references in a remote playlist as the playlist
            // host. adb shell setprop debug.vrpp.hls.loopback_rebase 0 leaves them as they are.
            {
                char rebase[PROP_VALUE_MAX] = {};
                if (__system_property_get("debug.vrpp.hls.loopback_rebase", rebase) > 0 && rebase[0] == '0')
                    option("demuxer-lavf-loopback-rebase", "no");
            }
            if (live_mirror) {
                option("cache", "no"); option("cache-pause", "no");
                option("demuxer", "lavf");
                option("demuxer-lavf-format", "matroska"); option("demuxer-lavf-probe-info", "no");
                option("demuxer-readahead-secs", "0"); option("demuxer-max-bytes", "4MiB");
            }
            if (!http_proxy.empty()) option("http-proxy", http_proxy.c_str());
            option("tls-verify", "yes");
            if (!tls_ca_file.empty()) option("tls-ca-file", tls_ca_file.c_str());
            // stream_curl treats a 206 that ends before Content-Range's total as EOF unless it is
            // issuing bounded requests; servers that answer open ranges in spans (virtual MP4
            // passthrough) then stop playback a few seconds in. Bounded requests resume at the next byte.
            option("curl-max-request-size", "32MiB");
            option("user-agent", user_agent.c_str());
            option("osd-level", "0"); option("sub", "no"); option("sub-visibility", "no"); option("secondary-sub-visibility", "no"); option("secondary-sid", "no"); option("interpolation", "no"); option("dither", "no");
            // Our source discovery lists matching companions with stable filename titles;
            // Godot selects exact-name SRT/ASS or restores the user's saved track.
            option("sub-auto", "no");
            option("scale", "bilinear"); option("cscale", "bilinear"); option("dscale", "bilinear");
            // SDR sources: one direct OES -> RGBA8 pass instead of an 8K RGBA16F intermediate plus a
            // second 8K pass: -65% video-path bandwidth on Quest 3 (ovrgpuprofiler).
            // Cost: no chroma-location/linear-light processing; R09 RGB mean 0.21/255,
            // p99 5/255, max 40/255 at high-contrast edges.
            option("gpu-dumb-mode", "yes");
            // HDR (once gpu-dumb-mode is off): the default bt.2390 curve dimmed 203-nit reference
            // white to 194/255 and desaturated; mobius 0.6 keeps SDR-range colors (75% bars 196/255,
            // white 230) and still grades 203-4000 nit highlights, at the same cost (Quest 3, 2026-11-13).
            option("tone-mapping", "mobius"); option("tone-mapping-param", "0.6");
#ifndef NDEBUG
            {
                char value[PROP_VALUE_MAX] = {};
                if (__system_property_get("debug.vrpp.mpv.max_width", value) > 0) max_output_width.store(std::max(0, atoi(value)));
            }
            // Debug-only A/B of render options for GPU profiling, e.g.
            // adb shell setprop debug.vrpp.mpv.opts gpu-dumb-mode=yes,fbo-format=rgba8
            char overrides[PROP_VALUE_MAX] = {};
            if (__system_property_get("debug.vrpp.mpv.opts", overrides) > 0) {
                std::string list = overrides;
                size_t start = 0;
                while (start < list.size()) {
                    const auto end = std::min(list.find(',', start), list.size());
                    const auto item = list.substr(start, end - start);
                    const auto eq = item.find('=');
                    if (eq != std::string::npos) {
                        option(item.substr(0, eq).c_str(), item.substr(eq + 1).c_str());
                        __android_log_print(ANDROID_LOG_WARN, "QuestMpv", "debug option %s", item.c_str());
                    }
                    start = end + 1;
                }
            }
#endif
            checked(mpv_request_log_messages(core, "debug"), "MPV source log subscription");
            checked(mpv_initialize(core), "MPV source initialize");
            watch = mpv_create_client(core, "thru3d_watch");
            if (watch && mpv_request_log_messages(watch, "v") >= 0) {
                watch_thread = std::thread([this] {
                    while (!watch_stop.load()) {
                        const auto* event = mpv_wait_event(watch, 0.25);
                        if (event->event_id == MPV_EVENT_SHUTDOWN) break;
                        if (event->event_id != MPV_EVENT_LOG_MESSAGE) continue;
                        const auto* log = static_cast<const mpv_event_log_message*>(event->data);
                        core_log.observe(log->prefix, log->text, startup_us());
                    }
                });
            }
            checked(mpv_hook_add(core, kDecoderRateHook, "on_preloaded", 0), "MPV decoder rate hook");
            capture_owner.store(quest::live::source_open(core));
            // The output asks the room what to do with each layout, so mpv must not mix it down before.
            if (audio && !silent && property(core, "audio-channels") == "stereo") room = quest::audio::RoomOutputs::open(capture_owner.load(), quest::audio::film_turn);
            if (room) checked(mpv_set_property_string(core, "audio-channels", "auto"), "MPV audio channels");
            auto pgs_api = reinterpret_cast<uint32_t (*)()>(dlsym(RTLD_DEFAULT, "mpv_quest_pgs_api_version"));
            if (pgs_api && pgs_api() == QUEST_MPV_PGS_API_VERSION)
                pgs_read = reinterpret_cast<PgsRead>(dlsym(RTLD_DEFAULT, "mpv_quest_get_pgs"));
            initialized_us.store(startup_us());
            checked(mpv_observe_property(core, 41, "sub-text", MPV_FORMAT_STRING), "MPV subtitle text observation");
            checked(mpv_observe_property(core, 42, "pause", MPV_FORMAT_FLAG), "MPV pause observation");
            checked(mpv_observe_property(core, 43, "paused-for-cache", MPV_FORMAT_FLAG), "MPV buffering observation");
            checked(mpv_observe_property(core, 44, "eof-reached", MPV_FORMAT_FLAG), "MPV EOF observation");
            if (layer()) render_ready.store(true);
            else {
                render_thread = std::thread([this, core] { render(core); });
                const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(15);
                while (!render_ready.load() && !render_failed.load() && !closing.load() && std::chrono::steady_clock::now() < deadline)
                    std::this_thread::sleep_for(std::chrono::milliseconds(2));
                require(render_ready.load() && !render_failed.load(), "MPV shared renderer failed to initialize");
            }
            renderer_ready_us.store(startup_us());
            // An open range names no end: curl-max-request-size is lifted for this file.
            auto load_source = [&](bool open_range) {
                // From the beginning, start precisely even in speed mode: an edit list can place the
                // first keyframe before 0 (H.264 B-frame preroll). A keyframe start shows that preroll
                // frame with a negative PTS, which is never published, and paused startup then waits
                // forever. Later seeks pass explicit flags, so this per-file option affects only the start.
                const std::string start = "start=" + std::to_string(start_ms / 1000.0) + (start_ms == 0 ? ",hr-seek=yes" : "") +
                    (open_range ? ",curl-max-request-size=0" : "");
                const char* load[] = {"loadfile", path.c_str(), "replace", "-1", live_mirror ? nullptr : start.c_str(), nullptr};
                checked(mpv_command(core, load), "MPV source loadfile");
            };
            bool open_range_tried = false;
            quest::BusyServerRetry busy_server;
            quest::CutAnswerRetry cut_answer;
            const auto ask_again_in = [&](int pause_ms) {
                const auto again = std::chrono::steady_clock::now() + std::chrono::milliseconds(pause_ms);
                while (!closing.load() && std::chrono::steady_clock::now() < again)
                    std::this_thread::sleep_for(std::chrono::milliseconds(20));
                if (!closing.load()) load_source(open_range_tried);
            };
            if (!closing.load()) {
                load_source(false);
                load_submitted_us.store(startup_us());
            }
            bool loaded = false;
            const bool insv_remote = insv && (path.rfind("http://", 0) == 0 || path.rfind("https://", 0) == 0);
            std::chrono::steady_clock::time_point insv_beside{};
            double ordinary_cache_seconds = 3600000.0, ordinary_readahead_seconds = 20.0;
            mpv_get_property(core, "cache-secs", MPV_FORMAT_DOUBLE, &ordinary_cache_seconds);
            mpv_get_property(core, "demuxer-readahead-secs", MPV_FORMAT_DOUBLE, &ordinary_readahead_seconds);
            auto format_deadline = std::chrono::steady_clock::time_point::max();
            auto format_limit = std::chrono::steady_clock::time_point::max();
            quest::LeadingAudioWait leading_audio;
            bool leading_audio_noted = false;
            quest::OpeningSeekWait opening_seeks;
            quest::LateFrames late_frames;
            auto opening_limit = std::chrono::steady_clock::time_point::max();
            bool opening_seeks_noted = false;
            quest::ArrivingDataWait arriving_data;
            bool arriving_data_noted = false;
            quest::NetworkSeekPattern network_seeks;
            quest::SeekFrameRetry seek_retry;
            auto next_snapshot = std::chrono::steady_clock::now();
            const auto run_command = [&](const std::vector<std::string>& args) {
                std::vector<const char*> command;
                for (const auto& arg : args) command.push_back(arg.c_str());
                command.push_back(nullptr);
                return mpv_command(core, command.data());
            };
            quest::WhisperAudio whisper(run_command);
            quest::audio::HeadphoneSurround surround(run_command);
            surround.attach(room);
            int64_t surround_checked = 0;
            bool atmos_ready = false, atmos_on = false; // The headset's own decoder may be asked; it is.
            // The wish came later than the film, or changed while it plays. Only for a track with the Atmos mark:
            // the sound of any other would be interrupted for nothing.
            const auto follow_surround = [&] {
                if (!atmos_ready) return;
                const bool wish = [&] { std::lock_guard<std::mutex> lock(commands_mutex); return !desired_surround.empty(); }();
                if (wish == atmos_on || property(core, "current-tracks/audio/codec") != "eac3" ||
                    property(core, "current-tracks/audio/codec-profile").find("Atmos") == std::string::npos) return;
                atmos_ready = quest::audio::system_atmos(core, atmos_on = wish);
            };
            while (!closing.load() && !render_failed.load()) {
                control_call.enter("commands", startup_us());
                configure_color_conversion(core);
                bool set_play = false, play = false, set_audio = false, muted = false, set_subtitle = false, seek_exact = true, set_speed = false;
                bool seek_forward = false;
                double speed = 1.0, subtitle_delay = 0.0;
                bool set_listening_cache = false; double listening_cache = 0.0;
                bool set_read_hold = false, read_hold = false;
                bool set_subtitle_delay = false, set_audio_delay = false;
                double audio_delay = 0.0;
                uint64_t subtitle_delay_command = 0;
#ifndef NDEBUG
                bool set_step = false;
#endif
                int subtitle_id = 0; uint64_t subtitle_command = 0;
                int audio_id = -1; double volume = 100; int64_t seek = -1; int steps = 0;
                bool set_whisper = false, requested_whisper = false; int requested_step = 0; uint64_t requested_whisper_serial = 0;
                bool set_surround = false; std::string requested_surround, requested_ears; uint64_t requested_surround_serial = 0;
                bool set_narration_gain = false;
                bool set_secondary = false; int secondary_id = 0; double secondary_delay = 0.0; uint64_t secondary_command = 0;
                SubtitleFile subtitle_file;
                std::vector<std::pair<std::string, std::string>> extra_audio, extra_captions;
                ReverseWish reverse_now;
                {
                    std::lock_guard<std::mutex> lock(commands_mutex);
                    if (loaded && reversing.load()) { reverse_now = reverse_wish; reverse_wish = {}; }
                    set_listening_cache = listening_cache_dirty; listening_cache = desired_listening_cache;
                    listening_cache_dirty = false;
                    set_read_hold = read_hold_dirty; read_hold = desired_read_hold; read_hold_dirty = false;
                    if (loaded) {
                        set_play = playing_dirty; play = desired_play; playing_dirty = false;
                        set_speed = speed_dirty; speed = desired_speed; speed_dirty = false;
                        steps = pending_steps; pending_steps = 0;
#ifndef NDEBUG
                        set_step = debug_step_pending; debug_step_pending = false;
#endif
                        seek = pending_seek_ms; seek_exact = pending_seek_exact; seek_forward = pending_seek_forward; pending_seek_ms = -1;
                        set_audio = audio_dirty; audio_dirty = false;
                        set_whisper = whisper_dirty; whisper_dirty = false;
                        requested_step = desired_file_step; requested_whisper = desired_whisper; requested_whisper_serial = whisper_request;
                        set_surround = surround_dirty; surround_dirty = false;
                        requested_surround = desired_surround; requested_ears = surround_folder; requested_surround_serial = surround_request;
                        audio_id = desired_audio_id; muted = desired_mute;
                        volume = quest::audio::ducked_volume(desired_volume, narration_gain);
                        set_narration_gain = narration_gain_dirty; narration_gain_dirty = false;
                        set_subtitle = subtitle_dirty; subtitle_dirty = false;
                        subtitle_id = desired_subtitle_id; subtitle_command = desired_subtitle_command;
                        set_subtitle_delay = subtitle_delay_dirty; subtitle_delay_dirty = false;
                        subtitle_delay = desired_subtitle_delay; subtitle_delay_command = desired_subtitle_delay_command;
                        set_secondary = secondary_dirty; secondary_dirty = false;
                        secondary_id = desired_secondary_id; secondary_delay = desired_secondary_delay; secondary_command = desired_secondary_command;
                        set_audio_delay = audio_delay_dirty; audio_delay_dirty = false; audio_delay = desired_audio_delay;
                        subtitle_file = std::move(pending_subtitle_file); pending_subtitle_file = {};
                        extra_audio.swap(pending_audio_files); extra_captions.swap(pending_caption_files);
                    }
                }
                if (reversing.load()) {
                    // An ordinary seek or play ends playing backwards, whoever sends it. So does a failure nobody
                    // answers. Without a seek of its own the film goes on from the picture on show.
                    const bool dead = backwards_failed_us >= 0 && startup_us() - backwards_failed_us > 1500000;
                    if (seek >= 0 || (set_play && play) || dead) {
                        if (seek < 0) {
                            seek = std::max<int64_t>(reverse_state.position_us.load() / 1000, 0); seek_exact = true; seek_forward = false;
                            epoch_floor.store(std::max(epoch_floor.load(), last_epoch.load() + 1));
                        }
                        end_backwards(core);
                    } else {
                        steps = 0;
                        if (reverse_now.start) begin_backwards(core, reverse_now.start_ms, reverse_now.playing, reverse_now.path);
                        if (backwards && reverse_now.seek_ms >= 0) backwards->seek(reverse_now.seek_ms * 1000);
                        if (backwards && reverse_now.playing_dirty) backwards->play(reverse_now.playing);
                        if (backwards_pictures && backwards_pictures->failed.load() && backwards_failed_us < 0) {
                            drop_backwards();
                            reverse_state.fault = static_cast<int>(quest::reverse::Fault::surface);
                            reverse_state.phase = static_cast<int>(quest::reverse::Phase::failed);
                        }
                        if (backwards_failed_us < 0 && reverse_state.phase.load() == static_cast<int>(quest::reverse::Phase::failed))
                            backwards_failed_us = startup_us();
                    }
                }
                if (set_play && !play) checked(mpv_set_property_string(core, "pause", "yes"), "MPV source pause before audio");
                // Backwards the line and the memory belong to the reader that goes back.
                if (reversing.load() != backwards_hold) { backwards_hold = !backwards_hold; set_read_hold = true; }
                const bool hold = read_hold || backwards_hold;
                if (set_read_hold && hold != read_hold_active) {
                    read_hold_active = hold;
                    // Releasing goes back to whatever the listening policy last asked for.
                    if (!hold) { std::lock_guard<std::mutex> lock(commands_mutex); listening_cache = desired_listening_cache; }
                    set_listening_cache = true;
                }
                if (set_listening_cache) {
                    double seconds = read_hold_active ? 0.0 : listening_cache > 0 ? listening_cache : ordinary_cache_seconds;
                    double readahead = read_hold_active ? 0.0 : listening_cache > 0 ? listening_cache : ordinary_readahead_seconds;
                    // cache=auto uses cache-secs, which otherwise fills the byte
                    // budget far beyond demuxer-readahead-secs. Keep the network
                    // reader near ASR while listening; restore on disable.
                    const int result = mpv_set_property(core, "cache-secs", MPV_FORMAT_DOUBLE, &seconds);
                    if (result < 0) __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "Listening cache policy: %d", result);
                    // cache-secs is a floor together with demuxer-readahead-secs.
                    // Keep both at the ASR frontier: a farther video frontier
                    // would compete for a second range after old buffers drain.
                    const int ahead_result = mpv_set_property(core, "demuxer-readahead-secs", MPV_FORMAT_DOUBLE, &readahead);
                    if (ahead_result < 0) __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "Listening readahead policy: %d", ahead_result);
                    // Keep already decoded/buffered video intact. Background ASR
                    // must never force a seek or drop the film's buffers on enable.
                    next_snapshot = std::chrono::steady_clock::now();
                }
                const auto whisper_now = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
                if (set_whisper) whisper.request(requested_step, requested_whisper, requested_whisper_serial, whisper_now);
                if (whisper.pending()) whisper.tick(whisper_now, property(core, "pause") != "yes" &&
                    property(core, "paused-for-cache") != "yes" && !property(core, "current-ao").empty());
                if (whisper_serial != whisper.serial) next_snapshot = std::chrono::steady_clock::now();
                file_volume_step = whisper.step; whisper_level = whisper.enhanced ? 1 : 0; whisper_serial = whisper.serial; whisper_error = whisper.error;
                if (set_surround) { surround.request(requested_surround, requested_ears, requested_surround_serial); surround_checked = 0; }
                if (set_surround) follow_surround();
                if ((surround.wanted || surround.active() || set_surround) && whisper_now - surround_checked >= 100) {
                    surround_checked = whisper_now;
                    surround.update(recorded_layout.empty() ? property(core, "audio-params/channels") : recorded_layout,
                        quest::audio::Layout::number(property(core, "audio-params/samplerate")), whisper_now,
                        property(core, "pause") != "yes" && property(core, "paused-for-cache") != "yes" && property(core, "current-ao") == "aaudio");
                    if (surround_serial != surround.serial || surround_active != surround.active() || surround_error != surround.error)
                        next_snapshot = std::chrono::steady_clock::now();
                    surround_active = surround.active(); surround_serial = surround.serial; surround_error = surround.error;
                }
                for (const auto& [location, title] : extra_audio) {
                    const char* add[] = {"audio-add", location.c_str(), "auto", title.c_str(), nullptr};
                    mpv_command(core, add); // Optional: failure must not fail the video.
                    next_snapshot = std::chrono::steady_clock::now();
                }
                for (const auto& [location, title] : extra_captions) {
                    const char* add[] = {"sub-add", location.c_str(), "auto", title.c_str(), nullptr};
                    mpv_command(core, add);
                    next_snapshot = std::chrono::steady_clock::now();
                }
                if (subtitle_file.request) {
                    const int replacement = add_subtitle_file(core, subtitle_file);
                    if (replacement > 0 && subtitle_file.replace_id > 0 && subtitle_id == subtitle_file.replace_id)
                        subtitle_id = replacement;
                    next_snapshot = std::chrono::steady_clock::now();
                }
                if (set_speed) checked(mpv_set_property(core, "speed", MPV_FORMAT_DOUBLE, &speed), "MPV playback speed");
                if (set_audio) {
                    const auto selected = audio_id < 0 ? "auto" : (audio_id == 0 ? "no" : std::to_string(audio_id));
                    if (capture_layout_track && audio_id != capture_layout_track && audio_id >= 0)
                        clear_recorded_layout(core);
                    checked(mpv_set_property_string(core, "aid", selected.c_str()), "MPV audio track");
                    audio_layouts.select(audio_id);
                    next_snapshot = std::chrono::steady_clock::now();
                    checked(mpv_set_property(core, "volume", MPV_FORMAT_DOUBLE, &volume), "MPV volume");
                    int mute = muted || step_mode.load() ? 1 : 0;
                    checked(mpv_set_property(core, "mute", MPV_FORMAT_FLAG, &mute), "MPV mute");
                    audio_commands_applied.fetch_add(1);
                }
                if (set_narration_gain && !set_audio)
                    checked(mpv_set_property(core, "volume", MPV_FORMAT_DOUBLE, &volume), "MPV temporary narration gain");
                if (set_subtitle) {
                    const auto selected = subtitle_id < 0 ? "auto" : (subtitle_id == 0 ? "no" : std::to_string(subtitle_id));
                    checked(mpv_set_property_string(core, "sid", selected.c_str()), "MPV subtitle track");
                    subtitle_command_applied = std::max(subtitle_command_applied, subtitle_command);
                    next_snapshot = std::chrono::steady_clock::now();
                }
                if (set_audio_delay) checked(mpv_set_property(core, "audio-delay", MPV_FORMAT_DOUBLE, &audio_delay), "MPV audio delay");
                if (set_secondary) {
                    const auto selected = secondary_id == 0 ? "no" : std::to_string(secondary_id);
                    checked(mpv_set_property_string(core, "secondary-sid", selected.c_str()), "MPV secondary subtitle track");
                    checked(mpv_set_property(core, "secondary-sub-delay", MPV_FORMAT_DOUBLE, &secondary_delay), "MPV secondary subtitle delay");
                    secondary_delay_applied = secondary_delay; secondary_id_applied = secondary_id;
                    secondary_command_applied = secondary_command;
                }
                if (set_subtitle_delay) {
                    checked(mpv_set_property(core, "sub-delay", MPV_FORMAT_DOUBLE, &subtitle_delay), "MPV subtitle delay");
                    subtitle_delay_applied = subtitle_delay;
                    subtitle_command_applied = std::max(subtitle_command_applied, subtitle_delay_command);
                    next_snapshot = std::chrono::steady_clock::now();
                }
                const bool retry_seek = seek < 0 && seek_retry.floor && seek_retry.ready(epoch_floor.load(), last_epoch.load(),
                    seek_render_failure_floor.load(), startup_us());
                if (seek >= 0 && !seek_exact) seek_exact = quest::jumps_exactly(false, seek, hidden_lead(core));
                if (seek >= 0 || retry_seek) {
                    // Flush cannot invalidate a MediaCodec surface while the
                    // worker is mapping that surface. The worker still serves
                    // advanced-control update tasks while new renders wait.
                    ActiveFlag seeking(seek_in_progress);
                    const auto idle_deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
                    while (render_in_progress.load() && !closing.load() && !render_failed.load() &&
                           std::chrono::steady_clock::now() < idle_deadline)
                        std::this_thread::sleep_for(std::chrono::milliseconds(1));
                    if (closing.load()) break;
                    require(!render_in_progress.load() && !render_failed.load(), "MPV seek renderer did not quiesce");
                    if (retry_seek) {
                        const auto retry = seek_retry;
                        seek_retry = {};
                        seek_retry_floor.store(0);
                        std::lock_guard<std::mutex> lock(commands_mutex);
                        // A successful render or a newer transport command may have arrived
                        // while waiting for the renderer to quiesce.
                        if (!closing.load() && retry.may_issue(desired_play, pending_seek_ms >= 0, epoch_floor.load(),
                                last_epoch.load(), seek_render_failure_floor.load(), startup_us())) {
                            seek = retry.position_ms;
                            seek_exact = retry.exact;
                            seek_forward = false;
                            epoch_floor.store(retry.floor + 1);
                            seek_render_retries.fetch_add(1);
                        }
                    } else {
                        seek_retry = quest::SeekFrameRetry::arm(seek, seek_exact, epoch_floor.load(), layer(), hardware_decoding.load());
                        seek_retry_floor.store(seek_retry.floor);
                    }
                    if (seek >= 0) {
                        // A relative seek queued in MPV adds to one still waiting there; only
                        // issue one once MPV has taken the previous seek (MPV_EVENT_SEEK). Discs
                        // and paired MVC/FS3D views keep their own seek handling.
                        quest::KeyframeSeek keyframe{false, seek / 1000.0};
                        if (seek_forward && !seek_exact && !awaiting_seek_event && !iso_input && !software_layer) {
                            double clock = 0.0, duration = 0.0;
                            const bool clock_known = mpv_get_property(core, "time-pos", MPV_FORMAT_DOUBLE, &clock) >= 0 && std::isfinite(clock);
                            const bool duration_known = mpv_get_property(core, "duration", MPV_FORMAT_DOUBLE, &duration) >= 0 && std::isfinite(duration);
                            keyframe = quest::forward_keyframe_seek(seek, clock_known, clock, duration_known, duration);
                        }
                        // Start a fresh observation window after the jump. The discontinuity
                        // is separate from alternating audio/video reads within a window.
                        network_seeks = quest::NetworkSeekPattern{};
                        awaiting_seek_event = true; core_eof.store(false);
                        __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Seek %s %lld ms; epoch=%llu floor=%llu mode=%s",
                            retry_seek ? "retry after missing hardware frame" : "request",
                            static_cast<long long>(seek), static_cast<unsigned long long>(last_epoch.load()),
                            static_cast<unsigned long long>(epoch_floor.load()),
                            seek_exact ? "exact" : (keyframe.relative ? "speed forward" : "speed"));
                        // A step still on its way would go on from the target.
                        if (step_watch.active()) {
                            step_watch.cancel();
                            checked(mpv_set_property_string(core, "pause", "yes"), "MPV pause before seek");
                        }
                        seeks_started.fetch_add(1);
                        last_seek_exact.store(seek_exact);
                        const auto seconds = std::to_string(keyframe.relative ? keyframe.seconds : seek / 1000.0);
                        const char* command[] = {"seek", seconds.c_str(),
                            seek_exact ? "absolute+exact" : (keyframe.relative ? "relative+keyframes" : "absolute+keyframes"), nullptr};
                        checked(mpv_command(core, command), "MPV source seek");
                        if (keyframe.relative) forward_keyframe_seeks.fetch_add(1);
                        seeks_completed.fetch_add(1);
                    }
                }
                if (set_play && play) {
                    seek_retry = {};
                    seek_retry_floor.store(0);
                    step_watch.cancel();
                    if (step_mode.exchange(false)) {
                        int mute = 0;
                        { std::lock_guard<std::mutex> lock(commands_mutex); mute = desired_mute ? 1 : 0; }
                        checked(mpv_set_property(core, "mute", MPV_FORMAT_FLAG, &mute), "MPV mute after frame step");
                    }
                    checked(mpv_set_property_string(core, "pause", "no"), "MPV source play");
                } else if (steps > 0 && seek < 0) {
                    if (!step_mode.exchange(true)) {
                        int mute = 1;
                        mpv_set_property(core, "mute", MPV_FORMAT_FLAG, &mute);
                    }
                    // 'play' shows the following frames without a seek, so nothing is decoded again.
                    const auto count = std::to_string(steps);
                    const char* command[] = {"frame-step", count.c_str(), "play", nullptr};
                    const int result = mpv_command(core, command);
                    if (result < 0) __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "Frame step: %s", mpv_error_string(result));
                    else {
                        step_watch.issue(startup_us()); frame_steps.fetch_add(static_cast<uint64_t>(steps));
                        // The layer's position poll names the new frame as soon as it is out.
                        layer_published_at = {};
                    }
                }
                if (set_play) next_snapshot = std::chrono::steady_clock::now();
#ifndef NDEBUG
                if (set_step) {
                    int paused = 0;
                    checked(mpv_get_property(core, "pause", MPV_FORMAT_FLAG, &paused), "MPV step pause observation");
                    require(paused && !set_play && seek < 0, "Debug frame step requires a paused source without seek/play");
                    // 'play' mode advances the decoder without a seek/VO reset.
                    const char* command[] = {"frame-step", "1", "play", nullptr};
                    checked(mpv_command(core, command), "MPV forward frame step");
                    debug_steps_applied.fetch_add(1);
                }
#endif
                if (step_watch.active() && step_watch.poll(property(core, "pause") == "yes",
                        property(core, "paused-for-cache") == "yes", startup_us()))
                    checked(mpv_set_property_string(core, "pause", "yes"), "MPV pause after frame step");
                if (insv) {
                    if (set_play) insv_hold = false; // the command above has just decided
                    if (insv_remote && loaded && std::chrono::steady_clock::now() >= insv_beside) {
                        double read = 0; // unknown right after a seek: then only what is about to be shown
                        const bool known = mpv_get_property(core, "demuxer-cache-time", MPV_FORMAT_DOUBLE, &read) >= 0;
                        insv->beside(known && read > 0 ? static_cast<int64_t>(read * 1e6) : 0);
                        insv_beside = std::chrono::steady_clock::now() + std::chrono::milliseconds(100);
                    }
                    const bool short_of_data = loaded && insv->short_of_data();
                    if (short_of_data && !insv_hold && property(core, "pause") == "no") {
                        mpv_set_property_string(core, "pause", "yes");
                        insv_hold = true;
                        next_snapshot = std::chrono::steady_clock::now();
                        __android_log_print(ANDROID_LOG_INFO, "QuestInsv", "Waiting for the second lens's data");
                    } else if (!short_of_data && insv_hold) {
                        insv_hold = false;
                        mpv_set_property_string(core, "pause", "no");
                        next_snapshot = std::chrono::steady_clock::now();
                    }
                }
                control_call.enter("wait_event", startup_us());
                auto* event = mpv_wait_event(core, 0.01);
                control_call.enter("event", startup_us());
                require(event != nullptr, "MPV source event unavailable");
                if (event->event_id == MPV_EVENT_LOG_MESSAGE) {
                    const auto* log = static_cast<const mpv_event_log_message*>(event->data);
                    log_modules.observe(log->prefix, log->text, startup_us());
                    if (const auto news = std::string_view(log->text).find("THRU3D_ATMOS "); news != std::string_view::npos)
                        __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "%s", log->text + news);
                    if (audio_layouts.observe(log->prefix, log->text))
                        next_snapshot = std::chrono::steady_clock::now();
                    if (!playback_privacy.load()) {
                        if (http_proxy.empty()) {
                            __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "[%s] %s", log->prefix, log->text);
                        } else {
                            const auto line = quest::proxied_mpv_log(log->prefix, log->text, http_proxy);
                            __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "%s", line.c_str());
                        }
                    }
                    if (loaded && dimensions.load() == 0 && std::string(log->prefix) == "curl" &&
                        std::string_view(log->text).rfind("stream level seek from", 0) == 0 && opening_seeks.searching()) {
                        const auto now = std::chrono::steady_clock::now();
                        if (!opening_seeks_noted) {
                            opening_seeks_noted = true;
                            __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource",
                                "Opening still searching the remote file; output wait follows the seeks");
                        }
                        format_deadline = quest::LeadingAudioWait::extended(format_deadline, now, opening_limit,
                            std::chrono::seconds(quest::OpeningSeekWait::wait_seconds));
                    }
                    if (loaded && audio && !insv && !network_interleave_compat && !interleave_suspect.load() &&
                        (path.rfind("http://", 0) == 0 || path.rfind("https://", 0) == 0) &&
                        std::string(log->prefix) == "curl") {
                        unsigned long long from = 0, to = 0;
                        if (std::sscanf(log->text, "stream level seek from %llu to %llu", &from, &to) == 2 &&
                            property(core, "file-format").rfind("mov", 0) == 0 && network_seeks.observe(from, to)) {
                            interleave_suspect.store(true);
                            mpv_set_property_string(core, "pause", "yes");
                            next_snapshot = std::chrono::steady_clock::now();
                        }
                    }
                    // A software decoder can lose its properties entirely when mediacodec_embed
                    // rejects its frames. An empty hwdec-current during initialization is not
                    // enough evidence; the terminal video-chain error is.
                    if (quest::layer_software_decoder(layer(), software_layer, log->prefix, log->text))
                        software_decoder = true;
                    if (std::string_view(log->text).rfind("Thru3D Profile 5 RPU enabled", 0) == 0)
                        dolby_rpu_decoders.fetch_add(1);
                    if (std::string_view(log->text).find("Thru3D Profile 20 RPU enabled") != std::string_view::npos)
                        dolby_views.store(true);
                    // FFmpeg patch 0009 gave up on a decoder holding every input without a frame. Fixed
                    // text, logged even under playback privacy, so exported logs show the bound fired.
                    if (std::string_view(log->prefix) == "ffmpeg/video" &&
                        std::string_view(log->text).find("giving up on this decoder") != std::string_view::npos)
                        __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "MediaCodec feed stalled; MPV moves to the next decoder");
                    // FFmpeg patch 0015 sent this stream to the MV-HEVC (or Dolby) hardware decoder: its
                    // images carry two views. Logged before the decoder exists, so before any frame.
                    if (std::string_view(log->prefix) == "ffmpeg/video" &&
                        std::string_view(log->text).find("Multi-layer HEVC: requesting") != std::string_view::npos)
                        multiview.store(true);
                    if (std::string_view(log->prefix) == "vd" &&
                        std::string_view(log->text).rfind("Attempting next decoding method", 0) == 0)
                        decoder_abandoned_us.store(startup_us());
                    if (quest::playback_reset(log->prefix, log->text)) {
                        reset_images_dropped.store(0);
                        playback_reset_us.store(startup_us());
                    }
                    // Only a picture software can carry: a large one gets the hardware decoder again on its next open.
                    if (quest::hardware_decoder_abandoned(log->prefix, log->text) &&
                        quest::software_can_carry(std::atoll(property(core, "current-tracks/video/demux-w").c_str()),
                                                  std::atoll(property(core, "current-tracks/video/demux-h").c_str())))
                        abandoned_hardware().remember(path);
                    // FFmpeg patch 0010 skipped non-reference pictures to catch up. Only a count, so
                    // logged under playback privacy too.
                    long long skipped_pictures = 0;
                    if (std::string_view(log->prefix) == "ffmpeg/video" &&
                        std::sscanf(log->text, "Thru3D skipped %lld non-reference pictures", &skipped_pictures) == 1)
                        __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Decoder skipped %lld non-reference pictures to catch up",
                                            skipped_pictures);
                    if (quest::layer_video_chain_failed(layer(), software_layer, log->log_level <= MPV_LOG_LEVEL_ERROR,
                                                       log->prefix, log->text)) {
                        software_fallback.store(true);
                        mpv_set_property_string(core, "pause", "yes");
                        next_snapshot = std::chrono::steady_clock::now();
                    }
                    // Keep a fixed cause, never a log line containing a signed address.
                    // MPV patch 0011 found a playlist from another host pointing at loopback.
                    // Fixed text, logged under playback privacy too.
                    if (!hls_loopback_seen && quest::hls_loopback_log(log->text)) {
                        hls_loopback_seen = true;
                        __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "HLS playlist from another host references loopback; %s",
                                            std::string_view(log->text).find("rebased") != std::string_view::npos ?
                                            "using the playlist host" : "rebasing is off");
                    }
                    if (!loaded && log->log_level <= MPV_LOG_LEVEL_ERROR && source_failure.reason.empty()) {
                        source_failure = quest::playback_log_failure(log->prefix, log->text);
                    }
                } else if (event->event_id == MPV_EVENT_HOOK && event->reply_userdata == kDecoderRateHook) {
                    control_call.enter("decoder_rate_hook", startup_us());
                    // The file is open and its decoders do not exist yet; the seek to its start comes after this.
                    if (!iso_input && !live_mirror && quest::reads_from_first_packet(property(core, "file-format"), start_ms))
                        mpv_set_property_string(core, "start", "none");
                    set_decoder_rate(core, fel_device && hardware && !layer() ? &fel : nullptr);
                    // Only sound that is placed around the viewer has a use for speakers above.
                    if (room && quest::audio::system_atmos_allowed()) {
                        std::lock_guard<std::mutex> lock(commands_mutex);
                        atmos_on = !desired_surround.empty();
                        atmos_ready = quest::audio::system_atmos(core, atmos_on);
                    }
                    const auto main_video = main_video_track(core);
                    const auto file_format = property(core, "file-format");
                    if (hardware && !software_layer && !iso_input && !live_mirror && fs3d.empty() &&
                        quest::remote_untimed_in_software(path, android_get_device_api_level(), file_format, main_video.codec, main_video.width, main_video.height)) {
                        __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource",
                            "%s without display times read through an address on Android 10: decoding in software%s", file_format == "avi" ? "AVI" : "Old MKV",
                            layer() ? ", off the compositor layer" : "");
                        mpv_set_property_string(core, "hwdec", "no");
                        // Software frames cannot enter the layer's decoder surface: the session moves to the
                        // eye buffers at once, where this same check picks software again.
                        if (layer()) {
                            software_fallback.store(true);
                            mpv_set_property_string(core, "pause", "yes");
                            next_snapshot = std::chrono::steady_clock::now();
                        }
                    }
                    mpv_hook_continue(core, static_cast<const mpv_event_hook*>(event->data)->id);
                } else if (event->event_id == MPV_EVENT_PROPERTY_CHANGE && event->reply_userdata >= 41 && event->reply_userdata <= 44) {
                    next_snapshot = std::chrono::steady_clock::now();
                } else if (event->event_id == MPV_EVENT_FILE_LOADED) {
                    control_call.enter("file_loaded", startup_us());
                    source_failure = {}; // Opening recovered; ignore later sidecar warnings.
                    if (!loaded && (iso_input || (software_layer && !live_mirror))) {
                        // The main demuxer has copied these options. Later lavf
                        // opens (including audio-add and sub-add) use the current
                        // options and must probe their own file format.
                        // This relies on the main file being opened only once (the
                        // single loadfile above): an edition switch or reload would
                        // reopen it without bd_mvc/matroska and lose MVC decoding.
                        // A failed reset only costs sidecar tracks, never the film.
                        auto reset = [&](const char* key, const char* value) {
                            const int result = mpv_set_property_string(core, key, value);
                            if (result < 0) __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource",
                                "Sidecar option reset %s: %s", key, mpv_error_string(result));
                        };
                        reset("demuxer-lavf-format", "");
                        if (iso_input && (iso_playlist != -1 || (fel_device && hardware))) reset("demuxer-lavf-o", "");
                        if (iso_input && iso_playlist == -2) reset("demuxer-lavf-probe-info", "auto");
                    }
                    if (!loaded && audio) for (const auto& [location, title] : audio_files) {
                        bool select_primary = false;
                        {
                            std::lock_guard<std::mutex> lock(commands_mutex);
                            // Preserve an explicit off/track choice already applied while loading.
                            select_primary = required_primary_audio && desired_audio_id < 0;
                        }
                        const char* add[] = {"audio-add", location.c_str(), select_primary ? "select" : "auto", title.c_str(), nullptr};
                        const int added = mpv_command(core, add);
                        if (required_primary_audio) checked(added, "MPV required primary audio");
                        __android_log_print(added < 0 ? ANDROID_LOG_WARN : ANDROID_LOG_INFO, "QuestMpvSource",
                            "Extra audio track '%s': %s", title.c_str(), mpv_error_string(added));
                    }
                    if (!loaded) for (const auto& [location, title] : subtitle_files) {
                        // Preserve the CC off/selected state, including a command sent while loading.
                        // Godot renders sub-text in its own Label3D; never burn it into the video.
                        const char* add[] = {"sub-add", location.c_str(), "auto", title.c_str(), nullptr};
                        const int added = mpv_command(core, add);
                        __android_log_print(added < 0 ? ANDROID_LOG_WARN : ANDROID_LOG_INFO, "QuestMpvSource",
                            "Extra subtitle track '%s': %s", title.c_str(), mpv_error_string(added));
                    }
                    if (layer()) {
                        // The container already names these before the decoder's first output reaches
                        // the layer surface; VIDEO_RECONFIG would only confirm them after it is shown.
                        if (property(core, "current-tracks/video/dolby-vision-profile") == "5") dolby_profile5.store(true);
                        if (fel_device && property(core, "current-tracks/video/dolby-vision-profile") == "7")
                            fel_reopen.store(true);
                        const std::string rotate = property(core, "current-tracks/video/demux-rotation");
                        if (!rotate.empty() && rotate.find_first_not_of("-0123456789") == std::string::npos && rotate.size() < 6)
                            source_rotation.store(quest::frame_rotation(std::stoi(rotate)));
                    }
                    file_loaded_us.store(startup_us());
                    {
                        // The container already names the coded size. An oversized video
                        // fails now instead of after a slow software decode of its first frame.
                        int64_t demux_w = 0, demux_h = 0;
                        if (mpv_get_property(core, "current-tracks/video/demux-w", MPV_FORMAT_INT64, &demux_w) >= 0 &&
                            mpv_get_property(core, "current-tracks/video/demux-h", MPV_FORMAT_INT64, &demux_h) >= 0 &&
                            !quest::source_dimensions_supported(demux_w, demux_h, tall_hevc(core))) {
                            refuse_size(core, demux_w, demux_h);
                            try { snapshot(core); } catch (...) {} // the failure report carries the stream parameters
                            throw std::runtime_error(quest::kSourceDimensionsExceeded);
                        }
                    }
                    loaded = true; server_busy.store(false); set_state("ready");
                    format_deadline = std::chrono::steady_clock::now() + std::chrono::seconds(15);
                    format_limit = std::chrono::steady_clock::now() + std::chrono::seconds(quest::LeadingAudioWait::limit_seconds);
                    opening_seeks.reset();
                    opening_limit = std::chrono::steady_clock::now() + std::chrono::seconds(quest::OpeningSeekWait::limit_seconds);
                }
                else if (event->event_id == MPV_EVENT_VIDEO_RECONFIG) format(core);
                else if (event->event_id == MPV_EVENT_SEEK) {
                    awaiting_seek_event = false; core_eof.store(false); whisper.invalidate(whisper_now); surround.invalidate();
                    late_frames.interrupted();
                }
                else if (event->event_id == MPV_EVENT_AUDIO_RECONFIG) { whisper.invalidate(whisper_now); surround.invalidate(); follow_surround(); }
                else if (event->event_id == MPV_EVENT_PLAYBACK_RESTART) {
                    if (layer() && !awaiting_seek_event) publish_layer(core, true);
                    if (!awaiting_seek_event) { seek_retry.restarted(startup_us()); restoring_until_us = -1; }
                    next_snapshot = std::chrono::steady_clock::now();
                }
                else if (event->event_id == MPV_EVENT_END_FILE) {
                    const auto* end = static_cast<const mpv_event_end_file*>(event->data);
                    if (end->error < 0 && quest::layer_end_is_software_fallback(layer(), software_layer, software_decoder,
                                                                                 end->error == MPV_ERROR_NOTHING_TO_PLAY)) {
                        // Not a failure: the file plays in the eye buffers, where Godot reopens it on seeing
                        // layer_compatible=false.
                        software_fallback.store(true);
                        next_snapshot = std::chrono::steady_clock::now();
                    } else if (end->error < 0) {
                        int http_status = 0;
                        if (end->error == MPV_ERROR_LOADING_FAILED) {
                            // The source-frame build attaches the primary probe's status to this
                            // end event. libmpv's separate log queue has no request identity.
                            mpv_node data{};
                            if (mpv_event_to_node(&data, event) >= 0) {
                                if (data.format == MPV_FORMAT_NODE_MAP) {
                                    const auto* map = data.u.list;
                                    for (int i = 0; i < map->num; ++i) {
                                        const auto& value = map->values[i];
                                        if (std::string_view(map->keys[i]) == "http_status" &&
                                            value.format == MPV_FORMAT_INT64 &&
                                            value.u.int64 >= 400 && value.u.int64 <= 599) {
                                            http_status = static_cast<int>(value.u.int64);
                                            break;
                                        }
                                    }
                                }
                                mpv_free_node_contents(&data);
                            }
                        }
                        // The first request's end is not yet limited to the file size. MiniDLNA refuses
                        // an end past the file instead of shortening it, so videos under 32 MiB never
                        // opened. Ask once more without an end.
                        if (http_status == 416 && !loaded && !open_range_tried && !live_mirror && !closing.load()) {
                            open_range_tried = true;
                            source_failure = {};
                            __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Range end refused; reopening without one");
                            load_source(true);
                            continue;
                        }
                        if (!live_mirror && !closing.load() && busy_server.take(http_status, loaded, path)) {
                            source_failure = {};
                            server_busy.store(true);
                            __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Server busy (HTTP %d); asking once more", http_status);
                            ask_again_in(quest::BusyServerRetry::pause_ms);
                            continue;
                        }
                        // Read through the headset's own relay, the relay knows why it stopped (PlaybackFailure.report).
                        if (source_failure.reason == "source_cut" && !quest::other_host(path)) source_failure = {};
                        if (!live_mirror && !closing.load()) if (const int pause = cut_answer.pause_ms(
                                http_status == 0 && source_failure.reason == "source_cut", loaded, path)) {
                            source_failure = {};
                            __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Server closed without sending data; asking again in %d ms", pause);
                            ask_again_in(pause);
                            continue;
                        }
                        const auto diagnosis = quest::hls_loopback_failure(quest::playback_end_failure(end->error,
                            http_status != 0 ? quest::PlaybackFailure{} : source_failure), hls_loopback_seen && http_status == 0);
                        const std::string detail = std::string("MPV playback: ") + mpv_error_string(end->error) +
                            (diagnosis.detail.empty() ? "" : "; " + diagnosis.detail);
                        set_state("failed", detail, end->error, diagnosis.reason, diagnosis.stage, http_status);
                        break;
                    }
                    set_state(end->reason == MPV_END_FILE_REASON_EOF ? "ended" : "stopped");
                    // Preserve EOF slots and the last source frame until consumer retirement.
                }
                if (layer() && loaded) {
                    // A redraw request re-announces the shown frame (a new processing generation);
                    // during playback the position advances a few times per second.
                    std::lock_guard<std::mutex> lock(frames_mutex);
                    const bool redraw = force_redraw.exchange(false) && layer_frame > 0;
                    if (redraw) { layer_token = ++token_sequence; published.fetch_add(1); }
                }
                if (layer() && loaded && !awaiting_seek_event && !reversing.load() &&
                    std::chrono::steady_clock::now() - layer_published_at >= std::chrono::milliseconds(200)) {
                    double position = 0;
                    control_call.enter("layer_position", startup_us());
                    if (mpv_get_property(core, "time-pos", MPV_FORMAT_DOUBLE, &position) >= 0 && std::isfinite(position) &&
                        std::abs(position - layer_published_position) >= 0.001) publish_layer(core, false);
                }
                // Without its video track, and until that shows something again, MPV has nothing true to say about it:
                // the last snapshot stands, a paused film.
                const bool snapshot_stands = reversing.load() || (restoring_until_us >= 0 && startup_us() < restoring_until_us);
                if (!snapshot_stands && std::chrono::steady_clock::now() >= next_snapshot) {
                    control_call.enter("snapshot", startup_us());
                    if (loaded && dimensions.load() == 0) {
                        if (layer() && !software_layer && !software_fallback.load() && property(core, "hwdec-current") == "no")
                            software_fallback.store(true);
                        format(core);
                        require(dimensions.load() != 0 || std::max(log_modules.spatial_pairs_refused(), core_log.spatial_pairs_refused()) <
                                quest::kSpatialRefusalLimit, quest::kSpatialEyesUnknown);
                        double cached = 0;
                        if (network_interleave_compat && dimensions.load() == 0 &&
                            mpv_get_property(core, "demuxer-cache-duration", MPV_FORMAT_DOUBLE, &cached) >= 0 &&
                            leading_audio.grew(cached)) {
                            const auto now = std::chrono::steady_clock::now();
                            // Once, when the ordinary wait would have ended: the cause of a long first picture.
                            if (!leading_audio_noted && now >= format_limit - std::chrono::seconds(
                                    quest::LeadingAudioWait::limit_seconds - quest::LeadingAudioWait::wait_seconds)) {
                                leading_audio_noted = true;
                                __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource",
                                    "Leading audio still arriving (%.0f s buffered); output wait follows the read", cached);
                            }
                            format_deadline = quest::LeadingAudioWait::extended(format_deadline, now, format_limit,
                                std::chrono::seconds(quest::LeadingAudioWait::wait_seconds));
                        }
                        if (dimensions.load() == 0) {
                            double buffered = -1;
                            if (mpv_get_property(core, "demuxer-cache-duration", MPV_FORMAT_DOUBLE, &buffered) < 0) buffered = -1;
                            const int64_t received = received_bytes.load();
                            if (arriving_data.arriving(received, buffered)) {
                                const auto now = std::chrono::steady_clock::now();
                                // Once, when the ordinary wait would have ended.
                                if (!arriving_data_noted && now >= opening_limit - std::chrono::seconds(
                                        quest::ArrivingDataWait::limit_seconds - quest::ArrivingDataWait::wait_seconds)) {
                                    arriving_data_noted = true;
                                    __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource",
                                        "Film data still arriving (%lld KB so far); output wait follows the read", static_cast<long long>(received / 1024));
                                }
                                format_deadline = quest::LeadingAudioWait::extended(format_deadline, now, opening_limit,
                                    std::chrono::seconds(quest::ArrivingDataWait::wait_seconds));
                            }
                        }
                        require(dimensions.load() != 0 || std::chrono::steady_clock::now() < format_deadline,
                                "MPV video output format did not become ready within 15 seconds");
                    }
                    snapshot(core); next_snapshot = std::chrono::steady_clock::now() + std::chrono::milliseconds(100);
                    if (loaded && late_frames_follow) {
                        double behind = 0;
                        if (property(core, "pause") != "no" || property(core, "paused-for-cache") == "yes" || property(core, "hwdec-current") == "no" ||
                            mpv_get_property(core, "avsync", MPV_FORMAT_DOUBLE, &behind) < 0) {
                            late_frames.interrupted();
                        } else if (late_frames.observe(behind, startup_us())) {
                            mpv_set_property_string(core, "framedrop", late_frames.shown() ? "decoder" : "decoder+vo");
                            __android_log_print(ANDROID_LOG_INFO, "QuestMpvSource", "Picture %.2f s behind the sound: late pictures are %s",
                                                behind, late_frames.shown() ? "shown" : "skipped again");
                        }
                    }
                    if (layer()) {
                        // EOF names the frame still on the surface: the last one announced.
                        std::lock_guard<std::mutex> lock(frames_mutex);
                        final_ticket = {};
                        if (core_eof.load() && layer_frame > 0) {
                            final_ticket.source_epoch = last_epoch.load(); final_ticket.frame_id = layer_frame;
                            final_ticket.media_pts_us = layer_pts_us;
                        }
                    }
                }
            }
            if (render_failed.load()) {
                std::string cause;
                { std::lock_guard<std::mutex> lock(frames_mutex); cause = render_error; }
                set_state("failed", "Shared renderer failed; see render_error", 0,
                    quest::render_failure_reason(cause), "output");
            }
        } catch (const std::exception& failure) {
            const auto diagnosis = quest::playback_exception_failure(failure.what());
            set_state("failed", failure.what(), 0, diagnosis.reason, diagnosis.stage);
        }
        note_close_requested(); closing.store(true); wake.notify_all();
        control_call.enter("closing", startup_us());
        drop_backwards(); // before the surface goes back to its owner
        // The watch client must go before the core: termination waits for every client.
        watch_stop.store(true);
        if (watch) mpv_wakeup(watch);
        if (watch_thread.joinable()) watch_thread.join();
        if (watch) { mpv_destroy(watch); watch = nullptr; }
        // Rendering disposes its context before this ordinary API destroys the core.
        close_stage.store("render_join");
        if (render_thread.joinable()) render_thread.join();
        close_stage.store("core_terminate");
        quest::live::source_closing(capture_owner.load());
        if (core) mpv_terminate_destroy(core);
        close_stage.store("capture_close");
        quest::audio::RoomOutputs::close(capture_owner.load());
        quest::live::source_close(capture_owner.exchange(0));
        close_stage.store("done");
        done.store(true);
    }
    void allocate(Slot& slot, int width, int height) {
        GLint maximum = 0; glGetIntegerv(GL_MAX_TEXTURE_SIZE, &maximum);
        require(width <= maximum && height <= maximum, "MPV source exceeds device GL texture limit");
        glGenTextures(1, &slot.color); glBindTexture(GL_TEXTURE_2D, slot.color);
        glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, width, height);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glGenFramebuffers(1, &slot.fbo); glBindFramebuffer(GL_FRAMEBUFFER, slot.fbo);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, slot.color, 0);
        require(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE && glGetError() == GL_NO_ERROR,
                "MPV shared RGBA8 slot allocation failed");
    }
    void poll_retirements() {
        for (auto& slot : slots) if (slot.phase == Phase::retiring && slot_fence_complete(slot)) {
            glDeleteSync(slot.fence); slot.fence = nullptr; slot.phase = Phase::free;
            drop_image(slot); // the producer or last consumer has finished reading the image
        }
    }
    bool outstanding_leases() {
        for (auto& slot : slots) if (slot.phase == Phase::acquired || slot.phase == Phase::retiring) return true;
        return false;
    }
    // Called on the sole producer. If its previous read of a decoder image is still in
    // flight, leave the ready slot claimable and retry without holding the XR thread's lock.
    Slot* reserve_render_slot() {
        bool waiting = false;
        while (!closing.load() && !seek_in_progress.load()) {
            {
                std::lock_guard<std::mutex> lock(frames_mutex);
                const bool retry = waiting;
                if (retry) poll_retirements();
                if (auto* target = quest::writable_source_slot(slots, slot_fence_complete, waiting)) {
                    if (target->fence) { glDeleteSync(target->fence); target->fence = nullptr; }
                    drop_image(*target);
                    target->phase = Phase::rendering;
                    return target;
                }
                if (!waiting) return nullptr;
                if (!retry) decoder_recycle_waits.fetch_add(1);
            }
            std::unique_lock<std::mutex> lock(wait_mutex);
            wake.wait_for(lock, std::chrono::milliseconds(2));
        }
        return nullptr;
    }
    /** Render thread, off the layer, while the film plays backwards: the newest picture of the queue into a slot like
     * any of MPV's, at the size MPV's have. The epoch stays: to the owner this is the same film going on. */
    void publish_backwards(quest::reverse::Pictures& pictures, bool again) {
        pictures.tidy();
        const bool fresh = pictures.take();
        if (!pictures.showing() || pictures.failed.load() || (!fresh && !again && !backwards_owed)) return;
        backwards_owed = true; backwards_repeat |= again && !fresh;
        const auto packed = dimensions.load();
        const int64_t pts = pictures.position_us();
        if (!packed || pts < 0) { backwards_owed = false; return; }
        Slot* target = reserve_render_slot();
        if (!target) return; // tried again in a moment
        const int width = static_cast<int>(packed >> 32), height = static_cast<int>(packed & 0xffffffffu);
        const auto size = quest::frame_color_size(width, height, 0, max_output_width.load());
        if (target->color && (target->out_width != size.width || target->out_height != size.height)) {
            glDeleteFramebuffers(1, &target->fbo); glDeleteTextures(1, &target->color); target->fbo = target->color = 0;
        }
        if (!target->color) { allocate(*target, size.width, size.height); target->out_width = size.width; target->out_height = size.height; }
        const bool drawn = pictures.copy(display, target->fbo, size.width, size.height);
        const GLsync fence = drawn ? glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0) : nullptr;
        glFlush();
        std::lock_guard<std::mutex> lock(frames_mutex);
        const auto epoch = last_epoch.load();
        if (!fence || epoch < epoch_floor.load() || closing.load()) {
            // A seek of the owner's has come between, or this device cannot read the queue.
            if (!fence) pictures.failed.store(true);
            if (fence) glDeleteSync(fence);
            target->phase = Phase::free; backwards_owed = backwards_repeat = false;
            return;
        }
        quest_mpv_source_frame ticket{};
        ticket.struct_size = sizeof(ticket); ticket.api_version = QUEST_MPV_SOURCE_FRAME_API_VERSION;
        ticket.flags = QUEST_MPV_HAS_IMAGE | QUEST_MPV_PTS_VALID | QUEST_MPV_RENDER_VALID;
        ticket.frame_id = backwards_repeat ? std::max(backwards_frame, uint64_t(1)) : (backwards_frame = std::max(backwards_frame, last_acquired_id) + 1);
        ticket.source_epoch = epoch; ticket.media_pts_us = quest::shown_pts_us(pts);
        ticket.width = width; ticket.height = height;
        target->fence = fence; target->ticket = ticket; target->spatial = {}; target->fel_composited = false;
        target->token = ++token_sequence; target->allow_repeat = backwards_repeat;
        target->phase = Phase::ready; published.fetch_add(1);
        backwards_owed = backwards_repeat = false;
    }
    bool backwards_owed = false, backwards_repeat = false; // render thread
    std::atomic<bool> letting_go{false}; // asks the render thread to drop MPV's last picture
    /** MPV has no picture of its own now: whatever it still holds or asks for goes undrawn. */
    void skip_picture(mpv_render_context* renderer) {
        int skip = 1;
        mpv_render_param dropped[] = {{MPV_RENDER_PARAM_SKIP_RENDERING, &skip}, {MPV_RENDER_PARAM_INVALID, nullptr}};
        mpv_render_context_render(renderer, dropped);
        mpv_render_context_report_swap(renderer);
    }
    void render(mpv_handle* core) noexcept {
        std::shared_ptr<quest::reverse::Pictures> pictures; // this thread's share of the queue
        EGLContext context = EGL_NO_CONTEXT; EGLSurface surface = EGL_NO_SURFACE;
        mpv_render_context* renderer = nullptr; void* library = nullptr;
        render_stage.store("running");
        try {
            require(extension_available(), "MPV private source-frame handshake unavailable");
            require(eglBindAPI(EGL_OPENGL_ES_API), "MPV shared EGL GLES binding failed");
            const EGLint attributes[] = {EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT_KHR, EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
                EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
            EGLConfig config = nullptr; EGLint count = 0;
            require(eglChooseConfig(display, attributes, &config, 1, &count) && count == 1, "MPV shared EGL config unavailable");
            const EGLint version[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
            context = eglCreateContext(display, config, owner_context, version);
            require(context != EGL_NO_CONTEXT, "MPV context sharing with Godot failed");
            const EGLint size[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
            surface = eglCreatePbufferSurface(display, config, size);
            require(surface != EGL_NO_SURFACE && eglMakeCurrent(display, surface, surface, context), "MPV shared worker context unavailable");
            library = dlopen("libGLESv3.so", RTLD_NOW | RTLD_LOCAL); require(library != nullptr, "MPV GLES symbols unavailable");
            mpv_opengl_init_params init{resolve, library}; int advanced = 1;
            mpv_render_param params[] = {{MPV_RENDER_PARAM_API_TYPE, const_cast<char*>(MPV_RENDER_API_TYPE_OPENGL)},
                {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &init}, {MPV_RENDER_PARAM_ADVANCED_CONTROL, &advanced}, {MPV_RENDER_PARAM_INVALID, nullptr}};
            checked(mpv_render_context_create(&renderer, core, params), "MPV shared render context create");
            mpv_render_context_set_update_callback(renderer, callback, this); render_ready.store(true);
            bool needs_frame = false;
            int64_t last_target_us = 0; // render thread only
            double owed_us = 0; // display time owed to the cap since the last kept frame
            uint64_t cadence_floor = 0;
            while (true) {
                bool resolve_final = false;
                {
                    std::lock_guard<std::mutex> lock(frames_mutex); poll_retirements();
                    if (!core_eof.load() || final_ticket.source_epoch < epoch_floor.load()) final_ticket = {};
                    resolve_final = core_eof.load() && final_ticket.frame_id == 0;
                    if (closing.load() && (abandoned.load() || !outstanding_leases())) break;
                }
                if (render_pending.exchange(false)) needs_frame |= (mpv_render_context_update(renderer) & MPV_RENDER_UPDATE_FRAME) != 0;
                if (pictures || reversing.load()) {
                    {
                        std::lock_guard<std::mutex> lock(frames_mutex);
                        if (pictures != backwards_pictures) {
                            if (pictures) pictures->release();
                            pictures = backwards_pictures;
                            backwards_owed = backwards_repeat = false;
                        }
                    }
                    if (letting_go.load()) { skip_picture(renderer); needs_frame = false; letting_go.store(false); }
                    if (pictures) {
                        if (needs_frame) { skip_picture(renderer); needs_frame = false; }
                        publish_backwards(*pictures, force_redraw.exchange(false));
                        std::unique_lock<std::mutex> lock(wait_mutex);
                        wake.wait_for(lock, std::chrono::milliseconds(2)); continue;
                    }
                }
                const bool texture_redraw = force_texture_redraw.load();
                const bool forced = force_redraw.exchange(false) || texture_redraw;
                needs_frame |= forced;
                bool final_render = false;
                if (resolve_final && !needs_frame) {
                    mpv_render_frame_info info{};
                    checked(mpv_render_context_get_info(renderer, {MPV_RENDER_PARAM_NEXT_FRAME_INFO, &info}), "MPV EOF render queue");
                    // A core EOF does not identify the last FBO. Drain queued
                    // frames first, then resolve the retained current image in
                    // the same private render transaction used for normal frames.
                    final_render = !(info.flags & MPV_RENDER_FRAME_INFO_PRESENT);
                    needs_frame = true;
                }
                const auto packed = dimensions.load();
                if (!needs_frame || !packed) {
                    std::unique_lock<std::mutex> lock(wait_mutex);
                    wake.wait_for(lock, std::chrono::milliseconds(2)); continue;
                }
                if (seek_in_progress.load() || (needs_color_conversion() && !color_conversion_ready.load())) {
                    std::unique_lock<std::mutex> lock(wait_mutex);
                    wake.wait_for(lock, std::chrono::milliseconds(2)); continue;
                }
                const int cap = max_fps.load();
                if (cadence_reset.exchange(false) || cadence_floor != epoch_floor.load()) {
                    last_target_us = 0; owed_us = 0; cadence_floor = epoch_floor.load();
                }
                bool stepping = step_mode.load();
#ifndef NDEBUG
                stepping = stepping || debug_step_active.load();
#endif
                const bool waiting_seek_frame = last_epoch.load() < epoch_floor.load();
                if (cap > 0 && !forced && !final_render && !stepping && !waiting_seek_frame) {
                    mpv_render_frame_info info{};
                    checked(mpv_render_context_get_info(renderer, {MPV_RENDER_PARAM_NEXT_FRAME_INFO, &info}), "MPV cadence frame info");
                    const bool timed = (info.flags & MPV_RENDER_FRAME_INFO_PRESENT) && !(info.flags & MPV_RENDER_FRAME_INFO_REDRAW) &&
                        info.target_time > 0;
                    if (!timed) cadence_untimed.fetch_add(1);
                    if (timed) {
                        // The pinned libmpv reports target_time in nanoseconds although
                        // render.h documents mpv_get_time_us units; detect against the clock.
                        const bool ns = info.target_time > mpv_get_time_us(core) * 100;
                        cadence_target_ns.store(ns);
                        if (ns) info.target_time /= 1000;
                        // Each source interval adds owed display time; a frame is kept once a full
                        // period is owed, so non-integer ratios alternate (30 -> 20 keeps 2 of 3).
                        // The carried remainder stays under half a period: a source just slower
                        // than an integer multiple (59.94 -> 30) never keeps an extra frame.
                        const double period_us = 1e6 / cap;
                        bool keep = last_target_us == 0;
                        if (!keep) {
                            owed_us += std::min(std::max<double>(info.target_time - last_target_us, 0.0), 2 * period_us);
                            keep = owed_us >= period_us - 500;
                        }
                        last_target_us = info.target_time;
                        if (!keep) {
                            needs_frame = false;
                            int skip = 1;
                            mpv_render_param dropped[] = {{MPV_RENDER_PARAM_SKIP_RENDERING, &skip}, {MPV_RENDER_PARAM_INVALID, nullptr}};
                            checked(mpv_render_context_render(renderer, dropped), "MPV cadence skip");
                            mpv_render_context_report_swap(renderer); cadence_skipped.fetch_add(1); continue;
                        }
                        owed_us = std::max(0.0, std::min(owed_us - period_us, period_us / 2 - 1000));
                    }
                }
                ActiveFlag rendering(render_in_progress);
                // Close the race between the first check and announcing the
                // transaction. Ordinary client APIs never run under this flag.
                if (seek_in_progress.load()) continue;
                const int width = static_cast<int>(packed >> 32), height = static_cast<int>(packed & 0xffffffffu);
                const int rotation = source_rotation.load();
                const auto color_size = quest::frame_color_size(width, height, rotation, max_output_width.load());
                int out_width = color_size.width, out_height = color_size.height;
                Slot* target = reserve_render_slot();
                needs_frame = false;
                if (!target) {
                    if (seek_in_progress.load()) { needs_frame = true; continue; }
                    if (final_render || waiting_seek_frame || step_mode.load()) {
                        // MPV may produce only one frame while it is paused for a seek or stepped.
                        needs_frame = true;
                        std::unique_lock<std::mutex> lock(wait_mutex);
                        wake.wait_for(lock, std::chrono::milliseconds(2)); continue;
                    }
                    int skip = 1;
                    mpv_render_param dropped[] = {{MPV_RENDER_PARAM_SKIP_RENDERING, &skip}, {MPV_RENDER_PARAM_INVALID, nullptr}};
                    checked(mpv_render_context_render(renderer, dropped), "MPV bounded slot skip");
                    mpv_render_context_report_swap(renderer); skipped.fetch_add(1); continue;
                }
                // Software MV-HEVC has no AImage to export. Render its complete
                // eye pair at full size, including when Alpha requested direct mode.
                // Rotated decoder images would leave Alpha/depth inputs sideways. Let MPV's existing
                // GPU pass normalize them before staging; zero-rotation sources keep direct export.
                // A decoder image can only be exported once. An explicit portrait effect refresh
                // renders the retained source into a new full-size immutable colour lease instead.
                if (texture_redraw) force_texture_redraw.store(false);
                const bool direct_requested = direct.load() && !quest::exceeds_slots(width, height) &&
                    !(direct_keeps_cap.load() && quest::output_cap_shrinks(width, height, rotation, max_output_width.load()));
                bool direct_render = quest::can_export_decoder_image(direct_requested, texture_redraw, rotation,
                    hardware_decoding.load(), needs_color_conversion());
                // MV-HEVC probe: take every hardware image; once the first one has shown how many views
                // the decoder returns, the slot is the side-by-side (or single) RGBA picture drawn here.
                const bool view_probe = multiview.load() && hardware_decoding.load() && !texture_redraw && rotation == 0;
                const bool own_draw = view_probe && !direct_render; // nobody else wants the decoder image
                if (view_probe) direct_render = true;
                const bool fel_draw = fel.available() && hardware_decoding.load() && rotation == 0 && !view_probe;
                const bool insv_draw = insv != nullptr && !view_probe && !fel_draw;
                if (insv_draw) {
                    // One lens of two as MPV decoded it is no picture to show: without a decoder image nothing is.
                    require(hardware_decoding.load() && rotation == 0, "Insta360 recording needs the hardware decoder");
                    direct_render = true; out_width = insv_width; out_height = insv_width / 2;
                }
                else if (fel_draw) direct_render = true;
                else if (direct_render) { out_width = 16; out_height = 8; } // MPV still selects and times the frame
                if (view_probe && (probe_views == 2 || (probe_views == 1 && own_draw))) {
                    const auto joined_size = quest::frame_color_size(width * probe_views, height, 0, max_output_width.load());
                    out_width = joined_size.width; out_height = joined_size.height;
                }
                bool joined = false;
                bool fel_composited = false;
                if (target->color && (target->out_width != out_width || target->out_height != out_height)) {
                    glDeleteFramebuffers(1, &target->fbo); glDeleteTextures(1, &target->color); target->fbo = target->color = 0;
                }
                if (!target->color) { allocate(*target, out_width, out_height); target->out_width = out_width; target->out_height = out_height; }
                quest_mpv_source_frame ticket{}; ticket.struct_size = sizeof(ticket); ticket.api_version = QUEST_MPV_SOURCE_FRAME_API_VERSION;
                quest_mpv_spatial_metadata spatial{}; spatial.struct_size = sizeof(spatial);
                // MPV must select the image on its clock but its BL-only draw
                // is overwritten by the full-size FEL (or HDR fallback) pass.
                // Use the same small viewport as the direct decoder export.
                mpv_opengl_fbo fbo{static_cast<int>(target->fbo), fel_draw || insv_draw ? 16 : out_width,
                                   fel_draw || insv_draw ? 8 : out_height, GL_RGBA8}; int flip = 0;
                quest_mpv_export exported{}; exported.struct_size = sizeof(exported);
                mpv_render_param frame[] = {{MPV_RENDER_PARAM_OPENGL_FBO, &fbo}, {MPV_RENDER_PARAM_FLIP_Y, &flip},
                    {MPV_RENDER_PARAM_QUEST_SOURCE_FRAME, &ticket},
                    {MPV_RENDER_PARAM_QUEST_SPATIAL_METADATA, &spatial},
                    {direct_render ? MPV_RENDER_PARAM_QUEST_EXPORT : MPV_RENDER_PARAM_INVALID, &exported},
                    {MPV_RENDER_PARAM_INVALID, nullptr}};
                const int64_t render_start_us = startup_us();
                const int render_result = mpv_render_context_render(renderer, frame);
                const int64_t render_us = startup_us() - render_start_us;
                // Includes the wait for the frame's target time (at most one source frame). Longer calls
                // stall in decoder image mapping or GL submission, which caps the unique frames per second.
                producer_render_us.fetch_add(static_cast<uint64_t>(std::max<int64_t>(0, render_us)));
                if (render_us > 33000) producer_slow_renders.fetch_add(1);
                mpv_render_context_report_swap(renderer);
                if (ticket.flags & QUEST_MPV_DOVI_PROFILE5) {
                    dolby_profile5.store(true);
                    if (!color_conversion_ready.load() || (direct_render && !exported.exported)) {
                        // The same-frame flag also covers streams without a
                        // container profile. Retain no tiny/unconverted output;
                        // redraw the selected frame at full size on the next pass.
                        std::lock_guard<std::mutex> lock(frames_mutex);
                        target->phase = Phase::free;
                        force_redraw.store(true); wake.notify_one();
                        continue;
                    }
                    if (render_result >= 0) dolby_frames.fetch_add(1);
                }
                if (fel_draw && exported.exported && exported.image && exported.hardware_buffer) {
                    auto* image = reinterpret_cast<AImage*>(static_cast<uintptr_t>(exported.image));
                    auto* bl = reinterpret_cast<AHardwareBuffer*>(static_cast<uintptr_t>(exported.hardware_buffer));
                    int64_t ns = 0;
                    const int64_t pts = AImage_getTimestamp(image, &ns) == AMEDIA_OK ? ns/1000 : ticket.media_pts_us;
                    quest::FelMetadata metadata{};
                    AHardwareBuffer* el = nullptr;
                    const bool paired = fel.match(pts, &el, &metadata);
                    if (paired) {
                        joined = fel_gpu.draw(bl, el, metadata, width, height, target->fbo, out_width, out_height);
                        if (!joined) fel.abandon();
                    }
                    if (joined) {
                        fel_composited = true;
                        if ((fel.frames.fetch_add(1) % 240) == 0)
                            __android_log_print(ANDROID_LOG_INFO,"QuestMpvSource",
                                "P7 FEL composed %llu base=%llu pts=%lld ticket=%lld %dx%d",
                                (unsigned long long)fel.frames.load(),(unsigned long long)fel.missed.load(),
                                (long long)pts,(long long)ticket.media_pts_us,out_width,out_height);
                    } else {
                        if (fel.missed.fetch_add(1) % 120 == 0)
                            __android_log_print(ANDROID_LOG_WARN,"QuestMpvSource",
                                "P7 FEL no pair pts=%lld ticket=%lld",(long long)pts,(long long)ticket.media_pts_us);
                        // The raw decoder surface is PQ. Never publish it as the
                        // SDR output. Use the same base conversion for this gap.
                        const char* why = "";
                        joined = probe_view_draw.draw(bl,1,width,height,target->fbo,out_width,out_height,false,&why,
                                                      &quest::fel_base_curve());
                        if (!joined) fel.abandon();
                    }
                    AImage_delete(image);
                    exported.exported = 0;
                }
                if (insv_draw && exported.exported && exported.image && exported.hardware_buffer) {
                    auto* image = reinterpret_cast<AImage*>(static_cast<uintptr_t>(exported.image));
                    int64_t ns = 0;
                    const int64_t pts = AImage_getTimestamp(image, &ns) == AMEDIA_OK ? ns / 1000 : ticket.media_pts_us;
                    joined = insv->draw(reinterpret_cast<AHardwareBuffer*>(static_cast<uintptr_t>(exported.hardware_buffer)), pts,
                                        width, height, target->fbo, out_width, out_height, false);
                    AImage_delete(image);
                    exported.exported = 0;
                    require(joined || closing.load(), "Insta360 panorama could not be drawn");
                }
                if (view_probe && exported.exported && exported.image && exported.hardware_buffer) {
                    AImage* image = reinterpret_cast<AImage*>(static_cast<uintptr_t>(exported.image));
                    AHardwareBuffer* buffer = reinterpret_cast<AHardwareBuffer*>(static_cast<uintptr_t>(exported.hardware_buffer));
                    const int views = quest::mvhevc_view_count(buffer);
                    if (probe_views != views) {
                        probe_views = views;
                        __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "MV-HEVC probe: decoder image carries %d view(s)", views);
                    }
                    if (views == 2 || own_draw) {
                        const auto size = quest::frame_color_size(width * views, height, 0, max_output_width.load());
                        if (target->out_width != size.width || target->out_height != size.height) {
                            glDeleteFramebuffers(1, &target->fbo); glDeleteTextures(1, &target->color); target->fbo = target->color = 0;
                            allocate(*target, size.width, size.height); target->out_width = size.width; target->out_height = size.height;
                        }
                        const char* reason = "";
                        const int64_t draw_start_us = startup_us();
                        // Profile 20 on the MV-HEVC decoder: the views are IPT-PQ, converted in this draw.
                        quest::MvhevcDovi dovi;
                        const bool convert = dolby_views.load() && quest::mvhevc_dovi(ticket.media_pts_us, &dovi);
                        if (dolby_views.load() && !convert && !dolby_views_missing) {
                            dolby_views_missing = true;
                            __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "MV-HEVC views: no Dolby Vision metadata for this frame");
                        }
                        joined = probe_view_draw.draw(buffer, views, width, height, target->fbo, size.width, size.height, false, &reason,
                                                      convert ? &dovi : nullptr);
                        probe_draw_us += startup_us() - draw_start_us;
                        if (++probe_draws % 240 == 0) {
                            __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "MV-HEVC probe: %dx%d pair draw %.2f ms average",
                                size.width, size.height, probe_draw_us / 240000.0);
                            probe_draw_us = 0;
                        }
                        AImage_delete(image);
                        require(joined, reason);
                        exported.exported = 0;
                        if (views == 2) { ticket.flags |= QUEST_MPV_SPATIAL_VIDEO; probe_joined_frames.fetch_add(1); }
                    }
                }
                if (exported.exported && exported.image && exported.hardware_buffer) {
                    std::lock_guard<std::mutex> lock(frames_mutex);
                    target->image = reinterpret_cast<AImage*>(static_cast<uintptr_t>(exported.image));
                    target->buffer = reinterpret_cast<AHardwareBuffer*>(static_cast<uintptr_t>(exported.hardware_buffer));
                    AHardwareBuffer_Desc desc{};
                    AHardwareBuffer_describe(target->buffer, &desc);
                    target->buffer_width = static_cast<int>(desc.width); target->buffer_height = static_cast<int>(desc.height);
                }
                if (render_result < 0 && (ticket.flags & QUEST_MPV_HAS_IMAGE) && ticket.source_epoch > 0) {
                    const auto floor = epoch_floor.load();
                    const bool stale = ticket.source_epoch < floor;
                    const bool retryable = render_result == MPV_ERROR_GENERIC && floor > last_epoch.load() &&
                        floor == seek_retry_floor.load() && hardware_decoding.load();
                    if (retryable) seek_render_failure_floor.store(floor);
                    // MPV moved from a failed MediaCodec to the next decoder (Neo3 stalled
                    // under a full GPU, software took over). The old decoder's queued images render
                    // as "buffer released". Wait briefly for the event thread to read MPV's log
                    // line, then retire them like flushed seek images; a bounded number, so a
                    // decoder that keeps failing still surfaces as the error it is.
                    // The same loss without a new decoder: an audio timestamp jump makes MPV start decoding
                    // afresh in place (PICO 4 Ultra: reopening there met the next jump and the
                    // film ended as a video output failure). The bound counts from each such reset.
                    bool abandoned = false, reset = false;
                    if (!stale && !retryable) {
                        const auto within = [this](int64_t at) { return at >= 0 && startup_us() - at < 3000000; };
                        for (int wait = 0; wait <= 20 && !abandoned && !reset; ++wait) {
                            abandoned = abandoned_images_dropped.load() < 16 && within(decoder_abandoned_us.load());
                            reset = reset_images_dropped.load() < 16 && within(playback_reset_us.load());
                            if (!abandoned && !reset && wait < 20) std::this_thread::sleep_for(std::chrono::milliseconds(5));
                        }
                        if (abandoned && abandoned_images_dropped.fetch_add(1) == 0)
                            __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource",
                                "Retiring images of the abandoned MediaCodec decoder");
                        else if (reset && !abandoned && reset_images_dropped.fetch_add(1) == 0)
                            __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource",
                                "Retiring images queued before an audio timestamp reset");
                    }
                    if (stale || retryable || abandoned || reset) {
                        // A flushed or already consumed MediaCodec buffer has no pixels for this
                        // ticket. Retire it without presenting and wait for a new decoder image.
                        std::lock_guard<std::mutex> lock(frames_mutex);
                        target->phase = Phase::free; drop_image(*target);
                        if (stale) stale_seek_frames_discarded.fetch_add(1);
                        continue;
                    }
                }
                checked(render_result, "MPV immutable color render"); rendered.fetch_add(1);
                if (dolby_profile5.load() && (ticket.flags & QUEST_MPV_HAS_IMAGE) &&
                    !(ticket.flags & QUEST_MPV_DOVI_PROFILE5)) {
                    // MPV's last "Thru3D Dolby frame" line names the link this frame lost.
                    __android_log_print(ANDROID_LOG_ERROR, "QuestMpvSource",
                        "Profile 5 frame %llu at %lld us lacks conversion metadata; hwdec=%s rpu_decoders=%d",
                        static_cast<unsigned long long>(ticket.frame_id), static_cast<long long>(ticket.media_pts_us),
                        property(core, "hwdec-current").c_str(), dolby_rpu_decoders.load());
                }
                require(!dolby_profile5.load() || !(ticket.flags & QUEST_MPV_HAS_IMAGE) ||
                        (ticket.flags & QUEST_MPV_DOVI_PROFILE5),
                        "Dolby Vision Profile 5 frame is missing conversion metadata");
                if (ticket.flags & QUEST_MPV_PTS_VALID) ticket.media_pts_us = quest::shown_pts_us(ticket.media_pts_us);
                const uint64_t required = QUEST_MPV_HAS_IMAGE | QUEST_MPV_PTS_VALID | QUEST_MPV_RENDER_VALID;
                const bool valid = (ticket.flags & required) == required && ticket.source_epoch > 0 &&
                    ticket.frame_id > 0 && ticket.media_pts_us >= 0 && ticket.media_pts_us <= std::numeric_limits<int64_t>::max()/1000;
                std::lock_guard<std::mutex> lock(frames_mutex);
                if (!valid && !closing.load()) {
                    invalid_flags.store(ticket.flags); invalid_frame_id.store(ticket.frame_id); invalid_pts_us.store(ticket.media_pts_us);
                }
                if (!valid || closing.load()) { invalid_frames.fetch_add(!valid); target->phase = Phase::free; drop_image(*target); continue; }
                // The EOF redraw names the last source frame. In direct mode it has no image of its own and
                // is skipped below, so record it first: otherwise EOF never resolves and looping stalls.
                if (final_render && direct_render && !joined && !target->image && core_eof.load() && ticket.source_epoch >= epoch_floor.load())
                    final_ticket = ticket;
                // A redraw of a frame already exported has no image of its own: nothing new to publish.
                if (direct_render && !joined && !target->image) { target->phase = Phase::free; continue; }
                const bool default_crop = ticket.crop_x0 == 0 && ticket.crop_y0 == 0 && ticket.crop_x1 == 0 && ticket.crop_y1 == 0;
                const bool full_crop = ticket.crop_x0 == 0 && ticket.crop_y0 == 0 && ticket.crop_x1 == width && ticket.crop_y1 == height;
                require(ticket.width == width && ticket.height == height && quest::frame_rotation(ticket.rotation_degrees) == rotation && (default_crop || full_crop),
                        quest::kSourceFrameFormatChanged);
                if (insv_draw && joined) {
                    ticket.width = insv->panorama_width(); ticket.height = ticket.width / 2;
                    if (!default_crop) { ticket.crop_x1 = ticket.width; ticket.crop_y1 = ticket.height; }
                } else if (joined && probe_views == 2) {
                    // The published picture is the full-width pair, as the software pair decoder's is.
                    ticket.width = width * 2;
                    if (!default_crop) ticket.crop_x1 = width * 2;
                }
                auto observed_epoch = last_epoch.load();
                while (observed_epoch < ticket.source_epoch &&
                       !last_epoch.compare_exchange_weak(observed_epoch, ticket.source_epoch)) {}
                if (final_render && core_eof.load() && ticket.source_epoch >= epoch_floor.load()) {
                    glFlush(); final_ticket = ticket;
                }
                // A redraw may overwrite an unclaimed ready slot. Its valid
                // current image must remain available until acquired, including
                // keep-open EOF. Only suppress an image already consumed.
                if ((!forced && ticket.frame_id == last_acquired_id && ticket.source_epoch == last_acquired_epoch) ||
                    ticket.source_epoch < epoch_floor.load()) { target->phase = Phase::free; drop_image(*target); continue; }
                require(token_sequence < static_cast<uint64_t>(std::numeric_limits<int64_t>::max()), "MPV source lease counter exhausted");
                target->fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
                require(target->fence != nullptr && glGetError() == GL_NO_ERROR, "MPV producer completion fence failed");
                glFlush(); target->ticket = ticket; target->spatial = spatial;
                target->fel_composited = fel_composited;
                target->token = ++token_sequence; target->allow_repeat = forced;
                target->phase = Phase::ready; published.fetch_add(1);
                int64_t unset = -1; first_published_us.compare_exchange_strong(unset, startup_us());
            }
        } catch (const std::exception& failure) {
            { std::lock_guard<std::mutex> lock(frames_mutex); render_error = failure.what(); }
            render_failed.store(true); wake.notify_all();
        }
        render_stage.store("render_free");
        if (renderer) { mpv_render_context_set_update_callback(renderer, nullptr, nullptr); mpv_render_context_free(renderer); }
        // No more frames can be claimed. A normal close can interrupt a producer fence wait:
        // return these queued decoder images only after the same fences signal.
        if (context != EGL_NO_CONTEXT && eglGetCurrentContext() == context) {
            fel_gpu.release();
            if (pictures) pictures->release();
            if (insv) insv->release_gl();
            probe_view_draw.release();
            render_stage.store("consumer_wait");
            {
                std::lock_guard<std::mutex> lock(frames_mutex);
                quest::retire_superseded_decoder_images(slots, token_sequence + 1);
            }
            while (!abandoned.load()) {
                bool held = false;
                try { std::lock_guard<std::mutex> lock(frames_mutex); poll_retirements(); held = outstanding_leases(); }
                catch (...) { render_failed.store(true); break; }
                if (!held) break;
                std::this_thread::sleep_for(std::chrono::milliseconds(2));
            }
            { std::lock_guard<std::mutex> lock(frames_mutex);
                for (auto& slot : slots) {
                    if (slot.fence) glDeleteSync(slot.fence);
                    slot.fence = nullptr; glDeleteFramebuffers(1, &slot.fbo); glDeleteTextures(1, &slot.color);
                    slot.fbo = slot.color = 0; slot.phase = Phase::free; drop_image(slot);
                }
            }
            if (glGetError() != GL_NO_ERROR) render_failed.store(true);
            if (!eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT)) render_failed.store(true);
        }
        render_stage.store("egl_release");
        if (surface != EGL_NO_SURFACE && !eglDestroySurface(display, surface)) render_failed.store(true);
        if (context != EGL_NO_CONTEXT && !eglDestroyContext(display, context)) render_failed.store(true);
        if (library) dlclose(library);
        // The EGL display belongs to Godot: never eglTerminate it here.
        render_stage.store("exited");
    }
    std::string acquire_layer() {
        std::lock_guard<std::mutex> lock(frames_mutex);
        const auto packed = dimensions.load();
        // The decoder surface keeps the coded orientation: the frame reports the displayed size and
        // surface_rotation_degrees, and Godot turns the layer (flat screens) or reopens on the GPU path.
        if (closing.load() || layer_token <= last_acquired_token || !packed || last_epoch.load() < epoch_floor.load()) return "";
        last_acquired_token = layer_token; acquired.fetch_add(1);
        double par; std::string stereo;
        { std::lock_guard<std::mutex> status_lock(status_mutex); par = pixel_aspect; stereo = stereo_mode; }
        const int rotation = source_rotation.load();
        int width = static_cast<int>(packed >> 32), height = static_cast<int>(packed & 0xffffffffu);
        if (rotation == 90 || rotation == 270) { std::swap(width, height); if (par > 0) par = 1.0 / par; }
        return "{\"producer_token\":" + std::to_string(layer_token) + ",\"color_texture_id\":0" +
            ",\"frame_id\":" + std::to_string(layer_frame) + ",\"pts_us\":" + std::to_string(layer_pts_us) +
            ",\"source_epoch\":" + std::to_string(last_epoch.load()) + ",\"render_sequence\":0,\"source_flags\":0" +
            ",\"spatial_video\":false,\"multiview\":" + (multiview.load() ? "true" : "false") +
            ",\"width\":" + std::to_string(width) + ",\"height\":" + std::to_string(height) +
            ",\"source_width\":" + std::to_string(width) + ",\"source_height\":" + std::to_string(height) +
            ",\"pixel_aspect\":" + std::to_string(par) + ",\"stereo_mode\":" + quote(stereo) +
            ",\"rotation_degrees\":0,\"surface_rotation_degrees\":" + std::to_string(rotation) +
            ",\"color_target\":\"layer\",\"color_format\":\"surface\"" +
            ",\"owner_context_shared\":true,\"producer_fence_ready\":true,\"source_ticket_valid\":true" +
            ",\"immutable_color_frame\":false,\"coords\":\"compositor layer surface\"}";
    }
    std::string acquire_frame() {
        if (layer()) return acquire_layer();
        owner(); if (closing.load() || render_failed.load()) return "";
        std::lock_guard<std::mutex> lock(frames_mutex);
        if (closing.load() || render_failed.load()) return "";
        Slot* newest = nullptr;
        for (auto& slot : slots) if (slot.phase == Phase::ready && slot.token > last_acquired_token &&
                                    slot.ticket.source_epoch >= epoch_floor.load() &&
                                    (slot.allow_repeat || slot.ticket.frame_id != last_acquired_id || slot.ticket.source_epoch != last_acquired_epoch)) {
            if ((!newest || slot.token > newest->token) && ((acquire_wait && in_acquire_jni) || slot_fence_complete(slot))) newest = &slot;
        }
        if (!newest) return "";
        // A delayed eye-buffer draw can leave two completed FEL pictures.
        // Present both in sequence with the existing bounded backlog.
        if (ordered.load() || fel.available()) {
            // The oldest of the last ORDERED_BACKLOG frames up to that newest one.
            int ahead = 0;
            for (auto& slot : slots) ahead += slot.phase == Phase::ready && slot.token > last_acquired_token && slot.token < newest->token &&
                slot.ticket.source_epoch == newest->ticket.source_epoch && slot.ticket.frame_id != newest->ticket.frame_id;
            if (ahead >= ORDERED_BACKLOG) ordered_dropped.fetch_add(ahead - (ORDERED_BACKLOG - 1));
            Slot* chosen = newest; int kept = 0;
            // Tokens descend from the newest: step back to the frames that stay.
            for (int step = 1; step < ORDERED_BACKLOG; ++step) {
                Slot* before = nullptr;
                for (auto& slot : slots) if (slot.phase == Phase::ready && slot.token > last_acquired_token && slot.token < chosen->token &&
                    slot.ticket.source_epoch == newest->ticket.source_epoch && slot.ticket.frame_id != newest->ticket.frame_id &&
                    (slot.ticket.frame_id != last_acquired_id || slot.ticket.source_epoch != last_acquired_epoch) &&
                    slot_fence_complete(slot) && (!before || slot.token > before->token)) before = &slot;
                if (!before) break;
                chosen = before; ++kept;
            }
            if (kept) ordered_late.fetch_add(1);
            newest = chosen;
        }
        if (acquire_wait && in_acquire_jni && !slot_fence_complete(*newest)) {
            // Phase::ready is published under frames_mutex only after the producer flushes
            // this fence. Wait in the owner context before sampling the selected frame.
            glWaitSync(newest->fence, 0, GL_TIMEOUT_IGNORED);
            require(glGetError() == GL_NO_ERROR, "MPV GPU wait for flushed producer fence failed");
            ready_server_waits.fetch_add(1, std::memory_order_relaxed);
        }
        glDeleteSync(newest->fence); newest->fence = nullptr;
        require(glIsTexture(newest->color), "MPV shared texture is invisible in Godot context");
        newest->phase = Phase::acquired; last_acquired_token = newest->token; acquired.fetch_add(1);
        const auto superseded = quest::retire_superseded_decoder_images(slots, last_acquired_token);
        if (superseded) superseded_decoder_images.fetch_add(superseded);
#ifndef NDEBUG
        if ((last_acquired_id != newest->ticket.frame_id || last_acquired_epoch != newest->ticket.source_epoch) &&
            debug_step_active.exchange(false)) debug_step_images.fetch_add(1);
#endif
        last_acquired_id = newest->ticket.frame_id; last_acquired_epoch = newest->ticket.source_epoch;
        const auto& t = newest->ticket;
        const auto& spatial = newest->spatial;
        std::string spatial_json = "{}";
        if (t.flags & QUEST_MPV_SPATIAL_VIDEO) {
            spatial_json = "{";
            const auto field = [&](const char* key, double value) {
                if (spatial_json.size() > 1) spatial_json += ",";
                spatial_json += quote(key) + ":" + std::to_string(value);
            };
            if (spatial.flags & QUEST_MPV_SPATIAL_BASELINE) field("baseline_meters", spatial.baseline_meters);
            if (spatial.flags & QUEST_MPV_SPATIAL_FOV) field("horizontal_fov_degrees", spatial.horizontal_fov_degrees);
            if (spatial.flags & QUEST_MPV_SPATIAL_DISPARITY) field("horizontal_disparity", spatial.horizontal_disparity);
            spatial_json += "}";
        }
        double par; std::string stereo;
        { std::lock_guard<std::mutex> lock(status_mutex); par = pixel_aspect; stereo = stereo_mode; }
        return "{\"producer_token\":" + std::to_string(newest->token) + ",\"color_texture_id\":" + std::to_string(newest->color) +
            ",\"frame_id\":" + std::to_string(t.frame_id) + ",\"pts_us\":" + std::to_string(t.media_pts_us) +
            ",\"source_epoch\":" + std::to_string(t.source_epoch) + ",\"render_sequence\":" + std::to_string(t.render_sequence) +
            ",\"source_flags\":" + std::to_string(t.flags) +
            (fel.active ? (newest->fel_composited ? ",\"fel_composited\":true" : ",\"fel_composited\":false") : "") +
            ",\"spatial_video\":" + std::string(t.flags & QUEST_MPV_SPATIAL_VIDEO ? "true" : "false") +
            ",\"spatial_metadata\":" + spatial_json +
            ",\"multiview\":" + (multiview.load() && hardware_decoding.load() ? "true" : "false") +
            ",\"width\":" + std::to_string(newest->image ? t.width : newest->out_width) +
            ",\"height\":" + std::to_string(newest->image ? t.height : newest->out_height) +
            ",\"source_width\":" + std::to_string(t.width) + ",\"source_height\":" + std::to_string(t.height) +
            ",\"pixel_aspect\":" + std::to_string(quest::frame_pixel_aspect(par, quest::frame_rotation(t.rotation_degrees))) +
            ",\"stereo_mode\":" + quote(quest::frame_stereo_mode(stereo, quest::frame_rotation(t.rotation_degrees))) +
            ",\"source_crop\":[" + std::to_string(t.crop_x0) + "," + std::to_string(t.crop_y0) + "," + std::to_string(t.crop_x1) + "," + std::to_string(t.crop_y1) +
            "],\"rotation_degrees\":0,\"source_rotation_degrees\":" + std::to_string(quest::frame_rotation(t.rotation_degrees)) +
            ",\"color_target\":\"" + std::string(newest->image ? "AHardwareBuffer" : "GL_TEXTURE_2D") +
            "\",\"color_format\":\"" + std::string(newest->image ? "decoder" : "GL_RGBA8") + "\"" +
            // Signed: tagged ARM64 pointers (top byte 0xb4) overflow a JSON reader's Long otherwise.
            (newest->image ? ",\"hardware_buffer\":" + std::to_string(static_cast<int64_t>(reinterpret_cast<uintptr_t>(newest->buffer))) +
                ",\"buffer_width\":" + std::to_string(newest->buffer_width) + ",\"buffer_height\":" + std::to_string(newest->buffer_height) : std::string()) +
            ",\"owner_context_shared\":true,\"producer_fence_ready\":true," +
            "\"source_ticket_valid\":true,\"immutable_color_frame\":true,\"coords\":\"top-left; MPV FLIP_Y=0\"}";
    }
    bool release_frame(uint64_t token) {
        if (layer()) { released.fetch_add(1); return token > 0; } // nothing is held: the surface keeps its frame
        owner(); std::lock_guard<std::mutex> lock(frames_mutex);
        for (auto& slot : slots) if (slot.token == token && slot.phase == Phase::acquired) {
            // Called after the last consumer command, including a copy or engine draw.
            slot.fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
            require(slot.fence != nullptr, "MPV consumer release fence unavailable");
            glFlush(); slot.phase = Phase::retiring; released.fetch_add(1); wake.notify_one(); return true;
        }
        return false;
    }
    void frame_code(uint64_t token, unsigned char* output) {
        owner(); std::lock_guard<std::mutex> lock(frames_mutex);
        const Slot* selected = nullptr;
        for (auto& slot : slots) if (slot.token == token && slot.phase == Phase::acquired) selected = &slot;
        require(selected && selected->ticket.width == 1280 && selected->ticket.height == 640,
                "Code samples require a held 1280x640 identity fixture");
        GLint read_fbo = 0, pack = 0, alignment = 0, row_length = 0, skip_rows = 0, skip_pixels = 0;
        glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &read_fbo); glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING, &pack);
        glGetIntegerv(GL_PACK_ALIGNMENT, &alignment); glGetIntegerv(GL_PACK_ROW_LENGTH, &row_length);
        glGetIntegerv(GL_PACK_SKIP_ROWS, &skip_rows); glGetIntegerv(GL_PACK_SKIP_PIXELS, &skip_pixels);
        GLuint fbo = 0; glGenFramebuffers(1, &fbo); glBindFramebuffer(GL_READ_FRAMEBUFFER, fbo);
        glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, selected->color, 0);
        glBindBuffer(GL_PIXEL_PACK_BUFFER, 0); glPixelStorei(GL_PACK_ALIGNMENT, 1); glPixelStorei(GL_PACK_ROW_LENGTH, 0);
        glPixelStorei(GL_PACK_SKIP_ROWS, 0); glPixelStorei(GL_PACK_SKIP_PIXELS, 0);
        const bool complete = glCheckFramebufferStatus(GL_READ_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
        if (complete) {
            // One diagnostic scanline avoids 24 separate mobile tile resolves.
            // Only the same 24 centers are returned; no full-frame CPU copy.
            std::array<unsigned char, 1280*4> row{};
            glReadPixels(0, 96, 1280, 1, GL_RGBA, GL_UNSIGNED_BYTE, row.data());
            for (int eye = 0; eye < 2; ++eye) for (int bit = 0; bit < 12; ++bit)
                for (int channel = 0; channel < 4; ++channel)
                    output[(eye*12+bit)*4+channel] = row[(eye*640+36+bit*50)*4+channel];
        }
        const auto status = glGetError();
        glBindFramebuffer(GL_READ_FRAMEBUFFER, read_fbo); glDeleteFramebuffers(1, &fbo);
        glBindBuffer(GL_PIXEL_PACK_BUFFER, pack); glPixelStorei(GL_PACK_ALIGNMENT, alignment);
        glPixelStorei(GL_PACK_ROW_LENGTH, row_length); glPixelStorei(GL_PACK_SKIP_ROWS, skip_rows); glPixelStorei(GL_PACK_SKIP_PIXELS, skip_pixels);
        require(complete && status == GL_NO_ERROR, "Shared source calibration readback failed");
    }
    std::string narration_status() {
        // The audio producer must not wait for renderer/GPU slot retirement.
        // Only the cached playback snapshot and atomic transport fences matter.
        narration_poll_ns.store(std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count());
        std::string snapshot, queue, secondary_queue;
        { std::lock_guard<std::mutex> lock(status_mutex); snapshot = details; queue = narration_queue; secondary_queue = secondary_narration_queue; }
        return "{\"details\":" + snapshot + ",\"subtitle_queue\":" + queue + ",\"secondary_subtitle_queue\":" + secondary_queue + ",\"last_source_epoch\":" + std::to_string(last_epoch.load()) +
            ",\"epoch_floor\":" + std::to_string(epoch_floor.load()) + ",\"seeks_started\":" + std::to_string(seeks_started.load()) +
            ",\"seeks_completed\":" + std::to_string(seeks_completed.load()) + "}";
    }
    std::string close_wait() {
        const int64_t requested = close_requested_us.load();
        // Still in the control loop: the loop has not yet seen the close (a blocking MPV call).
        const std::string stage = closing.load() && std::string(close_stage.load()) == "open" ? "control_loop" : close_stage.load();
        return "{\"stage\":" + quote(stage) + ",\"render_stage\":" + quote(layer() ? "none" : render_stage.load()) +
            ",\"closing_ms\":" + std::to_string(requested < 0 ? -1 : (startup_us() - requested) / 1000) +
            ",\"layer\":" + (layer() ? "true" : "false") + ",\"hardware\":" + (hardware ? "true" : "false") +
            ",\"layer_software_fallback\":" + (software_fallback.load() ? "true" : "false") +
            log_modules.json_fields(startup_us()) + control_call.json_fields(startup_us()) +
            core_log.json_fields(startup_us(), "core_") + "}";
    }
    std::string status() {
        std::string snapshot, refused_copy, state_copy, error_copy, reason_copy, stage_copy, render_error_copy, final_copy = "null";
        int held = 0, retiring = 0, code_copy = 0, http_status_copy = 0;
        // Read the flag before render_error: the render thread writes them in the other order.
        const bool render_failed_copy = render_failed.load();
        { std::lock_guard<std::mutex> lock(status_mutex); snapshot = details; refused_copy = refused_video; state_copy = state; error_copy = error;
            code_copy = mpv_failure_code; reason_copy = failure_reason; stage_copy = failure_stage; http_status_copy = failure_http_status; }
        { std::lock_guard<std::mutex> lock(frames_mutex); render_error_copy = render_error;
            if (core_eof.load() && final_ticket.frame_id > 0 && final_ticket.source_epoch >= epoch_floor.load())
                final_copy = "{\"source_epoch\":" + std::to_string(final_ticket.source_epoch) +
                    ",\"frame_id\":" + std::to_string(final_ticket.frame_id) + ",\"pts_us\":" + std::to_string(final_ticket.media_pts_us) +
                    ",\"render_sequence\":" + std::to_string(final_ticket.render_sequence) + "}";
            for (auto& slot : slots) { held += slot.phase == Phase::acquired; retiring += slot.phase == Phase::retiring; }
        }
        { const auto classified = quest::published_failure(reason_copy, stage_copy, render_failed_copy, render_error_copy);
            reason_copy = classified.reason; stage_copy = classified.stage; }
        return "{\"backend\":\"Android_libmpv\",\"state\":" + quote(state_copy) + ",\"error\":" + quote(error_copy) +
            ",\"mpv_code\":" + std::to_string(code_copy) + ",\"failure_reason\":" + quote(reason_copy) + ",\"failure_stage\":" + quote(stage_copy) +
            ",\"http_status\":" + std::to_string(http_status_copy) +
            ",\"decode_errors\":" + quest::LogModuleTrail::decode_errors_json(log_modules, core_log) +
            ",\"render_error\":" + quote(render_error_copy) + ",\"done\":" + (done.load() ? "true" : "false") +
            ",\"close_wait\":" + close_wait() +
            ",\"render_failed\":" + (render_failed_copy ? "true" : "false") + ",\"closing\":" + (closing.load() ? "true" : "false") +
            ",\"rendered\":" + std::to_string(rendered.load()) + ",\"published\":" + std::to_string(published.load()) +
            ",\"ordered\":" + (ordered.load() || fel.available() ? "true" : "false") + ",\"ordered_late\":" + std::to_string(ordered_late.load()) +
            ",\"ordered_dropped\":" + std::to_string(ordered_dropped.load()) +
            ",\"skipped\":" + std::to_string(skipped.load()) + ",\"acquired\":" + std::to_string(acquired.load()) +
            ",\"released\":" + std::to_string(released.load()) + ",\"held_slots\":" + std::to_string(held) +
            ",\"ready_server_waits\":" + std::to_string(ready_server_waits.load(std::memory_order_relaxed)) +
            ",\"superseded_decoder_images\":" + std::to_string(superseded_decoder_images.load()) +
            ",\"decoder_recycle_waits\":" + std::to_string(decoder_recycle_waits.load()) +
            ",\"producer_render_us\":" + std::to_string(producer_render_us.load()) +
            ",\"producer_slow_renders\":" + std::to_string(producer_slow_renders.load()) +
            ",\"last_source_epoch\":" + std::to_string(last_epoch.load()) + ",\"epoch_floor\":" + std::to_string(epoch_floor.load()) +
            ",\"seeks_started\":" + std::to_string(seeks_started.load()) + ",\"seeks_completed\":" + std::to_string(seeks_completed.load()) +
            ",\"seek_mode\":" + quote(last_seek_exact.load() ? "exact" : "speed") +
            ",\"forward_keyframe_seeks\":" + std::to_string(forward_keyframe_seeks.load()) +
            ",\"frame_steps\":" + std::to_string(frame_steps.load()) +
            ",\"startup_native\":{\"scope\":\"elapsed_us_since_source_creation\",\"initialized_us\":" + std::to_string(initialized_us.load()) +
            ",\"renderer_ready_us\":" + std::to_string(renderer_ready_us.load()) + ",\"load_submitted_us\":" + std::to_string(load_submitted_us.load()) +
            ",\"file_loaded_us\":" + std::to_string(file_loaded_us.load()) + ",\"first_published_us\":" + std::to_string(first_published_us.load()) + "}" +
            ",\"invalid_frames\":" + std::to_string(invalid_frames.load()) +
            ",\"invalid_last\":{\"flags\":" + std::to_string(invalid_flags.load()) + ",\"frame_id\":" +
            std::to_string(invalid_frame_id.load()) + ",\"pts_us\":" + std::to_string(invalid_pts_us.load()) + "}" +
            ",\"stale_seek_frames_discarded\":" + std::to_string(stale_seek_frames_discarded.load()) +
            ",\"seek_render_failure_floor\":" + std::to_string(seek_render_failure_floor.load()) +
            ",\"seek_render_retries\":" + std::to_string(seek_render_retries.load()) +
            ",\"audio_commands_applied\":" + std::to_string(audio_commands_applied.load()) +
            ",\"frame_cap_fps\":" + std::to_string(max_fps.load()) +
            ",\"max_output_width\":" + std::to_string(max_output_width.load()) +
            ",\"source_rotation_degrees\":" + std::to_string(source_rotation.load()) +
            ",\"cadence_skipped\":" + std::to_string(cadence_skipped.load()) +
            ",\"cadence_untimed\":" + std::to_string(cadence_untimed.load()) +
            ",\"cadence_target_ns\":" + (cadence_target_ns.load() ? "true" : "false") +
#ifndef NDEBUG
            ",\"debug_steps_applied\":" + std::to_string(debug_steps_applied.load()) +
            ",\"debug_step_images\":" + std::to_string(debug_step_images.load()) +
#endif
            ",\"eof_source_resolved\":" + (final_copy == "null" ? "false" : "true") + ",\"eof_source_ticket\":" + final_copy +
            ",\"retiring_slots\":" + std::to_string(retiring) +
            // Layer mode shows the decoder output as is: Profile 5 needs MPV's HDR conversion and a
            // software decoder has no surface output. Rotation also needs the RGBA normalization
            // shared by the displayed color, Alpha and depth, so the owner reopens those there.
            ",\"layer\":" + (layer() ? "true" : "false") +
            ",\"software_layer\":" + (software_layer ? "true" : "false") +
            ",\"frame_sequential\":" + (fs3d.empty() ? "false" : "true") +
            ",\"network_interleave_compat\":" + (network_interleave_compat ? "true" : "false") +
            ",\"network_interleave_suspect\":" + (interleave_suspect.load() ? "true" : "false") +
            ",\"server_busy\":" + (server_busy.load() ? "true" : "false") +
            ",\"network_cache_mib\":" + std::to_string(network_cache_mib) +
            ",\"layer_software_fallback\":" + (software_fallback.load() ? "true" : "false") +
            ",\"layer_surface_width\":" + std::to_string(layer_width) +
            ",\"layer_surface_height\":" + std::to_string(layer_height) +
            ",\"layer_compatible\":" + (!layer() || ((software_layer || hardware_decoding.load() || dimensions.load() == 0) && !dolby_profile5.load() && !dolby_views.load() && !fel_reopen.load() && !software_fallback.load()) ? "true" : "false") +
            ",\"refused_video\":" + refused_copy + ",\"details\":" + snapshot + "}";
    }
};
std::mutex registry_mutex;
std::unordered_map<jlong, std::shared_ptr<Source>> registry;
jlong next_handle = 0;
quest::DiscProbes disc_probes;
std::shared_ptr<Source> find(jlong handle) {
    std::lock_guard<std::mutex> lock(registry_mutex);
    const auto it = registry.find(handle); require(it != registry.end(), "Unknown MPV source handle"); return it->second;
}
void error(JNIEnv* env, const std::exception& failure) {
    if (!env->ExceptionCheck()) { auto type = env->FindClass("java/lang/IllegalStateException"); if (type) env->ThrowNew(type, failure.what()); }
}
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_available(JNIEnv*, jclass) { return extension_available() ? JNI_TRUE : JNI_FALSE; }
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_captureOwner(JNIEnv*, jclass, jlong handle) {
    try { return find(handle)->capture_owner.load(); } catch (...) { return 0; }
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_beginDiscProbe(JNIEnv* env, jclass) {
    try { return disc_probes.begin(); }
    catch (const std::exception& failure) { error(env, failure); return 0; }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_closeDiscProbe(JNIEnv*, jclass, jlong handle) {
    disc_probes.close(handle);
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_probeMkvMvc(JNIEnv* env, jclass, jlong handle, jstring path, jstring ca, jstring proxy) {
    try {
        const auto job = disc_probes.get(handle);
        require(path && ca, "MKV header source missing");
        const char *utf = env->GetStringUTFChars(path, nullptr);
        require(utf != nullptr, "MKV header source unavailable");
        std::string file(utf); env->ReleaseStringUTFChars(path, utf);
        utf = env->GetStringUTFChars(ca, nullptr);
        require(utf != nullptr, "MKV TLS configuration unavailable");
        std::string trust(utf); env->ReleaseStringUTFChars(ca, utf);
        if (file.rfind("fd://", 0) == 0) file = "/proc/self/fd/" + file.substr(5);
        const auto info = quest::probe_mkv_mvc(file, trust, *job, quest::proxy_text(env, proxy));
        const auto json = std::string("{\"mvc\":") + (info.mvc ? "true" : "false") +
            ",\"width\":" + std::to_string(info.width) + ",\"height\":" + std::to_string(info.height) +
            ",\"header_bytes\":" + std::to_string(info.read_bytes) + "}";
        return env->NewStringUTF(json.c_str());
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_probeTsMvc(JNIEnv* env, jclass, jlong handle, jstring path, jstring ca, jstring proxy) {
    try {
        const auto job = disc_probes.get(handle);
        require(path && ca, "TS header source missing");
        const char *utf = env->GetStringUTFChars(path, nullptr);
        require(utf != nullptr, "TS header source unavailable");
        std::string file(utf); env->ReleaseStringUTFChars(path, utf);
        utf = env->GetStringUTFChars(ca, nullptr);
        require(utf != nullptr, "TS TLS configuration unavailable");
        std::string trust(utf); env->ReleaseStringUTFChars(ca, utf);
        if (file.rfind("fd://", 0) == 0) file = "/proc/self/fd/" + file.substr(5);
        const auto info = quest::probe_ts_mvc(file, trust, *job, quest::proxy_text(env, proxy));
        const auto json = std::string("{\"mvc\":") + (info.mvc ? "true" : "false") +
            ",\"present\":" + (info.present ? "true" : "false") +
            ",\"width\":" + std::to_string(info.width) + ",\"height\":" + std::to_string(info.height) +
            ",\"header_bytes\":" + std::to_string(info.read_bytes) + ",\"reason\":" + quest::json_quote(info.reason) + "}";
        return env->NewStringUTF(json.c_str());
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
namespace quest { std::shared_ptr<DiscProbe> disc_probe_job(int64_t handle) { return ::disc_probes.get(handle); } } // insv_film.cpp
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_probeFrameSequential(JNIEnv* env, jclass, jlong handle, jstring path, jstring ca, jstring proxy) {
    try {
        const auto job = disc_probes.get(handle);
        require(path && ca, "Stereo preflight source missing");
        const char *utf = env->GetStringUTFChars(path, nullptr);
        require(utf != nullptr, "Stereo preflight source unavailable");
        std::string file(utf); env->ReleaseStringUTFChars(path, utf);
        utf = env->GetStringUTFChars(ca, nullptr);
        require(utf != nullptr, "Stereo preflight TLS configuration unavailable");
        std::string trust(utf); env->ReleaseStringUTFChars(ca, utf);
        if (file.rfind("fd://", 0) == 0) file = "/proc/self/fd/" + file.substr(5);
        auto info = quest::probe_fs3d(file, trust, *job, false, quest::proxy_text(env, proxy));
        // libmpv brings libavfilter into the process; the pairing filter exists only in the patched build.
        using Lookup = const void* (*)(const char*);
        const auto lookup = reinterpret_cast<Lookup>(dlsym(RTLD_DEFAULT, "avfilter_get_by_name"));
        if (info.usable && !(lookup && lookup("thru3d_fs3d"))) { info.usable = false; info.reason = "pairing filter absent from this build"; }
        const auto json = std::string("{\"usable\":") + (info.usable ? "true" : "false") +
            ",\"tagged\":" + (info.tagged ? "true" : "false") + ",\"tag\":" + quest::json_quote(info.tag) +
            ",\"first\":\"" + (info.right_first ? "right" : "left") + "\"" +
            ",\"width\":" + std::to_string(info.width) + ",\"height\":" + std::to_string(info.height) +
            ",\"fps_num\":" + std::to_string(info.fps_num) + ",\"fps_den\":" + std::to_string(info.fps_den) +
            ",\"start_us\":" + std::to_string(info.start_us) + ",\"frames\":" + std::to_string(info.frames) +
            ",\"read_bytes\":" + std::to_string(info.read_bytes) + ",\"codec\":" + quest::json_quote(info.codec) +
            ",\"reason\":" + quest::json_quote(info.reason) + "}";
        return env->NewStringUTF(json.c_str());
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_probeDisc(JNIEnv* env, jclass, jlong handle, jstring path, jint playlist) {
    try {
        const auto job = disc_probes.get(handle);
        require(path != nullptr, "Disc image path missing");
        require(playlist >= -1 && playlist <= 99999, "Disc title out of range");
        const char* chars = env->GetStringUTFChars(path, nullptr);
        require(chars != nullptr, "Disc image path unavailable");
        std::string file(chars); env->ReleaseStringUTFChars(path, chars);
        if (file.rfind("fd://", 0) == 0) file = "/proc/self/fd/" + file.substr(5);
        using Probe = int (*)(const char*, int, int*, int*, int64_t*, int*, int*, char*, int, int (*)(void*), void*);
        auto probe = reinterpret_cast<Probe>(dlsym(RTLD_DEFAULT, "avformat_thru3d_bd_titles_v2"));
        require(probe != nullptr, "Disc decoder build unavailable");
        int width = 0, height = 0, mvc = 0, selected = -1; int64_t duration = 0;
        std::vector<char> titles(32768);
        const int probe_result = probe(file.c_str(), playlist, &width, &height, &duration, &mvc, &selected,
                                       titles.data(), static_cast<int>(titles.size()), quest::DiscProbe::interrupt, job.get());
        if (!job->cancelled.load() && quest::DiscProbe::interrupt(job.get())) {
            auto type = env->FindClass("java/net/SocketTimeoutException");
            if (type) env->ThrowNew(type, "Disc preflight timed out");
            return nullptr;
        }
        if (probe_result < 0) {
            char reason[192] = {};
            using ErrorText = int (*)(int, char*, size_t);
            auto error_text = reinterpret_cast<ErrorText>(dlsym(RTLD_DEFAULT, "av_strerror"));
            if (error_text) error_text(probe_result, reason, sizeof(reason));
            // Which of the demuxer's layout checks refused the disc; absent from an older decoder build.
            char check[64] = {};
            using Refusal = int (*)(char*, int);
            auto refusal = reinterpret_cast<Refusal>(dlsym(RTLD_DEFAULT, "avformat_thru3d_bd_reason"));
            if (refusal) refusal(check, sizeof(check));
            const std::string tag = quest::disc_refusal_tag(check);
            __android_log_print(ANDROID_LOG_ERROR, "QuestMpvIso", "Preflight failed: %d %s%s%s", probe_result, reason,
                                tag.empty() ? "" : " check=", tag.c_str());
            throw std::runtime_error("Disc preflight " + std::to_string(probe_result) + ": " + reason +
                                     (tag.empty() ? "" : " (check=" + tag + ")"));
        }
        require(width > 0 && width <= 8192 && height > 0 && height <= 4320 && duration > 0,
                "Disc video dimensions invalid");
        // Fixed numeric fields plus the demuxer's own bounded {"menu":..,"titles":[..]} object.
        std::string disc(titles.data());
        require(disc.size() >= 2 && disc.front() == '{' && disc.back() == '}', "Disc title list invalid");
        // A 3D title whose views could not be paired plays its base view; absent from older decoder builds.
        char fallback[80] = {};
        using StereoFallback = int (*)(char*, int);
        auto stereo_fallback = reinterpret_cast<StereoFallback>(dlsym(RTLD_DEFAULT, "avformat_thru3d_bd_stereo_fallback"));
        if (stereo_fallback && !mvc) stereo_fallback(fallback, sizeof(fallback));
        const std::string fallback_tag = quest::disc_refusal_tag(fallback);
        if (!fallback_tag.empty())
            __android_log_print(ANDROID_LOG_WARN, "QuestMpvIso", "3D pairing refused; playing 2D: %s", fallback_tag.c_str());
        const auto json = "{\"width\":" + std::to_string(width) + ",\"height\":" + std::to_string(height) +
            ",\"duration_us\":" + std::to_string(duration) + ",\"mvc\":" + (mvc ? "true" : "false") +
            (fallback_tag.empty() ? std::string() : ",\"stereo_fallback\":" + quest::json_quote(fallback_tag)) +
            ",\"playlist\":" + std::to_string(selected) + "," + disc.substr(1);
        return env->NewStringUTF(json.c_str());
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
// The playing HDMV menu session lives inside the demuxer; these reach it directly.
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_discMenuState(JNIEnv* env, jclass) {
    using State = int (*)(char*, int);
    auto state = reinterpret_cast<State>(dlsym(RTLD_DEFAULT, "avformat_thru3d_bd_menu_state"));
    char json[512] = "{\"active\":false}";
    if (state && state(json, sizeof(json)) < 0) snprintf(json, sizeof(json), "{\"active\":false}");
    return env->NewStringUTF(json);
}
/** rect receives x, y, width, height, plane width, plane height; empty when unchanged or blank. */
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_discMenuOverlay(JNIEnv* env, jclass, jlong version, jintArray rect) {
    try {
        require(rect != nullptr && env->GetArrayLength(rect) == 6 && version >= 0, "Disc menu overlay request invalid");
        using Overlay = int (*)(uint64_t, uint8_t*, int, int*);
        auto overlay = reinterpret_cast<Overlay>(dlsym(RTLD_DEFAULT, "avformat_thru3d_bd_menu_overlay"));
        require(overlay != nullptr, "Disc decoder build unavailable");
        static thread_local std::vector<uint8_t> pixels(1920 * 1080 * 4);
        int area[6] = {};
        const int bytes = overlay(static_cast<uint64_t>(version), pixels.data(), static_cast<int>(pixels.size()), area);
        env->SetIntArrayRegion(rect, 0, 6, area);
        auto result = env->NewByteArray(bytes > 0 ? bytes : 0);
        if (result && bytes > 0) env->SetByteArrayRegion(result, 0, bytes, reinterpret_cast<const jbyte*>(pixels.data()));
        return result;
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_discMenuInput(JNIEnv*, jclass, jint kind, jint x, jint y) {
    using Input = int (*)(int, int, int);
    auto input = reinterpret_cast<Input>(dlsym(RTLD_DEFAULT, "avformat_thru3d_bd_menu_input"));
    return input && kind >= 0 && kind <= 8 ? input(kind, x, y) : -1;
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_create(JNIEnv* env, jclass, jobject context, jstring path, jint start,
                                                         jboolean hardware, jboolean audio, jint max_width, jobjectArray audio_files,
                                                         jobjectArray subtitle_files, jboolean exact_start, jobject surface,
                                                         jboolean software_layer, jint layer_width, jint layer_height, jboolean iso_input,
                                                         jstring ca_file, jboolean interleave_compat, jint iso_playlist,
                                                         jint network_cache_mib, jboolean required_primary_audio, jboolean live_mirror,
                                                         jboolean ts_mvc, jstring frame_sequential, jboolean detect_frame_sequential, jstring proxy,
                                                         jboolean silent, jlong insv, jint insv_width) {
    try {
        require(extension_available(), "MPV source requires the verified private source-frame build");
        require(path && start >= 0, "Invalid MPV local source request");
        quest_mpv_initialize_android(env, context);
        std::call_once(user_agent_once, [&] {
            const auto version = package_version(env, context);
            if (!version.empty()) user_agent = "Thru3D/" + version + " (Android; libmpv)";
        });
        const char* utf = env->GetStringUTFChars(path, nullptr); require(utf != nullptr, "MPV local path unavailable");
        std::string file = utf; env->ReleaseStringUTFChars(path, utf);
        require(ca_file != nullptr, "System TLS certificate cache unavailable");
        const char* ca_utf = env->GetStringUTFChars(ca_file, nullptr);
        require(ca_utf != nullptr, "System TLS certificate cache unavailable");
        std::string tls_ca_file = ca_utf; env->ReleaseStringUTFChars(ca_file, ca_utf);
        const bool local = !file.empty() && file.front() == '/';
        const bool descriptor = file.rfind("fd://", 0) == 0 && file.size() > 5 && file.find_first_not_of("0123456789", 5) == std::string::npos;
        // Network library sources: the loopback SMB proxy and LAN DLNA servers (plain HTTP media URLs).
        const bool network = (file.rfind("http://", 0) == 0 || file.rfind("https://", 0) == 0) &&
            file.find_first_of(" \r\n") == std::string::npos;
        require(local || descriptor || network, "MPV source requires a local path, owned descriptor or HTTP media URL");
        require(live_mirror != JNI_TRUE || (descriptor && start == 0 && !surface), "AirPlay requires a live descriptor on the player frame path");
        require(ts_mvc != JNI_TRUE || (software_layer == JNI_TRUE && iso_input != JNI_TRUE && live_mirror != JNI_TRUE),
                "MVC transport stream requires the paired-frame route");
        require(frame_sequential != nullptr, "Frame-sequential request missing");
        const char* fs3d_utf = env->GetStringUTFChars(frame_sequential, nullptr);
        require(fs3d_utf != nullptr, "Frame-sequential request unavailable");
        std::string fs3d = fs3d_utf; env->ReleaseStringUTFChars(frame_sequential, fs3d_utf);
        // Only the preflight's own grid description reaches the filter graph.
        require(fs3d.size() <= 96 && fs3d.find_first_not_of("abcdefghijklmnopqrstuvwxyz0123456789=:/.-") == std::string::npos,
                "Frame-sequential request malformed");
        require(fs3d.empty() || (software_layer == JNI_TRUE && iso_input != JNI_TRUE && live_mirror != JNI_TRUE && ts_mvc != JNI_TRUE),
                "Frame-sequential playback requires the paired-frame route");
        require(interleave_compat != JNI_TRUE || (network && audio == JNI_TRUE), "MPV interleave compatibility requires network audio/video");
        require(max_width >= 0 && max_width <= 8192, "MPV output width cap out of range");
        require(network_cache_mib >= 64 && network_cache_mib <= 1024, "MPV network cache out of range");
        require(iso_playlist >= -2 && iso_playlist <= 99999 && (iso_playlist == -1 || iso_input == JNI_TRUE), "Disc title out of range");
        require(layer_width > 0 && layer_width <= 8192 && layer_height > 0 && layer_height <= 8192,
                "Compositor surface dimensions out of range");
        // Alternating location/title; locations follow the same rules as the video itself.
        JavaVM* vm = nullptr;
        jobject layer_surface = nullptr;
        if (surface) {
            require(env->GetJavaVM(&vm) == JNI_OK, "Java VM unavailable for the layer surface");
            layer_surface = env->NewGlobalRef(surface); require(layer_surface != nullptr, "Layer surface reference failed");
        }
        std::shared_ptr<Source> source;
        try {
            source = std::make_shared<Source>(file, hardware == JNI_TRUE, audio == JNI_TRUE, start,
                read_extra_tracks(env, audio_files), read_extra_tracks(env, subtitle_files), exact_start == JNI_TRUE, layer_surface, vm,
                software_layer == JNI_TRUE, layer_width, layer_height, iso_input == JNI_TRUE, std::move(tls_ca_file), interleave_compat == JNI_TRUE);
        } catch (...) { if (layer_surface) env->DeleteGlobalRef(layer_surface); throw; }
        source->http_proxy = quest::proxy_text(env, proxy);
        source->required_primary_audio = required_primary_audio == JNI_TRUE;
        source->live_mirror = live_mirror == JNI_TRUE;
        source->silent = silent == JNI_TRUE;
        if (insv != 0) {
            source->insv = quest::insv::find_film(insv);
            require(source->insv != nullptr, "Insta360 recording was closed");
            require(!iso_input && !live_mirror && !software_layer && !ts_mvc && fs3d.empty(), "Insta360 recording is an ordinary file");
            require(insv_width >= 512 && insv_width <= 8192 && insv_width % 4 == 0, "Insta360 panorama size out of range");
            source->insv_width = insv_width;
        }
        source->ts_mvc = ts_mvc == JNI_TRUE;
        source->fs3d = std::move(fs3d);
        source->fs3d_detect = detect_frame_sequential == JNI_TRUE;
        require(!source->required_primary_audio || (audio == JNI_TRUE && source->audio_files.size() == 1),
                "Split A/V requires exactly one primary audio track");
        source->max_output_width.store(max_width); // before any render; fixed for this source
        source->iso_playlist = iso_playlist;
        source->network_cache_mib = network_cache_mib;
        std::lock_guard<std::mutex> lock(registry_mutex);
        if (registry.size() >= 2) {
            // Diagnostics only (the limit is unchanged): name what still holds each slot.
            std::string held;
            for (const auto& entry : registry) held += " #" + std::to_string(entry.first) + "=" + entry.second->close_wait();
            __android_log_print(ANDROID_LOG_WARN, "QuestMpvSource", "Source capacity exhausted; held:%s", held.c_str());
        }
        require(registry.size() < 2 && next_handle < std::numeric_limits<jlong>::max(), "MPV source capacity exhausted");
        const auto id = ++next_handle; source->start(); registry.emplace(id, std::move(source)); return id;
    } catch (const std::exception& failure) { error(env, failure); return 0; }
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_acquire(JNIEnv* env, jclass, jlong handle) {
    try {
        const AcquireJniScope scope;
        return env->NewStringUTF(find(handle)->acquire_frame().c_str());
    }
    catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_release(JNIEnv* env, jclass, jlong handle, jlong token) {
    try { require(token > 0, "MPV producer lease invalid"); return find(handle)->release_frame(token) ? JNI_TRUE : JNI_FALSE; }
    catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setPlaying(JNIEnv* env, jclass, jlong handle, jboolean playing) {
    try { auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (!source->closing.load()) { source->desired_play = playing == JNI_TRUE; source->playing_dirty = true; }
    } catch (const std::exception& failure) { error(env, failure); }
}
/** Moves a paused source on by one frame. False: the owner seeks to the frame instead, or there is none. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_stepFrame(JNIEnv* env, jclass, jlong handle) {
    try {
        auto source = find(handle);
        std::lock_guard<std::mutex> lock(source->commands_mutex);
        const auto epoch = source->last_epoch.load();
        if (source->live_mirror || source->closing.load() || source->render_failed.load() || source->core_eof.load() ||
            source->desired_play || source->pending_seek_ms >= 0 || epoch == 0 || source->epoch_floor.load() > epoch) return JNI_FALSE;
        source->pending_steps = std::min(source->pending_steps + 1, 8);
        source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
#ifndef NDEBUG
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvMotionDiagnostics_stepFrame(JNIEnv* env, jclass, jlong handle) {
    try {
        auto source = find(handle);
        std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || source->render_failed.load() || source->core_eof.load() ||
            source->desired_play || source->playing_dirty || source->pending_seek_ms >= 0 ||
            source->acquired.load() == 0 || source->released.load() != source->acquired.load() ||
            source->debug_steps_applied.load() >= 180 || source->debug_step_active.exchange(true)) return JNI_FALSE;
        source->debug_step_pending = true; source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
#endif
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setReadHold(JNIEnv* env, jclass, jlong handle, jboolean hold) {
    try {
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load()) return JNI_FALSE;
        source->desired_read_hold = hold == JNI_TRUE; source->read_hold_dirty = true;
        source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setListeningCache(JNIEnv* env, jclass, jlong handle, jdouble seconds) {
    try {
        if (!std::isfinite(seconds) || (seconds != 0 && (seconds < 8 || seconds > 180))) return JNI_FALSE;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load()) return JNI_FALSE;
        source->desired_listening_cache = seconds; source->listening_cache_dirty = true;
        source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setSpeed(JNIEnv* env, jclass, jlong handle, jdouble speed) {
    try {
        if (!std::isfinite(speed) || speed < 0.25 || speed > 3.0) return JNI_FALSE;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load()) return JNI_FALSE;
        source->desired_speed = speed; source->speed_dirty = true; source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setAudio(JNIEnv* env, jclass, jlong handle, jint track, jdouble volume, jboolean muted) {
    try {
        if (track < -1 || !std::isfinite(volume) || volume < 0 || volume > 100) return JNI_FALSE;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || !source->audio ||
            (track > 0 && std::find(source->audio_track_ids.begin(), source->audio_track_ids.end(), track) == source->audio_track_ids.end())) return JNI_FALSE;
        source->desired_audio_id = track; source->desired_volume = volume; source->desired_mute = muted == JNI_TRUE;
        source->audio_dirty = true; source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setFileAudio(JNIEnv* env, jclass, jlong handle, jint step, jboolean enhanced) {
    try {
        if (!quest::WhisperAudio::valid(step)) return 0;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || !source->audio) return 0;
        source->desired_file_step = step; source->desired_whisper = enhanced == JNI_TRUE; source->whisper_dirty = true;
        source->wake.notify_one(); return static_cast<jlong>(++source->whisper_request);
    } catch (const std::exception& failure) { error(env, failure); return 0; }
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setSurround(JNIEnv* env, jclass, jlong handle, jstring place, jstring folder) {
    try {
        auto text = [&](jstring value) {
            const char* chars = value ? env->GetStringUTFChars(value, nullptr) : nullptr;
            std::string result = chars ? chars : "";
            if (chars) env->ReleaseStringUTFChars(value, chars);
            return result;
        };
        const auto wanted = text(place), ears = text(folder);
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || !source->audio) return 0;
        source->desired_surround = wanted; source->surround_folder = ears; source->surround_dirty = true;
        source->wake.notify_one(); return static_cast<jlong>(++source->surround_request);
    } catch (const std::exception& failure) { error(env, failure); return 0; }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setSoundTurn(JNIEnv*, jclass, jboolean music, jfloat x, jfloat y, jfloat z, jfloat w) {
    (music == JNI_TRUE ? quest::audio::music_turn : quest::audio::film_turn)->set(x, y, z, w);
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setSoundEars(JNIEnv*, jclass, jint whose) { quest::audio::RoomOutputs::ears(whose); }
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_soundEarsKnocks(JNIEnv* env, jclass, jint whose) {
    try {
        const auto sound = quest::audio::RoomOutputs::knocks(whose);
        const auto bytes = static_cast<jsize>(sound.size() * sizeof(sound[0]));
        auto result = env->NewByteArray(bytes);
        if (result) env->SetByteArrayRegion(result, 0, bytes, reinterpret_cast<const jbyte*>(sound.data()));
        return result;
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setNarrationGain(JNIEnv* env, jclass, jlong handle, jdouble gain) {
    try {
        if (!std::isfinite(gain) || gain < 0 || gain > 1) return JNI_FALSE;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load()) return JNI_FALSE;
        source->narration_gain = gain; source->narration_gain_dirty = true;
        source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_addSubtitleFile(JNIEnv* env, jclass, jlong handle, jstring location, jstring title, jint replace_id) {
    try {
        const char* path_chars = env->GetStringUTFChars(location, nullptr);
        if (!path_chars) return 0;
        std::string path(path_chars); env->ReleaseStringUTFChars(location, path_chars);
        const char* title_chars = env->GetStringUTFChars(title, nullptr);
        if (!title_chars) return 0;
        std::string label(title_chars); env->ReleaseStringUTFChars(title, title_chars);
        if (path.empty() || path.size() > 32768 || label.empty() || label.size() > 4096 || replace_id < 0) return 0;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || source->subtitle_file_busy || source->subtitle_file_requests >= static_cast<uint64_t>(std::numeric_limits<jlong>::max())) return 0;
        source->pending_subtitle_file = {++source->subtitle_file_requests, std::move(path), std::move(label), replace_id};
        source->subtitle_file_busy = true; source->wake.notify_one();
        return static_cast<jlong>(source->subtitle_file_requests);
    } catch (const std::exception& failure) { error(env, failure); return 0; }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_addCompanions(JNIEnv* env, jclass, jlong handle, jobjectArray audio, jobjectArray captions) {
    try {
        auto extra_audio = read_extra_tracks(env, audio);
        auto extra_captions = read_extra_tracks(env, captions);
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || source->companions_queued) return JNI_FALSE;
        source->companions_queued = true;
        source->pending_audio_files = std::move(extra_audio);
        source->pending_caption_files = std::move(extra_captions);
        source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_subtitleFileStatus(JNIEnv* env, jclass, jlong handle, jlong request) {
    try {
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->status_mutex);
        if (request <= 0 || source->subtitle_file_completed != static_cast<uint64_t>(request)) return env->NewStringUTF("");
        const auto result = "{\"track_id\":" + std::to_string(source->subtitle_file_track) + "}";
        return env->NewStringUTF(result.c_str());
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setSubtitle(JNIEnv* env, jclass, jlong handle, jint track) {
    try {
        if (track < -1) return 0;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || source->subtitle_requests >= static_cast<uint64_t>(std::numeric_limits<jlong>::max()) ||
            (track > 0 && std::find(source->subtitle_track_ids.begin(), source->subtitle_track_ids.end(), track) == source->subtitle_track_ids.end())) return 0;
        source->desired_subtitle_id = track;
        source->desired_subtitle_command = ++source->subtitle_requests;
        source->subtitle_dirty = true; source->wake.notify_one();
        return static_cast<jlong>(source->desired_subtitle_command);
    } catch (const std::exception& failure) { error(env, failure); return 0; }
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setSecondarySubtitle(JNIEnv* env, jclass, jlong handle, jint track, jdouble delay) {
    try {
        require(track >= 0 && valid_subtitle_delay(delay), "Secondary subtitle selection invalid");
        auto source = find(handle);
        std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || source->secondary_requests >= static_cast<uint64_t>(std::numeric_limits<jlong>::max()) ||
            (track > 0 && std::find(source->text_subtitle_track_ids.begin(), source->text_subtitle_track_ids.end(), track) == source->text_subtitle_track_ids.end())) return 0;
        source->desired_secondary_id = track; source->desired_secondary_delay = delay;
        source->desired_secondary_command = ++source->secondary_requests;
        source->secondary_dirty = true; source->wake.notify_one();
        return static_cast<jlong>(source->desired_secondary_command);
    } catch (const std::exception& failure) { error(env, failure); return 0; }
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_subtitleStatus(JNIEnv* env, jclass, jlong handle, jlong after_sequence) {
    try {
        require(after_sequence >= 0, "MPV subtitle sequence invalid");
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->status_mutex);
        if (source->published_subtitle_sequence <= static_cast<uint64_t>(after_sequence)) return env->NewStringUTF("");
        const auto now = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
        auto json = source->subtitle_snapshot;
        json.pop_back();
        json += ",\"age_ms\":" + std::to_string(std::max<int64_t>(0, (now-source->published_subtitle_ns)/1000000)) + "}";
        return env->NewStringUTF(json.c_str());
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
// Positive seconds play the audio later (Alpha plan B holds the layer's frames for their masks).
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setAudioDelay(JNIEnv* env, jclass, jlong handle, jdouble seconds) {
    try {
        // User correction (+/-10s) plus the bounded video processing hold.
        if (!std::isfinite(seconds) || std::abs(seconds) > 12.0) return JNI_FALSE;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load()) return JNI_FALSE;
        source->desired_audio_delay = seconds; source->audio_delay_dirty = true; source->wake.notify_one();
        return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setSubtitlePicture(JNIEnv* env, jclass, jlong handle, jdouble eye_shape) {
    try {
        if (!std::isfinite(eye_shape) || eye_shape < 0.0) return JNI_FALSE;
        auto source = find(handle);
        if (source->closing.load()) return JNI_FALSE;
        source->caption_eye_shape.store(eye_shape); source->wake.notify_one();
        return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setSubtitleDelay(JNIEnv* env, jclass, jlong handle, jdouble seconds) {
    try {
        if (!valid_subtitle_delay(seconds)) return 0;
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || source->subtitle_requests >= static_cast<uint64_t>(std::numeric_limits<jlong>::max())) return 0;
        source->desired_subtitle_delay = seconds;
        source->desired_subtitle_delay_command = ++source->subtitle_requests;
        source->subtitle_delay_dirty = true; source->wake.notify_one();
        return static_cast<jlong>(source->desired_subtitle_delay_command);
    } catch (const std::exception& failure) { error(env, failure); return 0; }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_seek(JNIEnv* env, jclass, jlong handle, jlong position, jboolean exact,
                                                         jboolean forward) {
    try {
        require(position >= 0 && position <= std::numeric_limits<int32_t>::max(), "MPV seek position out of range");
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        const auto epoch = source->last_epoch.load();
        if (source->live_mirror || source->closing.load() || epoch == 0 || source->epoch_floor.load() > epoch) return JNI_FALSE;
        source->epoch_floor.store(epoch+1); source->core_eof.store(false);
        source->pending_seek_ms = position; source->pending_seek_exact = exact == JNI_TRUE;
        source->pending_seek_forward = forward == JNI_TRUE;
        if (source->insv) source->insv->hint(static_cast<int64_t>(position) * 1000, exact == JNI_TRUE ? quest::insv::Seek::exact :
            forward == JNI_TRUE ? quest::insv::Seek::next_keyframe : quest::insv::Seek::keyframe);
        source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
/** Plays backwards from a position, -1 the picture on show (command 1, reading [view] unless empty), pauses or goes on
 * doing so (2), or goes on from another position (3).
 * An ordinary seek or play ends it. False: not this film, or not now. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_reverse(JNIEnv* env, jclass, jlong handle, jint command, jlong position, jboolean playing, jstring view) {
    try {
        auto source = find(handle); std::lock_guard<std::mutex> lock(source->commands_mutex);
        if (source->closing.load() || !source->reversible() || position > std::numeric_limits<int32_t>::max()) return JNI_FALSE;
        auto& wish = source->reverse_wish;
        const int64_t shown_us = source->shown_us();
        if (command == 1) {
            // Not between a seek and its first picture.
            if (source->reversing.load() || source->last_epoch.load() == 0 || source->pending_seek_ms >= 0 ||
                source->epoch_floor.load() > source->last_epoch.load()) return JNI_FALSE;
            source->reverse_state.position_us = position >= 0 ? static_cast<int64_t>(position) * 1000 : std::max<int64_t>(shown_us, 0);
            source->reverse_state.fault = 0;
            source->reverse_state.phase = static_cast<int>(quest::reverse::Phase::starting);
            wish = {}; wish.start = true; wish.start_ms = position; wish.playing = playing == JNI_TRUE;
            if (const char* address = view ? env->GetStringUTFChars(view, nullptr) : nullptr) { wish.path = address; env->ReleaseStringUTFChars(view, address); }
            source->reversing.store(true);
        } else {
            if (!source->reversing.load() || source->pending_seek_ms >= 0) return JNI_FALSE;
            if (command == 2) { wish.playing = playing == JNI_TRUE; wish.playing_dirty = !wish.start; }
            else if (command == 3 && position >= 0) { if (wish.start) wish.start_ms = position; else wish.seek_ms = position; }
            else return JNI_FALSE;
        }
        source->wake.notify_one(); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}
/** [phase, position in ms, pictures shown, ms they came late, width, height, pictures a 1000 s, fault, ms to the first
 * picture, 1 while the film can be played backwards]; see reverse_player.h. */
extern "C" JNIEXPORT jintArray JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_reverseState(JNIEnv* env, jclass, jlong handle) {
    try {
        auto source = find(handle);
        const auto& state = source->reverse_state;
        const jint values[] = {source->reversing.load() ? state.phase.load() : 0, static_cast<jint>(state.position_us.load() / 1000),
            static_cast<jint>(state.shown.load()), static_cast<jint>(state.stalled_us.load() / 1000), state.width.load(), state.height.load(),
            state.millifps.load(), state.fault.load(), state.first_ms.load(), source->reversible() ? 1 : 0};
        auto out = env->NewIntArray(std::size(values));
        if (out) env->SetIntArrayRegion(out, 0, std::size(values), values);
        return out;
    } catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
static jbyteArray subtitle_bitmap(JNIEnv* env, jlong handle, jlong version, uint32_t rgb, float opacity = 1.0f) {
    try {
        auto source = find(handle); std::unique_lock<std::mutex> lock(source->status_mutex);
        const auto& pixels = source->published_pgs_pixels;
        if (version <= 0 || source->closing.load() || source->seek_in_progress.load() ||
            source->last_epoch.load() < source->epoch_floor.load() ||
            static_cast<uint64_t>(version) != source->published_pgs_version) return env->NewByteArray(0);
        std::vector<uint8_t> tinted;
        const auto* output = &pixels;
        if (rgb != 0xffffff || opacity != 1.0f) {
            tinted = pixels; // Published source pixels remain pristine when changing colors.
            lock.unlock();
            quest::tint_pgs_rgba(tinted, rgb);
            quest::fade_pgs_rgba(tinted, opacity);
            output = &tinted;
        }
        auto result = env->NewByteArray(static_cast<jsize>(output->size()));
        if (result && !output->empty()) env->SetByteArrayRegion(result, 0, static_cast<jsize>(output->size()),
                                                             reinterpret_cast<const jbyte*>(output->data()));
        return result;
    } catch (const std::exception& failure) { error(env, failure); return env->NewByteArray(0); }
}
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_subtitleBitmap(JNIEnv* env, jclass, jlong handle, jlong version) {
    return subtitle_bitmap(env, handle, version, 0xffffff);
}
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_subtitleBitmapTinted(JNIEnv* env, jclass, jlong handle, jlong version, jint rgb) {
    return subtitle_bitmap(env, handle, version, static_cast<uint32_t>(rgb) & 0xffffff);
}
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_subtitleBitmapStyled(JNIEnv* env, jclass, jlong handle, jlong version, jint rgb, jfloat opacity) {
    return subtitle_bitmap(env, handle, version, static_cast<uint32_t>(rgb) & 0xffffff, opacity);
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_status(JNIEnv* env, jclass, jlong handle) {
    try { return env->NewStringUTF(find(handle)->status().c_str()); }
    catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_narrationStatus(JNIEnv* env, jclass, jlong handle) {
    try { return env->NewStringUTF(find(handle)->narration_status().c_str()); }
    catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
// Direct mode: publish the decoder's exported images (Alpha). Takes effect on the next render.
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setDirect(JNIEnv* env, jclass, jlong handle, jboolean enabled) {
    try { find(handle)->direct.store(enabled == JNI_TRUE); }
    catch (const std::exception& failure) { error(env, failure); }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setOrdered(JNIEnv* env, jclass, jlong handle, jboolean enabled) {
    try { find(handle)->ordered.store(enabled == JNI_TRUE); }
    catch (const std::exception& failure) { error(env, failure); }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setReceived(JNIEnv* env, jclass, jlong handle, jlong bytes) {
    try { find(handle)->received_bytes.store(bytes); }
    catch (const std::exception& failure) { error(env, failure); }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setDirectKeepsCap(JNIEnv* env, jclass, jlong handle, jboolean enabled) {
    try { find(handle)->direct_keeps_cap.store(enabled == JNI_TRUE); }
    catch (const std::exception& failure) { error(env, failure); }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setFrameCap(JNIEnv* env, jclass, jlong handle, jint fps) {
    try {
        require(fps >= 0 && fps <= 240, "MPV frame cap out of range");
        auto source = find(handle);
        if (source->max_fps.exchange(fps) != fps) { source->cadence_reset.store(true); source->wake.notify_one(); }
    } catch (const std::exception& failure) { error(env, failure); }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_requestFrame(JNIEnv* env, jclass, jlong handle) {
    try { auto source = find(handle); source->force_redraw.store(true); source->wake.notify_one(); }
    catch (const std::exception& failure) { error(env, failure); }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_requestTextureFrame(JNIEnv* env, jclass, jlong handle) {
    try {
        auto source = find(handle);
        source->force_texture_redraw.store(true); source->force_redraw.store(true); source->wake.notify_one();
    } catch (const std::exception& failure) { error(env, failure); }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_readFrameCode(JNIEnv* env, jclass, jlong handle, jlong token, jobject output) {
    try {
        require(token > 0 && output && env->GetDirectBufferCapacity(output) == 96, "Exact-size calibration output required");
        auto* data = static_cast<unsigned char*>(env->GetDirectBufferAddress(output)); require(data, "Calibration direct buffer unavailable");
        auto type = env->GetObjectClass(output); auto readonly = env->GetMethodID(type, "isReadOnly", "()Z");
        require(readonly && !env->CallBooleanMethod(output, readonly) && !env->ExceptionCheck(), "Writable calibration buffer required");
        env->DeleteLocalRef(type); find(handle)->frame_code(token, data);
    } catch (const std::exception& failure) { error(env, failure); }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_close(JNIEnv* env, jclass, jlong handle, jboolean abandon) {
    try {
        auto source = find(handle); source->note_close_requested(); source->closing.store(true);
        if (abandon == JNI_TRUE) source->abandoned.store(true);
        source->wake.notify_all(); if (!source->done.load()) return JNI_FALSE;
        std::lock_guard<std::mutex> lock(registry_mutex); registry.erase(handle); return JNI_TRUE;
    } catch (const std::exception& failure) { error(env, failure); return JNI_FALSE; }
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_closeWait(JNIEnv* env, jclass, jlong handle) {
    try { return env->NewStringUTF(find(handle)->close_wait().c_str()); }
    catch (const std::exception& failure) { error(env, failure); return nullptr; }
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_requestClose(JNIEnv* env, jclass, jlong handle) {
    try { auto source = find(handle); source->note_close_requested(); source->closing.store(true); source->wake.notify_all(); }
    catch (const std::exception& failure) { error(env, failure); }
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setPrivacy(JNIEnv*, jclass, jboolean enabled) {
    playback_privacy.store(enabled == JNI_TRUE);
}
// Sources opened afterwards take it (see acquire_wait_enabled).
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setAcquireWait(JNIEnv*, jclass, jboolean enabled) {
    acquire_wait_runtime.store(enabled == JNI_TRUE);
}
// Compositor cadence for layer playback (patch 0006): one predicted display time on the OpenXR
// clock (CLOCK_MONOTONIC on Android runtimes) and the refresh period. MediaCodec releases then
// land between compositor latches instead of drifting across them. No-op on other MPV builds.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_MpvSourceNative_setVsync(JNIEnv*, jclass, jlong display_ns, jlong period_ns, jlong latch_lead_ns) {
    using Update = void (*)(int64_t, int64_t, int64_t);
    static const auto version = reinterpret_cast<uint32_t (*)()>(dlsym(RTLD_DEFAULT, "mpv_quest_vsync_api_version"));
    static const auto update = version && version() == 1 ? reinterpret_cast<Update>(dlsym(RTLD_DEFAULT, "mpv_quest_vsync_update")) : nullptr;
    if (!update) return JNI_FALSE;
    update(display_ns, period_ns, latch_lead_ns);
    return JNI_TRUE;
}
