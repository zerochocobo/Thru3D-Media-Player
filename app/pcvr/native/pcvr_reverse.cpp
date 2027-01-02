#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d3d11_4.h>
#include <dxgi1_4.h>
#include <wrl/client.h>
#include "pcvr_reverse_picture.h"
#include "reverse_plan.h"
#include <chrono>
#include <condition_variable>
#include <deque>
#include <list>
#include <mutex>
#include <thread>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
#include <libavutil/mathematics.h>
#include <libswscale/swscale.h>
}

using Microsoft::WRL::ComPtr;
using namespace quest::reverse;

namespace {
using Clock = std::chrono::steady_clock;
constexpr int64_t kSecond = 1000000;
constexpr int64_t kShortest = 750000;          // groups of pictures are read together up to this much film
constexpr size_t kAhead = size_t(192) << 20;   // compressed film kept read
constexpr size_t kLargest = size_t(640) << 20; // one group
constexpr int64_t kNever = std::numeric_limits<int64_t>::max();
struct Failure { PcvrReverse::Fault fault; std::string why; };
int64_t now_ns() { return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now().time_since_epoch()).count(); }
using Packet = std::shared_ptr<AVPacket>;

// Film between two keyframes (or a few short ones), in decoding order, with what its last pictures need.
struct Group {
    uint64_t turn = 0;
    int64_t start = 0, end = 0, from = 0;
    std::vector<Packet> packets;
    std::vector<quest::reverse::Picture> pictures;
    size_t bytes = 0;
};

struct Locked {
    AVD3D11VADeviceContext *hw;
    explicit Locked(AVD3D11VADeviceContext *card) : hw(card) { hw->lock(hw->lock_ctx); }
    ~Locked() { hw->unlock(hw->lock_ctx); }
};

// The full name, so that long ones work too.
std::wstring whole(std::wstring path) {
    for (auto &letter : path) if (letter == L'/') letter = L'\\';
    if (path.rfind(L"\\\\?\\", 0) == 0) return path;
    if (path.rfind(L"\\\\", 0) == 0) return L"\\\\?\\UNC\\" + path.substr(2);
    return path.size() > 2 && path[1] == L':' ? L"\\\\?\\" + path : path;
}

AVPixelFormat on_card(AVCodecContext *context, const AVPixelFormat *formats) {
    // As in the film's own decoder: some HEVC Main 10 tracks carry 8-bit surfaces.
    if (context->codec_id == AV_CODEC_ID_HEVC) {
        context->hwaccel_flags &= ~AV_HWACCEL_FLAG_ALLOW_PROFILE_MISMATCH;
        if (context->profile == FF_PROFILE_HEVC_MAIN_10 && context->sw_pix_fmt == AV_PIX_FMT_YUV420P) context->hwaccel_flags |= AV_HWACCEL_FLAG_ALLOW_PROFILE_MISMATCH;
    }
    for (auto each = formats; *each != AV_PIX_FMT_NONE; ++each) if (*each == AV_PIX_FMT_D3D11) return *each;
    return AV_PIX_FMT_NONE; // The other decoder is asked next.
}
} // namespace

struct PcvrReverse::Core {
    const Wish config;
    State state;
    HANDLE file = INVALID_HANDLE_VALUE;
    int64_t file_size = 0;
    AVFormatContext *format = nullptr;
    AVIOContext *bytes = nullptr;
    AVStream *stream = nullptr;
    int64_t zero = 0;
    Codec codec_kind = Codec::other;
    bool prefixed = false;
    Film film;
    std::vector<Gear> all;

    std::mutex mutex;
    std::condition_variable changed;
    bool stopping = false, playing;
    std::atomic<bool> halted{false}, yield{false}, opened{false}; // a seek breaks off a read, but not the opening
    uint64_t turn = 1;              // counts the seeks
    int64_t wanted;                 // where the newest one starts
    std::deque<Group> groups;       // read, last of the film first
    size_t group_bytes = 0;
    bool reading = false, read_all = false, decoded_all = false;
    std::deque<Picture *> ready;    // decoded, in the order shown
    std::vector<Picture *> spare;
    std::list<Picture> pictures;    // the decoder's thread
    uint64_t owed = 1;              // the seek whose first picture is still to be shown, whatever `playing` is
    std::atomic<bool> behind{false};
    int64_t clock_ns = 0, clock_us = 0; // when which place of the film was due; the player's thread, as the next three
    bool ticking = false;
    uint64_t drawn = 0;             // the seek the clock belongs to
    bool dry = false;               // the next picture was asked for before it was there
    const Clock::time_point began = Clock::now();
    std::thread reader, decoder;

