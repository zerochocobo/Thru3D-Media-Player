#pragma once
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include "fs3d_scan.h"
}
#include "disc_probe.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <stdexcept>
#include <string>
#include <vector>

namespace quest {
// Frame-sequential stereo: both eyes alternate in one ordinary video track. The
// pairing filter needs the source's frame grid (first presentation time and exact
// frame rate) and which eye the first frame carries.
// usable: the grid was measured and this build can pair the track.
// tagged: the file itself says it is frame-sequential (frame packing SEI type 5,
// or the container's stereo mode), with the eye order it states.
struct Fs3dInfo {
    bool usable = false, tagged = false;
    int width = 0, height = 0, fps_num = 0, fps_den = 1, frames = 0;
    int64_t start_us = 0, read_bytes = 0;
    bool right_first = false;
    std::string tag, codec, reason;
};

// tag_only: read just far enough to find an explicit signal (a handful of packets,
// no stream analysis); used to notice tagged files that were opened as 2D.
inline Fs3dInfo probe_fs3d(const std::string& path, const std::string& ca, DiscProbe& control, bool tag_only = false,
                       const std::string& proxy = {}) {
    struct Input {
        AVFormatContext *format = nullptr;
        AVPacket *packet = nullptr;
        ~Input() { av_packet_free(&packet); avformat_close_input(&format); }
    } input;
    AVDictionary *options = nullptr;
    if (!proxy.empty()) av_dict_set(&options, "http_proxy", proxy.c_str(), 0);
    av_dict_set(&options, "tls_verify", "1", 0);
    if (!ca.empty()) av_dict_set(&options, "ca_file", ca.c_str(), 0);
    av_dict_set(&options, "rw_timeout", "45000000", 0);
    av_dict_set(&options, "user_agent", "Thru3D (stereo header)", 0);
    input.format = avformat_alloc_context();
    if (!input.format) { av_dict_free(&options); throw std::runtime_error("Stereo preflight context unavailable"); }
    input.format->interrupt_callback = AVIOInterruptCB{DiscProbe::interrupt, &control};
    int ret = avformat_open_input(&input.format, path.c_str(), nullptr, &options);
    av_dict_free(&options);
    if (ret < 0) throw std::runtime_error("Stereo preflight source open failed: " + std::to_string(ret));
    Fs3dInfo result;
    auto bytes = [&] { return input.format->pb ? input.format->pb->bytes_read : int64_t(0); };
    if (!tag_only) {
        input.format->max_analyze_duration = 2 * AV_TIME_BASE;
        if (avformat_find_stream_info(input.format, nullptr) < 0) { result.reason = "stream analysis failed"; return result; }
    }
    int video = -1;
    for (unsigned i = 0; i < input.format->nb_streams && video < 0; ++i) {
        const auto *stream = input.format->streams[i];
        if (stream->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && !(stream->disposition & AV_DISPOSITION_ATTACHED_PIC))
            video = static_cast<int>(i);
    }
    if (video < 0) { result.reason = "no video track"; return result; }
    const auto *stream = input.format->streams[video];
    const auto *parameters = stream->codecpar;
    result.width = parameters->width; result.height = parameters->height;
    result.codec = avcodec_get_name(parameters->codec_id);
    const bool hevc = parameters->codec_id == AV_CODEC_ID_HEVC, avc = parameters->codec_id == AV_CODEC_ID_H264;
    const int nal_length = thru_fs3d_nal_length(parameters->extradata, static_cast<size_t>(std::max(parameters->extradata_size, 0)), hevc);

    // The container's own declaration (Matroska StereoMode 13/14 arrives here).
    bool container = false, container_right = false;
    if (const auto *side = av_packet_side_data_get(parameters->coded_side_data, parameters->nb_coded_side_data, AV_PKT_DATA_STEREO3D)) {
        // AVStereo3D begins with its type and flags (libavutil/stereo3d.h, not among the player's
        // headers): type 3 is AV_STEREO3D_FRAMESEQUENCE, flag bit 0 AV_STEREO3D_FLAG_INVERT.
        int stereo[2] = {0, 0};
        if (side->size >= sizeof(stereo)) {
            std::memcpy(stereo, side->data, sizeof(stereo));
            if (stereo[0] == 3) {
                container = true;
                container_right = (stereo[1] & 1) != 0;
            }
        }
    }

    struct Seen { double pts; ThruFs3dSei sei; };
    std::vector<Seen> seen;
    const size_t wanted = tag_only ? 8 : 40;
    const int64_t budget = bytes() + (tag_only ? int64_t(8) : int64_t(64)) * 1024 * 1024;
    input.packet = av_packet_alloc();
    if (!input.packet) throw std::runtime_error("Stereo preflight allocation failed");
    while (seen.size() < wanted && bytes() < budget) {
        if (DiscProbe::interrupt(&control)) throw std::runtime_error("Stereo preflight cancelled");
        ret = av_read_frame(input.format, input.packet);
        if (ret < 0) break;
        if (input.packet->stream_index == video && input.packet->pts != AV_NOPTS_VALUE && !(input.packet->flags & AV_PKT_FLAG_DISCARD)) {
            Seen item{input.packet->pts * av_q2d(stream->time_base), {}};
            if (avc || hevc) thru_fs3d_packet_sei(input.packet->data, static_cast<size_t>(input.packet->size), hevc, nal_length, &item.sei);
            seen.push_back(item);
            if (tag_only && item.sei.present && !item.sei.cancelled && item.sei.type == 5) { av_packet_unref(input.packet); break; }
        }
        av_packet_unref(input.packet);
    }
    result.read_bytes = bytes();
    result.frames = static_cast<int>(seen.size());
    const bool sei = std::any_of(seen.begin(), seen.end(), [](const Seen& s) { return s.sei.present && !s.sei.cancelled && s.sei.type == 5; });
    result.tagged = sei || container;
    result.tag = sei ? "sei" : container ? "container" : "";
    result.right_first = container_right;
    if (tag_only) return result;

    if (seen.size() < 4) { result.reason = "too few pictures"; return result; }
    std::vector<double> times;
    for (const auto& item : seen) times.push_back(item.pts);
    std::sort(times.begin(), times.end());
    times.erase(std::unique(times.begin(), times.end()), times.end());
    // Pictures arrive in decoding order: the latest presentation times may still have gaps.
    const size_t steady = times.size() > 16 ? times.size() - 8 : times.size();
    std::vector<double> steps;
    for (size_t i = 1; i < steady; ++i) steps.push_back(times[i] - times[i - 1]);
    if (steps.size() < 3) { result.reason = "too few pictures"; return result; }
    std::sort(steps.begin(), steps.end());
    const double period = steps[steps.size() / 2];
    if (!(period > 0.001 && period < 0.2)) { result.reason = "unknown frame timing"; return result; }
    // Container timestamps may be rounded to a millisecond: a step is one frame when it rounds to one.
    if (steps.front() < period * 0.6 || steps.back() > period * 1.4) { result.reason = "variable frame rate"; return result; }
    AVRational rate{0, 1};
    for (AVRational candidate : {stream->avg_frame_rate, stream->r_frame_rate}) {
        if (candidate.num > 0 && candidate.den > 0 && std::fabs(period * av_q2d(candidate) - 1.0) < 0.03) { rate = candidate; break; }
    }
    if (rate.num <= 0) { result.reason = "variable frame rate"; return result; }
    result.fps_num = rate.num; result.fps_den = rate.den;
    const double start = times.front();
    result.start_us = static_cast<int64_t>(std::llround(start * 1e6));

    if (sei) {
        // Each tagged picture names its place in the pair: count which grid parity holds frame 0.
        int even = 0, odd = 0, interpretation = 0;
        for (const auto& item : seen) {
            if (!item.sei.present || item.sei.cancelled || item.sei.type != 5) continue;
            const long long index = std::llround((item.pts - start) * av_q2d(rate));
            ((index & 1) == 0) == (item.sei.frame0 != 0) ? ++even : ++odd;
            if (item.sei.interpretation == 1 || item.sei.interpretation == 2) interpretation = item.sei.interpretation;
        }
        const bool frame0_first = even >= odd;
        const bool frame0_right = interpretation == 2;
        result.right_first = frame0_first ? frame0_right : !frame0_right;
    }
    if (result.width < 2 || (result.width & 1) || result.width > 1920 || result.height < 2 || result.height > 1088) {
        result.reason = "picture size outside the paired route"; return result;
    }
    switch (parameters->format) {
    case AV_PIX_FMT_NONE: // decided by the decoder; the filter refuses what it cannot pair
    case AV_PIX_FMT_YUV420P: case AV_PIX_FMT_YUVJ420P: case AV_PIX_FMT_YUV420P10:
    case AV_PIX_FMT_YUV422P: case AV_PIX_FMT_YUV422P10: case AV_PIX_FMT_YUV444P: case AV_PIX_FMT_YUV444P10:
    case AV_PIX_FMT_NV12: case AV_PIX_FMT_P010:
        break;
    default:
        result.reason = "pixel format outside the paired route"; return result;
    }
    result.usable = true;
    return result;
}
}
