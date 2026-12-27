#pragma once
// The second lens of a recording: its own reader (of the same file, where the lens is a video track MPV leaves
// alone, or of the camera's other file), hardware decoder and image queue. MPV keeps the clock; the draw asks for the
// picture of the first lens's presentation time. The shared decoder libraries stay as they are, and every other file
// never comes here.
#include "insv_film.h"
#include "insv_input.h"
#include "insv_lens.h"
#include "nal_units.h"
#include "read_reach.h"
#include <android/log.h>
#include <media/NdkImageReader.h>
#include <media/NdkMediaCodec.h>
#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/mathematics.h>
}

namespace quest::insv {

class SecondLens {
public:
    // What the camera wrote beside the pictures, a packet a frame, in front of it in the file. On the reading thread.
    using Note = std::function<void(int64_t us, const uint8_t* data, size_t size)>;
private:
    using Clock = std::chrono::steady_clock;
    static constexpr int64_t kSame = 1500;  // microseconds: one presentation time, rounded twice
    static constexpr size_t kReady = 3;     // decoded pictures waiting, beside the one on show
    struct Picture { int64_t pts; AImage* image; };
    std::unique_ptr<Input> input;
    const int notes;                        // the stream they are in, or -1
    const Note note;
    Reach reach;
    AVStream* stream = nullptr;
    const char* mime = "video/hevc";
    std::vector<uint8_t> parameters;        // sent again before every keyframe: a flush may drop them
    AMediaCodec* codec = nullptr;
    AImageReader* reader = nullptr;
    std::vector<int64_t> keys;              // keyframe times, ascending
    int64_t zero = 0;                       // the container's start time, which MPV takes off as well
    std::thread worker, loader;
    std::mutex mutex;
    std::condition_variable changed;
    std::deque<AVPacket*> packets;          // read and not yet decoded, in file order
    size_t packet_bytes = 0;
    int64_t loaded = INT64_MIN;             // the latest time among everything read since the last seek
    int64_t place = 0;                      // where the film is: the last seek, then each picture shown
    uint64_t turn = 0;                      // counts the seeks; the loader follows the newest
    bool loaded_all = false, begun = false;
    bool hungry = false;                    // the film is held until enough has arrived
    Clock::time_point hungry_since{};
    Clock::time_point bare_since{};         // nothing read and nothing decoded is left since
    std::deque<Picture> ready;
    Picture held{INT64_MIN, nullptr};
    int64_t target = INT64_MIN, skip = INT64_MIN; // a seek for the worker; pictures before `skip` are not kept
    int64_t fed = INT64_MIN, decoded = INT64_MIN;
    int64_t asked = INT64_MIN;              // the time asked for last
    Clock::time_point given{};              // the first packet after the last seek was taken for the decoder
    Clock::time_point hinted{};             // a seek announced and not yet reached
    uint64_t hints = 0;
    bool drained = false, stopping = false;
    std::atomic<bool> broken{false};