    explicit Core(const Wish &wish) : config(wish), playing(wish.playing), wanted(std::max<int64_t>(wish.from_us, 0)) {
        state.phase = STARTING; state.position_us = wanted;
        decoder = std::thread([this] { run([this] { decode(); }); });
        reader = std::thread([this] { run([this] { read(); }); });
    }
    ~Core() {
        { std::lock_guard<std::mutex> lock(mutex); stopping = true; }
        halted = true;
        changed.notify_all();
        // A share that does not answer must not hold the player.
        while (WaitForSingleObject(reader.native_handle(), 20) == WAIT_TIMEOUT) CancelSynchronousIo(reader.native_handle());
        reader.join();
        decoder.join();
        ready.clear(); spare.clear(); pictures.clear();
        if (format) avformat_close_input(&format);
        if (bytes) { av_freep(&bytes->buffer); avio_context_free(&bytes); }
        if (file != INVALID_HANDLE_VALUE) CloseHandle(file);
    }
    template <class Work> void run(Work work) {
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
        try { work(); }
        catch (const Failure &failure) { fail(failure.fault, failure.why); }
        catch (const std::bad_alloc &) { fail(MEMORY, "memory"); }
        catch (const std::exception &failure) { fail(OPEN, failure.what()); }
    }
    void fail(Fault fault, const std::string &why) {
        {
            std::lock_guard<std::mutex> lock(mutex);
            if (stopping) return;
            stopping = true;
            state.fault = fault;
            state.phase = FAILED;
        }
        halted = true;
        std::fprintf(stderr, "Playing backwards stopped: fault %d, %s\n", int(fault), why.c_str());
        changed.notify_all();
    }
    void seek(int64_t position) {
        std::lock_guard<std::mutex> lock(mutex);
        if (stopping) return;
        wanted = std::max<int64_t>(position, 0);
        owed = ++turn;
        groups.clear(); group_bytes = 0;
        read_all = decoded_all = false;
        spare.insert(spare.end(), ready.begin(), ready.end()); ready.clear();
        yield = true;
        state.phase = STARTING; // until its first picture is on show
        changed.notify_all();
    }
    void play(bool wish) {
        std::lock_guard<std::mutex> lock(mutex);
        playing = wish;
        changed.notify_all();
    }

