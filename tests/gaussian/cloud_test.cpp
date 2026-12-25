// Host-only tests, no OpenXR or engine needed. Optional argument exercises
// a binary float-only SHARP PLY in a developer's private test directory.
// Assertions drive the decoder in the fixture, including Release builds.
#ifdef NDEBUG
#undef NDEBUG
#endif
#include "cloud.h"
#include "coverage.h"
#include "draw_tiles.h"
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
    // Force a fresh sort on a separate cloud. Include changed masks with
    // equal selected counts, rotations, changes of scale and visibility gaps.
    for (float x:{0.f,.001f,.1f,.73f,-.73f,5.f,5.f,0.f}) {
        for (float angle:{0.f,.071f}) {
            auto pose=inspect;
            pose.offset.x=x;
            pose.z.x=angle;
            for (float scale:{1.f,1.f,1.6f}) {
                pose.z.z=scale;
                assert(prop.select(Front) && prop.select(pose) && c.select(pose));
                assert(prop.stats().selected==c.stats().selected);
                assert(std::equal(c.order().begin(),c.order().begin()+c.stats().selected,prop.order().begin()));
            }
        }
    }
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

void test_viewer_pair() {
    Shape s{};
    ViewerPair pair{};
    s.h[0]=0x3c00; s.h[4]=0x3800;
    s.h[1]=0xc000; s.h[5]=0xb400;
    s.h[2]=1; s.h[6]=2;
    for (uint32_t i=0;i<65536;++i) {
        s.h[3]=s.h[8]=s.h[11]=uint16_t(i%0x7c00);
        s.h[7]=uint16_t(i); s.h[9]=uint16_t(~i); s.h[10]=uint16_t(i^0x8000u);
        const Color color{uint8_t(i),uint8_t(i>>8),uint8_t(~i),uint8_t(i)};
        assert(viewer_pair(s,color,pair));
        assert(pair.centre.x==16.5f && pair.centre.y==-32.25f && pair.centre.z==18*0x1p-24f);
        for (uint32_t bits : {pair.ab,pair.ed,pair.gf,pair.rgb,pair.alpha}) {
            const uint32_t exponent=(bits>>23)&255;
            assert(exponent>0 && exponent<255);
        }
        assert((pair.ab>>16)-128==s.h[3] && uint16_t(pair.ab)==s.h[7]);
        assert((pair.ed>>16)-128==s.h[8] && uint16_t(pair.ed)==s.h[9]);
        assert((pair.gf>>16)-128==s.h[11] && uint16_t(pair.gf)==s.h[10]);
        assert(uint8_t(pair.rgb)==color.r && uint8_t(pair.rgb>>8)==color.g &&
               uint8_t(pair.rgb>>16)==color.b && uint8_t(pair.alpha)==color.a);
    }
    s.h[8]=0x7c00;
    assert(!viewer_pair(s,{},pair));
}

void test_draw_tiles() {
    using namespace draw_tiles;
    Scheduler job;
    // Bridge two otherwise independent fragments. Neither endpoint may
    // cross the bridge, even if a different schedule is more coherent.
    for (int j=0;j<Packet;j++) {
        const int x=(j*13)%Side, y=(j*7)%Side;
        job.bounds[j]={x,y,std::min(x+j%4,Side-1),std::min(y+j%3,Side-1)};
    }
    job.bounds[58]={0,0,Side-1,Side-1};
    for (bool spread:{false,true}) {
        assert(job.arrange(Packet,spread));
        std::array<int,Packet> ranks{};
        for (int j=0;j<Packet;j++) ranks[job.permutation[j]]=j;
        for (int i=0;i<Packet;i++) {
            auto a=job.bounds[i];
            for (int j=0;j<i;j++) {
                auto b=job.bounds[j];
                if (a.x0<=b.x1 && b.x0<=a.x1 && a.y0<=b.y1 && b.y0<=a.y1)
                    assert(ranks[j]<ranks[i]);
            }
        }
        assert(job.permutation[58]==58);
    }
    const int n=Packet+3;
    float m[]={1,0,0,0,1,0,0,0,1,0,0,0};
    std::vector<Point> pts(n);
    std::vector<uint32_t> order(n),out(n);
    for (int i=0;i<n;i++) {
        pts[i]={{i%2 ? -.7f:.7f,0,1},.002f};
        order[i]=OrderBase+i;
    }
    auto run=[&](){return schedule(pts,bytes(order),n,m,false,reinterpret_cast<uint8_t*>(out.data()));};
    assert(run() && out!=order);
    assert(out[Packet]==order[Packet] && out[Packet+1]==order[Packet+2]);
    std::sort(out.begin(),out.end());
    assert(out==order);
    m[1]=.5f;
    assert(!run());
    m[1]=0;
    order.back()=OrderBase+n;
    assert(!run());
}

