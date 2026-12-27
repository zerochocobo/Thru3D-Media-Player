#pragma once
// List pictures of Insta360 originals: the panorama the camera stitched for its own gallery, kept in the
// trailer. The first frame of such a file is one lens's circle, or both side by side.
#include "../video_thumbnail_core.h"
#include "insv_format.h"

namespace quest::insv {
// Container headers only. The shapes these cameras record; every other file is left alone without a read.
inline bool cover_candidate(const capture::ThumbnailInput& input) {
    if (!input.format || !input.seekable || input.size <= 0 || !std::strstr(input.format->iformat->name, "mp4")) return false;
    for (unsigned index = 0; index < input.format->nb_streams; ++index) {
        const auto* parameters = input.format->streams[index]->codecpar;
        if (parameters->codec_type != AVMEDIA_TYPE_VIDEO) continue;
        return (parameters->codec_id == AV_CODEC_ID_HEVC || parameters->codec_id == AV_CODEC_ID_H264) && parameters->height >= 320 &&
            (parameters->width == parameters->height || parameters->width == parameters->height * 2);
    }
    return false;
}

// DJI .osv: a track per lens, the camera's own cover beside them, and its notes. The list row names the panorama.
inline bool osv_file(const AVFormatContext* format) {
    const AVCodecParameters* lenses[2] = {};
    int count = 0;
    bool notes = false;
    for (unsigned index = 0; format && index < format->nb_streams; ++index) {
        const auto* stream = format->streams[index];
        notes |= stream->codecpar->codec_tag == MKTAG('d', 'j', 'm', 'd');
        if (stream->codecpar->codec_type != AVMEDIA_TYPE_VIDEO || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
        if (count < 2) lenses[count] = stream->codecpar;
        ++count;
    }
    return notes && count == 2 && lenses[0]->width == lenses[0]->height && lenses[1]->width == lenses[0]->width && lenses[1]->height == lenses[0]->height;
}

inline capture::Frame cover_frame(capture::ThumbnailInput& input) {
    using capture::ThumbnailInput;
    capture::Frame none{nullptr, nullptr};
    // The same byte budget and deadline as the ordinary first frame.
    auto read = [&](int64_t at, void* to, size_t bytes) {
        auto* out = static_cast<uint8_t*>(to);
        while (bytes) {
            const int wanted = int(std::min(bytes, size_t(ThumbnailInput::block)));
            if (ThumbnailInput::interrupt(&input) || at < 0 || at + wanted > input.size || input.remaining < wanted) return false;
            const int count = input.read(at, out, wanted);
            if (count <= 0 || count > wanted) return false;
            input.remaining -= count; at += count; out += count; bytes -= size_t(count);
        }
        return true;
    };
    Recording recording;
    std::string why;
    if (!parse(input.size, read, &recording, &why, false) || recording.thumbnail_bytes < 64 || recording.thumbnail_bytes > 3 << 20) return none;
    std::vector<uint8_t> data(size_t(recording.thumbnail_bytes) + AV_INPUT_BUFFER_PADDING_SIZE);
    if (!read(recording.thumbnail_at, data.data(), size_t(recording.thumbnail_bytes))) return none;
    auto picture = capture::frame();
    if (!picture) return none;
    if (detail::value<uint32_t>(data.data()) == 1) {
        // X5, X6: a 40-byte head, then NV12.
        const int64_t width = detail::value<uint32_t>(&data[16]), height = detail::value<uint32_t>(&data[20]);
        if (width < 64 || height < 32 || width > 4096 || height > 2048 || width % 2 || height % 2 ||
            40 + width * height * 3 / 2 > recording.thumbnail_bytes) return none;
        picture->format = AV_PIX_FMT_NV12; picture->width = int(width); picture->height = int(height);
        if (av_frame_get_buffer(picture.get(), 0) < 0) return none;
        for (int plane = 0; plane < 2; ++plane)
            for (int row = 0; row < height >> plane; ++row)
                std::memcpy(picture->data[plane] + row * picture->linesize[plane], &data[size_t(40 + (plane * height + row) * width)], size_t(width));
    } else {
        // ONE X, ONE RS: one H.264 picture.
        capture::FrameDecoder decoder;
        auto packet = capture::packet();
        const auto* codec = avcodec_find_decoder(AV_CODEC_ID_H264);
        if (!codec || !packet || !(decoder.ctx = avcodec_alloc_context3(codec))) return none;
        decoder.ctx->thread_count = 1;
        decoder.ctx->max_pixels = 4096 * 2048;
        if (avcodec_open2(decoder.ctx, codec, nullptr) < 0) return none;
        packet->data = data.data(); packet->size = int(recording.thumbnail_bytes);
        const bool sent = avcodec_send_packet(decoder.ctx, packet.get()) >= 0 && avcodec_send_packet(decoder.ctx, nullptr) >= 0;
        packet->data = nullptr; packet->size = 0;
        if (!sent || avcodec_receive_frame(decoder.ctx, picture.get()) < 0) return none;
    }
    // The list row names the panorama, not the lens it is made from.
    capture::describe_first_video(input);
    if (input.video_width == input.video_height) input.video_width *= 2;
    return picture;
}
} // namespace quest::insv