    // ---- the file
    static int read_bytes(void *self, uint8_t *to, int count) {
        auto &core = *static_cast<Core *>(self);
        if (core.halted || (core.yield && core.opened)) return AVERROR_EXIT;
        DWORD got = 0;
        if (!ReadFile(core.file, to, DWORD(count), &got, nullptr)) return core.halted ? AVERROR_EXIT : AVERROR(EIO);
        return got ? int(got) : AVERROR_EOF;
    }
    static int64_t seek_bytes(void *self, int64_t at, int whence) {
        auto &core = *static_cast<Core *>(self);
        if (whence == AVSEEK_SIZE) return core.file_size;
        LARGE_INTEGER to, now;
        to.QuadPart = at;
        return SetFilePointerEx(core.file, to, &now, whence & 3) ? now.QuadPart : AVERROR(EIO);
    }
    int64_t micros(int64_t time) const { return av_rescale_q(time - zero, stream->time_base, AVRational{1, AV_TIME_BASE}); }
    void open() {
        file = CreateFileW(whole(config.path).c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, 0, nullptr);
        LARGE_INTEGER size{};
        if (file == INVALID_HANDLE_VALUE || !GetFileSizeEx(file, &size)) throw Failure{READ, "file " + std::to_string(GetLastError())};
        file_size = size.QuadPart;
        constexpr int kBuffer = 262144;
        auto *buffer = static_cast<unsigned char *>(av_malloc(kBuffer));
        bytes = buffer ? avio_alloc_context(buffer, kBuffer, 0, this, read_bytes, nullptr, seek_bytes) : nullptr;
        format = avformat_alloc_context();
        if (!bytes || !format) throw std::bad_alloc();
        format->pb = bytes;
        format->flags |= AVFMT_FLAG_GENPTS;
        const int status = avformat_open_input(&format, "film", nullptr, nullptr);
        if (status < 0) throw Failure{OPEN, "open " + std::to_string(status)};
        // As the film's own decoder does it, for the same tracks with the same numbers.
        if (avformat_find_stream_info(format, nullptr) < 0) throw Failure{OPEN, "tracks"};
        int index = config.stream;
        if (index < 0 || index >= int(format->nb_streams) || format->streams[index]->codecpar->codec_type != AVMEDIA_TYPE_VIDEO)
            index = av_find_best_stream(format, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
        if (index < 0) throw Failure{FORMAT, "no video"};
        stream = format->streams[index];
        for (unsigned i = 0; i < format->nb_streams; ++i) format->streams[i]->discard = int(i) == index ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
        zero = config.zero != INT64_MIN ? config.zero : stream->start_time == AV_NOPTS_VALUE ? 0 : stream->start_time;
        const auto *coded = stream->codecpar;
        codec_kind = coded->codec_id == AV_CODEC_ID_H264 ? Codec::h264 : coded->codec_id == AV_CODEC_ID_HEVC ? Codec::hevc : Codec::other;
        prefixed = coded->extradata_size > 6 && coded->extradata[0] == 1;
        film.width = coded->width; film.height = coded->height;
        if (film.width <= 0 || film.height <= 0) throw Failure{FORMAT, "no size"};
        const auto rate = [](AVRational each) { const double fps = each.den ? av_q2d(each) : 0; return fps >= 1 && fps <= 240 ? fps : 0; };
        film.fps = rate(stream->avg_frame_rate) ? rate(stream->avg_frame_rate) : rate(stream->r_frame_rate) ? rate(stream->r_frame_rate) : 30;
        // How far apart the keyframes are, where the container has a list of them.
        int64_t first = kNever, last = 0; int keys = 0;
        for (int i = 0, count = avformat_index_get_entries_count(stream); i < count; ++i) {
            const auto *entry = avformat_index_get_entry(stream, i);
            if (!entry || !(entry->flags & AVINDEX_KEYFRAME)) continue;
            const int64_t time = micros(entry->timestamp);
            first = std::min(first, time); last = std::max(last, time); ++keys;
        }
        film.group_seconds = keys > 2 ? std::max(double(last - first) / (keys - 1), double(kShortest)) / kSecond : 0;
    }
    bool moved(uint64_t mine) { std::lock_guard<std::mutex> lock(mutex); return stopping || turn != mine; }
    void read() {
        open();
        uint64_t mine = 0;
        int64_t end = kNever, from = 0, reach = 0;
        std::vector<Packet> tail; // the keyframe at `end` and the pictures stored behind it but shown before it
        while (true) {
            {
                std::unique_lock<std::mutex> lock(mutex);
                reading = false;
                changed.wait(lock, [&] { return stopping || turn != mine || (!read_all && (groups.empty() || (groups.size() < 2 && group_bytes < kAhead / 2))); });
                if (stopping) return;
                if (turn != mine) { mine = turn; from = wanted; end = kNever; tail.clear(); reach = 0; yield = false; }
                reading = true;
            }
            std::vector<Group> found = gather(mine, end, from, tail, reach);
            std::lock_guard<std::mutex> lock(mutex);
            if (stopping) return;
            if (turn != mine) continue;
            if (found.empty()) read_all = true;
            for (auto &group : found) { group_bytes += group.bytes; groups.push_back(std::move(group)); }
            changed.notify_all();
        }
    }
    // The film before `end`, at least one group of it unless there is none, last first. As in reverse_player.cpp.
    std::vector<Group> gather(uint64_t mine, int64_t &end, int64_t &from, std::vector<Packet> &tail, int64_t &reach) {
        const bool opening = end == kNever;
        size_t passed = 0;
        for (int64_t back = reach;;) {
            const int64_t boundary = opening ? from + 1 : end;
            const int64_t target = boundary - 1 - back;
            const bool lowest = target <= 0;
            bytes->eof_reached = 0; bytes->error = 0;
            const int64_t raw = av_rescale_q(std::max<int64_t>(target, 0), AVRational{1, AV_TIME_BASE}, stream->time_base) + zero;
            const bool missed = av_seek_frame(format, stream->index, raw, AVSEEK_FLAG_BACKWARD) < 0 && (!lowest || av_seek_frame(format, -1, 0, AVSEEK_FLAG_BYTE) < 0);
            opened = true; // a Matroska file reads its index in the first of these, and only then
            if (missed) {
                if (moved(mine)) return {};
                if (lowest) throw Failure{READ, "seek"};
                back = std::max(back * 2, kSecond);
                continue;
            }
            std::vector<Packet> got;
            std::vector<size_t> keys;
            size_t taken = 0;
            int64_t closing = kNever; // the first keyframe past an opening read
            while (true) {
                Packet packet(av_packet_alloc(), [](AVPacket *used) { av_packet_free(&used); });
                if (!packet) throw std::bad_alloc();
                const int status = av_read_frame(format, packet.get());
                if (moved(mine)) return {};
                if (status == AVERROR_EOF) break;
                if (status < 0) throw Failure{READ, "read " + std::to_string(status)};
                if (packet->stream_index != stream->index || packet->size <= 0) continue;
                if (packet->pts == AV_NOPTS_VALUE) packet->pts = packet->dts;
                if (packet->pts == AV_NOPTS_VALUE) continue;
                const int64_t pts = micros(packet->pts);
                const bool key = packet->flags & AV_PKT_FLAG_KEY;
                if (keys.empty()) {
                    if (!key) { if (pts >= boundary + 2 * kSecond) break; continue; }
                    if (pts >= boundary) {
                        if (!lowest || !opening) break;
                        from = pts; // asked for a moment before the first picture
                    }
                }
                if (!opening) { if (key && pts >= end) break; }
                else {
                    if (packet->dts != AV_NOPTS_VALUE && micros(packet->dts) > from) break;
                    if (closing != kNever && pts > closing) break;
                    if (key && pts > from && closing == kNever) closing = pts;
                }
                if (key) keys.push_back(got.size());
                got.push_back(packet);
                taken += size_t(packet->size);
                // Landed far back: what is nearest to `end` is what is needed.
                while (taken > kAhead && keys.size() > 1) {
                    const size_t cut = keys[1];
                    for (size_t i = 0; i < cut; ++i) { taken -= size_t(got[i]->size); passed += size_t(got[i]->size); }
                    got.erase(got.begin(), got.begin() + std::ptrdiff_t(cut));
                    keys.erase(keys.begin());
                    for (auto &at : keys) at -= cut;
                    if (passed > size_t(2) << 30) throw Failure{READ, "no index"};
                }
                if (taken > kLargest) throw Failure{MEMORY, "group"};
            }
            if (keys.empty()) {
                if (lowest) return {};
                back = std::max(back * 2, kSecond);
                continue;
            }
            std::vector<Group> out;
            const auto time = [&](size_t i) { return micros(got[i]->pts); };
            // Leading pictures: stored behind the keyframe at `at`, shown before it.
            const auto leading = [&](size_t at, size_t stop) {
                std::vector<Packet> found;
                for (size_t i = at + 1; i < stop; ++i) if (time(i) < time(at)) found.push_back(got[i]);
                if (!found.empty()) found.insert(found.begin(), got[at]);
                return found;
            };
            size_t stop = got.size();
            int64_t until = opening ? from + 1 : end;
            std::vector<Packet> rest = tail;
            for (size_t n = keys.size(); n-- > 0;) {
                const size_t at = keys[n];
                const int64_t start = time(at);
                if (start >= until) { // an opening read's next keyframe
                    rest = leading(at, stop); stop = at;
                    continue;
                }
                if (until - start < kShortest && n > 0) continue; // together with the one before
                Group group;
                group.turn = mine; group.start = start; group.end = until; group.from = from;
                for (size_t i = at; i < stop; ++i) if (time(i) >= start) group.packets.push_back(got[i]);
                group.packets.insert(group.packets.end(), rest.begin(), rest.end());
                for (const auto &packet : group.packets) {
                    auto picture = inspect(codec_kind, packet->data, size_t(packet->size), prefixed);
                    picture.pts = micros(packet->pts);
                    group.pictures.push_back(picture);
                    group.bytes += size_t(packet->size);
                }
                settle(group.pictures);
                rest = leading(at, stop); stop = at; until = start;
                out.push_back(std::move(group));
            }
            if (out.empty()) { // only a keyframe past the place: further back
                if (lowest) return {};
                back = std::max(back * 2, kSecond);
                continue;
            }
            reach = out.back().end - out.back().start < kShortest ? kShortest : 0;
            end = until; tail = std::move(rest);
            return out;
        }
    }

    // ---- the decoder
    struct Context {
        AVCodecContext *codec = nullptr;
        SwsContext *scale = nullptr;
        bool hardware = false;
        void close() { avcodec_free_context(&codec); }
        ~Context() { close(); sws_freeContext(scale); }
        bool open(const AVStream *from, const AVCodec *with, bool card) {
            close();
            codec = avcodec_alloc_context3(with);
            if (!codec || avcodec_parameters_to_context(codec, from->codecpar) < 0) return false;
            codec->pkt_timebase = from->time_base;
            codec->flags |= AV_CODEC_FLAG_OUTPUT_CORRUPT; // a film may begin anew at a picture that is no full restart
            hardware = card;
            if (card) {
                if (av_hwdevice_ctx_create(&codec->hw_device_ctx, AV_HWDEVICE_TYPE_D3D11VA, nullptr, nullptr, 0) < 0) return false;
                codec->extra_hw_frames = 2;
                codec->get_format = on_card;
            } else codec->thread_count = 0;
            return avcodec_open2(codec, with, nullptr) >= 0;
        }
        bool open_card(const AVStream *from) {
            void *at = nullptr;
            while (const AVCodec *each = av_codec_iterate(&at)) {
                if (each->id != from->codecpar->codec_id || !av_codec_is_decoder(each)) continue;
                for (int i = 0; const AVCodecHWConfig *way = avcodec_get_hw_config(each, i); ++i)
                    if (way->device_type == AV_HWDEVICE_TYPE_D3D11VA && way->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX && open(from, each, true)) return true;
            }
            return false;
        }
        bool open_plain(const AVStream *from) { const auto *found = avcodec_find_decoder(from->codecpar->codec_id); return found && open(from, found, false); }
    };
    // What the graphics card still has for this program, a part of which the pictures may take.
    static double card_bytes(AVD3D11VADeviceContext *hw) {
        ComPtr<IDXGIDevice> device; ComPtr<IDXGIAdapter> adapter; ComPtr<IDXGIAdapter3> memory;
        DXGI_QUERY_VIDEO_MEMORY_INFO info{};
        if (FAILED(hw->device->QueryInterface(IID_PPV_ARGS(&device))) || FAILED(device->GetAdapter(&adapter)) || FAILED(adapter.As(&memory)) ||
            FAILED(memory->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info)) || !info.Budget) return 600e6;
        const double left = info.Budget > info.CurrentUsage ? double(info.Budget - info.CurrentUsage) : 0;
        return std::clamp(left * .4, 150e6, 1500e6);
    }
    static double plain_bytes() {
        MEMORYSTATUSEX memory{sizeof(memory)};
        return std::clamp(GlobalMemoryStatusEx(&memory) ? double(memory.ullAvailPhys) * .2 : 500e6, 200e6, 1500e6);
    }
    // From every picture of the film down to a few a second, all of them whole.
    static std::vector<Gear> steps(const Film &of) {
        std::vector<Gear> out{{1, 1}};
        for (const double rate : {30., 20., 15., 12., 10., 7.5}) if (const int every = every_for(of.fps, rate); every > out.back().every) out.push_back({1, every});
        return out;
    }
    // A place for one more picture; null when the viewer has moved on. Counts the time spent waiting for the screen.
    Picture *place(uint64_t mine, size_t most, double *waited) {
        const auto since = Clock::now();
        std::unique_lock<std::mutex> lock(mutex);
        changed.wait(lock, [&] { return stopping || turn != mine || pictures.size() < most || !spare.empty(); });
        if (stopping || turn != mine) return nullptr;
        *waited += std::chrono::duration<double>(Clock::now() - since).count();
        if (!spare.empty()) { auto *found = spare.back(); spare.pop_back(); return found; }
        pictures.emplace_back();
        return &pictures.back();
    }
    bool next(Group *group) { // of the newest seek; false: stopping
        *group = {};
        std::unique_lock<std::mutex> lock(mutex);
        while (true) {
            changed.wait(lock, [&] { return stopping || !groups.empty() || (read_all && !decoded_all); });
            if (stopping) return false;
            if (!groups.empty()) {
                *group = std::move(groups.front()); groups.pop_front();
                group_bytes -= group->bytes;
                changed.notify_all();
                return true;
            }
            decoded_all = true;
            changed.notify_all();
        }
    }
    void decode() {
        Group group;
        if (!next(&group)) return;
        Context context;
        if (!(config.gpu && context.open_card(stream)) && !context.open_plain(stream)) throw Failure{FORMAT, avcodec_get_name(stream->codecpar->codec_id)};
        size_t needed = 0;
        for (const auto &picture : group.pictures) needed += picture.needed;
        film.needed = group.pictures.empty() ? 1 : double(needed) / double(group.pictures.size());
        if (film.group_seconds <= 0) film.group_seconds = std::max(2.0, double(group.end - group.start) / kSecond);
        all = steps(film);
        const int depth = stream->codecpar->bits_per_raw_sample;
        const bool deep = depth > 8 || stream->codecpar->format == AV_PIX_FMT_YUV420P10LE;
        double pool = 0, speed = 0;
        const auto measure = [&] { // pictures kept on the card, or in the PC's memory as they are drawn
            pool = context.hardware ? card_bytes(static_cast<AVD3D11VADeviceContext *>(reinterpret_cast<AVHWDeviceContext *>(context.codec->hw_device_ctx->data)->hwctx))
                                    : plain_bytes() * (deep ? 3. : 1.5) / 4;
            speed = context.hardware ? 1.1e9 : 2.5e8; // pixels a second; the real one once seen
        };
        measure();
        size_t gear = choose(film, all, 0, speed, pool, deep);
        bool dropped = false, proven = false;
        const auto report = [&] {
            state.width = film.width; state.height = film.height; state.millifps = int(film.fps * 1000 / all[gear].every);
            std::fprintf(stderr, "Backwards: %dx%d %.2f fps, a keyframe every %.1f s, one picture in %d, %zu kept, %s, %.2f Gpx/s\n", film.width, film.height, film.fps,
                film.group_seconds, all[gear].every, store(film, all[gear], pool, deep).slots, context.hardware ? "graphics card" : "processor", speed / 1e9);
        };
        report();
        uint64_t started = 0; // the seek these groups belong to
        int groups_in = 0;
        for (bool more = true; more; more = next(&group)) {
            if (started != group.turn) { started = group.turn; groups_in = 0; }
            ++groups_in;
            int64_t below = group.from;
            for (bool again = true; again;) {
                again = false;
                const auto size = store(film, all[gear], pool, deep);
                for (const auto &pass : plan(group.pictures, group.start, group.end, below, all[gear].every, size.longest())) {
                    double waited = 0;
                    const auto since = Clock::now();
                    std::vector<Picture *> kept;
                    bool whole = false, refused = false;
                    try { whole = decode_pass(context, group, pass, size.slots, proven, &kept, &waited); }
                    catch (const Failure &) {
                        if (!context.hardware || proven) throw;
                        refused = true; // The card does not know this kind of film.
                    }
                    const double spent = std::chrono::duration<double>(Clock::now() - since).count() - waited;
                    if (!refused) avcodec_flush_buffers(context.codec);
                    {
                        std::lock_guard<std::mutex> lock(mutex);
                        const bool current = whole && !refused && !stopping && turn == group.turn;
                        if (current) ready.insert(ready.end(), kept.rbegin(), kept.rend());
                        else spare.insert(spare.end(), kept.begin(), kept.end());
                        changed.notify_all();
                        if (!current && !refused) break;
                    }
                    if (refused) {
                        if (!context.open_plain(stream)) throw Failure{DECODER, "no decoder"};
                        measure();
                        gear = choose(film, all, 0, speed, pool, deep);
                        report(); again = true; break;
                    }
                    if (!kept.empty()) proven = true;
                    below = pass.show.front() - 1;
                    // Slower than thought: fewer pictures a second. A start shortly after a keyframe leaves little to show
                    // while the whole group before it is decoded: that wait says nothing about what comes after it.
                    const bool stalled = behind.exchange(false) && groups_in > 2, seen = pass.feed.size() >= 24 && spent > 0;
                    if (seen) speed = double(pass.feed.size()) * film.pixels() / spent;
                    size_t next_gear = gear;
                    if (gear + 1 < all.size() && seen && load(film, all[gear], size.longest()) * film.pixels() * 1.02 > speed)
                        next_gear = std::max(gear + 1, choose(film, all, gear, speed * kRoom / 1.12, pool, deep));
                    else if (gear + 1 < all.size() && stalled && load(film, all[gear], size.longest()) * film.pixels() * 3 > speed) next_gear = gear + 1; // no hiccup of a busy PC
                    else if (!dropped && seen && groups_in > 1 && gear > 0) next_gear = std::min(gear, choose(film, all, 0, speed / 1.2, pool, deep)); // or faster
                    if (next_gear > gear) dropped = true;
                    if (next_gear != gear) { gear = next_gear; report(); again = true; break; }
                }
            }
        }
    }
    bool decode_pass(Context &context, const Group &group, const Pass &pass, size_t most, bool proven, std::vector<Picture *> *kept, double *waited) {
        std::unique_ptr<AVFrame, void (*)(AVFrame *)> frame(av_frame_alloc(), [](AVFrame *each) { av_frame_free(&each); });
        if (!frame) throw std::bad_alloc();
        int bad = 0;
        for (size_t at = 0; at <= pass.feed.size(); ++at) {
            if (moved(group.turn)) return false;
            int sent = avcodec_send_packet(context.codec, at < pass.feed.size() ? group.packets[pass.feed[at]].get() : nullptr);
            while (true) { // what is ready comes out before more goes in
                const int got = avcodec_receive_frame(context.codec, frame.get());
                if (got == AVERROR(EAGAIN) && sent == AVERROR(EAGAIN)) throw Failure{DECODER, "stuck"};
                if (got == AVERROR(EAGAIN) || got == AVERROR_EOF) break;
                if (got < 0) { if (++bad > 30) throw Failure{DECODER, "picture " + std::to_string(got)}; continue; }
                const int64_t stamp = frame->pts != AV_NOPTS_VALUE ? frame->pts : frame->best_effort_timestamp;
                if (stamp != AV_NOPTS_VALUE && kept->size() < pass.show.size() && std::binary_search(pass.show.begin(), pass.show.end(), micros(stamp))) {
                    auto *to = place(group.turn, most, waited);
                    if (!to) return false;
                    kept->push_back(to);
                    to->pts = micros(stamp);
                    keep(context, frame.get(), *to);
                }
                av_frame_unref(frame.get());
                if (sent == AVERROR(EAGAIN) && at < pass.feed.size()) sent = avcodec_send_packet(context.codec, group.packets[pass.feed[at]].get());
            }
            // A card that does not know this kind of film refuses at once; one that does may meet a damaged place.
            if (sent < 0 && sent != AVERROR_EOF && ++bad > (context.hardware && !proven && kept->empty() ? 2 : 30)) throw Failure{DECODER, "input " + std::to_string(sent)};
        }
        std::sort(kept->begin(), kept->end(), [](const Picture *a, const Picture *b) { return a->pts < b->pts; });
        return true;
    }
    // A copy: the decoder has only so many surfaces, and needs them back.
    void keep(Context &context, AVFrame *from, Picture &to) {
        to.hdr = from->color_trc == AVCOL_TRC_UNSPECIFIED ? context.codec->color_trc : from->color_trc;
        if (from->format == AV_PIX_FMT_D3D11) {
            auto *frames = reinterpret_cast<AVHWFramesContext *>(from->hw_frames_ctx->data);
            auto *hw = static_cast<AVD3D11VADeviceContext *>(frames->device_ctx->hwctx);
            auto *source = reinterpret_cast<ID3D11Texture2D *>(from->data[0]);
            D3D11_TEXTURE2D_DESC desc{}, have{};
            source->GetDesc(&desc);
            if (to.texture) to.texture->GetDesc(&have);
            if (!to.texture || have.Width != desc.Width || have.Height != desc.Height || have.Format != desc.Format) {
                desc.ArraySize = 1; desc.MiscFlags = 0; desc.CPUAccessFlags = 0;
                to.texture.Reset();
                if (FAILED(hw->device->CreateTexture2D(&desc, nullptr, &to.texture))) throw Failure{MEMORY, "picture store"};
            }
            {
                Locked lock(hw);
                hw->device_context->CopySubresourceRegion(to.texture.Get(), 0, 0, 0, 0, source, UINT(reinterpret_cast<uintptr_t>(from->data[1])), nullptr);
            }
            to.frame.reset(av_frame_alloc());
            if (!to.frame || av_frame_copy_props(to.frame.get(), from) < 0) throw std::bad_alloc();
            to.frame->format = from->format; to.frame->width = from->width; to.frame->height = from->height;
            to.frame->crop_left = from->crop_left; to.frame->crop_top = from->crop_top;
            to.frame->hw_frames_ctx = av_buffer_ref(from->hw_frames_ctx);
            to.frame->data[0] = reinterpret_cast<uint8_t *>(to.texture.Get());
            to.frame->color_trc = to.hdr;
            return;
        }
        to.frame.reset(); to.texture.Reset();
        if (from->width <= 0 || from->height <= 0 || int64_t(from->width) * from->height > 67108864) throw Failure{FORMAT, "size"};
        context.scale = sws_getCachedContext(context.scale, from->width, from->height, AVPixelFormat(from->format), from->width, from->height, AV_PIX_FMT_RGBA, SWS_FAST_BILINEAR, nullptr, nullptr, nullptr);
        to.width = from->width; to.height = from->height;
        const int64_t count = int64_t(to.width) * to.height * 4;
        godot::PackedByteArray drawn;
        drawn.resize(count + AV_INPUT_BUFFER_PADDING_SIZE);
        if (!context.scale || drawn.size() <= count) throw std::bad_alloc();
        if (to.hdr == AVCOL_TRC_SMPTE2084 || to.hdr == AVCOL_TRC_ARIB_STD_B67) { // as the film's own decoder draws it
            const int *matrix = sws_getCoefficients(SWS_CS_BT2020);
            sws_setColorspaceDetails(context.scale, matrix, from->color_range == AVCOL_RANGE_JPEG, matrix, 1, 0, 1 << 16, 1 << 16);
        }
        uint8_t *planes[4] = {drawn.ptrw()};
        int strides[4] = {to.width * 4};
        if (sws_scale(context.scale, from->data, from->linesize, 0, from->height, planes, strides) != from->height) throw Failure{DECODER, "colours"};
        drawn.resize(count);
        to.pixels = drawn;
    }

