"""PC-only WinHTTP AVIO and Windows account storage. Patch the verified copy, never upstream."""
from pathlib import Path
import shutil
import layered


def apply(src, patch):
    layered.apply(src)
    for name in ("pcvr_io.h", "pcvr_io.cpp", "pcvr_browser.cpp", "pcvr_voice.h", "pcvr_identity.h", "pcvr_recycle.h", "pcvr_tree.h", "pcvr_live.h", "pcvr_music.h", "pcvr_ears.h", "pcvr_feed.h", "pcvr_web.inc"):
        shutil.copyfile(Path(__file__).with_name(name), src / name)
    patch(src, "register_types.cpp", [
        ('#include "register_types.h"', '#include "register_types.h"\n#include "pcvr_io.h"\n#include "pcvr_live.h"\n#include "pcvr_music.h"\n#include "pcvr_ears.h"\n#include "pcvr_feed.h"'),
        ("GDREGISTER_CLASS(VideoStreamFFmpeg);", "GDREGISTER_CLASS(PcvrEarsPart);\n    GDREGISTER_CLASS(PcvrEars);\n    GDREGISTER_CLASS(PcvrMusicPlayback);\n    GDREGISTER_CLASS(PcvrMusicStream);\n    GDREGISTER_CLASS(PcvrStorage);\n    GDREGISTER_CLASS(PcvrFeed);\n    GDREGISTER_CLASS(PcvrSource);\n    GDREGISTER_CLASS(PcvrLivePlayback);\n    GDREGISTER_CLASS(PcvrLiveStream);\n    GDREGISTER_CLASS(VideoStreamFFmpeg);"),
    ])
    patch(src, "video_decoder.h", [
        ("double get_duration() const;", """double get_duration() const;
    int64_t dvd_interval_ms = 0;
    godot::PackedInt64Array dvd_offsets;"""),
        ('#include "pcvr_gpu.h"', '#include "pcvr_gpu.h"\n#include "pcvr_io.h"'),
        ("Ref<FileAccess> video_file;", "Ref<FileAccess> video_file;\n    std::unique_ptr<PcvrReader> remote;"),
        ("p_file, int audio);", "p_file, int audio, String url, String headers, String proxy);"),
    ])
    patch(src, "video_decoder.cpp", [
        ("format_context->pb = io_context;", """format_context->pb = io_context;
    // The parent owns the authenticated or anonymous WinHTTP stream.
    // Never let a remote demuxer open a second URL or a local path.
    if (remote) {
        format_context->io_open = [](AVFormatContext*, AVIOContext**, const char*, int, AVDictionary**) -> int {
            return AVERROR(EACCES);
        };
    }"""),
        ("uint64_t read_bytes = decoder->video_file", """if (decoder->remote) return decoder->remote->read(p_buf, p_buf_size);
    uint64_t read_bytes = decoder->video_file"""),
        ("switch (p_whence) {", """if (decoder->remote) return decoder->remote->seek(p_offset, p_whence);
    switch (p_whence) {"""),
        ("const int context_buffer_size = 4096;", "const int context_buffer_size = remote ? 262144 : 4096;"),
        ("p_file, int audio) : preferred_audio(audio) {", """p_file, int audio, String url, String headers, String proxy) : preferred_audio(audio) {
    if (!url.is_empty()) remote.reset(new PcvrReader(url, headers, proxy));"""),
    ])
    patch(src, "video_decoder.h", [
        ("void start_decoding();", """void start_decoding();
    bool prime(bool gpu) {
        interop = gpu && OS::get_singleton()->get_environment("THRU3D_PCVR_TRANSFER") != "cpu";
        prepare_decoding();
        return video_stream && recreate_codec_context() == OK;
    }"""),
        ('#include "pcvr_io.h"', '#include "pcvr_io.h"\n#include <godot_cpp/classes/os.hpp>'),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("p_file_access, int audio);", "p_file_access, int audio, Ref<VideoDecoder> prepared);"),
        ("int wait_for_target = 3;", "int wait_for_target = 3;\n    bool primed = false, network = false;"),
        ("""    Ref<VideoStreamPlayback> _instantiate_playback() override {
        Ref<FileAccess> fa = FileAccess::open(get_file(), FileAccess::READ);
        if (!fa.is_valid()) {""", """    Ref<VideoDecoder> pending;
    bool supports_gpu() { return PcvrGpu::supported(); }
    // One worker owns this new resource until it hands it to the main thread.
    bool prepare_source(String path, String url, String headers, int audio, bool gpu, String proxy) {
        Ref<FileAccess> fa;
        if (url.is_empty()) {
            fa = FileAccess::open(path, FileAccess::READ);
            if (!fa.is_valid()) return false;
        }
        pending = Ref<VideoDecoder>(memnew(VideoDecoder(fa, audio, url, headers, proxy)));
        if (has_meta("pcvr_dvd_map") && has_meta("pcvr_dvd_interval")) {
            pending->dvd_offsets = get_meta("pcvr_dvd_map");
            pending->dvd_interval_ms = int64_t(get_meta("pcvr_dvd_interval"));
        }
        pending->choose_sound = get_meta("pcvr_choose_sound", Callable());
        return pending->prime(gpu);
    }
    Ref<VideoStreamPlayback> _instantiate_playback() override {
        Ref<VideoDecoder> ready = pending;
        pending.unref();
        Ref<FileAccess> fa;
        if (ready.is_null()) fa = FileAccess::open(get_file(), FileAccess::READ);
        if (ready.is_null() && !fa.is_valid()) {"""),
        ('pb->load(fa, int(get_meta("pcvr_audio", -1)))',
         'pb->load(fa, int(get_meta("pcvr_audio", -1)), ready)'),
        ("""GDCLASS(VideoStreamFFmpeg, VideoStream);

protected:
    static void _bind_methods(){};""", """GDCLASS(VideoStreamFFmpeg, VideoStream);

protected:
    static void _bind_methods(){
        ClassDB::bind_method(D_METHOD("supports_gpu"), &VideoStreamFFmpeg::supports_gpu);
        ClassDB::bind_method(D_METHOD("prepare_source", "path", "url", "headers", "audio", "gpu", "proxy"), &VideoStreamFFmpeg::prepare_source, DEFVAL(String()));
    }"""),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        ("p_file_access, int audio) {", "p_file_access, int audio, Ref<VideoDecoder> prepared) {"),
        ("decoder = Ref<VideoDecoder>(memnew(VideoDecoder(p_file_access, audio)));",
         """network = primed = prepared.is_valid();
    decoder = network ? prepared : Ref<VideoDecoder>(memnew(VideoDecoder(p_file_access, audio, String(), String(), String())));"""),
        ("    clear();\n    playback_position = 0.0f;\n    decoder->seek(playback_position, true);", """    if (!primed) {
        clear();
        decoder->seek(0.0, !network);
    }
    primed = false;
    playback_position = 0.0f;"""),
        ("        decoder->seek(playback_position, true);", "        if (!network) decoder->seek(playback_position, true);"),
    ])
    web(src, patch)


