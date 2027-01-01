// Live captions of screen mirroring: Silero finds the speech, TinyASR (native/tinyasr) reads each stretch whole.
// Its own streaming mode is not used: on a Quest 3 dense Japanese held it up for 9.6 s (2027-01-01,
// docs/design/LISTENING_ASR_MODEL_PLAN_20261215_CN.md).
#include "jni_text.h"
#include "../tinyasr/include/tinyasr.h"
#include <algorithm>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>
extern "C" {
#include <libswresample/swresample.h>
}
extern "C" void* thru3d_segmenter_create(const char* path);
extern "C" void thru3d_segmenter_destroy(void* handle);
extern "C" void thru3d_segmenter_restart(void* handle,int64_t longest);
extern "C" int thru3d_segmenter_accept(void* handle,const float* samples,int64_t count,int finish,
        void (*emit)(void* context,int64_t start,const float* samples,int64_t count),void* context);

namespace {
constexpr int RATE=16000;
// A line shows once its stretch has ended, so a stretch is shorter than the 8 s of films.
constexpr int64_t LONGEST=5*RATE;
// What AirplayCaptions.BUFFER_SECONDS may hand over at once.
constexpr int MOST_SECONDS=3;
constexpr int THREADS=2;
constexpr uint32_t GREEDY=1;
// Silence around a stretch, as in the measurements.
constexpr size_t MARGIN=RATE*3/10;
// A second try of a stretch that came back empty: silence made less likely.
constexpr float RETRY=1.f;

struct Recognizer {
    tinyasr_models* model=nullptr;
    void* segmenter=nullptr;
    SwrContext* swr=nullptr;
    std::string language;
    // Chinese gained nothing from either and made up more (365 lines, 2027-01-01).
    bool findsMore=false;
    ~Recognizer(){swr_free(&swr);if(segmenter)thru3d_segmenter_destroy(segmenter);tinyasr_free(model);}

