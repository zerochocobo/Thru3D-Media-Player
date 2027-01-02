#pragma once
#include "onnxruntime_cxx_api.h"
#include "ort_environment.h"
#include "kaldi-native-fbank/csrc/online-feature.h"
#include <algorithm>
#include <array>
#include <deque>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>
// TinyASR models as tools/tinyasr/export_onnx.py converts them: an encoder that hears a whole stretch of speech,
// and a decoder and a joiner that write it down token by token. Features, silence around the speech and the greedy
// search follow https://github.com/dkaraush/tinyasr (388ffb2e, Apache 2.0) and were compared with it on the same
// stretches (docs/design/LISTENING_ASR_MODEL_PLAN_20261215_CN.md).
class Transducer {
    static constexpr int RATE=16000,BANDS=80;
    // One step of sound is 640 samples; 0.8 s of silence after the speech let the last word come out.
    static constexpr size_t STEP=640,MARGIN=RATE*3/10,AFTER=RATE*8/10;
    static constexpr int64_t SILENCE=0,END_OF_TURN=12;
    narration_ort::Lease environment;
    std::unique_ptr<Ort::Session> encoder,decoder,joiner;
    std::vector<std::string> pieces;
    std::string open="«",shut="»";
    // Chinese gained nothing from a trained start and a second try, and made up more (365 lines, 2027-01-01).
    bool findsMore=true;
    int64_t language=0,nothing=0,context=0,memory=0,most=0;
    Ort::MemoryInfo info=Ort::MemoryInfo::CreateCpu(OrtArenaAllocator,OrtMemTypeDefault);

