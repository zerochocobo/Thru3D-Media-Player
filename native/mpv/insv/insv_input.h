#pragma once
// A reader of one recording file beside MPV's own. The shared FFmpeg opens the container; the bytes come through
// here, so a dropped connection is picked up where it broke and the lens MPV plays is read past, not reconnected
// around, frame by frame.
#include "insv_format.h"
#include "../disc_probe.h"
#include <fcntl.h>
#include <unistd.h>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <stdexcept>
#include <string>
#include <thread>
extern "C" {
#include <libavformat/avformat.h>
#include <libavutil/mem.h>
}

namespace quest::insv {
class Input {
    static constexpr int kBlock = 256 * 1024;
    static constexpr int64_t kReadPast = 8 * 1024 * 1024; // a gap worth reading rather than asking again
    // Files and "fd://N" are read at positions of our own through a descriptor: reopening the latter needs a
    // permission the player may not have. MPV seeks before each of its reads.
    int descriptor = -1;
    AVIOContext* remote = nullptr;
    int64_t remote_at = 0;
    int64_t at = 0, length = -1;
    AVIOContext* bytes = nullptr;
    std::string address, authorities, proxy;

    static int read_file(void* opaque, uint8_t* to, int count) {
        auto& input = *static_cast<Input*>(opaque);
        const auto got = pread64(input.descriptor, to, static_cast<size_t>(count), input.at);
        if (got < 0) return AVERROR(errno);
        if (got == 0) return AVERROR_EOF;
        input.at += got;
        return static_cast<int>(got);
    }
    int connect(int64_t from) {
        AVDictionary* options = nullptr;
        if (!proxy.empty()) av_dict_set(&options, "http_proxy", proxy.c_str(), 0);
        av_dict_set(&options, "tls_verify", "1", 0);
        if (!authorities.empty()) av_dict_set(&options, "ca_file", authorities.c_str(), 0);
        av_dict_set(&options, "rw_timeout", "30000000", 0);
        av_dict_set(&options, "user_agent", "Thru3D (second lens)", 0);
        if (from > 0) av_dict_set_int(&options, "offset", from, 0);
        const AVIOInterruptCB interrupt{interrupted, this};
        const int status = avio_open2(&remote, address.c_str(), AVIO_FLAG_READ, &interrupt, &options);
        av_dict_free(&options);
        if (status < 0) { remote = nullptr; return status; }
        remote_at = from;
        return 0;
    }
    bool pass(int64_t gap, uint8_t* scratch, int room) {
        while (gap > 0) {
            const int got = avio_read_partial(remote, scratch, static_cast<int>(std::min<int64_t>(gap, room)));
            if (got <= 0) return false;
            remote_at += got; gap -= got;
        }
        return true;
    }
    static int read_remote(void* opaque, uint8_t* to, int count) {
        auto& input = *static_cast<Input*>(opaque);
        if (input.at >= input.length) return AVERROR_EOF;
        int status = AVERROR(EIO);
        // While opening, the caller asks once more itself; a playing film waits out about half a minute.
        const int tries = input.opening.load() ? 2 : 9;
        for (int attempt = 0; attempt < tries; ++attempt) {
            for (int wait = attempt ? 125 << std::min(attempt, 6) : 0; wait > 0 && !interrupted(&input); wait -= 25)
                std::this_thread::sleep_for(std::chrono::milliseconds(25));
            if (interrupted(&input)) return AVERROR_EXIT;
            const int64_t gap = input.at - input.remote_at;
            if (input.remote && (gap < 0 || gap > kReadPast)) avio_closep(&input.remote);
            if (!input.remote && (status = input.connect(input.at)) < 0) continue;
            if (input.pass(input.at - input.remote_at, to, count)) {
                const int got = avio_read_partial(input.remote, to, count);
                if (got > 0) { input.at += got; input.remote_at = input.at; return got; }
                status = got == 0 || got == AVERROR_EOF ? AVERROR(EIO) : got; // ended before the file does
            }
            avio_closep(&input.remote);
        }
        return interrupted(&input) ? AVERROR_EXIT : status;
    }
    static int64_t seek(void* opaque, int64_t offset, int whence) {
        auto& input = *static_cast<Input*>(opaque);
        if (whence & AVSEEK_SIZE) return input.length;
        whence &= ~AVSEEK_FORCE;
        const int64_t target = whence == SEEK_SET ? offset : whence == SEEK_CUR ? input.at + offset : input.length + offset;
        if (target < 0) return AVERROR(EINVAL);
        return input.at = target;
    }
public:
    AVFormatContext* format = nullptr;
    std::atomic<bool> stop{false};
    std::atomic<bool> yield{false};           // a seek is waiting: give up the read in hand
    std::atomic<DiscProbe*> opening{nullptr}; // the open can be cancelled with the preflight
    static int interrupted(void* opaque) {
        auto& input = *static_cast<Input*>(opaque);
        auto* probe = input.opening.load();
        return input.stop.load() || input.yield.load() || (probe && DiscProbe::interrupt(probe));
    }
    static bool network(const std::string& path) { return path.rfind("http://", 0) == 0 || path.rfind("https://", 0) == 0; }
    void open(const std::string& path, const std::string& ca, const std::string& http_proxy) {
        format = avformat_alloc_context();
        if (!format) throw std::runtime_error("context");
        format->interrupt_callback = AVIOInterruptCB{interrupted, this};
        const bool over_network = network(path);
        if (over_network) {
            address = path; authorities = ca; proxy = http_proxy;
            int status = connect(0);
            if (status < 0 && !interrupted(this)) status = connect(0);
            if (status < 0) throw std::runtime_error("open " + std::to_string(status));
            length = avio_size(remote);
        } else {
            descriptor = path.rfind("fd://", 0) == 0 ? dup(std::atoi(path.c_str() + 5)) : ::open(path.c_str(), O_RDONLY | O_CLOEXEC);
            length = descriptor >= 0 ? lseek64(descriptor, 0, SEEK_END) : -1;
        }
        auto* block = static_cast<uint8_t*>(av_malloc(kBlock));
        if (length <= 0 || !block) { av_free(block); throw std::runtime_error(over_network ? "length" : "file " + std::to_string(errno)); }
        bytes = avio_alloc_context(block, kBlock, 0, this, over_network ? read_remote : read_file, nullptr, seek);
        if (!bytes) { av_free(block); throw std::runtime_error("context"); }
        format->pb = bytes;
        format->flags |= AVFMT_FLAG_CUSTOM_IO;
        const int status = avformat_open_input(&format, path.c_str(), nullptr, nullptr);
        if (status < 0) throw std::runtime_error("open " + std::to_string(status));
    }
    // After an abandoned read or before a seek: FFmpeg otherwise keeps answering with the old failure.
    void clear() { if (bytes) { bytes->eof_reached = 0; bytes->error = 0; } }
    ReadAt reader() {
        return [this](int64_t position, void* to, size_t count) {
            if (avio_seek(format->pb, position, SEEK_SET) < 0) return false;
            auto* out = static_cast<uint8_t*>(to);
            while (count > 0) {
                const int got = avio_read(format->pb, out, static_cast<int>(std::min<size_t>(count, 1 << 20)));
                if (got <= 0) return false;
                out += got; count -= static_cast<size_t>(got);
            }
            return true;
        };
    }
    int64_t size() const { return length; }
    ~Input() {
        avformat_close_input(&format);
        if (bytes) { av_freep(&bytes->buffer); avio_context_free(&bytes); }
        if (remote) avio_closep(&remote);
        if (descriptor >= 0) ::close(descriptor);
    }
};
} // namespace quest::insv
