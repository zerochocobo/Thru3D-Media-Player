// Unpaced whole-source benchmark of the production reader and ASR step.
// Never prints paths or recognized text.
#include "listening_host.h"
int main(int argc,char** argv){
    if(argc!=6){std::cerr<<"model_dir code silero.onnx media track\n";return 2;}
    try{
        const auto started=std::chrono::steady_clock::now();
        auto e=listening_engine(argv[1],argv[2],argv[3]);
        const auto loaded=std::chrono::steady_clock::now();
        listening_open(*e,argv[4],std::stoi(argv[5]),0);
        const auto opened=std::chrono::steady_clock::now();
        double readMs=0,inferenceMs=0,maximumStepMs=0;int steps=0,lines=0;
        for(;!e->stopped&&steps<14401;++steps){
            const auto began=std::chrono::steady_clock::now();
            const auto result=listening_step(e);
            readMs+=listening_number(result,"\"read_ms\":");inferenceMs+=listening_number(result,"\"inference_ms\":");lines+=listening_lines(result);
            maximumStepMs=std::max(maximumStepMs,std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-began).count());
            if((steps+1)%60==0)std::cerr<<"processed_seconds="<<e->reader->cursor/16000.<<std::endl;
        }
        if(!e->stopped)return 3;
        const auto ended=std::chrono::steady_clock::now();
        rusage usage{};getrusage(RUSAGE_SELF,&usage);
        std::cout<<"{\"audio_seconds\":"<<e->reader->cursor/16000.
            <<",\"model_seconds\":"<<std::chrono::duration<double>(loaded-started).count()
            <<",\"open_seconds\":"<<std::chrono::duration<double>(opened-loaded).count()
            <<",\"processing_seconds\":"<<std::chrono::duration<double>(ended-opened).count()
            <<",\"total_seconds\":"<<std::chrono::duration<double>(ended-started).count()
            <<",\"read_seconds\":"<<readMs/1000<<",\"inference_seconds\":"<<inferenceMs/1000
            <<",\"max_step_seconds\":"<<maximumStepMs/1000<<",\"steps\":"<<steps
            <<",\"completed_lines\":"<<lines<<",\"peak_rss_kib\":"<<usage.ru_maxrss<<",\"eof\":true}"<<std::endl;
    }catch(const std::exception& error){std::cerr<<error.what()<<'\n';return 1;}
}
