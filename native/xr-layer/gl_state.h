#pragma once
#include <GLES3/gl32.h>
#include <GLES2/gl2ext.h>
#include <cstring>

namespace quest {
constexpr GLenum kFramebufferSrgb = 0x8DB9; // GL_FRAMEBUFFER_SRGB_EXT
inline bool srgb_control() {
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
struct GlState {
    static constexpr GLenum kSwitches[] = {GL_BLEND, GL_SCISSOR_TEST, GL_DEPTH_TEST, GL_CULL_FACE, GL_STENCIL_TEST, GL_DITHER};
    GLint framebuffer = 0, program = 0, array = 0, active = 0, texture = 0, sampler = 0, viewport[4] = {};
    GLboolean on[6] = {}, mask[4] = {}, srgb = GL_TRUE;
    GlState() {
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &framebuffer); glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &array); glGetIntegerv(GL_VIEWPORT, viewport);
        glGetIntegerv(GL_ACTIVE_TEXTURE, &active); glActiveTexture(GL_TEXTURE0);
        glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &texture); glGetIntegerv(GL_SAMPLER_BINDING, &sampler);
        for (int i = 0; i < 6; ++i) { on[i] = glIsEnabled(kSwitches[i]); glDisable(kSwitches[i]); }
        glGetBooleanv(GL_COLOR_WRITEMASK, mask); glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        if (srgb_control()) { srgb = glIsEnabled(kFramebufferSrgb); glEnable(kFramebufferSrgb); }
    }
    ~GlState() {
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
}  // namespace quest
