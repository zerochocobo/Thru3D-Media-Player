// Device probe (research/mvhevc_probe, debug.vrpp.mvhevc.hw): both views of a Qualcomm MV-HEVC
// decoder image, drawn side by side into an RGBA target.
//
// c2.qti.mvhevc.decoder returns one buffer per access unit whose gralloc handle is two ordinary
// Qualcomm handles back to back: fds {picture 0, metadata 0, picture 1, metadata 1} and each view's
// own ints. The public buffer is view 0. View 1 becomes a buffer of its own by importing a two-fd
// handle through AHardwareBuffer_createFromHandle (platform symbol of libnativewindow); GLES then
// samples either one as an external image, UBWC and 10-bit formats included (Quest 3, 2026-12-16).
#pragma once
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2ext.h>
#include <GLES3/gl3.h>
#include <android/hardware_buffer.h>
#include <dlfcn.h>
#include <cstring>

namespace quest {

struct MvhevcHandle { int version, numFds, numInts; int data[0]; };

inline const MvhevcHandle* mvhevc_handle(AHardwareBuffer* buffer) {
    using Get = const MvhevcHandle* (*)(const AHardwareBuffer*);
    static const Get get = reinterpret_cast<Get>(dlsym(RTLD_DEFAULT, "AHardwareBuffer_getNativeHandle"));
    return get && buffer ? get(buffer) : nullptr;
}

// 2 for a decoder image that carries a second view, otherwise 1.
inline int mvhevc_view_count(AHardwareBuffer* buffer) {
    const MvhevcHandle* handle = mvhevc_handle(buffer);
    return handle && handle->numFds == 4 && handle->numInts > 0 && handle->numInts % 2 == 0 && handle->numInts <= 128 ? 2 : 1;
}

// The second view as its own buffer (caller releases), or null.
inline AHardwareBuffer* mvhevc_second_view(AHardwareBuffer* buffer) {
    using Create = int (*)(const AHardwareBuffer_Desc*, const void*, int32_t, AHardwareBuffer**);
    static const Create create = reinterpret_cast<Create>(dlsym(RTLD_DEFAULT, "AHardwareBuffer_createFromHandle"));
    if (!create || mvhevc_view_count(buffer) != 2) return nullptr;
    const MvhevcHandle* handle = mvhevc_handle(buffer);
    const int each = handle->numInts / 2;
    struct { int version, numFds, numInts; int data[2 + 64]; } copy{};
    copy.version = handle->version; copy.numFds = 2; copy.numInts = each;
    copy.data[0] = handle->data[2]; copy.data[1] = handle->data[3];
    std::memcpy(copy.data + 2, handle->data + handle->numFds + each, static_cast<size_t>(each) * sizeof(int));
    AHardwareBuffer_Desc desc{};
    AHardwareBuffer_describe(buffer, &desc);
    AHardwareBuffer* view = nullptr;
    constexpr int32_t kClone = 3; // AHARDWAREBUFFER_CREATE_FROM_HANDLE_METHOD_CLONE
    return create(&desc, &copy, kClone, &view) == 0 ? view : nullptr;
}

// Owned by the GL context current at first use.
class MvhevcViews {
public:
    // Draws `views` (1 or 2) pictures of `buffer` into `fbo` (out_width x out_height, row 0 = top),
    // each scaled from the top-left crop_width x crop_height of the buffer. Returns false, with
    // the reason in `error`, when a view cannot be imported or drawn. Finishes its GPU reads before
    // returning, so the caller may delete the decoder image at once.
    // `flip` turns the picture over for a window surface, whose row 0 is the bottom one.
    bool draw(AHardwareBuffer* buffer, int views, int crop_width, int crop_height, GLuint fbo, int out_width, int out_height,
              bool flip, const char** error) {
        if (!ready() ) { *error = "EGL image interop unavailable"; return false; }
        AHardwareBuffer_Desc desc{};
        AHardwareBuffer_describe(buffer, &desc);
        AHardwareBuffer* second = views == 2 ? mvhevc_second_view(buffer) : nullptr;
        if (views == 2 && !second) { *error = "second view import failed"; return false; }
        glBindFramebuffer(GL_FRAMEBUFFER, fbo);
        glDisable(GL_SCISSOR_TEST); glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE);
        glUseProgram(program_); glActiveTexture(GL_TEXTURE0);
        glUniform1i(flip_, flip ? 1 : 0);
        glUniform2f(scale_, desc.width ? static_cast<float>(crop_width) / desc.width : 1.0f,
                    desc.height ? static_cast<float>(crop_height) / desc.height : 1.0f);
        bool ok = true;
        EGLImageKHR images[2] = {EGL_NO_IMAGE_KHR, EGL_NO_IMAGE_KHR};
        for (int view = 0; view < views && ok; ++view) {
            const EGLint attributes[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
            EGLImageKHR image = create_(eglGetCurrentDisplay(), EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID,
                                        client_(view ? second : buffer), attributes);
            if (image == EGL_NO_IMAGE_KHR) { *error = view ? "second view EGLImage failed" : "base view EGLImage failed"; ok = false; break; }
            images[view] = image;
            glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures_[view]);
            target_(GL_TEXTURE_EXTERNAL_OES, image);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
            glViewport(view * out_width / views, 0, out_width / views, out_height);
            glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
        }
        // The images must outlive their draws: one finish before they and the decoder buffer go.
        glFinish();
        glBindTexture(GL_TEXTURE_EXTERNAL_OES, 0);
        for (EGLImageKHR image : images) if (image != EGL_NO_IMAGE_KHR) destroy_(eglGetCurrentDisplay(), image);
        if (ok && glGetError() != GL_NO_ERROR) { *error = "view draw failed"; ok = false; }
        glUseProgram(0);
        if (second) AHardwareBuffer_release(second);
        return ok;
    }