    std::unique_ptr<Ort::Session> load(const std::string& path,int threads){
        Ort::SessionOptions options;
        options.SetIntraOpNumThreads(threads);options.SetInterOpNumThreads(1);
        options.AddConfigEntry("session.intra_op.allow_spinning","0");
        // Every stretch has its own length, so remembered memory layouts would only pile up.
        options.DisableMemPattern();
        options.AddConfigEntry("session.use_env_allocators","1");
        return std::make_unique<Ort::Session>(*environment->env,path.c_str(),options);
    }
    Ort::Value number(int64_t& value){return Ort::Value::CreateTensor<int64_t>(info,&value,1,nullptr,0);}
    Ort::Value row(const float* values,int64_t width){
        const int64_t shape[]{1,width};
        return Ort::Value::CreateTensor<float>(info,const_cast<float*>(values),size_t(width),shape,2);
    }
    /** What the decoder makes of the last tokens: text, and its own memory where it has one. */
    std::vector<Ort::Value> write(const std::deque<int64_t>& last,std::vector<Ort::Value>& before){
        std::vector<int64_t> tokens(last.begin(),last.end());const int64_t shape[]{context};
        std::vector<float> none(size_t(memory),0.f);
        std::vector<Ort::Value> inputs;
        inputs.push_back(Ort::Value::CreateTensor<int64_t>(info,tokens.data(),tokens.size(),shape,1));
        inputs.push_back(number(language));
        for(size_t i=1;memory&&i<=2;++i)inputs.push_back(before.empty()?row(none.data(),memory):row(before[i].GetTensorData<float>(),memory));
        const char* names[]{"tokens","language","h","c"};const char* outputs[]{"text","next_h","next_c"};
        return decoder->Run(Ort::RunOptions{nullptr},names,inputs.data(),inputs.size(),outputs,memory?3:1);
    }
    std::string search(const float* sound,int64_t steps,int64_t width,bool trained,float cost){
        // Trained start: no token at all before the first, as in every training sample.
        std::deque<int64_t> last(size_t(context),trained?nothing:0);last.back()=SILENCE;
        std::vector<Ort::Value> none,text=write(last,none);
        const int64_t wide=text[0].GetTensorTypeAndShapeInfo().GetShape()[1];
        std::string line;
        const char* names[]{"sound","text","silence_cost"};const char* outputs[]{"token","move"};
        for(int64_t at=0,run=0;at<steps;){
            std::array<Ort::Value,3> inputs{row(sound+at*width,width),row(text[0].GetTensorData<float>(),wide),
                Ort::Value::CreateTensor<float>(info,&cost,1,nullptr,0)};
            auto heard=joiner->Run(Ort::RunOptions{nullptr},names,inputs.data(),inputs.size(),outputs,2);
            const int64_t token=heard[0].GetTensorData<int64_t>()[0];int64_t move=heard[1].GetTensorData<int64_t>()[0];
            if(token==SILENCE)run=0;
            else{
                if(token!=END_OF_TURN&&size_t(token)<pieces.size())line+=pieces[size_t(token)];
                last.pop_front();last.push_back(token);
                text=write(last,text);
                run=move==0?run+1:0;
                if(run>=most){move=1;run=0;}
            }
            at+=move;
        }
        return line;
    }
    static void replace(std::string& text,const std::string& from,const std::string& to){
        for(size_t at=0;(at=text.find(from,at))!=std::string::npos;at+=to.size())text.replace(at,from.size(),to);
    }
    /** The models write « » for every language; one without its other half is left out. */
    std::string quoted(const std::string& text)const{
        const std::string first="«",second="»";std::string out;std::vector<size_t> waiting;
        for(size_t at=0;at<text.size();){
            if(text.compare(at,first.size(),first)==0){waiting.push_back(out.size());out+=first;at+=first.size();}
            else if(text.compare(at,second.size(),second)==0){
                if(!waiting.empty()){waiting.pop_back();out+=second;}
                at+=second.size();
            }else out+=text[at++];
        }
        for(size_t i=waiting.size();i-->0;)out.erase(waiting[i],first.size());
        if(open!=first){replace(out,first,open);replace(out,second,shut);}
        return out;
    }
public:
    /** [folder] holds encoder.onnx, decoder.onnx and joiner.<code>.onnx. */
    Transducer(const std::string& folder,const std::string& code):findsMore(code.compare(0,2,"zh")!=0){
        encoder=load(folder+"/encoder.onnx",2);decoder=load(folder+"/decoder.onnx",1);
        joiner=load(folder+"/joiner."+code+".onnx",1);
        Ort::AllocatorWithDefaultOptions allocator;auto notes=joiner->GetModelMetadata();
        auto value=[&](const char* key){auto text=notes.LookupCustomMetadataMapAllocated(key,allocator);
            if(!text)throw std::runtime_error("transducer_metadata");
            return std::string(text.get());};
        language=std::stoll(value("language"));nothing=std::stoll(value("nothing"));context=std::stoll(value("context"));
        memory=std::stoll(value("memory"));most=std::stoll(value("most"));
        if(context<1||context>16||memory<0||memory>4096||most<1)throw std::runtime_error("transducer_metadata");
        if(const auto quotes=value("quotes");!quotes.empty()){ // two characters
            size_t half=1;while(half<quotes.size()&&(quotes[half]&0xc0)==0x80)++half;
            open=quotes.substr(0,half);shut=quotes.substr(half);
        }
        const auto list=value("pieces");
        for(size_t at=0;at<list.size();){ // "id piece", a line each; ids other languages use are not listed
            const size_t end=std::min(list.find('\n',at),list.size()),space=list.find(' ',at);
            if(space>=end)throw std::runtime_error("transducer_pieces");
            const size_t id=std::stoul(list.substr(at,space-at));
            if(id>=65536)throw std::runtime_error("transducer_pieces");
            if(pieces.size()<=id)pieces.resize(id+1);
            pieces[id]=list.substr(space+1,end-space-1);at=end+1;
        }
    }
    /** As the player reads speech: what each setting was worth was measured per language. */
    std::string hear(const float* samples,size_t count){return read(samples,count,findsMore,findsMore?1.f:0.f);}
    /** The words of one stretch of 16 kHz speech. [insist]: speech that came back empty is read again with silence
     *  made that much less likely; 0 leaves it empty. */
    std::string read(const float* samples,size_t count,bool trained,float insist){
        const size_t spoken=MARGIN+count+MARGIN,whole=(spoken+STEP-1)/STEP*STEP+AFTER;
        std::vector<float> wave(whole,0.f);std::copy_n(samples,count,wave.begin()+MARGIN);
        knf::FbankOptions options;options.frame_opts.dither=0;options.frame_opts.snip_edges=false;
        options.mel_opts.num_bins=BANDS;options.mel_opts.high_freq=-400;
        knf::OnlineFbank computer(options);
        computer.AcceptWaveform(RATE,wave.data(),int32_t(wave.size()));computer.InputFinished();
        const int64_t frames=computer.NumFramesReady(),shape[]{frames,BANDS};
        std::vector<float> bands(size_t(frames)*BANDS);
        for(int64_t i=0;i<frames;++i)std::copy_n(computer.GetFrame(int32_t(i)),BANDS,bands.begin()+i*BANDS);
        std::array<Ort::Value,2> inputs{Ort::Value::CreateTensor<float>(info,bands.data(),bands.size(),shape,2),number(language)};
        const char* names[]{"features","language"};const char* outputs[]{"sound"};
        auto sound=encoder->Run(Ort::RunOptions{nullptr},names,inputs.data(),inputs.size(),outputs,1);
        const auto size=sound[0].GetTensorTypeAndShapeInfo().GetShape();
        if(size.size()!=2)throw std::runtime_error("transducer_shape");
        const auto tidy=[&](float cost){
            auto line=search(sound[0].GetTensorData<float>(),size[0],size[1],trained,cost);
            replace(line,"\xe2\x96\x81"," ");line=quoted(line);
            const size_t first=line.find_first_not_of(' ');
            return first==std::string::npos?std::string():line.substr(first,line.find_last_not_of(' ')-first+1);
        };
        auto line=tidy(0);
        return line.empty()&&insist>0?tidy(insist):line;
    }
};
