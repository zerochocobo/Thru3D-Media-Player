"""Read ahead on a separate thread, hold the clock while a source catches up, let sound run early.

Applied after every other overlay. The functions it replaces are listed in pcvr_demux.inc.
"""
from pathlib import Path
import shutil


def cut(src, name, start, end, new):
    """Swap one whole stretch. Both borders must be unique; the end border stays."""
    path = src / name
    text = path.read_text(encoding="utf-8")
    if text.count(start) != 1:
        raise ValueError(f"Review {name}: {start!r}")
    a = text.index(start)
    b = text.index(end, a)
    path.write_text(text[:a] + new + text[b:], encoding="utf-8", newline="\n")


def apply(src, patch):
    shutil.copyfile(Path(__file__).with_name("pcvr_demux.inc"), src / "pcvr_demux.inc")
    patch(src, "video_decoder.h", [
        ("#include <thread>\n", "#include <thread>\n#include <array>\n#include <chrono>\n#include <cmath>\n#include <condition_variable>\n"),
        ("    bool stopping() { return thread_abort.is_set(); }", """    bool stopping() { return thread_abort.is_set() || superseded() || demux.stop; }
    // Matroska reads its index once, at the first jump, and never again when that is broken off.
    bool superseded() const { return demux.pending && !demux.indexing; }
    // What the main thread is playing, and how much earlier than the picture its sound is taken.
    std::atomic<double> clock_ms{0.0}, lead_ms{0.0}, cue_lead_ms{0.0};
    struct Buffer { double ahead_ms = 0.0; bool dry = false, enough = false, idle = false, ended = false, live = false; int error = 0, status = 0; int64_t received = 0; String refusal; };
    Buffer buffered();
    void wake() { demux.data.notify_one(); }
    // For the jump asked for next, and where it really began (nan: at its very target).
    void near_key(int kind) { approach = kind; approach_id = next_seek_id + 1; }
    double landing();
    int http_status() const { return remote ? remote->status() : 0; }
    // A share or a server: read far ahead and wait for it to come back.
    bool distant = false;
    // Neither the graphics card nor the processor decodes this film.
    std::atomic<bool> broken{false}, plain_dolby{false};"""),
        ("    std::unique_ptr<PcvrReader> remote, side_remote;", """    std::unique_ptr<PcvrReader> remote, side_remote;
    struct Packet { AVPacket *data; int64_t epoch; double at; const AVStream *stream; };
    struct Demux {
        std::mutex lock;
        std::condition_variable room, data;
        std::deque<Packet> video, audio, pictures;
        int64_t bytes = 0, received = 0, epoch = 0;
        double head = -INFINITY, audio_head = -INFINITY, target = 0.0;
        bool eof = false, failed = false, reading = false, idle = false;
        std::atomic<bool> pending{false}, stop{false}, indexing{false};
        bool indexed = false;
        // A jump in speed mode begins at a key picture: 1 the one before the target, 2 the one after it.
        int rough = 0;
        double landed = 0.0;
        int64_t landed_id = -1;
        int error = 0;
        String refusal; // the source's own word for its last refusal
        void clear();
    } demux;
    std::atomic<bool> exhausted{false}, demux_over{false};
    uint64_t file_length = 0;
    int patient(PcvrReader *reader, uint8_t *buffer, int size);
    void _break_read();
    std::thread demux_thread;
    AVPacket *held_video = nullptr, *held_audio = nullptr;
    bool drained = false;
    double skipped_at = -INFINITY;
    int silent_packets = 0, bad_packets = 0;
    std::chrono::steady_clock::time_point cues_at{};
    double origin_ms() const;
    double side_start_ms = 0; // of a sound file kept beside the film
    double sound_origin_ms() const;
    bool _demux_full() const;
    bool _demux_seek(double target, double back = 0.0);
    void _demux_run();
    void _demux_request(double target, int64_t id);
    bool _demux_ahead(double target);
    std::atomic<int> approach{0};
    std::atomic<int64_t> approach_id{-1};
    void _demux_stop();
    AVPacket *_demux_take(std::deque<Packet> &queue, double until, int64_t *label, const AVStream **stream = nullptr);
    bool _demux_skip(double shown, double now);
    bool _decode_step(AVFrame *frame);
    void _bad_video(int error);
    void _fall_back();
    void _resume_decoding();"""),
        ("    void _decode_next_frame(AVPacket *p_packet, AVFrame *p_receive_frame);\n", ""),
    ])
    cut(src, "video_decoder.cpp", "void VideoDecoder::_thread_func(void *userdata) {", '\n#include "pcvr_compose.inc"', '#include "pcvr_demux.inc"\n')
    cut(src, "video_decoder.cpp", "void VideoDecoder::_decode_next_frame(", "int VideoDecoder::_send_packet(", "")
    cut(src, "video_decoder.cpp", "    int result = -1;\n    // Use the VTS address", "    // No need to seek the audio stream separately", """    av_packet_free(&held_video);
    av_packet_free(&held_audio);
    drained = false;
    silent_packets = bad_packets = 0;
    skipped_at = p_target_timestamp;
    _demux_request(p_target_timestamp, id);
""")
    patch(src, "video_decoder.cpp", [
        ("    if (decoder->remote) return decoder->remote->read(p_buf, p_buf_size);\n    uint64_t read_bytes = decoder->video_file->get_buffer(p_buf, p_buf_size);\n    return read_bytes != 0 ? read_bytes : AVERROR_EOF;",
         """    if (decoder->remote) return decoder->patient(decoder->remote.get(), p_buf, p_buf_size);
    if (decoder->distant) return decoder->patient(nullptr, p_buf, p_buf_size);
    uint64_t read_bytes = decoder->video_file->get_buffer(p_buf, p_buf_size);
    // A drive that was pulled out is not the end of the film.
    return read_bytes != 0 ? read_bytes : decoder->video_file->get_position() < decoder->file_length ? AVERROR(EIO) : AVERROR_EOF;"""),
        ("    const int context_buffer_size = remote ? 262144 : 4096;", """    const bool live = remote && remote->live(); // not a source that may be slow
    distant = (remote && !live) || !web_playlist.is_empty() || pcvr_on_share(video_file);
    if (!remote && video_file.is_valid()) file_length = video_file->get_length();
    const int context_buffer_size = live ? 32768 : distant ? 262144 : 65536;"""),
        ("    format_context->pb = io_context;", """    format_context->pb = io_context;
    if (live) {
        // A menu may show one picture and then wait. Its headers have to do with that.
        io_context->seekable = 0;
        format_context->probesize = 4 << 20;
        format_context->max_analyze_duration = AV_TIME_BASE;
    }"""),
        ('#include "pcvr_web.inc"\n', """#include "pcvr_web.inc"

extern "C" __declspec(dllimport) unsigned int __stdcall GetDriveTypeW(const wchar_t *);
extern "C" __declspec(dllimport) int __stdcall CancelSynchronousIo(void *);
static bool pcvr_on_share(const Ref<FileAccess> &file) {
    if (file.is_null()) return false;
    const String path = file->get_path_absolute().replace("\\\\", "/");
    if (path.begins_with("//")) return !path.begins_with("//?/") || path.begins_with("//?/UNC/");
    if (path.length() < 2 || path[1] != ':') return false;
    const wchar_t root[] = {wchar_t(path[0]), L':', L'\\\\', 0};
    return GetDriveTypeW(root) == 4; // DRIVE_REMOTE
}
"""),
        ("""        if (!open_side()) video_stream = audio_stream = nullptr;
    }
}
""", """        if (!open_side()) video_stream = audio_stream = nullptr;
    }
    // Unused tracks would fill the queues and, in a playlist, be downloaded too.
    for (unsigned i = 0; video_stream && i < format_context->nb_streams; ++i) {
        AVStream *s = format_context->streams[i];
        if (s != video_stream && (side || s != audio_stream) && s->codecpar->codec_type != AVMEDIA_TYPE_SUBTITLE)
            s->discard = AVDISCARD_ALL;
    }
}
"""),
        ("    thread = memnew(std::thread(_thread_func, this));", "    demux_thread = std::thread([this] { _demux_run(); demux_over = true; });\n    thread = memnew(std::thread(_thread_func, this));"),
        ("        thread_abort.set_to(true);\n", "        thread_abort.set_to(true);\n        _demux_stop();\n"),
        ("    last_decoded_frame_time.set(p_time);\n    skip_current_outputs.set();", "    last_decoded_frame_time.set(p_time);\n    clock_ms = p_time;\n    skip_current_outputs.set();"),
        ("    decoder_commands.push(this, &VideoDecoder::recreate_codec_context);", "    decoder_commands.push(this, &VideoDecoder::_fall_back);"),
        ("""        UtilityFunctions::print(vformat("Failed to send avcodec packet: %s", ffmpeg_get_error_message(send_packet_result)));
        _try_disable_hw_decoding(send_packet_result);""", """        // One damaged packet says nothing about the decoder. A run of them does.
        if (++bad_packets <= 3) UtilityFunctions::print(vformat("Failed to send avcodec packet: %s", ffmpeg_get_error_message(send_packet_result)));
        if (send_packet_result != AVERROR_INVALIDDATA || bad_packets >= 12) _try_disable_hw_decoding(send_packet_result);"""),
        ("        // use `best_effort_timestamp` as it can be more accurate if timestamps from the source file (pts) are broken.\n        // but some HW codecs don't set it in which case fallback to `pts`\n        int64_t frame_timestamp = p_received_frame->best_effort_timestamp != AV_NOPTS_VALUE ? p_received_frame->best_effort_timestamp : p_received_frame->pts;\n        double frame_time = (frame_timestamp",
         "        silent_packets = bad_packets = 0;\n        int64_t frame_timestamp = p_received_frame->best_effort_timestamp != AV_NOPTS_VALUE ? p_received_frame->best_effort_timestamp : p_received_frame->pts;\n        double frame_time = (frame_timestamp"),
        ("            if (decoded_audio_frames.size() < 512) decoded_audio_frames.push_back(audio_frame);", "            if (decoded_audio_frames.size() < 65536) decoded_audio_frames.push_back(audio_frame);"),
        ("    if (cues.size() >= 256) cues.pop_front();", "    if (cues.size() >= 4096) cues.pop_front();"),
        ("        if (!cues_dirty) return;\n", """        const auto now = std::chrono::steady_clock::now();
        if (!cues_dirty || (!cues.empty() && now - cues_at < std::chrono::milliseconds(150))) return;
        cues_at = now;
        while (!cues.empty() && cues.front().end < clock_ms.load() - 60000.0) cues.pop_front();
"""),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("    bool primed = false, network = false;", """    bool primed = false, network = false;
    // Out of data: the clock and the sound wait with the picture.
    bool holding = false;
    std::chrono::steady_clock::time_point cache_at{};
    void publish_cache();
public:
    // The player stops updating a paused stream. Reading goes on.
    void publish();
private:"""),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("        return pending->prime(gpu);", "        const bool ready = pending->prime(gpu);\n        open_status = pending->http_status();\n        return ready;"),
        ('pb->load(fa, int(get_meta("pcvr_audio", -1)), ready)', '(playback_id = pb->get_instance_id(), pb->load(fa, int(get_meta("pcvr_audio", -1)), ready))'),
        ("    bool supports_gpu() {", "    uint64_t playback_id = 0;\n    void publish() {\n        auto *running = Object::cast_to<VideoStreamFFmpegPlayback>(ObjectDB::get_instance(playback_id));\n        if (running) running->publish();\n    }\n    int open_status = 0;\n    int get_open_status() { return open_status; }\n    bool supports_gpu() {"),
        ('        ClassDB::bind_method(D_METHOD("supports_gpu")', '        ClassDB::bind_method(D_METHOD("get_open_status"), &VideoStreamFFmpeg::get_open_status);\n        ClassDB::bind_method(D_METHOD("publish"), &VideoStreamFFmpeg::publish);\n        ClassDB::bind_method(D_METHOD("supports_gpu")'),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        ("void VideoStreamFFmpegPlayback::_update(double p_delta) {\n", """void VideoStreamFFmpegPlayback::publish_cache() {
    const auto state = decoder->buffered();
    if (just_seeked || !playing) holding = false;
    else if (holding) holding = !state.enough && !(state.live && !available_frames.is_empty());
    else holding = state.dry && available_frames.is_empty();
    const auto now = std::chrono::steady_clock::now();
    if (holding == bool(texture->get_meta("pcvr_holding", false)) && decoder->broken == bool(texture->get_meta("pcvr_undecodable", false)) && now - cache_at < std::chrono::milliseconds(250)) return;
    cache_at = now;
    texture->set_meta("pcvr_holding", holding);
    texture->set_meta("pcvr_distant", decoder->distant);
    texture->set_meta("pcvr_ahead_ms", state.ahead_ms);
    texture->set_meta("pcvr_received", state.received);
    texture->set_meta("pcvr_read_idle", state.idle);
    texture->set_meta("pcvr_read_error", state.error);
    texture->set_meta("pcvr_read_status", state.status);
    texture->set_meta("pcvr_read_refusal", state.refusal);
    texture->set_meta("pcvr_undecodable", bool(decoder->broken));
    if (decoder->plain_dolby) texture->set_meta("pcvr_plain_dolby", true);
}

void VideoStreamFFmpegPlayback::publish() {
    if (texture.is_null() || decoder.is_null()) return;
    publish_cache();
    decoder->publish_cues(texture);
    decoder->publish_bitmap(texture, playback_position);
}

void VideoStreamFFmpegPlayback::_update(double p_delta) {
    if (texture.is_valid() && decoder.is_valid()) publish_cache();
"""),
        ("    if (!just_seeked) playback_position += p_delta * 1000.0f;", """    if (just_seeked) {
        const double at = decoder->landing();
        if (std::isfinite(at)) playback_position = at;
    }
    if (!just_seeked && !holding) playback_position += p_delta * 1000.0f;
    decoder->clock_ms = playback_position;"""),
        ("    if (available_audio_frames.size() < 1024 && ", "    if ("),
        ("void VideoStreamFFmpegPlayback::_seek(double p_time) {\n", """void VideoStreamFFmpegPlayback::_seek(double p_time) {
    if (texture.is_valid() && texture->has_meta("pcvr_near_key")) {
        decoder->near_key(texture->get_meta("pcvr_near_key"));
        texture->remove_meta("pcvr_near_key");
    }
"""),
        ("available_frames.size() == 0 && decoder->get_decoded_frames(false).is_empty() && !just_seeked) {",
         """available_frames.size() == 0 && decoder->get_decoded_frames(false).is_empty() && !just_seeked &&
            // Sound may run longer than the picture. A broken stamp must not hold the end.
            (available_audio_frames.is_empty() || Math::abs(available_audio_frames.front()->get()->get_time() - playback_position) > 12000.0)) {"""),
        ("            available_frames.push_back(frame);\n        }\n    }\n\n    if (decoder->get_decoded_audio",
         "            available_frames.push_back(frame);\n        }\n        decoder->wake();\n    }\n\n    if (decoder->get_decoded_audio"),
        ("""        UtilityFunctions::print(vformat("Video too far out of sync (%.2f), seeking to %.2f", peek_frame->get_time(), playback_position));
        seek_into_sync();""", """        // Every queued frame belongs to the current position, so reading again gives the same one.
        // Late: the decoder cannot keep up, or the stamps jumped back. Early: a still picture, or
        // a splice. Wait out a still for ten seconds or while its sound plays, else go there.
        const double at = peek_frame->get_time();
        const bool sounding = !available_audio_frames.is_empty() && available_audio_frames.front()->get()->get_time() < at - 1000.0;
        if (at < playback_position || (at - playback_position > 10000.0 && !sounding)) {
            UtilityFunctions::print(vformat("Clock moved from %.2f to the picture at %.2f", playback_position, at));
            playback_position = at;
            decoder->clock_ms = at;
        }"""),
        ("    const double delay_ms = offset > 0.0 && offset <= 10000.0 ? offset : 0.0;", "    const double delay_ms = Math::abs(offset) <= 10000.0 ? offset : 0.0;\n    decoder->lead_ms = -delay_ms;\n    decoder->cue_lead_ms = CLAMP(double(texture->get_meta(\"pcvr_cue_lead\", 0.0)), 0.0, 60000.0);"),
    ])
