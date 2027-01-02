#include "speech_segmenter.h"
#include <exception>

// quest_listening has no ORT registry of its own (see ort_environment_bridge.cpp):
// it reaches the Silero segmenter through these calls. Errors never cross the C
// boundary; a failed call returns an error code and the caller stops recognition.
namespace {
struct Handle {SpeechSegmenter segmenter;explicit Handle(const char* path):segmenter(path){}};
struct Meter {VoiceVad vad;std::vector<float> pending;explicit Meter(const char* path):vad(path){vad.reset();}};
}
extern "C" __attribute__((visibility("default"))) void* thru3d_segmenter_create(const char* path) {
    try {return new Handle(path);} catch(const std::exception&) {return nullptr;}
}
extern "C" __attribute__((visibility("default"))) void thru3d_segmenter_destroy(void* handle) {
    delete static_cast<Handle*>(handle);
}
/** Begins anew; segments are split at [longest] samples. */
extern "C" __attribute__((visibility("default"))) void thru3d_segmenter_restart(void* handle,int64_t longest) {
    auto& segmenter=static_cast<Handle*>(handle)->segmenter;
    segmenter.restart();segmenter.maxSpeech=longest;
}
/** Feeds 16 kHz mono samples; emit receives each finished segment (start sample, samples). */
extern "C" __attribute__((visibility("default"))) int thru3d_segmenter_accept(void* handle,const float* samples,int64_t count,int finish,
        void (*emit)(void* context,int64_t start,const float* samples,int64_t count),void* context) {
    try {
        for(auto& segment:static_cast<Handle*>(handle)->segmenter.accept(samples,size_t(count),finish!=0))
            emit(context,segment.start,segment.samples.data(),int64_t(segment.samples.size()));
        return 0;
    } catch(const std::exception&) {return -1;}
}
extern "C" __attribute__((visibility("default"))) int64_t thru3d_segmenter_open_start(void* handle) {
    return static_cast<Handle*>(handle)->segmenter.openStart();
}
/** How likely each 512-sample window holds a voice, without cutting the audio up. */
extern "C" __attribute__((visibility("default"))) void* thru3d_speech_meter_create(const char* path) {
    try {return new Meter(path);} catch(const std::exception&) {return nullptr;}
}
extern "C" __attribute__((visibility("default"))) void thru3d_speech_meter_destroy(void* handle) {
    delete static_cast<Meter*>(handle);
}
/** Writes one level per finished window and returns how many, or -1. A rest shorter than a window waits. */
extern "C" __attribute__((visibility("default"))) int thru3d_speech_meter_accept(void* handle,const float* samples,int64_t count,float* levels,int capacity) {
    try {
        auto& meter=*static_cast<Meter*>(handle);meter.pending.insert(meter.pending.end(),samples,samples+count);
        int written=0;size_t used=0;
        for(;used+512<=meter.pending.size()&&written<capacity;used+=512)levels[written++]=meter.vad.run(meter.pending.data()+used);
        meter.pending.erase(meter.pending.begin(),meter.pending.begin()+used);
        return written;
    } catch(const std::exception&) {return -1;}
}
