// The room behind the picture over a PC stream. None of ALVR, Steam Link and Virtual Desktop takes
// transparency from the PC: the headset makes one colour of the picture it receives see-through (ALVR
// alvr/graphics/resources/stream.wgsl, chroma_key_mask; SteamVR's Chroma Key). So whatever the eye
// buffers leave clear is painted in that colour just before they are handed over, and anything of the
// player's own that comes close to the colour is moved away from it.
namespace {
const char* const KEY_VERTEX = R"(#version 330 core
void main() {
    vec2 corner = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
    gl_Position = vec4(corner * 2.0 - 1.0, 0.0, 1.0);
}
)";
const char* const KEY_FRAGMENT = R"(#version 330 core
uniform sampler2D eye;
uniform vec3 key;
out vec4 color;
// How far the key's channels stand above the others: 1 for the key itself, 0 or less for any grey.
const float FREE = 0.15, MOST = 0.28;
void main() {
    vec4 seen = texelFetch(eye, ivec2(gl_FragCoord.xy), 0); // colour already multiplied by its alpha
    vec3 own = min(seen.rgb / max(seen.a, 0.004), vec3(1.0));
    vec3 lit = mix(vec3(1.0), own, key), unlit = own * (vec3(1.0) - key);
    float over = min(min(lit.r, lit.g), lit.b) - max(max(unlit.r, unlit.g), unlit.b);
    // Paler rather than darker: half of the way is taken from the key's channels, half given to the others.
    if (over > FREE) own += (vec3(0.5) - key) * (over - FREE - (MOST - FREE) * (1.0 - exp((FREE - over) / (MOST - FREE))));
    // A mixture of the two would stay in the picture as a fringe of the key, so the edge is kept narrow.
    float solid = smoothstep(0.3, 0.42, seen.a);
    // What is only light, with no alpha, is drawn into the key: see key_room.gd.
    vec3 room = key * (1.0 - min(max(max(seen.r, seen.g), seen.b), 0.3) * (1.0 - smoothstep(0.0, 0.02, seen.a)));
    color = vec4(mix(room, own, solid), 1.0);
}
)";
Clock key_clock;
// Made on first use and dropped before the library goes: the binding is not up yet when statics are built.
Callable* before_submit = nullptr;
}

void PcvrEyes::start() {
    // The engine takes these only until OpenXR has started, long before any script, and frees them itself.
    PcvrEyes* const eyes = memnew(PcvrEyes);
    eyes->call("register_extension_wrapper");
}
void PcvrEyes::finish() { if (before_submit) { memdelete(before_submit); before_submit = nullptr; } }
void PcvrEyes::_on_post_draw_viewport(const RID&) { if (before_submit && before_submit->is_valid()) before_submit->callv(Array()); }

void PcvrKey::set_before_submit(const Callable& call) {
    if (before_submit) *before_submit = call;
    else if (call.is_valid()) before_submit = memnew(Callable(call));
}

void PcvrKey::_bind_methods() {
    ClassDB::bind_method(D_METHOD("supported"), &PcvrKey::supported);
    ClassDB::bind_method(D_METHOD("fill", "texture", "views", "color"), &PcvrKey::fill);
    ClassDB::bind_method(D_METHOD("gpu_ms"), &PcvrKey::gpu_ms);
    ClassDB::bind_method(D_METHOD("set_before_submit", "call"), &PcvrKey::set_before_submit);
}

bool PcvrKey::supported() {
    if (!load_gl()) return false;
    if (!program) {
        program = layer_copy::linked(KEY_VERTEX, KEY_FRAGMENT);
        if (program) color = glGetUniformLocation(program, "key");
    }
    return program != 0;
}

void PcvrKey::release() {
    if (!gl_context || wglGetCurrentContext() != gl_context) return;
    if (scratch) glDeleteTextures(1, &scratch);
    if (buffers[0]) glDeleteFramebuffers(2, buffers);
    if (program) glDeleteProgram(program);
    scratch = buffers[0] = buffers[1] = program = 0; size = Vector2i();
    key_clock.release();
}
PcvrKey::~PcvrKey() { release(); }

