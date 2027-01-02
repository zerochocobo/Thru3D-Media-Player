// Exercise the production stream's finalized watermark, cancellation and bounded
// restart used by the queue. No subtitle strings or media paths are reported.
#include "listening_host.h"
int main(int argc,char** argv){
    if(argc!=6){std::cerr<<"model_dir code silero.onnx media track\n";return 2;}
    try{
        const auto began=std::chrono::steady_clock::now();auto e=listening_engine(argv[1],argv[2],argv[3]);
        double covered=0,readerFrom=-1000,through=0;int opens=0,steps=0,emitted=0;bool cancelTested=false;
        auto reopen=[&]{e->cancelled=false;readerFrom=std::max(0.0,covered-8);through=readerFrom;listening_open(*e,argv[4],std::stoi(argv[5]),readerFrom);++opens;};
        reopen();
        while(!e->stopped&&steps++<10000){
            if(through-readerFrom>=300)reopen();
            const auto json=listening_step(e);emitted+=listening_lines(json);
            const double end=listening_number(json,"\"through\":"),settled=listening_number(json,"\"settled\":");
            if(end<through||end>through+1.01||settled>end)throw std::runtime_error("invalid_watermark");
            through=end;covered=std::max(covered,settled);
            if(!cancelTested&&through>=125){
                e->cancelled=true;bool rejected=false;try{listening_step(e);}catch(const std::exception&){rejected=true;}
                if(!rejected)throw std::runtime_error("cancel_not_observed");cancelTested=true;reopen();
            }
        }
        if(!e->stopped||!cancelTested||opens<3||covered<599.9||emitted==0)throw std::runtime_error("incomplete_queue_run");
        rusage usage{};getrusage(RUSAGE_SELF,&usage);
        std::cout<<"{\"covered_seconds\":"<<covered<<",\"opens\":"<<opens<<",\"steps\":"<<steps<<",\"finalized_updates\":"<<emitted
            <<",\"cancel_resume\":true,\"eof\":true,\"total_seconds\":"<<std::chrono::duration<double>(std::chrono::steady_clock::now()-began).count()<<",\"peak_rss_kib\":"<<usage.ru_maxrss<<"}\n";
    }catch(const std::exception& error){std::cerr<<error.what()<<'\n';return 1;}
}
