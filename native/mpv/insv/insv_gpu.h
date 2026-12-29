#pragma once
// Both lens pictures into one equirectangular frame, in a single pass on the current context.
#include "insv_lens.h"
#include "insv_seam.h"
#include <cstring>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <GLES2/gl2ext.h>
#include <android/hardware_buffer.h>
#include <android/log.h>

namespace quest::insv {
class Stitcher {
    // Where a direction lands in the picture of lens n. The second lens's half turn is part of its matrix.
    static constexpr const char* kPlace = R"(#version 300 es
#extension GL_OES_EGL_image_external_essl3 : enable
precision highp float;
uniform mat3 turn[2];
uniform vec2 focal[2], centre[2], area[2];
uniform vec4 k[2], bent[2], prism[2], part[2], inside[2];
uniform float xi[2], angular[2], fifth[2];
vec2 place(int n, vec3 v) {
    vec3 d = turn[n] * v;
    float across = length(d.xy);
    vec2 q = angular[n] > 0.0 ? atan(across, d.z) / max(across, 1e-6) * d.xy : d.xy / (d.z + xi[n]);
    float r = dot(q, q);
    vec2 p = (1.0 + r * (k[n].x + r * (k[n].y + r * (k[n].z + r * (k[n].w + r * fifth[n]))))) * q;
    if (angular[n] > 0.0) { q = p; r = dot(q, q); }
    vec2 t = bent[n].xy + bent[n].zw * r;
    p += (r + 2.0 * q * q) * t + 2.0 * q.x * q.y * t.yx + r * (prism[n].xy + prism[n].zw * r);
    return (centre[n] + focal[n] * p) * part[n].xy + part[n].zw;
}
)";
    // The panorama as a net of three quarters of a degree: everything about the lenses is worked out at its knots, a
    // pixel only reads. Between knots the places are off by less than a tenth of a pixel. A row of the net per instance.
    // Towards the seam each picture is pulled across it by half of what the lenses are apart there, fading out over
    // 30 degrees: what the two see at the seam itself is then the same.
    static constexpr const char* kVertex = R"(
uniform highp sampler2D seam;
uniform mat3 view;
uniform float ends;
uniform bool flip, aligned;
uniform ivec3 net; // columns, rows, first row
out vec4 where;
out mediump vec4 dim, haze; // how much brighter the first picture is to be and what to take off it; w: ahead, near the seam
void main() {
    vec2 at = vec2(gl_VertexID >> 1, net.z + gl_InstanceID + (gl_VertexID & 1)) / vec2(net.xy);
    gl_Position = vec4(at * 2.0 - 1.0, 0.0, 1.0);
    if (flip) at.y = 1.0 - at.y;
    float longitude = (at.x * 2.0 - 1.0) * ends, latitude = (0.5 - at.y) * 3.14159265359;
    float level = cos(latitude);
    vec3 v = view * vec3(level * sin(longitude), -sin(latitude), level * cos(longitude));
    vec3 seen[2] = vec3[2](v, v);
    float near = smoothstep(0.0, 1.0, 1.0 - abs(v.z) * 2.0);
    dim = vec4(1.0, 1.0, 1.0, v.z); haze = vec4(0.0, 0.0, 0.0, near);
    if (aligned && near > 0.0) {
        float around = atan(v.y, v.x) / 6.28318530718, across = length(v.xy);
        vec4 found = textureLod(seam, vec2(around, 0.25), 0.0);
        vec4 rest = textureLod(seam, vec2(around, 0.75), 0.0);
        haze.rgb = rest.rgb * near * 0.5;
        dim.w /= max(rest.a, 1.0);
        dim.rgb = exp(found.gba * near * -0.5);
        for (int n = 0; n < 2; ++n) {
            bool own = n == 0 ? v.z > 0.0 : v.z < 0.0;
            float a = (own ? near : 1.0) * found.r * (n == 0 ? 0.00872664626 : -0.00872664626), c = cos(a), s = sin(a);
            seen[n] = vec3(v.xy * (c + v.z / across * s), v.z * c - across * s);
        }
    }
    where = vec4(place(0, seen[0]), place(1, seen[1]));
})";
    // The seam is the first lens's 90 degree ring, 2 degrees wide, wider where the pictures disagree. Outside it only one picture is read, and away from
    // it that is all: this runs 1.5 billion times a second for 50 pictures of 7680x3840.
    static constexpr const char* kFragment = R"(