    // ---- the player's thread
    Picture *due() {
        std::lock_guard<std::mutex> lock(mutex);
        if (stopping) return nullptr;
        if (!playing || drawn != turn) ticking = false;
        const bool first = owed == turn;
        if (ready.empty()) {
            dry = true;
            if (decoded_all && !first && drawn == turn) state.phase = BEGINNING;
            else if (decoded_all && first) { // nothing in the whole film to begin with
                stopping = true; state.fault = FORMAT; state.phase = FAILED; changed.notify_all();
            }
            return nullptr;
        }
        if (!first) {
            if (!playing) return nullptr;
            const int64_t now = now_ns();
            if (!ticking) { ticking = true; clock_ns = now; clock_us = ready.front()->pts; }
            const int64_t place = clock_us - (now - clock_ns) / 1000, late = ready.front()->pts - place;
            if (late < -4000) return nullptr;
            if (late > (dry ? 14000 : 250000)) {
                // It was not there in time, or the player was away: the film goes on from here, and nothing is passed
                // over. Waiting for the file is not the decoder's fault, nor is a player that comes late.
                state.stalled_us += late;
                if (dry && late > 60000 && !(reading && groups.empty())) behind = true;
                clock_ns = now; clock_us = ready.front()->pts;
            } else {
                // A player with fewer pictures a second than the film keeps its speed.
                bool passed = false;
                while (ready.size() > 1 && ready[1]->pts >= place) { spare.push_back(ready.front()); ready.pop_front(); passed = true; }
                if (passed) changed.notify_all();
            }
        }
        auto *out = ready.front(); ready.pop_front();
        out->first = first; dry = false;
        if (first) { owed = 0; drawn = turn; }
        out->turn = turn;
        return out;
    }
    void shown(Picture *picture, bool well) {
        {
            std::lock_guard<std::mutex> lock(mutex);
            if (well) {
                if (picture->turn == turn) {
                    // The first one may take long to reach the screen: the time runs from there.
                    if (picture->first) { ticking = true; clock_ns = now_ns(); clock_us = picture->pts; }
                    state.position_us = std::max<int64_t>(picture->pts, 0);
                    if (!stopping) state.phase = SHOWING;
                }
                if (state.shown++ == 0) state.first_ms = int(std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - began).count());
            }
            spare.push_back(picture);
            changed.notify_all();
        }
        if (!well) fail(SURFACE, "picture");
    }
};

PcvrReverse::PcvrReverse(const Wish &wish) : core(std::make_unique<Core>(wish)) {}
PcvrReverse::~PcvrReverse() = default;
void PcvrReverse::play(bool playing) { core->play(playing); }
void PcvrReverse::seek(int64_t position_us) { core->seek(position_us); }
PcvrReverse::Picture *PcvrReverse::due() { return core->due(); }
void PcvrReverse::shown(Picture *picture, bool well) { core->shown(picture, well); }
const PcvrReverse::State &PcvrReverse::state() const { return core->state; }
