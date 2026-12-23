#pragma once
// The picture arrives through a pipe, so a file name in any script, a share and a cloud drive are
// all read the same way. tools/pcvr/photo_codec.py points a private copy of image_core.cpp here.
#include <cstdint>
#include <istream>
#include <streambuf>
#include <string>
namespace thru::pc {
inline const uint8_t* picture = nullptr;
inline size_t picture_size = 0;
class View : public std::streambuf {
protected:
    View() {
        auto* start = const_cast<char*>(reinterpret_cast<const char*>(picture));
        setg(start, start, start + picture_size);
    }
    pos_type seekoff(off_type off, std::ios_base::seekdir way, std::ios_base::openmode) override {
        const auto base = way == std::ios_base::beg ? off_type(0) : way == std::ios_base::cur ? off_type(gptr() - eback()) : off_type(egptr() - eback());
        const auto target = base + off;
        if (target < 0 || target > egptr() - eback()) return pos_type(off_type(-1));
        setg(eback(), eback() + target, egptr());
        return pos_type(target);
    }
    pos_type seekpos(pos_type pos, std::ios_base::openmode mode) override { return seekoff(off_type(pos), std::ios_base::beg, mode); }
};
class Input : private View, public std::istream {
public:
    Input(const std::string&, std::ios_base::openmode mode) : std::istream(static_cast<std::streambuf*>(this)) {
        if (!picture_size) setstate(std::ios_base::failbit);
        else if (mode & std::ios_base::ate) seekg(0, std::ios_base::end);
    }
};
#ifdef THRU_IMAGE_FFMPEG
struct Cursor { size_t at = 0; };
inline int media_read(void* opaque, uint8_t* out, int bytes) {
    auto& cursor = *static_cast<Cursor*>(opaque);
    const size_t n = std::min(size_t(std::max(bytes, 0)), picture_size - cursor.at);
    if (!n) return AVERROR_EOF;
    std::memcpy(out, picture + cursor.at, n);
    cursor.at += n;
    return int(n);
}
inline int64_t media_seek(void* opaque, int64_t offset, int whence) {
    auto& cursor = *static_cast<Cursor*>(opaque);
    if (whence & AVSEEK_SIZE) return int64_t(picture_size);
    whence &= ~AVSEEK_FORCE;
    const int64_t target = offset + (whence == SEEK_CUR ? int64_t(cursor.at) : whence == SEEK_END ? int64_t(picture_size) : 0);
    if (target < 0 || uint64_t(target) > picture_size) return AVERROR(EINVAL);
    cursor.at = size_t(target);
    return target;
}
inline void release_io(AVIOContext* io) {
    if (!io) return;
    delete static_cast<Cursor*>(io->opaque);
    av_freep(&io->buffer);
    avio_context_free(&io);
}
// The format is already known. Probing again would miss a PNG whose animation starts after long metadata.
inline int open_media(AVFormatContext** format, AVDictionary** options, const char* name) {
    auto* context = avformat_alloc_context();
    auto* buffer = static_cast<uint8_t*>(av_malloc(65536));
    auto* cursor = new Cursor;
    auto* io = context && buffer ? avio_alloc_context(buffer, 65536, 0, cursor, media_read, nullptr, media_seek) : nullptr;
    if (!io) { avformat_free_context(context); av_free(buffer); delete cursor; return AVERROR(ENOMEM); }
    context->pb = io;
    av_dict_set(options, "codec_whitelist", "gif,apng", 0);
    const auto* kind = av_find_input_format(name);
    const int code = kind ? avformat_open_input(&context, "", kind, options) : AVERROR_DEMUXER_NOT_FOUND;
    if (!kind) avformat_free_context(context);
    if (code < 0) { release_io(io); return code; } // the context is gone already
    *format = context;
    return code;
}
inline void close_media(AVFormatContext** format) {
    auto* io = *format ? (*format)->pb : nullptr;
    avformat_close_input(format);
    release_io(io);
}
#endif
}
