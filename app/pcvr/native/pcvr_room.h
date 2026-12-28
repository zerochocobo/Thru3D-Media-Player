#pragma once
// A song in one of the player's rooms: the two channels of its bus, heard from where the scene's loudspeakers stand.
#include "pcvr_surround.h"
#include <godot_cpp/classes/audio_effect.hpp>
#include <godot_cpp/classes/audio_effect_instance.hpp>
#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/core/class_db.hpp>

struct PcvrRoomOrder { // the scripts put the next run here, the mixer takes it and leaves the last one
    std::mutex lock;
    std::unique_ptr<pcvr::SoundRun> run;
    int number = 0, rate = 48000;
};

class PcvrRoomPart : public godot::AudioEffectInstance {
    GDCLASS(PcvrRoomPart, godot::AudioEffectInstance);
    std::unique_ptr<pcvr::SoundRun> run;
    std::vector<float> in[2], out[2];
    int seen = 0, quiet = 0;
    // mix: 0 all of the run, 1 away from it, 2 towards it
    void add(godot::AudioFrame *to, int count, int mix) {
        const float *const from[2] = {in[0].data(), in[1].data()};
        run->run(from, count, out[0].data(), out[1].data());
        for (int i = 0; i < count; ++i) {
            const float part = !mix ? 1.f : mix == 1 ? 1.f - (i + 1.f) / count : (i + 1.f) / count;
            to[i].left += (out[0][i] - to[i].left) * part;
            to[i].right += (out[1][i] - to[i].right) * part;
        }
    }
protected:
    static void _bind_methods() {}
public:
    bool front = true;
    std::shared_ptr<PcvrRoomOrder> order;
    void _process(const void *from, godot::AudioFrame *to, int32_t count) override {
        const auto *source = static_cast<const godot::AudioFrame *>(from);
        std::memcpy(static_cast<void *>(to), source, sizeof(*to) * count);
        if (!front || !order) return;
        std::unique_lock<std::mutex> hold(order->lock, std::try_to_lock);
        const bool change = hold && order->number != seen;
        if (!run && !change) return;
        bool sound = false;
        for (int ear = 0; ear < 2; ++ear) { in[ear].resize(count); out[ear].resize(count); }
        for (int i = 0; i < count; ++i) {
            in[0][i] = source[i].left; in[1][i] = source[i].right;
            sound |= source[i].left != 0 || source[i].right != 0;
        }
        quiet = sound ? 0 : std::min(quiet + count, order->rate * 4);
        if (run) add(to, count, change ? 1 : 0);
        if (!change) return;
        seen = order->number;
        std::swap(run, order->run);
        if (run) add(to, count, 2);
    }
    bool _process_silence() const override { return run && order && quiet < order->rate * 2; } // the echo of the last note
};

class PcvrRoom : public godot::AudioEffect {
    GDCLASS(PcvrRoom, godot::AudioEffect);
    std::shared_ptr<PcvrRoomOrder> order = std::make_shared<PcvrRoomOrder>();
    std::future<void> making;
    int made = 0, pairs = 0;
protected:
    static void _bind_methods() { godot::ClassDB::bind_method(godot::D_METHOD("set_place", "place"), &PcvrRoom::set_place); }
public:
    godot::Ref<godot::AudioEffectInstance> _instantiate() override { // one for every pair of loudspeakers, as in pcvr_ears.h
        const int now = std::max(1, int(godot::AudioServer::get_singleton()->get_bus_channels(0)));
        if (now != pairs || made >= pairs) made = 0;
        pairs = now;
        godot::Ref<PcvrRoomPart> part;
        part.instantiate();
        part->front = made++ == 0;
        part->order = order;
        return part;
    }
    static void leave() { // as in pcvr_ears.h
        auto *server = godot::AudioServer::get_singleton();
        if (!server) return;
        for (int bus = server->get_bus_count() - 1; bus >= 0; bus--) for (int i = server->get_bus_effect_count(bus) - 1; i >= 0; i--)
            if (godot::Object::cast_to<PcvrRoom>(server->get_bus_effect(bus, i).ptr())) server->remove_bus_effect(bus, i);
    }
    // A scene as scene_sound.gd describes it, or nothing. Songs come as two channels, so a ring of speakers changes nothing.
    void set_place(godot::String place) {
        const int rate = int(godot::AudioServer::get_singleton()->get_mix_rate());
        making = std::async(std::launch::async, [order = order, rate, text = std::string(place.utf8().get_data())] {
            const auto plan = text.empty() ? nullptr : pcvr::SoundPlans::shared().get(text, "stereo", rate);
            auto run = plan ? std::make_unique<pcvr::SoundRun>(plan, rate) : nullptr;
            std::lock_guard<std::mutex> hold(order->lock);
            order->run = std::move(run);
            order->rate = rate;
            ++order->number;
        });
    }
};
