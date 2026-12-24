#include "pcvr_gles.h"
#include <algorithm>
#include <cmath>
#include <vector>
#include "pcvr_picture.h"

namespace layer_copy {
GLuint linked(const char* vertex, const char* fragment) {
    const GLuint program = glCreateProgram();
    bool ok = true;
    for (const auto& [type, source] : {std::pair<GLenum, const char*>{GL_VERTEX_SHADER, vertex}, {GL_FRAGMENT_SHADER, fragment}}) {
        const GLuint shader = glCreateShader(type);
        glShaderSource(shader, 1, &source, nullptr); glCompileShader(shader);
        GLint compiled = 0; glGetShaderiv(shader, GL_COMPILE_STATUS, &compiled);
        if (!compiled) {
            char text[1024] = {}; glGetShaderInfoLog(shader, sizeof(text) - 1, nullptr, text);
            __android_log_write(ANDROID_LOG_WARN, "FrameInterp", text);
            ok = false;
        }
        glAttachShader(program, shader); glDeleteShader(shader);
    }
    if (ok) { glLinkProgram(program); GLint done = 0; glGetProgramiv(program, GL_LINK_STATUS, &done); ok = done; }
    if (ok) return program;
    glDeleteProgram(program);
    return 0;
}
}

#include "pcvr_interp.inc"
#include "pcvr_anime4k.inc"

using namespace godot;

namespace {
anime4k::State* networks = nullptr;

struct Clock {
    GLuint queries[4] = {}; bool waiting[4] = {}; int next = 0; double ms = 0.0;
    void begin() {
        if (!queries[0]) glGenQueries(4, queries);
        if (waiting[next]) {
            GLuint ready = 0; glGetQueryObjectuiv(queries[next], GL_QUERY_RESULT_AVAILABLE, &ready);
            if (!ready) { open = false; return; }
            GLuint64 ns = 0; glGetQueryObjectui64v(queries[next], GL_QUERY_RESULT, &ns);
            ms = ms == 0.0 ? ns / 1e6 : ms * 0.9 + ns / 1e6 * 0.1;
            waiting[next] = false;
        }
        glBeginQuery(0x88BF, queries[next]); // GL_TIME_ELAPSED
        open = true;
    }
    void end() { if (open) { glEndQuery(0x88BF); waiting[next] = true; next = (next + 1) % 4; open = false; } }
    void release() { if (queries[0]) glDeleteQueries(4, queries); *this = Clock{}; }
    bool open = false;
};
Clock motion_clock, between_clock, network_clock;
struct Timed4 { Clock& clock; explicit Timed4(Clock& c) : clock(c) { clock.begin(); } ~Timed4() { clock.end(); } };

/** Copies one texture into another of the same size, whatever their formats. */
bool copy(GLuint from, GLuint to, int width, int height) {
    GLuint buffers[2]; glGenFramebuffers(2, buffers);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, buffers[0]);
    glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, from, 0);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, buffers[1]);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, to, 0);
    const bool ok = glCheckFramebufferStatus(GL_READ_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE
        && glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
    if (ok) glBlitFramebuffer(0, 0, width, height, 0, 0, width, height, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glDeleteFramebuffers(2, buffers);
    return ok && glGetError() == GL_NO_ERROR;
}

/** A texture's own size: a frame that changed under its name must not be read past its end. */
bool sized(GLuint texture, int width, int height) {
    if (!texture || !glIsTexture(texture)) return false;
    GLint w = 0, h = 0;
    glBindTexture(GL_TEXTURE_2D, texture);
    glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_WIDTH, &w); glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_HEIGHT, &h);
    return w == width && h == height;
}
void settle() { while (glGetError() != GL_NO_ERROR) {} }
}

