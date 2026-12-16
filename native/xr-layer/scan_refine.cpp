#include "scan_refine.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <array>
#include <vector>

namespace scan_refine {
namespace {

// CPU-only optimization in the scan worker. No XR, storage or GPU context.
// Re-rasterize front-to-back for the adjoint instead of recording a potentially
// unbounded list of fragments. Scratch memory depends on points and pixels.
struct V {
    float x, y, z;
    V operator+(V b) const { return {x+b.x, y+b.y, z+b.z}; }
    V operator-(V b) const { return {x-b.x, y-b.y, z-b.z}; }
    V operator*(float k) const { return {x*k, y*k, z*k}; }
    V& operator+=(V b) { return *this = *this + b; }
    float dot(V b) const { return x*b.x+y*b.y+z*b.z; }
    V cross(V b) const { return {y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x}; }
    V normalized() const { return *this*(1.f/std::sqrt(std::max(1.e-16f,dot(*this)))); }
    V clip(float maxLength) const {
        const float d = dot(*this);
        return d > maxLength*maxLength ? *this * (maxLength/std::sqrt(d)) : *this;
    }
};

V xyz(const float* a) { return {a[0],a[1],a[2]}; }
void put(float* a, V p) { a[0]=p.x; a[1]=p.y; a[2]=p.z; }
float unit(float x) { return std::clamp(x,0.f,1.f); }

struct Camera {
    int w, h;
    int pitch;
    float fx, fy, cx, cy, exposure;
    V gain{1,1,1};
    V x, y, z, t;
    const uint8_t* rgb;
    std::vector<float> depth;
};

bool read(const uint8_t* bytes, size_t size, std::vector<Camera>& views) {
    if (!bytes || size<8 || size>max_packet) return false;
    uint32_t header[2];
    std::memcpy(header,bytes,8);
    const bool extended=header[0]==0x32565354;
    if ((!extended && header[0]!=0x31565354) || header[1]<2 || header[1]>(extended?32u:18u)) return false;
    size_t at=8;
    for (uint32_t v=0; v<header[1]; ++v) {
        uint32_t grid[2];
        float a[17];
        if (size-at<sizeof(grid)+sizeof(a)+(extended?4:0)) return false;
        std::memcpy(grid,bytes+at,sizeof(grid));
        at+=sizeof(grid);
        uint32_t pitch=4;
        if (extended) {
            std::memcpy(&pitch,bytes+at,4);
            at+=4;
            if (pitch!=4 && pitch!=8) return false;
        }
        if (!grid[0] || !grid[1] || grid[0]>128 || grid[1]>128) return false;
        std::memcpy(a,bytes+at,sizeof(a));
        at+=sizeof(a);
        for (float k : a) if (!std::isfinite(k) || std::abs(k)>4096) return false;
        if (a[0]<=0 || a[1]>=0 || std::abs(a[4])>.1f) return false;
        const size_t n=grid[0]*grid[1];
        const size_t length=n*(4+3*pitch*pitch);
        if (size-at<length) return false;
        Camera cam{};
        cam.pitch=int(pitch);
        cam.w=4*int(grid[0]); cam.h=4*int(grid[1]);
        cam.fx=4*a[0]; cam.fy=4*a[1];
        cam.cx=4*a[2]+1.5f; cam.cy=4*a[3]+1.5f;
        cam.exposure=a[4];
        cam.x=xyz(a+5); cam.y=xyz(a+9); cam.z=xyz(a+13);
        cam.t={a[8],a[12],a[16]};
        cam.depth.resize(n);
        std::memcpy(cam.depth.data(),bytes+at,n*4);
        for (float d : cam.depth) if (!std::isfinite(d) || std::abs(d)>2.1f) return false;
        cam.rgb=bytes+at+n*4;
        at+=length;
        views.push_back(std::move(cam));
    }
    return at==size;
}

struct Pixel {
    V rgb{}, error{}, target{};
    float depth=0, transmit=1;
};

struct Footprint {
    size_t index;
    float u, v, depth, a, b, c;
    int left, right, top, bottom;
    V du, dv;
};

V covariance(const float* s, V v) {
    return {s[4]*v.x+s[5]*v.y+s[6]*v.z,
            s[5]*v.x+s[7]*v.y+s[8]*v.z,
            s[6]*v.x+s[8]*v.y+s[9]*v.z};
}

void project(const Camera& cam, const float* core, size_t n, std::vector<Footprint>& order, int phase) {
    order.clear();
    for (size_t i=0; i<n; ++i) {
        const float* s=core+16*i;
        const V p=xyz(s);
        const float d=-(cam.z.dot(p)+cam.t.z);
        if (d<.2f || d>2.2f) continue;
        const float x=cam.fx*(cam.x.dot(p)+cam.t.x)/d;
        const float y=cam.fy*(cam.y.dot(p)+cam.t.y)/d;
        const float u=x+cam.cx+(phase<0?0.f:.25f-.5f*(phase&1));
        const float v=y+cam.cy+(phase<0?0.f:.25f-.5f*(phase>>1));
        if (u< -16 || v< -16 || u>cam.w+16 || v>cam.h+16) continue;
        const V du=(cam.x*cam.fx+cam.z*x)*(1.f/d);
        const V dv=(cam.y*cam.fy+cam.z*y)*(1.f/d);
        const V m=covariance(s,du);
        const float filter=phase<0?.30f:.075f;
        const float a=du.dot(m)+filter, b=dv.dot(m), c=dv.dot(covariance(s,dv))+filter;
        const float det=a*c-b*b;
        if (!(det>.0001f && a>0 && c>0)) continue;
        const float rx=std::min(16.f,2.9f*std::sqrt(a));
        const float ry=std::min(16.f,2.9f*std::sqrt(c));
        order.push_back({i,u,v,d,c/det,-b/det,a/det,
            std::max(0,int(std::ceil(u-rx))),std::min(cam.w-1,int(u+rx)),
            std::max(0,int(std::ceil(v-ry))),std::min(cam.h-1,int(v+ry)),du,dv});
    }
    std::sort(order.begin(),order.end(),[](const Footprint& a, const Footprint& b) {
        return a.depth<b.depth;
    });
}

struct Gradient {
    V colour{}, position{};
    float opacity=0, scale=0, mass=0, detail=0;
    unsigned views=0;
};

template<bool backward>
void draw(const Camera& cam, const float* core, const std::vector<Footprint>& order,
          std::vector<Pixel>& image, std::vector<Gradient>& gradients, int phase) {
    for (const auto& f : order) {
        const float* s=core+16*f.index;
        const V colour=xyz(s+12);
        auto& grad=gradients[f.index];
        const float opacity=std::min(.99f,s[10]);
        float dx=0, dy=0, mass=0, mx=0, my=0;
        for (int y=f.top; y<=f.bottom; ++y) {
            const float v=y-f.v;
            for (int x=f.left; x<=f.right; ++x) {
                Pixel& p=image[y*cam.w+x];
                if (p.depth==0 || p.transmit<.008f) continue;
                // A far side hidden in this view must not learn the front's texture.
                if (f.depth>std::abs(p.depth)+.055f) continue;
                const float u=x-f.u;
                const float gu=u*f.a+v*f.b, gv=u*f.b+v*f.c;
                const float q=u*gu+v*gv;
                if (q>8.41f) continue;
                const float alpha=opacity*std::exp(-.5f*q);
                if (alpha<.00392f) continue;
                const float w=p.transmit*alpha;
                if constexpr (!backward) {
                    p.rgb+=colour*w;
                } else {
                    // rgb is the unconsumed, composited suffix including
                    // background. dC/dalpha = T * (colour - behind).
                    p.rgb=p.rgb-colour*w;
                    const float da=p.error.dot(colour*w-p.rgb*(alpha/(1-alpha)));
                    grad.colour+=p.error*w;
                    grad.opacity+=da;
                    // The 0.30 pixel low-pass term is fixed when scaling.
                    grad.scale+=da*(q-(phase<0?.30f:.075f)*(gu*gu+gv*gv));
                    dx+=da*gu;
                    dy+=da*gv;
                    mass+=w;
                    const float residual=w*p.error.dot({.299f,.587f,.114f});
                    mx+=residual*u;
                    my+=residual*v;
                }
                p.transmit*=1-alpha;
            }
        }
        if constexpr (backward) {
            grad.position+=f.du*dx+f.dv*dy;
            grad.mass+=mass;
            // A spatially varying residual is evidence of unresolved texture.
            // Require an actual footprint in multiple views, not just high error.
            if (mass>.50f) {
                grad.detail+=std::sqrt(mx*mx+my*my)/(mass+.25f);
                ++grad.views;
            }
        }
    }
}

// Stereo on repetitive patterns occasionally produces a whole patch at
// the wrong disparity. Suppress it only when several distinct cameras see
// open space there. Missing depth, intervening surfaces and silhouette edges
// cannot cast an empty-space vote. Interpolated support is weaker.
bool contradicted(const std::vector<Camera>& cameras, V p) {
    int support=0, free=0, direct=0;
    for (const auto& c : cameras) {
        const float z=-(c.z.dot(p)+c.t.z);
        if (z<.2f || z>2.1f) continue;
        const int x=int(std::floor((c.fx*(c.x.dot(p)+c.t.x)/z+c.cx+.5f)*.25f));
        const int y=int(std::floor((c.fy*(c.y.dot(p)+c.t.y)/z+c.cy+.5f)*.25f));
        const int stride=c.w/4;
        if (x<1 || x+1>=stride || y<1 || y+1>=c.h/4) continue;
        const float tolerance=std::clamp(z*z*.045f,.012f,.042f);
        int nearCount=0, farCount=0, measured=0, front=0;
        for (int row=y-1; row<=y+1; ++row) {
            for (int col=x-1; col<=x+1; ++col) {
                const float d=c.depth[row*stride+col];
                if (!d) continue;
                const float error=std::abs(d)-z;
                if (std::abs(error)<tolerance) ++nearCount;
                if (error< -tolerance) ++front;
                if (error>2*tolerance) {
                    ++farCount;
                    if (d>0) ++measured;
                }
            }
        }
        if (nearCount>=2) ++support;
        if (!nearCount && !front && farCount>=3) {
            ++free;
            if (measured) ++direct;
        }
    }
    return free>=2 && direct>=1 && free>support && (direct>=2 || free>=3);
}

struct Anchor {
    V centre, colour;
    float sigma, alpha, stretch;
};

void step(float* s, const Gradient& g, Anchor& initial, float rate) {
    if (g.mass<.10f || initial.alpha<=.01f) return;
    const float inv=rate/(g.mass+.5f);
    // Gradients use target - prediction. Constrain displacement relative
    // to the original measurement, even after repeated gradient updates.
    const V rgb=xyz(s+12)+(g.colour*inv).clip(.095f);
    const V bounded=initial.colour+(rgb-initial.colour).clip(.36f);
    put(s+12,{unit(bounded.x),unit(bounded.y),unit(bounded.z)});
    const float sigma=initial.sigma;
    const V shift=xyz(s)-initial.centre+(g.position*(inv*13.f*sigma*sigma)).clip(.28f*sigma);
    put(s,initial.centre+shift.clip(2.f*sigma));
    s[10]=std::clamp(s[10]+std::clamp(.9f*inv*g.opacity,-.13f,.07f),
                     std::max(.025f,initial.alpha-.60f),std::min(1.f,initial.alpha+.24f));
    const float stretch=std::clamp(initial.stretch+std::clamp(.46f*inv*g.scale,-.063f,.063f),-.42f,.23f);
    const float factor=std::exp(2*(stretch-initial.stretch));
    for (int j=4; j<=9; ++j) s[j]*=factor;
    s[15]*=factor;
    initial.stretch=stretch;
}

// Evaluate a four-pixel-per-cell grid. For the 8x8 observations the first
// passes use area samples, then four successive subpixel phases visit every
// native texel without allocating a 1024-square floating point framebuffer.
V sample(const Camera& c, int x, int y, int phase) {
    const uint8_t* b;
    V colour;
    if (c.pitch==4) {
        b=c.rgb+3*(y*c.w+x);
        colour={float(b[0]),float(b[1]),float(b[2])};
    } else {
        const int stride=6*c.w;
        b=c.rgb+2*y*stride+x*6;
        if (phase<0) {
            colour={.25f*(b[0]+b[3]+b[stride]+b[stride+3]),
                    .25f*(b[1]+b[4]+b[stride+1]+b[stride+4]),
                    .25f*(b[2]+b[5]+b[stride+2]+b[stride+5])};
        } else {
            b+=(phase>>1)*stride+3*(phase&1);
            colour={float(b[0]),float(b[1]),float(b[2])};
        }
    }
    return {unit(colour.x*c.gain.x/255+c.exposure),unit(colour.y*c.gain.y/255+c.exposure),
            unit(colour.z*c.gain.z/255+c.exposure)};
}

constexpr V luma{.299f,.587f,.114f};

// Only reliable interior stereo pixels participate. Keep physical poses fixed.
void calibrate(Camera& cam, const std::vector<Pixel>& image) {
    V sum{}, target{};
    int count=0;
    const int w=cam.w;
    for (int y=2;y<cam.h-2;y+=2) for (int x=2;x<w-2;x+=2) {
        const Pixel* p=&image[y*w+x];
        if (p->depth<=0 || p->transmit>.035f) continue;
        V e=p->target-p->rgb;
        if (e.dot(e)>.10f || p[-1].depth<=0 || p[1].depth<=0 ||
            p[-w].depth<=0 || p[w].depth<=0) continue;
        sum+=p->rgb;
        target+=p->target;
        ++count;
    }
    if (count<64) return;
    auto gain=[count](float current,float a,float b) {
        return std::clamp(current*(1+.32f*(a-b)/(b+.08f*count)),.87f,1.15f);
    };
    cam.gain={gain(cam.gain.x,sum.x,target.x),gain(cam.gain.y,sum.y,target.y),
              gain(cam.gain.z,sum.z,target.z)};
}

// Same local luminance SSIM as the desktop experiment. Stride five with
// rotating offsets amortizes overlapping windows across optimization passes.
void structure(std::vector<Pixel>& image,int w,int h,int pass) {
    const int left=pass%5, top=(pass/5+pass*2)%5;
    for (int y=top;y+5<=h;y+=5) for (int x=left;x+5<=w;x+=5) {
        float a=0,b=0,aa=0,bb=0,ab=0;
        bool valid=true;
        for (int j=0;j<5 && valid;++j) for (int i=0;i<5;++i) {
            const Pixel& p=image[(y+j)*w+x+i];
            if (p.depth==0 || p.transmit>.10f) { valid=false; break; }
            const float u=luma.dot(p.rgb), v=luma.dot(p.target);
            a+=u; b+=v; aa+=u*u; bb+=v*v; ab+=u*v;
        }
        if (!valid) continue;
        a*=.04f; b*=.04f;
        const float d=a*a+b*b+.0001f;
        const float e=std::max(.0009f,(aa+bb)*.04f-a*a-b*b+.0009f);
        const float light=(2*a*b+.0001f)/d;
        const float contrast=(2*(ab*.04f-a*b)+.0009f)/e;
        const float dl=contrast*(b-light*a)/d;
        for (int j=0;j<5;++j) for (int i=0;i<5;++i) {
            Pixel& p=image[(y+j)*w+x+i];
            const float gradient=dl+light*((luma.dot(p.target)-b)-contrast*(luma.dot(p.rgb)-a))/e;
            // Relative to the RGB residual step. Do not amplify sensor noise
            // or force interpolated samples to override direct observations.
            p.error+=luma*(std::clamp(.005f*gradient,-.10f,.10f)*(p.depth>0?1.f:.45f));
        }
    }
}

void accumulate(Camera& cam, float* core, size_t n, std::vector<Pixel>& image,
                std::vector<Footprint>& order,std::vector<Gradient>& gradients,int pass,bool polish) {
    const int phase=cam.pitch==8 && pass>=4 ? (pass-4)%4 : -1;
    image.assign(cam.w*cam.h,Pixel{});
    for (int y=0; y<cam.h; ++y) for (int x=0; x<cam.w; ++x) {
        auto& p=image[y*cam.w+x];
        p.depth=cam.depth[(y/4)*(cam.w/4)+x/4];
        if (p.depth!=0) p.target=sample(cam,x,y,phase);
    }
    project(cam,core,n,order,phase);
    draw<false>(cam,core,order,image,gradients,phase);
    for (auto& p : image) {
        if (p.depth==0) continue;
        if (polish) {
            // The last passes solve colour only. Do not bake background into
            // the object or infer specular texture behind an occluder.
            p.error=(p.target*(1-p.transmit)-p.rgb).clip(.26f);
            if (p.transmit>.07f) p.error={};
        } else {
            p.rgb+=V{.07f,.08f,.10f}*p.transmit;
            const float trust=(p.depth>0?1.f:.45f)*unit(2*(1-p.transmit));
            p.error=(p.target-p.rgb).clip(.28f)*trust;
        }
    }
    if (pass>=1 && pass<12) calibrate(cam,image);
    if (pass>=3 && !polish) structure(image,cam.w,cam.h,pass);
    for (auto& p:image) p.transmit=1;
    draw<true>(cam,core,order,image,gradients,phase);
}

// Split only supported surface discs. Four smaller discs retain the
// two equal tangent radii required by photo_portrait_splat.gd on export.
// Each child stays tied to a measured plane, not a second depth layer.
void densify(std::vector<float>& data,std::vector<Anchor>& anchors,
             const std::vector<Gradient>& gradients) {
    const size_t n=anchors.size();
    const size_t budget=std::min((max_points-n)/3,n/6);
    if (!budget) return;
    struct Choice { size_t i; float score; };
    std::vector<Choice> candidates;
    for (size_t i=0;i<n;++i) {
        const auto& g=gradients[i];
        const float* s=data.data()+16*i;
        if (s[10]<.45f || s[15]>=-1.e-6f || g.views<2 || g.mass<3.f) continue;
        const float score=g.detail/g.views;
        if (score>.040f) candidates.push_back({i,score});
    }
    const size_t take=std::min(budget,candidates.size());
    std::partial_sort(candidates.begin(),candidates.begin()+take,candidates.end(),
        [](const Choice& a,const Choice& b) {
            return a.score!=b.score ? a.score>b.score : a.i<b.i;
        });
    data.reserve((n+3*take)*16);
    anchors.reserve(n+3*take);
    for (size_t k=0;k<take;++k) {
        const size_t i=candidates[k].i;
        std::array<float,16> parent;
        std::copy_n(data.data()+16*i,16,parent.begin());
        auto* s=parent.data();
        const float t=-s[15], radius=std::sqrt(t);
        const V diagonal{t-s[4],t-s[7],t-s[9]};
        const V column=diagonal.x>=diagonal.y && diagonal.x>=diagonal.z
            ? V{diagonal.x,-s[5],-s[6]} : (diagonal.y>=diagonal.z
                ? V{-s[5],diagonal.y,-s[8]} : V{-s[6],-s[8],diagonal.z});
        if (column.dot(column)<1.e-16f) continue;
        const V normal=column.normalized();
        const V u=normal.cross(std::abs(normal.y)<.8f?V{0,1,0}:V{1,0,0}).normalized();
        const V v=normal.cross(u);
        const V centre=xyz(s);
        constexpr float shrink=.74f;
        for (int j=4;j<=9;++j) s[j]*=shrink*shrink;
        s[15]*=shrink*shrink;
        s[10]=1-std::pow(1-std::min(.995f,s[10]),.53f);
        for (int quadrant=0;quadrant<4;++quadrant) {
            const V p=centre+(u*(quadrant&1?1.f:-1.f)+v*(quadrant&2?1.f:-1.f))*(radius*.56f);
            put(s,p);
            const Anchor seed{p,xyz(s+12),std::min(.012f,radius*shrink),s[10],0};
            if (!quadrant) {
                std::copy_n(s,16,data.data()+i*16);
                anchors[i]=seed;
            } else {
                data.insert(data.end(),parent.begin(),parent.end());
                anchors.push_back(seed);
            }
        }
    }
}

} // namespace

bool fit(float* core, size_t count, const uint8_t* views, size_t size, std::atomic<int>* progress,
         std::vector<float>* children) {
    if (!core || !count || count>max_points) return false;
    std::vector<Camera> cameras;
    if (!read(views,size,cameras)) return false;
    std::vector<float> data(core,core+16*count);
    std::vector<Anchor> anchors(count);
    std::vector<Gradient> gradients;
    std::vector<Footprint> order;
    order.reserve(count);
    std::vector<Pixel> image;
    for (size_t i=0; i<count; ++i) {
        if (progress && !(i%256) && progress->load()<0) return false;
        float* s=data.data()+16*i;
        for (int k=0; k<16; ++k) if (!std::isfinite(s[k]) || std::abs(s[k])>1000) return false;
        if (s[10]<=0 || s[10]>1 || s[4]<=0 || s[7]<=0 || s[9]<=0) return false;
        if (contradicted(cameras,xyz(s))) s[10]=.008f;
        anchors[i]={xyz(s),xyz(s+12),std::min(.012f,std::sqrt(std::max(s[4],std::max(s[7],s[9])))),s[10],0};
    }
    // Warm start on the stereo surface, fit texture and geometry together,
    // then freeze geometry for uniform-weight visibility-aware colour fitting.
    constexpr int passes=24;
    int completed=0;
    for (int pass=0; pass<passes; ++pass) {
        const bool polish=pass>=passes-4;
        gradients.assign(anchors.size(),Gradient{});
        for (auto& cam : cameras) {
            if (progress) {
                int current=progress->load();
                const int percent=1+98*completed/(passes*int(cameras.size()));
                if (current<0 || !progress->compare_exchange_strong(current,percent)) return false;
            }
            accumulate(cam,data.data(),anchors.size(),image,order,gradients,pass,polish);
            ++completed;
        }
        for (size_t i=0;i<anchors.size();++i) {
            auto* s=data.data()+16*i;
            if (!polish) {
                step(s,gradients[i],anchors[i],pass<13?.90f:.52f);
            } else if (gradients[i].mass>.10f && s[10]>.01f) {
                const V colour=xyz(s+12)+(gradients[i].colour*(.88f/(gradients[i].mass+.3f))).clip(.065f);
                put(s+12,{unit(colour.x),unit(colour.y),unit(colour.z)});
            }
        }
        if (children && (pass==5 || pass==11)) densify(data,anchors,gradients);
    }
    if (progress && progress->load()<0) return false;
    if (children) children->assign(data.begin()+count*16,data.end());
    std::copy_n(data.data(),count*16,core);
    return true;
}
} // namespace scan_refine
