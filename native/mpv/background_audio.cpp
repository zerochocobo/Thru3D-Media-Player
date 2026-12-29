#include <jni.h>
#include <mpv/client.h>
#include <cmath>
#include <memory>
#include <stdexcept>
#include <string>
#include "live/live_capture.h"
#include "audio_layout_state.h"
#include "playback_proxy_jni.h"
#include "audio_output_policy.h"
#include "headphone_surround.h"
#include "room_output.h"
#include <chrono>

void quest_mpv_initialize_android(JNIEnv*, jobject);
namespace {
// Each handle belongs to exactly one Java worker; it never shares the video player.
struct Audio {
    mpv_handle* core = nullptr;
    bool loaded = false, ended = false, failed = false;
    uint64_t capture_owner = 0;
    double duration = 0, position = 0;
    quest::audio::LayoutState layouts;
    std::string format_fields, decoded_layout, ears_folder, surround_place;
    int decoded_rate = 0;
    bool surround_asked = false, playing = false;
    quest::audio::HeadphoneSurround surround{[this](const std::vector<std::string>& args) {
        std::vector<const char*> command;
        for (const auto& arg : args) command.push_back(arg.c_str());
        command.push_back(nullptr);
        return mpv_command(core, command.data());
    }};
    static int64_t now_ms() {
        return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
    }
    // On the worker that owns the player, each time it asks how the song is doing.
    void update_surround() {
        if (surround_asked) { surround_asked = false; surround.request(surround_place, ears_folder, 0); }
        surround.update(decoded_layout, decoded_rate, now_ms(), playing && room);
    }
    ~Audio() {
        quest::live::source_closing(capture_owner); if (core) mpv_terminate_destroy(core);
        quest::audio::RoomOutputs::close(capture_owner); quest::live::source_close(capture_owner);
    }
    std::shared_ptr<quest::audio::Stage> room;
};
void check(int value) { if (value < 0) throw std::runtime_error("Audio decoder unavailable"); }
double number(mpv_handle* core, const char* key, double fallback = 0) {
    double result = fallback;
    if (mpv_get_property(core, key, MPV_FORMAT_DOUBLE, &result) < 0 || !std::isfinite(result)) return fallback;
    return result;
}
std::string property(mpv_handle* core, const char* key) {
    char* raw = mpv_get_property_string(core, key);
    std::string value = raw ? raw : "";
    mpv_free(raw); return value;
}
// Read a layout and its count atomically. The output may open between two
// property reads during the first audio reconfiguration.
struct Params {
    std::string layout;
    int count = 0, rate = 0;
    Params(mpv_handle* core, const char* name) {
        mpv_node node{};
        if (mpv_get_property(core, name, MPV_FORMAT_NODE, &node) < 0) return;
        if (node.format == MPV_FORMAT_NODE_MAP) {
            for (int i = 0; i < node.u.list->num; ++i) {
                const std::string_view key = node.u.list->keys[i];
                const auto& item = node.u.list->values[i];
                if (key == "channels" && item.format == MPV_FORMAT_STRING) layout = item.u.string;
                if (key == "channel-count" && item.format == MPV_FORMAT_INT64) count = int(item.u.int64);
                if (key == "samplerate" && item.format == MPV_FORMAT_INT64) rate = int(item.u.int64);
            }
        }
        mpv_free_node_contents(&node);
    }
};
// Called on format changes, not on each 40 ms position poll. Validation,
// previews, directory playback and the music queue use the same bridge.
void update_format(Audio& audio) {
    auto* core = audio.core;
    const int id = quest::audio::Layout::number(property(core, "current-tracks/audio/id"));
    const auto* decoded = audio.layouts.track(id);
    const auto* failure = audio.layouts.failure(id);
    if (failure) audio.failed = true;
    const Params source(core, "audio-params"), output(core, "audio-out-params");
    if (!failure && source.rate > 0 && !source.layout.empty()) { audio.decoded_layout = source.layout; audio.decoded_rate = source.rate; }
    if (!failure && (source.rate <= 0 || source.count <= 0 || output.count <= 0 || output.layout.empty())) return;
    const auto input = quest::audio::input_layout(decoded, source.layout,
        property(core, "current-tracks/audio/thru-order"), property(core, "current-tracks/audio/demux-channels"));
    const auto codec = property(core, "audio-codec-name");
    // A demuxed track alone cannot prove that a playable audio frame reached the AO.
    if (!audio.loaded && !failure) {
        // Seeking at an Ogg page boundary without preroll can make Vorbis
        // timestamps jump backwards even after an exact seek has completed.
        if (codec == "vorbis" && property(core, "file-format") == "ogg")
            mpv_set_property_string(core, "hr-seek-demuxer-offset", "1");
        audio.loaded = true;
    }
    if (audio.ended && !audio.format_fields.empty() && !failure) return;
    const bool in_room = audio.room && audio.room->state().renders; // It takes every channel and leaves two for the ears.
    audio.format_fields = ",\"codec\":" + quest::json_quote(codec) +
        ",\"channels\":" + quest::json_quote(in_room ? "stereo" : output.layout) + // existing probe and diagnostics
        ",\"sample_rate\":" + std::to_string(source.rate) +
        ",\"input_channels\":" + std::to_string(decoded && decoded->field() ? decoded->channels : source.count) +
        ",\"output_channels\":" + std::to_string(in_room ? 2 : output.count) +
        ",\"input_layout\":" + quest::json_quote(input) +
        ",\"layout_status\":" + quest::json_quote(decoded ? decoded->status : "") +
        ",\"audio_failure\":" + audio.layouts.failure_json(id);
}
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_BackgroundAudioNative_open(JNIEnv* env, jclass, jobject context, jstring path, jboolean probe, jstring tls_ca_file, jstring proxy) {
    try {
        quest_mpv_initialize_android(env, context);
        auto audio = std::make_unique<Audio>(); audio->core = mpv_create();
        if (!audio->core || !path) return 0;
        auto option = [&](const char* name, const char* value) { check(mpv_set_option_string(audio->core, name, value)); };
        option("config", "no"); option("load-scripts", "no"); option("terminal", "no");
        option("vid", "no"); option("sid", "no"); option("audio-display", "no");
        quest::audio::stereo_output(option);
        option("audio-spdif", "");
        option("ao", probe ? "null" : "aaudio"); option("volume", "0");
        option("pause", "yes"); option("idle", "yes"); option("keep-open", "no");
        option("cache", "no"); option("demuxer-max-bytes", "4MiB");
        option("demuxer-readahead-secs", "1"); option("ytdl", "no");
        const auto http_proxy = quest::proxy_text(env, proxy);
        if (!http_proxy.empty()) option("http-proxy", http_proxy.c_str());
        option("network-timeout", "10"); option("tls-verify", "yes");
        if (tls_ca_file) {
            const char* ca = env->GetStringUTFChars(tls_ca_file, nullptr);
            if (!ca) return 0;
            const std::string ca_path(ca); env->ReleaseStringUTFChars(tls_ca_file, ca);
            if (!ca_path.empty()) option("tls-ca-file", ca_path.c_str());
        }
        check(mpv_request_log_messages(audio->core, "info"));
        check(mpv_initialize(audio->core));
        audio->capture_owner = quest::live::source_open(audio->core);
        // The output asks the room what to do with each layout, so mpv must not mix it down before.
        if (!probe && property(audio->core, "audio-channels") == "stereo") audio->room = quest::audio::RoomOutputs::open(audio->capture_owner, quest::audio::music_turn);
        if (audio->room) check(mpv_set_property_string(audio->core, "audio-channels", "auto"));
        audio->surround.attach(audio->room);
        const char* raw = env->GetStringUTFChars(path, nullptr);
        if (!raw) return 0;
        std::string source(raw); env->ReleaseStringUTFChars(path, raw);
        const char* command[] = {"loadfile", source.c_str(), nullptr};
        check(mpv_command(audio->core, command));
        return reinterpret_cast<jlong>(audio.release());
    } catch (...) { return 0; }
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_BackgroundAudioNative_status(JNIEnv* env, jclass, jlong handle) {
    auto* audio = reinterpret_cast<Audio*>(handle);
    if (!audio) return env->NewStringUTF("{\"state\":\"failed\"}");
    bool refresh = false;
    for (int i = 0; i < 64; ++i) {
        const auto* event = mpv_wait_event(audio->core, 0);
        if (!event || event->event_id == MPV_EVENT_NONE) break;
        if (event->event_id == MPV_EVENT_AUDIO_RECONFIG) { refresh = true; audio->surround.invalidate(); }
        if (event->event_id == MPV_EVENT_SEEK) audio->surround.invalidate();
        if (event->event_id == MPV_EVENT_LOG_MESSAGE) {
            const auto* log = static_cast<const mpv_event_log_message*>(event->data);
            if (audio->layouts.observe(log->prefix, log->text)) refresh = true;
        }
        if (event->event_id == MPV_EVENT_END_FILE) {
            const auto* end = static_cast<const mpv_event_end_file*>(event->data);
            audio->ended = end->reason == MPV_END_FILE_REASON_EOF;
            audio->failed |= !audio->ended || !audio->loaded || end->error < 0;
        }
    }
    if (refresh) update_format(*audio);
    if (audio->loaded && !audio->ended && !audio->failed) audio->update_surround();
    audio->duration = number(audio->core, "duration", audio->duration);
    audio->position = number(audio->core, "time-pos", audio->position);
    // On natural EOF mpv can close the AO while the last status read waits
    // for queued samples to play. time-pos is then unavailable and would leave
    // the progress bar parked at the beginning of the final output buffer.
    if (audio->ended && !audio->failed && audio->duration > 0)
        audio->position = audio->duration;
    int seekable = 0;
    mpv_get_property(audio->core, "seekable", MPV_FORMAT_FLAG, &seekable);
    const auto state = audio->failed ? "failed" : audio->ended ? "ended" : audio->loaded ? "ready" : "loading";
    std::string json = "{\"state\":\"" + std::string(state) + "\",\"position\":" + std::to_string(audio->position) +
        ",\"duration\":" + std::to_string(audio->duration) + ",\"seekable\":" + (seekable ? "true" : "false") +
        ",\"surround_active\":" + (audio->surround.active() ? "true" : "false") + ",\"surround_error\":" + quest::json_quote(audio->surround.error) +
        audio->format_fields + "}";
    return env->NewStringUTF(json.c_str());
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_BackgroundAudioNative_control(JNIEnv*, jclass, jlong handle, jboolean playing, jdouble volume, jdouble seek) {
    auto* audio = reinterpret_cast<Audio*>(handle);
    if (!audio || !std::isfinite(volume) || volume < 0 || volume > 100 || !std::isfinite(seek)) return false;
    try {
        check(mpv_set_property(audio->core, "volume", MPV_FORMAT_DOUBLE, &volume));
        if (seek >= 0) {
            const auto position = std::to_string(seek);
            const char* command[] = {"seek", position.c_str(), "absolute+exact", nullptr};
            check(mpv_command(audio->core, command)); audio->position = seek;
        }
        audio->playing = playing;
        int pause = playing ? 0 : 1; check(mpv_set_property(audio->core, "pause", MPV_FORMAT_FLAG, &pause));
        return true;
    } catch (...) { return false; }
}
// Kept until the decoder has said what the song is; a stereo song never sees the filter.
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_BackgroundAudioNative_surround(JNIEnv* env, jclass, jlong handle, jstring place, jstring folder) {
    auto* audio = reinterpret_cast<Audio*>(handle);
    if (!audio) return;
    auto text = [&](jstring value) {
        const char* chars = value ? env->GetStringUTFChars(value, nullptr) : nullptr;
        std::string result = chars ? chars : "";
        if (chars) env->ReleaseStringUTFChars(value, chars);
        return result;
    };
    audio->surround_place = text(place); audio->ears_folder = text(folder); audio->surround_asked = true;
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_BackgroundAudioNative_close(JNIEnv*, jclass, jlong handle) {
    delete reinterpret_cast<Audio*>(handle);
}