uniform mediump samplerExternalOES first, second;
uniform bool pair;
in vec4 where;
in mediump vec4 dim, haze;
out mediump vec4 colour;
mediump vec3 one() { return texture(first, clamp(where.xy, inside[0].xy, inside[0].zw) * area[0]).rgb; }
mediump vec3 two() { return texture(second, clamp(where.zw, inside[1].xy, inside[1].zw) * area[1]).rgb; }
mediump vec3 lit(mediump vec3 c, mediump vec3 by) { // white stays white
    mediump vec3 square = c * c;
    return c + (by - 1.0) * c * (1.0 - square * square);
}
void main() {
    colour = vec4(0.0, 0.0, 0.0, 1.0);
    if (haze.w <= 0.0) {
        if (dim.w > 0.0) colour.rgb = one();
        else if (pair) colour.rgb = two();
        return;
    }
    mediump float front = pair ? smoothstep(-0.0174524, 0.0174524, dim.w) : step(0.0, dim.w);
    if (front > 0.0) colour.rgb += front * (lit(one(), dim.rgb) - haze.rgb);
    if (front < 1.0 && pair) colour.rgb += (1.0 - front) * (lit(two(), 1.0 / dim.rgb) + haze.rgb);
})";
    // What each lens sees around the seam, for SeamFinder: the first lens's strip in the lower rows.
    static constexpr const char* kStripVertex = R"(#version 300 es
void main() { gl_Position = vec4(vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4.0 - 1.0, 0.0, 1.0); })";
    static constexpr const char* kStripFragment = R"(
uniform mediump samplerExternalOES first, second;
uniform vec4 strip; // rows of a lens, its middle row, radians for a row and for a column
out vec4 colour;
void main() {
    int n = gl_FragCoord.y < strip.x ? 0 : 1;
    float a = 1.57079632679 + (floor(gl_FragCoord.y) - float(n) * strip.x - strip.y) * strip.z;
    vec3 sum = vec3(0.0);
    for (int i = 0; i < 4; ++i) {
        float b = (gl_FragCoord.x + float(i) * 0.25 - 0.375) * strip.w;
        vec2 p = clamp(place(n, vec3(sin(a) * cos(b), sin(a) * sin(b), cos(a))), inside[n].xy, inside[n].zw) * area[n];
        sum += (n == 0 ? texture(first, p) : texture(second, p)).rgb;
    }
    colour = vec4(sum * 0.25, 1.0);
})";
    PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client = nullptr;
    PFNEGLCREATEIMAGEKHRPROC create = nullptr;
    PFNEGLDESTROYIMAGEKHRPROC destroy = nullptr;
    PFNGLEGLIMAGETARGETTEXTURE2DOESPROC target = nullptr;
    GLuint program = 0, strips = 0, textures[2] = {}, table = 0;
    GLuint strip_texture = 0, strip_target = 0, strip_buffer = 0;
    GLsync strip_done = nullptr;
    bool refused = false, aligned = false;

    static GLuint build(const char* const vertex[2], const char* const fragment[2]) {
        const GLuint built = glCreateProgram();
        for (const GLenum type : {GL_VERTEX_SHADER, GL_FRAGMENT_SHADER}) {
            const GLuint shader = glCreateShader(type);
            glShaderSource(shader, 2, type == GL_VERTEX_SHADER ? vertex : fragment, nullptr);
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
        if (!linked) { glDeleteProgram(built); return 0; }
        return built;
    }
    bool ready() {
        if (program) return true;
        if (refused) return false;
        refused = true;
        client = reinterpret_cast<decltype(client)>(eglGetProcAddress("eglGetNativeClientBufferANDROID"));
        create = reinterpret_cast<decltype(create)>(eglGetProcAddress("eglCreateImageKHR"));
        destroy = reinterpret_cast<decltype(destroy)>(eglGetProcAddress("eglDestroyImageKHR"));
        target = reinterpret_cast<decltype(target)>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));
        if (!client || !create || !destroy || !target) return false;
        const char* const drawing[2][2] = {{kPlace, kVertex}, {kPlace, kFragment}}, *const looking[2][2] = {{kStripVertex, ""}, {kPlace, kStripFragment}};
        program = build(drawing[0], drawing[1]);
        if (!program) return false;
        strips = build(looking[0], looking[1]); // without it the lenses are cut at 90 degrees
        glGenTextures(2, textures);
        refused = false;
        return true;
    }
public:
    struct Source { AHardwareBuffer* buffer; int width, height; }; // the visible size of the decoded picture