void test_distance() {
    std::vector<Record> rows;
    const int side=32;
    for (int sheet=0;sheet<2;sheet++) for (int y=0;y<side;y++) for (int x=0;x<side;x++) {
        const float z=(x<16 ? 1.f:6.f)+.01f*sheet;
        rows.push_back({(x-16)*.001f*z,(y-16)*.001f*z,z,0,0,0,4,-7,-7,-7,1,0,0,0});
    }
    for (bool grid:{true,false}) {
        Cloud c;
        assert(c.begin(int(rows.size()),MaxResident,grid ? .032f:0.f,grid ? .032f:0.f));
        assert(c.ply(bytes(rows),56,Fields,14) && c.seal());
        auto v=Front;
        v.full_detail=true;
        v.focal=300;
        assert(c.select(v));
        const auto original=c.order();
        v.distance_lod=true;
        for (bool balanced:{true,false}) {
            v.balanced=balanced;
            assert(c.select(v));
            verify(c,v);
            const int per_sheet=grid ? (balanced ? 384:256) : 512;
            assert(c.stats().candidates==2048 && c.stats().selected==1024+2*per_sheet);
            int near_count=0,far_sheet[2]{},cursor=0;
            for (int i=0;i<c.stats().selected;i++) {
                const auto sample=c.order()[i];
                const float z=c.centres()[index(sample)].p.z;
                if (z<3) { assert(word(sample)<MaxResident); near_count++; }
                else ++far_sheet[z>6.005f];
                while (cursor<2048 && index(original[cursor])!=index(sample)) cursor++;
                assert(cursor++<2048);
            }
            assert(near_count==1024 && far_sheet[0]==per_sheet && far_sheet[1]==per_sheet);
        }
        const auto distant=c.order();
        assert(c.select(v) && c.order()==distant);
        v.focal=1300;
        assert(c.select(v) && c.order()==original);
        v.focal=300;
        assert(c.select(v) && c.order()==distant);
        v.distance_lod=false;
        assert(c.select(v) && c.order()==original);
        v.distance_lod=true;
        v.offset.z=-3.1f;
        assert(c.select(v) && c.stats().selected==c.stats().candidates && c.stats().selected==1024);
    }
}

void test_protected_grid() {
    // Two colours with equal luminance, a partially empty tile, a large
    // ellipse and a broad depth edge must each disqualify a distant leaf.
    for (int variant=0;variant<4;variant++) {
        Cloud c;
        std::vector<Record> rows;
        for (int i=0;i<Block;++i) {
            float z=variant==3 && i==1 ? 2.f : 6.f;
            float r=variant==2 && i==5 ? -2.f:-7.f;
            float chroma=variant==0 ? (i%2 ? 1.f:-1.f):0.f;
            float opacity=variant==1 && i<16 ? -10.f:4.f;
            rows.push_back({.001f*(i%8),.001f*((i/8)%8),z,chroma,0,-chroma,opacity,r,r,r,1,0,0,0});
        }
        assert(c.begin(Block,Block,.008f,.008f) && c.ply(bytes(rows),56,Fields,14) && c.seal());
        auto v=Front;
        v.focal=300; v.full_detail=true;
        assert(c.select(v));
        const auto original=c.order();
        v.distance_lod=true;
        assert(c.select(v) && c.order()==original && c.stats().selected==c.size());
    }
}

