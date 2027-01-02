// Standalone OpenXR picture-layer draw for ChromaKey passthrough.
// Keeps normal video_layer.cpp shaders untouched while cutting the screen colour out once per
// decoded frame into VideoLayer.PICTURE_SLOT with linear-light premultiplied alpha.
#include "chroma_layer.h"
#include "chroma_glsl.h"
#include <jni.h>
#include "picture_glsl.h"
#include <EGL/egl.h>
#include <GLES2/gl2ext.h>
#include <android/log.h>
#include <cmath>
#include <cstring>
#include <string>

namespace chroma_layer {
namespace {

void warn_log(const std::string& message) {
    __android_log_print(ANDROID_LOG_WARN, "QuestVideoLayer", "%s", message.c_str());
}

struct ScopedDrawState {
    GLint framebuffer = 0, program = 0, array = 0, active = 0, viewport[4] = {}, textures[2] = {}, samplers[2] = {};
    GLboolean blend = GL_FALSE, scissor = GL_FALSE, depth = GL_FALSE, cull = GL_FALSE, stencil = GL_FALSE, dither = GL_FALSE;
    GLboolean mask[4] = {GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE};
    GLboolean srgb = GL_TRUE;
    static constexpr GLenum kFramebufferSrgb = 0x8DB9; // GL_FRAMEBUFFER_SRGB_EXT

    static bool srgb_control() {
        static const bool present = [] {
            GLint count = 0;
            glGetIntegerv(GL_NUM_EXTENSIONS, &count);
            for (GLint i = 0; i < count; ++i) {
                const char* name = reinterpret_cast<const char*>(glGetStringi(GL_EXTENSIONS, static_cast<GLuint>(i)));
                if (name && std::strcmp(name, "GL_EXT_sRGB_write_control") == 0) return true;
            }
            return false;
        }();
        return present;
    }

    static void set_cap(GLenum cap, GLboolean on) {
        if (on) glEnable(cap);
        else glDisable(cap);
    }

    ScopedDrawState() {
        if (srgb_control()) {
            srgb = glIsEnabled(kFramebufferSrgb);
            glEnable(kFramebufferSrgb);
        }
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &framebuffer);
        glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &array);
        glGetIntegerv(GL_ACTIVE_TEXTURE, &active);
        glGetIntegerv(GL_VIEWPORT, viewport);
        for (int i = 0; i < 2; ++i) {
            glActiveTexture(GL_TEXTURE0 + i);
            glGetIntegerv(GL_TEXTURE_BINDING_2D, &textures[i]);
            glGetIntegerv(GL_SAMPLER_BINDING, &samplers[i]);
        }
        blend = glIsEnabled(GL_BLEND);
        scissor = glIsEnabled(GL_SCISSOR_TEST);
        depth = glIsEnabled(GL_DEPTH_TEST);
        cull = glIsEnabled(GL_CULL_FACE);
        stencil = glIsEnabled(GL_STENCIL_TEST);
        dither = glIsEnabled(GL_DITHER);
        glGetBooleanv(GL_COLOR_WRITEMASK, mask);
    }

    ~ScopedDrawState() {
        for (int i = 0; i < 2; ++i) {
            glActiveTexture(GL_TEXTURE0 + i);
            glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(textures[i]));
            glBindSampler(static_cast<GLuint>(i), static_cast<GLuint>(samplers[i]));
        }
        glActiveTexture(static_cast<GLenum>(active));
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, static_cast<GLuint>(framebuffer));
        glUseProgram(static_cast<GLuint>(program));
        glBindVertexArray(static_cast<GLuint>(array));
        glViewport(viewport[0], viewport[1], viewport[2], viewport[3]);
        set_cap(GL_BLEND, blend);
        set_cap(GL_SCISSOR_TEST, scissor);
        set_cap(GL_DEPTH_TEST, depth);
        set_cap(GL_CULL_FACE, cull);
        set_cap(GL_STENCIL_TEST, stencil);
        set_cap(GL_DITHER, dither);
        glColorMask(mask[0], mask[1], mask[2], mask[3]);
        if (srgb_control()) set_cap(kFramebufferSrgb, srgb);
    }
};

GLuint compile_shader(GLenum kind, const char* source) {
    const GLuint shader = glCreateShader(kind);
    if (!shader) return 0;
    glShaderSource(shader, 1, &source, nullptr);
    glCompileShader(shader);
    GLint ok = 0;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char info[512] = {};
        glGetShaderInfoLog(shader, sizeof(info), nullptr, info);
        warn_log(std::string("chroma shader compile failed: ") + info);
        glDeleteShader(shader);
        return 0;
    }
    return shader;
}

