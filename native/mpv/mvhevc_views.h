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
#include <GLES3/gl3.h>
#include <GLES2/gl2ext.h>
#include <android/hardware_buffer.h>
#include <dlfcn.h>
#include <algorithm>
#include <cmath>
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

// Dolby Vision reshaping and colour matrices of one frame; the layout of AVQuestDoviView in
// native/mpv/dovi/quest_dovi_mediacodec.h (FFmpeg patch 0002), which parses them from the RPU.
struct MvhevcDovi {
    float pivots[3][7], range[3][2], coeffs[3][8][4], mmr[3][48][4];
    float nonlinear[9], offset[3], linear[9];
    float source_max_pq, source_min_pq;
};

// The metadata nearest to a presentation time, from the decoder's store; false when there is none.
inline bool mvhevc_dovi(int64_t pts_us, MvhevcDovi* out) {
    using Take = int (*)(int64_t, void*, int);
    static const Take take = [] {
        void* library = dlopen("libavcodec.so", RTLD_NOW);
        return reinterpret_cast<Take>(library ? dlsym(library, "av_quest_dovi_view") : nullptr);
    }();
    return take && take(pts_us, out, static_cast<int>(sizeof(MvhevcDovi))) == 1;
}

// Owned by the GL context current at first use.
class MvhevcViews {
public:
    // Draws `views` (1 or 2) pictures of `buffer` into `fbo` (out_width x out_height, row 0 = top),
    // each scaled from the top-left crop_width x crop_height of the buffer. Returns false, with
    // the reason in `error`, when a view cannot be imported or drawn. Finishes its GPU reads before
    // returning, so the caller may delete the decoder image at once.
    // `flip` turns the picture over for a window surface, whose row 0 is the bottom one.
    // With `dovi` the views are Dolby Vision IPT-PQ (Profile 20 on a headset whose Dolby decoder does
    // not take it): the decoder's own YUV is reshaped, converted and tone mapped to BT.709 SDR here.
    bool draw(AHardwareBuffer* buffer, int views, int crop_width, int crop_height, GLuint fbo, int out_width, int out_height,
              bool flip, const char** error, const MvhevcDovi* dovi = nullptr) {
        if (!ready() ) { *error = "EGL image interop unavailable"; return false; }
        if (dovi && !dovi_ready()) { *error = "Dolby Vision view shader unavailable"; return false; }
        AHardwareBuffer_Desc desc{};
        AHardwareBuffer_describe(buffer, &desc);
        AHardwareBuffer* second = views == 2 ? mvhevc_second_view(buffer) : nullptr;
        if (views == 2 && !second) { *error = "second view import failed"; return false; }
        glBindFramebuffer(GL_FRAMEBUFFER, fbo);
        glDisable(GL_SCISSOR_TEST); glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE);
        glUseProgram(dovi ? dovi_program_ : program_); glActiveTexture(GL_TEXTURE0);
        if (dovi) dovi_uniforms(dovi_program_, *dovi);
        glUniform1i(dovi ? dovi_flip_ : flip_, flip ? 1 : 0);
        glUniform2f(dovi ? dovi_scale_ : scale_, desc.width ? static_cast<float>(crop_width) / desc.width : 1.0f,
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
        if (dovi_program_) glDeleteProgram(dovi_program_);
        program_ = dovi_program_ = 0; textures_[0] = textures_[1] = 0; scale_ = flip_ = -1; failed_ = dovi_failed_ = false;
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
    static constexpr const char* kVertex = "#version 300 es\nuniform vec2 scale;uniform bool flip;out vec2 uv;void main(){"
        "vec2 p=vec2(float(gl_VertexID&1),float(gl_VertexID>>1));uv=vec2(p.x,flip?1.0-p.y:p.y)*scale;gl_Position=vec4(p*2.0-1.0,0.0,1.0);}";
    // libplacebo's Dolby Vision decode (pl_shader_dovi_reshape, then the IPT matrix, PQ and LMS to
    // BT.2020), followed by a Mobius roll-off from the source peak to SDR white at 100 nits
    // (203 came out at half the brightness of the Dolby decoder's own SDR picture on Quest 3).
    static constexpr const char* kDoviFragment = "#version 300 es\n#extension GL_OES_EGL_image_external_essl3 : require\n"
        "#extension GL_EXT_YUV_target : require\nprecision highp float;"
        "uniform __samplerExternal2DY2YEXT image;uniform float pivots[21];uniform vec2 range[3];uniform vec4 coeffs[24];"
        "uniform vec4 mmr[144];uniform mat3 nonlinear;uniform vec3 offset;uniform mat3 lms2rgb;uniform float peak;"
        "in vec2 uv;out vec4 color;void main(){"
        "vec3 sig=clamp(texture(image,uv).rgb,0.0,1.0);vec3 c;"
        "for(int n=0;n<3;n++){float s=sig[n];int piece=0;"
        "for(int i=0;i<7;i++)if(s>=pivots[n*7+i])piece=i+1;"
        "vec4 k=coeffs[n*8+piece];"
        "if(k.w==0.0){s=(k.z*s+k.y)*s+k.x;}else{int m=n*48+int(k.y);vec4 x;x.xyz=sig.xxy*sig.yzz;x.w=x.x*sig.z;"
        "s=k.x+dot(mmr[m].xyz,sig)+dot(mmr[m+1],x);"
        "if(k.w>=2.0){vec3 s2=sig*sig;vec4 x2=x*x;s+=dot(mmr[m+2].xyz,s2)+dot(mmr[m+3],x2);"
        "if(k.w>=3.0){s+=dot(mmr[m+4].xyz,s2*sig)+dot(mmr[m+5],x2*x);}}}"
        "c[n]=clamp(s,range[n].x,range[n].y);}"
        "c=nonlinear*(c-offset);"
        "c=pow(max(c,0.0),vec3(1.0/78.84375));c=max(c-vec3(0.8359375),0.0)/(vec3(18.8515625)-vec3(18.6875)*c);"
        "c=pow(c,vec3(1.0/0.1593017578125));"
        "c=lms2rgb*c*(10000.0/100.0);"
        "c=mat3(1.6605,-0.1246,-0.0182,-0.5876,1.1329,-0.1006,-0.0728,-0.0083,1.1187)*c;"
        "float m=max(max(c.r,c.g),max(c.b,1e-6));const float j=0.5;"
        "if(m>j&&peak>1.0){float a=-j*j*(peak-1.0)/(j*j-2.0*j+peak);float b=(j*j-2.0*j*peak+peak)/(peak-1.0);"
        "c*=((b*b+2.0*b*j+j*j)/(b-a)*(m+a)/(m+b))/m;}"
        "color=vec4(pow(clamp(c,0.0,1.0),vec3(1.0/2.2)),1.0);}";
    bool dovi_ready() {
        if (dovi_program_) return true;
        if (dovi_failed_) return false;
        const GLuint v = glCreateShader(GL_VERTEX_SHADER), f = glCreateShader(GL_FRAGMENT_SHADER);
        glShaderSource(v, 1, &kVertex, nullptr); glCompileShader(v);
        glShaderSource(f, 1, &kDoviFragment, nullptr); glCompileShader(f);
        const GLuint program = glCreateProgram();
        glAttachShader(program, v); glAttachShader(program, f); glLinkProgram(program);
        glDeleteShader(v); glDeleteShader(f);
        GLint linked = 0; glGetProgramiv(program, GL_LINK_STATUS, &linked);
        if (!linked) { glDeleteProgram(program); dovi_failed_ = true; return false; }
        dovi_program_ = program;
        dovi_scale_ = glGetUniformLocation(program, "scale"); dovi_flip_ = glGetUniformLocation(program, "flip");
        return true;
    }
public:
    static void dovi_uniforms(GLuint program, const MvhevcDovi& d) {
        auto at = [program](const char* name) { return glGetUniformLocation(program, name); };
        glUniform1fv(at("pivots"), 21, &d.pivots[0][0]);
        glUniform2fv(at("range"), 3, &d.range[0][0]);
        glUniform4fv(at("coeffs"), 24, &d.coeffs[0][0][0]);
        glUniform4fv(at("mmr"), 144, &d.mmr[0][0][0]);
        glUniformMatrix3fv(at("nonlinear"), 1, GL_TRUE, d.nonlinear); // row-major in the RPU
        glUniform3fv(at("offset"), 1, d.offset);
        // Dolby Vision gives BT.2020-referred HPE LMS; this is the inverse of that LMS matrix.
        static constexpr float kLms[9] = {3.06441879f, -2.16597676f, 0.10155818f, -0.65612108f, 1.78554118f, -0.12943749f,
                                          0.01736321f, -0.04725154f, 1.03004253f};
        float joined[9];
        for (int r = 0; r < 3; ++r) for (int c = 0; c < 3; ++c)
            joined[r * 3 + c] = kLms[r * 3] * d.linear[c] + kLms[r * 3 + 1] * d.linear[3 + c] + kLms[r * 3 + 2] * d.linear[6 + c];
        glUniformMatrix3fv(at("lms2rgb"), 1, GL_TRUE, joined);
        // Source peak in units of SDR white (100 nits), from the PQ code value; 1000 nits when absent.
        const float pq = d.source_max_pq > 0.1f && d.source_max_pq <= 1.0f ? d.source_max_pq : 0.7518f;
        const float p = std::pow(pq, 1.0f / 78.84375f);
        const float nits = 10000.0f * std::pow(std::max(p - 0.8359375f, 0.0f) / (18.8515625f - 18.6875f * p), 1.0f / 0.1593017578125f);
        glUniform1f(at("peak"), std::min(std::max(nits, 400.0f), 4000.0f) / 100.0f);
    }
private:
    GLuint dovi_program_ = 0; GLint dovi_scale_ = -1, dovi_flip_ = -1; bool dovi_failed_ = false;
    PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client_ = nullptr;
    PFNEGLCREATEIMAGEKHRPROC create_ = nullptr;
    PFNEGLDESTROYIMAGEKHRPROC destroy_ = nullptr;
    PFNGLEGLIMAGETARGETTEXTURE2DOESPROC target_ = nullptr;
    GLuint program_ = 0, textures_[2] = {0, 0};
    GLint scale_ = -1, flip_ = -1;
    bool failed_ = false;
};

} // namespace quest
