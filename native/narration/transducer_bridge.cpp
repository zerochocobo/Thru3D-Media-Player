#include "transducer.h"
#include <mutex>
// TinyASR for listening_jni.cpp, which reads films. Like SenseVoice it holds its ORT lease in quest_narration and
// shares the weights with a queued job that takes over: one reader recognizes at a time (ListeningWorkGate).
namespace {
std::shared_ptr<Transducer> acquire(const char* folder,const char* code){
    static std::mutex mutex;static std::weak_ptr<Transducer> active;static std::string identity;
    const std::string key=std::string(folder)+'\n'+code;
    std::lock_guard<std::mutex> guard(mutex);
    if(key==identity)if(auto reader=active.lock())return reader;
    auto reader=std::make_shared<Transducer>(folder,code);
    identity=key;active=reader;
    return reader;
}
struct Recognizer {std::shared_ptr<Transducer> reader;std::string text;};
}
extern "C" __attribute__((visibility("default"))) void* thru3d_transducer_create(const char* folder,const char* code){
    try{return new Recognizer{acquire(folder,code),{}};}catch(...){return nullptr;}
}
extern "C" __attribute__((visibility("default"))) void thru3d_transducer_destroy(void* handle){delete static_cast<Recognizer*>(handle);}
/** The words stay readable until the next stretch. */
extern "C" __attribute__((visibility("default"))) const char* thru3d_transducer_hear(void* handle,const float* samples,int64_t count){
    try{auto& r=*static_cast<Recognizer*>(handle);r.text=r.reader->hear(samples,size_t(count));return r.text.c_str();}catch(...){return nullptr;}
}
