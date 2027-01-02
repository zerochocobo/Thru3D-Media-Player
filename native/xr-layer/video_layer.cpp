// Video composition layers: the decoder writes into an OpenXR Android-surface swapchain and the
// runtime compositor samples it once at display time, instead of Godot drawing the video into the
// eye buffers. Godot owns the instance, session and frame loop; a script registers itself as a
// composition layer provider and hands Godot the addresses of the structs kept here.
//
// Stereo: one swapchain (MediaCodec has one output surface), two layers with eye visibility
// LEFT/RIGHT and their halves as imageRect. Godot's own layer nodes cannot share a swapchain or
// set imageRect, hence this provider.
//
// A second, RGBA swapchain carries pictures Godot already has on the GPU or in memory: the 2D->3D
// stereo pair of each video frame (a GPU copy) and photos (uploaded in slices across frames, then
// mipmapped on the GPU), so the compositor samples those once as well. Its GL calls run on Godot's
// render thread with Godot's context current; the touched GL state is restored.
#include <jni.h>
#include <android/log.h>
#include <array>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <iterator>
#include <mutex>
#include <stdexcept>
#include <string>
#define XR_USE_PLATFORM_ANDROID
#include <EGL/egl.h>
#include <GLES3/gl32.h>
#include <GLES2/gl2ext.h>
#include <vector>
#define XR_USE_GRAPHICS_API_OPENGL_ES
#include <openxr/openxr.h>
#include <openxr/openxr_platform.h>
#include "layer_layout.h"
#include "pip_feather_shader.h"
#include "layer_extensions.h"
#include "fisheye_lens_glsl.h"
#include "pico_camera.h"
#include "pip_shader_sources.h"
#include "draw_strips.h"
#include "picture_glsl.h"
#include "layer_copy.h"
#include "anime4k.h"
#include "chroma_layer.h"

namespace {
constexpr int kMaxLayers = 16; // hard storage bound; the caller also budgets every runtime/provider layer
constexpr int kStride = 28; // floats per layer in setLayers()
/** Picture swapchain slots: 0 photos and 2D->3D pairs, 1 subtitles, 2 the photo magnifier, 3 the shared
 * three-window, two-eye PiP atlas, 4-7 the ETC2 parts of a photo larger than one picture (PhotoDetail.kt),
 * 8 the photo that is filled ahead and then trades places with slot 0 (swapImages). */
constexpr int kSlots = 9;
struct Picture {
    XrSwapchain image = XR_NULL_HANDLE;
    std::vector<GLuint> textures;
    int width = 0, height = 0, levels = 0;
    bool is_static = false;
    bool compressed = false; // ETC2: filled by uploadCompressed, its levels come with it
    GLuint acquired = 0; // texture of the acquired image, 0 when none
    int waiting = -1; // index acquired whose wait timed out: waited on again next time
    uint64_t timeouts = 0;
};
union Layer {
    XrCompositionLayerBaseHeader base;
    XrCompositionLayerQuad quad;
    XrCompositionLayerCylinderKHR cylinder;
    XrCompositionLayerEquirect2KHR equirect;
};
struct State {
    XrInstance instance = XR_NULL_HANDLE;
    XrSession session = XR_NULL_HANDLE;
    XrSpace space = XR_NULL_HANDLE;
    PFN_xrGetInstanceProcAddr get_proc = nullptr;
    PFN_xrCreateSwapchainAndroidSurfaceKHR create_surface = nullptr;
    PFN_xrDestroySwapchain destroy_swapchain = nullptr;
    XrSwapchain swapchain = XR_NULL_HANDLE;
    jobject surface = nullptr; // global reference, valid while the swapchain lives
    int width = 0, height = 0;
    XrSystemGraphicsProperties limits{};
    std::array<Layer, kMaxLayers> layers{};
    // Next-chain structs of each layer (XR_FB extensions Godot's vendors plugin enables on Meta runtimes).
    std::array<XrCompositionLayerImageLayoutFB, kMaxLayers> layouts{};
    std::array<XrCompositionLayerSettingsFB, kMaxLayers> settings{};
    std::array<XrCompositionLayerColorScaleBiasKHR, kMaxLayers> colors{};
    std::array<XrCompositionLayerAlphaBlendFB, kMaxLayers> blends{};
    std::array<uint64_t, kMaxLayers> logged_layout{};
    int count = 0;
    // RGBA picture swapchains (2D->3D pairs, photos, subtitles).
    PFN_xrCreateSwapchain create_swapchain = nullptr;
    PFN_xrEnumerateSwapchainImages enumerate_images = nullptr;
    PFN_xrAcquireSwapchainImage acquire_image = nullptr;
    PFN_xrWaitSwapchainImage wait_image = nullptr;
    PFN_xrReleaseSwapchainImage release_image = nullptr;
    std::array<Picture, kSlots> pictures{};
};
std::mutex mutex;
State state;
uint32_t surface_array_layers = 0; // see setSurfaceArrayLayers
// XR_QIYU_passthrough (iQIYI QIYU factory runtime, "Monado: QIYIVR"): XR_FB_passthrough's API under
// QIYU names, structure types 200000 above FB's (recovered from the runtime, no public header). The
// runtime opens the camera at xrEndFrame only while a started passthrough's layer is in the frame;
// ALPHA_BLEND alone composites over black (docs/QIYU_PASSTHROUGH_20261110_CN.md).
constexpr XrStructureType kQiyuPassthroughCreateInfo = static_cast<XrStructureType>(1000318001);
constexpr XrStructureType kQiyuPassthroughLayerCreateInfo = static_cast<XrStructureType>(1000318002);
constexpr XrStructureType kQiyuCompositionLayerPassthrough = static_cast<XrStructureType>(1000318003);
constexpr XrStructureType kQiyuPassthroughStyle = static_cast<XrStructureType>(1000318020);
struct Qiyu {
    XrPassthroughFB passthrough = XR_NULL_HANDLE;
    XrPassthroughLayerFB layer = XR_NULL_HANDLE;
    bool styled = false;
    XrCompositionLayerPassthroughFB composition{};
    PFN_xrPassthroughStartFB start = nullptr;
    PFN_xrPassthroughPauseFB pause = nullptr;
    PFN_xrPassthroughLayerResumeFB resume = nullptr;
    PFN_xrPassthroughLayerPauseFB layer_pause = nullptr;
};
Qiyu qiyu; // belongs to state.session: its handles die with it

void log(int priority, const std::string& text) { __android_log_write(priority, "QuestVideoLayer", text.c_str()); }
void fail(JNIEnv* env, const char* text) {
    log(ANDROID_LOG_ERROR, text);
    if (!env->ExceptionCheck()) env->ThrowNew(env->FindClass("java/lang/IllegalStateException"), text);
}
template <typename T> T proc(const char* name) {
    PFN_xrVoidFunction function = nullptr;
    if (XR_FAILED(state.get_proc(state.instance, name, &function)) || !function) throw std::runtime_error(std::string("OpenXR function unavailable: ") + name);
    return reinterpret_cast<T>(function);
}
Picture* picture(int slot) { return slot >= 0 && slot < kSlots ? &state.pictures[slot] : nullptr; }
void release_pip_projection();
void destroy_image(Picture& p) {
    if (&p == &state.pictures[0]) release_pip_projection();
    if (p.image != XR_NULL_HANDLE) {
        if (p.acquired && state.release_image) {
            XrSwapchainImageReleaseInfo info{}; info.type = XR_TYPE_SWAPCHAIN_IMAGE_RELEASE_INFO;
            state.release_image(p.image, &info);
        }
        if (state.destroy_swapchain) state.destroy_swapchain(p.image);
    }
    p = Picture{};
}
/** Invalidate a submitted layout only when it still references the retiring swapchain. */
void drop_layers_of(XrSwapchain swapchain) {
    for (int i = 0; i < state.count; ++i) {
        if (swapchain != XR_NULL_HANDLE && state.layers[i].quad.subImage.swapchain == swapchain) { state.count = 0; break; }
    }
}
/** Restores the GL state the picture uploads and copies touch (Godot keeps its own cache). */
struct GlState {
    GLint texture = 0, unpack = 0, alignment = 0, row_length = 0, skip_rows = 0, skip_pixels = 0, active = 0;
    GlState() {
        glGetIntegerv(GL_ACTIVE_TEXTURE, &active); glActiveTexture(GL_TEXTURE0);
        glGetIntegerv(GL_TEXTURE_BINDING_2D, &texture); glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &unpack);
        glGetIntegerv(GL_UNPACK_ALIGNMENT, &alignment); glGetIntegerv(GL_UNPACK_ROW_LENGTH, &row_length);
        glGetIntegerv(GL_UNPACK_SKIP_ROWS, &skip_rows); glGetIntegerv(GL_UNPACK_SKIP_PIXELS, &skip_pixels);
    }
    ~GlState() {
        glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(texture)); glBindBuffer(GL_PIXEL_UNPACK_BUFFER, static_cast<GLuint>(unpack));
        glPixelStorei(GL_UNPACK_ALIGNMENT, alignment); glPixelStorei(GL_UNPACK_ROW_LENGTH, row_length);
        glPixelStorei(GL_UNPACK_SKIP_ROWS, skip_rows); glPixelStorei(GL_UNPACK_SKIP_PIXELS, skip_pixels);
        glActiveTexture(static_cast<GLenum>(active));
    }
};
/** Premultiplied cutout: colour x soft mask, drawn (the swapchain is sRGB: the shader works in linear light). */
GLuint masked_program = 0;
GLuint compile(GLenum type, const char* source) {
    const GLuint shader = glCreateShader(type);
    glShaderSource(shader, 1, &source, nullptr); glCompileShader(shader);
    GLint ok = 0; glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char text[512] = {}; glGetShaderInfoLog(shader, sizeof(text) - 1, nullptr, text);
        log(ANDROID_LOG_WARN, std::string("masked copy shader: ") + text);
        glDeleteShader(shader); return 0;
    }
    return shader;
}
GLuint masked_copy_program() {
    if (masked_program && glIsProgram(masked_program)) return masked_program;
    static const char* vertex = "#version 300 es\n"
        "void main() { vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }\n";
    // Matches the photo shader: alpha = smoothstep(0.02, 0.98, mask) times the colour's own alpha.
    static const char* fragment = "#version 300 es\n"
        "precision highp float;\n"
        "uniform sampler2D color_band; uniform sampler2D mask_band; uniform int first_row;\n"
        "out vec4 result;\n"
        "vec3 to_linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)); }\n"
        "void main() {\n"
        "  ivec2 at = ivec2(gl_FragCoord.xy) - ivec2(0, first_row);\n"
        "  vec4 c = texelFetch(color_band, at, 0);\n"
        "  float a = smoothstep(0.02, 0.98, texelFetch(mask_band, at, 0).r) * c.a;\n"
        "  result = vec4(to_linear(c.rgb) * a, a);\n"
        "}\n";
    const GLuint vs = compile(GL_VERTEX_SHADER, vertex), fs = compile(GL_FRAGMENT_SHADER, fragment);
    if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return 0; }
    masked_program = glCreateProgram();
    glAttachShader(masked_program, vs); glAttachShader(masked_program, fs); glLinkProgram(masked_program);
    glDeleteShader(vs); glDeleteShader(fs);
    GLint ok = 0; glGetProgramiv(masked_program, GL_LINK_STATUS, &ok);
    if (!ok) { log(ANDROID_LOG_WARN, "masked copy program does not link"); glDeleteProgram(masked_program); masked_program = 0; }
    return masked_program;
}
/** Alpha plan B: RVM's packed R8 mask (left | right model eyes) drawn over the whole frame layout into
 * the mask swapchain as (0, 0, 0, m), sampled exactly as video_rvm_pair.gdshader: eye UV -> model UV by
 * rect, nothing outside the model window (ROI), texel centres kept inside the content and this eye.
 * A frame between two masks shows them mixed by blend (0: the first alone), each through its own window.
 * With motion_on the two were made through one window and motion (two bytes a quarter-size pixel, quarter
 * model pixels around 128: where the later mask's picture was in the earlier one's) moves each along its
 * share first (native/rvm/mask_motion_jni.cpp).
 * With lens_on the model saw a lens frame while the video layer shows it unrolled (layer_copy.cpp's
 * blitLens): the mask is unrolled the same way, nothing outside the lens. */
GLuint mask_program = 0;
GLuint mask_motion_texture = 0;
GLuint mask_draw_program() {
    if (mask_program && glIsProgram(mask_program)) return mask_program;
    static const char* vertex = "#version 300 es\n"
        "void main() { vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }\n";
    static const char* fragment = "#version 300 es\n"
        "precision highp float;\n"
        "uniform sampler2D mask; uniform vec4 rect; uniform int frame_layout; uniform vec2 model_size; uniform vec2 target;\n"
        "uniform sampler2D next_mask; uniform vec4 next_rect; uniform float blend;\n"
        "uniform sampler2D motion; uniform float motion_on;\n"
        "uniform vec2 edge; // the player's edge feather/shrink: mask values remapped from [edge.x, edge.y] to [0, 1]\n"
        "uniform int lens_on; uniform vec2 span; uniform vec2 source_size; uniform float fov; uniform int half_eyes;\n"
        "out vec4 result;\n"
        FISHEYE_LENS_GLSL
        "float cutout(sampler2D source, vec4 window, vec2 local, float eye, float share) {\n"
        "  vec2 model_p = window.xy + local * window.zw;\n"
        "  if (any(lessThan(model_p, vec2(0.0))) || any(greaterThan(model_p, vec2(1.0)))) return 0.0;\n"
        "  vec2 first_center = max((ceil(window.xy * model_size - vec2(0.5)) + vec2(0.5)) / model_size, vec2(0.5) / model_size);\n"
        "  vec2 last_center = min((floor((window.xy + window.zw) * model_size - vec2(0.5)) + vec2(0.5)) / model_size, vec2(1.0) - vec2(0.5) / model_size);\n"
        "  vec2 p = clamp(model_p, first_center, last_center);\n"
        "  if (motion_on > 0.0) {\n"
        "    vec2 moved = (texture(motion, vec2((p.x + eye) * 0.5, p.y)).rg * 255.0 - 128.0) * 0.25 / model_size;\n"
        "    p = clamp(p + moved * share, first_center, last_center);\n"
        "  }\n"
        "  return clamp((texture(source, vec2((p.x + eye) * 0.5, p.y)).r - edge.x) / max(edge.y - edge.x, 0.001), 0.0, 1.0);\n"
        "}\n"
        "void main() {\n"
        "  vec2 uv = gl_FragCoord.xy / target; // row 0 is the picture's top, as for every GL picture here\n"
        "  float eye = 0.0; vec2 local = uv;\n"
        "  if (frame_layout == 1) { eye = step(0.5, uv.x); local.x = uv.x * 2.0 - eye; }\n"
        "  else if (frame_layout == 2) { eye = step(0.5, uv.y); local.y = uv.y * 2.0 - eye; }\n"
        "  if (lens_on == 1) {\n"
        "    vec2 p; if (!lens_point((local.x - 0.5) * span.x, (0.5 - local.y) * span.y, eye, p)) { result = vec4(0.0); return; }\n"
        "    local = frame_layout == 1 ? vec2(p.x * 2.0 - eye, p.y) : frame_layout == 2 ? vec2(p.x, p.y * 2.0 - eye) : p;\n"
        "  }\n"
        "  float m = cutout(mask, rect, local, eye, blend);\n"
        "  if (blend > 0.0) m = mix(m, cutout(next_mask, next_rect, local, eye, blend - 1.0), blend);\n"
        "  result = vec4(0.0, 0.0, 0.0, m);\n"
        "}\n";
    const GLuint vs = compile(GL_VERTEX_SHADER, vertex), fs = compile(GL_FRAGMENT_SHADER, fragment);
    if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return 0; }
    mask_program = glCreateProgram();
    glAttachShader(mask_program, vs); glAttachShader(mask_program, fs); glLinkProgram(mask_program);
    glDeleteShader(vs); glDeleteShader(fs);
    GLint ok = 0; glGetProgramiv(mask_program, GL_LINK_STATUS, &ok);
    if (!ok) { log(ANDROID_LOG_WARN, "mask program does not link"); glDeleteProgram(mask_program); mask_program = 0; }
    return mask_program;
}
uint64_t mask_version = 0; // masks drawn into the mask swapchain (Godot shows the mask layer once > 0)
/** Everything the masked draw changes, restored afterwards (Godot keeps its own GL state cache). */
struct DrawState {
    GLint framebuffer = 0, program = 0, array = 0, active = 0, viewport[4] = {}, scissor_box[4] = {}, textures[3] = {}, samplers[3] = {};
    GLboolean blend, scissor, depth, cull, stencil, dither, mask[4] = {}, srgb = GL_TRUE;
    // GLES encodes writes to sRGB images unless EXT_sRGB_write_control turned that off.
    static bool srgb_control() {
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
    static constexpr GLenum kFramebufferSrgb = 0x8DB9; // GL_FRAMEBUFFER_SRGB_EXT
    DrawState() {
        if (srgb_control()) { srgb = glIsEnabled(kFramebufferSrgb); glEnable(kFramebufferSrgb); }
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &framebuffer); glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &array); glGetIntegerv(GL_ACTIVE_TEXTURE, &active); glGetIntegerv(GL_VIEWPORT, viewport);
        glGetIntegerv(GL_SCISSOR_BOX, scissor_box);
        for (int i = 0; i < 3; ++i) {
            glActiveTexture(GL_TEXTURE0 + i);
            glGetIntegerv(GL_TEXTURE_BINDING_2D, &textures[i]); glGetIntegerv(GL_SAMPLER_BINDING, &samplers[i]);
        }
        blend = glIsEnabled(GL_BLEND); scissor = glIsEnabled(GL_SCISSOR_TEST); depth = glIsEnabled(GL_DEPTH_TEST);
        cull = glIsEnabled(GL_CULL_FACE); stencil = glIsEnabled(GL_STENCIL_TEST); dither = glIsEnabled(GL_DITHER);
        glGetBooleanv(GL_COLOR_WRITEMASK, mask);
    }
    static void set(GLenum cap, GLboolean on) { if (on) glEnable(cap); else glDisable(cap); }
    ~DrawState() {
        for (int i = 0; i < 3; ++i) {
            glActiveTexture(GL_TEXTURE0 + i);
            glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(textures[i])); glBindSampler(i, static_cast<GLuint>(samplers[i]));
        }
        glActiveTexture(static_cast<GLenum>(active));
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, static_cast<GLuint>(framebuffer)); glUseProgram(static_cast<GLuint>(program));
        glBindVertexArray(static_cast<GLuint>(array)); glViewport(viewport[0], viewport[1], viewport[2], viewport[3]);
        glScissor(scissor_box[0], scissor_box[1], scissor_box[2], scissor_box[3]);
        set(GL_BLEND, blend); set(GL_SCISSOR_TEST, scissor); set(GL_DEPTH_TEST, depth);
        set(GL_CULL_FACE, cull); set(GL_STENCIL_TEST, stencil); set(GL_DITHER, dither);
        glColorMask(mask[0], mask[1], mask[2], mask[3]);
        if (srgb_control()) set(kFramebufferSrgb, srgb);
    }
};
void destroy(JNIEnv* env) {
    drop_layers_of(state.swapchain);
    if (state.swapchain != XR_NULL_HANDLE && state.destroy_swapchain) state.destroy_swapchain(state.swapchain);
    state.swapchain = XR_NULL_HANDLE;
    if (state.surface) env->DeleteGlobalRef(state.surface);
    state.surface = nullptr; state.width = state.height = 0;
}
XrPosef pose(const float* v) {
    XrPosef p{};
    p.position = {v[0], v[1], v[2]};
    p.orientation = {v[3], v[4], v[5], v[6]};
    return p;
}
} // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_bind(JNIEnv* env, jclass, jlong instance, jlong session, jlong get_proc, jlong space) {
    std::lock_guard<std::mutex> lock(mutex);
    try {
        if (!instance || !session || !get_proc || !space) throw std::runtime_error("OpenXR handles unavailable");
        const auto new_session = reinterpret_cast<XrSession>(static_cast<uintptr_t>(session));
        // A different session invalidates its swapchain; the caller recreates the surface.
        if (state.session != XR_NULL_HANDLE && state.session != new_session) { state.count = 0; destroy(env); for (auto& p : state.pictures) destroy_image(p); }
        if (state.session != new_session) qiyu = Qiyu{};
        state.instance = reinterpret_cast<XrInstance>(static_cast<uintptr_t>(instance));
        state.session = new_session;
        state.space = reinterpret_cast<XrSpace>(static_cast<uintptr_t>(space));
        state.get_proc = reinterpret_cast<PFN_xrGetInstanceProcAddr>(static_cast<uintptr_t>(get_proc));
        thru3d_camera_bind(state.instance, state.session, state.get_proc);
        // Kept even when the lookups below fail: QIYU passthrough needs only these handles, and the
        // QIYU factory runtime has no Android-surface swapchains.
        state.logged_layout = {};
        state.create_surface = proc<PFN_xrCreateSwapchainAndroidSurfaceKHR>("xrCreateSwapchainAndroidSurfaceKHR");
        state.destroy_swapchain = proc<PFN_xrDestroySwapchain>("xrDestroySwapchain");
        state.create_swapchain = proc<PFN_xrCreateSwapchain>("xrCreateSwapchain");
        state.enumerate_images = proc<PFN_xrEnumerateSwapchainImages>("xrEnumerateSwapchainImages");
        state.acquire_image = proc<PFN_xrAcquireSwapchainImage>("xrAcquireSwapchainImage");
        state.wait_image = proc<PFN_xrWaitSwapchainImage>("xrWaitSwapchainImage");
        state.release_image = proc<PFN_xrReleaseSwapchainImage>("xrReleaseSwapchainImage");
        XrSystemGetInfo system_info{}; system_info.type = XR_TYPE_SYSTEM_GET_INFO;
        system_info.formFactor = XR_FORM_FACTOR_HEAD_MOUNTED_DISPLAY;
        XrSystemId system_id = XR_NULL_SYSTEM_ID;
        XrSystemProperties properties{}; properties.type = XR_TYPE_SYSTEM_PROPERTIES;
        if (XR_FAILED(proc<PFN_xrGetSystem>("xrGetSystem")(state.instance, &system_info, &system_id)) ||
            XR_FAILED(proc<PFN_xrGetSystemProperties>("xrGetSystemProperties")(state.instance, system_id, &properties)))
            throw std::runtime_error("Cannot query compositor layer/atlas limits");
        state.limits = properties.graphicsProperties;
        return JNI_TRUE;
    } catch (const std::exception& failure) {
        log(ANDROID_LOG_WARN, failure.what());
        state.create_surface = nullptr;
        return JNI_FALSE;
    }
}

