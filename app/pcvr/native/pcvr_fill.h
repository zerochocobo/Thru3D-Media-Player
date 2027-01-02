// WGL adapter for the common render bridge. The decoder and both ImageTextures
// are owned by Godot. No readback of the video or either eye is necessary.
#include <GL/gl.h>
#include <array>
#include <thread>
#include <vector>
#include <godot_cpp/variant/utility_functions.hpp>
#pragma push_macro("near")
#pragma push_macro("far")
#undef near
#undef far
#include "near_edge_fade.h"
#include "near_foreground.h"
#include "photo_depth.h"
#include "photo_rotation.h"

namespace pcvr_gl {
#include "pcvr_glsl.inc"
enum : GLenum {
    GL_FRAMEBUFFER=0x8D40, GL_COLOR_ATTACHMENT0=0x8CE0, GL_DEPTH_ATTACHMENT=0x8D00,
    GL_RENDERBUFFER=0x8D41, GL_FRAMEBUFFER_COMPLETE=0x8CD5, GL_TEXTURE0=0x84C0,
    GL_R8=0x8229, GL_DEPTH_COMPONENT16=0x81A5, GL_CLAMP_TO_EDGE=0x812F
};
struct Api {
    template<class T> static T resolve(const char* name) {
        auto p = wglGetProcAddress(name);
        if (!p || uintptr_t(p) < 4 || intptr_t(p)==-1) throw std::runtime_error(name);
        return reinterpret_cast<T>(p);
    }
#define PC_PROC(type,name,...) type (APIENTRY *name)(__VA_ARGS__) = resolve<decltype(name)>(#name)
    PC_PROC(void,glUseProgram,GLuint);
    PC_PROC(void,glActiveTexture,GLenum);
    PC_PROC(void,glBindSampler,GLuint,GLuint);
    PC_PROC(void,glBindBuffer,GLenum,GLuint);
    PC_PROC(void,glBindVertexArray,GLuint);
    PC_PROC(void,glGenVertexArrays,GLsizei,GLuint*);
    PC_PROC(void,glDeleteVertexArrays,GLsizei,const GLuint*);
    PC_PROC(void,glBindRenderbuffer,GLenum,GLuint);
    PC_PROC(void,glGenRenderbuffers,GLsizei,GLuint*);
    PC_PROC(void,glDeleteRenderbuffers,GLsizei,const GLuint*);
    PC_PROC(void,glRenderbufferStorage,GLenum,GLenum,GLsizei,GLsizei);
    PC_PROC(void,glGenFramebuffers,GLsizei,GLuint*);
    PC_PROC(void,glDeleteFramebuffers,GLsizei,const GLuint*);
    PC_PROC(void,glBindFramebuffer,GLenum,GLuint);
    PC_PROC(void,glFramebufferRenderbuffer,GLenum,GLenum,GLenum,GLuint);
    PC_PROC(void,glFramebufferTexture2D,GLenum,GLenum,GLenum,GLuint,GLint);
    PC_PROC(GLenum,glCheckFramebufferStatus,GLenum);
    PC_PROC(GLuint,glCreateShader,GLenum);
    PC_PROC(void,glShaderSource,GLuint,GLsizei,const char* const*,const GLint*);
    PC_PROC(void,glCompileShader,GLuint);
    PC_PROC(void,glGetShaderiv,GLuint,GLenum,GLint*);
    PC_PROC(void,glGetShaderInfoLog,GLuint,GLsizei,GLsizei*,char*);
    PC_PROC(void,glDeleteShader,GLuint);
    PC_PROC(GLuint,glCreateProgram);
    PC_PROC(void,glAttachShader,GLuint,GLuint);
    PC_PROC(void,glLinkProgram,GLuint);
    PC_PROC(void,glGetProgramiv,GLuint,GLenum,GLint*);
    PC_PROC(void,glGetProgramInfoLog,GLuint,GLsizei,GLsizei*,char*);
    PC_PROC(void,glDeleteProgram,GLuint);
    PC_PROC(GLint,glGetUniformLocation,GLuint,const char*);
    PC_PROC(void,glUniform1f,GLint,GLfloat);
    PC_PROC(void,glUniform1i,GLint,GLint);
    PC_PROC(void,glUniform2f,GLint,GLfloat,GLfloat);
    PC_PROC(void,glUniform2i,GLint,GLint,GLint);
    PC_PROC(void,glUniform4fv,GLint,GLsizei,const GLfloat*);
#undef PC_PROC
};
inline GLint get(GLenum key) { GLint v=0; glGetIntegerv(key,&v); return v; }
struct State {
    Api& gl;
    GLint program=get(0x8B8D), active=get(0x84E0), vao=get(0x85B5), draw=get(0x8CA6), read=get(0x8CAA);
    GLint render=get(0x8CA7), pbo=get(0x88EF), depth=get(GL_DEPTH_FUNC), mask=get(GL_DEPTH_WRITEMASK);
    GLint viewport[4], scissor[4], textures[6], samplers[6];
    GLboolean colors[4];
    GLenum flags[7]={GL_BLEND, GL_CULL_FACE, GL_DEPTH_TEST, GL_SCISSOR_TEST, GL_STENCIL_TEST, 0x8DB9, GL_DITHER};
    GLboolean enabled[7];
    GLenum pack[4]={GL_UNPACK_ALIGNMENT,GL_UNPACK_ROW_LENGTH,GL_UNPACK_SKIP_PIXELS,GL_UNPACK_SKIP_ROWS};
    GLint unpack[4];
    State(Api& api):gl(api) {
        glGetIntegerv(GL_VIEWPORT,viewport); glGetIntegerv(GL_SCISSOR_BOX,scissor);
        glGetBooleanv(GL_COLOR_WRITEMASK,colors);
        for(int i=0;i<7;i++){enabled[i]=glIsEnabled(flags[i]);glDisable(flags[i]);}
        for(int i=0;i<4;i++){unpack[i]=get(pack[i]);glPixelStorei(pack[i],i==0?1:0);}
        glColorMask(1,1,1,1); gl.glBindBuffer(0x88EC,0);
        for(int i=5;i>=0;i--){
            gl.glActiveTexture(GL_TEXTURE0+i);
            textures[i]=get(GL_TEXTURE_BINDING_2D); samplers[i]=get(0x8919);
            gl.glBindSampler(i,0);
        }
    }
    ~State(){
        for(int i=0;i<6;i++){
            gl.glActiveTexture(GL_TEXTURE0+i); glBindTexture(GL_TEXTURE_2D,textures[i]); gl.glBindSampler(i,samplers[i]);
        }
        gl.glActiveTexture(active); gl.glUseProgram(program); gl.glBindVertexArray(vao);
        gl.glBindFramebuffer(0x8CA9,draw); gl.glBindFramebuffer(0x8CA8,read);
        gl.glBindRenderbuffer(GL_RENDERBUFFER,render); gl.glBindBuffer(0x88EC,pbo);
        for(int i=0;i<4;i++) glPixelStorei(pack[i],unpack[i]);
        glViewport(viewport[0],viewport[1],viewport[2],viewport[3]);
        glScissor(scissor[0],scissor[1],scissor[2],scissor[3]);
        glColorMask(colors[0],colors[1],colors[2],colors[3]);glDepthFunc(depth);glDepthMask(mask);
        for(int i=0;i<7;i++) if(enabled[i]) glEnable(flags[i]);else glDisable(flags[i]);
    }
};
struct Map {
    int input_width=512,input_height=288,width=0,height=0,eye_w=0,eye_h=0;
    std::array<float,4> content_rect{};
#include "pcvr_limit.inc"
    bool prepare(const Dictionary& options) {
        Vector4 rect=options["rect"], trim=options["trim"];
        Vector2i src=options["size"], eye=options["eye"];
        Vector2i model=options["model"];
        width=src.x;height=src.y;eye_w=eye.x;eye_h=eye.y;
        input_width=model.x;input_height=model.y;
        if(width<1||height<1||eye_w<2||eye_h<2||eye_w>8192||eye_h>16384||
           input_width<2||input_height<2||input_width>2048||input_height>2048||
           !(rect.x>=0 && rect.y>=0 && rect.z>0 && rect.w>0 && rect.x+rect.z<=1.00001 && rect.y+rect.w<=1.00001))
            throw std::invalid_argument("invalid depth size");
        std::array<float,4> crop{trim.x,trim.y,trim.z,trim.w}, content{rect.x,rect.y,rect.z,rect.w};
        bool fade=options["fade"];
        float exponent=quest::near_foreground_exponent(float(options["foreground"]));
        float plane=options["plane"];
        const auto shares=quest::eye_shares(int(options.get("eyes",0)));
        bool changed = (shares!=eyes || content_rect!=content || depth_trim!=crop || fade!=edge_fade || exponent!=foreground_exponent ||
            width!=old_width || height!=old_height);
        old_width=width;old_height=height;
        content_rect=content;depth_trim=crop;edge_fade=fade;edge_plane=plane;eyes=shares;
        near_limit_shift=options["shift"];view_turns=int(options["turns"])&3;
        foreground_exponent=exponent;
        foreground_table=quest::near_foreground_table(exponent,plane);
        return changed;
    }
    int old_width=0,old_height=0;
    bool curved_already=false; // limit_depth has been over this map with "curved" set
};
struct Bridge : Api,Map {
    HGLRC context=wglGetCurrentContext();
    GLuint fbo=0,vao=0;
    struct Slot {
        GLuint tex, warp, matte;
        std::vector<unsigned char> near;
        GLuint source() const {return tex;}
    };
    void pair_size(const Slot&,int& w,int& h) const {w=eye_w;h=eye_h;}
    void image(GLuint& id,int w,int h,GLenum format=GL_RGBA8){
        glGenTextures(1,&id);glBindTexture(GL_TEXTURE_2D,id);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
        glTexImage2D(GL_TEXTURE_2D,0,format,w,h,0,format==GL_R8?GL_RED:GL_RGBA,GL_UNSIGNED_BYTE,nullptr);
    }
    GLuint program(const char* fs) {
        GLuint id=glCreateProgram();
        char reason[1024]={};GLint ok=0;
        for(GLenum type : {0x8B31,0x8B30}){
            auto body=type==0x8B31?vertex:fs;
            GLuint sh=glCreateShader(type);glShaderSource(sh,1,&body,nullptr);glCompileShader(sh);
            glGetShaderiv(sh,0x8B81,&ok);
            if(!ok){
                glGetShaderInfoLog(sh,sizeof reason,nullptr,reason);glDeleteShader(sh);glDeleteProgram(id);
                throw std::runtime_error(reason);
            }
            glAttachShader(id,sh);glDeleteShader(sh);
        }
        glLinkProgram(id);glGetProgramiv(id,0x8B82,&ok);
        if(!ok){glGetProgramInfoLog(id,sizeof reason,nullptr,reason);glDeleteProgram(id);throw std::runtime_error(reason);}
        return id;
    }
#include "pcvr_pair.inc"
    ~Bridge(){
        if (!context || context!=wglGetCurrentContext()) return;
        for(auto p:{ease_window_2d,ease_frame_2d,ease_edges_2d,ease_lift_prog,ease_down_prog,ease_across_prog,ease_reach_prog})
            if(p) glDeleteProgram(p);
        for(auto t:{ease_raw,ease_window,ease_lifted,ease_down,ease_across,ease_highs}) if(t) glDeleteTextures(1,&t);
        glDeleteFramebuffers(1,&ease_fbo); glDeleteFramebuffers(1,&fbo);
        glDeleteRenderbuffers(1,&ease_mark);glDeleteVertexArrays(1,&vao);
    }
};
}
struct PcvrStorage::Fill : pcvr_gl::Bridge {};
void PcvrStorage::release_pair(){fill.reset();}
static std::vector<unsigned char> pcvr_map(const PackedByteArray& raw, int w, int h){
    if(raw.size()!=2*w*h) throw std::invalid_argument("invalid depth plane");
    return {raw.ptr(),raw.ptr()+raw.size()};
}
PackedByteArray PcvrStorage::limit_depth(PackedByteArray raw,Dictionary params){
    try {
        pcvr_gl::Map map;
        map.prepare(params);
        auto near_map=pcvr_map(raw,map.input_width,map.input_height);
        auto result=bool(params.get("curved",false)) ? map.curved_near(near_map) : map.limited_near(near_map);
        memcpy(raw.ptrw(),result.data(),result.size());
        return raw;
    } catch(const std::exception& e){UtilityFunctions::push_warning("Depth: ",String::utf8(e.what()));return {};}
}
bool PcvrStorage::layered_pair(int64_t src,int64_t dest,PackedByteArray raw,Dictionary params){
    if(!wglGetCurrentContext() || src==dest || !src || !dest) return false;
    try {
        if(fill && fill->context!=wglGetCurrentContext())fill.reset();
        if(!fill)fill=std::make_shared<Fill>();
        auto& f=*fill;
        if(f.prepare(params)) f.ease_near.clear();
        f.curved_already=params.get("curved",false);
        if(!glIsTexture(GLuint(src))||!glIsTexture(GLuint(dest)))return false;
        pcvr_gl::State state(f);
        if(!f.fbo){f.glGenFramebuffers(1,&f.fbo);f.glGenVertexArrays(1,&f.vao);}
        const int64_t matte=params.get("matte",0);
        if(matte && (matte==dest || matte<0 || matte>UINT32_MAX || !glIsTexture(GLuint(matte))))return false;
        Fill::Slot slot{GLuint(src),GLuint(dest),GLuint(matte),pcvr_map(raw,f.input_width,f.input_height)};
        f.ease_pair(slot,f.near_limit_shift,f.edge_plane,f.view_turns);
        return true;
    } catch(const std::exception& e){
        release_pair(); UtilityFunctions::push_warning("Layered fill: ",String::utf8(e.what()));return false;
    }
}

#pragma pop_macro("near")
#pragma pop_macro("far")
