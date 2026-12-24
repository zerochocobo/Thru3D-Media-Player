// Host-only tests, no OpenXR or engine needed. Optional argument exercises
// a binary float-only SHARP PLY in a developer's private test directory.
// Assertions drive the decoder in the fixture, including Release builds.
#ifdef NDEBUG
#undef NDEBUG
#endif
#include "cloud.h"
#include <cassert>
#include <chrono>
#include <fstream>
#include <iostream>
#include <limits>
#include <string>
using namespace thru::gs;

namespace {
const int32_t Fields[]={0,4,8,28,32,36,40,44,48,52,24,12,16,20};
const View Front{{1,0,0},{0,1,0},{0,0,1},{0,0,0},1,1,.04f,1000,MaxResident,1};
using Record=std::array<float,14>;
template<class T> Bytes bytes(const std::vector<T>& v) {
    return {reinterpret_cast<const uint8_t*>(v.data()),v.size()*sizeof(T)};
}
uint32_t word(float f) {
    f=std::abs(f);
    uint32_t b;
    std::memcpy(&b,&f,sizeof(b));
    return b-OrderBase;
}
int index(float f) {return int(word(f)&(MaxResident-1));}

void verify(const Cloud& cloud,const View& view) {
    const auto& s=cloud.stats();
    assert(s.selected>=0 && s.selected<=s.visible && s.visible<=s.candidates && s.candidates<=cloud.size());
    assert(s.selected==std::min(s.visible,view.budget) && s.selected<=int(cloud.order().size()));
    assert(cloud.order().size()%OrderRow==0);
    std::vector<bool> used(cloud.size());
    float last=1e30f;
    const float epsilon=(cloud.bounds().hi-cloud.bounds().lo).length()*view.z.length()/
                        (s.selected<8192 ? 8100 : 65000)+1e-5f;
    for (int i=0;i<s.selected;i++) {
        const float f=cloud.order()[i];
        assert(std::isnormal(f) && (word(f)>>21)<=(cloud.sharp() ? 384u : 255u));
        const int id=index(f);
        assert(id<cloud.size() && !used[id]);
        used[id]=true;
        float z=cloud.centres()[id].p.dot(view.z);
        assert(z<=last+epsilon);
        last=z;
    }
}
void test_ordinary_lod() {
    // Decimate a tilted surface and a solid lattice by four. The same
    // number of points must cover an area in one case, a volume in the other.
    for (bool surface:{false,true}) {
        Cloud c;
        std::vector<Record> rows;
        for (int j=0;j<128;++j) {
            const float x=.04f*(j%4-1.5f), y=.04f*((j/4)%4-1.5f);
            const float u=.01f*(j%16-7.5f), v=.02f*(j/16-3.5f);
            const float z=surface ? .5f*u+.25f*v : .02f*(j/16-3.5f);
            rows.push_back({surface?u:x,surface?v:y,2.f+z,0,0,0,4,-5,-5,-5,1,0,0,0});
        }
        assert(c.begin(128,128,0,0) && c.ply(bytes(rows),56,Fields,14) && c.seal());
        assert(c.tiles().size()==1 && c.tiles()[0].surface==surface);
        auto v=Front;
        v.budget=32;
        assert(c.select(v) && c.stats().selected==32);
        verify(c,v);
        for (int i=0;i<32;i++) assert((word(c.order()[i])>>21)==(surface ? 64u : 38u));
    }
    // A repeated file is sampled identically regardless of IO chunking.
    // Each stratum has one representative, evenly split over both phases.
    constexpr int n=32768;
    std::vector<Record> rows;
    for (int j=0;j<n;++j) rows.push_back({float(j),0,1,0,0,0,4,-5,-5,-5,1,0,0,0});
    Cloud whole, split;
    assert(whole.begin(n,n/2,0,0) && whole.ply(bytes(rows),56,Fields,14) && whole.seal());
    assert(split.begin(n,n/2,0,0));
    for (int i=0;i<n;i+=93)
        assert(split.ply({bytes(rows).data+i*56, size_t(std::min(93,n-i))*56},56,Fields,14));
    assert(split.seal() && whole.size()==n/2 && split.size()==n/2);
    std::vector<bool> covered(n/2);
    int odd=0;
    for (int j=0;j<n/2;j++) {
        const int k=int(whole.centres()[j].p.x);
        assert(split.centres()[j].p.x==k && k>=0 && k<n && !covered[k/2]);
        covered[k/2]=true;
        odd+=k&1;
    }
    assert(std::abs(odd-n/4)<n/50);
}

// A coarse camera view can exchange a transparent anchor with its
// neighbour, but never across sheets, depth or strong colour edges.
void test_camera_anchors() {
    for (int variant=0;variant<4;variant++) {
        std::vector<Record> records;
        for (int i=0;i<Block;i++)
            records.push_back({(i%8)*.01f,((i/8)%8)*.01f,1.f+.01f*(i/64),0,0,0,-2,-5,-5,-5,1,0,0,0});
        records[variant==1 ? 65 : 1][6]=4;
        if (variant==2) records[1][2]=1.3f;
        if (variant==3) for (int i=3;i<=5;i++) {
            records[0][i]=-3;
            records[1][i]=3;
        }
        Cloud c;
        assert(c.begin(Block,Block,.08f,.08f));
        assert(c.ply(bytes(records),56,Fields,14) && c.seal());
        assert(c.size()==Block && c.tiles().size()==1);
        const auto& p=c.centres();
        assert(p[0].p.x==(variant==0 ? .01f : 0.f) && p[0].p.z==1.f && p[1].p.z==1.01f);
        // Every original point survives at full resolution.
        int origins=0,neighbours=0;
        for (auto v:p) {
            if (v.p.z>1.f && v.p.z<1.1f) continue;
            if (v.p.y==0.f && v.p.x==0.f) ++origins;
            if (v.p.y==0.f && v.p.x==.01f) ++neighbours;
        }
        assert(origins==1 && neighbours==1);
        View v=Front;
        for (int count:{2,8,Block}) {
            v.budget=count;
            assert(c.select(v) && c.stats().selected==count);
            verify(c,v);
        }
    }
}

void test_source_bounds() {
    // Only the first record survives the resident cut. The next valid
    // record still defines the pivot. Transparent or malformed outliers
    // must not shift it.
    const Record first={0,0,1,0,0,0,4,-5,-5,-5,1,0,0,0};
    std::vector<Record> records(6,first);
    records[1][0]=3; records[1][1]=-2;
    records[2][0]=40; records[2][6]=-30;
    records[3][0]=-30; records[3][10]=0;
    records[4][1]=50; records[4][7]=NAN;
    records[5][1]=20; records[5][5]=INFINITY;
    for (int capacity:{1,6}) {
        Cloud c;
        assert(c.begin(6,capacity,0,0) && c.ply(bytes(records),56,Fields,14) && c.seal());
        assert(c.size()==std::min(2,capacity));
        assert(c.bounds().lo.x==0 && c.bounds().hi.x==3);
        assert(c.bounds().lo.y==-2 && c.bounds().hi.y==0);
    }
    // Compare the direct SOG coordinate decoder with its large-source LUT.
    for (int n:{2,262144}) {
        Cloud c;
        std::array<float,518> info{-1,-1,-1,1,1,1};
        std::vector<uint8_t> positions(n*4), other(n*4,128);
        for (int j=0;j<3;j++) positions[(n-1)*4+j]=255;
        for (int i=3;i<n*4;i+=4) other[i]=255;
        assert(c.begin(n,1,0,0));
        assert(c.sog(2,info.data(),info.size(),bytes(positions),bytes(positions),
                     bytes(other),bytes(other),bytes(other)) && c.seal());
        assert(c.size()==1 && std::abs(c.bounds().lo.x+std::expm1(1.f))<1e-6f);
        assert(std::abs(c.bounds().hi.y-std::expm1(1.f))<1e-6f);
    }
}

void test_grid_focus() {
    constexpr int side=64, n=2*side*side;
    std::vector<Record> rows;
    for (int layer=0;layer<2;layer++) for (int y=0;y<side;y++) for (int x=0;x<side;x++) {
        const float z=1.f+.02f*layer;
        const float s=(x%4==0 && y%4==0) ? -2.5f : -3.9f;
        rows.push_back({(x-31.5f)*z/64,(y-31.5f)*z/64,z,0,0,0,3,s,s,s,1,0,0,0});
    }
    Cloud c;
    assert(c.begin(n,n,1,1) && c.ply(bytes(rows),56,Fields,14) && c.seal());
    assert(c.grid_overlap()>=6 && c.ranked_grid());
    Cloud prop;
    assert(prop.begin(n,n,1,1,false) && prop.ply(bytes(rows),56,Fields,14) && prop.seal());
    assert(!prop.ranked_grid() && prop.grid_overlap()==c.grid_overlap());
    View inspect=Front;
    inspect.focal=1.f;
    assert(c.select(inspect) && c.stats().selected<n);
    inspect.full_detail=true;
    assert(c.select(inspect) && c.stats().selected==n);
    verify(c,inspect);
    for (int i=0;i<n;++i) assert(c.order()[i]>=1.f && c.order()[i]<1.25f);
    inspect.offset.x=1.f;
    assert(c.select(inspect) && c.stats().selected==c.stats().candidates);
    assert(c.stats().selected>0 && c.stats().selected<n);
    View v=Front;
    v.budget=n/4;
    auto count_centre=[&](){
        assert(c.select(v));
        verify(c,v);
        int centre=0, sheets[2]{};
        for (int i=0;i<c.stats().selected;++i) {
            const auto p=c.centres()[index(c.order()[i])].p;
            if (std::abs(p.x)<.125f*p.z && std::abs(p.y)<.125f*p.z) ++centre;
            ++sheets[p.z>1.f];
        }
        assert(sheets[0]>v.budget/3 && sheets[1]>v.budget/3);
        return centre;
    };
    const int base=count_centre();
    assert(prop.select(v) && prop.order()==c.order());
    v.focus=true;
    assert(count_centre()>base*1.4f);
    const auto order=c.order();
    assert(std::any_of(order.begin(),order.begin()+c.stats().selected,[](float f){ return f<0; }));
    assert(c.select(v) && c.order()==order);
    for (int b:{55,128,2000,n}) {
        v.budget=b;
        for (float offset : {0.f,.88f,-.88f}) {
            v.offset.x=offset;
            assert(c.select(v));
            verify(c,v);
            if (b==n && offset==0) assert(c.stats().selected==n);
        }
    }
}

void test() {
    test_grid_focus();
    test_ordinary_lod();
    test_source_bounds();
    test_camera_anchors();
    Cloud bad;
    assert(!bad.begin(MaxSource+1,MaxResident,0,0));
    assert(!bad.begin(1,MaxResident+1,0,0));
    assert(!bad.begin(1,1,NAN,0));
    assert(!bad.seal() && !bad.select(Front));
    assert(bad.begin(1,1,0,0));
    assert(!bad.begin(1,1,0,0));
    std::vector<Record> records{{0,0,1,0,0,0,3,-5,-5,-5,1,0,0,0}};
    assert(!bad.ply(bytes(records),56,Fields,13));
    assert(!bad.ply(bytes(records),55,Fields,14));
    assert(!bad.ply(bytes(records),56,Fields,0));
    int32_t neg[14]={-1};
    assert(!bad.ply(bytes(records),56,neg,14));
    assert(!bad.seal());
    assert(bad.ply(bytes(records),56,Fields,14));
    assert(!bad.splat(bytes(records)));
    assert(bad.seal() && !bad.seal());
    View view=Front;
    view.tan_x=NAN;
    assert(!bad.select(view));
    view=Front;
    view.budget=0;
    assert(!bad.select(view));
    assert(bad.select(Front) && bad.stats().selected==1);
    assert(bad.shapes[0].h[2]==0x2c00 && bad.shapes[0].h[3]!=0);
    assert(bad.colors[0].r==128 && bad.colors[0].a==243);

    constexpr int side=128;
    for (int layer=0;layer<2;layer++)
        for (int y=0;y<side;y++) for (int x=0;x<side;x++)
            records.push_back({(x-64)/64.f,(y-64)/64.f,1.f+layer*.01f,0,0,0,4,-5,-5,-5,1,0,0,0});
    records.erase(records.begin());
    // The resident limit and the view limit may both be lower than the
    // source count. An odd quota must not discard a sheet on every tile.
    for (int cap:{256,512,537,2304,8187,16384}) {
        Cloud prop;
        assert(prop.begin(int(records.size()),cap,2,2));
        assert(prop.ply(bytes(records),56,Fields,14) && prop.seal());
        assert(prop.size()==cap && prop.tiles().size()==256);
        assert(prop.bounds().lo.x==-1 && prop.bounds().hi.x==63/64.f);
        assert(prop.bounds().lo.y==-1 && prop.bounds().hi.y==63/64.f);
        assert(prop.bounds().lo.z==1 && prop.bounds().hi.z==1.01f);
        int second=0;
        for (const auto& tile:prop.tiles()) {
            assert(tile.count>=cap/256 && tile.count<=(cap+255)/256);
            int sheet=0;
            for (int i=tile.first;i<tile.first+tile.count;i++)
                sheet+=prop.centres()[i].p.z>1;
            assert(std::abs(2*sheet-tile.count)<=1);
            second+=sheet;
        }
        if (cap%256==0) assert(second==cap/2);
        assert(prop.select(Front) && prop.stats().selected==cap);
        verify(prop,Front);
        if (cap==256 || cap==512 || cap==16384) {
            // One or more resident points per tile. The first surviving
            // point covers adjacent empty tiles only at the coarsest LOD.
            for (int kept:{1,128,256}) {
                View sparse=Front;
                sparse.budget=kept;
                assert(prop.select(sparse));
                verify(prop,sparse);
                const float ratio=float(records.size())/kept;
                const float width=std::cbrt(ratio+.18f*(ratio-1));
                const auto expected=uint32_t(std::min(384.f,(width-1)*64+.5f));
                assert(expected>255 && (kept!=1 || expected==384));
                for (int j=0;j<kept;j++) assert((word(prop.order()[j])>>21)==expected);
            }
        }
    }
    for (bool sharp:{true,false}) {
        const int n=int(records.size());
        Cloud c;
        assert(c.begin(n,n,sharp?2.f:0.f,2));
        assert(c.ply(bytes(records),56,Fields,14) && c.seal());
        assert(c.sharp()==sharp);
        assert(sharp ? c.grid_overlap()>0 && c.grid_overlap()<=128 : c.grid_overlap()==0);
        assert(c.size()==n && int(c.tiles().size())==n/Block);
        assert(c.select(Front) && c.stats().selected==n);
        verify(c,Front);
        for (int b:{1,100,128,255,256,257,511,512,513,2000,8192,16384,32767}) {
            view=Front; view.budget=b;
            assert(c.select(view) && c.stats().selected==b);
            verify(c,view);
            auto previous=c.order();
            assert(c.select(view) && previous==c.order());
            if (sharp && (b==128 || b==256 || b==512)) {
                const float ratio=float(n)/b;
                const auto expected=uint32_t((std::cbrt(ratio+.18f*(ratio-1))-1)*64+.5f);
                for (int j=0;j<b;j++) assert((word(c.order()[j])>>21)==expected);
            }
            if (sharp && b>=256) {
                std::array<int,256> layers{};
                for (int j=0;j<b;j++) {
                    const int id=index(c.order()[j]);
                    layers[id/Block]|=c.centres()[id].p.z>1 ? 2 : 1;
                }
                for (int mask:layers) assert(b>=512 ? mask==3 : mask!=0);
            }
            if (sharp && b%512==0) {
                int back=0;
                for (int j=0;j<b;j++) back+=c.centres()[index(c.order()[j])].p.z>1;
                assert(std::abs(back-b/2)<=int(c.tiles().size()));
            }
        }
        view=Front;
        view.tan_x=view.tan_y=.25f;
        assert(c.select(view) && c.stats().candidates<n/4 && c.stats().selected>n/16);
        verify(c,view);
        const int stereo=c.stats().candidates;
        for (int limit:{1,3,32,47,64,127,255,4096}) {
            auto clipped=view;
            clipped.budget=limit;
            assert(c.select(clipped));
            verify(c,clipped);
        }
        view.eye=0;
        assert(c.select(view) && c.stats().candidates<stereo);
        view=Front;
        view.offset.x=6;
        assert(c.select(view) && c.stats().selected==0);
        view=Front;
        view.z.z=-1;
        assert(c.select(view) && c.stats().selected==0);
        view=Front;
        view.offset.z=100;
        assert(c.select(view) && c.stats().selected<n/5);
    }
    records[0][1]=INFINITY;
    records[1][6]=-25;
    records[2][10]=0;
    Cloud filtered;
    assert(filtered.begin(int(records.size()),MaxResident,2,2));
    assert(filtered.ply(bytes(records),56,Fields,14) && filtered.seal());
    assert(filtered.size()==int(records.size())-3);
    assert(filtered.select(Front));
    verify(filtered,Front);
    Cloud limited;
    assert(limited.begin(int(records.size()),4000,0,0));
    assert(limited.ply(bytes(records),56,Fields,14) && limited.seal());
    assert(limited.size()<=4000 && limited.size()>=3997);
    assert(limited.select(Front));
    verify(limited,Front);
}
using Clock=std::chrono::steady_clock;
double elapsed(Clock::time_point start) {return std::chrono::duration<double,std::milli>(Clock::now()-start).count();}
void bench(const char* path) {
    std::ifstream file(path,std::ios::binary);
    assert(file);
    std::string line;
    int n=0;
    while (std::getline(file,line)) {
        if (line.rfind("element vertex ",0)==0) n=std::stoi(line.substr(15));
        if (line.rfind("end_header",0)==0) break;
    }
    assert(n>0 && n<=MaxSource);
    auto start=Clock::now();
    Cloud c;
    assert(c.begin(n,MaxResident,.82f,1.186f));
    for (int i=0;i<n;i+=32768) {
        std::vector<Record> batch(std::min(n-i,32768));
        assert(file.read(reinterpret_cast<char*>(batch.data()),bytes(batch).size));
        assert(c.ply(bytes(batch),56,Fields,14));
    }
    auto decode=elapsed(start);
    start=Clock::now();
    assert(c.seal());
    std::cout<<"read_ms="<<decode<<" arrange_ms="<<elapsed(start)<<" source="<<n
             <<" valid="<<c.size()<<" tiles="<<c.tiles().size()<<std::endl;
    for (float tangent:{1.f,.27f,.18f}) for (int budget:{120000,240000,300000,600000,1200000}) {
        View view=Front;
        view.focus=c.ranked_grid();
        view.budget=budget;
        view.tan_x=view.tan_y=tangent;
        view.focal=1200/tangent;
        assert(c.select(view));
        verify(c,view);
        std::vector<double> times;
        for (int i=0;i<13;i++) {
            view.z.x=i*.0001f;
            start=Clock::now();
            assert(c.select(view));
            times.push_back(elapsed(start));
        }
        std::sort(times.begin(),times.end());
        std::cout<<"tan="<<tangent<<" budget="<<budget<<" candidates="<<c.stats().candidates
                 <<" drawn="<<c.stats().selected<<" p50_ms="<<times[6]<<std::endl;
    }
}
}
int main(int argc,char** argv) {
    test();
    std::cout<<"cloud tests passed"<<std::endl;
    if (argc>1) bench(argv[1]);
}
