// Same production audio reader, step logic and models on desktop Linux.
#include "listening_host.h"
int main(int argc,char** argv){
    if(argc!=7){std::cerr<<"model_dir code silero.onnx media track start\n";return 2;}
    try{
        auto e=listening_engine(argv[1],argv[2],argv[3]);
        listening_open(*e,argv[4],std::stoi(argv[5]),std::stod(argv[6]));
        for(int i=0;!e->stopped&&i<180;++i)std::cout<<listening_step(e)<<std::endl;
        if(!e->stopped)return 3;
        e->cancelled=true;bool cancelled=false;try{listening_step(e);}catch(const std::exception&){cancelled=true;}
        return cancelled?0:4;
    }catch(const std::exception& error){std::cerr<<error.what()<<'\n';return 1;}
}
