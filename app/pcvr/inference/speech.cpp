// Windows transport for native/narration/narration_jni.cpp::Engine.
// One bounded UTF-8 request returns interleaved stereo PCM at 48000 Hz.
#define WIN32_LEAN_AND_MEAN
#define ORT_API_MANUAL_INIT
#include <windows.h>
#include <intrin.h>
#include <filesystem>
#include <cstdint>
#include "pipe.h"

// MSVC has no unsigned __int128. Preserve the shared PCG state and draws.
struct WindowsWide {
    uint64_t lo, hi;
    constexpr WindowsWide(uint64_t l, uint64_t h=0):lo(l),hi(h){}
    constexpr explicit operator uint64_t() const {return lo;}
    constexpr explicit operator unsigned() const {return unsigned(lo);}
    constexpr WindowsWide operator|(uint64_t a)const{return {lo|a,hi};}
    constexpr WindowsWide operator^(WindowsWide a)const{return {lo^a.lo,hi^a.hi};}
    constexpr WindowsWide operator<<(unsigned n)const{return {0,lo<<(n-64)};}
    constexpr WindowsWide operator>>(unsigned n)const{return {hi>>(n-64),0};}
    WindowsWide operator+(WindowsWide a)const{return {lo+a.lo,hi+a.hi+(lo+a.lo<lo)};}
    WindowsWide operator*(WindowsWide a)const{
        uint64_t h; auto l=_umul128(lo,a.lo,&h);
        return {l,h+lo*a.hi+hi*a.lo};
    }
};
#include "engine.h"

// A voice of the user's own arrives as codes with every request. One is kept, as on the headset,
// so only a change of voice reads its prefix again.
static void own_voice(moss::Engine& engine,const std::string& key,const moss::J& codes) {
    const size_t size=codes.size();
    if(key.rfind("custom:",0)!=0||key.size()>64||size<37*16||size>125*16||size%16)throw std::runtime_error("Invalid voice");
    std::vector<int32_t> values;values.reserve(size);
    for(const auto& code:codes){const int value=int(code.get<double>());if(value<0||value>=1024)throw std::runtime_error("Invalid voice");values.push_back(value);}
    const auto known=engine.personal_voices.find(key);
    if(known!=engine.personal_voices.end()&&known->second==values)return;
    engine.personal_voices.clear();engine.personal_voices.emplace(key,std::move(values));
    engine.prefix_kv.clear();engine.prefix_voice.clear();
}

int main(int argc,char** argv) {
    if(argc!=3 || std::string(argv[1])!="moss") return 2;
    wchar_t file[32768];
    DWORD n=GetModuleFileNameW(nullptr,file,32768);
    if(!n || n>=32768) return 2;
    auto dir=std::filesystem::path(file).parent_path();
    if(!SetCurrentDirectoryW(dir.c_str())) return 2;
    auto dll=LoadLibraryExW((dir/L"pcvr-ort.dll").c_str(),nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
    if(!dll)return 3;
    auto get=reinterpret_cast<decltype(&OrtGetApiBase)>(GetProcAddress(dll,"OrtGetApiBase"));
    if(!get)return 3;
    auto api=get()->GetApi(ORT_API_VERSION);
    if(!api)return 3;
    Ort::InitApi(api);
    HANDLE inputPipe=GetStdHandle(STD_INPUT_HANDLE), outputPipe;
    if(!DuplicateHandle(GetCurrentProcess(),GetStdHandle(STD_OUTPUT_HANDLE),GetCurrentProcess(),&outputPipe,0,FALSE,DUPLICATE_SAME_ACCESS))return 3;
    FILE* sink=nullptr;
    freopen_s(&sink,"NUL","w",stdout);
    try{
        moss::Engine engine(".");
        uint32_t request[2];
        while(transfer(inputPipe,request,sizeof(request),false)){
            if(!request[0]||request[0]>32768)return 4;
            std::string body(request[0],'\0');
            if(!transfer(inputPipe,body.data(),request[0],false))return 4;
            std::vector<int16_t> pcm;
            try{
                auto input=moss::J::parse(body);
                const auto voice=input.at("voice").get<std::string>();
                if(input.contains("codes"))own_voice(engine,voice,input["codes"]);
                auto result=engine.generate(input.at("text").get<std::string>(),voice,0,
                    [&](const std::vector<float>& data){
                        if(pcm.size()+data.size()>96000*20)throw std::length_error("Duration");
                        for(float sample:data)pcm.push_back(int16_t(std::lround(std::clamp(sample,-1.f,1.f)*32767.f)));
                        return true;
                    },input.value("frames",250),input.value("skip",0),input.value("precision",false));
                if(!result.value("eos",false) && !input.value("keep",false))pcm.clear();
            }catch(const std::exception&){pcm.clear();}
            uint32_t header[]={uint32_t(pcm.size()*2),1};
            if(!transfer(outputPipe,header,sizeof(header),true) ||
               !transfer(outputPipe,pcm.data(),header[0],true))return 4;
        }
        return 0;
    }catch(const std::exception&){return 5;}
}
