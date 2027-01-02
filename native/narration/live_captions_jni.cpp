// Live captions of screen mirroring: Silero finds the speech, Transducer (TinyASR's models) reads each stretch whole.
// Reading it while it is still being spoken is not worth it: on a Quest 3 dense Japanese held that up for 9.6 s
// (2027-01-01, docs/design/LISTENING_ASR_MODEL_PLAN_20261215_CN.md).
#include "jni_text.h"
#include "json.hpp"
#include "speech_segmenter.h"
#include "transducer.h"
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>
extern "C" {
#include <libswresample/swresample.h>
}

namespace {
constexpr int RATE=16000;
// A line shows once its stretch has ended, so a stretch is shorter than the 8 s of films.
constexpr int64_t LONGEST=5*RATE;
// What AirplayCaptions.BUFFER_SECONDS may hand over at once.
constexpr int MOST_SECONDS=3;

struct Recognizer {
    Transducer reader;
    SpeechSegmenter segmenter;
    SwrContext* swr=nullptr;
    Recognizer(const std::string& folder,const std::string& code,const std::string& vad)
        : reader(folder,code),segmenter(vad.c_str()) {segmenter.maxSpeech=LONGEST;}
    ~Recognizer(){swr_free(&swr);}
    Recognizer(const Recognizer&)=delete;Recognizer& operator=(const Recognizer&)=delete;

    void restart(int rate){
        segmenter.restart();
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
    nlohmann::json hear(const std::vector<float>& samples){
        auto lines=nlohmann::json::array();
        for(const auto& stretch:segmenter.accept(samples.data(),samples.size())){
            auto text=reader.hear(stretch.samples.data(),stretch.samples.size());
            if(!text.empty())lines.push_back({{"seconds",double(stretch.samples.size())/RATE},{"text",std::move(text)}});
        }
        return lines;
    }
};
}
/** [folder]: what ListeningModels.prepare checked; [code]: the language as the model names it. */
extern "C" JNIEXPORT jlong JNICALL Java_org_vrpassthroughplayer_plugin_LiveCaptionNative_create(
        JNIEnv* env,jclass,jstring folder,jstring code,jstring vad){
    try{
        return reinterpret_cast<jlong>(new Recognizer(narration_utf8(env,folder),narration_utf8(env,code),narration_utf8(env,vad)));
    }catch(const std::exception&){narration_error(env,"listening_model_error");return 0;}
}
/** 16-bit PCM as it comes from the sender; returns [{"seconds","text"}] for the stretches that ended. */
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
        const auto json=recognizer->hear(recognizer->resample(mono,rate)).dump(-1,' ',false,nlohmann::json::error_handler_t::replace);
        auto result=env->NewByteArray(jsize(json.size()));
        if(result)env->SetByteArrayRegion(result,0,jsize(json.size()),reinterpret_cast<const jbyte*>(json.data()));
        return result;
    }catch(const std::exception&){narration_error(env,"listening_inference");return nullptr;}
}
extern "C" JNIEXPORT void JNICALL Java_org_vrpassthroughplayer_plugin_LiveCaptionNative_destroy(JNIEnv*,jclass,jlong handle){
    delete reinterpret_cast<Recognizer*>(handle);
}
