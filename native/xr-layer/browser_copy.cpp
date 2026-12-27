#include "browser_copy.h"
#include "gl_state.h"
#include <android/log.h>
#include <GLES3/gl32.h>
#include <GLES2/gl2ext.h>

namespace {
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
}  // namespace

void quest::browser_copy_warning(const std::string& text) { __android_log_write(ANDROID_LOG_WARN, "QuestVideoLayer", ("page copy: " + text).c_str()); }

bool quest::copy_browser_page(uint32_t page, uint32_t target, int width, int height, const float* transform) {
    static uint64_t failures = 0;
    while (glGetError() != GL_NO_ERROR) {}
    const GLuint drawing = program();
    if (!drawing) return false;
    GLenum status = 0;
    {
        quest::GlState saved;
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
