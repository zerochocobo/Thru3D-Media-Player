// Long silence between speech: every step's clock and cue timing, no text.
#include "listening_host.h"
int main(int argc,char** argv){
    if(argc!=6){std::cerr<<"model_dir code silero.onnx media start\n";return 2;}
    try{
        auto e=listening_engine(argv[1],argv[2],argv[3]);
        listening_open(*e,argv[4],0,std::stod(argv[5]));
        for(int i=0;!e->stopped&&i<3600;++i){
            auto result=listening_step(e);
            // Drop recognized text; keep the clock and cue boundaries.
            std::string clean;bool quoted=false;
            for(size_t j=0;j<result.size();++j){
                if(result.compare(j,8,"\"text\":\"")==0){clean+="\"text\":\"\"";j+=7;quoted=true;continue;}
                if(quoted){if(result[j]=='\\'){++j;continue;}if(result[j]=='"')quoted=false;continue;}
                clean+=result[j];
            }
            std::cout<<clean<<std::endl;
        }
        return e->stopped?0:3;
    }catch(const std::exception& error){std::cerr<<error.what()<<'\n';return 1;}
}