/** Array size of the next video Surface. YVR's runtime compares a sphere layer's image index with it and
 * refuses index 0 of the 0 the extension asks for (yvr_vr_layer.gd). */
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_setSurfaceArrayLayers(JNIEnv*, jclass, jint layers) {
    std::lock_guard<std::mutex> lock(mutex);
    surface_array_layers = layers == 1 ? 1u : 0u;
}

/** Returns a producer Surface only after the previous swapchain has been released. */
extern "C" JNIEXPORT jobject JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_createSurface(JNIEnv* env, jclass, jint width, jint height) {
    std::lock_guard<std::mutex> lock(mutex);
    if (!state.create_surface || state.session == XR_NULL_HANDLE) { fail(env, "Video layer is not bound to an OpenXR session"); return nullptr; }
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384) { fail(env, "Video layer surface size invalid"); return nullptr; }
    // Decoder shutdown is asynchronous. Only its acknowledged owner may release
    // this Surface; a new source must wait instead of destroying a live producer.
    if (state.swapchain != XR_NULL_HANDLE || state.surface) {
        fail(env, "Previous video Surface has not been released"); return nullptr;
    }
    XrSwapchainCreateInfo info{};
    info.type = XR_TYPE_SWAPCHAIN_CREATE_INFO;
    // The producer defines the buffers: format, sample/face/array/mip counts must be zero (as Godot's own
    // Android-surface layers create them; Quest rejects other values with a validation failure).
    info.usageFlags = XR_SWAPCHAIN_USAGE_SAMPLED_BIT | XR_SWAPCHAIN_USAGE_COLOR_ATTACHMENT_BIT | XR_SWAPCHAIN_USAGE_MUTABLE_FORMAT_BIT;
    info.width = static_cast<uint32_t>(width); info.height = static_cast<uint32_t>(height);
    info.arraySize = surface_array_layers; // 0 as above, except on YVR with its sphere layer on
    XrSwapchain swapchain = XR_NULL_HANDLE; jobject surface = nullptr;
    XrResult result = state.create_surface(state.session, &info, &swapchain, &surface);
    if (XR_FAILED(result) && info.arraySize != 0) {
        log(ANDROID_LOG_WARN, "Video Surface with an array size refused: " + std::to_string(result));
        info.arraySize = 0; swapchain = XR_NULL_HANDLE; surface = nullptr;
        result = state.create_surface(state.session, &info, &swapchain, &surface);
    }
    if (XR_FAILED(result) || swapchain == XR_NULL_HANDLE || !surface) {
        fail(env, ("xrCreateSwapchainAndroidSurfaceKHR failed: " + std::to_string(result)).c_str());
        return nullptr;
    }
    state.swapchain = swapchain; state.surface = env->NewGlobalRef(surface);
    state.width = width; state.height = height;
    return env->NewLocalRef(state.surface);
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_destroySurface(JNIEnv* env, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    destroy(env);
}

/** Per layer (kStride floats): type (0 quad, 1 cylinder, 2 equirect), eye (0 both, 1 left, 2 right),
 * pose position xyz + orientation xyzw, imageRect x y w h in swapchain pixels, then the shape:
 * quad width height; cylinder radius centralAngle aspectRatio; equirect radius centralHorizontalAngle
 * upperVerticalAngle lowerVerticalAngle. Angles in radians. Then 17: -1 to omit image layout,
 * 0 to explicitly disable flipping, 1 to flip the image vertically
 * (XR_FB_composition_layer_image_layout: determined separately for Surface and GL pictures), 18: XrCompositionLayerSettingsFB
 * flags (supersampling/sharpening, 0 for none). The caller passes those only when the extensions are
 * enabled. 19: source, 0 the decoder surface, 1 the RGBA picture swapchain. 20-22: colour scale RGB,
 * 23-25: colour bias RGB (XR_KHR_composition_layer_color_scale_bias, ignored unless Godot enabled it;
 * identity 1 1 1 / 0 0 0 adds nothing). 26: picture slot (0-7) of a picture source. 27: blending, bit 0 the
 * texture's alpha (premultiplied), bit 1 unpremultiplied alpha; 0 opaque. Bits 2 and 3 (callers set them
 * only with XR_FB_composition_layer_alpha_blend enabled) mask the next layer up: bit 2 writes the mask,
 * destination colour x (1 - a) and destination alpha = a; bit 3 adds its colour x destination alpha,
 * leaving the alpha. Together: video x m + what lay beneath x (1 - m). count 0 hides the layers. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_setLayers(JNIEnv* env, jclass, jint count, jfloatArray values) {
    std::lock_guard<std::mutex> lock(mutex);
    if (count < 0 || count > kMaxLayers || (state.limits.maxLayerCount && static_cast<uint32_t>(count) > state.limits.maxLayerCount) || !values || env->GetArrayLength(values) < count * kStride) {
        log(ANDROID_LOG_WARN, "setLayers: bad count " + std::to_string(count)); return JNI_FALSE;
    }
    std::array<float, kMaxLayers * kStride> v{};
    env->GetFloatArrayRegion(values, 0, count * kStride, v.data());
    for (int i = 0; i < count * kStride; ++i) if (!std::isfinite(v[i])) {
        log(ANDROID_LOG_WARN, "setLayers: value " + std::to_string(i) + " not finite"); return JNI_FALSE;
    }
    for (int i = 0; i < count; ++i) {
        // A picture layer shows only a released image: never one still being written.
        const bool is_picture = v[i * kStride + 19] > 0.5f;
        const Picture* slot = picture(static_cast<int>(std::lround(v[i * kStride + 26])));
        if (is_picture && !slot) { log(ANDROID_LOG_WARN, "setLayers: picture slot invalid"); return JNI_FALSE; }
        const XrSwapchain source = is_picture ? slot->image : state.swapchain;
        if (source == XR_NULL_HANDLE || (is_picture && slot->acquired)) {
            log(ANDROID_LOG_WARN, std::string("setLayers: ") + (is_picture ? "picture" : "surface") + " swapchain " +
                (source == XR_NULL_HANDLE ? "missing" : "still acquired"));
            return JNI_FALSE;
        }
        if (!quest::image_rect_valid(v.data() + i * kStride + 9,
                                    is_picture ? slot->width : state.width,
                                    is_picture ? slot->height : state.height)) {
            state.count = 0; // never leave a previously submitted unsafe layer visible
            log(ANDROID_LOG_WARN, "setLayers: image rectangle outside swapchain");
            return JNI_FALSE;
        }
    }
    for (int i = 0; i < count; ++i) {
        const float* p = v.data() + i * kStride;
        const int type = static_cast<int>(p[0]), eye = static_cast<int>(p[1]);
        if (type < 0 || type > 2 || eye < 0 || eye > 2) {
            log(ANDROID_LOG_WARN, "setLayers: type/eye " + std::to_string(type) + "/" + std::to_string(eye)); return JNI_FALSE;
        }
        XrSwapchainSubImage sub{};
        sub.swapchain = p[19] > 0.5f ? picture(static_cast<int>(std::lround(p[26])))->image : state.swapchain;
        sub.imageRect = {{static_cast<int32_t>(std::lround(p[9])), static_cast<int32_t>(std::lround(p[10]))},
                         {static_cast<int32_t>(std::lround(p[11])), static_cast<int32_t>(std::lround(p[12]))}};
        const XrEyeVisibility visibility = eye == 1 ? XR_EYE_VISIBILITY_LEFT : (eye == 2 ? XR_EYE_VISIBILITY_RIGHT : XR_EYE_VISIBILITY_BOTH);
        // The runtime corrects chromatic aberration for the layer as for eye buffers. Video is opaque;
        // subtitles and portrait cut-outs blend by their (premultiplied) alpha.
        const int blend = static_cast<int>(std::lround(p[27]));
        XrCompositionLayerFlags flags = XR_COMPOSITION_LAYER_CORRECT_CHROMATIC_ABERRATION_BIT;
        if (blend & 1) flags |= XR_COMPOSITION_LAYER_BLEND_TEXTURE_SOURCE_ALPHA_BIT;
        if (blend & 2) flags |= XR_COMPOSITION_LAYER_UNPREMULTIPLIED_ALPHA_BIT;
        const void* next = quest::image_layout_next(state.layouts[i], p[17], nullptr);
        const auto settings_flags = static_cast<XrCompositionLayerSettingsFlagsFB>(std::lround(p[18]));
        if (settings_flags) {
            state.settings[i] = {};
            state.settings[i].type = XR_TYPE_COMPOSITION_LAYER_SETTINGS_FB;
            state.settings[i].next = next;
            state.settings[i].layerFlags = settings_flags;
            next = &state.settings[i];
        }
        const bool graded = p[20] != 1.0f || p[21] != 1.0f || p[22] != 1.0f || p[23] != 0.0f || p[24] != 0.0f || p[25] != 0.0f;
        if (graded && thru3d_color_scale_bias_enabled()) {
            state.colors[i] = {};
            state.colors[i].type = XR_TYPE_COMPOSITION_LAYER_COLOR_SCALE_BIAS_KHR;
            state.colors[i].next = next;
            state.colors[i].colorScale = {p[20], p[21], p[22], 1.0f};
            state.colors[i].colorBias = {p[23], p[24], p[25], 0.0f};
            next = &state.colors[i];
        }
        if (blend & 12) {
            XrCompositionLayerAlphaBlendFB& factors = state.blends[i];
            factors = {};
            factors.type = XR_TYPE_COMPOSITION_LAYER_ALPHA_BLEND_FB;
            factors.next = const_cast<void*>(next);
            if (blend & 4) {
                factors.srcFactorColor = XR_BLEND_FACTOR_ZERO_FB; factors.dstFactorColor = XR_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA_FB;
                factors.srcFactorAlpha = XR_BLEND_FACTOR_ONE_FB; factors.dstFactorAlpha = XR_BLEND_FACTOR_ZERO_FB;
            } else {
                factors.srcFactorColor = XR_BLEND_FACTOR_DST_ALPHA_FB; factors.dstFactorColor = XR_BLEND_FACTOR_ONE_FB;
                factors.srcFactorAlpha = XR_BLEND_FACTOR_ZERO_FB; factors.dstFactorAlpha = XR_BLEND_FACTOR_ONE_FB;
            }
            next = &factors;
        }
        Layer& layer = state.layers[i];
        std::memset(&layer, 0, sizeof(layer));
        if (type == 0) {
            layer.quad = {XR_TYPE_COMPOSITION_LAYER_QUAD, nullptr, flags, state.space, visibility, sub, pose(p + 2), {p[13], p[14]}};
        } else if (type == 1) {
            layer.cylinder = {XR_TYPE_COMPOSITION_LAYER_CYLINDER_KHR, nullptr, flags, state.space, visibility, sub, pose(p + 2), p[13], p[14], p[15]};
        } else {
            layer.equirect = {XR_TYPE_COMPOSITION_LAYER_EQUIRECT2_KHR, nullptr, flags, state.space, visibility, sub, pose(p + 2), p[13], p[14], p[15], p[16]};
        }
        layer.base.next = next;
        const uint64_t layout_mode = p[17] < 0.0f ? 0 : (p[17] > 0.5f ? 2 : 1);
        const uint64_t config = static_cast<uint64_t>(type) | (p[19] > 0.5f ? 4u : 0u) |
            (layout_mode << 3) | (settings_flags << 5) | (static_cast<uint64_t>(eye) << 16);
        if (state.logged_layout[i] != config) {
            state.logged_layout[i] = config;
            log(ANDROID_LOG_INFO, "Layer=" + std::to_string(i) + "; type=" + std::to_string(type) +
                "; source=" + (p[19] > 0.5f ? "picture" : "Surface") +
                "; image_layout=" + (layout_mode ? "explicit" : "omitted") +
                "; vertical_flip=" + (layout_mode == 2 ? "1" : "0"));
        }
    }
    state.count = count;
    return JNI_TRUE;
}

extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_layerCount(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    return state.count;
}

/** Godot created its instance with XR_KHR_composition_layer_color_scale_bias (layer_extensions.cpp). */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_colorScaleBias(JNIEnv*, jclass) {
    return thru3d_color_scale_bias_enabled() ? JNI_TRUE : JNI_FALSE;
}

/** Godot created its instance with XR_QIYU_passthrough (layer_extensions.cpp; diagnostics). */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_qiyuPassthrough(JNIEnv*, jclass) {
    return thru3d_qiyu_passthrough_enabled() ? JNI_TRUE : JNI_FALSE;
}

/** Whether this launch tries the runtime's hand interaction (layer_extensions.cpp): 0, 1 or 2. */
extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_handTrial(JNIEnv*, jclass) {
    return thru3d_hand_trial_state();
}

/** Whether this launch uses gaze and pinch (layer_extensions.cpp): 0, 1 or 2. */
extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_gazePinch(JNIEnv*, jclass) {
    return thru3d_gaze_state();
}

/** Starts (or pauses) QIYU passthrough. Returns the passthrough composition layer's address for
 * Godot's frame end beneath every other layer, 0 when paused or the extension is absent, or a
 * negative XrResult when the runtime refused. */
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_qiyuPassthroughLayer(JNIEnv*, jclass, jboolean enabled) {
    std::lock_guard<std::mutex> lock(mutex);
    if (!thru3d_qiyu_passthrough_enabled() || state.session == XR_NULL_HANDLE) return 0;
    if (!enabled) {
        if (qiyu.layer != XR_NULL_HANDLE) qiyu.layer_pause(qiyu.layer);
        if (qiyu.passthrough != XR_NULL_HANDLE) qiyu.pause(qiyu.passthrough);
        return 0;
    }
    XrResult result = XR_SUCCESS;
    try {
        if (qiyu.passthrough == XR_NULL_HANDLE) {
            qiyu.start = proc<PFN_xrPassthroughStartFB>("xrPassthroughStartQIYU");
            qiyu.pause = proc<PFN_xrPassthroughPauseFB>("xrPassthroughPauseQIYU");
            qiyu.resume = proc<PFN_xrPassthroughLayerResumeFB>("xrPassthroughLayerResumeQIYU");
            qiyu.layer_pause = proc<PFN_xrPassthroughLayerPauseFB>("xrPassthroughLayerPauseQIYU");
            XrPassthroughCreateInfoFB info{};
            info.type = kQiyuPassthroughCreateInfo;
            info.flags = XR_PASSTHROUGH_IS_RUNNING_AT_CREATION_BIT_FB;
            result = proc<PFN_xrCreatePassthroughFB>("xrCreatePassthroughQIYU")(state.session, &info, &qiyu.passthrough);
            if (XR_FAILED(result)) { qiyu.passthrough = XR_NULL_HANDLE; throw std::runtime_error("xrCreatePassthroughQIYU"); }
        }
        // Creation's running flag is stored but not acted on: start explicitly, then also on resume.
        result = qiyu.start(qiyu.passthrough);
        if (XR_FAILED(result)) throw std::runtime_error("xrPassthroughStartQIYU");
        if (qiyu.layer == XR_NULL_HANDLE) {
            XrPassthroughLayerCreateInfoFB info{};
            info.type = kQiyuPassthroughLayerCreateInfo;
            info.passthrough = qiyu.passthrough;
            info.flags = XR_PASSTHROUGH_IS_RUNNING_AT_CREATION_BIT_FB;
            info.purpose = XR_PASSTHROUGH_LAYER_PURPOSE_RECONSTRUCTION_FB;
            result = proc<PFN_xrCreatePassthroughLayerFB>("xrCreatePassthroughLayerQIYU")(state.session, &info, &qiyu.layer);
            if (XR_FAILED(result)) { qiyu.layer = XR_NULL_HANDLE; throw std::runtime_error("xrCreatePassthroughLayerQIYU"); }
        }
        result = qiyu.resume(qiyu.layer);
        if (XR_FAILED(result)) throw std::runtime_error("xrPassthroughLayerResumeQIYU");
        // Unlike FB, an unstyled layer is submitted at opacity 0: the camera runs but shows as black.
        if (!qiyu.styled) {
            XrPassthroughStyleFB style{};
            style.type = kQiyuPassthroughStyle;
            style.textureOpacityFactor = 1.0f;
            result = proc<PFN_xrPassthroughLayerSetStyleFB>("xrPassthroughLayerSetStyleQIYU")(qiyu.layer, &style);
            if (XR_FAILED(result)) throw std::runtime_error("xrPassthroughLayerSetStyleQIYU");
            qiyu.styled = true;
        }
    } catch (const std::exception& failure) {
        log(ANDROID_LOG_WARN, std::string(failure.what()) + " failed: " + std::to_string(result));
        return XR_FAILED(result) ? static_cast<jlong>(result) : static_cast<jlong>(XR_ERROR_FUNCTION_UNSUPPORTED);
    }
    qiyu.composition = {};
    qiyu.composition.type = kQiyuCompositionLayerPassthrough;
    qiyu.composition.flags = XR_COMPOSITION_LAYER_BLEND_TEXTURE_SOURCE_ALPHA_BIT;
    qiyu.composition.space = state.space;
    qiyu.composition.layerHandle = qiyu.layer;
    return static_cast<jlong>(reinterpret_cast<uintptr_t>(&qiyu.composition));
}

