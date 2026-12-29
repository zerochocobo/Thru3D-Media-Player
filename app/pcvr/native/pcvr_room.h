#pragma once
// A song in one of the player's rooms: the two channels of its bus, heard from where the scene's loudspeakers stand.
// Also what the scripts say about the listener, for films as well: how the head is turned, and whose ears to use.
#include "pcvr_surround.h"

#include <functional>
#include <map>
#include <set>
extern "C" {
#include <libavutil/channel_layout.h>
#include <libswresample/swresample.h>
}
#include <godot_cpp/classes/audio_effect.hpp>
#include <godot_cpp/classes/audio_effect_instance.hpp>
#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/core/class_db.hpp>

struct PcvrRoomOrder { // the scripts put the next room here, the mixer takes it and leaves the last one
    std::mutex lock;
    std::shared_ptr<const pcvr::SoundPlace> place;
    std::unique_ptr<pcvr::SoundRun> echo;
    int number = 0;
};

// Two channels to the rooms' rate and back again. Windows may mix at any.
class PcvrRates {
    SwrContext *there = nullptr, *back = nullptr;
    int rate = 0;
    std::vector<float> done; // two by two, waiting to be taken
    void close() { swr_free(&there); swr_free(&back); rate = 0; }
    static void convert(SwrContext *by, const float *from, int count, std::vector<float> &to) {
        const size_t had = to.size();
        to.resize(had + size_t(std::max(0, swr_get_out_samples(by, count))) * 2);
        auto *into = reinterpret_cast<uint8_t *>(to.data() + had);
        const auto *source = reinterpret_cast<const uint8_t *>(from);
        const int made = swr_convert(by, &into, int((to.size() - had) / 2), &source, count);
        to.resize(had + size_t(std::max(0, made)) * 2);
    }
public:
    ~PcvrRates() { close(); }
    bool open(int from) {
        if (from == rate) return true;
        close();
        const AVChannelLayout two = AV_CHANNEL_LAYOUT_STEREO;
        const int inside = pcvr::SoundPlace::kRate;
        if (swr_alloc_set_opts2(&there, &two, AV_SAMPLE_FMT_FLT, inside, &two, AV_SAMPLE_FMT_FLT, from, 0, nullptr) < 0 || swr_init(there) < 0
                || swr_alloc_set_opts2(&back, &two, AV_SAMPLE_FMT_FLT, from, &two, AV_SAMPLE_FMT_FLT, inside, 0, nullptr) < 0 || swr_init(back) < 0) { close(); return false; }
        rate = from;
        done.assign(2 * size_t(std::max(96, from / 500)), 0.f); // The converters hold some back, and never give quite as many as came.
        return true;
    }
    void enter(const float *from, int count, std::vector<float> &to) { to.clear(); convert(there, from, count, to); }
    void leave(const std::vector<float> &from, float *to, int count) {
        convert(back, from.data(), int(from.size() / 2), done);
        const size_t ready = std::min(done.size(), size_t(count) * 2);
        std::copy_n(done.begin(), ready, to);
        std::fill(to + ready, to + size_t(count) * 2, 0.f);
        done.erase(done.begin(), done.begin() + ready);
    }
};

class PcvrRoomPart : public godot::AudioEffectInstance {
    GDCLASS(PcvrRoomPart, godot::AudioEffectInstance);
    pcvr::PlaceFeed feed;
    pcvr::PlacedSound placed;
    pcvr::PlacedMix mix{true};
    PcvrRates rates;
    std::vector<float> sound, in[2], out;
    int seen = 0, quiet = 0, rate = pcvr::SoundPlace::kRate; // the mixer's, which changes with the device
    bool working = false;
    static_assert(sizeof(godot::AudioFrame) == 2 * sizeof(float));
protected:
    static void _bind_methods() {}
public:
    bool front = true;
    std::shared_ptr<PcvrRoomOrder> order;
    void _process(const void *from, godot::AudioFrame *to, int32_t count) override {
        const auto *source = static_cast<const godot::AudioFrame *>(from);
        std::memcpy(static_cast<void *>(to), source, sizeof(*to) * count);
        if (!front || !order || count < 1) return;
        {
            std::unique_lock<std::mutex> hold(order->lock, std::try_to_lock);
            if (hold && order->number != seen) {
                seen = order->number;
                feed.go(order->place, std::move(order->echo));
            }
        }
        const bool wanted = !feed.resting() || !mix.resting();
        if (!wanted && !working) { mix.passes({}); return; }
        rate = std::max(1, int(godot::AudioServer::get_singleton()->get_mix_rate()));
        const bool other = rate != pcvr::SoundPlace::kRate;
        if (other && !rates.open(rate)) return; // the song as it is
        bool heard = false;
        for (int i = 0; i < count && !heard; ++i) heard = source[i].left != 0 || source[i].right != 0;
        quiet = heard ? 0 : std::min(quiet + count, rate * 4);
        if (other) rates.enter(&source->left, count, sound);
        else sound.assign(&source->left, &source->left + size_t(count) * 2);
        const int inside = int(sound.size() / 2);
        if (inside) {
            for (int ear = 0; ear < 2; ++ear) { in[ear].resize(inside); for (int i = 0; i < inside; ++i) in[ear][i] = sound[size_t(i) * 2 + ear]; }
            const float *const pair[2] = {in[0].data(), in[1].data()};
            feed.apply(pair, 2, inside, placed);
            mix.play(placed, inside, sound.data());
        }
        if (!other) std::copy(sound.begin(), sound.end(), &to->left);
        else {
            out.resize(size_t(count) * 2);
            rates.leave(sound, out.data(), count);
            for (int i = 0; i < count; ++i) { // The way through the converters is a little later than past them.
                const float part = wanted && working ? 1.f : wanted ? (i + 1.f) / count : 1.f - (i + 1.f) / count;
                to[i].left += (out[size_t(i) * 2] - to[i].left) * part;
                to[i].right += (out[size_t(i) * 2 + 1] - to[i].right) * part;
            }
        }
        working = wanted;
    }
    bool _process_silence() const override { return feed.place() && quiet < rate * 2; } // the echo of the last note
};