void test() {
    test_protected_grid();
    test_distance();
    test_draw_tiles();
    {
        coverage::Bins bins(16);
        bins.add(16,16,16,0,16);
        assert(bins.bbox==4 && bins.quads==4 && bins.triangles==6);
        bins.add(-30,100,1,0,1);
        assert(bins.quads==4 && bins.triangles==6);
        assert(bins.short_diagonal==6);
        coverage::Bins slanted(16);
        slanted.add(16,32,16,-16,16);
        assert(slanted.quads==6 && slanted.triangles==10 && slanted.short_diagonal==6);
        coverage::Blend blend;
        for (int j=0;j<64;++j) blend.add({10,30,70,255},j==35 ? 1. : .01,j);
        assert(blend.hidden==32 && blend.pixel[1]==30 && blend.pixel[3]==255);
        coverage::Blend clear;
        for (int j=0;j<64;++j) assert(clear.add({0,0,0,0},0.,j));
        assert(!clear.hidden);
    }
    test_viewer_pair();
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
// Full viewer -> retreat -> approach. Use the unfiltered sort as an
// independent oracle at every pose, even when a tile leaves the frustum.
void distance_sweep(Cloud& c) {
    auto v=Front;
    v.full_detail=true;
    v.focal=1000;
    v.eye=.065f;
    v.tan_x=v.tan_y=1.25f;
    std::vector<int> counts;
    std::vector<double> times;
    std::vector<float> initial;
    for (int i=0;i<=48;i++) {
        v.offset.z=std::min(i,48-i)*.25f;
        v.distance_lod=false;
        assert(c.select(v));
        assert(c.stats().selected==c.size());
        const auto all=c.order();
        if (!i) initial=all;
        else assert(all==initial);
        v.distance_lod=true;
        const auto start=Clock::now();
        assert(c.select(v));
        times.push_back(elapsed(start));
        const int n=c.stats().selected;
        if (i==0 || i==48) assert(n==c.size() && c.order()==initial);
        if (i>0 && i<=24) assert(n<=counts.back());
        if (i>24) assert(n==counts[48-i]);
        counts.push_back(n);
        int cursor=0;
        for (int j=0;j<c.size();++j) {
            const int id=index(all[j]);
            const auto& point=c.centres()[id];
            const bool protected_point=point.p.z+v.offset.z-3*point.radius-v.eye<=3;
            bool found=cursor<n && index(c.order()[cursor])==id;
            if (protected_point) assert(found && c.order()[cursor]==all[j]);
            cursor+=found;
        }
        assert(cursor==n);
    }
    assert(counts[24]<counts[0]);
    std::sort(times.begin(),times.end());
    std::cout<<"distance_poses="<<counts.size()<<" full="<<counts[0]<<" at_3="<<counts[12]
             <<" at_5="<<counts[20]<<" at_6="<<counts[24]<<" return="<<counts.back()
             <<" p50_ms="<<times[24]<<" p95_ms="<<times[46]<<std::endl;
}

void bench(const char* path,const std::string& mode) {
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
    if (mode=="--distance") return distance_sweep(c);
    if (mode=="--coverage") {
        const auto bounds=c.bounds();
        const float longest=(bounds.hi-bounds.lo).max_axis();
        const float hand=.3f/longest,large=std::min(10.f,8.f/longest);
        coverage::measure(c,Front,"open",1,{});
        coverage::measure(c,Front,"hand",hand,Vec3{0,.35f,.55f}-(bounds.lo+bounds.hi)*(.5f*hand));
        coverage::measure(c,Front,"max",large,{0,0,std::max(bounds.lo.z,.45f)-bounds.lo.z*large});
        return;
    }
    for (bool rotation:{false,true}) {
        auto view=Front;
        view.full_detail=true;
        std::vector<double> times;
        for (int i=0;i<=40;i++) {
            view.offset.x=.015f*std::sin(float(i));
            if (rotation) view.z.x=i*.001f;
            start=Clock::now();
            assert(c.select(view));
            if (i>0) times.push_back(elapsed(start));
            assert(c.stats().candidates==c.stats().selected);
        }
        std::sort(times.begin(),times.end());
        std::cout<<"full "<<(rotation ? "turn" : "pan")<<" selected="<<c.stats().selected
                 <<" p50_ms="<<times[20]<<" p95_ms="<<times[38]<<std::endl;
    }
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
    if (argc>1) bench(argv[1],argc>2 ? argv[2] : "");
}
