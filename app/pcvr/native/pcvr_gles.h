// The OpenGL ES, EGL and Android names the headset's picture code uses, on the desktop GL
// context Godot owns. Included by pcvr_picture.cpp only: the function pointers are its own.
#pragma once
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <gl/GL.h>
#include <cstdint>
#include <cstdio>
#include <regex>
#include <string>
#undef near
#undef far
#pragma comment(lib, "opengl32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "user32.lib")

using GLchar = char;
using GLuint64 = uint64_t;
using jlong = int64_t;

enum : GLenum {
    GL_TEXTURE0 = 0x84C0, GL_TEXTURE1, GL_TEXTURE2, GL_TEXTURE3, GL_TEXTURE4,
    GL_ACTIVE_TEXTURE = 0x84E0, GL_CLAMP_TO_EDGE = 0x812F, GL_SAMPLER_BINDING = 0x8919,
    GL_FRAMEBUFFER = 0x8D40, GL_READ_FRAMEBUFFER = 0x8CA8, GL_DRAW_FRAMEBUFFER = 0x8CA9,
    GL_DRAW_FRAMEBUFFER_BINDING = 0x8CA6, GL_READ_FRAMEBUFFER_BINDING = 0x8CAA,
    GL_COLOR_ATTACHMENT0 = 0x8CE0, GL_FRAMEBUFFER_COMPLETE = 0x8CD5,
    GL_VERTEX_SHADER = 0x8B31, GL_FRAGMENT_SHADER = 0x8B30, GL_COMPILE_STATUS = 0x8B81, GL_LINK_STATUS = 0x8B82,
    GL_CURRENT_PROGRAM = 0x8B8D, GL_VERTEX_ARRAY_BINDING = 0x85B5,
    GL_QUERY_RESULT = 0x8866, GL_QUERY_RESULT_AVAILABLE = 0x8867,
    GL_RGBA16F = 0x881A, GL_R16F = 0x822D, GL_SRGB8_ALPHA8 = 0x8C43, GL_FRAMEBUFFER_SRGB = 0x8DB9,
    GL_TEXTURE_2D_ARRAY = 0x8C1A, GL_TEXTURE_BINDING_2D_ARRAY = 0x8C1D,
    // The shared code tests for decoder images, which this context never has.
    GL_TEXTURE_EXTERNAL_OES = 0x8D65,
};

#define PCVR_GL(X) \
    X(void, glActiveTexture, (GLenum)) \
    X(void, glAttachShader, (GLuint, GLuint)) \
    X(void, glBeginQuery, (GLenum, GLuint)) \
    X(void, glBindFramebuffer, (GLenum, GLuint)) \
    X(void, glBindSampler, (GLuint, GLuint)) \
    X(void, glBlitFramebuffer, (GLint, GLint, GLint, GLint, GLint, GLint, GLint, GLint, GLbitfield, GLenum)) \
    X(GLenum, glCheckFramebufferStatus, (GLenum)) \
    X(void, glCompileShader, (GLuint)) \
    X(GLuint, glCreateProgram, ()) \
    X(GLuint, glCreateShader, (GLenum)) \
    X(void, glDeleteFramebuffers, (GLsizei, const GLuint*)) \
    X(void, glDeleteProgram, (GLuint)) \
    X(void, glDeleteQueries, (GLsizei, const GLuint*)) \
    X(void, glDeleteShader, (GLuint)) \
    X(void, glDeleteVertexArrays, (GLsizei, const GLuint*)) \
    X(void, glEndQuery, (GLenum)) \
    X(void, glFramebufferTexture2D, (GLenum, GLenum, GLenum, GLuint, GLint)) \
    X(void, glFramebufferTextureLayer, (GLenum, GLenum, GLuint, GLint, GLint)) \
    X(void, glGenFramebuffers, (GLsizei, GLuint*)) \
    X(void, glGenQueries, (GLsizei, GLuint*)) \
    X(void, glGenVertexArrays, (GLsizei, GLuint*)) \
    X(void, glGenerateMipmap, (GLenum)) \
    X(void, glGetProgramiv, (GLuint, GLenum, GLint*)) \
    X(void, glGetQueryObjectui64v, (GLuint, GLenum, GLuint64*)) \
    X(void, glGetQueryObjectuiv, (GLuint, GLenum, GLuint*)) \
    X(void, glGetShaderInfoLog, (GLuint, GLsizei, GLsizei*, GLchar*)) \
    X(void, glGetShaderiv, (GLuint, GLenum, GLint*)) \
    X(GLint, glGetUniformLocation, (GLuint, const GLchar*)) \
    X(void, glLinkProgram, (GLuint)) \
    X(void, glUniform1f, (GLint, GLfloat)) \
    X(void, glUniform1i, (GLint, GLint)) \
    X(void, glUniform2f, (GLint, GLfloat, GLfloat)) \
    X(void, glUniform3f, (GLint, GLfloat, GLfloat, GLfloat)) \
    X(void, glUseProgram, (GLuint))