/** The runtime's instance extensions, space separated (diagnostics: which layer features exist). */
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_runtimeExtensions(JNIEnv* env, jclass) {
    std::string names;
    std::lock_guard<std::mutex> lock(mutex);
    PFN_xrVoidFunction function = nullptr;
    if (state.get_proc && XR_SUCCEEDED(state.get_proc(XR_NULL_HANDLE, "xrEnumerateInstanceExtensionProperties", &function)) && function) {
        auto enumerate = reinterpret_cast<PFN_xrEnumerateInstanceExtensionProperties>(function);
        uint32_t count = 0;
        if (XR_SUCCEEDED(enumerate(nullptr, 0, &count, nullptr)) && count > 0) {
            XrExtensionProperties blank{};
            blank.type = XR_TYPE_EXTENSION_PROPERTIES;
            std::vector<XrExtensionProperties> properties(count, blank);
            if (XR_SUCCEEDED(enumerate(nullptr, count, &count, properties.data()))) {
                for (uint32_t i = 0; i < count; ++i) {
                    if (!names.empty()) names += ' ';
                    names += properties[i].extensionName;
                }
            }
        }
    }
    return env->NewStringUTF(names.c_str());
}

/** Stable address of layer i, read by Godot's frame end on its render thread. */
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_layerAddress(JNIEnv*, jclass, jint index) {
    if (index < 0 || index >= kMaxLayers) return 0;
    return static_cast<jlong>(reinterpret_cast<uintptr_t>(&state.layers[index]));
}

namespace {
/** The swapchain [info] describes and its textures, into an empty slot. */
XrResult create_picture(Picture& p, const XrSwapchainCreateInfo& info) {
    XrResult result = state.create_swapchain(state.session, &info, &p.image);
    if (XR_FAILED(result)) { p.image = XR_NULL_HANDLE; return result; }
    uint32_t count = 0;
    state.enumerate_images(p.image, 0, &count, nullptr);
    std::vector<XrSwapchainImageOpenGLESKHR> images(count);
    for (auto& image : images) { image = {}; image.type = XR_TYPE_SWAPCHAIN_IMAGE_OPENGL_ES_KHR; }
    result = state.enumerate_images(p.image, count, &count, reinterpret_cast<XrSwapchainImageBaseHeader*>(images.data()));
    if (XR_FAILED(result) || count == 0) { destroy_image(p); return XR_FAILED(result) ? result : XR_ERROR_RUNTIME_FAILURE; }
    for (const auto& image : images) p.textures.push_back(image.image);
    p.width = static_cast<int>(info.width); p.height = static_cast<int>(info.height); p.levels = static_cast<int>(info.mipCount);
    p.is_static = (info.createFlags & XR_SWAPCHAIN_CREATE_STATIC_IMAGE_BIT) != 0;
    return XR_SUCCESS;
}
bool format_offered(int64_t format) {
    PFN_xrVoidFunction function = nullptr;
    if (!state.get_proc || XR_FAILED(state.get_proc(state.instance, "xrEnumerateSwapchainFormats", &function)) || !function) return false;
    auto enumerate = reinterpret_cast<PFN_xrEnumerateSwapchainFormats>(function);
    uint32_t count = 0;
    if (XR_FAILED(enumerate(state.session, 0, &count, nullptr)) || count == 0) return false;
    std::vector<int64_t> formats(count);
    if (XR_FAILED(enumerate(state.session, count, &count, formats.data()))) return false;
    return std::find(formats.begin(), formats.end(), format) != formats.end();
}
}

/** Whether the runtime takes ETC2 pictures at all, asked before the work of making one. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_compressedOffered(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    return state.session != XR_NULL_HANDLE && format_offered(GL_COMPRESSED_SRGB8_ETC2) ? JNI_TRUE : JNI_FALSE;
}

/** A static ETC2 picture (sRGB) for uploadCompressed. False, with the slot empty, where the runtime does not
 * list the format or the size: past its limit Quest 3 creates and fills one, then shows it black. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_createCompressedImage(JNIEnv*, jclass, jint slot, jint width, jint height, jint levels) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* p = picture(slot);
    if (!p || !state.create_swapchain || state.session == XR_NULL_HANDLE || width <= 0 || height <= 0 || levels < 1 || levels > 15) return JNI_FALSE;
    drop_layers_of(p->image);
    destroy_image(*p);
    if (static_cast<uint32_t>(width) > state.limits.maxSwapchainImageWidth || static_cast<uint32_t>(height) > state.limits.maxSwapchainImageHeight) {
        log(ANDROID_LOG_WARN, "compressed picture " + std::to_string(width) + "x" + std::to_string(height) + " exceeds the runtime's limit"); return JNI_FALSE;
    }
    if (!format_offered(GL_COMPRESSED_SRGB8_ETC2)) { log(ANDROID_LOG_WARN, "the runtime offers no ETC2 swapchain"); return JNI_FALSE; }
    XrSwapchainCreateInfo info{};
    info.type = XR_TYPE_SWAPCHAIN_CREATE_INFO;
    info.createFlags = XR_SWAPCHAIN_CREATE_STATIC_IMAGE_BIT;
    info.usageFlags = XR_SWAPCHAIN_USAGE_SAMPLED_BIT; // a compressed texture can be no render target
    info.format = GL_COMPRESSED_SRGB8_ETC2;
    info.sampleCount = 1; info.faceCount = 1; info.arraySize = 1;
    info.width = static_cast<uint32_t>(width); info.height = static_cast<uint32_t>(height); info.mipCount = static_cast<uint32_t>(levels);
    const XrResult result = create_picture(*p, info);
    if (XR_FAILED(result)) { log(ANDROID_LOG_WARN, "compressed picture swapchain failed: " + std::to_string(result)); return JNI_FALSE; }
    p->compressed = true;
    return JNI_TRUE;
}

/** Rows [y, y + rows) of one level of the acquired ETC2 picture from [offset] of a direct buffer: whole
 * blocks, short only at the level's last row. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_uploadCompressed(JNIEnv* env, jclass, jint slot, jint level, jint y, jint rows, jobject buffer, jlong offset) {
    std::lock_guard<std::mutex> lock(mutex);
    const Picture* p = picture(slot);
    if (!p || !p->compressed || !p->acquired || !buffer || level < 0 || level >= p->levels || y < 0 || y % 4 || rows <= 0) return JNI_FALSE;
    const int width = std::max(1, p->width >> level), height = std::max(1, p->height >> level);
    if (rows > height - y || (rows % 4 && y + rows != height)) return JNI_FALSE;
    const jlong size = static_cast<jlong>((width + 3) / 4) * ((rows + 3) / 4) * 8;
    const char* data = static_cast<const char*>(env->GetDirectBufferAddress(buffer));
    if (!data || offset < 0 || offset > env->GetDirectBufferCapacity(buffer) - size) return JNI_FALSE;
    while (glGetError() != GL_NO_ERROR) {}
    {
        GlState saved;
        glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
        glBindTexture(GL_TEXTURE_2D, p->acquired);
        glCompressedTexSubImage2D(GL_TEXTURE_2D, level, 0, y, width, rows, GL_COMPRESSED_SRGB8_ETC2, static_cast<GLsizei>(size), data + offset);
    }
    const GLenum error = glGetError();
    if (error != GL_NO_ERROR) log(ANDROID_LOG_WARN, "compressed picture level " + std::to_string(level) + " row " + std::to_string(y) + " GL error " + std::to_string(error));
    return error == GL_NO_ERROR ? JNI_TRUE : JNI_FALSE;
}

/** A new RGBA picture swapchain (sRGB, like the pictures Godot holds); the previous one is destroyed.
 * levels: mip levels (photos); isStatic: written once (photos) instead of once per frame. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_createImage(JNIEnv* env, jclass, jint slot, jint width, jint height, jint levels, jboolean is_static) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target) { fail(env, "Picture slot invalid"); return JNI_FALSE; }
    Picture& p = *target;
    if (!state.create_swapchain || state.session == XR_NULL_HANDLE) { fail(env, "Picture layer is not bound to an OpenXR session"); return JNI_FALSE; }
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384 || levels < 1 || levels > 15) { fail(env, "Picture layer size invalid"); return JNI_FALSE; }
    if (p.image != XR_NULL_HANDLE && p.width == width && p.height == height &&
        p.levels == levels && p.is_static == (is_static == JNI_TRUE) && !p.is_static) return JNI_TRUE;
    drop_layers_of(p.image);
    destroy_image(p);
    XrSwapchainCreateInfo info{};
    info.type = XR_TYPE_SWAPCHAIN_CREATE_INFO;
    info.createFlags = is_static == JNI_TRUE ? XR_SWAPCHAIN_CREATE_STATIC_IMAGE_BIT : 0;
    info.usageFlags = XR_SWAPCHAIN_USAGE_SAMPLED_BIT | XR_SWAPCHAIN_USAGE_COLOR_ATTACHMENT_BIT | XR_SWAPCHAIN_USAGE_TRANSFER_DST_BIT;
    info.format = GL_SRGB8_ALPHA8;
    info.sampleCount = 1; info.faceCount = 1; info.arraySize = 1;
    info.width = static_cast<uint32_t>(width); info.height = static_cast<uint32_t>(height); info.mipCount = static_cast<uint32_t>(levels);
    const XrResult result = create_picture(p, info);
    if (XR_FAILED(result)) { fail(env, ("xrCreateSwapchain failed: " + std::to_string(result)).c_str()); return JNI_FALSE; }
    return JNI_TRUE;
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_destroyImage(JNIEnv*, jclass, jint slot) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* p = picture(slot);
    if (!p) return;
    drop_layers_of(p->image);
    destroy_image(*p);
}

/** Trades two slots' pictures, so that one filled ahead is shown at once. Submitted layers name the swapchain,
 * not the slot: the old picture stays valid until the caller submits its layers again, in the same frame. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_swapImages(JNIEnv*, jclass, jint first, jint second) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* a = picture(first);
    Picture* b = picture(second);
    if (!a || !b || a == b || state.session == XR_NULL_HANDLE) return JNI_FALSE;
    if (first == 0 || second == 0) release_pip_projection();
    std::swap(*a, *b);
    return JNI_TRUE;
}

/** Acquires (and waits for) the next picture image; its GL texture name, 0 on failure. */
extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_acquireImage(JNIEnv*, jclass, jint slot) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target) return 0;
    Picture& p = *target;
    if (p.image == XR_NULL_HANDLE || p.acquired) return static_cast<jint>(p.acquired);
    uint32_t index = 0;
    if (p.waiting >= 0) index = static_cast<uint32_t>(p.waiting);
    else {
        XrSwapchainImageAcquireInfo acquire{}; acquire.type = XR_TYPE_SWAPCHAIN_IMAGE_ACQUIRE_INFO;
        if (XR_FAILED(state.acquire_image(p.image, &acquire, &index)) || index >= p.textures.size()) return 0;
    }
    // Bounded: this runs on the render thread under the layer mutex. A runtime that keeps the image
    // (a PICO 4 Pro user saw AI passthrough freeze the app with drifting controllers) skips this
    // frame's update instead of stopping every frame; the same image is waited on again next time.
    XrSwapchainImageWaitInfo wait{}; wait.type = XR_TYPE_SWAPCHAIN_IMAGE_WAIT_INFO; wait.timeout = 50'000'000;
    const XrResult waited = state.wait_image(p.image, &wait);
    if (waited == XR_TIMEOUT_EXPIRED) {
        p.waiting = static_cast<int>(index);
        if (p.timeouts++ % 100 == 0)
            log(ANDROID_LOG_WARN, "picture slot " + std::to_string(slot) + " image wait timed out (" + std::to_string(p.timeouts) + " times)");
        return 0;
    }
    p.waiting = -1;
    if (XR_FAILED(waited)) {
        XrSwapchainImageReleaseInfo release{}; release.type = XR_TYPE_SWAPCHAIN_IMAGE_RELEASE_INFO;
        state.release_image(p.image, &release);
        return 0;
    }
    p.acquired = p.textures[index];
    return static_cast<jint>(p.acquired);
}

/** Generates the mip chain of the acquired image (when it has levels) and releases it to the compositor. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_releaseImage(JNIEnv*, jclass, jint slot, jboolean mipmaps) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !target->acquired) return JNI_FALSE;
    Picture& p = *target;
    if (mipmaps == JNI_TRUE && p.levels > 1 && !p.compressed) {
        GlState saved;
        glBindTexture(GL_TEXTURE_2D, p.acquired); glGenerateMipmap(GL_TEXTURE_2D);
    }
    XrSwapchainImageReleaseInfo release{}; release.type = XR_TYPE_SWAPCHAIN_IMAGE_RELEASE_INFO;
    const bool ok = XR_SUCCEEDED(state.release_image(p.image, &release));
    p.acquired = 0;
    return ok && glGetError() == GL_NO_ERROR ? JNI_TRUE : JNI_FALSE;
}

/** Rows [y, y + rows) of level 0 of the acquired image from tightly packed RGBA8 (channels 4) or
 * RGB8 (channels 3, expanded here: JPEG photos decode to RGB, a full RGBA copy would double memory). */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_uploadRows(JNIEnv* env, jclass, jint slot, jint y, jint rows, jbyteArray pixels, jint channels) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target) return JNI_FALSE;
    Picture& p = *target;
    if (!p.acquired || !pixels || y < 0 || rows <= 0 || y + rows > p.height || (channels != 3 && channels != 4) ||
        env->GetArrayLength(pixels) != static_cast<jsize>(rows) * p.width * channels) return JNI_FALSE;
    using Clock = std::chrono::steady_clock;
    const auto t0 = Clock::now();
    jbyte* source = env->GetByteArrayElements(pixels, nullptr);
    if (!source) return JNI_FALSE;
    const auto t1 = Clock::now();
    std::vector<jbyte> expanded;
    const jbyte* data = source;
    if (channels == 3) {
        const size_t count = static_cast<size_t>(rows) * p.width;
        expanded.resize(count * 4);
        for (size_t i = 0; i < count; ++i) {
            expanded[i * 4] = source[i * 3]; expanded[i * 4 + 1] = source[i * 3 + 1];
            expanded[i * 4 + 2] = source[i * 3 + 2]; expanded[i * 4 + 3] = static_cast<jbyte>(0xff);
        }
        data = expanded.data();
    }
    const auto t2 = Clock::now();
    {
        GlState saved;
        glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
        glPixelStorei(GL_UNPACK_ALIGNMENT, 1); glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
        glPixelStorei(GL_UNPACK_SKIP_ROWS, 0); glPixelStorei(GL_UNPACK_SKIP_PIXELS, 0);
        glBindTexture(GL_TEXTURE_2D, p.acquired);
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, y, p.width, rows, GL_RGBA, GL_UNSIGNED_BYTE, data);
    }
    const auto t3 = Clock::now();
    env->ReleaseByteArrayElements(pixels, source, JNI_ABORT);
    const auto us = [](auto a, auto b) { return std::to_string(std::chrono::duration_cast<std::chrono::microseconds>(b - a).count()); };
    if (y == 0) log(ANDROID_LOG_INFO, "uploadRows first slice: elements " + us(t0, t1) + "us expand " + us(t1, t2) + "us gl " + us(t2, t3) + "us");
    return glGetError() == GL_NO_ERROR ? JNI_TRUE : JNI_FALSE;
}