void PcvrPicture::_bind_methods() {
    ClassDB::bind_method(D_METHOD("supported"), &PcvrPicture::supported);
    ClassDB::bind_method(D_METHOD("interpolate_push", "texture", "size", "id", "before", "eyes"), &PcvrPicture::interpolate_push);
    ClassDB::bind_method(D_METHOD("interpolate_draw", "into", "before", "after", "phase"), &PcvrPicture::interpolate_draw);
    ClassDB::bind_method(D_METHOD("interpolate_release"), &PcvrPicture::interpolate_release);
    ClassDB::bind_method(D_METHOD("anime4k", "texture", "size", "into", "enlarged", "mode"), &PcvrPicture::anime4k);
    ClassDB::bind_method(D_METHOD("anime4k_release"), &PcvrPicture::anime4k_release);
    ClassDB::bind_method(D_METHOD("gpu_ms"), &PcvrPicture::gpu_ms);
}

PcvrPicture::~PcvrPicture() {
    interpolate_release();
    anime4k_release();
}

bool PcvrPicture::supported() { return load_gl(); }

bool PcvrPicture::interpolate_push(int64_t texture, Vector2i size, int64_t id, int64_t before, int eyes) {
    if (!load_gl() || texture <= 0 || size.x < 16 || size.y < 16) return false;
    Saved saved;
    settle();
    const GLuint source = static_cast<GLuint>(texture);
    glActiveTexture(GL_TEXTURE0);
    if (!sized(source, size.x, size.y)) return false;
    const GLuint kept = frame_interp::pair_slot(size.x, size.y, id, eyes);
    if (!kept) return false;
    glDisable(GL_SCISSOR_TEST);
    if (!copy(source, kept, size.x, size.y)) { frame_interp::pair_forget(id); settle(); return false; }
    Timed4 timed(motion_clock);
    return frame_interp::pair_estimate(id, before);
}

double PcvrPicture::interpolate_draw(int64_t into, int64_t before, int64_t after, double phase) {
    if (!load_gl() || into <= 0) return -1.0;
    settle();
    Timed4 timed(between_clock);
    return frame_interp::pair_draw(static_cast<GLuint>(into), before, after, static_cast<float>(phase));
}

void PcvrPicture::interpolate_release() {
    if (!gl_context || wglGetCurrentContext() != gl_context) return;
    frame_interp::pair_release();
    motion_clock.release(); between_clock.release();
}

String PcvrPicture::anime4k(int64_t texture, Vector2i size, int64_t into, Vector2i enlarged, Vector3i mode) {
    if (!load_gl() || texture <= 0 || into <= 0 || size.x < 16 || size.y < 16) return "refused";
    Saved saved;
    settle();
    glActiveTexture(GL_TEXTURE0);
    if (!sized(static_cast<GLuint>(texture), size.x, size.y) || !sized(static_cast<GLuint>(into), enlarged.x, enlarged.y)) return "refused";
    ::anime4k::Settings settings;
    settings.mode = mode.x; settings.tier = mode.y; settings.doublings = mode.z;
    if (!settings.active()) return "refused";
    if (!networks) { prepare_linking_context(); networks = ::anime4k::create(); }
    GLuint framebuffer = 0;
    const GLuint input = ::anime4k::input(*networks, size.x, size.y, framebuffer);
    glDisable(GL_SCISSOR_TEST);
    if (!input || !copy(static_cast<GLuint>(texture), input, size.x, size.y)) return "refused";
    Timed4 timed(network_clock);
    int width = 0, height = 0;
    const GLuint result = ::anime4k::run(*networks, settings, width, height);
    if (!result) return ::anime4k::pending(*networks) ? "linking" : "failed";
    glDisable(GL_SCISSOR_TEST);
    return width == enlarged.x && height == enlarged.y && copy(result, static_cast<GLuint>(into), width, height) ? "ready" : "refused";
}

void PcvrPicture::anime4k_release() {
    if (!networks || wglGetCurrentContext() != gl_context) return;
    ::anime4k::destroy(networks);
    network_clock.release();
    settle();
}

Vector3 PcvrPicture::gpu_ms() { return Vector3(motion_clock.ms, between_clock.ms, network_clock.ms); }

#include "pcvr_key.inc"