namespace {
#define X(type, name, args) type (APIENTRY* name) args = nullptr;
PCVR_GL(X)
#undef X
void (APIENTRY* pc_glShaderSource)(GLuint, GLsizei, const GLchar* const*, const GLint*) = nullptr;
void (APIENTRY* pc_glBindVertexArray)(GLuint) = nullptr;
// Newer than the 3.3 Godot asks for, or an ES only call: each has a way without it.
void (APIENTRY* pc_glTexStorage2D)(GLenum, GLsizei, GLenum, GLsizei, GLsizei) = nullptr;
void (APIENTRY* glCopyImageSubData)(GLuint, GLenum, GLint, GLint, GLint, GLint, GLuint, GLenum, GLint, GLint, GLint, GLint, GLsizei, GLsizei, GLsizei) = nullptr;
HGLRC (WINAPI* pc_wglCreateContextAttribs)(HDC, HGLRC, const int*) = nullptr;
HGLRC gl_context = nullptr;
// A core context draws nothing without a vertex array of its own. Not shared between contexts.
GLuint empty_array = 0;

bool load_gl() {
    const HGLRC current = wglGetCurrentContext();
    if (!current) return false;
    if (current == gl_context) return empty_array != 0;
    gl_context = nullptr; empty_array = 0;
    bool whole = true;
    const auto get = [&](auto& into, const char* name, bool needed = true) {
        const PROC address = wglGetProcAddress(name);
        const auto value = reinterpret_cast<intptr_t>(address);
        into = value > 3 || value < -1 ? reinterpret_cast<std::remove_reference_t<decltype(into)>>(address) : nullptr;
        if (needed && !into) whole = false;
    };
#define X(type, name, args) get(name, #name);
    PCVR_GL(X)
#undef X
    get(pc_glShaderSource, "glShaderSource");
    get(pc_glBindVertexArray, "glBindVertexArray");
    get(pc_glTexStorage2D, "glTexStorage2D", false);
    get(glCopyImageSubData, "glCopyImageSubData", false);
    get(pc_wglCreateContextAttribs, "wglCreateContextAttribsARB", false);
    if (!whole) return false;
    glGenVertexArrays(1, &empty_array);
    gl_context = current;
    return empty_array != 0;
}

void glBindVertexArray(GLuint array) { pc_glBindVertexArray(array ? array : empty_array); }

void glInvalidateFramebuffer(GLenum, GLsizei, const GLenum*) {} // a hint for tiled GPUs

void glTexStorage2D(GLenum target, GLsizei levels, GLenum format, GLsizei width, GLsizei height) {
    if (pc_glTexStorage2D) { pc_glTexStorage2D(target, levels, format, width, height); return; }
    const GLenum layout = format == GL_R16F ? GL_RED : GL_RGBA;
    const GLenum type = format == GL_R16F || format == GL_RGBA16F ? GL_FLOAT : GL_UNSIGNED_BYTE;
    glTexParameteri(target, 0x813D, levels - 1); // GL_TEXTURE_MAX_LEVEL
    for (int level = 0; level < levels; ++level)
        glTexImage2D(target, level, static_cast<GLint>(format), width >> level > 0 ? width >> level : 1,
                     height >> level > 0 ? height >> level : 1, 0, layout, type, nullptr);
}

// The shaders are ES 3.0 ones. 3.3's language has all they use; only the header and precisions differ.
void glShaderSource(GLuint shader, GLsizei, const GLchar* const* source, const GLint*) {
    std::string text = *source;
    const std::string es = "#version 300 es";
    if (text.compare(0, es.size(), es) == 0) text.replace(0, es.size(), "#version 330 core");
    static const std::regex statement(R"(\bprecision\s+\w+\s+\w+\s*;)"), qualifier(R"(\b(highp|mediump|lowp)\s+)");
    text = std::regex_replace(std::regex_replace(text, statement, ""), qualifier, "");
    const GLchar* out = text.c_str();
    pc_glShaderSource(shader, 1, &out, nullptr);
}

// The extension string is not there in a core context. What is asked of it is core in 3.3.
const GLubyte* pcvr_gl_string(GLenum name) {
    return name == GL_EXTENSIONS ? reinterpret_cast<const GLubyte*>("GL_EXT_color_buffer_half_float") : glGetString(name);
}
#define glGetString pcvr_gl_string

constexpr int ANDROID_LOG_WARN = 5;
void __android_log_write(int, const char* tag, const char* text) { std::fprintf(stderr, "%s: %s\n", tag, text); }

// EGL, for the thread that links Anime4K's networks: a context sharing Godot's, on a window never shown.
using EGLBoolean = bool; using EGLint = int; using EGLConfig = int;
using EGLDisplay = HDC; using EGLContext = HGLRC; using EGLSurface = HWND;
constexpr EGLDisplay EGL_NO_DISPLAY = nullptr;
constexpr EGLContext EGL_NO_CONTEXT = nullptr;
constexpr EGLSurface EGL_NO_SURFACE = nullptr;
enum : EGLint { EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL_RED_SIZE, EGL_GREEN_SIZE,
    EGL_BLUE_SIZE, EGL_NONE, EGL_WIDTH, EGL_HEIGHT, EGL_CONTEXT_CLIENT_VERSION, EGL_OPENGL_ES_API };

EGLDisplay eglGetCurrentDisplay() { return wglGetCurrentDC(); }
EGLContext eglGetCurrentContext() { return wglGetCurrentContext(); }
EGLBoolean eglBindAPI(EGLint) { return pc_wglCreateContextAttribs != nullptr; }
EGLBoolean eglChooseConfig(EGLDisplay display, const EGLint*, EGLConfig* config, EGLint, EGLint* count) {
    *config = GetPixelFormat(display);
    *count = *config > 0;
    return *config > 0;
}
EGLSurface eglCreatePbufferSurface(EGLDisplay display, EGLConfig config, const EGLint*) {
    const HWND window = CreateWindowExW(0, L"STATIC", L"", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    PIXELFORMATDESCRIPTOR format{};
    if (window && DescribePixelFormat(display, config, sizeof format, &format) && SetPixelFormat(GetDC(window), config, &format)) return window;
    std::fprintf(stderr, "PCVR linking window: error %lx\n", GetLastError());
    if (window) DestroyWindow(window);
    return nullptr;
}
// Drivers refuse to share a context that is current on another thread. So the drawing thread makes the
// linking thread's context, before that thread starts.
EGLContext linking_context = EGL_NO_CONTEXT;
void prepare_linking_context() {
    if (linking_context || !pc_wglCreateContextAttribs) return;
    const int attributes[] = {0x2091, 3, 0x2092, 3, 0x9126, 1, 0}; // 3.3, core
    linking_context = pc_wglCreateContextAttribs(wglGetCurrentDC(), wglGetCurrentContext(), attributes);
    if (!linking_context) std::fprintf(stderr, "PCVR linking context: error %lx\n", GetLastError());
}
EGLContext eglCreateContext(EGLDisplay, EGLConfig, EGLContext, const EGLint*) {
    const EGLContext made = linking_context;
    linking_context = EGL_NO_CONTEXT;
    return made;
}
EGLBoolean eglMakeCurrent(EGLDisplay, EGLSurface surface, EGLSurface, EGLContext context) {
    const bool ok = wglMakeCurrent(surface ? GetDC(surface) : nullptr, context) != 0;
    if (!ok && context) std::fprintf(stderr, "PCVR linking thread: error %lx\n", GetLastError());
    return ok;
}
void eglDestroyContext(EGLDisplay, EGLContext context) { wglDeleteContext(context); }
void eglDestroySurface(EGLDisplay, EGLSurface surface) { DestroyWindow(surface); }
}