bool PcvrKey::fill(int64_t texture, int views, Color key) {
    if (texture <= 0 || views < 1 || views > 2 || !supported()) return false;
    Saved saved;
    settle();
    const GLuint eyes = static_cast<GLuint>(texture);
    const GLenum target = views > 1 ? GL_TEXTURE_2D_ARRAY : GL_TEXTURE_2D;
    glActiveTexture(GL_TEXTURE0);
    GLint bound = 0, width = 0, height = 0, format = 0;
    glGetIntegerv(views > 1 ? GL_TEXTURE_BINDING_2D_ARRAY : GL_TEXTURE_BINDING_2D, &bound);
    glBindTexture(target, eyes);
    glGetTexLevelParameteriv(target, 0, GL_TEXTURE_WIDTH, &width);
    glGetTexLevelParameteriv(target, 0, GL_TEXTURE_HEIGHT, &height);
    glGetTexLevelParameteriv(target, 0, GL_TEXTURE_INTERNAL_FORMAT, &format);
    glBindTexture(target, static_cast<GLuint>(bound));
    if (glGetError() != GL_NO_ERROR || width < 16 || height < 16) { settle(); return false; }
    if (size != Vector2i(width, height)) {
        if (scratch) glDeleteTextures(1, &scratch);
        glGenTextures(1, &scratch);
        glBindTexture(GL_TEXTURE_2D, scratch);
        glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, width, height);
        for (const GLenum side : {GL_TEXTURE_WRAP_S, GL_TEXTURE_WRAP_T}) glTexParameteri(GL_TEXTURE_2D, side, GL_CLAMP_TO_EDGE);
        for (const GLenum way : {GL_TEXTURE_MIN_FILTER, GL_TEXTURE_MAG_FILTER}) glTexParameteri(GL_TEXTURE_2D, way, GL_NEAREST);
        size = Vector2i(width, height);
        if (glGetError() != GL_NO_ERROR) { glDeleteTextures(1, &scratch); scratch = 0; size = Vector2i(); settle(); return false; }
    }
    if (!buffers[0]) glGenFramebuffers(2, buffers);
    // The eye buffers hold values as they are shown. Neither the copy nor the drawing may convert them.
    const GLboolean encodes = glIsEnabled(GL_FRAMEBUFFER_SRGB);
    glDisable(GL_FRAMEBUFFER_SRGB); glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_SCISSOR_TEST);
    bool alike = glCopyImageSubData && (format == GL_SRGB8_ALPHA8 || format == GL_RGBA8);
    const auto attach = [&](GLenum point, GLuint image, int layer) {
        if (views > 1) glFramebufferTextureLayer(point, GL_COLOR_ATTACHMENT0, image, 0, layer);
        else glFramebufferTexture2D(point, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, image, 0);
    };
    bool ok = true;
    {
        Timed4 timed(key_clock);
        glViewport(0, 0, width, height);
        glUseProgram(program);
        glUniform3f(color, key.r, key.g, key.b);
        for (int view = 0; view < views && ok; ++view) {
            if (alike) {
                glCopyImageSubData(eyes, target, 0, 0, 0, view, scratch, GL_TEXTURE_2D, 0, 0, 0, 0, width, height, 1);
                // Refused for a texture whose filter asks for mipmaps it has not got.
                if (glGetError() != GL_NO_ERROR) { settle(); alike = false; }
            }
            if (!alike) {
                glBindFramebuffer(GL_READ_FRAMEBUFFER, buffers[0]); attach(GL_READ_FRAMEBUFFER, eyes, view);
                glBindFramebuffer(GL_DRAW_FRAMEBUFFER, buffers[1]);
                glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, scratch, 0);
                ok = glCheckFramebufferStatus(GL_READ_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE
                    && glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
                if (ok) glBlitFramebuffer(0, 0, width, height, 0, 0, width, height, GL_COLOR_BUFFER_BIT, GL_NEAREST);
            }
            glBindFramebuffer(GL_DRAW_FRAMEBUFFER, buffers[0]); attach(GL_DRAW_FRAMEBUFFER, eyes, view);
            ok = ok && glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
            if (!ok) break;
            glBindTexture(GL_TEXTURE_2D, scratch);
            glDrawArrays(GL_TRIANGLES, 0, 3);
        }
    }
    // The runtime owns these images: nothing here may hold one past the frame.
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, buffers[0]);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, 0, 0);
    if (encodes) glEnable(GL_FRAMEBUFFER_SRGB);
    ok = ok && glGetError() == GL_NO_ERROR;
    settle();
    return ok;
}

double PcvrKey::gpu_ms() { return key_clock.ms; }
