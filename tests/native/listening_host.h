#pragma once
// What the desktop checks of listening_jni.cpp share: the production reader, Silero segments and TinyASR.
// Desktop results are not headset claims.
#include "../../native/narration/listening_jni.cpp"
#include <sys/resource.h>
#include <iostream>
inline std::shared_ptr<Engine> listening_engine(const char* folder,const char* code,const char* vad){
    auto e=std::make_shared<Engine>();e->vadPath=vad;
    e->small=thru3d_transducer_create(folder,code);
    if(!e->small)throw std::runtime_error("model");
    return e;
}
inline void listening_open(Engine& e,const std::string& media,int track,double start){
    e.reader=std::make_unique<AudioReader>(&e.cancelled);
    e.reader->open(media,"",track,start,false,-1);
    e.offset=start;e.stopped=false;
    if(e.segmenter)thru3d_segmenter_destroy(e.segmenter);
    e.segmenter=thru3d_segmenter_create(e.vadPath.c_str());
    if(!e.segmenter)throw std::runtime_error("vad");
}
// One number of a step, without keeping its text.
inline double listening_number(const std::string& json,const char* key){
    const auto at=json.find(key);if(at==std::string::npos)throw std::runtime_error("missing_metric");
    return std::stod(json.substr(at+std::char_traits<char>::length(key)));
}
inline int listening_lines(const std::string& json){
    int count=0;for(size_t at=json.find("\"text\":");at!=std::string::npos;at=json.find("\"text\":",at+1))++count;
    return count;
}