/** GPU copy of a whole RGBA8 GL_TEXTURE_2D band (image width x rows) into level 0 of the acquired image at row y:
 * photos arrive as Godot textures of a few rows each, so no pixel data crosses JNI. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_copyBand(JNIEnv*, jclass, jint slot, jint texture, jint y, jint rows) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target) return JNI_FALSE;
    Picture& p = *target;
    if (!p.acquired || texture <= 0 || y < 0 || rows <= 0 || y + rows > p.height || !glIsTexture(static_cast<GLuint>(texture)))
        return JNI_FALSE;
    while (glGetError() != GL_NO_ERROR) {}
    glCopyImageSubData(static_cast<GLuint>(texture), GL_TEXTURE_2D, 0, 0, 0, 0,
                       p.acquired, GL_TEXTURE_2D, 0, 0, y, 0, p.width, rows, 1);
    const GLenum error = glGetError();
    if (error != GL_NO_ERROR) log(ANDROID_LOG_WARN, "copyBand GL error " + std::to_string(error));
    return error == GL_NO_ERROR ? JNI_TRUE : JNI_FALSE;
}

/** GPU copy of a whole GL_TEXTURE_2D (same size, RGBA8) into level 0 of the acquired image. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_copyTexture(JNIEnv*, jclass, jint slot, jint texture) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target) return JNI_FALSE;
    Picture& p = *target;
    if (!p.acquired || texture <= 0 || !glIsTexture(static_cast<GLuint>(texture))) {
        log(ANDROID_LOG_WARN, "copyTexture: texture " + std::to_string(texture) + " not copyable (acquired " + std::to_string(p.acquired) + ")");
        return JNI_FALSE;
    }
    while (glGetError() != GL_NO_ERROR) {}
    glCopyImageSubData(static_cast<GLuint>(texture), GL_TEXTURE_2D, 0, 0, 0, 0,
                       p.acquired, GL_TEXTURE_2D, 0, 0, 0, 0, p.width, p.height, 1);
    const GLenum error = glGetError();
    if (error != GL_NO_ERROR) {
        GLint format = 0, width = 0, height = 0;
        { GlState saved; glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(texture));
          glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_INTERNAL_FORMAT, &format);
          glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_WIDTH, &width); glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_HEIGHT, &height); }
        log(ANDROID_LOG_WARN, "copyTexture GL error " + std::to_string(error) + " source format 0x" + std::to_string(format) + " " + std::to_string(width) + "x" + std::to_string(height) + " into " + std::to_string(p.width) + "x" + std::to_string(p.height));
    }
    return error == GL_NO_ERROR ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_compositorLimits(JNIEnv* env, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    const auto& p = state.limits;
    return env->NewStringUTF((std::to_string(p.maxLayerCount) + " " + std::to_string(p.maxSwapchainImageWidth) + " " + std::to_string(p.maxSwapchainImageHeight)).c_str());
}

namespace {
struct PipUniform { const char* name; int components; bool integer; };
// Packed request ABI: 86 common floats (original 43, text count, eight rectangles, opacity and the eyes' shares) followed by three windows of 16 floats.
// The order is COMMON in video_pip_compositor.gd. Both sides also read values by position: add new ones at the end, on both.
constexpr PipUniform pip_common[] = {
    {"video_geometry",1,true}, {"stereo_sbs",1,true}, {"top_bottom",1,true}, {"stereo_half",1,true},
    {"swap_eyes",1,true}, {"viewing_eye",1,true}, {"rotation_degrees",1,true}, {"fisheye_fov",1,false},
    {"source_size",2,false}, {"color_uv_scale",2,false}, {"stereo_offset",2,false},
    {"alpha_enabled",1,true}, {"depth_enabled",1,true}, {"depth_shift",1,false}, {"depth_convergence",1,false},
    {"alpha_edge",2,false}, {"model_size",2,false}, {"model_content_rect",4,false},
    {"packed_alpha",1,true}, {"packed_size",2,false}, {"packed_color",1,true}, {"grade_enabled",1,true},
    {"grade_gain",3,false}, {"grade_gamma",3,false}, {"grade_offset",3,false},
    {"grade_contrast",1,false}, {"grade_saturation",1,false}, {"sharpness",1,false},
    {"depth_text_count",1,true}, {"depth_text_regions[0]",4,false}, {"depth_text_regions[1]",4,false},
    {"depth_text_regions[2]",4,false}, {"depth_text_regions[3]",4,false}, {"depth_text_regions[4]",4,false},
    {"depth_text_regions[5]",4,false}, {"depth_text_regions[6]",4,false}, {"depth_text_regions[7]",4,false},
    {"depth_text_weights0",4,false}, {"depth_text_weights1",4,false}, {"depth_eyes",2,false}
};
constexpr PipUniform pip_window[] = {
    {"pip_center",2,false}, {"pip_span",2,false}, {"pip_forward",3,false},
    {"pip_right",3,false}, {"pip_up",3,false}, {"pip_tangent",2,false}, {"pip_viewing_eye",1,true}
};
template <size_t N>
constexpr size_t pip_components(const PipUniform (&uniforms)[N]) {
    size_t count = 0;
    for (const auto& uniform : uniforms) count += uniform.components;
    return count;
}
constexpr size_t kPipWindowFloats = pip_components(pip_window);
using PipCommon = std::array<float, pip_components(pip_common)>;
using PipWindows = std::array<float, 3 * kPipWindowFloats>;
// Keep the full request separate from output properties. A flattened, fixed-size
// key previously overwrote DrawState when the common shader parameters grew.
struct PipMainTimingKey {
    PipCommon common{};
    int width = 0, height = 0, eyes = 0;
    bool external = false;
    bool operator==(const PipMainTimingKey& other) const {
        return common == other.common && width == other.width && height == other.height &&
            eyes == other.eyes && external == other.external;
    }
};
struct PipProgram {
    GLuint program = 0;
    std::array<GLint, std::size(pip_common)> common{};
    std::array<GLint, std::size(pip_window)> window{};
    GLint origin = -1, size = -1, eye = -1, raw = -1, whole = -1, span = -1, pip = -1;
    GLint make_map = -1, cached = -1;
};
PipProgram pip_programs[2];
GLuint pip_sampler = 0, pip_framebuffer = 0;
struct PipProjection {
    GLuint texture = 0;
    EGLContext context = EGL_NO_CONTEXT;
    std::array<float,6> key{};
    bool valid = false;
    bool failed = false;
} pip_projection;
void release_pip_projection() {
    pip_projection.valid=false; pip_projection.failed=false;
    if (pip_projection.context==eglGetCurrentContext() && pip_projection.texture) {
        glDeleteTextures(1,&pip_projection.texture); pip_projection.texture=0;
    }
}
uint64_t pip_renders = 0, pip_cpu_us = 0;
uint64_t main_cpu_us = 0;
int pip_draws = 0;
bool pip_sample_requested = false;
std::vector<int> pip_sample_pixels;
bool main_sample_requested = false;
std::vector<int> main_sample_pixels;
struct PipTimer {
    struct Query { GLuint id=0; bool pending=false, valid=true; };
    std::array<Query,8> queries{};
    std::array<uint64_t,120> samples{};
    size_t sample_count=0, cursor=0;
    EGLContext context=EGL_NO_CONTEXT;
    PFNGLGETQUERYOBJECTUI64VEXTPROC result=nullptr;
    PFNGLGENQUERIESEXTPROC gen=nullptr;
    PFNGLBEGINQUERYEXTPROC begin_query=nullptr;
    PFNGLENDQUERYEXTPROC end_query=nullptr;
    PFNGLGETQUERYIVEXTPROC query_info=nullptr;
    PFNGLGETQUERYOBJECTUIVEXTPROC query_value=nullptr;
    bool running=false;
    void collect() {
        if (context!=eglGetCurrentContext()) {
            queries={}; samples={}; sample_count=cursor=0; running=false; context=eglGetCurrentContext(); result=nullptr;
            GLint count=0; glGetIntegerv(GL_NUM_EXTENSIONS,&count);
            for(GLint i=0;i<count;++i) {
                const char* name=reinterpret_cast<const char*>(glGetStringi(GL_EXTENSIONS,static_cast<GLuint>(i)));
                if (name && std::strcmp(name,"GL_EXT_disjoint_timer_query")==0)
                    result=reinterpret_cast<PFNGLGETQUERYOBJECTUI64VEXTPROC>(eglGetProcAddress("glGetQueryObjectui64vEXT"));
            }
            gen=reinterpret_cast<PFNGLGENQUERIESEXTPROC>(eglGetProcAddress("glGenQueriesEXT"));
            begin_query=reinterpret_cast<PFNGLBEGINQUERYEXTPROC>(eglGetProcAddress("glBeginQueryEXT"));
            end_query=reinterpret_cast<PFNGLENDQUERYEXTPROC>(eglGetProcAddress("glEndQueryEXT"));
            query_info=reinterpret_cast<PFNGLGETQUERYIVEXTPROC>(eglGetProcAddress("glGetQueryivEXT"));
            query_value=reinterpret_cast<PFNGLGETQUERYOBJECTUIVEXTPROC>(eglGetProcAddress("glGetQueryObjectuivEXT"));
            if (!gen || !begin_query || !end_query || !query_info || !query_value) result=nullptr;
        }
        if (!result) return;
        GLint disjoint=0; glGetIntegerv(GL_GPU_DISJOINT_EXT,&disjoint);
        if (disjoint) { sample_count=0; for(auto& q:queries) if (q.pending) q.valid=false; }
        for(auto& q:queries) if (q.pending) {
            GLuint ready=0; query_value(q.id,GL_QUERY_RESULT_AVAILABLE_EXT,&ready);
            if (!ready) continue;
            GLuint64 elapsed=0; result(q.id,GL_QUERY_RESULT,&elapsed); q.pending=false;
            if (!disjoint && q.valid) { samples[sample_count%samples.size()]=elapsed/1000; ++sample_count; }
        }
    }
    void begin() {
        collect(); if (!result) return;
        GLint current=0; query_info(GL_TIME_ELAPSED_EXT,GL_CURRENT_QUERY_EXT,&current);
        if (current) return; // never nest in a profiler's timer
        for(size_t i=0;i<queries.size();++i) {
            cursor=(cursor+1)%queries.size(); auto& q=queries[cursor];
            if (q.pending) continue;
            if (!q.id) gen(1,&q.id);
            begin_query(GL_TIME_ELAPSED_EXT,q.id); q.valid=true; running=true; return;
        }
    }
    void restart_samples() {
        collect(); samples={}; sample_count=0;
        for(auto& q:queries) if(q.pending) q.valid=false;
    }
    void end() {
        if (!running) return;
        end_query(GL_TIME_ELAPSED_EXT); queries[cursor].pending=true; running=false;
    }
    uint64_t p95() const {
        const size_t count=std::min(sample_count,samples.size());
        if (!count) return 0;
        auto sorted=samples; std::sort(sorted.begin(),sorted.begin()+count);
        return sorted[std::min(count-1,(count*95)/100)];
    }
} pip_timer, main_timer;
PipMainTimingKey main_timing_key{};
EGLContext main_timing_context=EGL_NO_CONTEXT;

PipProgram* pip_program(bool external) {
    auto& p = pip_programs[external ? 1 : 0];
    if (p.program && glIsProgram(p.program)) return &p;
    p = PipProgram{};
    constexpr const char* vertex = "#version 300 es\nvoid main() { vec2 p=vec2(float((gl_VertexID<<1)&2),float(gl_VertexID&2)); gl_Position=vec4(p*2.0-1.0,0.0,1.0); }\n";
    const GLuint vs = compile(GL_VERTEX_SHADER, vertex);
    const GLuint fs = compile(GL_FRAGMENT_SHADER, external ? video_rvm_pair_oes_atlas : video_rvm_pair_atlas);
    if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return nullptr; }
    p.program = glCreateProgram(); glAttachShader(p.program, vs); glAttachShader(p.program, fs); glLinkProgram(p.program);
    glDeleteShader(vs); glDeleteShader(fs);
    GLint ok = 0; glGetProgramiv(p.program, GL_LINK_STATUS, &ok);
    if (!ok) { log(ANDROID_LOG_WARN, "PiP atlas shader does not link"); glDeleteProgram(p.program); p.program = 0; return nullptr; }
    for (size_t i=0; i<p.common.size(); ++i) p.common[i] = glGetUniformLocation(p.program, pip_common[i].name);
    for (size_t i=0; i<p.window.size(); ++i) p.window[i] = glGetUniformLocation(p.program, pip_window[i].name);
    p.origin=glGetUniformLocation(p.program,"atlas_origin"); p.size=glGetUniformLocation(p.program,"atlas_size");
    p.eye=glGetUniformLocation(p.program,"atlas_eye"); p.raw=glGetUniformLocation(p.program,"atlas_raw");
    p.whole=glGetUniformLocation(p.program,"atlas_main"); p.span=glGetUniformLocation(p.program,"atlas_span");
    p.pip=glGetUniformLocation(p.program,"pip_enabled");
    p.make_map=glGetUniformLocation(p.program,"atlas_make_map"); p.cached=glGetUniformLocation(p.program,"atlas_cached");
    glUseProgram(p.program);
    glUniform1i(glGetUniformLocation(p.program,"color_texture"),0);
    glUniform1i(glGetUniformLocation(p.program,"alpha_texture"),1);
    glUniform1i(glGetUniformLocation(p.program,"atlas_projection"),2);
    glUniform1i(glGetUniformLocation(p.program,"pip_enabled"),1);
    return &p;
}
void pip_uniform(GLint location, const PipUniform& descriptor, const float* v) {
    if (location < 0) return;
    if (descriptor.integer) glUniform1i(location, static_cast<GLint>(v[0]));
    else if (descriptor.components == 1) glUniform1f(location,v[0]);
    else if (descriptor.components == 2) glUniform2fv(location,1,v);
    else if (descriptor.components == 3) glUniform3fv(location,1,v);
    else glUniform4fv(location,1,v);
}
// A small float UV map is generated once with the production projection itself.
// Cache only the smooth 180..240-degree domain; other lenses use the analytic path.
bool prepare_pip_projection(PipProgram& program, const PipCommon& v, GLuint destination) {
    if (v[0]!=2 || v[7]<180 || v[7]>240) return false;
    const EGLContext current=eglGetCurrentContext();
    if (pip_projection.context!=current) { pip_projection=PipProjection{}; pip_projection.context=current; }
    static const bool filterable=[] {
        GLint count=0; glGetIntegerv(GL_NUM_EXTENSIONS,&count);
        for (GLint i=0;i<count;++i) if (std::strcmp(reinterpret_cast<const char*>(glGetStringi(GL_EXTENSIONS,i)),"GL_OES_texture_float_linear")==0) return true;
        return false;
    }();
    if (!filterable) return false;
    const std::array<float,6> key{v[1],v[2],v[3],v[7],v[8],v[9]};
    if (pip_projection.failed && pip_projection.key==key) return false;
    glActiveTexture(GL_TEXTURE2); glBindSampler(2,pip_sampler);
    if (!pip_projection.valid || pip_projection.key!=key) {
        if (!pip_projection.texture) {
            glGenTextures(1,&pip_projection.texture); glBindTexture(GL_TEXTURE_2D,pip_projection.texture);
            glTexStorage2D(GL_TEXTURE_2D,1,GL_RG32F,1025,1025);
        }
        // Do not sample the texture while drawing into it.
        glBindTexture(GL_TEXTURE_2D,0);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,pip_projection.texture,0);
        const bool complete=glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
        if (complete) {
            glUniform1i(program.make_map,1); glUniform1i(program.cached,0);
            glViewport(0,0,1025,1025); glDrawArrays(GL_TRIANGLES,0,3);
        }
        const bool okay=complete && glGetError()==GL_NO_ERROR;
        while (glGetError()!=GL_NO_ERROR) {}
        glUniform1i(program.make_map,0);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,destination,0);
        pip_projection.valid=okay; pip_projection.key=key; pip_projection.failed=false;
        if (!okay) { release_pip_projection(); pip_projection.failed=true; return false; }
    }
    glBindTexture(GL_TEXTURE_2D,pip_projection.texture);
    return true;
}
} // namespace

/** Static PiP inward masks, redrawn only when the window's feather UV changes.
 * Uses the same image slot/lifecycle as the alternate video atlas, never a decoder copy. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_renderPipFeatherMask(JNIEnv* env, jclass, jint slot, jfloatArray feathers) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !target->acquired || !feathers || env->GetArrayLength(feathers) != 6 ||
        target->width < 40 || target->height % 3 || target->height / 3 < 40) return JNI_FALSE;
    std::array<float,6> edges{};
    env->GetFloatArrayRegion(feathers,0,6,edges.data());
    for (float v : edges) if (!std::isfinite(v) || v <= 0 || v >= 0.5f) return JNI_FALSE;
    static EGLContext context = EGL_NO_CONTEXT;
    static GLuint program = 0, framebuffer = 0;
    if (context != eglGetCurrentContext()) { context = eglGetCurrentContext(); program = framebuffer = 0; }
    while (glGetError() != GL_NO_ERROR) {}
    DrawState saved;
    if (!program) {
        const GLuint vs = compile(GL_VERTEX_SHADER,pip_feather_vertex), fs = compile(GL_FRAGMENT_SHADER,pip_feather_fragment);
        if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return JNI_FALSE; }
        program = glCreateProgram(); glAttachShader(program,vs); glAttachShader(program,fs); glLinkProgram(program);
        glDeleteShader(vs); glDeleteShader(fs);
        GLint linked = 0; glGetProgramiv(program,GL_LINK_STATUS,&linked);
        if (!linked) { glDeleteProgram(program); program = 0; return JNI_FALSE; }
    }
    if (!framebuffer) glGenFramebuffers(1,&framebuffer);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,framebuffer);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,target->acquired,0);
    if (glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) return JNI_FALSE;
    glDisable(GL_BLEND); glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE);
    glDisable(GL_STENCIL_TEST); glDisable(GL_DITHER); glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
    glBindVertexArray(0); glUseProgram(program);
    const int row_height = target->height / 3;
    glUniform2f(glGetUniformLocation(program,"tile_size"),target->width - 4,row_height - 4);
    for (int row = 0; row < 3; ++row) {
        glViewport(0,row * row_height,target->width,row_height);
        glUniform1f(glGetUniformLocation(program,"first_row"),static_cast<float>(row * row_height));
        glUniform2fv(glGetUniformLocation(program,"feather"),1,edges.data()+row*2);
        glDrawArrays(GL_TRIANGLES,0,3);
    }
    return glGetError() == GL_NO_ERROR ? JNI_TRUE : JNI_FALSE;
}

/** One source lease, one swapchain, up to six small draws. Rows are fixed slot IDs;
 * each eye has a duplicated two-pixel gutter. No readback, frame delay or new decoder. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_renderPip(JNIEnv* env, jclass, jint slot, jint color, jboolean external,
        jint mask, jint active, jint eyes, jfloatArray common, jfloatArray windows) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !target->acquired || color <= 0 || !glIsTexture(static_cast<GLuint>(color)) ||
        active <= 0 || active > 8 || (eyes != 1 && eyes != 2) || !common || !windows ||
        env->GetArrayLength(common) != static_cast<jsize>(PipCommon{}.size()) ||
        env->GetArrayLength(windows) != static_cast<jsize>(PipWindows{}.size())) return JNI_FALSE;
    PipCommon v{}; PipWindows w{};
    env->GetFloatArrayRegion(common,0,static_cast<jsize>(v.size()),v.data());
    env->GetFloatArrayRegion(windows,0,static_cast<jsize>(w.size()),w.data());
    for (float f:v) if (!std::isfinite(f)) return JNI_FALSE;
    for (float f:w) if (!std::isfinite(f)) return JNI_FALSE;
    if ((v[14] != 0 || v[15] != 0) && (mask <= 0 || !glIsTexture(static_cast<GLuint>(mask)))) return JNI_FALSE;
    auto& image = *target;
    const bool whole=active==8; // whole processed main frame, side-by-side output, no tile gutters
    if ((!whole && (eyes != 1 || image.height % 3)) || image.width % eyes || image.width < 40 || image.height < 60) return JNI_FALSE;
    const int width=whole ? image.width/eyes : image.width-4, height=whole ? image.height : image.height/3-4;
    const auto started=std::chrono::steady_clock::now();
    while (glGetError()!=GL_NO_ERROR) {}
    GLenum status=GL_FRAMEBUFFER_COMPLETE;
    {
        DrawState saved;
        GLint previous_external=0; glActiveTexture(GL_TEXTURE0);
        const GLenum kind=external==JNI_TRUE ? GL_TEXTURE_EXTERNAL_OES : GL_TEXTURE_2D;
        if (external==JNI_TRUE) glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES,&previous_external);
        PipProgram* program=pip_program(external==JNI_TRUE);
        if (!program) return JNI_FALSE;
        if (!pip_sampler || !glIsSampler(pip_sampler)) {
            glGenSamplers(1,&pip_sampler); glSamplerParameteri(pip_sampler,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
            glSamplerParameteri(pip_sampler,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
            glSamplerParameteri(pip_sampler,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
            glSamplerParameteri(pip_sampler,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
        }
        if (!pip_framebuffer || !glIsFramebuffer(pip_framebuffer)) glGenFramebuffers(1,&pip_framebuffer);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER,pip_framebuffer);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,image.acquired,0);
        status=glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
        if (status==GL_FRAMEBUFFER_COMPLETE) {
            glDisable(GL_BLEND); glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE);
            glDisable(GL_STENCIL_TEST); glDisable(GL_DITHER); glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
            glBindVertexArray(0); glUseProgram(program->program);
            glActiveTexture(GL_TEXTURE0); glBindTexture(kind,static_cast<GLuint>(color)); glBindSampler(0,pip_sampler);
            glActiveTexture(GL_TEXTURE1); glBindTexture(GL_TEXTURE_2D,static_cast<GLuint>(mask)); glBindSampler(1,pip_sampler);
            // Transparent output needs linear premultiplication; let the sRGB
            // attachment encode it in hardware instead of three shader pow()s.
            // Opaque output keeps the direct encoded-byte fast path.
            const bool raw=DrawState::srgb_control() && v[14]==0 && v[26]==0;
            if (raw) glDisable(DrawState::kFramebufferSrgb);
            glUniform1i(program->raw,raw ? 1 : 0); glUniform2f(program->size,static_cast<float>(width),static_cast<float>(height));
            glUniform1i(program->whole,whole ? 1 : 0); glUniform1i(program->pip,whole ? 0 : 1);
            glUniform1i(program->make_map,0); glUniform1i(program->cached,0);
            constexpr float pi=3.14159265358979323846f;
            const float span=v[0]==3 ? 2*pi : v[0]==1 ? pi : v[7]*pi/180.0f;
            glUniform2f(program->span,span,v[0]==2 ? std::min(span,pi) : pi);
            size_t offset=0;
            for(size_t i=0;i<program->common.size();++i) { pip_uniform(program->common[i],pip_common[i],v.data()+offset); offset+=pip_common[i].components; }
            if (whole) glUniform1i(program->cached,prepare_pip_projection(*program,v,image.acquired) ? 1 : 0);
            int draws=0;
            auto& timer=whole ? main_timer : pip_timer;
            if (whole) {
                const PipMainTimingKey key{v, image.width, image.height, eyes, external==JNI_TRUE};
                if (!(key==main_timing_key) || main_timing_context!=eglGetCurrentContext()) {
                    main_timer.restart_samples(); main_timing_key=key; main_timing_context=eglGetCurrentContext();
                }
            }
            timer.begin();
            for(int index=0;index<(whole ? 1 : 3);++index) if (whole || (active & (1<<index))) {
                offset=static_cast<size_t>(index)*kPipWindowFloats;
                for(size_t i=0;i<program->window.size();++i) { pip_uniform(program->window[i],pip_window[i],w.data()+offset); offset+=pip_window[i].components; }
                for(int eye=0;eye<eyes;++eye) {
                    const int gutter=whole ? 0 : 4;
                    const int x=eye*(width+gutter),y=index*(height+gutter);
                    glViewport(x,y,width+gutter,height+gutter); glUniform2f(program->origin,static_cast<float>(x),static_cast<float>(y));
                    glUniform1i(program->eye,eye); glDrawArrays(GL_TRIANGLES,0,3); ++draws;
                }
            }
            timer.end();
            if (!whole) pip_draws=draws;
            if ((pip_sample_requested && !whole) || (main_sample_requested && whole)) {
                auto& pixels=whole ? main_sample_pixels : pip_sample_pixels;
                if (whole) main_sample_requested=false; else pip_sample_requested=false;
                pixels.clear();
                GLint read=0, pack=0, row=0, skip_rows=0, skip_pixels=0;
                glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING,&read); glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING,&pack);
                glGetIntegerv(GL_PACK_ROW_LENGTH,&row); glGetIntegerv(GL_PACK_SKIP_ROWS,&skip_rows); glGetIntegerv(GL_PACK_SKIP_PIXELS,&skip_pixels);
                glBindFramebuffer(GL_READ_FRAMEBUFFER,pip_framebuffer); glBindBuffer(GL_PIXEL_PACK_BUFFER,0);
                glPixelStorei(GL_PACK_ROW_LENGTH,0); glPixelStorei(GL_PACK_SKIP_ROWS,0); glPixelStorei(GL_PACK_SKIP_PIXELS,0);
                for(int index=0;index<(whole ? 1 : 3);++index) if (whole || (active & (1<<index))) for(int eye=0;eye<eyes;++eye) {
                    std::array<uint8_t,4> rgba{};
                    const int gutter=whole ? 0 : 4, inset=whole ? 0 : 2;
                    glReadPixels(eye*(width+gutter)+inset+width/2,index*(height+gutter)+inset+height/2,1,1,GL_RGBA,GL_UNSIGNED_BYTE,rgba.data());
                    pixels.push_back(whole ? 0 : index+1); pixels.push_back(eye);
                    for(uint8_t channel:rgba) pixels.push_back(channel);
                }
                glPixelStorei(GL_PACK_ROW_LENGTH,row); glPixelStorei(GL_PACK_SKIP_ROWS,skip_rows); glPixelStorei(GL_PACK_SKIP_PIXELS,skip_pixels);
                glBindBuffer(GL_PIXEL_PACK_BUFFER,static_cast<GLuint>(pack)); glBindFramebuffer(GL_READ_FRAMEBUFFER,static_cast<GLuint>(read));
            }
        }
        if (external==JNI_TRUE) { glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_EXTERNAL_OES,static_cast<GLuint>(previous_external)); }
    }
    const GLenum error=glGetError();
    const auto cpu=static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-started).count());
    if (whole) main_cpu_us=cpu; else pip_cpu_us=cpu;
    if (status!=GL_FRAMEBUFFER_COMPLETE || error!=GL_NO_ERROR) {
        log(ANDROID_LOG_WARN,"PiP atlas draw failed: framebuffer "+std::to_string(status)+" GL "+std::to_string(error)); return JNI_FALSE;
    }
    if (!whole) ++pip_renders;
    return JNI_TRUE;
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_pipMetrics(JNIEnv* env, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    // Only read query results that are already ready; never wait for the GPU.
    pip_timer.collect(); main_timer.collect();
    return env->NewStringUTF((std::to_string(pip_cpu_us)+" "+std::to_string(pip_timer.p95())+" "+
        std::to_string(pip_timer.sample_count)+" "+std::to_string(pip_renders)+" "+std::to_string(pip_draws)+" "+
        std::to_string(main_timer.p95())+" "+std::to_string(main_timer.sample_count)+" "+std::to_string(main_cpu_us)+" "+
        std::to_string(pip_projection.valid ? 1 : 0)).c_str());
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_pipSamples(JNIEnv* env, jclass, jboolean request) {
    std::lock_guard<std::mutex> lock(mutex);
    if (request==JNI_TRUE) { pip_sample_requested=true; pip_sample_pixels.clear(); }
    std::string pixels;
    for(int value:pip_sample_pixels) { if (!pixels.empty()) pixels+=' '; pixels+=std::to_string(value); }
    return env->NewStringUTF(pixels.c_str());
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_pipMainSamples(JNIEnv* env, jclass, jboolean request) {
    std::lock_guard<std::mutex> lock(mutex);
    if (request==JNI_TRUE) { main_sample_requested=true; main_sample_pixels.clear(); }
    std::string pixels;
    for(int value:main_sample_pixels) { if (!pixels.empty()) pixels+=' '; pixels+=std::to_string(value); }
    return env->NewStringUTF(pixels.c_str());
}

/** Fisheye -> equirect for the equirect picture layer (no layer shape exists for a lens). Each view keeps
 * its place in the frame (layout 0 mono, 1 side by side, 2 top-bottom); one view spans span.x radians
 * across and span.y high. Same lens mapping as video_coordinates.gdshaderinc (equidistant, padded
 * circle, or the whole eye rectangle for half-width stereo); outside the lens is black. */