class PcvrRoom : public godot::AudioEffect {
    GDCLASS(PcvrRoom, godot::AudioEffect);
    std::shared_ptr<PcvrRoomOrder> order = std::make_shared<PcvrRoomOrder>();
    std::future<void> making;
    int made = 0, pairs = 0;
    struct Trial { std::mutex lock; std::map<int, std::vector<int16_t>> sounds; std::set<int> asked; std::future<void> working; };
    static Trial &trying() { static Trial one; return one; }
    static void work(std::function<void()> job) { // One after the other.
        auto &all = trying();
        std::lock_guard<std::mutex> hold(all.lock);
        all.working = std::async(std::launch::async, [job = std::move(job), before = std::move(all.working)]() mutable {
            if (before.valid()) before.wait();
            job();
        });
    }
protected:
    static void _bind_methods() {
        using namespace godot;
        ClassDB::bind_method(D_METHOD("set_place", "place"), &PcvrRoom::set_place);
        ClassDB::bind_static_method("PcvrRoom", D_METHOD("turn", "music", "head"), &PcvrRoom::turn);
        ClassDB::bind_static_method("PcvrRoom", D_METHOD("ears", "whose"), &PcvrRoom::ears);
        ClassDB::bind_static_method("PcvrRoom", D_METHOD("prepare", "whose"), &PcvrRoom::prepare);
        ClassDB::bind_static_method("PcvrRoom", D_METHOD("take", "whose"), &PcvrRoom::take);
    }
public:
    static void turn(bool music, godot::Quaternion head) { pcvr::head_turn(music)->set(float(head.x), float(head.y), float(head.z), float(head.w)); }
    // Working a person's ears out takes a moment, and so does what to try them with. Never on the caller's thread.
    static void ears(int whose) { work([whose] { quest::audio::EarMap::choose(whose); }); }
    static void prepare(int whose) {
        {
            auto &all = trying();
            std::lock_guard<std::mutex> hold(all.lock);
            if (all.sounds.count(whose) || !all.asked.insert(whose).second) return;
        }
        work([whose] {
            auto sound = quest::audio::ears_round(whose);
            auto &all = trying();
            std::lock_guard<std::mutex> hold(all.lock);
            all.asked.erase(whose);
            all.sounds[whose] = std::move(sound);
        });
    }
    // Empty until it is ready, and only once: 16 bits, two channels, 48000 frames a second (ears_round).
    static godot::PackedByteArray take(int whose) {
        auto &all = trying();
        std::lock_guard<std::mutex> hold(all.lock);
        godot::PackedByteArray bytes;
        const auto found = all.sounds.find(whose);
        if (found == all.sounds.end()) return bytes;
        bytes.resize(int64_t(found->second.size() * 2));
        std::memcpy(bytes.ptrw(), found->second.data(), found->second.size() * 2);
        all.sounds.erase(found);
        return bytes;
    }
    godot::Ref<godot::AudioEffectInstance> _instantiate() override { // one for every pair of loudspeakers, as in pcvr_ears.h
        const int now = std::max(1, int(godot::AudioServer::get_singleton()->get_bus_channels(0)));
        if (now != pairs || made >= pairs) made = 0;
        pairs = now;
        godot::Ref<PcvrRoomPart> part;
        part.instantiate();
        part->front = made++ == 0;
        part->order = order;
        if (part->front) { // Another device: the song goes on in the same room, whose echo the last part took with it.
            std::lock_guard<std::mutex> hold(order->lock);
            if (!order->echo) order->echo = pcvr::PlaceFeed::echo(order->place);
        }
        return part;
    }
    static void leave() { // as in pcvr_ears.h
        std::future<void> last;
        { std::lock_guard<std::mutex> hold(trying().lock); last = std::move(trying().working); }
        if (last.valid()) last.wait();
        auto *server = godot::AudioServer::get_singleton();
        if (!server) return;
        for (int bus = server->get_bus_count() - 1; bus >= 0; bus--) for (int i = server->get_bus_effect_count(bus) - 1; i >= 0; i--)
            if (godot::Object::cast_to<PcvrRoom>(server->get_bus_effect(bus, i).ptr())) server->remove_bus_effect(bus, i);
    }
    // A scene as scene_sound.gd describes it, or nothing. Songs come as two channels, so a ring of speakers changes nothing.
    void set_place(godot::String place) {
        making = std::async(std::launch::async, [order = order, text = std::string(place.utf8().get_data())] {
            auto room = text.empty() ? nullptr : pcvr::SoundPlaces::shared().get(text, "stereo");
            auto echo = pcvr::PlaceFeed::echo(room);
            std::lock_guard<std::mutex> hold(order->lock);
            order->place = std::move(room);
            order->echo = std::move(echo);
            ++order->number;
        });
    }
};
