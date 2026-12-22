#pragma once
#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback_resampled.hpp>
#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <memory>
#include <algorithm>
#include <cmath>
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

using namespace godot;

// Very long, non-native tracks. An exclusive delete-on-close file backs a
// read-only view shared by all players, with no per-track heap copy of the PCM.
struct PcvrMusicCache {
    HANDLE file=INVALID_HANDLE_VALUE, map=nullptr;
    const int16_t *samples=nullptr;
    int64_t frames=0;
    ~PcvrMusicCache(){
        if(samples) UnmapViewOfFile(samples);
        if(map) CloseHandle(map);
        if(file!=INVALID_HANDLE_VALUE) CloseHandle(file);
    }
};

class PcvrMusicPlayback : public AudioStreamPlaybackResampled {
    GDCLASS(PcvrMusicPlayback,AudioStreamPlaybackResampled);
    int64_t cursor=0;
    bool active=false;
protected:
    static void _bind_methods(){}
public:
    std::shared_ptr<PcvrMusicCache> cache;
    void _start(double offset) override { active=true; _seek(offset); }
    void _stop() override { active=false; }
    bool _is_playing() const override { return active; }
    void _seek(double t) override {
        if(!cache || !std::isfinite(t)){active=false;return;}
        cursor=int64_t(std::clamp(t,0.,double(cache->frames)/48000.)*48000);
        if(active) begin_resample();
    }
    float _get_stream_sampling_rate() const override { return 48000; }
    double _get_playback_position() const override { return cursor/48000.; }
    int32_t _mix_resampled(AudioFrame *out,int32_t requested) override {
        if(!active || requested<1 || !cache || !cache->samples)return 0;
        const int n=int((std::min)(cache->frames-cursor,int64_t(requested)));
        const auto *p=cache->samples+cursor*2;
        for(int i=0;i<n;++i){
            out[i].left=*p++*(1.f/32768);
            out[i].right=*p++*(1.f/32768);
        }
        cursor+=n;
        if(n<requested)active=false;
        return n;
    }
};

class PcvrMusicStream : public AudioStream {
    GDCLASS(PcvrMusicStream,AudioStream);
    std::shared_ptr<PcvrMusicCache> cache=std::make_shared<PcvrMusicCache>();
protected:
    static void _bind_methods(){
        ClassDB::bind_method(D_METHOD("append_pcm","bytes"),&PcvrMusicStream::append_pcm);
        ClassDB::bind_method(D_METHOD("seal"),&PcvrMusicStream::seal);
    }
public:
    double _get_length() const override { return cache->frames/48000.; }
    Ref<AudioStreamPlayback> _instantiate_playback() const override {
        if(!cache->samples)return {};
        Ref<PcvrMusicPlayback> player;
        player.instantiate();
        player->cache=cache;
        return player;
    }
    bool append_pcm(PackedByteArray bytes) {
        if(cache->map || !bytes.size() || bytes.size()%4 || bytes.size()>8388608 ||
           cache->frames+bytes.size()/4>int64_t(48000)*60*60*6)return false;
        if(cache->file==INVALID_HANDLE_VALUE){
            auto name=OS::get_singleton()->get_user_data_dir().path_join("audio-"+String::num_int64(GetCurrentProcessId())+
                "-"+String::num_int64(get_instance_id())+".pcm").wide_string();
            cache->file=CreateFileW(name.get_data(),GENERIC_READ|GENERIC_WRITE,0,nullptr,CREATE_NEW,
                FILE_ATTRIBUTE_TEMPORARY|FILE_FLAG_DELETE_ON_CLOSE,nullptr);
            if(cache->file==INVALID_HANDLE_VALUE)return false;
        }
        DWORD size=0;
        if(!WriteFile(cache->file,bytes.ptr(),DWORD(bytes.size()),&size,nullptr) || size!=bytes.size())return false;
        cache->frames+=size/4;
        return true;
    }
    bool seal(){
        if(!cache->frames || cache->map)return false;
        cache->map=CreateFileMappingW(cache->file,nullptr,PAGE_READONLY,0,0,nullptr);
        if(!cache->map)return false;
        cache->samples=static_cast<const int16_t*>(MapViewOfFile(cache->map,FILE_MAP_READ,0,0,0));
        return cache->samples!=nullptr;
    }
};
