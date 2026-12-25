#include "browser_copy.h"
#include <android/log.h>
#include <GLES3/gl32.h>
#include <GLES2/gl2ext.h>
#include <cstring>

namespace {
constexpr GLenum kFramebufferSrgb = 0x8DB9; // GL_FRAMEBUFFER_SRGB_EXT
using quest::browser_copy_warning;

GLuint shader(GLenum type, const char* source) {
    const GLuint made = glCreateShader(type);
    glShaderSource(made, 1, &source, nullptr); glCompileShader(made);
    GLint ok = 0; glGetShaderiv(made, GL_COMPILE_STATUS, &ok);
    if (ok) return made;
    char text[512] = {}; glGetShaderInfoLog(made, sizeof(text) - 1, nullptr, text);
    browser_copy_warning(text); glDeleteShader(made);
    return 0;
}
GLuint page_program = 0;
GLuint program() {
    if (page_program && glIsProgram(page_program)) return page_program;
    static const char* vertex = "#version 300 es\n"
        "void main() { vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }\n";
    // The bytes stay what the page's producer wrote, alpha and all: the write to an sRGB image encodes again.
    static const char* fragment = "#version 300 es\n"
        "#extension GL_OES_EGL_image_external_essl3 : require\n"
        "precision highp float;\n"
        "uniform highp samplerExternalOES page; uniform mat4 surface_transform; uniform vec2 target;\n"
        "out vec4 result;\n"
        "vec3 to_linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)); }\n"
        "void main() {\n"
        "  vec2 at = gl_FragCoord.xy / target; // row 0 is the page's top, as for every GL picture on a layer here\n"
        "  vec4 c = texture(page, (surface_transform * vec4(at.x, 1.0 - at.y, 0.0, 1.0)).xy);\n"
        "  result = vec4(to_linear(c.rgb), c.a);\n"
        "}\n";
    const GLuint vs = shader(GL_VERTEX_SHADER, vertex), fs = shader(GL_FRAGMENT_SHADER, fragment);
    if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return 0; }
    page_program = glCreateProgram();
    glAttachShader(page_program, vs); glAttachShader(page_program, fs); glLinkProgram(page_program);
    glDeleteShader(vs); glDeleteShader(fs);
    GLint ok = 0; glGetProgramiv(page_program, GL_LINK_STATUS, &ok);
    if (!ok) { browser_copy_warning("program does not link"); glDeleteProgram(page_program); page_program = 0; }
    return page_program;
}
bool srgb_control() {
    static const bool present = [] {
        GLint count = 0; glGetIntegerv(GL_NUM_EXTENSIONS, &count);
        for (GLint i = 0; i < count; ++i) {
            const char* name = reinterpret_cast<const char*>(glGetStringi(GL_EXTENSIONS, static_cast<GLuint>(i)));
            if (name && std::strcmp(name, "GL_EXT_sRGB_write_control") == 0) return true;
        }
        return false;
    }();
    return present;
}
/** Godot keeps its own cache of the GL state: everything touched goes back. */
struct Saved {
    static constexpr GLenum kSwitches[] = {GL_BLEND, GL_SCISSOR_TEST, GL_DEPTH_TEST, GL_CULL_FACE, GL_STENCIL_TEST, GL_DITHER};
    GLint framebuffer = 0, program = 0, array = 0, active = 0, texture = 0, sampler = 0, viewport[4] = {};
    GLboolean on[6] = {}, mask[4] = {}, srgb = GL_TRUE;
    Saved() {
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &framebuffer); glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &array); glGetIntegerv(GL_VIEWPORT, viewport);
        glGetIntegerv(GL_ACTIVE_TEXTURE, &active); glActiveTexture(GL_TEXTURE0);
        glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &texture); glGetIntegerv(GL_SAMPLER_BINDING, &sampler);
        for (int i = 0; i < 6; ++i) { on[i] = glIsEnabled(kSwitches[i]); glDisable(kSwitches[i]); }
        glGetBooleanv(GL_COLOR_WRITEMASK, mask); glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        if (srgb_control()) { srgb = glIsEnabled(kFramebufferSrgb); glEnable(kFramebufferSrgb); }
    }
    ~Saved() {
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(texture)); glBindSampler(0, static_cast<GLuint>(sampler));
        glActiveTexture(static_cast<GLenum>(active));
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, static_cast<GLuint>(framebuffer)); glUseProgram(static_cast<GLuint>(program));
        glBindVertexArray(static_cast<GLuint>(array)); glViewport(viewport[0], viewport[1], viewport[2], viewport[3]);
        for (int i = 0; i < 6; ++i) if (on[i]) glEnable(kSwitches[i]);
        glColorMask(mask[0], mask[1], mask[2], mask[3]);
        if (srgb_control() && !srgb) glDisable(kFramebufferSrgb);
    }
};
}  // namespace

void quest::browser_copy_warning(const std::string& text) { __android_log_write(ANDROID_LOG_WARN, "QuestVideoLayer", ("page copy: " + text).c_str()); }

bool quest::copy_browser_page(uint32_t page, uint32_t target, int width, int height, const float* transform) {
    static uint64_t failures = 0;
    while (glGetError() != GL_NO_ERROR) {}
    const GLuint drawing = program();
    if (!drawing) return false;
    GLenum status = 0;
    {
        Saved saved;
        GLuint framebuffer = 0, array = 0;
        glGenFramebuffers(1, &framebuffer); glGenVertexArrays(1, &array);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, target, 0);
        status = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
        if (status == GL_FRAMEBUFFER_COMPLETE) {
            const GLenum attachment = GL_COLOR_ATTACHMENT0;
            glInvalidateFramebuffer(GL_DRAW_FRAMEBUFFER, 1, &attachment);
            glUseProgram(drawing); glBindVertexArray(array); glViewport(0, 0, width, height);
            glBindTexture(GL_TEXTURE_EXTERNAL_OES, page); glBindSampler(0, 0);
            glUniform1i(glGetUniformLocation(drawing, "page"), 0);
            glUniformMatrix4fv(glGetUniformLocation(drawing, "surface_transform"), 1, GL_FALSE, transform);
            glUniform2f(glGetUniformLocation(drawing, "target"), static_cast<float>(width), static_cast<float>(height));
            glDrawArrays(GL_TRIANGLES, 0, 3);
        }
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, 0, 0);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0); glBindVertexArray(0);
        glDeleteFramebuffers(1, &framebuffer); glDeleteVertexArrays(1, &array);
    }
    const GLenum error = glGetError();
    if (status == GL_FRAMEBUFFER_COMPLETE && error == GL_NO_ERROR) return true;
    if (failures++ % 100 == 0) browser_copy_warning("framebuffer " + std::to_string(status) + " GL error " + std::to_string(error));
    return false;
}