    // Its context is going away (still current): the next draw builds the program and textures again.
    void release() {
        if (program_) glDeleteProgram(program_);
        if (textures_[0] || textures_[1]) glDeleteTextures(2, textures_);
        program_ = 0; textures_[0] = textures_[1] = 0; scale_ = flip_ = -1; failed_ = false;
    }

private:
    bool ready() {
        if (program_) return true;
        if (failed_) return false;
        client_ = reinterpret_cast<PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC>(eglGetProcAddress("eglGetNativeClientBufferANDROID"));
        create_ = reinterpret_cast<PFNEGLCREATEIMAGEKHRPROC>(eglGetProcAddress("eglCreateImageKHR"));
        destroy_ = reinterpret_cast<PFNEGLDESTROYIMAGEKHRPROC>(eglGetProcAddress("eglDestroyImageKHR"));
        target_ = reinterpret_cast<PFNGLEGLIMAGETARGETTEXTURE2DOESPROC>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));
        const char* vertex = "#version 300 es\nuniform vec2 scale;uniform bool flip;out vec2 uv;void main(){"
            "vec2 p=vec2(float(gl_VertexID&1),float(gl_VertexID>>1));uv=vec2(p.x,flip?1.0-p.y:p.y)*scale;gl_Position=vec4(p*2.0-1.0,0.0,1.0);}";
        const char* fragment = "#version 300 es\n#extension GL_OES_EGL_image_external_essl3 : require\nprecision highp float;"
            "uniform samplerExternalOES image;in vec2 uv;out vec4 color;void main(){color=vec4(texture(image,uv).rgb,1.0);}";
        const GLuint v = glCreateShader(GL_VERTEX_SHADER), f = glCreateShader(GL_FRAGMENT_SHADER);
        glShaderSource(v, 1, &vertex, nullptr); glCompileShader(v);
        glShaderSource(f, 1, &fragment, nullptr); glCompileShader(f);
        const GLuint program = glCreateProgram();
        glAttachShader(program, v); glAttachShader(program, f); glLinkProgram(program);
        glDeleteShader(v); glDeleteShader(f);
        GLint linked = 0; glGetProgramiv(program, GL_LINK_STATUS, &linked);
        if (!linked || !client_ || !create_ || !destroy_ || !target_) { glDeleteProgram(program); failed_ = true; return false; }
        program_ = program; scale_ = glGetUniformLocation(program, "scale"); flip_ = glGetUniformLocation(program, "flip");
        glGenTextures(2, textures_);
        return true;
    }
    PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client_ = nullptr;
    PFNEGLCREATEIMAGEKHRPROC create_ = nullptr;
    PFNEGLDESTROYIMAGEKHRPROC destroy_ = nullptr;
    PFNGLEGLIMAGETARGETTEXTURE2DOESPROC target_ = nullptr;
    GLuint program_ = 0, textures_[2] = {0, 0};
    GLint scale_ = -1, flip_ = -1;
    bool failed_ = false;
};

} // namespace quest