GLuint fisheye_programs[2] = {0, 0};
GLuint fisheye_sampler = 0;
/** Picture quality mode with denoising or super resolution: the remap goes to this texture first, and
 * the passes of enhance_frame take it from there to the picture image. */
GLuint fisheye_staged = 0, fisheye_staged_framebuffer = 0;
int fisheye_staged_size[2] = {0, 0};
namespace {
bool ensure_pass(GLuint& texture, GLuint& framebuffer, int& held_width, int& held_height, int width, int height);
// eyes_across/eyes_down: the frame's eye pictures (2 for a side-by-side or top-bottom pair); no pass reads
// across from one eye's picture into the other's. The rest is for the browser's page: region (x0, y0, x1,
// y1 in each eye's UV, rows as the frame's) is the part enhanced, the rest passes through as it is;
// keep_alpha carries the frame's alpha (a portrait cut out of the page); to_window draws to framebuffer
// 0 (the thread's EGL surface) in place of a target texture, rows as they are. networks: Anime4K in place
// of the denoising and EASU (the target then is the size its doublings make), its result kept for
// [frame] (-1: none) so the same frame drawn again with other sharpening or grading does not run them.
struct EnhanceSource { GLuint texture = 0; bool external = false; int width = 0, height = 0; float scale_x = 1.0f, scale_y = 1.0f;
                       int eyes_across = 1, eyes_down = 1;
                       float region[4] = {0.0f, 0.0f, 1.0f, 1.0f}; bool keep_alpha = false, to_window = false;
                       anime4k::Settings networks; long long frame = -1; };
struct Enhance;
extern Enhance enhance; // Godot's context: photos, fisheye, software and eye-buffer frames
bool enhance_frame(Enhance& e, GLuint target, int width, int height, bool linear_output, const EnhanceSource& from, float sharpen,
                   const float* grade, float denoise_step, float denoise_tolerance);
}
/** Debug only: the next remap reads its picture back, every [step]th pixel, as RGBA8 rows top-first. */
int fisheye_readback_step = 0;
std::vector<uint8_t> fisheye_readback;
int fisheye_readback_size[2] = {0, 0};
GLuint fisheye_program(bool external) {
    GLuint& program = fisheye_programs[external ? 1 : 0];
    if (program && glIsProgram(program)) return program;
    static const char* vertex = "#version 300 es\n"
        "void main() { vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }\n";
    const std::string fragment = std::string("#version 300 es\n") +
        (external ? "#extension GL_OES_EGL_image_external_essl3 : require\n" : "") +
        "precision highp float;\n" +
        (external ? "uniform samplerExternalOES source;\n" : "uniform sampler2D source;\n") +
        "uniform vec2 target; uniform vec2 source_size; uniform vec2 span; uniform vec2 uv_scale;\n"
        "uniform float fov; uniform int frame_layout; uniform int half_eyes; uniform int raw_output;\n"
        // Picture quality mode: RCAS inside window (centre and half size in one eye's picture; no size: all
        // of it), its neighbours reach away, and the player's grade. amount and boost 0: no sharpening.
        "uniform vec4 window; uniform vec2 reach; uniform float amount; uniform float boost;\n"
        // Native passthrough: the source's own mask (DeoVR six-block layout, side by side) cuts the picture
        // out, as video_rvm_pair_oes.gdshader's packed path does in the eye buffers. packed_size is the mask's
        // full size in pixels, alpha_edge the player's feather/shrink remap ((0, 1): unchanged).
        "uniform int packed; uniform vec2 packed_size; uniform vec2 alpha_edge;\n"
        "out vec4 result;\n"
        FISHEYE_LENS_GLSL
        GRADE_GLSL
        RCAS_GLSL
        "vec3 to_linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)); }\n"
        "vec3 to_encoded(vec3 c) { return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)); }\n"
        "vec2 packed_texel(vec2 m) {\n"
        "  float half_w = packed_size.x * 0.5, quarter_w = packed_size.x * 0.25, half_h = packed_size.y * 0.5;\n"
        "  float y = m.y < half_h ? source_size.y - half_h + m.y : m.y - half_h;\n"
        "  float x = m.x < half_w ? source_size.x * 0.5 - half_w * 0.5 + m.x\n"
        "    : (m.x < half_w + quarter_w ? source_size.x - quarter_w + m.x - half_w : m.x - half_w - quarter_w);\n"
        "  return (vec2(x, y) + vec2(0.5)) / source_size;\n"
        "}\n"
        "ivec2 packed_segment(vec2 m) {\n"
        "  float half_w = packed_size.x * 0.5;\n"
        "  return ivec2(m.x < half_w ? 0 : (m.x < half_w + packed_size.x * 0.25 ? 1 : 2), m.y < packed_size.y * 0.5 ? 0 : 1);\n"
        "}\n"
        "float packed_sample(vec2 m) { return texture(source, packed_texel(m) * uv_scale).r; }\n"
        // Bilinear between mask texels of this eye. Inside one block the blocks are only shifted, so one
        // filtered tap at the shifted point is the same mix; across a block border take the four texels.
        "float packed_mask(vec2 full_uv, float eye) {\n"
        "  vec2 p = clamp(full_uv * packed_size - vec2(0.5), vec2(0.0), packed_size - vec2(1.0));\n"
        "  float eye_start = eye * packed_size.x * 0.5;\n"
        "  p.x = clamp(p.x, eye_start, eye_start + packed_size.x * 0.5 - 1.0);\n"
        "  vec2 a = floor(p), b = min(a + vec2(1.0), packed_size - vec2(1.0)), f = fract(p);\n"
        "  if (packed_segment(a) == packed_segment(b)) return texture(source, packed_texel(p) * uv_scale).r;\n"
        "  return mix(mix(packed_sample(a), packed_sample(vec2(b.x, a.y)), f.x), mix(packed_sample(vec2(a.x, b.y)), packed_sample(b), f.x), f.y);\n"
        "}\n"
        // The blocks' own pixels carry mask, not picture.
        "bool reserved_color(vec2 full_uv) {\n"
        "  vec2 p = full_uv * source_size;\n"
        "  float half_w = packed_size.x * 0.5, quarter_w = packed_size.x * 0.25, half_h = packed_size.y * 0.5;\n"
        "  float center_x = source_size.x * 0.5 - half_w * 0.5;\n"
        "  return (p.y < half_h || p.y >= source_size.y - half_h)\n"
        "    && (p.x < quarter_w || p.x >= source_size.x - quarter_w || (p.x >= center_x && p.x < center_x + half_w));\n"
        "}\n"
        "void lens(float longitude, float latitude, float eye, out vec3 colour, out float alpha) {\n"
        // Outside the lens: black, and transparent when cut out by the source's mask.
        "  vec2 p; colour = vec3(0.0); alpha = packed == 1 ? 0.0 : 1.0;\n"
        "  if (!lens_point(longitude, latitude, eye, p)) return;\n"
        // The mask first: most of a cut-out picture is transparent and needs no colour read.
        "  if (packed == 1) {\n"
        "    if (reserved_color(p)) return;\n"
        "    alpha = clamp((packed_mask(p, eye) - alpha_edge.x) / max(alpha_edge.y - alpha_edge.x, 0.001), 0.0, 1.0);\n"
        "    if (alpha <= 0.0) return;\n"
        "  }\n"
        "  colour = texture(source, p * uv_scale).rgb; }\n"
        "vec3 seen(vec2 local, float eye) { vec3 c; float a; lens((local.x - 0.5) * span.x, (0.5 - local.y) * span.y, eye, c, a); return c; }\n"
        "void main() {\n"
        "  vec2 uv = gl_FragCoord.xy / target; // row 0 is the picture's top, as for every GL picture here\n"
        "  float eye = 0.0; vec2 local = uv;\n"
        "  if (frame_layout == 1) { eye = step(0.5, uv.x); local.x = uv.x * 2.0 - eye; }\n"
        "  else if (frame_layout == 2) { eye = step(0.5, uv.y); local.y = uv.y * 2.0 - eye; }\n"
        "  vec3 c; float alpha;\n"
        "  lens((local.x - 0.5) * span.x, (0.5 - local.y) * span.y, eye, c, alpha);\n"
        "  float weight = amount + boost <= 0.0 ? 0.0 : window.z <= 0.0 ? 1.0 : 1.0 - smoothstep(0.7, 1.0, length((local - window.xy) / window.zw));\n"
        "  if (weight > 0.0) c = mix(c, rcas(c, seen(local - vec2(0.0, reach.y), eye), seen(local - vec2(reach.x, 0.0), eye),\n"
        "    seen(local + vec2(reach.x, 0.0), eye), seen(local + vec2(0.0, reach.y), eye), amount, boost), weight);\n"
        "  if (packed == 1 && alpha <= 0.0) { result = vec4(0.0); return; }\n"
        "  c = grade(c);\n"
        "  if (packed == 1 && alpha < 1.0) {\n"
        // Premultiplied in light, as the compositor blends: scaling encoded values would darken the soft edge.
        "    vec3 light = to_linear(c) * alpha;\n"
        "    result = vec4(raw_output == 1 ? to_encoded(light) : light, alpha);\n"
        "  } else if (raw_output == 1) result = vec4(c, 1.0);\n"
        "  else result = vec4(to_linear(c), 1.0);\n"
        "}\n";
    const GLuint vs = compile(GL_VERTEX_SHADER, vertex), fs = compile(GL_FRAGMENT_SHADER, fragment.c_str());
    if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return 0; }
    program = glCreateProgram();
    glAttachShader(program, vs); glAttachShader(program, fs); glLinkProgram(program);
    glDeleteShader(vs); glDeleteShader(fs);
    GLint ok = 0; glGetProgramiv(program, GL_LINK_STATUS, &ok);
    if (!ok) { log(ANDROID_LOG_WARN, "fisheye program does not link"); glDeleteProgram(program); program = 0; }
    return program;
}

/** Draws the fisheye frame [texture] (GL_TEXTURE_2D, or the decoder's external image) remapped into the
 * whole acquired image of [slot]. params: layout, half_eyes (2: a VR180 frame, taken as it is), fov degrees, span x, span y (radians),
 * source width, source height, UV scale x, UV scale y; optionally then native passthrough: 1 to cut the
 * picture out by the source's six-block mask, the mask's width and height, and the edge remap's low and high
 * (the picture then carries premultiplied alpha, transparent outside the lens).
 * look (null: none) is picture quality mode: staged (1: the remap goes to a texture of the next two
 * values' width and height, which enhance_frame denoises, enlarges, sharpens and grades into the image),
 * the sharpening as on the layer copy, the window's centre and half size in one eye's picture (no size:
 * the whole picture), 1 when graded and the grade's 11 values, the denoising's step and tolerance; then monochrome film's 11 (picture_glsl.h), if any. */
