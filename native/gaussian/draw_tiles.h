// Experimental ordering for full-detail quads. Keep a *single* entry per
// splat. Only disjoint screen regions can pass one another in the stream.
#pragma once
#include "cloud.h"
#include <memory>

namespace thru::gs::draw_tiles {
constexpr int Side=24, Packet=4096;
struct Rect {
    int x0,y0,x1,y1;
    template<class Fn> void each(Fn visit) const {
        for (int y=y0;y<=y1;y++) for (int x=x0;x<=x1;x++) visit(y*Side+x);
    }
};

// Grid coordinates are camera-space slopes, not pixels. The off-axis
// projection offset is shared by every point of an eye and cancels.
// Keep all off-screen intervals in border cells (no frustum rejection).
inline Rect footprint(const Point& p,const float* m,float scale) {
    constexpr Rect all{0,0,Side-1,Side-1};
    const Vec3 a=p.p.abs();
    const float norm1=a.x+a.y+a.z;
    if (!(norm1<10000 && p.radius>=0)) return all;
    const auto centre=[&](int k) {
        return p.p.x*m[k]+p.p.y*m[k+1]+p.p.z*m[k+2]+m[9+k/3];
    };
    // The vertex shader permits a per-column change of at most 0.02
    // times scale, plus binocular / translation offsets. Pad for the
    // high+residual half centre and FP32 matrix arithmetic as well.
    const float error=.021f*scale*norm1+.00002f*scale+.0001f;
    const float z=centre(6), near_z=z-error-.021f;
    if (!(near_z>.001f)) return all;
    const float far_z=z+error+.021f;
    // Frobenius norm of the 3-D factor bounds any row projection. Include
    // half rounding, up to sqrt(3)*.02 linear drift and the 0.3 pixel filter.
    const float r=scale*(1.05f*p.radius+.000001f)/near_z;
    auto interval=[&](int axis,float translation,float support) {
        const float v=centre(axis);
        const float l=v-error-translation, h=v+error+translation;
        const float lo=l/(l<0 ? near_z:far_z), hi=h/(h<0 ? near_z:far_z);
        const float slope=std::max(-lo,hi);
        // Include the whole 3-sigma parallelogram, not an inscribed
        // ellipse. |skew|+ry <= sqrt(2)*sigma_y. Two extra pixels
        // protect sample positions and subpixel vertex snapping.
        const float width=support*(r*std::sqrt(1+slope*slope)+.55f/256.f)+2.f/256.f;
        const auto cell=[](float x) {
            return int(std::clamp(x*8+Side*.5f,0.f,float(Side-1)));
        };
        return std::array<int,2>{cell(lo-width),cell(hi+width)};
    };
    const auto x=interval(0,.056f,3.01f),y=interval(3,.021f,4.26f);
    return {x[0],y[0],x[1],y[1]};
}

// A stable counting sort by ticket. "group" moves independent regions
// together. "spread" separates successive writes to the same region.
// Both make tickets nondecreasing on every cell touched by a splat.
struct Scheduler {
    std::array<int,Side*Side> last;
    std::array<int,Packet+1> starts;
    std::array<uint16_t,Packet> ticket,permutation;
    std::array<Rect,Packet> bounds;

    bool arrange(int n,bool spread) {
        if (n<=0 || n>Packet) return false;
        last.fill(0);
        std::fill_n(starts.begin(),n+1,0);
        int groups=0;
        for (int i=0;i<n;i++) {
            int t=0;
            bounds[i].each([&](int k){t=std::max(t,last[k]);});
            if (spread) ++t;
            // Bound the run: an early wide footprint can otherwise
            // connect every cell of a small model into one packet.
            else if (!t || starts[t]>=16) t=++groups;
            bounds[i].each([&](int k){last[k]=t;});
            ticket[i]=uint16_t(t);
            starts[t]++;
        }
        int offset=0;
        for (int i=1;i<=n;i++) {
            const int count=starts[i];
            starts[i]=offset;
            offset+=count;
        }
        for (int i=0;i<n;i++) permutation[starts[ticket[i]]++]=uint16_t(i);
        // Independent check of the actual permutation before upload.
        // Every rectangle has at least one cell, so duplicate indices
        // also fail strict monotonicity. Packet boundaries never move.
        last.fill(-1);
        for (int j=0;j<n;j++) {
            const int i=permutation[j];
            bool ok=true;
            bounds[i].each([&](int k){ok&=last[k]<i; last[k]=i;});
            if (!ok) return false;
        }
        return true;
    }
};

inline bool schedule(const std::vector<Point>& points,Bytes source,int count,const float* m,
                     bool spread,uint8_t* dest) {
    if (count<1 || size_t(count)>points.size() || source.size<size_t(count)*4) return false;
    for (int j=0;j<12;j++) if (!std::isfinite(m[j]) || std::abs(m[j])>10000) return false;
    const Vec3 x{m[0],m[1],m[2]},y{m[3],m[4],m[5]},z{m[6],m[7],m[8]};
    const float scale=x.length(),s=scale*scale;
    if (!(scale>.0001f && scale<1000) || std::abs(y.dot(y)-s)>.001f*s || std::abs(z.dot(z)-s)>.001f*s ||
        std::abs(x.dot(y))>.001f*s || std::abs(x.dot(z))>.001f*s || std::abs(y.dot(z))>.001f*s) return false;
    auto workspace=std::make_unique<Scheduler>();
    auto& job=*workspace;
    for (int start=0;start<count;start+=Packet) {
        const int n=std::min(Packet,count-start);
        for (int j=0;j<n;j++) {
            uint32_t bits;
            std::memcpy(&bits,source.data+4*(start+j),4);
            const auto id=bits-OrderBase;
            if (id>=points.size()) return false; // no growth, focus flag or LOD
            job.bounds[j]=footprint(points[id],m,scale);
        }
        if (!job.arrange(n,spread)) return false;
        for (int j=0;j<n;j++)
            std::memcpy(dest+4*(start+j),source.data+4*(start+job.permutation[j]),4);
    }
    return true;
}
} // namespace thru::gs::draw_tiles
