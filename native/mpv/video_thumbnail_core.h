#pragma once
#include "original_frame_core.h"
#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <functional>
#include <utility>
#include <string_view>

namespace quest::capture {
// The demuxer sees only this object. Seeking spends the same byte budget as sequential reads.
struct ThumbnailInput {
    static constexpr int block = 128 * 1024;
    int64_t size, remaining;
    std::function<int(int64_t, uint8_t*, int)> read;
    std::function<bool()> cancelled;
    int64_t max_pixels = 4096LL * 2304;
    bool seekable = true;
    std::chrono::steady_clock::time_point deadline =
        std::chrono::steady_clock::now() + std::chrono::milliseconds(2000);
    int64_t offset = 0;
    int reads = 0;
    const char* issue = "input_unavailable";
    AVCodecID codec_id = AV_CODEC_ID_NONE;
    // The video stream's own size, rate and colour, for the library's list rows (describe_video).
    int video_width = 0, video_height = 0;
    double video_fps = 0;
    const char* video_hdr = "";
    AVFormatContext* format = nullptr;
    AVIOContext* io = nullptr;

    ~ThumbnailInput() {
        avformat_close_input(&format);
        if (io) { av_freep(&io->buffer); avio_context_free(&io); }
    }
    static int interrupt(void* opaque) {
        auto& self = *static_cast<ThumbnailInput*>(opaque);
        return std::chrono::steady_clock::now() >= self.deadline || self.cancelled();
    }
    static int bytes(void* opaque, uint8_t* data, int length) {
        auto& self = *static_cast<ThumbnailInput*>(opaque);
        if (interrupt(opaque)) return AVERROR_EXIT;
        if (self.size > 0 && self.offset == self.size) return AVERROR_EOF;
        if (self.remaining <= 0 || ++self.reads > 128) {
            self.issue = "read_limit";
            return AVERROR(EIO);
        }
        const auto available = self.size > 0 ? self.size - self.offset : self.remaining;
        const int requested = int(std::min({int64_t(std::min(length, block)), available, self.remaining}));
        const int count = self.read(self.offset, data, requested);
        if (count == 0 && !self.seekable) return AVERROR_EOF;
        if (count <= 0 || count > requested) {
            self.issue = "short_read";
            return AVERROR(EIO);
        }
        self.offset += count;
        self.remaining -= count;
        return count;
    }
    static int64_t seek(void* opaque, int64_t value, int whence) {
        auto& self = *static_cast<ThumbnailInput*>(opaque);
        if (whence == AVSEEK_SIZE) return self.size;
        whence &= ~AVSEEK_FORCE;
        const auto base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? self.offset : self.size;
        if (whence != SEEK_SET && whence != SEEK_CUR && whence != SEEK_END) return AVERROR(EINVAL);
        if (value < -base || value > self.size - base) return AVERROR(EINVAL);
        return self.offset = base + value;
    }
    bool open() {
        auto* buffer = static_cast<uint8_t*>(av_malloc(block));
        if (!buffer) return false;
        io = avio_alloc_context(buffer, block, 0, this, bytes, nullptr, seekable ? seek : nullptr);
        if (!io) { av_free(buffer); return false; }
        format = avformat_alloc_context();
        if (!format) return false;
        format->pb = io;
        format->flags |= AVFMT_FLAG_CUSTOM_IO;
        format->max_streams = 32;
        format->interrupt_callback = {interrupt, this};
        format->io_open = [](AVFormatContext*, AVIOContext**, const char*, int, AVDictionary**) {
            return AVERROR(EACCES);
        };
        AVDictionary* options = nullptr;
        // Self-contained inputs only. No demuxer may follow a playlist or an external resource.
        av_dict_set(&options, "format_whitelist",
            "matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,avi,asf,flv,mpegts,mpeg,mpegvideo,bd_mvc,ogg,ivf,m4v,h264,hevc,av1,vc1", 0);
        av_dict_set(&options, "formatprobesize", "262144", 0);
        issue = "container_unreadable";
        const int opened = avformat_open_input(&format, nullptr, nullptr, &options);
        av_dict_free(&options);
        return opened >= 0;
    }
};

// What the container says of one video stream: upright size, frame rate and HDR kind. Nothing is read.
inline void describe_video(ThumbnailInput& input, const AVStream* stream) {
    const auto* parameters = stream->codecpar;
    if (parameters->width <= 0 || parameters->height <= 0) return;
    int width = parameters->width, height = parameters->height;
    if (const auto* side = av_packet_side_data_get(parameters->coded_side_data, parameters->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX)) {
        // A phone's portrait clip is stored on its side with a quarter-turn matrix.
        const auto* matrix = reinterpret_cast<const int32_t*>(side->data);
        if (side->size >= 9 * sizeof(int32_t) && std::abs(int64_t(matrix[0])) < std::abs(int64_t(matrix[1]))) std::swap(width, height);
    }
    input.video_width = width; input.video_height = height;
    const AVRational rate = stream->avg_frame_rate.num > 0 && stream->avg_frame_rate.den > 0 ? stream->avg_frame_rate : stream->r_frame_rate;
    input.video_fps = rate.num > 0 && rate.den > 0 ? av_q2d(rate) : 0;
    if (av_packet_side_data_get(parameters->coded_side_data, parameters->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF)) input.video_hdr = "Dolby Vision";
    else if (parameters->color_trc == AVCOL_TRC_SMPTE2084) input.video_hdr = "HDR10";
    else if (parameters->color_trc == AVCOL_TRC_ARIB_STD_B67) input.video_hdr = "HLG";
}

// The first real video stream (not cover art) the headers announce, when nothing chose one yet.
inline void describe_first_video(ThumbnailInput& input) {
    if (input.video_width > 0 || !input.format) return;
    for (unsigned index = 0; index < input.format->nb_streams; ++index) {
        const auto* stream = input.format->streams[index];
        if (stream->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && !(stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) {
            if (input.codec_id == AV_CODEC_ID_NONE) input.codec_id = stream->codecpar->codec_id;
            describe_video(input, stream);
            return;
        }
    }
}

// Bits of a sample in the plane of brightness, for the formats film decoders give; 0 for any other.
inline int luma_depth(int format) {
    switch (format) {
        case AV_PIX_FMT_YUV420P: case AV_PIX_FMT_YUVJ420P: case AV_PIX_FMT_YUV422P: case AV_PIX_FMT_YUVJ422P:
        case AV_PIX_FMT_YUV444P: case AV_PIX_FMT_YUVJ444P: case AV_PIX_FMT_NV12: return 8;
        case AV_PIX_FMT_YUV420P10LE: case AV_PIX_FMT_YUV422P10LE: case AV_PIX_FMT_YUV444P10LE: return 10;
        case AV_PIX_FMT_YUV420P12LE: case AV_PIX_FMT_YUV422P12LE: case AV_PIX_FMT_YUV444P12LE: return 12;
        default: return 0;
    }
}

// How much of a picture stands out from its commonest brightness, 0 to 1: nothing of a black frame, little of
// a logo on a plain ground. Read from a grid of points, so an 8K frame costs no more than a small one.
inline double picture_detail(const AVFrame& picture) {
    constexpr int across = 64, down = 36, near = 12;
    if (picture.width <= 0 || picture.height <= 0) return 0;
    int counts[256] = {};
    if (const int depth = luma_depth(picture.format); depth && picture.data[0]) {
        for (int row = 0; row < down; ++row) {
            const auto* line = picture.data[0] + int64_t(picture.height * (2 * row + 1) / (2 * down)) * picture.linesize[0];
            for (int column = 0; column < across; ++column) {
                const int64_t x = int64_t(picture.width) * (2 * column + 1) / (2 * across);
                ++counts[depth == 8 ? line[x] : std::min((line[2 * x] | line[2 * x + 1] << 8) >> (depth - 8), 255)];
            }
        }
    } else {
        std::vector<uint8_t> rgba(across * down * 4);
        frame_rgba(picture, rgba.data(), across * 4, across, down);
        for (size_t at = 0; at < rgba.size(); at += 4) ++counts[(54 * rgba[at] + 183 * rgba[at + 1] + 19 * rgba[at + 2]) >> 8];
    }
    int together = 0, commonest = 0;
    for (int value = 0; value < 256 + near; ++value) {
        if (value < 256) together += counts[value];
        if (value > 2 * near) together -= counts[value - 2 * near - 1];
        commonest = std::max(commonest, together);
    }
    return 1.0 - double(commonest) / (across * down);
}

// A picture put aside while another place is tried: list size, so two 8K frames are never held at once.
inline Frame small_copy(const AVFrame& picture) {
    Frame copy = frame();
    const int edge = std::max(picture.width, picture.height);
    if (!copy || edge <= 0 || av_frame_copy_props(copy.get(), &picture) < 0) return {nullptr, nullptr};
    copy->format = AV_PIX_FMT_YUV420P;
    copy->width = std::max(2, int(int64_t(picture.width) * std::min(edge, 512) / edge) & ~1);
    copy->height = std::max(2, int(int64_t(picture.height) * std::min(edge, 512) / edge) & ~1);
    // frame_rgba guesses an unnamed matrix by the height, which is about to change.
    if (copy->colorspace == AVCOL_SPC_UNSPECIFIED) copy->colorspace = picture.height > 576 ? AVCOL_SPC_BT709 : AVCOL_SPC_SMPTE170M;
    if (av_frame_get_buffer(copy.get(), 0) < 0) return {nullptr, nullptr};
    auto* scale = sws_getContext(picture.width, picture.height, AVPixelFormat(picture.format), copy->width, copy->height,
        AV_PIX_FMT_YUV420P, SWS_BILINEAR, nullptr, nullptr, nullptr);
    if (!scale) return {nullptr, nullptr};
    const std::unique_ptr<SwsContext, decltype(&sws_freeContext)> owned(scale, sws_freeContext);
    if (sws_scale(scale, picture.data, picture.linesize, 0, picture.height, copy->data, copy->linesize) != copy->height) return {nullptr, nullptr};
    return copy;
}

enum class KeyPicture { found, missing, repeated, refused };

// Decodes single key pictures, each from wherever the demuxer stands.
struct PreviewReader {
    ThumbnailInput& input;
    bool packetized;
    FrameDecoder decoder{};
    decltype(packet()) data = packet();
    int index = -1;
    int64_t place = -1; // in the file, of the last key picture

    // midway: after a seek. A transport stream is then entered inside a group of pictures, and what it holds
    // behind the key picture is not read to the end.
    KeyPicture next(AVFrame* decoded, bool midway) {
        if (decoder.ctx) avcodec_flush_buffers(decoder.ctx);
        int behind = -1;
        for (int count = 0; count < (midway ? 640 : 192) && !ThumbnailInput::interrupt(&input); ++count) {
            if (av_read_frame(input.format, data.get()) < 0) break;
            if (index < 0 && !choose()) return KeyPicture::refused;
            if (data->stream_index == index && (packetized || (data->flags & AV_PKT_FLAG_KEY))) {
                const bool key = (data->flags & AV_PKT_FLAG_KEY) != 0;
                if (key && midway && data->pos >= 0 && data->pos == place) {
                    av_packet_unref(data.get());
                    return KeyPicture::repeated;
                }
                if (key) place = data->pos;
                if (avcodec_send_packet(decoder.ctx, data.get()) >= 0) {
                    const int received = avcodec_receive_frame(decoder.ctx, decoded);
                    if (received >= 0) return KeyPicture::found;
                    // The decoder may retain the opening keyframe for reordering even though
                    // the preview never feeds inter frames. Drain it before reading another packet.
                    if (!packetized && received == AVERROR(EAGAIN) && avcodec_send_packet(decoder.ctx, nullptr) >= 0 &&
                        avcodec_receive_frame(decoder.ctx, decoded) >= 0) return KeyPicture::found;
                }
                if (!packetized) avcodec_flush_buffers(decoder.ctx);
                // The second field of an interlaced key picture may be the next packet.
                if (behind >= 0) ++behind;
                else if (key) behind = 0;
            }
            av_packet_unref(data.get());
            if (midway && packetized && behind >= 3) break;
        }
        if (packetized && decoder.ctx && !ThumbnailInput::interrupt(&input) &&
            avcodec_send_packet(decoder.ctx, nullptr) >= 0 && avcodec_receive_frame(decoder.ctx, decoded) >= 0)
            return KeyPicture::found;
        return KeyPicture::missing;
    }

private:
    // The first video stream a packet arrives for, if there is a decoder for it. False: no use reading on.
    bool choose() {
        // TS and program streams can announce dimensions only when packets arrive.
        const auto* stream = input.format->streams[data->stream_index];
        const auto* parameters = stream->codecpar;
        if (parameters->codec_type != AVMEDIA_TYPE_VIDEO || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) return true;
        const auto* codec = avcodec_find_decoder(parameters->codec_id);
        input.codec_id = parameters->codec_id;
        describe_video(input, stream);
        if (!codec) {
            input.issue = "decoder_unavailable";
            return true;
        }
        if (int64_t(parameters->width) * parameters->height > input.max_pixels) {
            input.issue = "memory_limit";
            return false;
        }
        input.issue = "decoder_open_failed";
        decoder.ctx = avcodec_alloc_context3(codec);
        if (!decoder.ctx || avcodec_parameters_to_context(decoder.ctx, parameters) < 0) return false;
        decoder.ctx->thread_count = 1;
        decoder.ctx->max_pixels = input.max_pixels;
        decoder.ctx->skip_frame = AVDISCARD_NONKEY;
        decoder.ctx->skip_loop_filter = AVDISCARD_ALL;
        // Some codecs perform a reduced-resolution inverse transform and never
        // allocate a full-size picture. Keep enough detail for a 320-pixel preview.
        int edge = std::max(parameters->width, parameters->height);
        if (edge == 0 && packetized) edge = 720;
        while (edge >= 640 && decoder.ctx->lowres < codec->max_lowres) {
            ++decoder.ctx->lowres;
            edge /= 2;
        }
        if (avcodec_open2(decoder.ctx, codec, nullptr) < 0) return false;
        index = data->stream_index;
        input.issue = "no_frame";
        return true;
    }
};

// Where in a film its list picture is looked for, in hundredths: past the studio's logo and the black before it.
// The next place is tried only while the picture is nearly empty; the fullest one stays.
constexpr int preview_places[] = {20, 35, 50};
constexpr double preview_detail = 0.25;

inline Frame thumbnail_frame(ThumbnailInput& input) {
    Frame none{nullptr, nullptr};
    if ((input.seekable && input.size <= 0) || (!input.format && !input.open())) return none;
    input.issue = "no_video_track";
    const std::string_view container(input.format->iformat->name);
    const bool packetized = container == "mpegts" || container == "mpeg" || container == "mpegvideo" ||
        container == "bd_mvc" || container == "h264" || container == "hevc" || container == "m4v" || container == "vc1";
    PreviewReader reader{input, packetized};
    if (!reader.data) return none;
    // A transport or program stream has no index and no known length: a place in it is a place in the file.
    const bool by_bytes = container == "mpegts" || container == "mpeg";
    int64_t length = by_bytes ? input.size : input.format->duration;
    for (unsigned at = 0; length <= 0 && !packetized && at < input.format->nb_streams; ++at) {
        const auto* stream = input.format->streams[at];
        if (stream->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && stream->duration > 0)
            length = av_rescale_q(stream->duration, stream->time_base, AV_TIME_BASE_Q);
    }
    const auto go = [&](int64_t to) {
        // A search stopped by its own limit leaves these set.
        input.io->error = 0;
        input.io->eof_reached = 0;
        return av_seek_frame(input.format, -1, to, by_bytes ? AVSEEK_FLAG_BYTE : AVSEEK_FLAG_BACKWARD) >= 0;
    };
    if (input.seekable && length > 0 && (by_bytes || !packetized)) {
        // Only the picture is needed. A transport stream reads up to 5 MB to be sure of the sound's kind, and until
        // then may call it data; the film itself is waited for when it has not been told apart yet.
        const auto streams = input.format->streams;
        const auto is_video = [](const AVStream* stream) { return stream->codecpar->codec_type == AVMEDIA_TYPE_VIDEO; };
        if (std::any_of(streams, streams + input.format->nb_streams, is_video))
            for (unsigned at = 0; at < input.format->nb_streams; ++at)
                if (!is_video(streams[at])) streams[at]->discard = AVDISCARD_ALL;
        // The first picture can still be had when nothing comes of this: a part of the time and bytes is kept for it.
        const auto deadline = input.deadline;
        const auto now = std::chrono::steady_clock::now();
        const int64_t kept = input.remaining / 3;
        input.deadline = now + (deadline - now) * 6 / 10;
        input.remaining -= kept;
        Frame best{nullptr, nullptr};
        double most = -1;
        bool refused = false;
        for (const int place : preview_places) {
            if (ThumbnailInput::interrupt(&input) || !go(length / 100 * place)) break;
            auto candidate = frame();
            const auto outcome = candidate ? reader.next(candidate.get(), true) : KeyPicture::missing;
            refused = outcome == KeyPicture::refused;
            if (outcome != KeyPicture::found) break;
            const double detail = picture_detail(*candidate);
            if (detail >= preview_detail) { best = std::move(candidate); break; }
            if (detail <= most) continue;
            if (auto copy = small_copy(*candidate)) { best = std::move(copy); most = detail; }
        }
        input.deadline = deadline;
        input.remaining += kept;
        if (best || refused) return best;
        go(0);
    }
    auto decoded = frame();
    if (decoded && reader.next(decoded.get(), false) == KeyPicture::found) return decoded;
    return none;
}
} // namespace quest::capture