jboolean remap_fisheye(JNIEnv* env, jint slot, jint texture, jboolean external, jfloatArray params, jfloatArray look) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !params || env->GetArrayLength(params) < 9) return JNI_FALSE;
    float q[22 + kMonoFloats] = {};
    const jsize look_length = look ? env->GetArrayLength(look) : 0;
    if (look_length >= 22) env->GetFloatArrayRegion(look, 0, look_length >= 22 + kMonoFloats ? 22 + kMonoFloats : 22, q); else look = nullptr;
    // The grade with monochrome film after it, as enhance_frame and the program take it.
    float g[kGradeAll] = {};
    for (int index = 0; index < kGradeFloats; ++index) g[index] = q[9 + index];
    for (int index = 0; index < kMonoFloats; ++index) g[kGradeFloats + index] = q[22 + index];
    const bool staged = look && q[0] > 0.5f && q[1] >= 1.0f && q[2] >= 1.0f;
    const float sharpen = look && !staged && q[3] > 0.0f ? q[3] : 0.0f;
    Picture& p = *target;
    if (!p.acquired || texture <= 0 || !glIsTexture(static_cast<GLuint>(texture))) {
        log(ANDROID_LOG_WARN, "remapFisheye: texture " + std::to_string(texture) + " not usable (acquired " + std::to_string(p.acquired) + ")");
        return JNI_FALSE;
    }
    float v[14] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
    env->GetFloatArrayRegion(params, 0, env->GetArrayLength(params) >= 14 ? 14 : 9, v);
    const bool packed = v[9] > 0.5f && v[10] >= 4.0f && v[11] >= 2.0f;
    const GLenum kind = external == JNI_TRUE ? GL_TEXTURE_EXTERNAL_OES : GL_TEXTURE_2D;
    while (glGetError() != GL_NO_ERROR) {}
    GLenum status = GL_FRAMEBUFFER_COMPLETE;
    {
        DrawState saved;
        GLint previous_external = 0;
        glActiveTexture(GL_TEXTURE0);
        if (kind == GL_TEXTURE_EXTERNAL_OES) glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &previous_external);
        const GLuint program = fisheye_program(kind == GL_TEXTURE_EXTERNAL_OES);
        if (!program) return JNI_FALSE;
        GLuint drawn = p.acquired;
        int width = p.width, height = p.height;
        if (staged) {
            if (!ensure_pass(fisheye_staged, fisheye_staged_framebuffer, fisheye_staged_size[0], fisheye_staged_size[1],
                             static_cast<int>(q[1]), static_cast<int>(q[2]))) return JNI_FALSE;
            drawn = fisheye_staged; width = fisheye_staged_size[0]; height = fisheye_staged_size[1];
            glActiveTexture(GL_TEXTURE0);
        }
        if (!fisheye_sampler || !glIsSampler(fisheye_sampler)) {
            glGenSamplers(1, &fisheye_sampler);
            glSamplerParameteri(fisheye_sampler, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
            glSamplerParameteri(fisheye_sampler, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
            glSamplerParameteri(fisheye_sampler, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glSamplerParameteri(fisheye_sampler, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        }
        GLuint framebuffer = 0;
        glGenFramebuffers(1, &framebuffer);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, drawn, 0);
        status = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
        if (status == GL_FRAMEBUFFER_COMPLETE) {
            glDisable(GL_BLEND); glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST);
            glDisable(GL_CULL_FACE); glDisable(GL_STENCIL_TEST); glDisable(GL_DITHER);
            glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
            glViewport(0, 0, width, height);
            glUseProgram(program);
            glBindVertexArray(0);
            glBindTexture(kind, static_cast<GLuint>(texture)); glBindSampler(0, fisheye_sampler);
            glUniform1i(glGetUniformLocation(program, "source"), 0);
            glUniform2f(glGetUniformLocation(program, "target"), static_cast<float>(width), static_cast<float>(height));
            // As on the layer copy: neighbours 1 + sharpen / 2 pixels away, here pixels of the remapped picture.
            const float reach = 1.0f + 0.5f * sharpen;
            glUniform2f(glGetUniformLocation(program, "reach"), reach / (width * (v[0] == 1.0f ? 0.5f : 1.0f)), reach / (height * (v[0] == 2.0f ? 0.5f : 1.0f)));
            glUniform1f(glGetUniformLocation(program, "amount"), sharpen < 1.0f ? sharpen : 1.0f);
            glUniform1f(glGetUniformLocation(program, "boost"), sharpen > 1.0f ? sharpen - 1.0f : 0.0f);
            glUniform4f(glGetUniformLocation(program, "window"), q[4], q[5], q[6], q[7]);
            const bool graded = look && !staged && q[8] > 0.5f;
            glUniform1i(glGetUniformLocation(program, "graded"), graded ? 1 : 0);
            set_mono(program, graded ? g : nullptr);
            if (graded) {
                glUniform3f(glGetUniformLocation(program, "gain"), g[0], g[1], g[2]);
                glUniform3f(glGetUniformLocation(program, "curve"), g[3], g[4], g[5]);
                glUniform3f(glGetUniformLocation(program, "lift"), g[6], g[7], g[8]);
                glUniform1f(glGetUniformLocation(program, "contrast"), g[9]);
                glUniform1f(glGetUniformLocation(program, "saturation"), g[10]);
                const auto one = [](float value) { return value > 0.9995f && value < 1.0005f; };
                glUniform1i(glGetUniformLocation(program, "curved"), one(g[3]) && one(g[4]) && one(g[5]) ? 0 : 1);
            }
            glUniform1i(glGetUniformLocation(program, "frame_layout"), static_cast<int>(v[0]));
            glUniform1i(glGetUniformLocation(program, "half_eyes"), static_cast<int>(v[1]));
            glUniform1f(glGetUniformLocation(program, "fov"), v[2]);
            glUniform2f(glGetUniformLocation(program, "span"), v[3], v[4]);
            glUniform2f(glGetUniformLocation(program, "source_size"), v[5], v[6]);
            glUniform2f(glGetUniformLocation(program, "uv_scale"), v[7], v[8]);
            glUniform1i(glGetUniformLocation(program, "packed"), packed ? 1 : 0);
            glUniform2f(glGetUniformLocation(program, "packed_size"), packed ? v[10] : 4.0f, packed ? v[11] : 2.0f);
            glUniform2f(glGetUniformLocation(program, "alpha_edge"), v[12], v[13]);
            // Without sRGB write encoding the frame's encoded values go in as they are (as copyTexture
            // copies them), saving a per-pixel decode and the hardware re-encode.
            // The staged texture holds encoded values whatever the context does for sRGB images.
            const bool raw = staged || DrawState::srgb_control();
            if (DrawState::srgb_control()) glDisable(DrawState::kFramebufferSrgb);
            glUniform1i(glGetUniformLocation(program, "raw_output"), raw ? 1 : 0);
            glDrawArrays(GL_TRIANGLES, 0, 3);
            if (fisheye_readback_step > 0 && !staged) {
                const int step = fisheye_readback_step; fisheye_readback_step = 0;
                std::vector<uint8_t> full(static_cast<size_t>(p.width) * p.height * 4);
                GLint read_framebuffer = 0; glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &read_framebuffer);
                glBindFramebuffer(GL_READ_FRAMEBUFFER, framebuffer);
                glPixelStorei(GL_PACK_ALIGNMENT, 1);
                glReadPixels(0, 0, p.width, p.height, GL_RGBA, GL_UNSIGNED_BYTE, full.data());
                glBindFramebuffer(GL_READ_FRAMEBUFFER, static_cast<GLuint>(read_framebuffer));
                const int w = p.width / step, h = p.height / step;
                fisheye_readback.assign(static_cast<size_t>(w) * h * 4, 0);
                for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x)
                    std::memcpy(&fisheye_readback[(static_cast<size_t>(y) * w + x) * 4], &full[(static_cast<size_t>(y * step) * p.width + x * step) * 4], 4);
                fisheye_readback_size[0] = w; fisheye_readback_size[1] = h;
            }
        }
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &framebuffer);
        if (kind == GL_TEXTURE_EXTERNAL_OES) glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(previous_external));
    }
    const GLenum error = glGetError();
    if (status != GL_FRAMEBUFFER_COMPLETE || error != GL_NO_ERROR)
        log(ANDROID_LOG_WARN, "remapFisheye framebuffer status " + std::to_string(status) + " GL error " + std::to_string(error));
    if (status != GL_FRAMEBUFFER_COMPLETE || error != GL_NO_ERROR) return JNI_FALSE;
    if (!staged) return JNI_TRUE;
    EnhanceSource from;
    from.texture = fisheye_staged; from.width = fisheye_staged_size[0]; from.height = fisheye_staged_size[1];
    return enhance_frame(enhance, p.acquired, p.width, p.height, true, from, q[3], q[8] > 0.5f ? g : nullptr, q[20], q[21]) ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_remapFisheye(JNIEnv* env, jclass, jint slot, jint texture, jboolean external, jfloatArray params) {
    return remap_fisheye(env, slot, texture, external, params, nullptr);
}

/** remapFisheye with picture quality mode's look (see remap_fisheye). */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_enhanceFisheye(JNIEnv* env, jclass, jint slot, jint texture, jboolean external,
        jfloatArray params, jfloatArray look) {
    return remap_fisheye(env, slot, texture, external, params, look);
}

/** Automatic stereo focus of a fisheye frame (StereoFocusProbe): the two shown eyes' pictures around the
 * view centre, remapped to equirect side by side into a small image of their brightness. It is read
 * into a buffer the GPU fills on its own time, so no frame waits for it. */
struct LensProbe { GLuint programs[2] = {0, 0}, texture = 0, buffer = 0; GLsync fence = nullptr; int width = 0, height = 0; } lens_probe;
GLuint lens_probe_program(bool external) {
    GLuint& program = lens_probe.programs[external ? 1 : 0];
    if (program && glIsProgram(program)) return program;
    static const char* vertex = "#version 300 es\n"
        "void main() { vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }\n";
    const std::string fragment = std::string("#version 300 es\n") +
        (external ? "#extension GL_OES_EGL_image_external_essl3 : require\n" : "") +
        "precision highp float;\n" +
        (external ? "uniform samplerExternalOES source;\n" : "uniform sampler2D source;\n") +
        "uniform vec2 target; uniform vec2 source_size; uniform vec2 gaze; uniform vec2 reach; uniform vec2 uv_scale;\n"
        "uniform float fov; uniform int frame_layout; uniform int half_eyes; uniform int swap_eyes;\n"
        "out vec4 result;\n"
        FISHEYE_LENS_GLSL
        "void main() {\n"
        "  vec2 uv = gl_FragCoord.xy / target; // row 0 is the top; the shown left eye fills the left half\n"
        "  float shown = step(0.5, uv.x); vec2 local = vec2(uv.x * 2.0 - shown, uv.y);\n"
        "  float eye = swap_eyes == 1 ? 1.0 - shown : shown;\n"
        "  float longitude = gaze.x + (local.x - 0.5) * 2.0 * reach.x; float latitude = gaze.y + (0.5 - local.y) * 2.0 * reach.y;\n"
        "  vec2 p; if (!lens_point(longitude, latitude, eye, p)) { result = vec4(0.0, 0.0, 0.0, 1.0); return; }\n"
        "  result = vec4(vec3(dot(texture(source, p * uv_scale).rgb, vec3(0.299, 0.587, 0.114))), 1.0);\n"
        "}\n";
    const GLuint vs = compile(GL_VERTEX_SHADER, vertex), fs = compile(GL_FRAGMENT_SHADER, fragment.c_str());
    if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return 0; }
    program = glCreateProgram();
    glAttachShader(program, vs); glAttachShader(program, fs); glLinkProgram(program);
    glDeleteShader(vs); glDeleteShader(fs);
    GLint ok = 0; glGetProgramiv(program, GL_LINK_STATUS, &ok);
    if (!ok) { log(ANDROID_LOG_WARN, "lens probe program does not link"); glDeleteProgram(program); program = 0; }
    return program;
}

/** Draws the probe of the fisheye frame [texture] and starts its readback, replacing an unread one.
 * params: layout (1 side by side, 2 top-bottom), half_eyes, fov degrees, source width, source height,
 * UV scale x, UV scale y, view centre longitude, latitude, half a patch across, down (radians), swap. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_probeFisheye(JNIEnv* env, jclass, jint texture, jboolean external, jfloatArray params, jint width, jint height) {
    std::lock_guard<std::mutex> lock(mutex);
    if (!params || env->GetArrayLength(params) < 12 || width <= 0 || height <= 0 || width > 2048 || height > 2048
        || texture <= 0 || !glIsTexture(static_cast<GLuint>(texture))) return JNI_FALSE;
    float v[12] = {};
    env->GetFloatArrayRegion(params, 0, 12, v);
    const GLenum kind = external == JNI_TRUE ? GL_TEXTURE_EXTERNAL_OES : GL_TEXTURE_2D;
    LensProbe& probe = lens_probe;
    while (glGetError() != GL_NO_ERROR) {}
    GLenum status = GL_FRAMEBUFFER_COMPLETE;
    {
        DrawState saved;
        GLint previous_external = 0, previous_read = 0, previous_pack = 0;
        glActiveTexture(GL_TEXTURE0);
        if (kind == GL_TEXTURE_EXTERNAL_OES) glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &previous_external);
        glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &previous_read); glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING, &previous_pack);
        const GLuint program = lens_probe_program(kind == GL_TEXTURE_EXTERNAL_OES);
        if (!program) return JNI_FALSE;
        if (!fisheye_sampler || !glIsSampler(fisheye_sampler)) {
            glGenSamplers(1, &fisheye_sampler);
            glSamplerParameteri(fisheye_sampler, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
            glSamplerParameteri(fisheye_sampler, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
            glSamplerParameteri(fisheye_sampler, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glSamplerParameteri(fisheye_sampler, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        }
        if (probe.fence) { glDeleteSync(probe.fence); probe.fence = nullptr; }
        const size_t bytes = static_cast<size_t>(width) * height * 4;
        if (!probe.texture || !glIsTexture(probe.texture) || !probe.buffer || !glIsBuffer(probe.buffer) || probe.width != width || probe.height != height) {
            if (probe.texture && glIsTexture(probe.texture)) glDeleteTextures(1, &probe.texture);
            if (probe.buffer && glIsBuffer(probe.buffer)) glDeleteBuffers(1, &probe.buffer);
            glGenTextures(1, &probe.texture);
            glBindTexture(GL_TEXTURE_2D, probe.texture);
            glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, width, height);
            glGenBuffers(1, &probe.buffer);
            glBindBuffer(GL_PIXEL_PACK_BUFFER, probe.buffer);
            glBufferData(GL_PIXEL_PACK_BUFFER, static_cast<GLsizeiptr>(bytes), nullptr, GL_STREAM_READ);
            probe.width = width; probe.height = height;
        }
        GLuint framebuffer = 0;
        glGenFramebuffers(1, &framebuffer);
        glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, probe.texture, 0);
        status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
        if (status == GL_FRAMEBUFFER_COMPLETE) {
            glDisable(GL_BLEND); glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST);
            glDisable(GL_CULL_FACE); glDisable(GL_STENCIL_TEST); glDisable(GL_DITHER);
            glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
            glViewport(0, 0, width, height);
            glUseProgram(program);
            glBindVertexArray(0);
            glBindTexture(kind, static_cast<GLuint>(texture)); glBindSampler(0, fisheye_sampler);
            glUniform1i(glGetUniformLocation(program, "source"), 0);
            glUniform2f(glGetUniformLocation(program, "target"), static_cast<float>(width), static_cast<float>(height));
            glUniform1i(glGetUniformLocation(program, "frame_layout"), static_cast<int>(v[0]));
            glUniform1i(glGetUniformLocation(program, "half_eyes"), static_cast<int>(v[1]));
            glUniform1f(glGetUniformLocation(program, "fov"), v[2]);
            glUniform2f(glGetUniformLocation(program, "source_size"), v[3], v[4]);
            glUniform2f(glGetUniformLocation(program, "uv_scale"), v[5], v[6]);
            glUniform2f(glGetUniformLocation(program, "gaze"), v[7], v[8]);
            glUniform2f(glGetUniformLocation(program, "reach"), v[9], v[10]);
            glUniform1i(glGetUniformLocation(program, "swap_eyes"), v[11] > 0.5f ? 1 : 0);
            glDrawArrays(GL_TRIANGLES, 0, 3);
            glBindBuffer(GL_PIXEL_PACK_BUFFER, probe.buffer);
            glPixelStorei(GL_PACK_ALIGNMENT, 1);
            glReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
            probe.fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
        }
        glBindBuffer(GL_PIXEL_PACK_BUFFER, static_cast<GLuint>(previous_pack));
        glBindFramebuffer(GL_READ_FRAMEBUFFER, static_cast<GLuint>(previous_read));
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &framebuffer);
        if (kind == GL_TEXTURE_EXTERNAL_OES) glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(previous_external));
    }
    const GLenum error = glGetError();
    if (status != GL_FRAMEBUFFER_COMPLETE || error != GL_NO_ERROR || !probe.fence) {
        log(ANDROID_LOG_WARN, "probeFisheye framebuffer status " + std::to_string(status) + " GL error " + std::to_string(error));
        if (probe.fence) { glDeleteSync(probe.fence); probe.fence = nullptr; }
        return JNI_FALSE;
    }
    return JNI_TRUE;
}
/** The probe's RGBA8 rows, top first, once the GPU has written them; empty until then. */
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_takeFisheyeProbe(JNIEnv* env, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    LensProbe& probe = lens_probe;
    if (!probe.fence || !glIsBuffer(probe.buffer)) return env->NewByteArray(0);
    const GLenum waited = glClientWaitSync(probe.fence, GL_SYNC_FLUSH_COMMANDS_BIT, 0);
    if (waited == GL_TIMEOUT_EXPIRED) return env->NewByteArray(0);
    glDeleteSync(probe.fence); probe.fence = nullptr;
    if (waited != GL_ALREADY_SIGNALED && waited != GL_CONDITION_SATISFIED) return env->NewByteArray(0);
    const jsize bytes = static_cast<jsize>(probe.width * probe.height * 4);
    jbyteArray result = nullptr;
    GLint previous_pack = 0; glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING, &previous_pack);
    glBindBuffer(GL_PIXEL_PACK_BUFFER, probe.buffer);
    if (const void* pixels = glMapBufferRange(GL_PIXEL_PACK_BUFFER, 0, bytes, GL_MAP_READ_BIT)) {
        result = env->NewByteArray(bytes);
        env->SetByteArrayRegion(result, 0, bytes, static_cast<const jbyte*>(pixels));
        glUnmapBuffer(GL_PIXEL_PACK_BUFFER);
    }
    glBindBuffer(GL_PIXEL_PACK_BUFFER, static_cast<GLuint>(previous_pack));
    return result ? result : env->NewByteArray(0);
}

/** Debug only: arms a readback of the next fisheye remap (every [step]th pixel). */
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_requestFisheyeReadback(JNIEnv*, jclass, jint step) {
    std::lock_guard<std::mutex> lock(mutex);
    fisheye_readback_step = step > 0 ? step : 0; fisheye_readback.clear();
}
/** Debug only: width, height, then RGBA8 rows top-first; empty until a remap read back. */
extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_takeFisheyeReadback(JNIEnv* env, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    if (fisheye_readback.empty()) return env->NewByteArray(0);
    std::vector<uint8_t> out(8 + fisheye_readback.size());
    for (int i = 0; i < 2; ++i) { const uint32_t v = static_cast<uint32_t>(fisheye_readback_size[i]); std::memcpy(&out[i * 4], &v, 4); }
    std::memcpy(&out[8], fisheye_readback.data(), fisheye_readback.size());
    fisheye_readback.clear();
    jbyteArray result = env->NewByteArray(static_cast<jsize>(out.size()));
    env->SetByteArrayRegion(result, 0, static_cast<jsize>(out.size()), reinterpret_cast<const jbyte*>(out.data()));
    return result;
}

/** Rows [y, y + rows) of the acquired image from an RGBA8 colour band and an R8 mask band of the same
 * size (Godot textures), drawn as premultiplied colour x soft mask: the portrait cutout of a photo. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_copyBandMasked(JNIEnv*, jclass, jint slot, jint color, jint mask, jint y, jint rows) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target) return JNI_FALSE;
    Picture& p = *target;
    if (!p.acquired || color <= 0 || mask <= 0 || y < 0 || rows <= 0 || y + rows > p.height
        || !glIsTexture(static_cast<GLuint>(color)) || !glIsTexture(static_cast<GLuint>(mask))) return JNI_FALSE;
    while (glGetError() != GL_NO_ERROR) {}
    GLenum status = GL_FRAMEBUFFER_COMPLETE;
    {
        DrawState saved;
        const GLuint program = masked_copy_program();
        if (!program) return JNI_FALSE;
        GLuint framebuffer = 0;
        glGenFramebuffers(1, &framebuffer);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, p.acquired, 0);
        status = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
        if (status == GL_FRAMEBUFFER_COMPLETE) {
            glDisable(GL_BLEND); glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST);
            glDisable(GL_CULL_FACE); glDisable(GL_STENCIL_TEST); glDisable(GL_DITHER);
            glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
            glViewport(0, y, p.width, rows);
            glUseProgram(program);
            glBindVertexArray(0);
            glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(color)); glBindSampler(0, 0);
            glActiveTexture(GL_TEXTURE1); glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(mask)); glBindSampler(1, 0);
            glUniform1i(glGetUniformLocation(program, "color_band"), 0);
            glUniform1i(glGetUniformLocation(program, "mask_band"), 1);
            glUniform1i(glGetUniformLocation(program, "first_row"), y);
            glDrawArrays(GL_TRIANGLES, 0, 3);
        }
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &framebuffer);
    }
    const GLenum error = glGetError();
    if (status != GL_FRAMEBUFFER_COMPLETE || error != GL_NO_ERROR)
        log(ANDROID_LOG_WARN, "copyBandMasked framebuffer status " + std::to_string(status) + " GL error " + std::to_string(error));
    return status == GL_FRAMEBUFFER_COMPLETE && error == GL_NO_ERROR ? JNI_TRUE : JNI_FALSE;
}

namespace {
/** Picture quality mode for frames a software decoder made (a DVD's MPEG-2, Profile 5...): they reach the
 * picture layer as an RGBA texture instead of the decoder surface the layer copy reads, so the same EASU,
 * RCAS and grade run here, on Godot's context, over the whole of their small picture. */
