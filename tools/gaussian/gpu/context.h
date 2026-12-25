// Isolated GL test, no game, OpenXR session or headset display surface.
// Windows uses the GLES signatures from the NDK, loaded from the desktop driver.
#pragma once
#include <cstdio>
#include <stdexcept>
#include <string>
inline void require(bool ok,const std::string& error) { if (!ok) throw std::runtime_error(error); }
#ifdef _WIN32
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#define GL_GLES_PROTOTYPES 0
#include <GLES3/gl31.h>
#define GL_FUNCTIONS(X) \
    X(CreateProgram) X(CreateShader) X(ShaderSource) X(CompileShader) X(GetShaderiv) X(GetShaderInfoLog) \
    X(AttachShader) X(DeleteShader) X(LinkProgram) X(GetProgramiv) X(GetProgramInfoLog) X(UseProgram) \
    X(GetUniformLocation) X(Uniform1ui) X(Uniform4f) X(Uniform2fv) X(GetMultisamplefv) X(GetIntegerv) \
    X(GenBuffers) X(BindBuffer) X(BufferData) X(BindBufferBase) X(MapBufferRange) X(UnmapBuffer) \
    X(GenFramebuffers) X(BindFramebuffer) X(GenRenderbuffers) X(BindRenderbuffer) X(RenderbufferStorageMultisample) \
    X(FramebufferRenderbuffer) X(CheckFramebufferStatus) X(BlitFramebuffer) X(GetString) X(GetError) \
    X(Viewport) X(Enable) X(Disable) X(BlendFuncSeparate) X(Clear) X(DrawElementsInstanced) X(Finish) \
    X(DispatchCompute) X(MemoryBarrier) X(ReadPixels) X(DeleteBuffers) X(DeleteProgram)
#include "gl_functions.h"
struct Context {
    HWND window=CreateWindowA("STATIC","",WS_POPUP,0,0,16,16,nullptr,nullptr,GetModuleHandle(nullptr),nullptr);
    HDC dc=GetDC(window);
    HGLRC context=nullptr;
    Context() {
        PIXELFORMATDESCRIPTOR p{};
        p.nSize=sizeof(p); p.nVersion=1; p.dwFlags=PFD_DRAW_TO_WINDOW|PFD_SUPPORT_OPENGL;
        p.iPixelType=PFD_TYPE_RGBA; p.cColorBits=32;
        require(window && dc && SetPixelFormat(dc,ChoosePixelFormat(dc,&p),&p),"pixel format");
        context=wglCreateContext(dc);
        require(context && wglMakeCurrent(dc,context),"desktop GL");
        HMODULE lib=GetModuleHandleA("opengl32.dll");
#define RESOLVE(x) { auto addr=wglGetProcAddress("gl" #x); if (!addr) addr=GetProcAddress(lib,"gl" #x); \
        require(addr!=nullptr,"gl" #x); gl##x=reinterpret_cast<decltype(gl##x)>(addr); }
        GL_FUNCTIONS(RESOLVE)
#undef RESOLVE
    }
    ~Context() {
        wglMakeCurrent(nullptr,nullptr); wglDeleteContext(context); ReleaseDC(window,dc); DestroyWindow(window);
    }
};
constexpr auto version="#version 430 core\n";
#else
// Same pbuffer setup as tools/fill_bench/bench.cpp.
#include <EGL/egl.h>
#include <GLES3/gl31.h>
struct Context {
    EGLDisplay display=eglGetDisplay(EGL_DEFAULT_DISPLAY);
    EGLSurface surface;
    EGLContext context;
    Context() {
        require(eglInitialize(display,nullptr,nullptr),"EGL initialize");
        EGLConfig config;
        EGLint count=0;
        EGLint options[]={EGL_RENDERABLE_TYPE,EGL_OPENGL_ES3_BIT,EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,
                         EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_NONE};
        require(eglChooseConfig(display,options,&config,1,&count) && count,"EGL config");
        EGLint size[]={EGL_WIDTH,16,EGL_HEIGHT,16,EGL_NONE};
        surface=eglCreatePbufferSurface(display,config,size);
        EGLint attr[]={EGL_CONTEXT_CLIENT_VERSION,3,EGL_NONE};
        context=eglCreateContext(display,config,EGL_NO_CONTEXT,attr);
        require(surface!=EGL_NO_SURFACE && context!=EGL_NO_CONTEXT &&
                eglMakeCurrent(display,surface,surface,context),"ES context");
    }
    ~Context() {
        eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
        eglDestroyContext(display,context); eglDestroySurface(display,surface); eglTerminate(display);
    }
};
constexpr auto version="#version 310 es\nprecision highp float;\nprecision highp int;\n";
#endif

inline void checkGL(const char* stage) {
    GLenum e=glGetError();
    if (e!=GL_NO_ERROR) throw std::runtime_error(std::string(stage)+" GL error "+std::to_string(e));
}
inline GLuint program(const std::string& code,const std::string& frag={}) {
    const GLuint p=glCreateProgram();
    auto add=[&](GLenum type,const std::string& body) {
        GLuint s=glCreateShader(type);
        std::string src=version+body;
        const char* text=src.c_str();
        glShaderSource(s,1,&text,nullptr);
        glCompileShader(s);
        GLint ok=0;
        glGetShaderiv(s,GL_COMPILE_STATUS,&ok);
        if (!ok) {
            char log[4096]{};
            glGetShaderInfoLog(s,sizeof(log),nullptr,log);
            throw std::runtime_error(std::string(log)+"\n"+body.substr(0,150));
        }
        glAttachShader(p,s); glDeleteShader(s);
    };
    add(frag.empty()?GL_COMPUTE_SHADER:GL_VERTEX_SHADER,code);
    if (!frag.empty()) add(GL_FRAGMENT_SHADER,frag);
    glLinkProgram(p);
    GLint ok=0; glGetProgramiv(p,GL_LINK_STATUS,&ok);
    if (!ok) {
        char log[4096]{};
        glGetProgramInfoLog(p,sizeof(log),nullptr,log);
        throw std::runtime_error(log);
    }
    return p;
}
