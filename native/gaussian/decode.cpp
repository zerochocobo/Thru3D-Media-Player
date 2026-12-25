#include "cloud.h"

namespace thru::gs {
namespace {
constexpr float DC = 0.28209479177387814f;
constexpr float Unit = 1.f/255;
constexpr float Root2 = 1.41421356237f;
constexpr Vec3 Grey{.5f,.5f,.5f};
template<class T> T read(const uint8_t* p) {
    T v;
    std::memcpy(&v, p, sizeof(v));
    return v;
}
#if defined(__aarch64__)
uint16_t half(float x) {
    const __fp16 h = x;
    return read<uint16_t>(reinterpret_cast<const uint8_t*>(&h));
}
float expand(uint16_t h) {
    __fp16 value;
    std::memcpy(&value,&h,sizeof(h));
    return float(value);
}
#else
uint16_t half(float x) {
    uint32_t b = read<uint32_t>(reinterpret_cast<const uint8_t*>(&x));
    const uint32_t sign = (b>>16) & 32768;
    b &= 0x7fffffff;
    if (b >= 0x477fe000) return uint16_t(sign|31743);
    if (b < 0x38800000) {
        const float sub = std::abs(x)+.5f;
        return uint16_t(sign | (read<uint32_t>(reinterpret_cast<const uint8_t*>(&sub))-0x3f000000));
    }
    return uint16_t(sign | ((b-0x38000000+4095+((b>>13)&1))>>13));
}
float expand(uint16_t h) {
    const uint32_t e = (h>>10) & 31;
    if (e == 0) return float(h&1023) * ((h&32768) ? -0x1p-24f : 0x1p-24f);
    const uint32_t b = ((h&32768u)<<16) | ((e==31 ? 255 : e+112)<<23) | ((h&1023u)<<13);
    return read<float>(reinterpret_cast<const uint8_t*>(&b));
}
#endif
int i24(const uint8_t* p) {
    return int(p[0]) + (int(p[1])<<8) + (int(p[2]^128)<<16) - 0x800000;
}
Vec3 rgb8(const uint8_t* p) { return {float(p[0]),float(p[1]),float(p[2])}; }
float missing(float a, float b, float c) { return std::sqrt(std::max(0.f,1-a*a-b*b-c*c)); }
Rotation wxyz(float a, float b, float c, int axis) {
    const float d = missing(a,b,c);
    switch (axis) {
        case 0: return {d,a,b,c};
        case 1: return {a,d,b,c};
        case 2: return {a,b,d,c};
        default: return {a,b,c,d};
    }
}
bool fits(const int32_t* offsets, int count, int stride) {
    if (stride<4 || stride>65536) return false;
    for (int i=0; i<count; i++) if (offsets[i]<0 || offsets[i]>stride-4) return false;
    return true;
}
Vec3 lerp(Vec3 a,Vec3 b,Vec3 t) {
    const Vec3 d=b-a;
    return a+Vec3{d.x*t.x,d.y*t.y,d.z*t.z};
}
Vec3 unpack(uint32_t n) {
    return {float(n>>21)/2047,float((n>>11)&1023)/1023,float(n&2047)/2047};
}
Rotation spz_rotation(const uint8_t* p, int width) {
    if (width==3) {
        Vec3 a = rgb8(p)*(1/127.5f) - Vec3{1,1,1};
        return {missing(a.x,a.y,a.z),a.x,a.y,a.z};
    }
    uint32_t b = read<uint32_t>(p);
    const int omit = int(b>>30);
    float q[4]{}, d=1;
    for (int i=3; i>=0; i--) {
        if (i==omit) continue;
        q[i] = float(b&511) * ((b&512) ? -.5f : .5f) * (Root2/511);
        d -= q[i]*q[i];
        b >>= 10;
    }
    q[omit]=std::sqrt(std::max(0.f,d));
    return {q[3],q[0],q[1],q[2]};
}
uint8_t channel(float v) { return uint8_t(std::clamp(v,0.f,1.f)*255+.5f); }
float axis(float v) { return std::exp(std::clamp(v,-18.f,8.f)); }
} // namespace

bool viewer_pair(const Shape& shape,Color color,ViewerPair& out) {
    const auto& h=shape.h;
    // Put the non-negative diagonals in the high halves. Bias by one
    // FP32 exponent so a zero or tiny diagonal never creates a subnormal
    // texel. Even 0x7bff + 0x80 is below the Inf/NaN range.
    if (h[3]>0x7bff || h[8]>0x7bff || h[11]>0x7bff) return false;
    const auto pair=[](uint32_t diagonal,uint32_t off_axis) {
        return ((diagonal+0x80u)<<16) | off_axis;
    };
    const auto centre=[&](int i){return expand(h[i])*16.f+expand(h[i+4]);};
    out={{centre(0),centre(1),centre(2)},0x3f800000u | color.a,
         pair(h[3],h[7]),pair(h[8],h[9]),pair(h[11],h[10]),
         0x3e000000u | uint32_t(color.r) | (uint32_t(color.g)<<8) | (uint32_t(color.b)<<16)};
    return out.centre.finite();
}

bool Cloud::begin(int total, int limit, float sx, float sy, bool viewer) {
    if (started || total<1 || total>MaxSource || limit<1 || limit>MaxResident ||
        !std::isfinite(sx) || !std::isfinite(sy)) return false;
    source=total;
    capacity=std::min(limit,total);
    const int n=int(std::sqrt(total*.5)+.5);
    if (total==2*n*n && sx>0 && sy>0 && sx<=8 && sy<=8) {
        side=n;
        if (viewer) { span_x=sx; span_y=sy; }
        angular_area=sx*sy/total;
    }
    points.reserve(capacity);
    shapes.reserve(capacity);
    colors.reserve(capacity);
    if (side) keys.reserve(capacity);
    started=true;
    return true;
}

bool Cloud::chunk(Bytes data, int stride) {
    return started && !sealed && data.size && stride>0 && data.size%stride==0 &&
           data.size/stride<=size_t(source-cursor);
}

bool Cloud::accept() {
    if (capacity==source) { ++cursor; return true; }
    if (side && side%8==0) {
        const int ordinal=cursor++;
        const int x=ordinal%side, y=(ordinal/side)%side;
        const int64_t tile=(y>>3)*(side>>3)+(x>>3);
        const int tiles=source/Block;
        const int quota=int((tile+1)*capacity/tiles-tile*capacity/tiles);
        return camera_rank(x,y,ordinal/(side*side))<quota;
    }
    if (cursor++ != next || taken==capacity) return false;
    ++taken;
    if (taken<capacity) {
        const int first=int(int64_t(taken)*source/capacity);
        const int end=int(int64_t(taken+1)*source/capacity);
        // A linear sequence of offsets can beat against rings and grids
        // stored in scan order. Use a deterministic independent phase in
        // each stratum and keep exactly one source record in its range.
        uint32_t phase=uint32_t(taken);
        phase=(phase^(phase>>16))*0x7feb352du;
        phase=(phase^(phase>>15))*0x846ca68bu;
        phase^=phase>>16;
        next=first+int((uint64_t(phase)*(end-first))>>32);
    }
    return true;
}

void Cloud::add(Vec3 pos, Vec3 scale, Rotation q, float opacity, Vec3 rgb, bool keep) {
    if (!(opacity>.00392f) || !scale.finite()) return;
    const double w=q.w, x=q.x, y=q.y, z=q.z;
    const double norm=x*x+y*y+z*z+w*w;
    if (!(norm>=1e-8) || !std::isfinite(norm)) return;
    const double f=2/norm, a=axis(scale.x), b=axis(scale.y), c=axis(scale.z);
    const double m00=(1-f*(y*y+z*z))*a, m01=f*(x*y-z*w)*b, m02=f*(x*z+y*w)*c;
    const double m10=f*(x*y+z*w)*a, m11=(1-f*(x*x+z*z))*b, m12=f*(y*z-x*w)*c;
    const double m20=f*(x*z-y*w)*a, m21=f*(y*z+x*w)*b, m22=(1-f*(x*x+y*y))*c;
    const double cov[] = {
        m00*m00+m01*m01+m02*m02, m00*m10+m01*m11+m02*m12, m00*m20+m01*m21+m02*m22,
        m10*m10+m11*m11+m12*m12, m10*m20+m11*m21+m12*m22, m20*m20+m21*m21+m22*m22
    };
    store(pos,cov,opacity,rgb,keep);
}

void Cloud::store(Vec3 p, const double c[6], float opacity, Vec3 rgb, bool keep) {
    if (!(opacity>.00392f) || !std::isfinite(opacity) || !p.finite() || p.dot(p)>1e12f || !rgb.finite()) return;
    // Quantize the lower triangular factor, not squared lengths. This keeps
    // sub-mm covariances positive semidefinite even for very thin Gaussians.
    const double a=std::sqrt(std::max(c[0],0.0));
    const double b=a>0 ? c[1]/a : 0, d=a>0 ? c[2]/a : 0;
    const double e=std::sqrt(std::max(c[3]-b*b,0.0));
    const double f=e>0 ? (c[4]-b*d)/e : 0;
    const double g=std::sqrt(std::max(c[5]-d*d-f*f,0.0));
    if (!(a<=65504 && std::abs(b)<=65504 && std::abs(d)<=65504 && e<=65504 && std::abs(f)<=65504 && g<=65504)) return;
    // A prop and its full-size viewer must share a pivot, scale and grab
    // box. Validate skipped extrema just like resident points. Interior
    // samples can return after reading only their position.
    box.add(p);
    if (!keep) return;
    const uint16_t hx=half(p.x/16), hy=half(p.y/16), hz=half(p.z/16);
    shapes.push_back({{hx,hy,hz,half(float(a)),
        half(p.x-expand(hx)*16),half(p.y-expand(hy)*16),half(p.z-expand(hz)*16),half(float(b)),
        half(float(e)),half(float(d)),half(float(f)),half(float(g))}});
    colors.push_back({channel(rgb.x),channel(rgb.y),channel(rgb.z),channel(opacity)});
    const float radius=float(std::sqrt(c[0]+c[3]+c[5]));
    points.push_back({p,radius});
    if (side) {
        keys.push_back(uint32_t(cursor-1));
        // Unitless variance per source ray. Large projected ellipses waste
        // fill in square point sprites. Bound the effect of single outliers.
        const float area=angular_area*p.z*p.z;
        if (area>1e-18f) overlap+=std::min(128.f,radius*radius/area);
    }
}

bool Cloud::ply(Bytes data, int stride, const int32_t* off, size_t fields) {
    if (fields!=14 || !fits(off,14,stride) || !chunk(data,stride)) return false;
    for (size_t i=0; i<data.size; i+=stride) {
        const bool keep=accept();
        auto v=[&](int k){return read<float>(data.data+i+off[k]);};
        const Vec3 pos{v(0),v(1),v(2)};
        if (!keep && box.contains(pos)) continue;
        add(pos, {v(3),v(4),v(5)}, {v(6),v(7),v(8),v(9)},
            1/(1+std::exp(-v(10))), Grey+Vec3{v(11),v(12),v(13)}*DC,keep);
    }
    return true;
}

bool Cloud::packed_ply(Bytes data, int stride, const int32_t* off, size_t fields, Bytes table, int block) {
    if ((fields!=16 && fields!=22) || !fits(off,4,stride) || !fits(off+4,int(fields)-4,block) ||
        !chunk(data,stride) || table.size!=size_t((source+255)/256)*block) return false;
    for (size_t i=0; i<data.size; i+=stride) {
        const bool keep=accept();
        const auto* t=table.data+((cursor-1)>>8)*block;
        auto v=[&](int k){return read<uint32_t>(data.data+i+off[k]);};
        auto range=[&](int k){return Vec3{read<float>(t+off[k]),read<float>(t+off[k+1]),read<float>(t+off[k+2])};};
        const auto pos=lerp(range(4),range(7),unpack(v(0)));
        if (!keep && box.contains(pos)) continue;
        const uint32_t r=v(1), rgba=v(3);
        auto q=[&](int s){return (float((r>>s)&1023)/1023-.5f)*Root2;};
        Vec3 rgb=Vec3{float(rgba>>24),float((rgba>>16)&255),float((rgba>>8)&255)}*Unit;
        if (fields==22) rgb=lerp(range(16),range(19),rgb);
        add(pos,lerp(range(10),range(13),unpack(v(2))),
            wxyz(q(20),q(10),q(0),int(r>>30)),float(rgba&255)*Unit,rgb,keep);
    }
    return true;
}

bool Cloud::splat(Bytes data) {
    if (!chunk(data,32)) return false;
    for (size_t i=0; i<data.size; i+=32) {
        const bool keep=accept();
        const auto* p=data.data+i;
        const auto pos=read<Vec3>(p);
        if (!keep && box.contains(pos)) continue;
        const Vec3 s=read<Vec3>(p+12);
        if (!(s.x>0 && s.y>0 && s.z>0)) continue;
        add(pos,{std::log(s.x),std::log(s.y),std::log(s.z)},
            {p[28]-128.f,p[29]-128.f,p[30]-128.f,p[31]-128.f},p[27]*Unit,rgb8(p+24)*Unit,keep);
    }
    return true;
}

bool Cloud::spz(int version, int bits, Bytes xyz, Bytes alpha, Bytes rgb, Bytes sizes, Bytes rot) {
    const int width=version==1 ? 6 : 9, rw=version<3 ? 3 : 4;
    if (version<1 || version>4 || bits<0 || bits>30 || !chunk(xyz,width)) return false;
    const size_t n=xyz.size/width;
    if (alpha.size!=n || rgb.size!=3*n || sizes.size!=3*n || rot.size!=rw*n) return false;
    const float unit=1.f/(1u<<bits);
    for (size_t i=0; i<n; i++) {
        const bool keep=accept();
        const auto* p=xyz.data+i*width;
        const Vec3 pos=width==6 ? Vec3{expand(read<uint16_t>(p)),expand(read<uint16_t>(p+2)),expand(read<uint16_t>(p+4))}
                                : Vec3{float(i24(p)),float(i24(p+3)),float(i24(p+6))}*unit;
        if (!keep && box.contains(pos)) continue;
        add(pos,rgb8(sizes.data+i*3)*(1.f/16)-Vec3{10,10,10},spz_rotation(rot.data+i*rw,rw),
            alpha.data[i]*Unit,Grey+(rgb8(rgb.data+i*3)*Unit-Grey)*(DC/.15f),keep);
    }
    return true;
}

bool Cloud::sog(int version, const float* info, size_t length, Bytes lo, Bytes hi, Bytes sizes, Bytes quats, Bytes rgba) {
    if ((version!=2 && version!=3) || length!=518 || !started || sealed || cursor) return false;
    const size_t bytes=size_t(source)*4;
    if (std::min({lo.size,hi.size,sizes.size,quats.size,rgba.size})<bytes) return false;
    const float* scales=info+6;
    const float* colors_book=scales+256;
    // Positions are three independent 16-bit logarithmic coordinates.
    // The full bounds pass must not do three exponentials per skipped point.
    auto coordinate=[&](int k, int code) {
        const float v=info[k]+(info[k+3]-info[k])*(float(code)/65535);
        return std::copysign(std::expm1(std::abs(v)),v);
    };
    constexpr int Codes=1<<16;
    std::vector<float> positions;
    if (source>=4*Codes) {
        positions.resize(3*Codes);
        for (int k=0;k<3;k++) for (int j=0;j<Codes;j++)
            positions[k*Codes+j]=coordinate(k,j);
    }
    for (size_t i=0; i<bytes; i+=4) {
        const auto* q=quats.data+i;
        if (version==2 && q[3]<252) return false;
        const bool keep=accept();
        auto unlog=[&](int k){
            const int code=(hi.data[i+k]<<8)|lo.data[i+k];
            return positions.empty() ? coordinate(k,code) : positions[k*Codes+code];
        };
        const Vec3 pos{unlog(0),unlog(1),unlog(2)};
        if (!keep && box.contains(pos)) continue;
        Rotation rotation;
        float opacity;
        if (version==2) {
            const Vec3 v=(rgb8(q)*Unit-Grey)*Root2;
            rotation=wxyz(v.x,v.y,v.z,q[3]-252);
            opacity=rgba.data[i+3]*Unit;
        } else {
            const Vec3 v=(rgb8(q)-Vec3{128,128,128})*(1.f/127);
            const float len=v.length(), angle=len*1.57079632679f;
            const Vec3 axis=len>0 ? v*(std::sin(angle)/len) : Vec3{};
            rotation={std::cos(angle),axis.x,axis.y,axis.z};
            // SOG3's original byte encodes sqrt(opacity) * 204 and
            // represents peaks above 1. Decode in the vertex shader.
            if (rgba.data[i+3]<=12) continue;
            opacity=rgba.data[i+3]*Unit;
        }
        const auto* s=sizes.data+i;
        const auto* c=rgba.data+i;
        add(pos,{scales[s[0]],scales[s[1]],scales[s[2]]},
            rotation,opacity,Grey+Vec3{colors_book[c[0]],colors_book[c[1]],colors_book[c[2]]}*DC,keep);
    }
    return true;
}

bool Cloud::generated(Bytes data) {
    if (!chunk(data,64)) return false;
    for (size_t i=0; i<data.size; i+=64) {
        const bool keep=accept();
        const auto* p=data.data+i;
        const auto pos=read<Vec3>(p);
        if (!keep && box.contains(pos)) continue;
        double c[6];
        for (int j=0;j<6;j++) {
            c[j]=read<float>(p+16+4*j);
            if (!std::isfinite(c[j])) return false;
        }
        if (std::min({c[0],c[3],c[5]})<0) return false;
        store(pos,c,read<float>(p+40),read<Vec3>(p+48),keep);
    }
    return true;
}
} // namespace thru::gs
