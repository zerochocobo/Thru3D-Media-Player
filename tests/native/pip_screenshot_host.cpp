#include "../../native/mpv/pip_screenshot_core.h"
#include "../../native/mpv/pip_screenshot_jpeg.h"
#include <fstream>
#include <iostream>
#include <iterator>
#include <chrono>
#include <ctime>

// picture width height recipe out region | out look: one part of the composed picture, or the view ahead.
int part(int argc,char** argv) {
    std::ifstream input(argv[2],std::ios::binary);
    std::vector<uint8_t> pixels{std::istreambuf_iterator<char>(input),std::istreambuf_iterator<char>()};
    const int width=std::stoi(argv[3]),height=std::stoi(argv[4]);
    if(pixels.size()!=size_t(width)*height*4)return 3;
    std::ifstream recipe(argv[5]);int geometry,stereo,tb,half,swap,fov;quest::pipshot::Region region;
    recipe>>geometry>>stereo>>tb>>half>>swap>>fov>>region.x>>region.y>>region.width>>region.height;
    const quest::pipshot::Mode mode{geometry,bool(stereo),bool(tb),bool(half),bool(swap),double(fov)};
    const quest::pipshot::Image source{pixels.data(),width,height,width*4,false};
    std::vector<uint8_t> out;const auto started=std::chrono::steady_clock::now();
    if(std::string(argv[1])=="look") {
        int w,h;float values[quest::pipshot::Look::count];recipe>>w>>h;for(auto& v:values)recipe>>v;
        if(!recipe)return 5;
        out.assign(size_t(w)*h*4,0x5a);
        quest::pipshot::project(source,mode,region,quest::pipshot::Look(values),w,h,out.data(),size_t(w)*4,[]{return false;});
    }else {
        int count;recipe>>count;std::vector<quest::pipshot::Window> windows;
        for(int i=0;i<count;++i){float values[quest::pipshot::stride];for(auto& v:values)recipe>>v;if(!recipe)return 5;windows.emplace_back(values);}
        out.assign(size_t(region.width)*region.height*4,0x5a);
        quest::pipshot::compose_region(source,{},mode,windows,region,out.data(),size_t(region.width)*4,[]{return false;});
    }
    std::ofstream(argv[argc-1],std::ios::binary).write(reinterpret_cast<const char*>(out.data()),out.size());
    std::cout<<"{\"compose_seconds\":"<<std::chrono::duration<double>(std::chrono::steady_clock::now()-started).count()<<"}\n";
    return 0;
}
int main(int argc,char** argv) {
    if(argc==7&&(std::string(argv[1])=="look"||std::string(argv[1])=="region"))
        try {return part(argc,argv);}catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
    if(argc!=6&&argc!=9)return 2;
    try {
        std::ifstream input(argv[1],std::ios::binary);
        std::vector<uint8_t> pixels{std::istreambuf_iterator<char>(input),std::istreambuf_iterator<char>()};
        const int width=std::stoi(argv[2]),height=std::stoi(argv[3]);
        if(pixels.size()!=size_t(width)*height*4)return 3;
        std::ifstream recipe(argv[5]);int geometry,stereo,tb,half,swap,fov,count;
        recipe>>geometry>>stereo>>tb>>half>>swap>>fov>>count;
        if(!recipe||count<0||count>3)return 4;
        std::vector<quest::pipshot::Window> windows;
        for(int i=0;i<count;++i){float values[quest::pipshot::stride];for(auto& v:values)recipe>>v;if(!recipe)return 5;windows.emplace_back(values);}
        std::vector<uint8_t> picture;std::vector<quest::pipshot::Image> images;
        if(argc==9){std::ifstream image(argv[6],std::ios::binary);picture.assign(std::istreambuf_iterator<char>(image),std::istreambuf_iterator<char>());
            const int w=std::stoi(argv[7]),h=std::stoi(argv[8]);if(picture.size()!=size_t(w)*h*4)return 6;
            images.push_back({picture.data(),w,h,w*4,false});}
        const auto started=std::chrono::steady_clock::now();const auto cpu=std::clock();
        const quest::pipshot::Image source{pixels.data(),width,height,width*4,false};
        const quest::pipshot::Mode mode{geometry,bool(stereo),bool(tb),bool(half),bool(swap),double(fov)};
        const std::string output=argv[4];
        if(output.size()>=4&&output.substr(output.size()-4)==".jpg") {
            quest::pipshot::Jpeg jpeg(argv[4],width,height);
            quest::pipshot::compose_rows(source,images,mode,windows,[&](const uint8_t* row){jpeg.row(row);},[]{return false;});
            jpeg.finish();
        }else quest::pipshot::compose(source,images,mode,windows,argv[4],[]{return false;});
        std::cout<<"{\"compose_seconds\":"<<std::chrono::duration<double>(std::chrono::steady_clock::now()-started).count()
            <<",\"cpu_seconds\":"<<double(std::clock()-cpu)/CLOCKS_PER_SEC<<"}\n";
        return 0;
    }catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
}