    int64_t keyframe(int64_t pts) const {
        const auto next = std::upper_bound(keys.begin(), keys.end(), pts + kSame);
        return next == keys.begin() ? (keys.empty() ? 0 : keys.front()) : *(next - 1);
    }
    int64_t micros(int64_t pts) const { return av_rescale_q(pts, stream->time_base, AV_TIME_BASE_Q) - zero; }
    void drop_ready() { for (auto& picture : ready) AImage_delete(picture.image); ready.clear(); }
    void drop_packets() { for (auto*& packet : packets) av_packet_free(&packet); packets.clear(); packet_bytes = 0; }
    void request(int64_t pts) {
        target = skip = place = pts;
        reach.moved();
        drained = false;
        fed = decoded = INT64_MIN;
        bare_since = given = {};
        drop_ready();
        // Already read, as in MPV's own cache: go on from there and keep what follows.
        const int64_t key = keyframe(pts);
        const auto found = std::find_if(packets.begin(), packets.end(), [&](const AVPacket* packet) {
            return (packet->flags & AV_PKT_FLAG_KEY) && std::llabs(micros(packet->pts) - key) <= kSame; });
        if (found != packets.end()) {
            for (auto at = packets.begin(); at != found; ++at) { packet_bytes -= static_cast<size_t>((*at)->size); av_packet_free(&*at); }
            packets.erase(packets.begin(), found);
        } else {
            drop_packets();
            loaded_all = false;
            loaded = INT64_MIN;
            ++turn;
            input->yield = true;
        }
        changed.notify_all();
    }
    bool wants_more() const {
        return !loaded_all && reach.more(loaded, place, packet_bytes, begun);
    }
    void fail(const char* cause) {
        if (!broken.exchange(true)) __android_log_print(ANDROID_LOG_WARN, "QuestInsv", "Second lens stopped: %s", cause);
        std::lock_guard<std::mutex> lock(mutex);
        changed.notify_all();
    }
    // Reads the lens's packets. Alone on the container once the decoder runs.
    void load() {
        AVPacket* packet = av_packet_alloc();
        uint64_t mine = 0;
        while (packet && !broken) {
            int64_t seek = INT64_MIN;
            {
                std::unique_lock<std::mutex> lock(mutex);
                changed.wait(lock, [&] { return stopping || broken || turn != mine || wants_more(); });
                if (stopping || broken) break;
                if (turn != mine) { mine = turn; seek = skip; input->yield = false; }
            }
            if (seek != INT64_MIN) {
                input->clear();
                const int64_t at = av_rescale_q(keyframe(seek) + zero, AV_TIME_BASE_Q, stream->time_base);
                if (av_seek_frame(input->format, stream->index, at, AVSEEK_FLAG_BACKWARD) < 0) { fail("seek"); break; }
            }
            const int status = av_read_frame(input->format, packet);
            if (status >= 0 && packet->stream_index != stream->index) {
                if (packet->stream_index == notes && packet->pts != AV_NOPTS_VALUE && packet->size > 0)
                    note(av_rescale_q(packet->pts, input->format->streams[notes]->time_base, AV_TIME_BASE_Q) - zero, packet->data, static_cast<size_t>(packet->size));
                av_packet_unref(packet);
                continue;
            }
            std::unique_lock<std::mutex> lock(mutex);
            if (stopping) break;
            if (turn != mine) { av_packet_unref(packet); continue; } // a newer seek
            if (status == AVERROR_EOF) loaded_all = true;
            else if (status < 0) { lock.unlock(); fail("read"); break; }
            else {
                AVPacket* kept = av_packet_alloc();
                if (!kept) { lock.unlock(); fail("memory"); break; }
                av_packet_move_ref(kept, packet);
                if (kept->pts == AV_NOPTS_VALUE) kept->pts = kept->dts;
                packets.push_back(kept);
                packet_bytes += static_cast<size_t>(kept->size);
                loaded = std::max(loaded, micros(kept->pts));
            }
            changed.notify_all();
        }
        av_packet_free(&packet);
    }
    void run() {
        AVPacket* packet = nullptr;
        bool ended = false;
        while (!broken) {
            int64_t seek = INT64_MIN, from;
            bool room, last = false;
            {
                std::lock_guard<std::mutex> lock(mutex);
                if (stopping) break;
                std::swap(seek, target);
                from = skip;
                room = ready.size() < kReady;
                if (seek != INT64_MIN) { av_packet_free(&packet); ended = false; }
                if (!packet && !packets.empty()) {
                    packet = packets.front(); packets.pop_front();
                    packet_bytes -= static_cast<size_t>(packet->size);
                    if (given == Clock::time_point{}) given = Clock::now();
                    changed.notify_all();
                } else last = !packet && loaded_all;
            }
            if (seek != INT64_MIN && AMediaCodec_flush(codec) != AMEDIA_OK) { fail("flush"); break; }
            bool progress = false;
            if (!ended && (packet || last)) {
                const auto slot = AMediaCodec_dequeueInputBuffer(codec, 0);
                if (slot >= 0) {
                    if (!packet) {
                        if (AMediaCodec_queueInputBuffer(codec, slot, 0, 0, 0, AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) != AMEDIA_OK) { fail("end"); break; }
                        ended = true;
                    } else {
                        size_t capacity = 0;
                        uint8_t* buffer = AMediaCodec_getInputBuffer(codec, slot, &capacity);
                        const size_t bytes = buffer ? start_codes(packet->flags & AV_PKT_FLAG_KEY ? &parameters : nullptr,
                            packet->data, static_cast<size_t>(packet->size), buffer, capacity) : 0;
                        if (!bytes) { fail("input size"); break; }
                        const int64_t pts = micros(packet->pts);
                        if (AMediaCodec_queueInputBuffer(codec, slot, 0, bytes, static_cast<uint64_t>(std::max<int64_t>(pts, 0)), 0) != AMEDIA_OK) { fail("input"); break; }
                        av_packet_free(&packet);
                        std::lock_guard<std::mutex> lock(mutex);
                        if (target == INT64_MIN) fed = pts;
                    }
                    progress = true;
                } else if (slot != AMEDIACODEC_INFO_TRY_AGAIN_LATER) { fail("input slot"); break; }
            }
            if (room) {
                AMediaCodecBufferInfo info{};
                const auto slot = AMediaCodec_dequeueOutputBuffer(codec, &info, progress ? 0 : 3000);
                if (slot >= 0) {
                    progress = true;
                    const bool empty = info.size == 0 && (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
                    const bool keep = !empty && (from == INT64_MIN || info.presentationTimeUs >= from - kSame);
                    if (AMediaCodec_releaseOutputBuffer(codec, slot, keep) != AMEDIA_OK) { fail("output"); break; }
                    AImage* image = nullptr;
                    for (int wait = 0; keep && !image && wait < 400; ++wait) {
                        const auto status = AImageReader_acquireNextImage(reader, &image);
                        if (status != AMEDIA_OK && status != AMEDIA_IMGREADER_NO_BUFFER_AVAILABLE) break;
                        if (!image) std::this_thread::sleep_for(std::chrono::microseconds(100));
                    }
                    if (keep && !image) { fail("image"); break; }
                    std::lock_guard<std::mutex> lock(mutex);
                    if (target != INT64_MIN) { if (image) AImage_delete(image); } // a newer seek
                    else {
                        if (!empty) decoded = info.presentationTimeUs;
                        if (image) ready.push_back({info.presentationTimeUs, image});
                        if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) drained = true;
                    }
                    changed.notify_all();
                } else if (slot != AMEDIACODEC_INFO_TRY_AGAIN_LATER && slot != AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED &&
                           slot != AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED) { fail("decoder"); break; }
            }
            if (!progress && (!room || ended)) {
                std::unique_lock<std::mutex> lock(mutex);
                if (!stopping && target == INT64_MIN && (ready.size() >= kReady || drained)) changed.wait_for(lock, std::chrono::milliseconds(20));
            }
        }
        av_packet_free(&packet);
    }
public:
    std::atomic<uint64_t> matched{0}, missed{0};
    std::atomic<int64_t> longest_wait_ms{0};
    // `source` is positioned anywhere; `index` is the second lens's stream, `notes_index` that of the notes or -1.
    SecondLens(std::unique_ptr<Input> source, int index, int64_t start_us, const ReadAhead& ahead, int notes_index = -1, Note on_note = {}) :
        input(std::move(source)), notes(notes_index), note(std::move(on_note)), reach(ahead) {
        stream = input->format->streams[index];
        for (unsigned i = 0; i < input->format->nb_streams; ++i)
            input->format->streams[i]->discard = static_cast<int>(i) == index || static_cast<int>(i) == notes ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
        zero = input->format->start_time == AV_NOPTS_VALUE ? 0 : input->format->start_time;
        for (int i = 0, count = avformat_index_get_entries_count(stream); i < count; ++i) {
            const auto* entry = avformat_index_get_entry(stream, i);
            if (entry && (entry->flags & AVINDEX_KEYFRAME)) keys.push_back(micros(entry->timestamp));
        }
        std::sort(keys.begin(), keys.end());
        const auto* coded = stream->codecpar;
        const auto box = static_cast<size_t>(std::max(coded->extradata_size, 0));
        if (coded->codec_id == AV_CODEC_ID_HEVC) parameters = hevc_parameter_sets(coded->extradata, box);
        else if (coded->codec_id == AV_CODEC_ID_H264) { mime = "video/avc"; parameters = avc_parameter_sets(coded->extradata, box); }
        ANativeWindow* window = nullptr;
        AMediaFormat* format = nullptr;
        try {
            if (parameters.empty()) throw std::runtime_error("track format");
            if (AImageReader_newWithUsage(coded->width, coded->height, AIMAGE_FORMAT_PRIVATE, AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE,
                                          static_cast<int32_t>(kReady) + 2, &reader) != AMEDIA_OK ||
                AImageReader_getWindow(reader, &window) != AMEDIA_OK) throw std::runtime_error("image reader");
            codec = AMediaCodec_createDecoderByType(mime);
            format = AMediaFormat_new();
            if (!codec || !format) throw std::runtime_error("decoder");
            AMediaFormat_setString(format, AMEDIAFORMAT_KEY_MIME, mime);
            AMediaFormat_setInt32(format, AMEDIAFORMAT_KEY_WIDTH, coded->width);
            AMediaFormat_setInt32(format, AMEDIAFORMAT_KEY_HEIGHT, coded->height);
            AMediaFormat_setInt32(format, AMEDIAFORMAT_KEY_MAX_INPUT_SIZE, 8 * 1024 * 1024);
            AMediaFormat_setInt32(format, "allow-frame-drop", 0);
            AMediaFormat_setInt32(format, "priority", 0);
            const double rate = stream->avg_frame_rate.den ? av_q2d(stream->avg_frame_rate) : 0;
            if (rate >= 1 && rate <= 240) AMediaFormat_setInt32(format, "operating-rate", static_cast<int32_t>(std::ceil(rate - 0.01)));
            if (AMediaCodec_configure(codec, format, window, nullptr, 0) != AMEDIA_OK || AMediaCodec_start(codec) != AMEDIA_OK)
                throw std::runtime_error("decoder start");
            AMediaFormat_delete(format);
        } catch (...) {
            if (format) AMediaFormat_delete(format);
            release();
            throw;
        }
        request(start_us);
        loader = std::thread([this] { load(); });
        worker = std::thread([this] { run(); });
    }
    ~SecondLens() {
        cancel();
        if (worker.joinable()) worker.join();
        if (loader.joinable()) loader.join();
        if (codec) AMediaCodec_stop(codec);
        release();
    }
    // MPV is about to seek there: start on the same keyframe now rather than when its first picture asks.
    void hint(int64_t pts, Seek kind) {
        std::lock_guard<std::mutex> lock(mutex);
        hinted = Clock::now();
        ++hints;
        if (kind == Seek::next_keyframe) {
            const auto next = std::lower_bound(keys.begin(), keys.end(), pts - kSame);
            if (next != keys.end()) pts = *next;
        } else if (kind == Seek::keyframe) pts = keyframe(pts);
        request(pts);
    }
    // The picture of `pts`; it stays valid until the next call. Null when it has not come (`stale` then holds the
    // last one shown, from less than a second away, or null). A picture following the one before is waited for
    // briefly, so a slow decoder costs one lens's motion and not the film's pace; the first after a seek, which
    // may be all a paused film shows, for as long as decoding up to it can take.
    AHardwareBuffer* match(int64_t pts, AHardwareBuffer** stale) {
        const auto began = Clock::now();
        AHardwareBuffer* out = nullptr;
        *stale = nullptr;
        std::unique_lock<std::mutex> lock(mutex);
        const bool following = asked != INT64_MIN && pts >= asked - kSame && pts - asked < 150000;
        asked = pts;
        const auto before = hints;
        const auto deadline = began + std::chrono::milliseconds(following ? 60 : reach.ahead.network ? 8000 : 2500);
        while (true) {
            if (held.image && std::llabs(held.pts - pts) <= kSame) break;
            bool freed = false;
            while (!ready.empty() && ready.front().pts < pts - kSame) { AImage_delete(ready.front().image); ready.pop_front(); freed = true; }
            if (freed) changed.notify_all();
            if (!ready.empty() && ready.front().pts <= pts + kSame) {
                if (held.image) AImage_delete(held.image);
                held = ready.front(); ready.pop_front();
                hinted = {};
                place = pts;
                begun = true;
                changed.notify_all();
                break;
            }
            if (broken || stopping || hints != before) break; // a seek has come: this picture is not kept
            if (target == INT64_MIN) {
                const bool passed = !ready.empty() || (decoded != INT64_MIN && decoded > pts + kSame) || (skip != INT64_MIN && skip > pts + kSame);
                // Behind by more than the decoder can hold: go to the keyframe rather than decode up to it.
                const bool far = fed != INT64_MIN && keyframe(pts) > fed + kSame;
                // Pictures from before an announced seek may still come through: do not leave its place for them.
                const auto settle = hinted + std::chrono::milliseconds(250);
                if ((passed || far) && Clock::now() < settle) {
                    if (changed.wait_until(lock, std::min(deadline, settle)) == std::cv_status::timeout && Clock::now() >= deadline) break;
                    continue;
                }
                // Seen once in some sixty seeks: the decoder takes packets after its flush and never gives a picture.
                // Another flush brings it back.
                const bool mute = decoded == INT64_MIN && given != Clock::time_point{} && Clock::now() - given > std::chrono::milliseconds(700);
                if (mute) __android_log_print(ANDROID_LOG_WARN, "QuestInsv", "Second lens's decoder is silent at %lld: starting it again", static_cast<long long>(pts));
                if (passed || far || mute) request(pts);
                else if (drained) break; // this track ended a frame or two before the first lens's
            }
            if (Clock::now() >= deadline) break;
            changed.wait_until(lock, std::min(deadline, Clock::now() + std::chrono::milliseconds(100)));
        }
        const auto waited = std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - began).count();
        if (waited > longest_wait_ms) longest_wait_ms = waited;
        if (waited > 500) __android_log_print(ANDROID_LOG_INFO, "QuestInsv",
            "Second lens waited %lld ms for %lld: held %lld ready %zu first %lld skip %lld target %d fed %lld decoded %lld packets %zu loaded %lld drained %d hinted %d",
            static_cast<long long>(waited), static_cast<long long>(pts), static_cast<long long>(held.image ? held.pts : -1), ready.size(),
            static_cast<long long>(ready.empty() ? -1 : ready.front().pts), static_cast<long long>(skip), target != INT64_MIN,
            static_cast<long long>(fed), static_cast<long long>(decoded), packets.size(), static_cast<long long>(loaded), drained, hints != before);
        if (held.image) {
            AHardwareBuffer* buffer = nullptr;
            if (AImage_getHardwareBuffer(held.image, &buffer) == AMEDIA_OK && buffer) {
                if (std::llabs(held.pts - pts) <= kSame) out = buffer;
                else if (std::llabs(held.pts - pts) < 1000000) *stale = buffer;
            }
        }
        ++(out ? matched : missed);
        return out;
    }
    bool failed() const { return broken; }
    // Whether the film should wait: over a network this lens may fall behind while MPV still has its own to play.
    bool short_of_data() {
        std::lock_guard<std::mutex> lock(mutex);
        if (!reach.ahead.network || broken || stopping || !begun || loaded_all) return hungry = false;
        if (hungry) {
            const auto waited = std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - hungry_since).count();
            if (reach.enough(loaded, place, packet_bytes, begun, waited)) hungry = false;
        } else if (packets.empty() && ready.empty()) {
            const auto now = Clock::now();
            if (bare_since == Clock::time_point{}) bare_since = now;
            else if (now - bare_since > std::chrono::milliseconds(200)) { hungry = true; hungry_since = now; }
        } else bare_since = {};
        return hungry;
    }
    // One file for both lenses: MPV has read up to `us`. Within the shared window its bytes are fetched once; a reader
    // that has run further ahead fetches its own, and a link with little to spare would never bring the two together.
    void beside(int64_t us) {
        std::lock_guard<std::mutex> lock(mutex);
        const bool wanted = wants_more();
        reach.beside(us);
        if (!wanted && wants_more()) changed.notify_all();
    }
    int64_t ahead_ms() {
        std::lock_guard<std::mutex> lock(mutex);
        return loaded == INT64_MIN ? 0 : std::max<int64_t>(0, (loaded - place) / 1000);
    }
    // The film is closing: nothing waits any more.
    void cancel() {
        input->stop = true;
        std::lock_guard<std::mutex> lock(mutex);
        stopping = true;
        changed.notify_all();
    }
private:
    void release() {
        drop_ready(); drop_packets();
        if (held.image) AImage_delete(held.image);
        held.image = nullptr;
        if (codec) AMediaCodec_delete(codec);
        if (reader) AImageReader_delete(reader);
        codec = nullptr; reader = nullptr;
    }
};
} // namespace quest::insv
