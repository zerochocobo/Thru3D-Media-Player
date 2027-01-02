// Production reader + Silero segment step (listening_jni.cpp) over the film-study
// windows. Writes recognized cues for research/moonshine_asr/film_score.py; the
// output contains text and stays in build/output.
#include "listening_host.h"
#include "json.hpp"
#include <fstream>
int main(int argc,char** argv){
    if(argc!=7){std::cerr<<"model_dir code silero.onnx audio_dir manifest.json output.json\n";return 2;}
    try{
        auto e=listening_engine(argv[1],argv[2],argv[3]);
        nlohmann::json manifest=nlohmann::json::parse(std::ifstream(argv[5])),windows=nlohmann::json::object();
        double audio=0,processing=0,maximumStep=0;
        for(auto& item:manifest){
            const std::string id=item["id"];
            listening_open(*e,std::string(argv[4])+"/"+id+".wav",0,0);
            nlohmann::json cues=nlohmann::json::array();
            const auto began=std::chrono::steady_clock::now();
            for(int steps=0;!e->stopped&&steps<14401;++steps){
                const auto step=std::chrono::steady_clock::now();
                auto result=nlohmann::json::parse(listening_step(e));
                maximumStep=std::max(maximumStep,std::chrono::duration<double>(std::chrono::steady_clock::now()-step).count());
                for(auto& cue:result["cues"])cues.push_back({cue["start"],cue["end"],cue["text"]});
            }
            processing+=std::chrono::duration<double>(std::chrono::steady_clock::now()-began).count();
            audio+=e->reader->cursor/16000.;
            windows[id]={{"cues",cues},{"audio_seconds",e->reader->cursor/16000.},{"cpu_seconds",0.0}};
            std::cerr<<id<<" "<<cues.size()<<" cues\n";
        }
        rusage usage{};getrusage(RUSAGE_SELF,&usage);
        std::ofstream(argv[6])<<nlohmann::json{{"config","production_segments"},{"windows",windows},
            {"timing",{{"audio_seconds",audio},{"processing_seconds",processing},{"max_step_seconds",maximumStep},{"peak_rss_kib",usage.ru_maxrss},
                {"cpu_seconds",usage.ru_utime.tv_sec+usage.ru_utime.tv_usec/1e6+usage.ru_stime.tv_sec+usage.ru_stime.tv_usec/1e6}}}}.dump();
    }catch(const std::exception& error){std::cerr<<error.what()<<'\n';return 1;}
}
