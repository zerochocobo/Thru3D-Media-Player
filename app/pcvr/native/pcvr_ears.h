#pragma once
// The engine gives a film's two channels to every pair of loudspeakers Windows has set up. With 5.1 or 7.1 its left
// also comes out of the middle one and its right out of the bass one, so one ear hears more. Here only the front
// pair keeps the sound; Windows and the headset fold the rest as they like. It can also hold what passed for the
// captions: the engine's own recorder writes every pair into the same buffer, which is three or four times too much.
// Where the film's own channels go to the loudspeakers (pcvr_speakers.h), every pair gets its two here.
#include <godot_cpp/classes/audio_effect.hpp>
#include <godot_cpp/classes/audio_effect_instance.hpp>
#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <atomic>
#include <cstring>
#include <memory>
#include <vector>
#include "pcvr_speakers.h"

struct PcvrHeard { // one writer, the mixer, and one reader
    std::vector<godot::AudioFrame> frames;
    std::atomic<uint64_t> written{0}, taken{0};
    void put(const godot::AudioFrame *from,int count) {
        const uint64_t at=written.load(std::memory_order_relaxed);
        if(frames.empty() || frames.size()-(at-taken.load(std::memory_order_acquire))<uint64_t(count))return; // full: the newest is lost
        for(int i=0;i<count;i++)frames[(at+i)%frames.size()]=from[i];
        written.store(at+count,std::memory_order_release);
    }
};

class PcvrEarsPart : public godot::AudioEffectInstance {
    GDCLASS(PcvrEarsPart,godot::AudioEffectInstance);
protected:
    static void _bind_methods() {}
public:
    int pair=0;
    std::shared_ptr<PcvrHeard> heard;
    std::vector<float> places;
    std::vector<godot::AudioFrame> mix;
    // The film's own channels. What only listens hands the marks on and hears the mix for two ears.
    bool speak(const godot::AudioFrame *source,godot::AudioFrame *to,int count) {
        const auto &line=pcvr::SpeakerLine::shared();
        if(!line.in_use())return false;
        pcvr::SpeakerLine::find(source,count,places);
        if(std::all_of(places.begin(),places.end(),[](float at) { return at<0; }))return false;
        if(heard)mix.resize(count);
        for(int i=0;i<count;i++) {
            const bool mark=places[i]>=0;
            const auto take=[&](int first) { const auto f=line.take(places[i],pcvr::SpeakerLine::volume(source[i].right),first); return godot::AudioFrame{f.left,f.right}; };
            const godot::AudioFrame plain=pair?godot::AudioFrame{0,0}:source[i];
            to[i]=!mark?plain:heard?source[i]:take(2*pair);
            if(heard)mix[i]=mark?take(pcvr::SpeakerLine::kWide):source[i];
        }
        if(heard && !pair)heard->put(mix.data(),count);
        return true;
    }
    void _process(const void *from,godot::AudioFrame *to,int32_t count) override {
        const auto *source=static_cast<const godot::AudioFrame*>(from);
        if(pair<4 && speak(source,to,count))return;
        if(pair) { std::memset(static_cast<void*>(to),0,sizeof(*to)*count); return; }
        std::memcpy(static_cast<void*>(to),source,sizeof(*to)*count);
        if(heard)heard->put(source,count);
    }
    bool _process_silence() const override { return bool(heard); } // pauses belong to what is held
};

class PcvrEars : public godot::AudioEffect {
    GDCLASS(PcvrEars,godot::AudioEffect);
    std::shared_ptr<PcvrHeard> heard;
    int made=0,pairs=0;
protected:
    static void _bind_methods() {
        using namespace godot;
        ClassDB::bind_method(D_METHOD("hold","frames"),&PcvrEars::hold);
        ClassDB::bind_method(D_METHOD("get_frames_available"),&PcvrEars::available);
        ClassDB::bind_method(D_METHOD("get_buffer","frames"),&PcvrEars::take);
        ClassDB::bind_method(D_METHOD("clear_buffer"),&PcvrEars::clear);
        ClassDB::bind_method(D_METHOD("what_reaches","pair","frames"),&PcvrEars::what_reaches);
    }
public:
    // The engine asks for every pair of a bus in turn, front first, when the effect is added and again when the
    // loudspeakers change. It may know about those before its buses do: the number of parts is that of the buses.
    godot::Ref<godot::AudioEffectInstance> _instantiate() override {
        const int now=std::max(1,int(godot::AudioServer::get_singleton()->get_bus_channels(0)));
        if(now!=pairs || made>=pairs)made=0;
        pairs=now;
        pcvr::SpeakerLine::shared(); // made here and not by the first sound
        godot::Ref<PcvrEarsPart> part;
        part.instantiate();
        part->pair=made++;
        part->heard=heard;
        return part;
    }
    // The engine frees its buses after it has forgotten this library's classes. What is still on one then ends in a crash.
    static void leave() {
        auto *server=godot::AudioServer::get_singleton();
        if(!server)return;
        for(int bus=server->get_bus_count()-1;bus>=0;bus--)for(int i=server->get_bus_effect_count(bus)-1;i>=0;i--)
            if(godot::Object::cast_to<PcvrEars>(server->get_bus_effect(bus,i).ptr()))server->remove_bus_effect(bus,i);
    }
    void hold(int frames) { // before it is put on a bus
        heard=frames>0?std::make_shared<PcvrHeard>():nullptr;
        if(heard)heard->frames.resize(std::min(frames,1<<22));
    }
    int available() const { return heard?int(heard->written.load(std::memory_order_acquire)-heard->taken.load()):0; }
    godot::PackedVector2Array take(int count) {
        godot::PackedVector2Array out;
        if(!heard || count<1 || count>available())return out;
        out.resize(count);
        const uint64_t at=heard->taken.load();
        godot::Vector2 *to=out.ptrw();
        for(int i=0;i<count;i++) { const auto &f=heard->frames[(at+i)%heard->frames.size()]; to[i]=godot::Vector2(f.left,f.right); }
        heard->taken.store(at+count,std::memory_order_release);
        return out;
    }
    // What one pair of loudspeakers would get of this, for a computer that has only two (test_speakers.gd).
    godot::PackedVector2Array what_reaches(int pair,godot::PackedVector2Array frames) {
        godot::Ref<PcvrEarsPart> part;
        part.instantiate();
        part->pair=pair;
        std::vector<godot::AudioFrame> from(frames.size()),to(frames.size());
        for(int i=0;i<frames.size();i++)from[i]={float(frames[i].x),float(frames[i].y)};
        part->_process(from.data(),to.data(),int(frames.size()));
        for(int i=0;i<frames.size();i++)frames.set(i,godot::Vector2(to[i].left,to[i].right));
        return frames;
    }
    void clear() { if(heard)heard->taken.store(heard->written.load(std::memory_order_acquire),std::memory_order_release); }
};
