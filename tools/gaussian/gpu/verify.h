// Independent FP64 reference from the same projected factors. Process each
// horizontal band in original rank order, with no GPU masks, tiles, opacity
// threshold, 8-bit intermediate rounding or shared-memory compaction.
#pragma once
struct Accuracy {
    uint64_t hits=0,pixels=0;
    int raw_peak=0,compute_peak=0;
    double raw_sq=0,compute_sq=0;
};

inline Accuracy truth(const std::vector<Projected>& splats,int w,int h,int ms,const Lens* positions,
                      const Image& raw,const Image& computed) {
    Accuracy result;
    using Channels=std::array<double,4>;
    constexpr int rows=32;
    std::vector<Channels> accum(w*rows*ms);
    for (int y0=0;y0<h;y0+=rows) {
        int y1=std::min(y0+rows,h);
        std::fill(accum.begin(),accum.end(),Channels{});
        for(const auto& s:splats) {
            const double ext=s.extent;
            if (ext<=0) continue;
            const double yr=ext*(s.ry+std::abs(double(s.skew)));
            if (s.y+yr<y0 || s.y-yr>=y1) continue;
            auto floorBound=[](double x,int lo,int hi) { return int(std::clamp(std::floor(x),double(lo),double(hi))); };
            int x0=floorBound(s.x-ext*s.rx,0,w),x1=floorBound(s.x+ext*s.rx+1,0,w);
            int top=floorBound(s.y-yr,y0,y1),bottom=floorBound(s.y+yr+1,y0,y1);
            const int color[]={s.c.r,s.c.g,s.c.b,255};
            for (int x=x0;x<x1;x++) {
                const double u=(x+.5-s.x)/s.rx;
                double off[4]{};
                unsigned valid=0;
                for(int a=0;a<ms;a++) {
                    double q=(x+.5+positions[a].x-s.x)/s.rx;
                    if(q>=-ext && q<ext) valid|=1u<<a;
                    off[a]=positions[a].y-q*s.skew;
                }
                if (!valid) continue;
                for(int y=top;y<bottom;y++) {
                    const double dy=y+.5-s.y,v=(dy-u*s.skew)/s.ry;
                    const double alpha=(s.c.a/255.)*std::exp(-.5*(u*u+v*v));
                    for(int a=0;a<ms;a++) {
                        if (!(valid&(1u<<a))) continue;
                        double q=(dy+off[a])/s.ry;
                        if(q< -ext || q>=ext) continue;
                        ++result.hits;
                        auto& dst=accum[((y-y0)*w+x)*ms+a];
                        for(int j=0;j<4;j++) dst[j]+=alpha*(color[j]-dst[j]);
                    }
                }
            }
        }
        for(int i=0;i<(y1-y0)*w;i++) {
            const auto a=raw[y0*w+i],b=computed[y0*w+i];
            int hardware[]={a.r,a.g,a.b,a.a},tile[]={b.r,b.g,b.b,b.a};
            for(int j=0;j<4;j++) {
                double sum=0;
                for(int k=0;k<ms;k++) sum+=accum[ms*i+k][j];
                const int reference=int(std::round(sum/ms));
                if (j==3 && reference) result.pixels++;
                int r=hardware[j]-reference,c=tile[j]-reference;
                result.raw_sq+=r*r; result.compute_sq+=c*c;
                result.raw_peak=std::max(result.raw_peak,std::abs(r));
                result.compute_peak=std::max(result.compute_peak,std::abs(c));
            }
        }
    }
    require(result.hits && result.pixels,"empty oracle");
    return result;
}
