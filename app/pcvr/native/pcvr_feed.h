#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <vector>
extern "C" {
#include <libavutil/error.h>
}

// Bytes made while they are watched: the menu of a disc. The player pushes them, the decoder's reader waits
// for more. A pause says that what was pushed is all there is to show for now, such as a still picture.
class PcvrFeed : public godot::RefCounted {
    GDCLASS(PcvrFeed, godot::RefCounted);

public:
    struct State {
        std::mutex lock;
        std::condition_variable more;
        std::deque<std::vector<uint8_t>> parts; // an empty one is a pause
        size_t at = 0;
        bool over = false, broken = false, opening = true, begun = false, starved = false;

        int read(uint8_t *buffer, int count) {
            std::unique_lock<std::mutex> guard(lock);
            const auto asked = std::chrono::steady_clock::now();
            for (;;) {
                if (broken) return AVERROR_EXIT;
                if (starved) return AVERROR_EOF;
                if (!parts.empty()) {
                    auto &part = parts.front();
                    // FFmpeg asks again after an end. It stays one until go_on(), or its last picture is lost.
                    if (part.empty()) return AVERROR_EOF;
                    const size_t n = std::min(size_t(count), part.size() - at);
                    memcpy(buffer, part.data() + at, n);
                    if ((at += n) == part.size()) { parts.pop_front(); at = 0; }
                    begun = true;
                    return int(n);
                }
                if (over) return AVERROR_EOF;
                // The headers of a menu that has nothing more to say are complete as they are.
                const auto waited = std::chrono::steady_clock::now() - asked;
                if (opening && waited > std::chrono::milliseconds(begun ? 700 : 20000)) starved = true;
                more.wait_for(guard, std::chrono::milliseconds(50));
            }
        }
        // There is more behind the pause the reader stands at.
        bool waiting() { std::lock_guard<std::mutex> guard(lock); return !parts.empty() && (parts.size() > 1 || !parts.front().empty()); }
        void go_on() { std::lock_guard<std::mutex> guard(lock); if (!parts.empty() && parts.front().empty()) parts.pop_front(); }
        bool live() { std::lock_guard<std::mutex> guard(lock); return !over && !broken; }
        void settle() { std::lock_guard<std::mutex> guard(lock); opening = starved = false; }
        void end(bool now) {
            std::lock_guard<std::mutex> guard(lock);
            over = true;
            broken |= now;
            more.notify_all();
        }
    };

    static constexpr const char *SCHEME = "pcvr-feed://";
    std::shared_ptr<State> state = std::make_shared<State>();
    static std::shared_ptr<State> find(const godot::String &address) {
        std::lock_guard<std::mutex> guard(table().lock);
        const auto it = table().open.find(address.trim_prefix(SCHEME).to_int());
        return it == table().open.end() ? nullptr : it->second.lock();
    }
    PcvrFeed() {
        std::lock_guard<std::mutex> guard(table().lock);
        id = ++table().last;
        table().open[id] = state;
    }
    ~PcvrFeed() {
        state->end(true);
        std::lock_guard<std::mutex> guard(table().lock);
        table().open.erase(id);
    }
    godot::String address() const { return godot::String(SCHEME) + godot::String::num_int64(id); }
    // From any thread.
    void push(const godot::PackedByteArray &data, int64_t from) {
        if (from < 0 || from >= data.size()) return;
        std::vector<uint8_t> part(data.ptr() + from, data.ptr() + data.size());
        std::lock_guard<std::mutex> guard(state->lock);
        state->parts.push_back(std::move(part));
        state->more.notify_all();
    }
    void pause() {
        std::lock_guard<std::mutex> guard(state->lock);
        if (!state->parts.empty() && state->parts.back().empty()) return;
        state->parts.push_back({});
        state->more.notify_all();
    }
    void finish() { state->end(false); }
    void close() { state->end(true); }

protected:
    static void _bind_methods() {
        godot::ClassDB::bind_method(godot::D_METHOD("address"), &PcvrFeed::address);
        godot::ClassDB::bind_method(godot::D_METHOD("push", "data", "from"), &PcvrFeed::push);
        godot::ClassDB::bind_method(godot::D_METHOD("pause"), &PcvrFeed::pause);
        godot::ClassDB::bind_method(godot::D_METHOD("finish"), &PcvrFeed::finish);
        godot::ClassDB::bind_method(godot::D_METHOD("close"), &PcvrFeed::close);
    }

private:
    struct Table { std::mutex lock; std::map<int64_t, std::weak_ptr<State>> open; int64_t last = 0; };
    static Table &table() { static Table all; return all; }
    int64_t id = 0;
};