struct Enhance {
    // Programs by source: [0] a GL_TEXTURE_2D frame, [1] the decoder's external image.
    GLuint easu[2] = {0, 0}, finish[2] = {0, 0}, denoise[2] = {0, 0}, import[2] = {0, 0};
    // Anime4K's networks on this context (made the first time they run).
    anime4k::State* networks = nullptr;
    bool networks_refused = false;
    GLuint sampler = 0, enlarged = 0, framebuffer = 0;
    int width = 0, height = 0;
    GLuint denoised = 0, denoised_framebuffer = 0;
    int denoised_width = 0, denoised_height = 0;
    // The eye buffers' copy of the frame on show (enhanceFrameTexture).
    GLuint shown = 0, shown_framebuffer = 0;
    int shown_width = 0, shown_height = 0;
};
Enhance enhance;
bool ensure_enhance_programs(Enhance& e, bool external) {
    const int k = external ? 1 : 0;
    if (e.easu[k] && glIsProgram(e.easu[k]) && e.finish[k] && glIsProgram(e.finish[k])
        && e.denoise[k] && glIsProgram(e.denoise[k]) && e.import[k] && glIsProgram(e.import[k])) return true;
    e.easu[k] = e.finish[k] = e.denoise[k] = e.import[k] = 0;
    // Rows as glCopyImageSubData lays them: the texture's row r lands on the image's row r.
    static const char* vertex = "#version 300 es\n"
        "out vec2 uv;\n"
        "void main() { uv = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); gl_Position = vec4(uv * 2.0 - 1.0, 0.0, 1.0); }\n";
    // frame_scale: the visible frame inside a possibly padded decoder buffer.
    const std::string head = std::string("#version 300 es\n") +
        (external ? "#extension GL_OES_EGL_image_external_essl3 : require\n" : "") +
        "precision highp float;\n" +
        (external ? "uniform samplerExternalOES frame;\n" : "uniform sampler2D frame;\n") +
        "uniform vec2 frame_scale;\n"
        "in vec2 uv; out vec4 result;\n"
        // The arithmetic is on display-encoded values, as on the layer copy: a texture stored as sRGB is
        // encoded again after sampling, and a picture image (sRGB) takes linear light.
        "uniform bool linear_source;\n"
        "vec3 encoded(vec3 c) { return linear_source ? mix(c * 12.92, 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)) : c; }\n"
        // split: eyes across and down. A read stays inside the eye picture this pixel belongs to, margin
        // (half a texel of what it reads) from its border: a stereo pair's two pictures do not bleed.
        "uniform vec2 split;\n"
        "vec2 eye_low() { return floor(min(uv, vec2(0.99999)) * split) / split; }\n"
        "vec2 eye_clamp(vec2 p, vec2 margin) { vec2 low = eye_low(); return clamp(p, low + margin, low + 1.0 / split - margin); }\n"
        "uniform vec4 region;\n"
        "bool inside() { vec2 e = (uv - eye_low()) * split; return all(greaterThanEqual(e, region.xy)) && all(lessThanEqual(e, region.zw)); }\n"
        "uniform bool keep_alpha;\n"
        "float alpha() { return keep_alpha ? texture(frame, uv * frame_scale).a : 1.0; }\n";
    const std::string easu = head +
        "uniform vec2 source;\n"
        WINDOW_GLSL +
        "vec2 eye_pixel(vec2 cell, vec2 offset) { vec2 low = eye_low() * source; return clamp(cell + offset, low, low + source / split - 1.0); }\n" +
        (external ? "vec3 tap(vec2 cell, vec2 offset) { return texture(frame, (eye_pixel(cell, offset) + 0.5) / source * frame_scale).rgb; }\n"
                  : "vec3 tap(vec2 cell, vec2 offset) { return encoded(texelFetch(frame, ivec2(eye_pixel(cell, offset)), 0).rgb); }\n") +
        EASU_GLSL;
    const std::string finish = head +
        "uniform sampler2D enlarged; uniform bool enlarge; uniform vec2 reach;\n"
        "uniform float amount; uniform float boost; uniform bool linear_output; uniform vec2 margin;\n"
        GRADE_GLSL
        RCAS_GLSL
        "vec3 at(vec2 p) { p = eye_clamp(p, margin); return enlarge ? texture(enlarged, p).rgb : encoded(texture(frame, p * frame_scale).rgb); }\n"
        "void main() {\n"
        "  vec3 c = inside() ? grade(rcas(at(uv), at(uv - vec2(0.0, reach.y)), at(uv - vec2(reach.x, 0.0)), at(uv + vec2(reach.x, 0.0)),\n"
        "    at(uv + vec2(0.0, reach.y)), amount, boost)) : at(uv);\n"
        "  result = vec4(linear_output ? mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)) : c, alpha()); }\n";
    const std::string denoise = head +
        "uniform vec2 step; uniform float tolerance; uniform vec2 margin;\n"
        "vec3 near(vec2 offset) { return encoded(texture(frame, eye_clamp(uv + offset * step, margin) * frame_scale).rgb); }\n"
        DENOISE_GLSL
        "void main() { result = vec4(inside() ? denoised(tolerance) : near(vec2(0.0)), alpha()); }\n";
    // The frame as Anime4K's networks read it: display-encoded, at its own size.
    const std::string import = head +
        "void main() { result = vec4(encoded(texture(frame, uv * frame_scale).rgb), 1.0); }\n";
    const auto link = [&](const std::string& fragment) -> GLuint {
        const GLuint vs = compile(GL_VERTEX_SHADER, vertex), fs = compile(GL_FRAGMENT_SHADER, fragment.c_str());
        if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return 0; }
        const GLuint id = glCreateProgram();
        glAttachShader(id, vs); glAttachShader(id, fs); glLinkProgram(id);
        glDeleteShader(vs); glDeleteShader(fs);
        GLint ok = 0; glGetProgramiv(id, GL_LINK_STATUS, &ok);
        if (!ok) { log(ANDROID_LOG_WARN, "picture enhance program does not link"); glDeleteProgram(id); return 0; }
        return id;
    };
    e.easu[k] = link(easu); e.finish[k] = link(finish); e.denoise[k] = link(denoise); e.import[k] = link(import);
    if (!e.easu[k] || !e.finish[k] || !e.denoise[k] || !e.import[k]) return false;
    // The frame's own filtering is its owner's: a sampler object gives this draw bilinear, clamped reads.
    if (!e.sampler || !glIsSampler(e.sampler)) {
        glGenSamplers(1, &e.sampler);
        glSamplerParameteri(e.sampler, GL_TEXTURE_MIN_FILTER, GL_LINEAR); glSamplerParameteri(e.sampler, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glSamplerParameteri(e.sampler, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE); glSamplerParameteri(e.sampler, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    }
    return true;
}
/** A texture one pass draws for the next: the denoised frame at its own size, or EASU's at the picture
 * image's. Texture unit 1 is left bound to it. */
bool ensure_pass(GLuint& texture, GLuint& framebuffer, int& held_width, int& held_height, int width, int height) {
    if (texture && glIsTexture(texture) && held_width == width && held_height == height) return true;
    if (framebuffer) glDeleteFramebuffers(1, &framebuffer);
    if (texture) glDeleteTextures(1, &texture);
    glGenTextures(1, &texture);
    glActiveTexture(GL_TEXTURE1); glBindTexture(GL_TEXTURE_2D, texture);
    glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, width, height);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glGenFramebuffers(1, &framebuffer);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
    const bool complete = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
    if (!complete) { log(ANDROID_LOG_WARN, "picture enhance framebuffer incomplete"); held_width = held_height = 0; return false; }
    held_width = width; held_height = height;
    return true;
}

/** Picture quality mode on a frame the layer copy never sees: draws [from] (a GL_TEXTURE_2D or the
 * decoder's external image, its visible part width x height) into the whole of [target], a texture of
 * width x height: denoised first (denoise_tolerance above 0, its samples denoise_step pixels apart),
 * enlarged with EASU when the target is larger, then sharpened (RCAS, sharpen as on the layer copy: above
 * 1 the excess overshoots) and graded (gain, gamma and offset per channel, contrast, saturation; null for
 * none). linear_output: the target is an sRGB image (a picture layer's), which takes linear light;
 * otherwise it gets display-encoded values, as the eye buffers' shader reads a frame. The frame's rows
 * keep their order, as copyTexture's do. A target 0 with from.to_window is the current EGL surface. */
bool enhance_frame(Enhance& e, GLuint target, int width, int height, bool linear_output, const EnhanceSource& from, float sharpen,
                   const float* grade, float denoise_step, float denoise_tolerance) {
    if ((!target && !from.to_window) || !from.texture || from.width <= 0 || from.height <= 0 || !glIsTexture(from.texture)) return false;
    while (glGetError() != GL_NO_ERROR) {}
    GLenum status = GL_FRAMEBUFFER_COMPLETE;
    {
        DrawState saved;
        GLint previous_external = 0;
        glActiveTexture(GL_TEXTURE0);
        if (from.external) glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &previous_external);
        if (!ensure_enhance_programs(e, from.external) || !ensure_enhance_programs(e, false)) return false;
        const float split_x = from.eyes_across == 2 ? 2.0f : 1.0f, split_y = from.eyes_down == 2 ? 2.0f : 1.0f;
        // Anime4K's result, when its networks run: the frame the passes after it read, at its own size.
        GLuint restored = 0;
        int restored_width = 0, restored_height = 0;
        if (from.networks.active() && !e.networks_refused) {
            if (!e.networks) e.networks = anime4k::create();
            restored = anime4k::kept(*e.networks, from.frame, from.networks, from.width, from.height, restored_width, restored_height);
            GLuint input_framebuffer = 0;
            if (!restored && anime4k::input(*e.networks, from.width, from.height, input_framebuffer)) {
                const GLuint program = e.import[from.external ? 1 : 0];
                glBindFramebuffer(GL_DRAW_FRAMEBUFFER, input_framebuffer);
                glViewport(0, 0, from.width, from.height);
                glDisable(GL_BLEND); glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST);
                glActiveTexture(GL_TEXTURE0);
                glBindTexture(from.external ? GL_TEXTURE_EXTERNAL_OES : GL_TEXTURE_2D, from.texture); glBindSampler(0, e.sampler);
                GLint import_linear = 0;
                if (!from.external) {
                    GLint format = 0; glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_INTERNAL_FORMAT, &format);
                    import_linear = format == GL_SRGB8_ALPHA8 || format == GL_SRGB8 ? 1 : 0;
                }
                glUseProgram(program);
                glUniform1i(glGetUniformLocation(program, "frame"), 0);
                glUniform2f(glGetUniformLocation(program, "frame_scale"), from.scale_x, from.scale_y);
                glUniform1i(glGetUniformLocation(program, "linear_source"), import_linear);
                glBindVertexArray(0);
                glDrawArrays(GL_TRIANGLES, 0, 3);
                restored = anime4k::run(*e.networks, from.networks, restored_width, restored_height);
                if (restored) anime4k::keep(*e.networks, from.frame, from.networks, from.width, from.height);
            }
            if (!restored && !anime4k::pending(*e.networks)) {
                e.networks_refused = true; log(ANDROID_LOG_WARN, "Anime4K could not run on the picture layer");
            }
        }
        // What the passes after the networks read: their result in place of the frame.
        const int source_width = restored ? restored_width : from.width, source_height = restored ? restored_height : from.height;
        const bool enlarge = width > source_width || height > source_height;
        if (enlarge && !ensure_pass(e.enlarged, e.framebuffer, e.width, e.height, width, height)) return false;
        const bool denoise = denoise_tolerance > 0.0f && !restored;
        if (denoise && !ensure_pass(e.denoised, e.denoised_framebuffer, e.denoised_width, e.denoised_height,
                                    from.width, from.height)) return false;
        glDisable(GL_BLEND); glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST);
        glDisable(GL_CULL_FACE); glDisable(GL_STENCIL_TEST); glDisable(GL_DITHER);
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        glBindVertexArray(0);
        // Intermediate textures hold the encoded values as they are.
        if (DrawState::srgb_control() && !linear_output) glDisable(DrawState::kFramebufferSrgb);
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(from.external ? GL_TEXTURE_EXTERNAL_OES : GL_TEXTURE_2D, from.texture); glBindSampler(0, e.sampler);
        // What the next pass reads as its frame: the source, then the denoised frame (a GL_TEXTURE_2D).
        int k = from.external ? 1 : 0;
        float scale_x = from.scale_x, scale_y = from.scale_y;
        GLint linear_source = 0;
        if (!from.external) {
            GLint format = 0; glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_INTERNAL_FORMAT, &format);
            linear_source = format == GL_SRGB8_ALPHA8 || format == GL_SRGB8 ? 1 : 0;
        }
        if (restored) {
            // The networks' result holds encoded values, as the denoised frame does.
            if (from.external) glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(previous_external));
            glBindTexture(GL_TEXTURE_2D, restored); glBindSampler(0, 0);
            linear_source = 0; k = 0; scale_x = scale_y = 1.0f;
        }
        if (denoise) {
            const GLuint program = e.denoise[k];
            glBindFramebuffer(GL_DRAW_FRAMEBUFFER, e.denoised_framebuffer);
            glViewport(0, 0, from.width, from.height);
            glUseProgram(program);
            glUniform1i(glGetUniformLocation(program, "frame"), 0);
            glUniform2f(glGetUniformLocation(program, "frame_scale"), scale_x, scale_y);
            glUniform1i(glGetUniformLocation(program, "linear_source"), linear_source);
            glUniform2f(glGetUniformLocation(program, "step"), denoise_step / from.width, denoise_step / from.height);
            glUniform1f(glGetUniformLocation(program, "tolerance"), denoise_tolerance);
            glUniform2f(glGetUniformLocation(program, "split"), split_x, split_y);
            glUniform2f(glGetUniformLocation(program, "margin"), 0.5f / from.width, 0.5f / from.height);
            glUniform4fv(glGetUniformLocation(program, "region"), 1, from.region);
            glUniform1i(glGetUniformLocation(program, "keep_alpha"), from.keep_alpha ? 1 : 0);
            draw_strips(from.width, from.height, 2);
            // The passes after it read the denoised frame, which holds encoded values as they want them.
            if (from.external) glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(previous_external));
            glBindTexture(GL_TEXTURE_2D, e.denoised); glBindSampler(0, 0);
            linear_source = 0; k = 0; scale_x = scale_y = 1.0f;
        }
        glViewport(0, 0, width, height);
        if (enlarge) {
            const GLuint program = e.easu[k];
            glBindFramebuffer(GL_DRAW_FRAMEBUFFER, e.framebuffer);
            glUseProgram(program);
            glUniform1i(glGetUniformLocation(program, "frame"), 0);
            glUniform2f(glGetUniformLocation(program, "frame_scale"), scale_x, scale_y);
            glUniform1i(glGetUniformLocation(program, "linear_source"), linear_source);
            glUniform2f(glGetUniformLocation(program, "source"), static_cast<float>(source_width), static_cast<float>(source_height));
            glUniform4f(glGetUniformLocation(program, "window"), 0.5f, 0.5f, 0.0f, 0.0f);
            glUniform3f(glGetUniformLocation(program, "eyes"), 1.0f, 1.0f, 0.0f);
            glUniform2f(glGetUniformLocation(program, "split"), split_x, split_y);
            draw_strips(width, height, 3);
        }
        GLuint framebuffer = 0;
        if (target) {
            glGenFramebuffers(1, &framebuffer);
            glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
            glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, target, 0);
        } else glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
        status = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
        if (status == GL_FRAMEBUFFER_COMPLETE) {
            const GLuint program = e.finish[k];
            glUseProgram(program);
            if (DrawState::srgb_control() && linear_output) glEnable(DrawState::kFramebufferSrgb);
            glActiveTexture(GL_TEXTURE1); glBindTexture(GL_TEXTURE_2D, enlarge ? e.enlarged : 0); glBindSampler(1, 0);
            glUniform1i(glGetUniformLocation(program, "frame"), 0);
            glUniform2f(glGetUniformLocation(program, "frame_scale"), scale_x, scale_y);
            glUniform1i(glGetUniformLocation(program, "enlarged"), 1);
            glUniform1i(glGetUniformLocation(program, "enlarge"), enlarge ? 1 : 0);
            glUniform1i(glGetUniformLocation(program, "linear_source"), linear_source);
            glUniform1i(glGetUniformLocation(program, "linear_output"), linear_output ? 1 : 0);
            // As on the layer copy: neighbours 1 + sharpen / 2 source pixels away.
            const float reach = 1.0f + 0.5f * sharpen;
            glUniform2f(glGetUniformLocation(program, "reach"), reach / from.width, reach / from.height);
            glUniform1f(glGetUniformLocation(program, "amount"), sharpen < 1.0f ? (sharpen > 0.0f ? sharpen : 0.0f) : 1.0f);
            glUniform1f(glGetUniformLocation(program, "boost"), sharpen > 1.0f ? sharpen - 1.0f : 0.0f);
            glUniform2f(glGetUniformLocation(program, "split"), split_x, split_y);
            glUniform2f(glGetUniformLocation(program, "margin"), 0.5f / (enlarge ? width : source_width), 0.5f / (enlarge ? height : source_height));
            glUniform4fv(glGetUniformLocation(program, "region"), 1, from.region);
            glUniform1i(glGetUniformLocation(program, "keep_alpha"), from.keep_alpha ? 1 : 0);
            const bool graded = grade != nullptr;
            const float* values = grade;
            glUniform1i(glGetUniformLocation(program, "graded"), graded ? 1 : 0);
            set_mono(program, grade);
            if (graded) {
                glUniform3f(glGetUniformLocation(program, "gain"), values[0], values[1], values[2]);
                glUniform3f(glGetUniformLocation(program, "curve"), values[3], values[4], values[5]);
                glUniform3f(glGetUniformLocation(program, "lift"), values[6], values[7], values[8]);
                glUniform1f(glGetUniformLocation(program, "contrast"), values[9]);
                glUniform1f(glGetUniformLocation(program, "saturation"), values[10]);
                const auto one = [](float value) { return value > 0.9995f && value < 1.0005f; };
                glUniform1i(glGetUniformLocation(program, "curved"), one(values[3]) && one(values[4]) && one(values[5]) ? 0 : 1);
            }
            draw_strips(width, height, 1);
        }
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
        if (framebuffer) glDeleteFramebuffers(1, &framebuffer);
        glActiveTexture(GL_TEXTURE0);
        if (from.external) glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(previous_external));
    }
    const GLenum error = glGetError();
    if (status != GL_FRAMEBUFFER_COMPLETE || error != GL_NO_ERROR)
        log(ANDROID_LOG_WARN, "enhance_frame framebuffer status " + std::to_string(status) + " GL error " + std::to_string(error));
    return status == GL_FRAMEBUFFER_COMPLETE && error == GL_NO_ERROR;
}
} // namespace