private:
    // The two pictures as textures for the length of a call, and the uniforms `place` takes.
    struct Pictures {
        Stitcher& on;
        EGLImageKHR images[2] = {EGL_NO_IMAGE_KHR, EGL_NO_IMAGE_KHR};
        bool ok = true;
        Pictures(Stitcher& gl, GLuint used, const LensNumbers lens[2], const Source& first, const Source* second, int half) : on(gl) {
            const Source* sources[2] = {&first, half >= 0 ? nullptr : second};
            glUseProgram(used);
            auto at = [used](const char* name) { return glGetUniformLocation(used, name); };
            float area[4], part[8], inside[8], focal[4], centre[4], k[8], bent[8], prism[8], xi[2], angular[2], fifth[2], turn[18];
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
                std::copy(lens[n].bent, lens[n].bent + 4, bent + n * 4); std::copy(lens[n].prism, lens[n].prism + 4, prism + n * 4);
                xi[n] = lens[n].xi; angular[n] = lens[n].by_angle; fifth[n] = lens[n].fifth;
                glActiveTexture(GL_TEXTURE0 + n);
                if (sources[n]) {
                    const EGLint attributes[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
                    images[n] = on.create(eglGetCurrentDisplay(), EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, on.client(source.buffer), attributes);
                    if (images[n] == EGL_NO_IMAGE_KHR) { ok = false; return; }
                    glBindTexture(GL_TEXTURE_EXTERNAL_OES, on.textures[n]);
                    on.target(GL_TEXTURE_EXTERNAL_OES, images[n]);
                } else glBindTexture(GL_TEXTURE_EXTERNAL_OES, on.textures[0]);
                glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
                glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
                glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
                glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
            }
            glUniform1i(at("first"), 0); glUniform1i(at("second"), 1);
            glUniformMatrix3fv(at("turn"), 2, GL_TRUE, turn);
            glUniform2fv(at("focal"), 2, focal); glUniform2fv(at("centre"), 2, centre); glUniform2fv(at("area"), 2, area);
            glUniform4fv(at("k"), 2, k); glUniform4fv(at("part"), 2, part); glUniform4fv(at("inside"), 2, inside);
            glUniform4fv(at("bent"), 2, bent); glUniform4fv(at("prism"), 2, prism);
            glUniform1fv(at("xi"), 2, xi); glUniform1fv(at("angular"), 2, angular); glUniform1fv(at("fifth"), 2, fifth);
        }
        ~Pictures() {
            for (int n = 1; n >= 0; --n) {
                glActiveTexture(GL_TEXTURE0 + n);
                glBindTexture(GL_TEXTURE_EXTERNAL_OES, 0);
                if (images[n] != EGL_NO_IMAGE_KHR) on.destroy(eglGetCurrentDisplay(), images[n]);
            }
            glUseProgram(0);
        }
    };
    void drop_strip() {
        if (strip_done) glDeleteSync(strip_done);
        strip_done = nullptr;
    }
