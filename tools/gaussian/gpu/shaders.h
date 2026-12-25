// The diagnostic uses a parallel eye pair and the exact camera-frame SHARP
// factors from gaussian_project.gdshaderinc. Positive Z points forward.
#pragma once
namespace gpu {
constexpr auto header=R"glsl(
struct Splat { vec4 geom; vec2 shape; uint color; uint rect; };
uniform highp uint n;
uniform highp vec4 pose; // eye-relative translation xyz, uniform scale
uniform highp vec4 lens; // viewport width and height, focal length, sharp area
uniform highp uint columns, tiles, pages, capacity;
layout(std430,binding=2) buffer Slabs { Splat projected[]; };
)glsl";
constexpr auto project=R"glsl(
layout(std430,binding=0) readonly buffer Data { uvec4 source[]; };
layout(std430,binding=1) readonly buffer Order { uint order[]; };
Splat project(uint rank) {
    uint code=order[rank]-0x3f800000u;
    uint id=code&0x1fffffu;
    float growth=1.0+float(code>>21u)/64.0;
    uvec4 a=source[2u*id],b=source[2u*id+1u];
    vec2 xy=unpackHalf2x16(a.x),za=unpackHalf2x16(a.y);
    vec2 residual=unpackHalf2x16(a.z),zb=unpackHalf2x16(a.w);
    vec2 ed=unpackHalf2x16(b.x),fg=unpackHalf2x16(b.y);
    vec3 center=vec3(xy,za.x)*16.0+vec3(residual,zb.x);
    vec3 p=center*pose.w+pose.xyz;
    Splat s=Splat(vec4(0.0),vec2(0.0),b.z,0u);
    if (p.z<0.05 || p.z>100.0) return s;
    vec2 tangent=p.xy/p.z;
    vec2 slope=clamp(tangent,-0.65*lens.xy/lens.z,0.65*lens.xy/lens.z);
    float f=(lens.z*(1.0-1.0/lens.y))*pose.w/p.z;
    vec3 z=vec3(ed.y,fg);
    vec3 x=(vec3(za.y,0,0)-z*slope.x)*(f*growth);
    vec3 y=(vec3(zb.y,ed.x,0)-z*slope.y)*(f*growth);
    float filter2=0.3+0.4*lens.w*(growth*growth*growth-1.0)*center.z*center.z*f*f;
    float xx=dot(x,x)+filter2;
    float inv=inversesqrt(xx);
    float skew=dot(x,y)*inv;
    float ry=sqrt(max(0.3,dot(y,y)+filter2-skew*skew));
    float alpha=float(b.z>>24u)/255.0;
    float extent=sqrt(clamp(2.0*log(alpha/0.00392),0.0,9.0));
    vec2 c=lens.xy*0.5+tangent*lens.z;
    float rx=xx*inv;
    vec2 r=extent*vec2(rx,abs(skew)+ry);
    // Keep all corners. No opacity/area cutoff or centre-only culling.
    vec2 lo=max(c-r,vec2(0)),hi=min(c+r,lens.xy);
    if (extent<=0.0 || any(greaterThanEqual(lo,hi))) return s;
    uvec2 start=uvec2(floor(lo/8.0)),stop=uvec2(ceil(hi/8.0))-1u;
    s.geom=vec4(c,rx,skew);
    s.shape=vec2(ry,extent);
    s.rect=start.x|(start.y<<8u)|(stop.x<<16u)|(stop.y<<24u);
    return s;
}
)glsl";
constexpr auto vertex=R"glsl(
flat out mediump vec4 colour;
out mediump vec2 coord;
void main() {
    uint rank=uint(gl_InstanceID)*2048u+(uint(gl_VertexID)>>2u);
    gl_Position=vec4(2,2,2,1);
    colour=vec4(0);
    coord=vec2(0);
    if (rank>=n) return;
#ifdef CACHED
    Splat s=projected[rank];
#else
    Splat s=project(rank);
#endif
    if (s.shape.y==0.0) return;
    int corner=gl_VertexID&3;
    vec2 unit=vec2(corner==1 || corner==2 ? 1.0:-1.0,corner>=2 ? 1.0:-1.0);
    vec2 offset=vec2(unit.x*s.geom.z,unit.x*s.geom.w+unit.y*s.shape.x)*s.shape.y;
    gl_Position=vec4((s.geom.xy+offset)*2.0/lens.xy-1.0,0,1);
    coord=unit*s.shape.y;
    colour=unpackUnorm4x8(s.color);
}
)glsl";
constexpr auto fragment=R"glsl(
flat in mediump vec4 colour;
in mediump vec2 coord;
layout(location=0) out mediump vec4 result;
void main() {
    result=vec4(colour.rgb,colour.a*exp(-0.5*dot(coord,coord)));
}
)glsl";
// Hierarchy over the original depth sequence. One coarse word per 8192
// ranks per tile. Only occupied 256-rank blocks allocate 8 fine words.
// Every bit maps to a unique original rank regardless of atomic issue order.
constexpr auto directory=R"glsl(
layout(std430,binding=3) buffer Directory { uvec2 table[]; };
uint address(uint tile,uint page) {return 1u+tiles+tile*pages+page;}
)glsl";
constexpr auto masks=R"glsl(
struct Bucket { uint base; uint words[8]; };
layout(std430,binding=0) buffer Sparse { Bucket blocks[]; };
)glsl";
constexpr auto clean=R"glsl(
layout(local_size_x=128) in;
void main() {
    uint i=gl_GlobalInvocationID.x+gl_GlobalInvocationID.y*32768u;
    if (i<1u+tiles*(pages+1u)) table[i]=uvec2(0u);
}
)glsl";
constexpr auto mark=R"glsl(
layout(local_size_x=128) in;
void main() {
    uint i=gl_GlobalInvocationID.x;
    if (i>=n) return;
#ifdef SCATTER
    if (table[0].y!=0u) return;
    Splat s=projected[i];
#else
    Splat s=project(i);
    projected[i]=s;
#endif
#ifdef BIN
    if (s.shape.y==0.0) return;
    uint mask=1u<<((i>>8u)&31u);
    uint rect=s.rect;
    for(uint y=(rect>>8u)&255u;y<=(rect>>24u);++y)
    for(uint x=rect&255u;x<=((rect>>16u)&255u);++x) {
        uint k=address(y*columns+x,i>>13u);
#ifdef SCATTER
        uvec2 entry=table[k];
        uint offset=entry.y+uint(bitCount(entry.x&(mask-1u)));
        if (offset<capacity) atomicOr(blocks[offset].words[(i>>5u)&7u],1u<<(i&31u));
#else
        atomicOr(table[k].x,mask);
#endif
    }
#endif
}
)glsl";
constexpr auto allocate=R"glsl(
layout(local_size_x=64) in;
void main() {
    uint t=gl_GlobalInvocationID.x;
    if (t>=tiles) return;
    uint count=0u;
    for (uint p=0u;p<pages;++p) count+=uint(bitCount(table[address(t,p)].x));
    if (count==0u) return;
    uint pos=atomicAdd(table[0].x,count);
    if (pos+count>capacity) {atomicOr(table[0].y,1u); return;}
    table[1u+t]=uvec2(pos,count);
    for (uint p=0u;p<pages;++p) {
        uint k=address(t,p),bits=table[k].x;
        if (bits==0u) continue;
        table[k].y=pos;
        while (bits!=0u) {
            blocks[pos].base=p*8192u+uint(findLSB(bits))*256u;
            for(int j=0;j<8;++j) blocks[pos].words[j]=0u;
            bits&=bits-1u;
            ++pos;
        }
    }
}
)glsl";
// One work group per 8x8 tile. Expand consecutive masks in rank order,
// then share the projected attributes. No transmittance threshold. Keep
// independent sample coverage but one kernel value at the pixel centre,
// like ordinary MSAA (sample shading off). Accumulate in high precision.
constexpr auto composite=R"glsl(
layout(local_size_x=8,local_size_y=8) in;
layout(std430,binding=1) writeonly buffer Image { uint pixels[]; };
uniform vec2 positions[4];
#ifndef DIRECT
shared uint prefix[64];
shared uint indices[2048];
shared Splat batch[64];
#endif
void main() {
    uint tile=gl_WorkGroupID.y*columns+gl_WorkGroupID.x;
    uint lane=gl_LocalInvocationIndex;
    uvec2 range=table[tile+1u];
    vec2 xy=vec2(gl_GlobalInvocationID.xy)+0.5;
    vec4 dst[MS];
    for (int j=0;j<MS;++j) dst[j]=vec4(0);
#ifdef DIRECT
    // Uniform access within each lane group trades the cooperative scan,
    // barriers and shared list for read-only fetches at the same address.
    for (uint group=range.x;group<range.x+range.y;++group) {
        for (uint word=0u;word<8u;++word) {
            uint bits=blocks[group].words[word];
            uint first=blocks[group].base+word*32u;
            while (bits!=0u) {
                uint rank=first+uint(findLSB(bits));
                bits&=bits-1u;
                Splat s=projected[rank];
#else
    for (uint offset=0u;offset<range.y;offset+=8u) {
        uint slot=offset+lane/8u,word=lane&7u;
        uint bits=0u,first=0u;
        if (slot<range.y) {
            bits=blocks[range.x+slot].words[word];
            first=blocks[range.x+slot].base+word*32u;
        }
        prefix[lane]=uint(bitCount(bits));
        barrier();
        for(uint step=1u;step<64u;step*=2u) {
            uint sum=prefix[lane]+(lane>=step ? prefix[lane-step] : 0u);
            barrier();
            prefix[lane]=sum;
            barrier();
        }
        uint head=prefix[lane]-uint(bitCount(bits));
        while(bits!=0u) {
            indices[head++]=first+uint(findLSB(bits));
            bits&=bits-1u;
        }
        barrier();
        uint total=prefix[63];
        for(uint i=0u;i<total;i+=64u) {
            if (i+lane<total) batch[lane]=projected[indices[i+lane]];
            barrier();
            uint count=min(64u,total-i);
            for(uint j=0u;j<count;++j) {
                Splat s=batch[j];
#endif
                vec2 d=xy-s.geom.xy;
                float lim=s.shape.y;
                float u=d.x/s.geom.z;
                float v=(d.y-u*s.geom.w)/s.shape.x;
                // Entire sample square outside one of the four edges.
                float xpad=0.5/s.geom.z;
                float ypad=(0.5+xpad*abs(s.geom.w))/s.shape.x;
                if (abs(u)>lim+xpad || abs(v)>lim+ypad) continue;
                vec4 color=unpackUnorm4x8(s.color);
                float alpha=color.a*exp(-0.5*(u*u+v*v));
                vec4 src=vec4(color.rgb,1.0);
                for(int a=0;a<MS;++a) {
                    vec2 q=d+positions[a];
                    float x=q.x/s.geom.z;
                    float y=(q.y-x*s.geom.w)/s.shape.x;
                    if (x>=-lim && x<lim && y>=-lim && y<lim)
                        dst[a]+=alpha*(src-dst[a]);
                }
            }
#ifndef DIRECT
            barrier();
#endif
        }
#ifndef DIRECT
        barrier();
#endif
    }
    vec4 resolved=dst[0];
    for(int j=1;j<MS;++j) resolved+=dst[j];
    pixels[gl_GlobalInvocationID.y*uint(lens.x)+gl_GlobalInvocationID.x]=packUnorm4x8(resolved/float(MS));
}
)glsl";
} // namespace gpu
