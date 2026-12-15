#pragma once
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include "mvc/ts_mvc_scan.h"
}
#include "disc_probe.h"
#include <algorithm>
#include <stdexcept>
#include <string>
#include <vector>

namespace quest {
// mvc: play through the paired-frame route. present: both views exist, whether or
// not this build can show them (reason says why not; the file then plays as before).
struct TsMvcInfo {
    bool mvc = false, present = false;
    int width = 0, height = 0;
    int64_t read_bytes = 0;
    std::string reason;
};

// Two stages on the already resolved playback lease. Every transport stream pays
// only the first: a bounded read of its leading bytes that stops at the program
// map of an ordinary stream. Only a stream that really carries both views goes on
// to the second, which opens the pairing demuxer and decodes one stereo picture,
// so a file this build cannot decode keeps the playback it always had.
inline TsMvcInfo probe_ts_mvc(const std::string& path, const std::string& ca, DiscProbe& control,
                       const std::string& proxy = {}) {
    struct Reader {
        AVIOContext *source = nullptr, *io = nullptr;
        AVFormatContext *format = nullptr;
        AVCodecContext *decoder = nullptr;
        AVPacket *packet = nullptr;
        AVFrame *frame = nullptr;
        DiscProbe *control = nullptr;
        int64_t bytes = 0;
        static int read(void *opaque, uint8_t *data, int size) {
            auto& self = *static_cast<Reader*>(opaque);
            if (DiscProbe::interrupt(self.control)) return AVERROR_EXIT;
            int result = avio_read(self.source, data, size);
            if (result > 0) self.bytes += result;
            return result == 0 ? AVERROR_EOF : result;
        }
        static int64_t seek(void *opaque, int64_t offset, int whence) {
            auto& self = *static_cast<Reader*>(opaque);
            if (DiscProbe::interrupt(self.control)) return AVERROR_EXIT;
            return whence == AVSEEK_SIZE ? avio_size(self.source) : avio_seek(self.source, offset, whence & ~AVSEEK_FORCE);
        }
        ~Reader() {
            av_frame_free(&frame);
            av_packet_free(&packet);
            avcodec_free_context(&decoder);
            avformat_close_input(&format);
            if (io) { av_freep(&io->buffer); avio_context_free(&io); }
            avio_closep(&source);
        }
    } input;
    input.control = &control;
    AVDictionary *options = nullptr;
    if (!proxy.empty()) av_dict_set(&options, "http_proxy", proxy.c_str(), 0);
    av_dict_set(&options, "tls_verify", "1", 0);
    if (!ca.empty()) av_dict_set(&options, "ca_file", ca.c_str(), 0);
    av_dict_set(&options, "rw_timeout", "45000000", 0);
    av_dict_set(&options, "user_agent", "Thru3D (MVC header)", 0);
    AVIOInterruptCB interrupt{DiscProbe::interrupt, &control};
    int ret = avio_open2(&input.source, path.c_str(), AVIO_FLAG_READ, &interrupt, &options);
    av_dict_free(&options);
    if (ret < 0) throw std::runtime_error("TS header source open failed: " + std::to_string(ret));
    TsMvcInfo result;
    // A live or linear source keeps its original player path, unread.
    if (!(input.source->seekable & AVIO_SEEKABLE_NORMAL)) return result;

    ThruTsMvc layout{};
    int verdict = THRU_TS_MVC_MORE;
    {
        std::vector<uint8_t> head;
        for (size_t step : {size_t(32) * 1024, size_t(256) * 1024, size_t(1024) * 1024, size_t(4) * 1024 * 1024, size_t(THRU_TS_MVC_SCAN_LIMIT)}) {
            size_t have = head.size();
            head.resize(step);
            while (have < step) {
                if (DiscProbe::interrupt(&control)) throw std::runtime_error("TS header preflight cancelled");
                int count = avio_read(input.source, head.data() + have, static_cast<int>(std::min<size_t>(step - have, 65536)));
                if (count <= 0) break;
                have += static_cast<size_t>(count);
            }
            head.resize(have);
            verdict = thru_ts_mvc_scan(head.data(), head.size(), &layout);
            if (verdict != THRU_TS_MVC_MORE || have < step) break;
        }
        result.read_bytes = input.bytes = static_cast<int64_t>(head.size());
    }
    if (verdict != THRU_TS_MVC_FOUND) return result;
    result.present = true;
    if (!thru_ts_mvc_supported(&layout)) {
        result.reason = !layout.progressive ? "interlaced" : "outside the decoder's range";
        return result;
    }

    if (avio_seek(input.source, 0, SEEK_SET) < 0) throw std::runtime_error("TS source rewind failed");
    const AVInputFormat *pairing = av_find_input_format("thru3d_ts_mvc");
    if (!pairing) { result.reason = "pairing demuxer absent from this build"; return result; }
    auto *buffer = static_cast<uint8_t*>(av_malloc(65536));
    if (!buffer) throw std::runtime_error("TS preflight allocation failed");
    input.io = avio_alloc_context(buffer, 65536, 0, &input, Reader::read, nullptr, Reader::seek);
    if (!input.io) { av_free(buffer); throw std::runtime_error("TS preflight reader unavailable"); }
    input.io->seekable = input.source->seekable;
    input.format = avformat_alloc_context();
    if (!input.format) throw std::runtime_error("TS preflight context unavailable");
    input.format->pb = input.io;
    input.format->flags |= AVFMT_FLAG_CUSTOM_IO;
    input.format->interrupt_callback = interrupt;
    ret = avformat_open_input(&input.format, nullptr, pairing, nullptr);
    result.read_bytes = input.bytes;
    if (DiscProbe::interrupt(&control)) throw std::runtime_error("TS preflight cancelled");
    if (ret < 0) { result.reason = "pairing demuxer refused the stream: " + std::to_string(ret); return result; }
    int video = -1;
    for (unsigned i = 0; i < input.format->nb_streams; ++i) {
        auto *tag = av_dict_get(input.format->streams[i]->metadata, "thru3d_mvc_ts", nullptr, 0);
        if (tag && std::string(tag->value) == "1") video = static_cast<int>(i);
    }
    if (video < 0) { result.reason = "no paired video stream"; return result; }
    const auto *parameters = input.format->streams[video]->codecpar;
    const AVCodec *codec = avcodec_find_decoder(parameters->codec_id);
    if (!codec || std::string(codec->name) != "h264_mvc") { result.reason = "MVC decoder absent from this build"; return result; }
    input.decoder = avcodec_alloc_context3(codec);
    input.packet = av_packet_alloc();
    input.frame = av_frame_alloc();
    if (!input.decoder || !input.packet || !input.frame) throw std::runtime_error("TS preflight decoder allocation failed");
    if (avcodec_parameters_to_context(input.decoder, parameters) < 0 || avcodec_open2(input.decoder, codec, nullptr) < 0) {
        result.reason = "MVC decoder did not open"; return result;
    }
    // One GOP is half a second on a camcorder and at most a second on Blu-ray media.
    int sent = 0;
    bool decoded = false, draining = false;
    while (!decoded) {
        if (DiscProbe::interrupt(&control)) throw std::runtime_error("TS preflight cancelled");
        ret = avcodec_receive_frame(input.decoder, input.frame);
        if (ret >= 0) { decoded = true; break; }
        if (ret != AVERROR(EAGAIN)) { result.reason = "first stereo picture failed to decode: " + std::to_string(ret); break; }
        if (draining) { result.reason = "no stereo picture in the leading pictures"; break; }
        ret = av_read_frame(input.format, input.packet);
        if (ret < 0 || sent >= 96) {
            if (ret < 0 && ret != AVERROR_EOF) { result.reason = "stream read failed: " + std::to_string(ret); break; }
            if (ret >= 0) av_packet_unref(input.packet);
            avcodec_send_packet(input.decoder, nullptr); draining = true;
            continue;
        }
        if (input.packet->stream_index == video) {
            ret = avcodec_send_packet(input.decoder, input.packet);
            ++sent;
            if (ret < 0 && ret != AVERROR(EAGAIN)) {
                av_packet_unref(input.packet);
                result.reason = "MVC decoder refused the stream: " + std::to_string(ret); break;
            }
        }
        av_packet_unref(input.packet);
    }
    result.read_bytes = input.bytes;
    if (!decoded) return result;
    if (input.frame->width != layout.width * 2 || input.frame->height != layout.height ||
        input.frame->format != AV_PIX_FMT_YUV420P) {
        result.reason = "decoded picture differs from the stream description"; return result;
    }
    result.mvc = true;
    result.width = input.frame->width; result.height = input.frame->height;
    return result;
}
}
