#pragma once
#include "fel_stream.h"

namespace quest {
// Limited-range HDR10 base layer, with identity reshaping. The HPE
// matrix cancels the inverse LMS transform used by the shared SDR pass.
inline const MvhevcDovi& fel_base_curve() {
    static const MvhevcDovi curve = [] {
        MvhevcDovi d{};
        for (int i=0; i<3; ++i) {
            for (auto& p:d.pivots[i]) p=1e9f;
            d.range[i][1]=1.f;
            d.coeffs[i][0][1]=1.f;
        }
        const float nonlinear[9]={1.16781f,0.f,1.68361f,1.16781f,-.18788f,-.65234f,1.16781f,2.14807f,0.f};
        const float hpe[9]={.412109f,.523925f,.063965f,.166748f,.720459f,.112793f,.024170f,.075439f,.900391f};
        memcpy(d.nonlinear,nonlinear,sizeof(nonlinear));
        memcpy(d.linear,hpe,sizeof(hpe));
        d.offset[0]=64.f/1023.f; d.offset[1]=d.offset[2]=512.f/1023.f;
        return d;
    }();
    return curve;
}
// ETSI GS CCM 001, 5.4 and Annex B.3. Keep EL as code values until after
// both filtering axes. The first pass stores luma and a half-size chroma
// plane in separate channels of a single render target.
class FelGpu {
    static constexpr auto vertex = R"(#version 300 es
out highp vec2 uv;
void main() {
    uv = vec2(float(gl_VertexID&1),float(gl_VertexID>>1));
    gl_Position=vec4(uv*2.-1.,0.,1.);
})";
    static constexpr auto vertical = R"(#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
#extension GL_EXT_YUV_target : require
precision highp float;
uniform highp __samplerExternal2DY2YEXT el;
uniform vec2 allocSize, extent;
uniform bool up;
out vec4 color;
vec3 readCode(vec2 p) {
    return round(texture(el,(clamp(p,vec2(0.),extent-1.)+.5)/allocSize).rgb*1023.);
}
void main() {
    vec2 p=floor(gl_FragCoord.xy);
    float y;
    vec2 c=vec2(0.);
    if (up) {
        vec2 pos=vec2(p.x,floor(p.y*.5));
        vec2 stepY=vec2(0.,mod(p.y,2.)==0.?1.:-1.);
        y=(-3.*readCode(pos-2.*stepY).x + 29.*readCode(pos-stepY).x +
            111.*readCode(pos).x - 9.*readCode(pos+stepY).x)/128.;
        if (p.x<extent.x*.5 && p.y<extent.y)
            c=(3.*readCode(2.*pos).yz+readCode(2.*(pos-stepY)).yz)/4.;
    } else {
        y=readCode(p).x;
        if (all(lessThan(p,extent*.5))) c=readCode(2.*p).yz;
    }
    color=vec4(clamp(floor(vec3(y,c)+.5),0.,1023.),1.);
})";
    static constexpr auto combine = R"(#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