/** enhance_frame for a software-decoded frame into the whole acquired image of [slot] (grade: 11 values or 21 with monochrome film,
 * or null for none). */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_enhanceTexture(JNIEnv* env, jclass, jint slot, jint texture,
        jint source_width, jint source_height, jint eyes_across, jint eyes_down, jfloat sharpen, jfloatArray grade,
        jfloat denoise_step, jfloat denoise_tolerance) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !target->acquired || texture <= 0) return JNI_FALSE;
    jfloat values[kGradeAll];
    const bool graded = read_grade(env, grade, values);
    EnhanceSource from;
    from.texture = static_cast<GLuint>(texture); from.width = source_width; from.height = source_height;
    from.eyes_across = eyes_across; from.eyes_down = eyes_down;
    return enhance_frame(enhance, target->acquired, target->width, target->height, true, from, sharpen, graded ? values : nullptr,
                         denoise_step, denoise_tolerance) ? JNI_TRUE : JNI_FALSE;
}

/** enhanceTexture with Anime4K ([plugin]: its mode, tier and doublings) in place of the denoising and
 * EASU; its result is kept for [frame] (-1: none), so the frame drawn again does not run the networks. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_enhanceTexturePlugin(JNIEnv* env, jclass, jint slot, jint texture,
        jint source_width, jint source_height, jint eyes_across, jint eyes_down, jfloat sharpen, jfloatArray grade,
        jfloat denoise_step, jfloat denoise_tolerance, jfloatArray plugin, jlong frame) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !target->acquired || texture <= 0) return JNI_FALSE;
    jfloat values[kGradeAll];
    const bool graded = read_grade(env, grade, values);
    EnhanceSource from;
    from.texture = static_cast<GLuint>(texture); from.width = source_width; from.height = source_height;
    from.eyes_across = eyes_across; from.eyes_down = eyes_down;
    if (plugin && env->GetArrayLength(plugin) >= 3) {
        jfloat settings[3]; env->GetFloatArrayRegion(plugin, 0, 3, settings);
        from.networks = anime4k::from(settings);
        from.frame = frame;
    }
    return enhance_frame(enhance, target->acquired, target->width, target->height, true, from, sharpen, graded ? values : nullptr,
                         denoise_step, denoise_tolerance) ? JNI_TRUE : JNI_FALSE;
}

/** The last picture-layer draw went without Anime4K while its networks are being linked: draw the frame again. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_anime4kPicturePending(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    return enhance.networks && anime4k::pending(*enhance.networks) ? JNI_TRUE : JNI_FALSE;
}

/** Anime4K could not run on Godot's context: the picture layer's frames go on without it. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_anime4kPictureRefused(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    return enhance.networks_refused ? JNI_TRUE : JNI_FALSE;
}

/** Frame interpolation for 2D->3D: keeps a copy of the stereo pair [texture] (width x height, both eyes
 * side by side) under [id] and estimates the motion from the pair kept as [before] (-1: none) to it. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_interpPairPush(JNIEnv*, jclass, jint texture, jint width, jint height, jlong id, jlong before, jint eyes) {
    std::lock_guard<std::mutex> lock(mutex);
    return texture > 0 && frame_interp::pair_push(static_cast<GLuint>(texture), width, height, id, before, eyes) ? JNI_TRUE : JNI_FALSE;
}

/** enhanceTexture for the moment [phase] (0..1) between two kept pairs: the picture in between (or a
 * pair's own copy, at 0 and 1) drawn into the whole acquired image of [slot], each eye on its own. */
extern "C" JNIEXPORT jfloat JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_interpPairDrawPhase(JNIEnv* env, jclass, jint slot, jlong before, jlong after, jfloat phase,
        jint source_width, jint source_height, jfloat sharpen, jfloatArray grade, jfloat denoise_step, jfloat denoise_tolerance) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !target->acquired) return -1.0f;
    const GLuint texture = frame_interp::pair_picture(before, after, phase);
    if (!texture) return -1.0f;
    jfloat values[kGradeAll];
    const bool graded = read_grade(env, grade, values);
    EnhanceSource from;
    from.texture = texture; from.width = source_width; from.height = source_height; from.eyes_across = frame_interp::pair_eyes();
    return enhance_frame(enhance, target->acquired, target->width, target->height, true, from, sharpen, graded ? values : nullptr,
                         denoise_step, denoise_tolerance) ? phase : -1.0f;
}

/** interpPairPush with the kept copy drawn by picture quality mode (denoised, sharpened, graded; no
 * enlarging), for pairs shown at their own size: interpPairShow then needs no draw of the mode's. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_interpPairPushEnhanced(JNIEnv* env, jclass, jint texture, jint width, jint height, jlong id, jlong before,
        jfloat sharpen, jfloatArray grade, jfloat denoise_step, jfloat denoise_tolerance, jint eyes) {
    std::lock_guard<std::mutex> lock(mutex);
    if (texture <= 0) return JNI_FALSE;
    const GLuint copy = frame_interp::pair_slot(width, height, id, eyes);
    if (!copy) return JNI_FALSE;
    jfloat values[kGradeAll];
    const bool graded = read_grade(env, grade, values);
    EnhanceSource from;
    from.texture = static_cast<GLuint>(texture); from.width = width; from.height = height; from.eyes_across = eyes;
    if (!enhance_frame(enhance, copy, width, height, false, from, sharpen, graded ? values : nullptr, denoise_step, denoise_tolerance)) {
        frame_interp::pair_forget(id);
        return JNI_FALSE;
    }
    return frame_interp::pair_estimate(id, before) ? JNI_TRUE : JNI_FALSE;
}

/** The picture [phase] of the way between two pairs kept by interpPairPushEnhanced, straight into the
 * whole acquired image of [slot] (the pairs' size). */
extern "C" JNIEXPORT jfloat JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_interpPairShowPhase(JNIEnv*, jclass, jint slot, jlong before, jlong after, jfloat phase) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !target->acquired) return -1.0f;
    return frame_interp::pair_show(target->acquired, before, after, phase);
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_interpPairRelease(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    frame_interp::pair_release();
}

/** Picture quality mode for the eye buffers: the frame on show ([texture]: a GL_TEXTURE_2D, or the
 * decoder's external image whose visible part is scale_x by scale_y of its buffer) drawn denoised,
 * enlarged and sharpened into a texture of width x height that this file keeps, for Godot's shader to
 * read in the frame's place. No grade: that shader applies it. Returns the texture, or 0. */
extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_enhanceFrameTexture(JNIEnv*, jclass, jint texture, jboolean external,
        jint source_width, jint source_height, jfloat scale_x, jfloat scale_y, jint width, jint height,
        jint eyes_across, jint eyes_down, jfloat sharpen, jfloat denoise_step, jfloat denoise_tolerance) {
    std::lock_guard<std::mutex> lock(mutex);
    if (texture <= 0 || width <= 0 || height <= 0) return 0;
    {
        DrawState saved;
        if (!ensure_pass(enhance.shown, enhance.shown_framebuffer, enhance.shown_width, enhance.shown_height, width, height)) return 0;
    }
    EnhanceSource from;
    from.texture = static_cast<GLuint>(texture); from.external = external == JNI_TRUE;
    from.width = source_width; from.height = source_height; from.scale_x = scale_x; from.scale_y = scale_y;
    from.eyes_across = eyes_across; from.eyes_down = eyes_down;
    return enhance_frame(enhance, enhance.shown, width, height, false, from, sharpen, nullptr, denoise_step, denoise_tolerance)
        ? static_cast<jint>(enhance.shown) : 0;
}

/** Picture quality mode for browser pages, on a browser effect thread's own EGL context: one enhancer per
 * context, made, used and deleted on that thread (Godot's [enhance] stays on its own). */
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_createEnhancer(JNIEnv*, jclass) {
    return reinterpret_cast<jlong>(new Enhance());
}

/** Draws [texture] (a GL_TEXTURE_2D page of source_width x source_height, eyes_across pictures side by side)
 * into the current EGL surface (optionally enlarged for the PC desktop): denoised, sharpened and graded (11 or 21 values, or null) inside
 * [region] (x0, y0, x1, y1 of each eye's UV), the rest as it is; rows as they are. keep_alpha: the page's
 * alpha passes on. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_enhanceToWindow(JNIEnv* env, jclass, jlong handle, jint texture,
        jint source_width, jint source_height, jint eyes_across, jfloat sharpen, jfloatArray grade, jfloat denoise_step,
        jfloat denoise_tolerance, jfloatArray region, jboolean keep_alpha, jint output_width, jint output_height) {
    if (output_width < source_width || output_height < source_height ||
        (output_width != source_width && output_width > 3840) || (output_height != source_height && output_height > 2160)) return JNI_FALSE;
    Enhance* e = reinterpret_cast<Enhance*>(handle);
    if (!e || texture <= 0 || source_width <= 0 || source_height <= 0 || !region || env->GetArrayLength(region) != 4) return JNI_FALSE;
    jfloat values[kGradeAll];
    const bool graded = read_grade(env, grade, values);
    EnhanceSource from;
    from.texture = static_cast<GLuint>(texture); from.width = source_width; from.height = source_height;
    from.eyes_across = eyes_across == 2 ? 2 : 1;
    env->GetFloatArrayRegion(region, 0, 4, from.region);
    from.keep_alpha = keep_alpha == JNI_TRUE; from.to_window = true;
    return enhance_frame(*e, 0, output_width, output_height, false, from, sharpen, graded ? values : nullptr,
                         denoise_step, denoise_tolerance) ? JNI_TRUE : JNI_FALSE;
}

/** Deletes an enhancer and its GL objects; on the thread whose context made them. */
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_destroyEnhancer(JNIEnv*, jclass, jlong handle) {
    Enhance* e = reinterpret_cast<Enhance*>(handle);
    if (!e) return;
    for (int k = 0; k < 2; k++) for (GLuint program : {e->easu[k], e->finish[k], e->denoise[k], e->import[k]}) if (program) glDeleteProgram(program);
    anime4k::destroy(e->networks);
    if (e->sampler) glDeleteSamplers(1, &e->sampler);
    for (GLuint framebuffer : {e->framebuffer, e->denoised_framebuffer, e->shown_framebuffer}) if (framebuffer) glDeleteFramebuffers(1, &framebuffer);
    for (GLuint texture : {e->enlarged, e->denoised, e->shown}) if (texture) glDeleteTextures(1, &texture);
    delete e;
}

/** Alpha plan B: draws RVM's mask texture (R8, 2 x model width: left | right) into the whole acquired
 * image of [slot] laid out as the video frame (0 mono, 1 side by side, 2 top-bottom); rect maps eye UV
 * to model UV (the pair's model_content_rect). next_mask (0: none) is the following mask with its own
 * next_rect; blend in (0, 1] mixes it in for a frame between the two. motion (null: none; a direct buffer of
 * 2 x motion_width by motion_height two-byte pixels, RvmNative.maskMotionField) moves the two masks along
 * the motion between their pictures before they mix; motion_id names its content (uploaded when it changes).
 * lens (null: none) unrolls the mask as the video's own frame: half_eyes, fov degrees, span x, span y
 * (radians), source width, source height. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_drawMask(JNIEnv* env, jclass, jint slot, jint mask, jfloatArray rect,
        jint frame_layout, jint model_width, jint model_height, jfloat edge_low, jfloat edge_high,
        jint next_mask, jfloatArray next_rect, jfloat blend, jobject motion, jint motion_width, jint motion_height, jlong motion_id,
        jfloatArray lens) {
    std::lock_guard<std::mutex> lock(mutex);
    static jlong motion_uploaded = 0; // mutex: motion_id of the field in mask_motion_texture
    Picture* target = picture(slot);
    if (!target || !target->acquired || mask <= 0 || !rect || env->GetArrayLength(rect) != 4 || model_width <= 0 || model_height <= 0
        || !glIsTexture(static_cast<GLuint>(mask))) return JNI_FALSE;
    std::array<float, 4> window{}; env->GetFloatArrayRegion(rect, 0, 4, window.data());
    for (float value : window) if (!std::isfinite(value)) return JNI_FALSE;
    float unrolled[6] = {0.0f, 180.0f, 1.0f, 1.0f, 1.0f, 1.0f};
    const bool through_lens = lens && env->GetArrayLength(lens) >= 6;
    if (through_lens) env->GetFloatArrayRegion(lens, 0, 6, unrolled);
    // A second mask that cannot be used leaves the first alone: never a failed draw.
    std::array<float, 4> next_window = window;
    bool mixed = next_mask > 0 && next_rect && env->GetArrayLength(next_rect) == 4 && std::isfinite(blend) && blend > 0.0f
        && glIsTexture(static_cast<GLuint>(next_mask));
    if (mixed) {
        env->GetFloatArrayRegion(next_rect, 0, 4, next_window.data());
        for (float value : next_window) if (!std::isfinite(value)) mixed = false;
    }
    const uint8_t* field = mixed && motion && motion_width > 0 && motion_height > 0 && motion_id > 0 && next_window == window
        && env->GetDirectBufferCapacity(motion) >= static_cast<jlong>(motion_width) * 2 * motion_height * 2
        ? static_cast<const uint8_t*>(env->GetDirectBufferAddress(motion)) : nullptr;
    Picture& p = *target;
    while (glGetError() != GL_NO_ERROR) {}
    GLenum status = GL_FRAMEBUFFER_COMPLETE;
    {
        DrawState saved;
        const GLuint program = mask_draw_program();
        if (!program) return JNI_FALSE;
        if (field) {
            glActiveTexture(GL_TEXTURE2);
            if (!mask_motion_texture || !glIsTexture(mask_motion_texture)) { glGenTextures(1, &mask_motion_texture); motion_uploaded = 0; }
            glBindTexture(GL_TEXTURE_2D, mask_motion_texture);
            if (motion_uploaded != motion_id) {
                GLint alignment = 4; glGetIntegerv(GL_UNPACK_ALIGNMENT, &alignment);
                GLint unpack = 0; glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &unpack);
                glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0); glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
                glTexImage2D(GL_TEXTURE_2D, 0, GL_RG8, motion_width * 2, motion_height, 0, GL_RG, GL_UNSIGNED_BYTE, field);
                glPixelStorei(GL_UNPACK_ALIGNMENT, alignment); glBindBuffer(GL_PIXEL_UNPACK_BUFFER, static_cast<GLuint>(unpack));
                glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
                glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
                motion_uploaded = motion_id;
            }
        }
        GLuint framebuffer = 0;
        glGenFramebuffers(1, &framebuffer);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, p.acquired, 0);
        status = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
        if (status == GL_FRAMEBUFFER_COMPLETE) {
            glDisable(GL_BLEND); glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST);
            glDisable(GL_CULL_FACE); glDisable(GL_STENCIL_TEST); glDisable(GL_DITHER);
            glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
            glViewport(0, 0, p.width, p.height);
            glUseProgram(program);
            glBindVertexArray(0);
            glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(mask)); glBindSampler(0, 0);
            glUniform1i(glGetUniformLocation(program, "mask"), 0);
            glUniform4f(glGetUniformLocation(program, "rect"), window[0], window[1], window[2], window[3]);
            glActiveTexture(GL_TEXTURE1); glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(mixed ? next_mask : mask)); glBindSampler(1, 0);
            glUniform1i(glGetUniformLocation(program, "next_mask"), 1);
            glUniform4f(glGetUniformLocation(program, "next_rect"), next_window[0], next_window[1], next_window[2], next_window[3]);
            glUniform1f(glGetUniformLocation(program, "blend"), mixed ? std::min(blend, 1.0f) : 0.0f);
            // Unit 2 always holds a 2D texture: a sampler left on the default unit would share it with "mask".
            glActiveTexture(GL_TEXTURE2); glBindTexture(GL_TEXTURE_2D, field ? mask_motion_texture : static_cast<GLuint>(mask)); glBindSampler(2, 0);
            glUniform1i(glGetUniformLocation(program, "motion"), 2);
            glUniform1f(glGetUniformLocation(program, "motion_on"), field ? 1.0f : 0.0f);
            glUniform1i(glGetUniformLocation(program, "frame_layout"), frame_layout);
            glUniform1i(glGetUniformLocation(program, "lens_on"), through_lens ? 1 : 0);
            glUniform1i(glGetUniformLocation(program, "half_eyes"), static_cast<int>(unrolled[0]));
            glUniform1f(glGetUniformLocation(program, "fov"), unrolled[1]);
            glUniform2f(glGetUniformLocation(program, "span"), unrolled[2], unrolled[3]);
            glUniform2f(glGetUniformLocation(program, "source_size"), unrolled[4], unrolled[5]);
            glUniform2f(glGetUniformLocation(program, "model_size"), static_cast<float>(model_width), static_cast<float>(model_height));
            glUniform2f(glGetUniformLocation(program, "target"), static_cast<float>(p.width), static_cast<float>(p.height));
            glUniform2f(glGetUniformLocation(program, "edge"), std::isfinite(edge_low) ? edge_low : 0.0f, std::isfinite(edge_high) ? edge_high : 1.0f);
            glDrawArrays(GL_TRIANGLES, 0, 3);
        }
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &framebuffer);
    }
    const GLenum error = glGetError();
    if (status != GL_FRAMEBUFFER_COMPLETE || error != GL_NO_ERROR) {
        log(ANDROID_LOG_WARN, "drawMask framebuffer status " + std::to_string(status) + " GL error " + std::to_string(error));
        return JNI_FALSE;
    }
    return JNI_TRUE;
}

/** Counts a mask released into the mask swapchain; Godot reads it with maskVersion(). */
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_maskDrawn(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    return static_cast<jlong>(++mask_version);
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_maskVersion(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(mutex);
    return static_cast<jlong>(mask_version);
}

/** ChromaKey passthrough on the picture swapchain: draws [texture] (GL_TEXTURE_2D or decoder external)
 * into the acquired image of [slot] with YCbCr chroma keying, bounded edge despill, optional colour
 * grade, and linear-light premultiplied alpha (see chroma_layer.h). */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_VideoLayerNative_drawChroma(JNIEnv* env, jclass, jint slot, jint texture,
        jboolean external, jfloatArray params, jfloatArray grade) {
    std::lock_guard<std::mutex> lock(mutex);
    Picture* target = picture(slot);
    if (!target || !target->acquired || texture <= 0 || !params || env->GetArrayLength(params) < 17) return JNI_FALSE;
    jfloat values[17] = {};
    env->GetFloatArrayRegion(params, 0, 17, values);
    jfloat grade_values[kGradeAll] = {};
    const bool graded = read_grade(env, grade, grade_values);
    return chroma_layer::draw(target->acquired, target->width, target->height, static_cast<GLuint>(texture),
                              external == JNI_TRUE, values, graded ? grade_values : nullptr) ? JNI_TRUE : JNI_FALSE;
}
