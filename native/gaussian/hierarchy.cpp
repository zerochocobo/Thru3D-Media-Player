#include "cloud.h"

namespace thru::gs {
namespace {
// Interleave spatial bits. Consecutive 3D Morton keys share object-space
// neighbourhoods. For camera grids keep the two sheets in the same leaf.
uint32_t spread3(uint32_t x) {
    x=(x|(x<<16))&0x030000ff;
    x=(x|(x<<8))&0x0300f00f;
    x=(x|(x<<4))&0x030c30c3;
    return (x|(x<<2))&0x09249249;
}
uint32_t spread2(uint32_t x) {
    x=(x|(x<<4))&0xf0f;
    x=(x|(x<<2))&0x3333;
    return (x|(x<<1))&0x5555;
}
uint32_t camera_key(uint32_t ordinal, int side) {
    const int x=ordinal%side, y=(ordinal/side)%side, layer=ordinal/(side*side);
    const uint32_t tile=spread2(x>>3)|(spread2(y>>3)<<1);
    // Bayer prefixes cover the whole 8x8 grid at every subdivision.
    // Offset the second sheet on alternating axes to avoid coincident lines.
    return (tile<<7) | camera_rank(x,y,layer);
}
int reverse7(int i) {
    i=((i&0x55)<<1)|((i>>1)&0x55);
    i=((i&0x33)<<2)|((i>>2)&0x33);
    return ((i&15)<<3)|(i>>5);
}

struct Key { uint32_t key; int index; };

// Give a coarse view a useful representative even when a Bayer anchor
// happens to be transparent. Exchange two ranks within one sheet and tile.
// The complete point set stays intact. A minimum gain in opacity pays for
// the displacement and the colour change, so edges keep their own samples.
void prefer_visible(std::vector<Key>& order, const std::vector<uint32_t>& ids,
                    const std::vector<Point>& points, const std::vector<Color>& colors, int side) {
    const int layer_stride=side*side;
    for (int first=0;first<int(order.size());) {
        int last=first+1;
        while (last<int(order.size()) && (order[last].key>>7)==(order[first].key>>7)) ++last;
        if ((order[last-1].key&127)>=16) {
            int slots[Block];
            std::fill_n(slots,Block,-1);
            for (int i=first;i<last;i++) {
                const int id=ids[order[i].index];
                const int slot=(id/layer_stride)*64+((id/side)&7)*8+((id%side)&7);
                if ((order[i].key&127)>=16) slots[slot]=i;
            }
            for (int i=first;i<last && (order[i].key&127)<8;i++) {
                const int anchor=order[i].index;
                const Color c=colors[anchor];
                if (c.a>=235) continue;
                const int id=ids[anchor];
                const int x=(id%side)&7, y=(id/side)&7, layer=(id/layer_stride)*64;
                const float z=points[anchor].p.z;
                int best=-1, value=c.a;
                for (int v=std::max(0,y-1);v<=std::min(7,y+1);v++) {
                    for (int u=std::max(0,x-1);u<=std::min(7,x+1);u++) {
                        const int slot=layer+v*8+u;
                        if (slots[slot]<0) continue;
                        const int peer=order[slots[slot]].index;
                        const Color other=colors[peer];
                        const int gain=other.a-(x!=u && y!=v ? 29 : 20);
                        if (gain<=value || std::abs(points[peer].p.z-z)>.035f*z) continue;
                        const int diff=std::abs(c.r-other.r)+std::abs(c.g-other.g)+std::abs(c.b-other.b);
                        const int score=gain-diff/2;
                        if (score>value) { best=slot; value=score; }
                    }
                }
                if (best>=0) {
                    std::swap(order[i].index,order[slots[best]].index);
                    slots[best]=-1;
                }
            }
        }
        first=last;
    }
}

void radix(std::vector<Key>& entries, int bits) {
    std::vector<Key> scratch(entries.size());
    for (int shift=0; shift<bits; shift+=11) {
        std::array<int,2048> bins{};
        for (auto k:entries) ++bins[(k.key>>shift)&2047];
        int sum=0;
        for (int& n:bins) { int count=n; n=sum; sum+=count; }
        for (auto k:entries) scratch[bins[(k.key>>shift)&2047]++]=k;
        entries.swap(scratch);
    }
}

// Point spacing grows with the square root of decimation on a wall
// and with its cube root in a volume. Estimate this once per Morton leaf.
// det(C)/(trace(C)/3)^3 is scale- and rotation-independent, approaching
// zero on a plane and one in an isotropic volume. Centre before accumulating
// so translated models and submillimetre scans keep their precision.
bool surface_layer(const std::vector<Point>& points, int start, int stop, Vec3 centre) {
    if (stop-start<8) return false;
    double xx=0,xy=0,xz=0,yy=0,yz=0,zz=0,x=0,y=0,z=0;
    for (int i=start;i<stop;i++) {
        const auto v=points[i].p-centre;
        x+=v.x; y+=v.y; z+=v.z;
        xx+=v.x*v.x; xy+=v.x*v.y; xz+=v.x*v.z;
        yy+=v.y*v.y; yz+=v.y*v.z; zz+=v.z*v.z;
    }
    const double s=1./(stop-start);
    xx-=s*x*x; xy-=s*x*y; xz-=s*x*z;
    yy-=s*y*y; yz-=s*y*z; zz-=s*z*z;
    const double trace=xx+yy+zz;
    const double det=xx*(yy*zz-yz*yz)+xy*(xz*yz-xy*zz)+xz*(xy*yz-xz*yy);
    return trace>1e-24 && 27*det < .50*trace*trace*trace;
}

Tile leaf(const std::vector<Point>& points, const std::vector<Color>& colors, int start, int stop,
          float camera_area) {
    Bounds b;
    float radius=0, energy=0, mean=0, second=0, z2=0, overlap=0;
    for (int i=start;i<stop;i++) {
        auto p=points[i];
        auto c=colors[i];
        b.add(p.p);
        radius=std::max(radius,p.radius);
        const float luma=(c.r+2*c.g+c.b)*(1.f/1020);
        mean+=luma;
        second+=luma*luma;
        energy+=c.a*(1.f/255);
        z2+=p.p.z*p.p.z;
        if (camera_area>0) {
            const float cell=std::max(1e-18f,camera_area*p.p.z*p.p.z);
            overlap+=std::min(32.f,p.radius*p.radius/cell);
        }
    }
    const int n=stop-start;
    const Vec3 span=b.hi-b.lo;
    const float area=camera_area>0 ? camera_area*z2 :
            std::max({span.x*span.y,span.y*span.z,span.x*span.z,radius*radius});
    const float contrast=std::sqrt(std::max(0.f,second/n-(mean/n)*(mean/n)));
    const float detail=(.85f+std::min(.8f,contrast*2))*(.75f+.5f*energy/n);
    const auto centre=(b.lo+b.hi)*.5f;
    const bool surface=camera_area==0 && surface_layer(points,start,stop,centre);
    // A tile of tiny hair strands needs more samples than a blurry
    // background made of large overlapping ellipsoids. Keep a base quota.
    const float priority=camera_area>0 ? detail/std::sqrt(1.f+.035f*overlap/n) : 1.f;
    bool smooth=false;
    if (camera_area>0 && n>=120) {
        // Chroma edges can have almost constant luminance. Check all
        // channels before allowing an area to use a coarser prefix.
        int sum[3]{},squared[3]{},anchors=0;
        for (int j=start;j<stop;j++) {
            auto c=colors[j];
            int rgb[3]={c.r,c.g,c.b};
            for (int k=0;k<3;k++) {
                sum[k]+=rgb[k];
                squared[k]+=rgb[k]*rgb[k];
            }
            if (j-start<n/2 && c.a>=128) ++anchors;
        }
        smooth=anchors>=n/4;
        for(int k=0;k<3;k++) smooth&=squared[k]*n-sum[k]*sum[k]<=12*12*n*n;
    }
    return {centre,span*.5f,radius,area,detail,start,n,surface,priority,smooth};
}

// A large ellipse can be redundant inside a dense patch but essential
// where the camera sees through a silhouette. Estimate local coverage in
// the source camera, not by file index (centres drift across grid lines).
void rank_grid(const std::vector<Point>& points, const std::vector<Color>& colors,
               const std::vector<Key>& order, const std::vector<Tile>& groups,
               float area, float sx, float sy, int side, std::vector<uint8_t>& ranks) {
    // Seven bits address the leaf. The high bit becomes the sign of
    // the order texel, so the shader needs no extra atlas or fetch.
    static_assert(Block==128);
    ranks.resize(points.size());
    const int cells=std::max(1,side/4), stride=cells*2;
    const float nx=cells/sx,ny=cells/sy;
    auto tile=[=](Vec3 p) {
        if (p.z<=0) return -1;
        const float x=cells+p.x*nx/p.z, y=cells+p.y*ny/p.z;
        return x>=0 && x<stride && y>=0 && y<stride ? int(x)+stride*int(y) : -1;
    };
    std::vector<float> density(stride*stride);
    for (int i=0;i<int(points.size());++i) {
        const auto& p=points[i];
        const int cell=tile(p.p);
        if (cell<0) continue;
        const float r2=p.radius*p.radius/std::max(area*p.p.z*p.p.z,1e-18f);
        density[cell]+=colors[i].a*(1.f/255)*std::min(4.f,r2);
    }
    for (auto& t:groups) {
        int slot[Block];
        std::fill_n(slot,Block,-1);
        float score[Block];
        for (int j=0;j<t.count;j++) {
            const int id=t.first+j;
            ranks[id]=uint8_t(j);
            slot[order[id].key&127]=j;
            const auto& p=points[id];
            const float r2=p.radius*p.radius/std::max(area*p.p.z*p.p.z,1e-18f);
            const int cell=tile(p.p);
            const bool dense=cell>=0 && density[cell]>24.f;
            if (dense) ranks[id]|=128;
            const float alpha=colors[id].a*(1.f/255);
            score[j]=(.33f+alpha)*std::min(dense ? 3.f : 6.f,std::sqrt(std::max(1.f,r2)));
        }
        // Ranks 32 apart differ only in the two low spatial bits.
        for (int k=0;k<32;k++) {
            for (int u=k;u<Block;u+=32) {
                if (slot[u]<0) continue;
                auto& a=ranks[t.first+slot[u]];
                for (int v=u+32;v<Block;v+=32) {
                    if (slot[v]<0) continue;
                    auto& b=ranks[t.first+slot[v]];
                    if (((a^b)&128)==0 && score[b&127] > 1.75f*score[a&127]) std::swap(a,b);
                }
            }
        }
    }
}

} // namespace

void Cloud::arrange() {
    std::vector<Key> order(size());
    if (side) {
        for (int i=0;i<size();i++) order[i]={camera_key(keys[i],side),i};
        radix(order,23);
        prefer_visible(order,keys,points,colors,side);
        std::vector<uint32_t>().swap(keys);
    } else {
        const Vec3 span=box.hi-box.lo;
        auto unit=[](float d){return 1023/std::max(1e-12f,d);};
        const Vec3 scale{unit(span.x),unit(span.y),unit(span.z)};
        for (int i=0;i<size();i++) {
            Vec3 p=points[i].p-box.lo;
            const auto key=spread3(uint32_t(p.x*scale.x)) | (spread3(uint32_t(p.y*scale.y))<<1) |
                           (spread3(uint32_t(p.z*scale.z))<<2);
            order[i]={key,i};
        }
        radix(order,30);
        // Each prefix samples both ends and the interior. Within each small
        // Morton interval prefer a useful, opaque representative at coarse LOD.
        for (int start=0;start<size();start+=Block) {
            const int n=std::min(Block,size()-start);
            std::array<Key,Block> temp;
            for (int j=0;j<n;j+=4) {
                int best=j;
                for (int k=j+1;k<std::min(n,j+4);k++)
                    if (colors[order[start+k].index].a>colors[order[start+best].index].a) best=k;
                std::swap(order[start+j],order[start+best]);
            }
            int dst=0;
            for (int i=0;i<Block;i++) if (reverse7(i)<n) temp[dst++]=order[start+reverse7(i)];
            std::copy_n(temp.begin(),n,order.begin()+start);
        }
    }

    // Permute one stream at a time to bound the temporary import allocation.
    auto reorder=[&](auto& data) {
        auto copy=data;
        for (int i=0;i<size();i++) data[i]=copy[order[i].index];
    };
    reorder(points);
    reorder(shapes);
    reorder(colors);
    for (int start=0;start<size();) {
        int end=std::min(start+Block,size());
        if (side) {
            end=start+1;
            while (end<size() && (order[start].key>>7)==(order[end].key>>7)) ++end;
        }
        groups.push_back(leaf(points,colors,start,end,angular_area * (float(source)/capacity)));
        start=end;
    }
    if (span_x>0 && grid_overlap()>=6.f)
        rank_grid(points,colors,order,groups,angular_area,span_x,span_y,side,focus_order);
    constexpr int Fanout=16;
    for (int start=0; start<int(groups.size()); start+=Fanout) {
        Bounds b;
        float radius=0;
        const int stop=std::min(int(groups.size()),start+Fanout);
        for (int i=start;i<stop;i++) {
            const auto& g=groups[i];
            b.add(g.centre-g.half);
            b.add(g.centre+g.half);
            radius=std::max(radius,g.radius);
        }
        parents.push_back({(b.lo+b.hi)*.5f,(b.hi-b.lo)*.5f,radius,0,0,start,stop-start});
    }
}

bool Cloud::seal() {
    if (!started || sealed || cursor!=source || points.empty()) return false;
    arrange();
    sealed=true;
    return true;
}
} // namespace thru::gs
