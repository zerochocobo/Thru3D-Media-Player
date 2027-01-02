"""Say why a film did not open, and close one without holding up the picture.

Applied after stereo_hook.py. Opening and closing a decoder take up to a second each for an
8K film. The headset keeps drawing only when neither happens on the main thread.
"""
from pathlib import Path


# A refusal is an answer for the user, not an engine error.
TOLD = """
    if (open_error) {{
        UtilityFunctions::print("{}: ", ffmpeg_get_error_message(open_error));
        return;
    }}"""


def apply(src, patch):
    patch(src, "video_decoder.h", [
        ("    int http_status() const { return remote ? remote->status() : 0; }", """    int http_status() const { return remote ? remote->status() : 0; }
    // FFmpeg's error while opening, 0 when the film opened.
    int open_error = 0;
    Dictionary open_failure() const;"""),
    ])
    patch(src, "video_decoder.cpp", [
        ("    input_opened = open_input_res >= 0;", "    input_opened = open_input_res >= 0;\n    open_error = std::min(open_input_res, 0);" + TOLD.format("Not opened")),
        ("    int find_stream_info_result = avformat_find_stream_info(format_context, nullptr);",
         "    int find_stream_info_result = avformat_find_stream_info(format_context, nullptr);\n    open_error = std::min(find_stream_info_result, 0);" + TOLD.format("Not readable")),
        ("        if (stereo_request == PcvrStereo::AUTO && web_playlist", """        if (live) {
            remote->settle();
            format_context->pb->error = 0;
            format_context->pb->eof_reached = 0;
        }
        if (stereo_request == PcvrStereo::AUTO && web_playlist"""),
        ("    ERR_FAIL_COND_MSG(stream_index < 0,", "    open_error = std::min(stream_index, 0);" + TOLD.format("No picture") + "\n    ERR_FAIL_COND_MSG(stream_index < 0,"),
        ("        if (!open_side()) video_stream = audio_stream = nullptr;", """        if (!open_side()) {
            video_stream = audio_stream = nullptr;
            open_error = AVERROR(EIO);
        }"""),
        ("    ERR_FAIL_COND_V_MSG(!stereo && available_video_decoders.size() == 0,",
         "    if (!stereo && !video_codec_context) {\n        open_error = AVERROR_DECODER_NOT_FOUND;\n        UtilityFunctions::print(\"No decoder for \", avcodec_get_name(codec_params.codec_id));\n        return ERR_UNAVAILABLE;\n    }\n    ERR_FAIL_COND_V_MSG(!stereo && available_video_decoders.size() == 0,"),
        # A sound track the decoder refuses leaves a silent film, not a closed one.
        ("        ERR_FAIL_COND_V_MSG(open_codec_result < 0, ERR_CANT_OPEN, ", """        if (open_codec_result < 0) {
            avcodec_free_context(&audio_codec_context);
            UtilityFunctions::print("Sound track not decodable: ", codec->name);
            return OK;
        }
        ERR_FAIL_COND_V_MSG(open_codec_result < 0, ERR_CANT_OPEN, """),
        ("VideoDecoder::~VideoDecoder() {", """Dictionary VideoDecoder::open_failure() const {
    Dictionary told;
    if (!open_error) return told;
    told["kind"] = open_error == AVERROR_INVALIDDATA ? "format" : open_error == AVERROR_STREAM_NOT_FOUND ? "tracks" :
        open_error == AVERROR_DECODER_NOT_FOUND ? "codec" : "read";
    told["error"] = open_error;
    if (remote) {
        told["status"] = remote->status();
        told["fault"] = remote->fault();
        told["refusal"] = remote->refusal();
        told["saying"] = remote->saying();
        told["cut"] = remote->cut();
    }
    if (video_stream) {
        told["codec"] = avcodec_get_name(video_stream->codecpar->codec_id);
        told["width"] = video_stream->codecpar->width;
        told["height"] = video_stream->codecpar->height;
    }
    return told;
}

namespace {
// Closing joins the reading and decoding threads and frees the graphics memory of a film.
struct Closing {
    std::mutex lock;
    struct Task { std::thread thread; std::shared_ptr<std::atomic<bool>> over; };
    std::vector<Task> tasks;
    void sweep(bool all) {
        for (size_t i = 0; i < tasks.size();) {
            if (!all && !*tasks[i].over) { ++i; continue; }
            tasks[i].thread.join();
            tasks.erase(tasks.begin() + i);
        }
    }
} closing;
}

void pcvr_close_later(Ref<VideoDecoder> &decoder, std::vector<Ref<RefCounted>> &&held) {
    if (decoder.is_null()) return;
    std::lock_guard<std::mutex> guard(closing.lock);
    closing.sweep(false);
    auto over = std::make_shared<std::atomic<bool>>(false);
    auto *last = new Ref<VideoDecoder>(decoder);
    decoder.unref();
    closing.tasks.push_back({std::thread([last, over, kept = std::move(held)]() mutable {
        kept.clear();
        delete last;
        *over = true;
    }), over});
}

void pcvr_close_later(std::shared_ptr<void> thing) {
    std::lock_guard<std::mutex> guard(closing.lock);
    closing.sweep(false);
    auto over = std::make_shared<std::atomic<bool>>(false);
    closing.tasks.push_back({std::thread([last = std::move(thing), over]() mutable {
        last.reset();
        *over = true;
    }), over});
}

void pcvr_close_all() {
    std::lock_guard<std::mutex> guard(closing.lock);
    closing.sweep(true);
}

VideoDecoder::~VideoDecoder() {"""),
    ])
    patch(src, "video_decoder.cpp", [
        # The sound keeps its decoder: the main thread asks it for its rate.
        ("    if (!audio_stream) {\n        return OK;\n    }\n\n    codec_params", "    if (!audio_stream || audio_codec_context) {\n        return OK;\n    }\n\n    codec_params"),
        ("    if (audio_stream) {\n        return audio_codec_context->sample_rate;", "    if (audio_codec_context) {\n        return audio_codec_context->sample_rate;"),
        ("int VideoDecoder::get_audio_channel_count() const {\n    if (!audio_stream) {", "int VideoDecoder::get_audio_channel_count() const {\n    if (!audio_codec_context) {"),
        ("""                _try_disable_hw_decoding(receive_frame_result);
            }

            break;
        }

        // use""", """            }

            break;
        }

        // use"""),
        ("""                UtilityFunctions::print(vformat("Failed to receive frame from avcodec: %s", ffmpeg_get_error_message(receive_frame_result)));
                _try_disable_hw_decoding(receive_frame_result);""", """                if (++bad_packets <= 3) UtilityFunctions::print(vformat("Failed to receive frame from avcodec: %s", ffmpeg_get_error_message(receive_frame_result)));
                _bad_video(receive_frame_result);"""),
        ("        if (send_packet_result != AVERROR_INVALIDDATA || bad_packets >= 12) _try_disable_hw_decoding(send_packet_result);", "        _bad_video(send_packet_result);"),
        ("        ERR_CONTINUE_MSG(open_codec_result < 0,", "        if (open_codec_result < 0) avcodec_free_context(&video_codec_context);\n        ERR_CONTINUE_MSG(open_codec_result < 0,"),
        ("void VideoDecoder::_seek_command(double p_target_timestamp, int64_t id) {\n", "void VideoDecoder::_seek_command(double p_target_timestamp, int64_t id) {\n    if (!stereo && !video_codec_context) return;\n    broken = false;\n"),
        ("void VideoDecoder::receive_bitmap(AVPacket *packet) {", "void VideoDecoder::receive_bitmap(AVPacket *packet, const AVStream *s) {"),
        ("    auto s=format_context->streams[index];\n", ""),
        ("        receive_bitmap(packet);\n        return;", "        receive_bitmap(packet, stream);\n        return;"),
        ("        const int full_range = p_received_frame->color_range", "        if (!stereo && !(from_d3d11 && interop) && !plain_dolby && pcvr_dolby(p_received_frame)) plain_dolby = true;\n        const int full_range = p_received_frame->color_range"),
        ("    video_stream = format_context->streams[stream_index];\n", """    video_stream = format_context->streams[stream_index];
    // Compiling it takes a while, and the first picture is converted on the main thread.
    if (interop) for (int i = 0; i < video_stream->codecpar->nb_coded_side_data; ++i)
        if (video_stream->codecpar->coded_side_data[i].type == AV_PKT_DATA_DOVI_CONF) PcvrGpu::warm_dolby();
"""),
    ])
    patch(src, "video_decoder.h", [("receive_bitmap(AVPacket* packet)", "receive_bitmap(AVPacket *packet, const AVStream *stream)")])
    patch(src, "video_stream_ffmpeg.h", [
        ('#include "video_decoder.h"\n', """#include "video_decoder.h"
#include <vector>
void pcvr_close_later(Ref<VideoDecoder> &decoder, std::vector<Ref<RefCounted>> &&held = {});
void pcvr_close_later(std::shared_ptr<void> thing);
int pcvr_refusal(const String &path);
"""),
        ("    VideoStreamFFmpegPlayback();", """    Dictionary open_failure() const { return decoder.is_valid() ? decoder->open_failure() : Dictionary(); }
    VideoStreamFFmpegPlayback();
    ~VideoStreamFFmpegPlayback();"""),
        ("    int open_status = 0;", "    int open_status = 0;\n    Dictionary open_failure;\n    Dictionary get_open_failure() { return open_failure; }\n    ~VideoStreamFFmpeg() { pcvr_close_later(pending); }"),
        ('        ClassDB::bind_method(D_METHOD("get_open_status")', '        ClassDB::bind_method(D_METHOD("get_open_failure"), &VideoStreamFFmpeg::get_open_failure);\n        ClassDB::bind_method(D_METHOD("get_open_status")'),
        ("            if (!fa.is_valid()) return false;", """            if (!fa.is_valid()) {
                open_failure["kind"] = "file";
                open_failure["error"] = int(FileAccess::get_open_error());
                open_failure["code"] = pcvr_refusal(path);
                return false;
            }"""),
        ("        open_status = pending->http_status();\n", "        open_status = pending->http_status();\n        open_failure = ready ? Dictionary() : pending->open_failure();\n"),
        ("ready)) != OK) {\n            return nullptr;", "ready)) != OK) {\n            open_failure = pb->open_failure();\n            return nullptr;"),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        ("Error VideoStreamFFmpegPlayback::load(", """VideoStreamFFmpegPlayback::~VideoStreamFFmpegPlayback() {
    std::vector<Ref<RefCounted>> held;
    for (const auto &frame : available_frames) held.push_back(frame);
    if (last_frame.is_valid()) held.push_back(last_frame);
    available_frames.clear();
    last_frame.unref();
    pcvr_close_later(decoder, std::move(held));
}

Error VideoStreamFFmpegPlayback::load("""),
        # Going back to the start is for a player that will play again, not for one that is closed.
        ("        if (!network) decoder->seek(playback_position, true);", "        if (!network) decoder->seek(playback_position);"),
    ])
    patch(src, "register_types.cpp", [
        ("    ResourceLoader::get_singleton()->remove_resource_format_loader(ffmpeg_loader);",
         "    pcvr_close_all();\n    PcvrEars::leave();\n    PcvrRoom::leave();\n    ResourceLoader::get_singleton()->remove_resource_format_loader(ffmpeg_loader);"),
        ("void uninitialize_ffmpeg_module(", "void pcvr_close_all();\nvoid uninitialize_ffmpeg_module("),
    ])