    void restart(int rate){
        thru3d_segmenter_restart(segmenter,LONGEST);
        swr_free(&swr);
        if(rate==RATE)return;
        AVChannelLayout mono{};av_channel_layout_default(&mono,1);
        if(swr_alloc_set_opts2(&swr,&mono,AV_SAMPLE_FMT_FLT,RATE,&mono,AV_SAMPLE_FMT_FLT,rate,0,nullptr)<0||swr_init(swr)<0)
            throw std::runtime_error("listening_resample");
    }
    std::vector<float> resample(const std::vector<float>& input,int rate){
        if(!swr)return input;
        std::vector<float> output(size_t(av_rescale_rnd(swr_get_delay(swr,rate)+int64_t(input.size()),RATE,rate,AV_ROUND_UP)));
        auto* to=reinterpret_cast<uint8_t*>(output.data());auto* from=reinterpret_cast<const uint8_t*>(input.data());
        const int count=swr_convert(swr,&to,int(output.size()),&from,int(input.size()));
        if(count<0)throw std::runtime_error("listening_resample");
        output.resize(size_t(count));return output;
    }
    /** The words of one stretch: TinyASR's own JSON arrays, separated by commas. */
    std::string decode(const std::vector<float>& samples,float cost){
        tinyasr_set_decoding(findsMore,cost);
        char error[128]{};
        std::unique_ptr<tinyasr_file,decltype(&tinyasr_file_free)> file(
            tinyasr_file_new(model,language.c_str(),GREEDY,error,sizeof(error)),tinyasr_file_free);
        if(!file)throw std::runtime_error("listening_inference");
        tinyasr_file_push(file.get(),samples.data(),samples.size());tinyasr_file_finish(file.get());
        std::string words;
        while(const char* piece=tinyasr_file_next(file.get()))
            if(std::string_view(piece).find("\"text\"")!=std::string_view::npos)words+=(words.empty()?"":",")+std::string(piece);
        return words;
    }
    std::string stretch(const float* samples,int64_t count){
        std::vector<float> padded(MARGIN+size_t(count)+MARGIN);
        std::copy_n(samples,count,padded.begin()+MARGIN);
        auto words=decode(padded,0);
        if(words.empty()&&findsMore)words=decode(padded,RETRY);
        return words;
    }
};
struct Heard {Recognizer* recognizer;std::string json;std::string failure;};
void hear(void* context,int64_t,const float* samples,int64_t count){
    auto& heard=*static_cast<Heard*>(context);
    // No exception may pass through the segmenter's C boundary.
    try{
        const auto words=heard.failure.empty()?heard.recognizer->stretch(samples,count):std::string();
        if(!words.empty())heard.json+=(heard.json.empty()?"":",")+("{\"seconds\":"+std::to_string(double(count)/RATE))+",\"words\":["+words+"]}";
    }catch(const std::exception& error){heard.failure=error.what();}
}
}
extern "C" JNIEXPORT jlong JNICALL Java_org_vrpassthroughplayer_plugin_LiveCaptionNative_create(
        JNIEnv* env,jclass,jstring model,jstring language,jstring vad){
    try{
        auto recognizer=std::make_unique<Recognizer>();
        recognizer->language=narration_utf8(env,language);recognizer->findsMore=recognizer->language!="zh";
        char error[128]{};
        recognizer->model=tinyasr_load_file(narration_utf8(env,model).c_str(),"",error,sizeof(error));
        recognizer->segmenter=thru3d_segmenter_create(narration_utf8(env,vad).c_str());
        if(!recognizer->model||!recognizer->segmenter)throw std::runtime_error("listening_model_error");
        tinyasr_set_threads(recognizer->model,THREADS);
        return reinterpret_cast<jlong>(recognizer.release());
    }catch(const std::exception&){narration_error(env,"listening_model_error");return 0;}
}
/** 16-bit PCM as it comes from the sender; returns [{"seconds","words":[[{"text","join",...}]]}] for the stretches that ended. */
extern "C" JNIEXPORT jbyteArray JNICALL Java_org_vrpassthroughplayer_plugin_LiveCaptionNative_recognize(
        JNIEnv* env,jclass,jlong handle,jbyteArray bytes,jint rate,jint channels,jboolean reset){
    try{
        auto* recognizer=reinterpret_cast<Recognizer*>(handle);
        if(!recognizer||!bytes||rate<8000||rate>96000||channels<1||channels>2)throw std::runtime_error("listening_pcm_format");
        const auto size=env->GetArrayLength(bytes);
        if(size<=0||size>rate*channels*2*MOST_SECONDS||size%(channels*2))throw std::runtime_error("listening_pcm_size");
        if(reset)recognizer->restart(rate);
        std::vector<int16_t> input(size_t(size)/2);
        env->GetByteArrayRegion(bytes,0,size,reinterpret_cast<jbyte*>(input.data()));
        std::vector<float> mono(input.size()/size_t(channels));
        for(size_t i=0;i<mono.size();++i)
            mono[i]=channels==1?input[i]/32768.f:(input[2*i]+input[2*i+1])/65536.f;
        const auto samples=recognizer->resample(mono,rate);
        Heard heard{recognizer,{},{}};
        if(thru3d_segmenter_accept(recognizer->segmenter,samples.data(),int64_t(samples.size()),0,hear,&heard)<0||!heard.failure.empty())
            throw std::runtime_error("listening_inference");
        const auto json="["+heard.json+"]";
        auto result=env->NewByteArray(jsize(json.size()));
        if(result)env->SetByteArrayRegion(result,0,jsize(json.size()),reinterpret_cast<const jbyte*>(json.data()));
        return result;
    }catch(const std::exception& error){narration_error(env,error.what());return nullptr;}
}
extern "C" JNIEXPORT void JNICALL Java_org_vrpassthroughplayer_plugin_LiveCaptionNative_destroy(JNIEnv*,jclass,jlong handle){
    delete reinterpret_cast<Recognizer*>(handle);
}