def web(src, patch):
    """A page's stream: loopback playlists and a separate audio file (pcvr_web.inc)."""
    patch(src, "video_decoder.h", [
        ("    std::unique_ptr<PcvrReader> remote;", """    std::unique_ptr<PcvrReader> remote, side_remote;
    AVFormatContext *side = nullptr;
    AVIOContext *side_io = nullptr;
    AVPacket *held[2] = {nullptr, nullptr};
    bool ended[2] = {false, false};
    static constexpr int SIDE_AUDIO = 1 << 20; // never an index of the main file
    AVDictionary *web_options(AVFormatContext *context);
    bool playlist = false;                // finished, and on one clock throughout
    std::vector<double> parts;            // where each part begins, in ms. Empty for a list of lists.
    int64_t part_first = AV_NOPTS_VALUE;  // the clock of the first packet, which FFmpeg counts the parts from
    const AVStream *part_stream = nullptr; // its stream
    void read_parts(const String &url);
    bool part_seek(double target_ms, double back_ms);
    void note_part(const AVPacket *packet);
    bool open_side();
    bool side_sound_ready();
    int read_packet(AVPacket *packet);
    void seek_side(double target_ms);
    void close_side();
    bool is_audio(const AVPacket *packet) const {
        return audio_stream && packet->stream_index == (side ? SIDE_AUDIO : audio_stream->index);
    }"""),
        ("    int64_t dvd_interval_ms = 0;", """    String web_audio, web_playlist;
    bool web_audio_playlist = false;
    std::string web_root;
    int (*web_default_open)(AVFormatContext *, AVIOContext **, const char *, int, AVDictionary **) = nullptr;
    bool stopping() { return thread_abort.is_set(); }
    int64_t dvd_interval_ms = 0;"""),
    ])
    patch(src, "video_decoder.cpp", [
        ("int VideoDecoder::_read_packet_callback(", '#include "pcvr_web.inc"\n\nint VideoDecoder::_read_packet_callback('),
        ("    int open_input_res = avformat_open_input(&format_context, \"dummy\", nullptr, nullptr);", """    AVDictionary *options = nullptr;
    CharString name = String("dummy").utf8();
    if (!web_playlist.is_empty()) {
        web_root = pcvr_web_loopback(web_playlist);
        name = web_playlist.utf8();
        options = web_options(format_context);
        read_parts(web_playlist);
    }
    int open_input_res = avformat_open_input(&format_context, name.get_data(), nullptr, &options);
    av_dict_free(&options);"""),
        ("        duration = format_context->duration / (double)AV_TIME_BASE * 1000.0;\n",
         "        duration = format_context->duration == AV_NOPTS_VALUE ? 0.0 : format_context->duration / (double)AV_TIME_BASE * 1000.0;\n"),
        ("""        audio_time_base_in_seconds = audio_stream->time_base.num / (double)audio_stream->time_base.den;
    }
}

Error""", """        audio_time_base_in_seconds = audio_stream->time_base.num / (double)audio_stream->time_base.den;
    }
    if ((!web_audio.is_empty() || !sound_file.is_empty()) && !film) {
        if (web_audio_playlist) web_root = pcvr_web_loopback(web_audio);
        // Never play a chosen pair without its sound.
        if (!open_side()) video_stream = audio_stream = nullptr;
    }
}

Error"""),
        ("selected_audio = audio_stream->index + 1;", "selected_audio = (side ? int(format_context->nb_streams) : audio_stream->index) + 1;"),
        ("    // No need to seek the audio stream separately", "    seek_side(p_target_timestamp);\n    // No need to seek the audio stream separately"),
        ("read_frame_result = av_read_frame(format_context, p_packet);", "read_frame_result = read_packet(p_packet);"),
        ("        receive_cue(p_packet);", "        if (!side || p_packet->stream_index != SIDE_AUDIO) receive_cue(p_packet);"),
        ("p_packet->stream_index == video_stream->index || (audio_stream && p_packet->stream_index == audio_stream->index)",
         "p_packet->stream_index == video_stream->index || is_audio(p_packet)"),
        ("if (has_audio && p_packet->stream_index == audio_stream->index) {", "if (has_audio && is_audio(p_packet)) {"),
        ("} else if (p_packet && format_context->streams[p_packet->stream_index]->codecpar->codec_type == AVMEDIA_TYPE_VIDEO) {",
         "} else if (p_packet && p_codec_context == video_codec_context) {"),
        ("    if (format_context != nullptr && input_opened) {", "    close_side();\n    if (format_context != nullptr && input_opened) {"),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("        return pending->prime(gpu);", """        if (has_meta("pcvr_web")) {
            const Dictionary web = get_meta("pcvr_web");
            if (web.get("playlist", false)) pending->web_playlist = url;
            pending->web_audio = web.get("audio", String());
            pending->web_audio_playlist = web.get("audio_playlist", false);
        }
        return pending->prime(gpu);"""),
    ])