public:
    // Starts reading back what both lenses see around the seam. False: not possible here. Unless `now`, the pictures
    // are still being read on return, and `draw` with the same ones has to follow: it waits for all of it at once.
    bool look(const LensNumbers lens[2], const Source& first, const Source* second, int half, bool now) {
        while (glGetError() != GL_NO_ERROR) {}
        if (!first.buffer || (half < 0 && !second) || !ready() || !strips) return false;
        constexpr int width = SeamFinder::kColumns, height = SeamFinder::kRows * 2;
        drop_strip();
        GLint target_before = 0;
        glGetIntegerv(GL_FRAMEBUFFER_BINDING, &target_before);
        bool ok;
        {
            Pictures pictures(*this, strips, lens, first, second, half);
            if (!strip_texture) {
                glGenTextures(1, &strip_texture); glGenFramebuffers(1, &strip_target); glGenBuffers(1, &strip_buffer);
                glActiveTexture(GL_TEXTURE2);
                glBindTexture(GL_TEXTURE_2D, strip_texture);
                glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, width, height);
                glBindTexture(GL_TEXTURE_2D, 0);
                glBindFramebuffer(GL_FRAMEBUFFER, strip_target);
                glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, strip_texture, 0);
                glBindBuffer(GL_PIXEL_PACK_BUFFER, strip_buffer);
                glBufferData(GL_PIXEL_PACK_BUFFER, SeamFinder::kStrip, nullptr, GL_STREAM_READ);
            }
            glBindFramebuffer(GL_FRAMEBUFFER, strip_target);
            ok = pictures.ok && glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
            if (ok) {
                glUniform4f(glGetUniformLocation(strips, "strip"), SeamFinder::kRows, SeamFinder::kRows / 2,
                            static_cast<float>(SeamFinder::kStep * M_PI / 180), static_cast<float>(2 * M_PI / width));
                glViewport(0, 0, width, height);
                glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE); glDisable(GL_SCISSOR_TEST);
                glDrawArrays(GL_TRIANGLES, 0, 3);
                glBindBuffer(GL_PIXEL_PACK_BUFFER, strip_buffer);
                glPixelStorei(GL_PACK_ALIGNMENT, 4);
                glReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
                strip_done = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
                if (now) glFinish();
            }
            glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
            glBindFramebuffer(GL_FRAMEBUFFER, static_cast<GLuint>(target_before));
        }
        return glGetError() == GL_NO_ERROR && ok;
    }
    bool looking() const { return strip_done != nullptr; }
    // The strips started last, once the GPU has them. `wait`: now.
    bool looked(std::vector<uint8_t>* out, bool wait) {
        if (!strip_done) return false;
        const GLenum state = glClientWaitSync(strip_done, GL_SYNC_FLUSH_COMMANDS_BIT, wait ? 200000000ull : 0);
        if (state == GL_TIMEOUT_EXPIRED) return false;
        drop_strip();
        if (state == GL_WAIT_FAILED) return false;
        glBindBuffer(GL_PIXEL_PACK_BUFFER, strip_buffer);
        const void* data = glMapBufferRange(GL_PIXEL_PACK_BUFFER, 0, SeamFinder::kStrip, GL_MAP_READ_BIT);
        if (data) {
            out->resize(SeamFinder::kStrip);
            std::memcpy(out->data(), data, SeamFinder::kStrip);
            glUnmapBuffer(GL_PIXEL_PACK_BUFFER);
        }
        glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
        return data != nullptr;
    }
    // How the lenses are to meet from now on; null: cut at 90 degrees.
    void align(const SeamTable* found) {
        aligned = found != nullptr;
        if (!found) return;
        glActiveTexture(GL_TEXTURE2);
        const bool fresh = !table;
        if (fresh) glGenTextures(1, &table);
        glBindTexture(GL_TEXTURE_2D, table);
        if (fresh) {
            glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA16F, SeamTable::kColumns, 2);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        }
        glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, SeamTable::kColumns, 2, GL_RGBA, GL_FLOAT, found->values.data());
        glBindTexture(GL_TEXTURE_2D, 0);
        glActiveTexture(GL_TEXTURE0);
    }
    // `half`: both lenses are in `first`, side by side; -1 no, 0 the first lens on the left, 1 on the right.
    // Without `second` its side of the sphere stays black. Finishes its reads of the buffers before returning.
    // `spare`: columns at either end past the full circle, for a compositor layer (WRAP_INSET, video_layer.gd).
    bool draw(const LensNumbers lens[2], const Matrix& view, const Source& first, const Source* second, int half,
              GLuint framebuffer, int width, int height, bool flip, int spare) {
        while (glGetError() != GL_NO_ERROR) {}
        if (!first.buffer || !ready()) return false;
        bool ok;
        {
            Pictures pictures(*this, program, lens, first, second, half);
            ok = pictures.ok;
            if (ok) {
                auto at = [this](const char* name) { return glGetUniformLocation(program, name); };
                constexpr int kAcross = 480, kDown = 240, kBands = 6;
                float rows[9];
                for (int i = 0; i < 9; ++i) rows[i] = static_cast<float>(view.m[i]);
                const bool pair = half >= 0 || second;
                glUniform1i(at("flip"), flip); glUniform1i(at("pair"), pair);
                glUniform1i(at("seam"), 2); glUniform1i(at("aligned"), aligned && pair && table);
                glUniformMatrix3fv(at("view"), 1, GL_TRUE, rows);
                glUniform1f(at("ends"), static_cast<float>(M_PI * width / std::max(width - 2 * spare, 1)));
                glActiveTexture(GL_TEXTURE2);
                glBindTexture(GL_TEXTURE_2D, table);
                glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
                glViewport(0, 0, width, height);
                glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE); glDisable(GL_SCISSOR_TEST);
                // In bands: one long draw kept the compositor of a PICO 4 off the GPU past its refresh.
                const GLint net = at("net");
                for (int band = 0; band < kBands; ++band) {
                    glUniform3i(net, kAcross, kDown, kDown / kBands * band);
                    glDrawArraysInstanced(GL_TRIANGLE_STRIP, 0, 2 * (kAcross + 1), kDown / kBands);
                    glFlush();
                }
                glBindTexture(GL_TEXTURE_2D, 0);
            }
            glFinish(); // the pictures go back to their decoders after this call
        }
        return glGetError() == GL_NO_ERROR && ok;
    }
    void release() {
        drop_strip();
        if (program) { glDeleteProgram(program); glDeleteTextures(2, textures); }
        if (strips) glDeleteProgram(strips);
        if (table) glDeleteTextures(1, &table);
        if (strip_texture) { glDeleteTextures(1, &strip_texture); glDeleteFramebuffers(1, &strip_target); glDeleteBuffers(1, &strip_buffer); }
        program = strips = table = strip_texture = strip_target = strip_buffer = 0;
        refused = aligned = false;
    }
};
} // namespace quest::insv
