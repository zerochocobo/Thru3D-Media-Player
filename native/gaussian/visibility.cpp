#include "cloud.h"

namespace thru::gs {
namespace {
struct Frustum {
    const View& view;
    const Vec3 x,y,z;
    const float scale;
    explicit Frustum(const View& v):view(v),x(v.x.abs()),y(v.y.abs()),z(v.z.abs()),
        scale(3*std::max({v.x.length(),v.y.length(),v.z.length()})) {}
    Vec3 position(Vec3 p) const {
        return Vec3{view.x.dot(p),view.y.dot(p),view.z.dot(p)}+view.offset;
    }
    // -1 outside both eyes, 0 intersects, 1 fully inside. Keep a near guard
    // for late head movement. The real projection still clips the two eyes.
    int test(const Tile& t, Vec3 p) const {
        const float r=t.radius*scale;
        const float dz=z.dot(t.half)+r;
        if (p.z+dz < -view.eye) return -1;
        const float dx=x.dot(t.half)+r, dy=y.dot(t.half)+r;
        const float far_z=std::max(0.f,p.z+dz), near_z=p.z-dz;
        const float u=std::abs(p.x)-view.eye, v=std::abs(p.y)-view.eye;
        if (u>far_z*view.tan_x+dx || v>far_z*view.tan_y+dy) return -1;
        return near_z>0 && u+dx<=near_z*view.tan_x && v+dy<=near_z*view.tan_y ? 1 : 0;
    }
    bool contains(Point point) const {
        Vec3 p=position(point.p);
        const float r=point.radius*scale;
        const float d=std::max(0.f,p.z+r);
        return p.z+r>=-view.eye && std::abs(p.x)<=d*view.tan_x+r+view.eye &&
               std::abs(p.y)<=d*view.tan_y+r+view.eye;
    }
};

float encode(int id, uint32_t growth) {
    uint32_t word=OrderBase+(growth<<21)+id;
    float f;
    std::memcpy(&f,&word,sizeof(f));
    return f;
}

} // namespace

bool View::valid() const {
    return x.finite() && y.finite() && z.finite() && offset.finite() &&
        std::max({x.abs().max_axis(),y.abs().max_axis(),z.abs().max_axis(),offset.abs().max_axis()})<=1e8f &&
        tan_x>0 && tan_y>0 && tan_x<=100 && tan_y<=100 && eye>=0 && eye<100 &&
        focal>0 && focal<=1e6f && budget>=1 && budget<=MaxResident && quality>0 && quality<=100;
}

bool Cloud::select(const View& view) {
    if (!sealed || !view.valid()) return false;
    const Frustum frustum(view);
    active.clear();
    counters={};
    counters.groups=int(groups.size());
    const float focal=frustum.scale*view.focal/3;
    const float density=view.quality*view.quality;
    double total_weight=0;
    int paired=0;
    for (const auto& parent:parents) {
        const int region=frustum.test(parent,frustum.position(parent.centre));
        if (region<0) continue;
        for (int i=parent.first;i<parent.first+parent.count;i++) {
            const auto& t=groups[i];
            const Vec3 centre=frustum.position(t.centre);
            int clip=region==1 ? 1 : frustum.test(t,centre);
            if (clip<0) continue;
            Active a{i,0,0,t.count,{~uint64_t(0),~uint64_t(0)}};
            if (clip==0) {
                a.visible=0;
                for (int j=0;j<t.count;j++) {
                    if (frustum.contains(points[t.first+j])) ++a.visible;
                    else a.mask[j>>6]&=~(uint64_t(1)<<(j&63));
                }
                if (!a.visible) continue;
            }
            // Budget for projected detail, independent of source-file order.
            // Keep a small per-leaf minimum for thin silhouettes and sparse data.
            const float d=std::max(.01f,centre.z-frustum.z.dot(t.half)*.5f);
            const float proj=focal/d;
            const float area=std::min(t.area*proj*proj,1e10f);
            const float per_point=area/t.count;
            counters.pixels+=area;
            const float coverage=std::clamp(per_point*density*(side ? 1.5f : t.detail),1.f/32,1.f);
            a.max_count=view.full_detail ? a.visible :
                std::min(a.visible,std::max(2,int(std::ceil(a.visible*coverage))));
            const float nx=centre.x/(view.tan_x*d), ny=centre.y/(view.tan_y*d);
            const float centre_weight=.55f+.65f/(1+2*(nx*nx+ny*ny));
            a.weight=centre_weight*t.detail*std::clamp(std::sqrt(per_point),.25f,3.f);
            // A camera grid already accounts for foreshortening through its
            // ray spacing. Applying the full depth weight again starves flat
            // areas and silhouette edges at the same image resolution.
            if (side) {
                a.weight=.94f+.06f*a.weight;
                if (view.focus) {
                    // Same smooth angular preference for both eyes. Measure
                    // from the optical axis, independent of the guard band.
                    const float angle2=(centre.x*centre.x+centre.y*centre.y)/(d*d);
                    a.weight=t.priority*(.66f+1.5f/(1.f+16.f*angle2));
                }
                paired+=std::min(2,a.max_count);
            }
            counters.candidates+=a.visible;
            counters.visible+=a.max_count;
            total_weight+=double(a.weight)*a.max_count;
            active.push_back(a);
        }
    }

    const int target=std::min(view.budget,counters.visible);
    // Redistribute unused shares from saturated near tiles. Normalize once
    // more below so no camera pose can exceed the hard submission budget.
    double k=1;
    if (target<counters.visible) {
        k=target/total_weight;
        for (int step=0;step<4;step++) {
            double sum=0;
            for (const auto& a:active) sum+=std::min(1.,k*a.weight)*a.max_count;
            if (sum>=target-.25) break;
            k*=target/sum;
        }
        total_weight=0;
        for (auto& a:active) {
            a.weight=float(std::min(1.,k*a.weight)*a.max_count);
            total_weight+=a.weight;
        }
    }
    // The apportionment above gives an exact selection length. Reuse
    // the scratch buffers and fill contiguous prefixes without the per-point
    // mask or capacity branches. Only a leaf straddling a frustum plane
    // needs to walk the mask.
    if (int(depths.capacity())<target) {
        const int n=std::min(size(),(target+65535)&~65535);
        depths.reserve(n);
        ids.reserve(n);
    }
    depths.resize(target);
    ids.resize(target);
    int written=0;
    double prefix=0;
    int remaining=counters.visible;
    const double fraction=total_weight>0 ? target/total_weight : 0;
    const float imported=float(source)/capacity;
    // With less than one sample per visible camera tile, even a full
    // tile prefix of length one also represents some unselected tiles.
    // Bound the footprint at 7x for very small decorations. The 21-bit
    // index and the enlarged growth code still fit in a normal RF texel.
    constexpr uint32_t MaxGridGrowth=6*64;
    static_assert(OrderBase+(MaxGridGrowth+1)*MaxResident<=0x7f800000u);
    const float tiles_per_sample=side && target ? std::max(1.f,float(active.size())/target) : 1.f;
    // Rounding the weighted prefix can otherwise give a second sample
    // to one tile while skipping its neighbour. Reserve a prefix for
    // each visible camera tile, including both sheets when they fit.
    const int per_tile=!side ? 0 : target>=paired ? 2 : target>=int(active.size()) ? 1 : 0;
    int reserved=per_tile==2 ? paired : per_tile*int(active.size());
    // Camera grids often ask thousands of leaves for the same quota.
    // Cache by both counts so an edge leaf cannot borrow the wrong extent.
    static_assert(Block<=255);
    uint8_t cached_count[2][Block+1]{};
    uint16_t cached_growth[2][Block+1];
    for (const auto& a:active) {
        const Tile& t=groups[a.tile];
        int take=a.max_count;
        if (target<counters.visible) {
            remaining-=a.max_count;
            prefix+=fraction*a.weight;
            const int need=target-written;
            const int minimum=std::min(per_tile,take);
            reserved-=minimum;
            take=std::clamp(int(prefix+.5)-written,std::max(minimum,need-remaining),std::min(take,need-reserved));
        }
        if (take<=0) continue;
        if (cached_count[t.surface][take]!=a.visible) {
            float ratio=(float(a.visible)/take)*imported;
            if (side) {
                if (take==1) ratio*=tiles_per_sample;
                ratio+=.18f*(ratio-1);
            }
            const float width=ratio<=1 ? 1.f : t.surface ? std::sqrt(ratio) : std::cbrt(ratio);
            cached_growth[t.surface][take]=uint16_t(std::min(side ? float(MaxGridGrowth) : 255.f,(width-1)*64+.5f));
            cached_count[t.surface][take]=uint8_t(a.visible);
        }
        const uint32_t growth=cached_growth[t.surface][take];
        const uint8_t* rank=view.focus && !focus_order.empty() ? focus_order.data()+t.first : nullptr;
        if (a.visible==t.count) {
            for (int i=0;i<take;i++) {
                const int sample=rank ? rank[i] : i;
                const int id=t.first+(sample&127);
                depths[written+i]=points[id].p.dot(view.z);
                ids[written+i]=(sample&128) ? -encode(id,growth) : encode(id,growth);
            }
            written+=take;
        } else {
            for (int j=0;j<t.count && take>0;j++) {
                const int sample=rank ? rank[j] : j;
                const int local=sample&127;
                if ((a.mask[local>>6] & (uint64_t(1)<<(local&63)))==0) continue;
                const int id=t.first+local;
                depths[written]=points[id].p.dot(view.z);
                ids[written++]=(sample&128) ? -encode(id,growth) : encode(id,growth);
                --take;
            }
        }
    }
    sort();
    return true;
}

void Cloud::sort() {
    const int n=int(depths.size());
    counters.selected=n;
    const int stride=n>65536 ? 65536 : OrderRow;
    sorted.resize(std::max(OrderRow,(n+stride-1)&~(stride-1)));
    if (!n) return;
    float lo=depths[0],hi=lo;
    for (float d:depths) { lo=std::min(lo,d); hi=std::max(hi,d); }
    if (!(hi-lo>1e-25f)) {
        std::copy(ids.begin(),ids.end(),sorted.begin());
        return;
    }
    const int count=n<8192 ? 8192 : Buckets;
    const float scale=(count-1)/(hi-lo);
    bins.assign(count,0);
    auto key=[=](float d){return std::min(int((d-lo)*scale),count-1);};
    for (float d:depths) ++bins[key(d)];
    int start=0;
    for (int i=count-1;i>=0;--i) {
        const int items=bins[i];
        bins[i]=start;
        start+=items;
    }
    for (int i=0;i<n;i++) sorted[bins[key(depths[i])]++]=ids[i];
}
} // namespace thru::gs