#extension GL_EXT_YUV_target : require
precision highp float;
uniform highp __samplerExternal2DY2YEXT bl;
uniform highp sampler2D intermediate;
uniform bool up;
uniform vec2 allocSize, extent;
uniform vec3 nlqOffset,nlqSlope,nlqThreshold,nlqLimit;
uniform float pivots[21];
uniform vec2 range[3];
uniform vec4 coeffs[24],mmr[144];
uniform mat3 nonlinear,lms2rgb;
uniform vec3 offset;
uniform float peak,depth;
in highp vec2 uv;
out vec4 color;
vec3 blAt(ivec2 p){
    return round(texture(bl,(clamp(vec2(p),vec2(0.),extent-1.)+.5)/allocSize).rgb*1023.);
}
float row(ivec2 p) {
    return floor((blAt(p-ivec2(1,0)).x+2.*blAt(p).x+blAt(p+ivec2(1,0)).x+2.)*.25);
}
vec3 tap(int x, int y, int width) {
    return texelFetch(intermediate,ivec2(clamp(x,0,width-1),y),0).rgb;
}
vec3 horizontal(ivec2 p, int width){
    if(!up) return tap(p.x,p.y,width);
    int x=p.x/2,y=p.y,w=width/2;
    if((p.x&1)==0) return tap(x,y,w);
    vec3 v=22.*(tap(x-3,y,w)+tap(x+4,y,w))+94.*(tap(x-2,y,w)+tap(x+3,y,w))
          -524.*(tap(x-1,y,w)+tap(x+2,y,w))+2456.*(tap(x,y,w)+tap(x+1,y,w));
    return clamp(floor(v/4096.+.5),0.,1023.);
}
float reshape(int n, vec3 sig) {
    float s=sig[n];
    int piece=0;
    for(int i=0;i<7;i++) if(s>=pivots[n*7+i]) piece=i+1;
    vec4 k=coeffs[n*8+piece];
    if(k.w==0.) s=(k.z*s+k.y)*s+k.x;
    else {
        int m=n*48+int(k.y);
        vec4 x;
        x.xyz=sig.xxy*sig.yzz;
        x.w=x.x*sig.z;
        s=k.x+dot(mmr[m].xyz,sig)+dot(mmr[m+1],x);
        if(k.w>=2.) {
            vec3 s2=sig*sig;
            vec4 x2=x*x;
            s+=dot(mmr[m+2].xyz,s2)+dot(mmr[m+3],x2);
            if(k.w>=3.) s+=dot(mmr[m+4].xyz,s2*sig)+dot(mmr[m+5],x2*x);
        }
    }
    return clamp(floor(s*65536.),0.,65535.)/65536.;
}
void main(){
    ivec2 p=ivec2(uv*extent), cp=(p/2)*2;
    vec3 sig=vec3(blAt(p).x,blAt(cp).yz)/1024.;
    vec3 lo=vec3(range[0].x,range[1].x,range[2].x);
    vec3 hi=vec3(range[0].y,range[1].y,range[2].y);
    sig=clamp(sig,lo,hi);
    float y=reshape(0,sig);
    sig.x=clamp(floor((row(cp)+row(cp+ivec2(0,1))+1.)*.5)/1024.,lo.x,hi.x);
    vec3 mapped=vec3(y,reshape(1,sig),reshape(2,sig));
    vec3 el=vec3(horizontal(p,int(extent.x)).x,horizontal(p/2,int(extent.x)/2).yz);
    vec3 q=el-nlqOffset;
    vec3 delta=sign(q)*((abs(q)-.5)*nlqSlope+nlqThreshold);
    vec3 c=clamp(floor((mapped+clamp(delta,-nlqLimit,nlqLimit))*depth+.5),0.,depth-1.)/depth;
    // Same transfer and SDR white as the Profile 20 path in mvhevc_views.h.
    c=nonlinear*(c-offset);
    c=pow(max(c,0.),vec3(1./78.84375));
    c=max(c-vec3(.8359375),0.)/(vec3(18.8515625)-vec3(18.6875)*c);
    c=pow(c,vec3(1./.1593017578125));
    c=lms2rgb*c*100.;
    c=mat3(1.6605,-.1246,-.0182,-.5876,1.1329,-.1006,-.0728,-.0083,1.1187)*c;
    float m=max(max(c.r,c.g),max(c.b,1e-6));
    const float j=.5;
    if(m>j&&peak>1.) {
        float a=-j*j*(peak-1.)/(j*j-2.*j+peak);
        float b=(j*j-2.*j*peak+peak)/(peak-1.);
        c*=((b*b+2.*b*j+j*j)/(b-a)*(m+a)/(m+b))/m;
    }
    color=vec4(pow(clamp(c,0.,1.),vec3(1./2.2)),1.);
})";

    GLuint programs[2]{}, textures[2]{}, middle=0, fbo=0;
    int mw=0,mh=0;
    PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client = nullptr;
    PFNEGLCREATEIMAGEKHRPROC create = nullptr;
    PFNEGLDESTROYIMAGEKHRPROC destroy = nullptr;
    PFNGLEGLIMAGETARGETTEXTURE2DOESPROC target = nullptr;
    static GLuint compile(const char* fs) {
        GLuint p=glCreateProgram();
        for (GLenum type : {GL_VERTEX_SHADER,GL_FRAGMENT_SHADER}) {
            auto code = type==GL_VERTEX_SHADER ? vertex : fs;
            GLuint s=glCreateShader(type);
            glShaderSource(s,1,&code,nullptr);
            glCompileShader(s);
            GLint ok=0; glGetShaderiv(s,GL_COMPILE_STATUS,&ok);
            if (!ok) {
                char msg[1024]{};
                glGetShaderInfoLog(s,sizeof(msg),nullptr,msg);
                __android_log_print(ANDROID_LOG_ERROR,"QuestMpvSource","FEL shader: %s",msg);
                glDeleteShader(s); glDeleteProgram(p); return 0;
            }
            glAttachShader(p,s); glDeleteShader(s);
        }
        glLinkProgram(p);
        GLint ok=0; glGetProgramiv(p,GL_LINK_STATUS,&ok);
        if (!ok) { glDeleteProgram(p); return 0; }
        return p;
    }
    bool ready(int w,int h) {
        if (!programs[0]) {
            client=reinterpret_cast<decltype(client)>(eglGetProcAddress("eglGetNativeClientBufferANDROID"));
            create=reinterpret_cast<decltype(create)>(eglGetProcAddress("eglCreateImageKHR"));
            destroy=reinterpret_cast<decltype(destroy)>(eglGetProcAddress("eglDestroyImageKHR"));
            target=reinterpret_cast<decltype(target)>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));
            if (!client || !create || !destroy || !target) return false;
            programs[0]=compile(vertical);
            programs[1]=compile(combine);
            if (!programs[0] || !programs[1]) return false;
            glGenTextures(2,textures); glGenFramebuffers(1,&fbo);
        }
        if (mw!=w || mh!=h) {
            if (middle) glDeleteTextures(1,&middle);
            glGenTextures(1,&middle);
            glBindTexture(GL_TEXTURE_2D,middle);
            glTexStorage2D(GL_TEXTURE_2D,1,GL_RGBA16F,w,h);
            glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
            glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
            glBindTexture(GL_TEXTURE_2D,0);
            glBindFramebuffer(GL_FRAMEBUFFER,fbo);
            glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,middle,0);
            if (glCheckFramebufferStatus(GL_FRAMEBUFFER)!=GL_FRAMEBUFFER_COMPLETE) return false;
            mw=w; mh=h;
        }
        return true;
    }
