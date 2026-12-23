#pragma once
// Both lens pictures into one equirectangular frame, in a single pass on the current context.
#include "insv_lens.h"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <GLES2/gl2ext.h>
#include <android/hardware_buffer.h>
#include <android/log.h>

namespace quest::insv {
class Stitcher {
    static constexpr const char* kVertex = R"(#version 300 es
uniform bool flip;
out highp vec2 at;
void main() {
    vec2 p = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
    at = vec2(p.x, flip ? 1.0 - p.y : p.y);
    gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
})";
    // The seam is the first lens's 90 degree ring, 3 degrees wide. Outside it only one picture is read.
    static constexpr const char* kFragment = R"(#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
precision highp float;
uniform samplerExternalOES first, second;
uniform mat3 view, turn[2];
uniform vec2 focal[2], centre[2], area[2];
uniform vec4 k[2], part[2], inside[2];
uniform float xi[2], radius[2];
uniform bool pair;
in vec2 at;
out vec4 colour;
vec2 place(int n, vec3 v) {
    vec3 d = turn[n] * v;
    vec2 p;
    if (radius[n] > 0.0) p = centre[n] + radius[n] * acos(clamp(d.z, -1.0, 1.0)) / max(length(d.xy), 1e-6) * d.xy;
    else {
        vec2 q = d.xy / (d.z + xi[n]);
        float r = dot(q, q);
        p = centre[n] + focal[n] * (1.0 + r * (k[n].x + r * (k[n].y + r * (k[n].z + r * k[n].w)))) * q;
    }
    return clamp(p * part[n].xy + part[n].zw, inside[n].xy, inside[n].zw) * area[n];
}
void main() {
    float longitude = (at.x * 2.0 - 1.0) * 3.14159265359, latitude = (0.5 - at.y) * 3.14159265359;
    float level = cos(latitude);
    vec3 v = view * vec3(level * sin(longitude), -sin(latitude), level * cos(longitude));
    float front = pair ? smoothstep(-0.0261769, 0.0261769, v.z) : step(0.0, v.z);
    vec3 sum = vec3(0.0);
    if (front > 0.0) sum += front * texture(first, place(0, v)).rgb;
    if (front < 1.0 && pair) sum += (1.0 - front) * texture(second, place(1, v)).rgb;
    colour = vec4(sum, 1.0);
})";
    PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client = nullptr;
    PFNEGLCREATEIMAGEKHRPROC create = nullptr;
    PFNEGLDESTROYIMAGEKHRPROC destroy = nullptr;
    PFNGLEGLIMAGETARGETTEXTURE2DOESPROC target = nullptr;
    GLuint program = 0, textures[2] = {};
    bool refused = false;

    bool ready() {
        if (program) return true;
        if (refused) return false;
        refused = true;
        client = reinterpret_cast<decltype(client)>(eglGetProcAddress("eglGetNativeClientBufferANDROID"));
        create = reinterpret_cast<decltype(create)>(eglGetProcAddress("eglCreateImageKHR"));
        destroy = reinterpret_cast<decltype(destroy)>(eglGetProcAddress("eglDestroyImageKHR"));
        target = reinterpret_cast<decltype(target)>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));
        if (!client || !create || !destroy || !target) return false;
        const GLuint built = glCreateProgram();
        for (const GLenum type : {GL_VERTEX_SHADER, GL_FRAGMENT_SHADER}) {
            const GLuint shader = glCreateShader(type);
            const char* code = type == GL_VERTEX_SHADER ? kVertex : kFragment;
            glShaderSource(shader, 1, &code, nullptr);
            glCompileShader(shader);
            GLint ok = 0;
            glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
            if (!ok) {
                char text[1024]{};
                glGetShaderInfoLog(shader, sizeof(text), nullptr, text);
                __android_log_print(ANDROID_LOG_ERROR, "QuestInsv", "Stitch shader: %s", text);
            }
            glAttachShader(built, shader);
            glDeleteShader(shader);
        }
        glLinkProgram(built);
        GLint linked = 0;
        glGetProgramiv(built, GL_LINK_STATUS, &linked);
        if (!linked) { glDeleteProgram(built); return false; }
        program = built;
        glGenTextures(2, textures);
        refused = false;
        return true;
    }
