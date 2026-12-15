#include "scan_refine.h"

#include <algorithm>
#include <cmath>
#include <cstring>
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
    float fx, fy, cx, cy, exposure;
    V x, y, z, t;
    const uint8_t* rgb;
    std::vector<float> depth;
};

bool read(const uint8_t* bytes, size_t size, std::vector<Camera>& views) {
    if (!bytes || size<8 || size>20u*1024*1024) return false;
    uint32_t header[2];
    std::memcpy(header,bytes,8);
    if (header[0]!=0x31565354 || header[1]<2 || header[1]>18) return false;
    size_t at=8;
    for (uint32_t v=0; v<header[1]; ++v) {
        uint32_t grid[2];
        float a[17];
        if (size-at<sizeof(grid)+sizeof(a)) return false;
        std::memcpy(grid,bytes+at,sizeof(grid));
        at+=sizeof(grid);
        if (!grid[0] || !grid[1] || grid[0]>128 || grid[1]>128) return false;
        std::memcpy(a,bytes+at,sizeof(a));
        at+=sizeof(a);
        for (float k : a) if (!std::isfinite(k) || std::abs(k)>4096) return false;
        if (a[0]<=0 || a[1]>=0 || std::abs(a[4])>.1f) return false;
        const size_t n=grid[0]*grid[1];
        if (size-at<n*52) return false;
        Camera cam{};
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
        at+=n*52;
        views.push_back(std::move(cam));
    }
    return at==size;
}

struct Pixel {
    V rgb{}, error{};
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

void project(const Camera& cam, const float* core, size_t n, std::vector<Footprint>& order) {
    order.clear();
    for (size_t i=0; i<n; ++i) {
        const float* s=core+16*i;
        const V p=xyz(s);
        const float d=-(cam.z.dot(p)+cam.t.z);
        if (d<.2f || d>2.2f) continue;
        const float x=cam.fx*(cam.x.dot(p)+cam.t.x)/d;
        const float y=cam.fy*(cam.y.dot(p)+cam.t.y)/d;
        const float u=x+cam.cx, v=y+cam.cy;
        if (u< -16 || v< -16 || u>cam.w+16 || v>cam.h+16) continue;
        const V du=(cam.x*cam.fx+cam.z*x)*(1.f/d);
        const V dv=(cam.y*cam.fy+cam.z*y)*(1.f/d);
        const V m=covariance(s,du);
        const float a=du.dot(m)+.30f, b=dv.dot(m), c=dv.dot(covariance(s,dv))+.30f;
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
    float opacity=0, scale=0, mass=0;
};

template<bool backward>
void draw(const Camera& cam, const float* core, const std::vector<Footprint>& order,
          std::vector<Pixel>& image, std::vector<Gradient>& gradients) {
    for (const auto& f : order) {
        const float* s=core+16*f.index;
        const V colour=xyz(s+12);
        auto& grad=gradients[f.index];
        const float opacity=std::min(.99f,s[10]);
        float dx=0, dy=0;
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
                    grad.scale+=da*(q-.30f*(gu*gu+gv*gv));
                    dx+=da*gu;
                    dy+=da*gv;
                    grad.mass+=w;
                }
                p.transmit*=1-alpha;
            }
        }
        if constexpr (backward) grad.position+=f.du*dx+f.dv*dy;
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
    // Gradients use target - prediction. Limit movement to less than one
    // and a quarter standard deviations so it cannot shift a thin leg
    // across a real opening or spread one bad match over the background.
    const V rgb=xyz(s+12)+(g.colour*inv).clip(.095f);
    const V bounded=initial.colour+(rgb-initial.colour).clip(.36f);
    put(s+12,{unit(bounded.x),unit(bounded.y),unit(bounded.z)});
    const float sigma=initial.sigma;
    const V shift=xyz(s)-initial.centre+(g.position*(inv*4.0f*sigma*sigma)).clip(.28f*sigma);
    put(s,initial.centre+shift.clip(1.25f*sigma));
    s[10]=std::clamp(s[10]+std::clamp(.9f*inv*g.opacity,-.13f,.07f),
                     std::max(.025f,initial.alpha-.60f),std::min(1.f,initial.alpha+.24f));
    const float stretch=std::clamp(initial.stretch+std::clamp(.46f*inv*g.scale,-.063f,.063f),-.42f,.23f);
    const float factor=std::exp(2*(stretch-initial.stretch));
    for (int j=4; j<=9; ++j) s[j]*=factor;
    s[15]*=factor;
    initial.stretch=stretch;
}

} // namespace

bool fit(float* core, size_t count, const uint8_t* views, size_t size, std::atomic<int>* progress) {
    if (!core || !count || count>120000) return false;
    std::vector<Camera> cameras;
    if (!read(views,size,cameras)) return false;
    std::vector<Anchor> anchors(count);
    std::vector<Gradient> gradients(count);
    std::vector<Footprint> order;
    order.reserve(count);
    std::vector<Pixel> image;
    for (size_t i=0; i<count; ++i) {
        if (progress && !(i%256) && progress->load()<0) return false;
        float* s=core+16*i;
        for (int k=0; k<16; ++k) if (!std::isfinite(s[k]) || std::abs(s[k])>1000) return false;
        if (s[10]<=0 || s[10]>1 || s[4]<=0 || s[7]<=0 || s[9]<=0) return false;
        if (contradicted(cameras,xyz(s))) s[10]=.008f;
        anchors[i]={xyz(s),xyz(s+12),std::min(.012f,std::sqrt(std::max(s[4],std::max(s[7],s[9])))),s[10],0};
    }
    constexpr int passes=16;
    int completed=0;
    for (int pass=0; pass<passes; ++pass) {
        std::fill(gradients.begin(),gradients.end(),Gradient{});
        for (const auto& cam : cameras) {
            if (progress) {
                int current=progress->load();
                const int percent=1+98*completed/(passes*int(cameras.size()));
                if (current<0 || !progress->compare_exchange_strong(current,percent)) return false;
            }
            image.assign(cam.w*cam.h,Pixel{});
            for (int y=0; y<cam.h; ++y)
                for (int x=0; x<cam.w; ++x)
                    image[y*cam.w+x].depth=cam.depth[(y/4)*(cam.w/4)+x/4];
            project(cam,core,count,order);
            draw<false>(cam,core,order,image,gradients);
            for (size_t i=0; i<image.size(); ++i) {
                Pixel& p=image[i];
                if (p.depth==0) continue;
                const uint8_t* b=cam.rgb+3*i;
                const V target{unit(b[0]/255.f+cam.exposure),unit(b[1]/255.f+cam.exposure),
                               unit(b[2]/255.f+cam.exposure)};
                p.rgb+=V{.07f,.08f,.10f}*p.transmit;
                // Downweight inferred depth and missing geometry. Both are
                // poor constraints on the appearance of nearby real surfaces.
                const float trust=(p.depth>0 ? 1.f : .45f)*unit(2*(1-p.transmit));
                p.error=(target-p.rgb).clip(.28f)*trust;
                p.transmit=1;
            }
            draw<true>(cam,core,order,image,gradients);
            ++completed;
        }
        for (size_t i=0; i<count; ++i)
            step(core+16*i,gradients[i],anchors[i],pass<10 ? .88f : .48f);
    }
    return true;
}
} // namespace scan_refine