public:
    void release() {
        for (auto& p:programs) { if (p) glDeleteProgram(p); p=0; }
        if (fbo) glDeleteFramebuffers(1,&fbo);
        if (middle) glDeleteTextures(1,&middle);
        if (textures[0]) glDeleteTextures(2,textures);
        fbo=middle=textures[0]=textures[1]=0;
        mw=mh=0;
    }
    bool draw(AHardwareBuffer* bl, AHardwareBuffer* el, const FelMetadata& m, int w,int h,
              GLuint output, int outW,int outH) {
        const int ew=m.resample?w/2:w, eh=m.resample?h/2:h;
        if (!el || m.width!=w || m.height!=h || (w&1) || (h&1) || m.output_depth<10 || m.output_depth>16)
            return false;
        glActiveTexture(GL_TEXTURE0);
        if (!ready(ew,h)) return false;
        AHardwareBuffer_Desc desc[2]{};
        EGLImageKHR imgs[2]{};
        bool ok=true;
        for (int i=0;i<2;++i) {
            auto* hb=i?bl:el;
            AHardwareBuffer_describe(hb,desc+i);
            if (int(desc[i].width)<(i?w:ew) || int(desc[i].height)<(i?h:eh)) { ok=false; break; }
            const EGLint attrs[]={EGL_IMAGE_PRESERVED_KHR,EGL_TRUE,EGL_NONE};
            imgs[i]=create(eglGetCurrentDisplay(),EGL_NO_CONTEXT,EGL_NATIVE_BUFFER_ANDROID,client(hb),attrs);
            if (!imgs[i]) { ok=false; break; }
            glActiveTexture(GL_TEXTURE0+i);
            glBindTexture(GL_TEXTURE_EXTERNAL_OES,textures[i]);
            target(GL_TEXTURE_EXTERNAL_OES,imgs[i]);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
        }
        if (ok) {
            glDisable(GL_SCISSOR_TEST); glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE);
            for (int i=0;i<2;++i) {
                auto at=[&](const char* key){return glGetUniformLocation(programs[i],key);};
                glUseProgram(programs[i]);
                glBindFramebuffer(GL_FRAMEBUFFER,i?output:fbo);
                glViewport(0,0,i?outW:ew,i?outH:h);
                glUniform2f(at("allocSize"),desc[i].width,desc[i].height);
                glUniform2f(at("extent"),i?w:ew,i?h:eh);
                glUniform1i(at("up"),m.resample);
                if (i) {
                    glActiveTexture(GL_TEXTURE2); glBindTexture(GL_TEXTURE_2D,middle);
                    glUniform1i(at("intermediate"),2);
                    glUniform1i(at("bl"),1);
                    glUniform3fv(at("nlqOffset"),1,m.offset);
                    glUniform3fv(at("nlqSlope"),1,m.slope);
                    glUniform3fv(at("nlqThreshold"),1,m.threshold);
                    glUniform3fv(at("nlqLimit"),1,m.limit);
                    glUniform1f(at("depth"),float(1<<m.output_depth));
                    MvhevcViews::dovi_uniforms(programs[i],m.view);
                } else glUniform1i(at("el"),0);
                glDrawArrays(GL_TRIANGLE_STRIP,0,4);
            }
            glFinish();
            glBindTexture(GL_TEXTURE_2D,0);
        }
        for (int i=1;i>=0;--i) {
            glActiveTexture(GL_TEXTURE0+i);
            glBindTexture(GL_TEXTURE_EXTERNAL_OES,0);
            if (imgs[i]) destroy(eglGetCurrentDisplay(),imgs[i]);
        }
        glUseProgram(0);
        return glGetError()==GL_NO_ERROR && ok;
    }
};
} // namespace quest
