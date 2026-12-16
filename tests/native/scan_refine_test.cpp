// Run without arguments for a standalone photometric check, or pass
// held-core.bin held-views.bin held-fit.bin from test_tool_scan_heldout.gd.
#include "../../native/xr-layer/scan_refine.h"

#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iterator>
#include <vector>

namespace {
using Bytes = std::vector<uint8_t>;
Bytes load(const char* path) {
    std::ifstream f(path,std::ios::binary);
    return Bytes(std::istreambuf_iterator<char>(f),std::istreambuf_iterator<char>());
}
template<class T>
void append(Bytes& b, const T& v) {
    const auto* src=reinterpret_cast<const uint8_t*>(&v);
    b.insert(b.end(),src,src+sizeof(v));
}
void check() {
    // A dark initial patch seen from two positions has to approach the
    // observed paint without changing shape dramatically or moving a hidden point.
    Bytes packet;
    const uint32_t header[]={0x31565354,2};
    append(packet,header);
    for (int i=0;i<2;++i) {
        const uint32_t wh[]={6,6};
        append(packet,wh);
        const float cam[]={50,-50,2.5f,2.5f,0,1,0,0,i ? .008f : -.008f,0,1,0,0,0,0,1,0};
        append(packet,cam);
        for (int j=0;j<36;++j) append(packet,1.f);
        for (int j=0;j<576;++j) packet.insert(packet.end(),{182,91,73});
    }
    float core[32]={0,0,-1,0,.0001f,0,0,.0001f,0,.00001f,.9f,0,.4f,.3f,.2f,-.0001f};
    std::memcpy(core+16,core,64);
    core[18]=-1.3f;
    float old[32];
    std::memcpy(old,core,sizeof(core));
    assert(!scan_refine::fit(nullptr,2,packet.data(),packet.size()));
    assert(!scan_refine::fit(core,120001,packet.data(),packet.size()));
    for (size_t k=0;k<packet.size();k+=67)
        assert(!scan_refine::fit(core,2,packet.data(),k));
    assert(!scan_refine::fit(core,2,packet.data(),packet.size()-1));
    assert(!std::memcmp(core,old,sizeof(core)));
    std::atomic<int> state{-1};
    assert(!scan_refine::fit(core,2,packet.data(),packet.size(),&state));
    assert(!std::memcmp(core,old,sizeof(core)));
    state.store(0);
    assert(scan_refine::fit(core,2,packet.data(),packet.size(),&state));
    assert(state.load()>90 && state.load()<100);
    assert(core[12]>.62f && core[12]>core[13] && core[13]>core[14]);
    assert(std::abs(core[2]+1)<.007f && core[10]>0 && core[10]<=1);
    assert(std::abs(core[4]+core[15])<1e-9 && core[9]>0);
    assert(!std::memcmp(core+16,old+16,64));
    // Mixed-density training crops, including more than the old 18 views.
    Bytes mixed;
    const uint32_t v2[]={0x32565354,32};
    append(mixed,v2);
    for (int i=0;i<32;++i) {
        const uint32_t pitch=i%2 ? 4 : 8;
        const uint32_t grid[]={6,6,pitch};
        append(mixed,grid);
        const float camera[]={50,-50,2.5f,2.5f,0,1,0,0,0,0,1,0,0,0,0,1,0};
        append(mixed,camera);
        for (int j=0;j<36;++j) append(mixed,1.f);
        for (unsigned j=0;j<36*pitch*pitch;++j) mixed.insert(mixed.end(),{182,91,73});
    }
    std::vector<float> children;
    std::memcpy(core,old,sizeof(core));
    assert(!scan_refine::fit(core,2,mixed.data(),mixed.size()-1));
    mixed[16]=7;
    assert(!scan_refine::fit(core,2,mixed.data(),mixed.size()));
    mixed[16]=8;
    mixed[4]=33;
    assert(!scan_refine::fit(core,2,mixed.data(),mixed.size()));
    mixed[4]=32;
    assert(!std::memcmp(core,old,sizeof(core)));
    assert(scan_refine::fit(core,2,mixed.data(),mixed.size(),nullptr,&children));
    assert(children.empty() && core[12]>.62f);
    assert(!std::memcmp(core+16,old+16,64));
    std::printf("Visible red %.3f -> %.3f. Hidden layer unchanged. Invalid input rejected.\n",old[12],core[12]);
}
}

int main(int argc, char** argv) {
    check();
    if (argc==1) return 0;
    if (argc!=4) return 2;
    const Bytes b=load(argv[1]), v=load(argv[2]);
    if (b.empty() || b.size()%64 || v.empty()) return 3;
    std::vector<float> core(b.size()/4);
    std::memcpy(core.data(),b.data(),b.size());
    const auto start=std::chrono::steady_clock::now();
    std::vector<float> children;
    if (!scan_refine::fit(core.data(),core.size()/16,v.data(),v.size(),nullptr,&children)) return 4;
    core.insert(core.end(),children.begin(),children.end());
    assert(core.size()<=16*scan_refine::max_points);
    for (float x : core) if (!std::isfinite(x)) return 5;
    std::printf("%zu points, %.3f s\n",core.size()/16,
        std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count());
    return std::ofstream(argv[3],std::ios::binary).write(reinterpret_cast<const char*>(core.data()),core.size()*sizeof(float)) ? 0 : 6;
}