public:
    struct Source { AHardwareBuffer* buffer; int width, height; }; // the visible size of the decoded picture
    // `half`: both lenses are in `first`, side by side; -1 no, 0 the first lens on the left, 1 on the right.
    // Without `second` its side of the sphere stays black. Finishes its reads of the buffers before returning.
    bool draw(const LensNumbers lens[2], const Matrix& view, const Source& first, const Source* second, int half,
              GLuint framebuffer, int width, int height, bool flip) {
        while (glGetError() != GL_NO_ERROR) {}
        if (!first.buffer || !ready()) return false;
        const Source* sources[2] = {&first, half >= 0 ? nullptr : second};
        EGLImageKHR images[2] = {EGL_NO_IMAGE_KHR, EGL_NO_IMAGE_KHR};
        glUseProgram(program);
        auto at = [this](const char* name) { return glGetUniformLocation(program, name); };
        float area[4], part[8], inside[8], focal[4], centre[4], k[8], xi[2], radius[2], turn[18];
        bool ok = true;
        for (int n = 0; n < 2; ++n) {
            const Source& source = sources[n] ? *sources[n] : first;
            AHardwareBuffer_Desc desc{};
            AHardwareBuffer_describe(source.buffer, &desc);
            area[n * 2] = desc.width ? static_cast<float>(source.width) / desc.width : 1;
            area[n * 2 + 1] = desc.height ? static_cast<float>(source.height) / desc.height : 1;
            const float columns = half >= 0 ? 0.5f : 1.0f, left = half >= 0 && half != n ? 0.5f : 0.0f;
            const float x = 0.5f / std::max(source.width, 1), y = 0.5f / std::max(source.height, 1);
            const float p[4] = {columns, 1, left, 0}, limits[4] = {left + x, y, left + columns - x, 1 - y};
            std::copy(p, p + 4, part + n * 4); std::copy(limits, limits + 4, inside + n * 4);
            std::copy(lens[n].focal, lens[n].focal + 2, focal + n * 2); std::copy(lens[n].centre, lens[n].centre + 2, centre + n * 2);
            std::copy(lens[n].k, lens[n].k + 4, k + n * 4); std::copy(lens[n].turn, lens[n].turn + 9, turn + n * 9);
            xi[n] = lens[n].xi; radius[n] = lens[n].radius;
            glActiveTexture(GL_TEXTURE0 + n);
            if (sources[n]) {
                const EGLint attributes[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
                images[n] = create(eglGetCurrentDisplay(), EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, client(source.buffer), attributes);
                if (images[n] == EGL_NO_IMAGE_KHR) { ok = false; break; }
                glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[n]);
                target(GL_TEXTURE_EXTERNAL_OES, images[n]);
            } else glBindTexture(GL_TEXTURE_EXTERNAL_OES, textures[0]);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        }
        if (ok) {
            float rows[9];
            for (int i = 0; i < 9; ++i) rows[i] = static_cast<float>(view.m[i]);
            glUniform1i(at("first"), 0); glUniform1i(at("second"), 1);
            glUniform1i(at("flip"), flip); glUniform1i(at("pair"), half >= 0 || second);
            glUniformMatrix3fv(at("view"), 1, GL_TRUE, rows); glUniformMatrix3fv(at("turn"), 2, GL_TRUE, turn);
            glUniform2fv(at("focal"), 2, focal); glUniform2fv(at("centre"), 2, centre); glUniform2fv(at("area"), 2, area);
            glUniform4fv(at("k"), 2, k); glUniform4fv(at("part"), 2, part); glUniform4fv(at("inside"), 2, inside);
            glUniform1fv(at("xi"), 2, xi); glUniform1fv(at("radius"), 2, radius);
            glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
            glViewport(0, 0, width, height);
            glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE);
            // In bands: one long draw kept the compositor of a PICO 4 off the GPU past its refresh.
            glEnable(GL_SCISSOR_TEST);
            constexpr int kBands = 6;
            for (int band = 0; band < kBands; ++band) {
                const int top = height * band / kBands, bottom = height * (band + 1) / kBands;
                glScissor(0, top, width, bottom - top);
                glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
                glFlush();
            }
            glDisable(GL_SCISSOR_TEST);
            glFinish();
        }
        for (int n = 1; n >= 0; --n) {
            glActiveTexture(GL_TEXTURE0 + n);
            glBindTexture(GL_TEXTURE_EXTERNAL_OES, 0);
            if (images[n] != EGL_NO_IMAGE_KHR) destroy(eglGetCurrentDisplay(), images[n]);
        }
        glUseProgram(0);
        return glGetError() == GL_NO_ERROR && ok;
    }
    void release() {
        if (program) { glDeleteProgram(program); glDeleteTextures(2, textures); }
        program = 0; refused = false;
    }
};
} // namespace quest::insv