struct ContextPrograms {
    EGLContext context = EGL_NO_CONTEXT;
    // [fisheye ? 1 : 0][external ? 1 : 0]
    GLuint programs[2][2] = {{0, 0}, {0, 0}};
    GLuint sampler = 0;
} cache;

GLuint get_program(bool fisheye, bool external) {
    const EGLContext current = eglGetCurrentContext();
    if (cache.context != current) {
        cache = ContextPrograms{};
        cache.context = current;
    }
    GLuint& program = cache.programs[fisheye ? 1 : 0][external ? 1 : 0];
    if (program && glIsProgram(program)) return program;
    program = 0;

    static const char* vertex = "#version 300 es\n"
        "void main() { vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }\n";

    const std::string common = std::string("#version 300 es\n") +
        (external ? "#extension GL_OES_EGL_image_external_essl3 : require\n" : "") +
        "precision highp float;\n" +
        (external ? "uniform samplerExternalOES source;\n" : "uniform sampler2D source;\n") +
        "uniform vec2 target; uniform vec2 source_size; uniform vec2 uv_scale;\n"
        "uniform int frame_layout; uniform int linear_source; uniform int raw_output;\n"
        "out vec4 result;\n"
        CHROMA_KEY_GLSL
        GRADE_GLSL
        "vec3 to_linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)); }\n"
        "vec3 to_encoded(vec3 c) { return mix(c * 12.92, 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)); }\n"
        "vec3 sample_encoded(vec2 p) {\n"
        "  vec3 c = texture(source, p * uv_scale).rgb;\n"
        "  return linear_source == 1 ? to_encoded(c) : c;\n"
        "}\n"
        "vec4 shade_key(vec3 c, vec2 p, vec2 lo, vec2 hi);\n"
        "vec4 finish(vec3 c, float alpha) {\n"
        "  c = grade(c);\n"
        "  if (alpha < 1.0) {\n"
        "    vec3 light = to_linear(c) * alpha;\n"
        "    return vec4(raw_output == 1 ? to_encoded(light) : light, alpha);\n"
        "  }\n"
        "  return raw_output == 1 ? vec4(c, 1.0) : vec4(to_linear(c), 1.0);\n"
        "}\n"
        "vec4 shade_chroma(vec2 p, vec2 lo, vec2 hi) {\n"
        "  vec3 c = sample_encoded(p);\n"
        "  if (chroma_preset == 2) return shade_key(c, p, lo, hi);\n"
        "  float dist = chroma_distance(c, chroma_preset);\n"
        "  float alpha = chroma_alpha_from_dist(dist, chroma_similarity, chroma_smoothness);\n"
        "  if (alpha <= 0.0) return vec4(0.0);\n"
        "  c = chroma_apply_despill(c, chroma_preset, dist, chroma_similarity, chroma_smoothness, chroma_despill);\n"
        "  return finish(c, alpha);\n"
        "}\n"
        "float key_near(vec2 p, vec2 lo, vec2 hi) { return key_distance(sample_encoded(clamp(p, lo, hi))); }\n"
        "vec4 shade_key(vec3 c, vec2 p, vec2 lo, vec2 hi) {\n"
        "  float dist = key_distance(c);\n"
        "  float alpha = chroma_alpha_from_dist(dist, chroma_similarity, chroma_smoothness);\n"
        "  if (alpha <= 0.0) return vec4(0.0);\n"
        "  if (chroma_despill > 0.001) {\n"
        "    vec2 reach = vec2(key_reach(source_size.x * (frame_layout == 1 ? 0.5 : 1.0))) / source_size;\n"
        "    vec4 around = vec4(key_near(p + reach, lo, hi), key_near(p - reach, lo, hi),\n"
        "                       key_near(p + vec2(reach.x, -reach.y), lo, hi), key_near(p + vec2(-reach.x, reach.y), lo, hi));\n"
        "    vec4 cut = key_outline(c, dist, min(min(around.x, around.y), min(around.z, around.w)),\n"
        "                           max(dist, max(max(around.x, around.y), max(around.z, around.w))), alpha);\n"
        "    c = cut.rgb; alpha = cut.a;\n"
        "  }\n"
        "  return finish(key_despill(c, dist), alpha);\n"
        "}\n";

    const std::string body = fisheye
        ? std::string("uniform vec2 span; uniform float fov; uniform int half_eyes;\n"
            "void main() {\n"
            "  vec2 uv = gl_FragCoord.xy / target;\n"
            "  float eye = 0.0; vec2 local = uv;\n"
            "  if (frame_layout == 1) { eye = step(0.5, uv.x); local.x = uv.x * 2.0 - eye; }\n"
            "  else if (frame_layout == 2) { eye = step(0.5, uv.y); local.y = uv.y * 2.0 - eye; }\n"
            "  float longitude = (local.x - 0.5) * span.x;\n"
            "  float latitude = (0.5 - local.y) * span.y;\n"
            "  vec3 d = vec3(cos(latitude) * sin(longitude), sin(latitude), -cos(latitude) * cos(longitude));\n"
            "  float radial = acos(clamp(-d.z, -1.0, 1.0)) / radians(max(fov, 1.0) * 0.5);\n"
            "  if (radial > 1.0) { result = vec4(0.0); return; }\n"
            "  float transverse = length(d.xy);\n"
            "  vec2 axis = transverse > 0.000001 ? vec2(d.x, -d.y) / transverse : vec2(0.0);\n"
            "  vec2 eye_size = vec2(source_size.x * (frame_layout == 1 ? 0.5 : 1.0), source_size.y * (frame_layout == 2 ? 0.5 : 1.0));\n"
            "  vec2 p = half_eyes == 1 ? vec2(0.5) + 0.5 * radial * axis : vec2(0.5) + 0.5 * radial * axis * min(eye_size.x, eye_size.y) / eye_size;\n"
            "  vec2 lo = vec2(0.5) / eye_size, hi = vec2(1.0) - lo;\n"
            "  p = clamp(p, lo, hi);\n"
            "  if (frame_layout == 1) { p.x = (p.x + eye) * 0.5; lo.x = (lo.x + eye) * 0.5; hi.x = (hi.x + eye) * 0.5; }\n"
            "  else if (frame_layout == 2) { p.y = (p.y + eye) * 0.5; lo.y = (lo.y + eye) * 0.5; hi.y = (hi.y + eye) * 0.5; }\n"
            "  result = shade_chroma(p, lo, hi);\n"
            "}\n")
        : std::string("void main() {\n"
            "  vec2 uv = gl_FragCoord.xy / target;\n"
            "  vec2 split = vec2(frame_layout == 1 ? 2.0 : 1.0, frame_layout == 2 ? 2.0 : 1.0);\n"
            "  vec2 low = floor(min(uv, vec2(0.99999)) * split) / split;\n"
            "  vec2 margin = vec2(0.5) / max(source_size, vec2(1.0));\n"
            "  vec2 lo = low + margin, hi = low + vec2(1.0) / split - margin;\n"
            "  result = shade_chroma(clamp(uv, lo, hi), lo, hi);\n"
            "}\n");

    const std::string fragment = common + body;
    const GLuint vs = compile_shader(GL_VERTEX_SHADER, vertex);
    const GLuint fs = compile_shader(GL_FRAGMENT_SHADER, fragment.c_str());
    if (!vs || !fs) {
        if (vs) glDeleteShader(vs);
        if (fs) glDeleteShader(fs);
        return 0;
    }
    program = glCreateProgram();
    glAttachShader(program, vs);
    glAttachShader(program, fs);
    glLinkProgram(program);
    glDeleteShader(vs);
    glDeleteShader(fs);
    GLint ok = 0;
    glGetProgramiv(program, GL_LINK_STATUS, &ok);
    if (!ok) {
        warn_log("chroma program failed to link");
        glDeleteProgram(program);
        program = 0;
    }
    return program;
}

} // namespace

