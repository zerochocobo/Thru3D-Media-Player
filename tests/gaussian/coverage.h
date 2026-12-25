// Offline diagnostic for the camera-aligned SHARP benchmark. Walk the
// original parallelograms (including corners) front to back at pixel centres.
// No threshold here participates in rendering, selection or export.
#pragma once
#include "cloud.h"
#include "draw_tiles.h"
#include <cstdlib>
#include <iostream>
#include <array>

namespace coverage {
// Clip the continuous quad and its two triangles to tile columns. The
// sloping diagonal splits the column into two vertical intervals. This is
// geometry accounting, not an estimate of the driver's private tile size.
struct Bins {
    static constexpr int Size=1280;
    int step;
    std::vector<uint32_t> counts;
    uint64_t bbox=0, quads=0, triangles=0, short_diagonal=0;
    explicit Bins(int side):step(side),counts((Size/side)*(Size/side)){}
    void add(double x,double y,double w,double s,double h) {
        if (!(w>0 && h>0)) return;
        const int n=Size/step;
        auto lower=[&](double t) {return int(std::floor(std::clamp(t/step,0.,double(n))));};
        auto upper=[&](double t) {return int(std::ceil(std::clamp(t/step,0.,double(n))));};
        const int left=lower(x-w),right=upper(x+w);
        bbox+=uint64_t(right-left)*(upper(y+h+std::abs(s))-lower(y-h-std::abs(s)));
        for (int i=left;i<right;++i) {
            const double a=std::max(-1.,(i*step-x)/w), b=std::min(1.,((i+1)*step-x)/w);
            const double lo=y+std::min(s*a,s*b)-h, hi=y+std::max(s*a,s*b)+h;
            const int first=lower(lo), end=upper(hi);
            // Camera-frame y points down. The original 0-2 diagonal has
            // opposite signs on the two local axes after the vertical flip.
            const double da=y+(s-h)*a,db=y+(s-h)*b;
            triangles+=upper(std::max(da,db))-first + end-lower(std::min(da,db));
            // Rotating the corner numbering by one would select the
            // other diagonal. Count the potential savings before changing
            // interpolation or sample coverage on a real render target.
            const double slope=s+(s<0 ? h : -h);
            const double sa=y+slope*a,sb=y+slope*b;
            short_diagonal+=upper(std::max(sa,sb))-first + end-lower(std::min(sa,sb));
            quads+=end-first;
            for (int j=first;j<end;++j) ++counts[j*n+i];
        }
    }
    void report(const char* name, uint64_t hits) {
        std::sort(counts.begin(),counts.end());
        const auto start=std::upper_bound(counts.begin(),counts.end(),0u);
        const auto nonempty=counts.end()-start;
        if (!nonempty) std::abort();
        std::cout<<name<<" tile="<<step<<" aabb="<<bbox<<" quads="<<quads
                 <<" triangles="<<triangles<<" short_diagonal="<<short_diagonal
                 <<" active="<<nonempty<<" p95="<<start[nonempty*95/100]
                 <<" peak="<<counts.back()<<" tests_per_hit="<<double(quads)*step*step/hits<<std::endl;
    }
};

// Bounds on a hypothetical 8-bit target, using a separate reference blend.
// Every channel is monotone in dst. If even black and white converge, no
// input to this block can affect the final byte. No epsilon termination.
struct Blend {
    std::array<int,4> pixel{}, low{}, high{255,255,255,255};
    int hidden=0;
    bool add(thru::gs::Color src,double alpha,int index) {
        const int color[]={src.r,src.g,src.b,255};
        bool same=true;
        for (int c=0;c<4;++c) {
            const auto mix=[&](int dst){return int(dst+(color[c]-dst)*alpha+.5);};
            const int next=mix(pixel[c]);
            same&=next==pixel[c];
            pixel[c]=next;
            low[c]=mix(low[c]);
            high[c]=mix(high[c]);
        }
        if ((index&31)==31) {
            if (low==high) hidden=index-31;
            low.fill(0);
            high.fill(255);
        }
        return same;
    }
};

inline double half_value(uint16_t h) {
    const int e=(h>>10)&31;
    return std::ldexp((h&32768 ? -1. : 1.)*((h&1023)+(e ? 1024 : 0)),e ? e-25 : -24);
}

// Count distinct (32 consecutive slots, 16x16 tile) pairs for each
// permutation. This models packet locality, not hardware wave size.
struct Locality {
    static constexpr int Side=80;
    std::array<int,Side*Side> seen{};
    uint64_t packets=0;
    int moved=0;
    void record(int slot, const thru::gs::draw_tiles::Rect& rect) {
        const int packet=slot/32+1;
        for (int y=rect.y0;y<=rect.y1;y++) for (int x=rect.x0;x<=rect.x1;x++) {
            int& tag=seen[Side*y+x];
            packets+=tag!=packet;
            tag=packet;
        }
    }
};

inline void measure(thru::gs::Cloud& cloud, thru::gs::View view, const char* name,
                    float scale, thru::gs::Vec3 offset) {
    using namespace thru::gs;
    constexpr int size=1280;
    const double tangent=std::tan(43.*std::acos(-1.)/180.);
    const double lens=.5*(size-1)/tangent;
    view.x.x=view.y.y=view.z.z=scale;
    view.offset=offset;
    view.full_detail=true;
    view.tan_x=view.tan_y=float(std::tan(std::atan(tangent)+.09));
    view.eye=.065f;
    if (!cloud.select(view) || cloud.stats().selected!=cloud.stats().candidates) std::abort();
    std::vector<Blend> blend(size*size);
    Bins bins[]={Bins(8),Bins(16),Bins(32)};
    uint64_t identical=0, hidden=0, byte_zero=0;
    std::vector<int> layers(size*size,0);
    std::vector<uint8_t> blocked(size*size,0);
    uint64_t hits=0,opaque=0,sub_byte=0,sub_float=0;
    // Keep the original front-to-back transmission diagnostic and run
    // the byte-accurate blend simulation in physical draw order.
    std::vector<double> transmission(size*size,1.);
    const int count=cloud.stats().selected;
    std::vector<draw_tiles::Rect> rects(cloud.size(),{0,0,-1,-1});
    for (int k=0;k<2*count;++k) {
        const bool front_to_back=k>=count;
        uint32_t bits;
        std::memcpy(&bits,&cloud.order()[front_to_back ? 2*count-1-k : k],4);
        const auto id=bits-OrderBase;
        if (id>=uint32_t(cloud.size())) std::abort();
        const auto& h=cloud.shapes[id].h;
        const auto v=[&](int i){return half_value(h[i]);};
        const double z=(16*v(2)+v(6))*scale+offset.z;
        if (z<=.0001) continue;
        const double px=((16*v(0)+v(4))*scale+offset.x)/z;
        const double py=((16*v(1)+v(5))*scale+offset.y)/z;
        const double cx=(1+px/tangent)*size*.5, cy=(1+py/tangent)*size*.5;
        const double x=std::clamp(px,-1.3*tangent,1.3*tangent);
        const double y=std::clamp(py,-1.3*tangent,1.3*tangent);
        const double f=lens*scale/z;
        const double a=f*(v(3)-x*v(9)), b=-f*x*v(10), c=-f*x*v(11);
        const double d=f*(v(7)-y*v(9)), e=f*(v(8)-y*v(10)), g=-f*y*v(11);
        const double rx=std::sqrt(a*a+b*b+c*c+.3);
        const double skew=(a*d+b*e+c*g)/rx;
        const double ry=std::sqrt(std::max(.3,d*d+e*e+g*g-skew*skew));
        const double alpha=cloud.colors[id].a/255.;
        if (alpha<=.00392) continue;
        const double limit=std::sqrt(std::min(9.,2.*std::log(alpha/.00392)));
        if (!front_to_back) for (auto& bin:bins) bin.add(cx,cy,rx*limit,skew*limit,ry*limit);
        if (!front_to_back) {
            auto tile=[](double p){return std::clamp(int(std::floor(p/16)), -1,80);};
            rects[id]={std::max(0,tile(cx-rx*limit)),std::max(0,tile(cy-(std::abs(skew)+ry)*limit)),
                       std::min(79,tile(cx+rx*limit)),std::min(79,tile(cy+(std::abs(skew)+ry)*limit))};
        }
        const auto pixel=[=](double x){return int(std::clamp(std::ceil(x-.5),0.,double(size)));};
        const int last=pixel(cx+rx*limit);
        for (int ix=pixel(cx-rx*limit);ix<last;ix++) {
            const double u=(ix+.5-cx)/rx;
            const double base=cy+skew*u;
            const int end=pixel(base+ry*limit);
            for (int iy=pixel(base-ry*limit);iy<end;iy++) {
                const int j=iy*size+ix;
                const double w=(iy+.5-base)/ry;
                const double opacity=alpha*std::exp(-.5*(u*u+w*w));
                if (!front_to_back) {
                    byte_zero+=opacity*255.<.5;
                    identical+=blend[j].add(cloud.colors[id],opacity,layers[j]++);
                    continue;
                }
                auto& t=transmission[j];
                ++hits;
                // A product can underflow to zero without any opaque sample.
                opaque+=blocked[j];
                if (alpha==1. && u==0. && w==0.) blocked[j]=1;
                sub_byte+=t<.5/255;
                sub_float+=t<1e-7;
                t*=1.-opacity;
            }
        }
    }
    for (const auto& b:blend) hidden+=b.hidden;
    std::sort(layers.begin(),layers.end());
    const auto first=std::upper_bound(layers.begin(),layers.end(),0);
    const auto covered=layers.end()-first;
    if (!covered) std::abort();
    std::cout<<name<<" drawn="<<cloud.stats().selected<<" pixels="<<covered<<" hits="<<hits
             <<" mean="<<double(hits)/covered<<" p50="<<first[covered/2]<<" p95="<<first[covered*95/100]
             <<" behind_opaque="<<opaque<<" below_1e-7_pct="<<100.*sub_float/hits
             <<" below_half_byte_pct="<<100.*sub_byte/hits<<std::endl;
    for (auto& bin:bins) bin.report(name,hits);
    std::cout<<name<<" simulated_unchanged_pct="<<100.*identical/hits<<" alpha_zero_u8_pct="<<100.*byte_zero/hits
             <<" certified_by_32_pct="<<100.*hidden/hits<<std::endl;
    const float m[]={scale,0,0,0,scale,0,0,0,scale,offset.x,offset.y,offset.z};
    const Bytes source{reinterpret_cast<const uint8_t*>(cloud.order().data()),size_t(count)*4};
    std::vector<uint32_t> slots(count);
    for (int mode=-1;mode<2;mode++) {
        if (mode<0) std::memcpy(slots.data(),source.data,source.size);
        else if (!draw_tiles::schedule(cloud.centres(),source,count,m,mode==1,
                        reinterpret_cast<uint8_t*>(slots.data()))) std::abort();
        Locality local;
        for (int i=0;i<count;++i) {
            local.moved+=std::memcmp(&slots[i],source.data+4*i,4)!=0;
            local.record(i,rects[slots[i]-OrderBase]);
        }
        std::cout<<name<<" order="<<(mode<0 ? "reference" : mode ? "spread" : "grouped")
                 <<" moved="<<local.moved<<" packet_tiles="<<local.packets<<std::endl;
    }
}
} // namespace coverage
