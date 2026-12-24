"""Send files with two coded views through Thru3D-Stereo.dll. Applied after demux.py.

Everything else keeps the player's own FFmpeg: a file reaches the library only when its
headers show a second view, or when the caller asked for one.
"""
from pathlib import Path
import shutil


def apply(src, patch):
    for name in ("pcvr_stereo.h", "pcvr_stereo.cpp", "pcvr_stereo.inc", "stereo_api.h"):
        shutil.copyfile(Path(__file__).with_name(name), src / name)
    patch(src, "video_decoder.h", [
        ('#include "pcvr_io.h"', '#include "pcvr_io.h"\n#include "pcvr_stereo.h"'),
        ("    void _resume_decoding();", """    void _resume_decoding();
    // Two views paired by the library, or one view of a disc that it only reads.
    std::unique_ptr<PcvrStereo> stereo, title;
    double paced_at = 0, late_ms = 0, paced_ms = 0;
    bool hurried = false;
    std::chrono::steady_clock::time_point paced_from{};
    bool open_stereo();
    void _flush_video();
    void _note_pace(double now, double behind);"""),
        ("    int64_t dvd_interval_ms = 0;", """    int64_t dvd_interval_ms = 0;
    // What the caller wants (PcvrStereo::Request), and why two views stayed closed.
    int stereo_request = 0, stereo_playlist = -1;
    String stereo_refusal;
    // Pictures say they alternate between the eyes. The paired route broke down or fell behind.
    std::atomic<bool> alternating{false}, stereo_broken{false}, stereo_slow{false};
    Dictionary stereo_report() const;"""),
    ])
    path = src / "video_decoder.cpp"
    text = path.read_text(encoding="utf-8")
    start = text.index("    int open_input_res = avformat_open_input(&format_context, name.get_data()")
    end = text.index("    int stream_index = av_find_best_stream(format_context, AVMEDIA_TYPE_VIDEO")
    ordinary = text[start:end]
    if ordinary.count("ERR_FAIL_COND_MSG") != 2 or ordinary.count("avformat_find_stream_info") != 1:
        raise ValueError("Review the ordinary open")
    patch(src, "video_decoder.cpp", [
        (ordinary, """    if (stereo_request >= PcvrStereo::LEFT && !open_stereo() &&
            (stereo_request == PcvrStereo::DISC || stereo_request == PcvrStereo::TITLE)) {
        open_error = AVERROR_INVALIDDATA;
        avformat_free_context(format_context);
        format_context = nullptr;
        return;
    }
    if (!stereo && !title) {
""" + ordinary.rstrip() + """
        if (stereo_request == PcvrStereo::AUTO && web_playlist.is_empty() && web_audio.is_empty() && dvd_offsets.is_empty() &&
                PcvrStereo::candidate(format_context)) open_stereo();
    }

"""),
        ("    int stream_index = av_find_best_stream(format_context, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);",
         "    int stream_index = stereo ? stereo->video() : av_find_best_stream(format_context, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);"),
        # The same film through another route can number its tracks differently: -10 is its first sound track.
        ("            if (preferred_audio == int(i + 1)) audio_stream_index = i;",
         "            if (preferred_audio == int(i + 1) || preferred_audio == -10 - sound_tracks++ || preferred_audio == -1000 - s->id) audio_stream_index = i;"),
        ("    for (unsigned i = 0; i < format_context->nb_streams; ++i) {\n        AVStream *s = format_context->streams[i];\n        const auto *params = s->codecpar;\n        const bool audio =",
         "    int sound_tracks = 0;\n    for (unsigned i = 0; i < format_context->nb_streams; ++i) {\n        AVStream *s = format_context->streams[i];\n        const auto *params = s->codecpar;\n        const bool audio ="),
        ("    Vector<AvailableDecoderInfo> available_video_decoders = get_available_video_decoders(format_context->iformat, codec_params.codec_id, target_hw_decoders);",
         """    Vector<AvailableDecoderInfo> available_video_decoders;
    if (!stereo) available_video_decoders = get_available_video_decoders(format_context->iformat, codec_params.codec_id, target_hw_decoders);
    else if (!video_codec_context) video_codec_context = stereo->placeholder(video_stream);"""),
        ("ERR_FAIL_COND_V_MSG(available_video_decoders.size() == 0,", "ERR_FAIL_COND_V_MSG(!stereo && available_video_decoders.size() == 0,"),
        ("    avcodec_flush_buffers(video_codec_context);", "    _flush_video();"),
        ('#include "pcvr_demux.inc"\n', '#include "pcvr_demux.inc"\n#include "pcvr_stereo.inc"\n'),
        ("        send_packet_result = avcodec_send_packet(p_codec_context, p_packet);",
         "        send_packet_result = stereo && p_codec_context == video_codec_context ? stereo->send(p_packet) : avcodec_send_packet(p_codec_context, p_packet);"),
        ("        if (send_packet_result != AVERROR_INVALIDDATA || bad_packets >= 12) _try_disable_hw_decoding(send_packet_result);",
         """        if (send_packet_result != AVERROR_INVALIDDATA || bad_packets >= 12) _try_disable_hw_decoding(send_packet_result);
        if (stereo && bad_packets >= 12) stereo_broken = true;"""),
        ("        int receive_frame_result = avcodec_receive_frame(video_codec_context, p_received_frame);",
         """        int receive_frame_result = stereo ? stereo->receive(p_received_frame) : avcodec_receive_frame(video_codec_context, p_received_frame);
        if (stereo && receive_frame_result < 0 && receive_frame_result != AVERROR(EAGAIN) && receive_frame_result != AVERROR_EOF)
            stereo_broken = true;"""),
        ("        Ref<FFmpegFrame> frame;\n        const bool from_d3d11 =", """        if (!stereo && !alternating) {
            const AVFrameSideData *packing = av_frame_get_side_data(p_received_frame, AV_FRAME_DATA_STEREO3D);
            if (packing && reinterpret_cast<const AVStereo3D *>(packing->data)->type == AV_STEREO3D_FRAMESEQUENCE) alternating = true;
        }
        if (stereo && interop) stereo->upload(p_received_frame);
        Ref<FFmpegFrame> frame;
        const bool from_d3d11 ="""),
        ("                decoded->d3d11 = true;", "                decoded->d3d11 = !stereo;"),
        ("            decoded->d3d11 = from_d3d11;", "            decoded->d3d11 = from_d3d11 && !stereo;"),
        ("    if (sws_context != nullptr) {\n        sws_freeContext(sws_context);", "    stereo.reset();\n    title.reset();\n    if (sws_context != nullptr) {\n        sws_freeContext(sws_context);"),
    ])
    patch(src, "pcvr_demux.inc", [
        ('demux.indexing = distant && !demux.indexed && String(format_context->iformat->name).begins_with("matroska");',
         'demux.indexing = distant && !demux.indexed && String(stereo ? stereo->details().container : format_context->iformat->name).begins_with("matroska");'),
        ("        avcodec_flush_buffers(video_codec_context);", "        _flush_video();"),
        ("    const bool slow = behind < 2500.0;", "    const bool slow = behind < 2500.0;\n    _note_pace(now, behind);"),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("    Error load(Ref<FileAccess> p_file_access,", "    int stereo_request = 0;\n    Error load(Ref<FileAccess> p_file_access,"),
        ("        pb.instantiate();", '        pb.instantiate();\n        pb->stereo_request = int(get_meta("pcvr_stereo", 0));'),
        ("        const bool ready = pending->prime(gpu);", """        pending->stereo_request = int(get_meta("pcvr_stereo", 0));
        pending->stereo_playlist = int(get_meta("pcvr_playlist", -1));
        const bool ready = pending->prime(gpu);"""),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        ("    decoder->start_decoding();\n    Vector2i size", "    if (!network) decoder->stereo_request = stereo_request;\n    decoder->start_decoding();\n    Vector2i size"),
        ('    texture->set_meta("pcvr_fps", decoder->source_fps());', """    texture->set_meta("pcvr_fps", decoder->source_fps());
    texture->set_meta("pcvr_stereo", decoder->stereo_report());"""),
        ('    texture->set_meta("pcvr_read_status", state.status);', """    texture->set_meta("pcvr_read_status", state.status);
    if (decoder->alternating) texture->set_meta("pcvr_alternating", true);
    if (decoder->stereo_broken || decoder->stereo_slow)
        texture->set_meta("pcvr_stereo_failed", String(decoder->stereo_broken ? "broken" : "slow"));"""),
    ])
