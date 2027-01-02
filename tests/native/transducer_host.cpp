// Desktop check of native/narration/transducer.h on the player's own speech ranges (tools/Test-TransducerHost.sh).
//   transducer-host <model folder> <code> <language> <file.wav>... [--plain]
// Prints the "live" lines research/moonshine_asr/live_score.py reads. They hold dialogue: keep them out of Git.
#include "../../native/narration/transducer.h"
#include "json.hpp"
#include <chrono>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <sys/resource.h>

static std::vector<float> wav(const std::string& path){
    std::ifstream in(path,std::ios::binary);std::vector<char> bytes((std::istreambuf_iterator<char>(in)),{});
    for(size_t at=12;at+8<=bytes.size();){
        uint32_t size;std::memcpy(&size,bytes.data()+at+4,4);
        if(!std::memcmp(bytes.data()+at,"data",4)){
            std::vector<float> out(std::min<size_t>(size,bytes.size()-at-8)/2);
            for(size_t i=0;i<out.size();++i){int16_t v;std::memcpy(&v,bytes.data()+at+8+2*i,2);out[i]=v/32768.f;}
            return out;
        }
        at+=8+size+(size&1);
    }
    throw std::runtime_error("wav "+path);
}

int main(int argc,char** argv){
    if(argc<5){std::cerr<<"model_folder code language file.wav... [--plain]\n";return 2;}
    try{
        const bool plain=!std::strcmp(argv[argc-1],"--plain");const int files=argc-int(plain);
        const auto now=[]{return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();};
        double audio=0,used=0,longest=0;const double began=now();
        Transducer reader(argv[1],argv[2]);
        std::cerr<<"loaded in "<<now()-began<<" s\n";
        for(int f=4;f<files;++f){
            const std::string path=argv[f];const auto pcm=wav(path);audio+=double(pcm.size())/16000;
            std::ifstream ranges(path+".ranges");size_t start,length;
            while(ranges>>start>>length){
                const double at=now();
                const auto text=reader.read(pcm.data()+start,std::min(length,pcm.size()-start),!plain,plain?0.f:1.f);
                used+=now()-at;longest=std::max(longest,now()-at);
                if(text.empty())continue;
                const double from=double(start)/16000,to=double(start+length)/16000;
                std::printf("live\t%s-%s\t%.3f\t%.3f\t%.3f\t%s\n",argv[3],path.substr(path.rfind('/')+1).c_str(),to,from,to,
                    nlohmann::ordered_json::array({{{"text",text},{"start",from},{"end",to},{"join",false}}}).dump().c_str());
            }
        }
        rusage usage{};getrusage(RUSAGE_SELF,&usage);
        std::printf("round\t0\t%.3f\t%.3f\t%.3f\t0\ncast\t1\t%.3f\t0\t0\t%.3f\t0\nmemory\tend\tVmHWM\t%ld\n",audio,used,used,used,longest,usage.ru_maxrss);
    }catch(const std::exception& error){std::cerr<<error.what()<<'\n';return 1;}
}