bool draw(GLuint target_texture, int target_width, int target_height,
          GLuint source_texture, bool external, const float params[17], const float* grade) {
    if (!target_texture || target_width <= 0 || target_height <= 0 || !source_texture || !params) return false;
    for (int i = 0; i < 17; ++i) {
        if (!std::isfinite(params[i])) return false;
    }
    if (!glIsTexture(source_texture)) return false;

    const bool fisheye = params[0] > 0.5f;
    const int frame_layout = static_cast<int>(std::lround(params[1]));
    const int half_eyes = params[2] > 0.5f ? 1 : 0;
    const float fov = params[3];
    const float span_x = params[4];
    const float span_y = params[5];
    const float source_w = params[6];
    const float source_h = params[7];
    const float uv_scale_x = params[8];
    const float uv_scale_y = params[9];
    const int preset = params[10] > 1.5f ? 2 : params[10] > 0.5f ? 1 : 0;
    const float similarity = params[11];
    const float smoothness = params[12];
    const float despill = params[13];
    if (source_w <= 0.0f || source_h <= 0.0f) return false;

    const GLenum kind = external ? GL_TEXTURE_EXTERNAL_OES : GL_TEXTURE_2D;
    while (glGetError() != GL_NO_ERROR) {}
    GLenum status = GL_FRAMEBUFFER_COMPLETE;
    {
        ScopedDrawState saved;
        GLint previous_external = 0;
        glActiveTexture(GL_TEXTURE0);
        if (external) glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &previous_external);

        const GLuint program = get_program(fisheye, external);
        if (!program) {
            if (external) glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(previous_external));
            return false;
        }
        if (!cache.sampler || !glIsSampler(cache.sampler)) {
            glGenSamplers(1, &cache.sampler);
            glSamplerParameteri(cache.sampler, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
            glSamplerParameteri(cache.sampler, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
            glSamplerParameteri(cache.sampler, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glSamplerParameteri(cache.sampler, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        }

        GLuint framebuffer = 0;
        glGenFramebuffers(1, &framebuffer);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, target_texture, 0);
        status = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
        if (status == GL_FRAMEBUFFER_COMPLETE) {
            glDisable(GL_BLEND);
            glDisable(GL_SCISSOR_TEST);
            glDisable(GL_DEPTH_TEST);
            glDisable(GL_CULL_FACE);
            glDisable(GL_STENCIL_TEST);
            glDisable(GL_DITHER);
            glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
            glViewport(0, 0, target_width, target_height);
            glUseProgram(program);
            glBindVertexArray(0);

            glActiveTexture(GL_TEXTURE0);
            glBindTexture(kind, source_texture);
            glBindSampler(0, cache.sampler);

            GLint linear_source = 0;
            if (!external) {
                GLint format = 0;
                glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_INTERNAL_FORMAT, &format);
                linear_source = (format == GL_SRGB8_ALPHA8 || format == GL_SRGB8) ? 1 : 0;
            }

            const bool raw = ScopedDrawState::srgb_control();
            if (raw) glDisable(ScopedDrawState::kFramebufferSrgb);

            glUniform1i(glGetUniformLocation(program, "source"), 0);
            glUniform2f(glGetUniformLocation(program, "target"), static_cast<float>(target_width), static_cast<float>(target_height));
            glUniform2f(glGetUniformLocation(program, "source_size"), source_w, source_h);
            glUniform2f(glGetUniformLocation(program, "uv_scale"), uv_scale_x, uv_scale_y);
            glUniform1i(glGetUniformLocation(program, "frame_layout"), frame_layout);
            glUniform1i(glGetUniformLocation(program, "linear_source"), linear_source);
            glUniform1i(glGetUniformLocation(program, "raw_output"), raw ? 1 : 0);

            glUniform1i(glGetUniformLocation(program, "chroma_preset"), preset);
            glUniform1f(glGetUniformLocation(program, "chroma_similarity"), similarity);
            glUniform1f(glGetUniformLocation(program, "chroma_smoothness"), smoothness);
            glUniform1f(glGetUniformLocation(program, "chroma_despill"), despill);
            glUniform3f(glGetUniformLocation(program, "chroma_key"), params[14], params[15], params[16]);

            if (fisheye) {
                glUniform2f(glGetUniformLocation(program, "span"), span_x, span_y);
                glUniform1f(glGetUniformLocation(program, "fov"), fov);
                glUniform1i(glGetUniformLocation(program, "half_eyes"), half_eyes);
            }

            const bool graded = grade != nullptr;
            glUniform1i(glGetUniformLocation(program, "graded"), graded ? 1 : 0);
            set_mono(program, grade);
            if (graded) {
                glUniform3f(glGetUniformLocation(program, "gain"), grade[0], grade[1], grade[2]);
                glUniform3f(glGetUniformLocation(program, "curve"), grade[3], grade[4], grade[5]);
                glUniform3f(glGetUniformLocation(program, "lift"), grade[6], grade[7], grade[8]);
                glUniform1f(glGetUniformLocation(program, "contrast"), grade[9]);
                glUniform1f(glGetUniformLocation(program, "saturation"), grade[10]);
                const auto is_one = [](float v) { return v > 0.9995f && v < 1.0005f; };
                glUniform1i(glGetUniformLocation(program, "curved"), is_one(grade[3]) && is_one(grade[4]) && is_one(grade[5]) ? 0 : 1);
            }

            glDrawArrays(GL_TRIANGLES, 0, 3);
        }
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &framebuffer);
        glActiveTexture(GL_TEXTURE0);
        if (external) glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(previous_external));
    }
    const GLenum error = glGetError();
    if (status != GL_FRAMEBUFFER_COMPLETE || error != GL_NO_ERROR) {
        warn_log("drawChroma framebuffer status " + std::to_string(status) + " GL error " + std::to_string(error));
        return false;
    }
    return true;
}

} // namespace chroma_layer
