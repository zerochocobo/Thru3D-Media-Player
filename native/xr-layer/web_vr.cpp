// WebXR pages in the player. Gecko has an interface for a host that owns the headset: one block of shared
// memory (third_party/geckoview/moz_external_vr.h, protocol 19). Head and hands go in every frame, and a page
// that presents puts its two eyes into a SurfaceTexture. Both eyes are copied here into one swapchain and
// submitted as a projection layer with the head pose the page drew them for, so that the runtime corrects
// a slow page for head motion.
//
// Everything but suspend() runs on Godot's frame thread, which on Android is its render thread too.
// Measured with research/webxr_quest before this was written (docs/WEB_BROWSER_WEBXR_FEASIBILITY_20261227_CN.md).
#include <jni.h>
#include <android/log.h>
#include <EGL/egl.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <mutex>
#include <string>
#include <vector>
#define XR_USE_PLATFORM_ANDROID
#define XR_USE_GRAPHICS_API_OPENGL_ES
#include <openxr/openxr.h>
#include <openxr/openxr_platform.h>
#include "gl_state.h"
#include "moz_external_vr.h"

namespace {
using namespace mozilla::gfx;
constexpr float kPi = 3.14159265358979f;
// One hand from Godot: grip pose and aim pose (xyz, quaternion xyzw), then these.
constexpr int kHand = 22;
enum { kTrigger = 14, kSqueeze, kStickX, kStickY, kStickClick, kLower, kUpper, kPresent };

VRExternalShmem shm;            // read and written by Gecko's threads under its own mutexes
VRSystemState sys;              // our side of it, copied over whole
VRBrowserState browser;         // the last copy of Gecko's side
std::mutex sys_mutex;           // suspend() comes from Android's main thread
bool ready = false;
jclass textures = nullptr;
jmethodID acquire_id = nullptr, release_id = nullptr, clear_id = nullptr;

struct Pose { uint64_t id = 0; XrPosef eye[2]{}; XrFovf fov[2]{}; };
struct Runtime {
    XrInstance instance = XR_NULL_HANDLE;
    XrSession session = XR_NULL_HANDLE;
    PFN_xrLocateViews locate = nullptr;
    PFN_xrCreateSwapchain create = nullptr;
    PFN_xrDestroySwapchain destroy = nullptr;
    PFN_xrEnumerateSwapchainImages enumerate = nullptr;
    PFN_xrAcquireSwapchainImage acquire = nullptr;
    PFN_xrWaitSwapchainImage wait = nullptr;
    PFN_xrReleaseSwapchainImage release = nullptr;
    int width = 0, height = 0;  // one eye
} xr;
XrSwapchain chain = XR_NULL_HANDLE;
std::vector<GLuint> images;
XrCompositionLayerProjection layer{};
std::array<XrCompositionLayerProjectionView, 2> views{};
std::array<Pose, 64> drawn{};
XrPosef base{{0, 0, 0, 1}, {0, 0, 0}};  // where the page's space starts: the head on entering, upright
bool based = false, active = false, leaving = false, have = false;
bool due = false;  // no picture taken yet since the last frame(): the engine asks for its layers more than once
int unused = 0;
uint64_t last_frame = 0, generation = 0;
double began = 0, budget = 0;
bool selecting[2]{}, squeezing[2]{};
GLuint program = 0;
// For the debug report: pictures taken, those without their pose, and the copy's share of the frame.
uint64_t taken = 0, unposed = 0, refused = 0;

template <class T> T made(XrStructureType type) { T value{}; value.type = type; return value; }
double now() { timespec t{}; clock_gettime(CLOCK_MONOTONIC, &t); return static_cast<double>(t.tv_sec) + static_cast<double>(t.tv_nsec) / 1e9; }
void warn(const std::string& text) { __android_log_write(ANDROID_LOG_WARN, "QuestVideoLayer", ("web VR: " + text).c_str()); }

XrQuaternionf turn(const XrQuaternionf& a, const XrQuaternionf& b) {
    return {a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y, a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
            a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w, a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z};
}
XrVector3f turned(const XrQuaternionf& q, const XrVector3f& v) {
    const XrQuaternionf r = turn(turn(q, {v.x, v.y, v.z, 0}), {-q.x, -q.y, -q.z, q.w});
    return {r.x, r.y, r.z};
}
/** [pose] of the play space as the page sees it. */
XrPosef seen(const XrPosef& pose) {
    const XrQuaternionf back{-base.orientation.x, -base.orientation.y, -base.orientation.z, base.orientation.w};
    return {turn(back, pose.orientation), turned(back, {pose.position.x - base.position.x, pose.position.y - base.position.y, pose.position.z - base.position.z})};
}
void put(VRPose& to, const XrPosef& pose) {
    std::memcpy(to.orientation.data(), &pose.orientation, sizeof pose.orientation);
    std::memcpy(to.position.data(), &pose.position, sizeof pose.position);
}

void describe() {
    std::memset(&shm, 0, sizeof shm); std::memset(static_cast<void*>(&sys), 0, sizeof sys);
    for (auto* m : {&shm.systemMutex, &shm.geckoMutex, &shm.servoMutex}) pthread_mutex_init(m, nullptr);
    for (auto* c : {&shm.systemCond, &shm.geckoCond, &shm.servoCond}) pthread_cond_init(c, nullptr);
    shm.version = kVRExternalVersion; shm.size = sizeof shm;
    auto& d = sys.displayState;
    std::strcpy(d.displayName.data(), "Thru3D");
    using C = VRDisplayCapabilityFlags;
    const auto bits = [](C c) { return static_cast<uint16_t>(c); };
    d.capabilityFlags = static_cast<C>(bits(C::Cap_Position) | bits(C::Cap_Orientation) | bits(C::Cap_Present) |
        bits(C::Cap_StageParameters) | bits(C::Cap_Inline) | bits(C::Cap_ImmersiveVR));
    d.blendMode = VRDisplayBlendMode::Opaque;
    d.nativeFramebufferScaleFactor = 1.f;
    d.isConnected = d.isMounted = true;
    d.stageSize.width = d.stageSize.height = 2;
    for (int i = 0; i < 16; i += 5) d.sittingToStandingTransform[i] = 1.f;
    d.lastSubmittedFrameSuccessful = true;
    sys.sensorState.flags = static_cast<C>(bits(C::Cap_Position) | bits(C::Cap_Orientation));
    sys.sensorState.pose.orientation[3] = 1.f;
    for (int i = 0; i < 16; i += 5) sys.sensorState.leftViewMatrix[i] = sys.sensorState.rightViewMatrix[i] = 1.f;
    sys.enumerationCompleted = false;  // until the runtime has given real eyes
}

/** Under sys_mutex. Gecko clears the block whenever it looks for a headset again: all of it is written every time. */
void push() {
    sys.displayState.presentingGeneration = static_cast<uint32_t>(generation);
    pthread_mutex_lock(&shm.systemMutex);
    shm.version = kVRExternalVersion; shm.size = sizeof shm;
    std::memcpy(static_cast<void*>(&shm.state), &sys, sizeof sys);
    pthread_cond_broadcast(&shm.systemCond);
    pthread_mutex_unlock(&shm.systemMutex);
}

/** Gecko's side now, waiting no later than [until] for a picture not taken yet. */
const VRLayer_Stereo_Immersive& poll(double until) {
    pthread_mutex_lock(&shm.geckoMutex);
    for (;;) {
        const auto& l = shm.geckoState.layerState[0];
        const bool fresh = l.type == VRLayerType::LayerType_Stereo_Immersive && l.layer_stereo_immersive.textureHandle &&
            l.layer_stereo_immersive.frameId != last_frame;
        const double left = until - now();
        if (fresh || left <= 0 || !shm.geckoState.presentationActive) break;
        timespec t{}; clock_gettime(CLOCK_REALTIME, &t);
        const long ns = t.tv_nsec + static_cast<long>(left * 1e9);
        t.tv_sec += ns / 1000000000L; t.tv_nsec = ns % 1000000000L;
        if (pthread_cond_timedwait(&shm.geckoCond, &shm.geckoMutex, &t)) break;
    }
    std::memcpy(static_cast<void*>(&browser), &shm.geckoState, sizeof browser);
    pthread_mutex_unlock(&shm.geckoMutex);
    return browser.layerState[0].layer_stereo_immersive;
}

GLuint shader(GLenum type, const char* source) {
    const GLuint made = glCreateShader(type);
    glShaderSource(made, 1, &source, nullptr); glCompileShader(made);
    GLint ok = 0; glGetShaderiv(made, GL_COMPILE_STATUS, &ok);
    if (ok) return made;
    char text[512] = {}; glGetShaderInfoLog(made, sizeof(text) - 1, nullptr, text);
    warn(text); glDeleteShader(made);
    return 0;
}
bool drawable() {
    if (program && glIsProgram(program)) return true;
    const GLuint vs = shader(GL_VERTEX_SHADER, "#version 300 es\n"
        "uniform mat4 surface_transform; uniform vec4 region; out vec2 at;\n"
        "void main() { vec2 p = vec2(gl_VertexID & 1, gl_VertexID >> 1); at = (surface_transform * vec4(region.xy + p * region.zw, 0.0, 1.0)).xy; gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }\n");
    // The write to the sRGB image encodes again: the bytes stay what the page drew.
    const GLuint fs = shader(GL_FRAGMENT_SHADER, "#version 300 es\n#extension GL_OES_EGL_image_external_essl3 : require\n"
        "precision highp float; uniform highp samplerExternalOES page; in vec2 at; out vec4 result;\n"
        "vec3 to_linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)); }\n"
        "void main() { result = vec4(to_linear(texture(page, at).rgb), 1.0); }\n");
    if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return false; }
    program = glCreateProgram();
    glAttachShader(program, vs); glAttachShader(program, fs); glLinkProgram(program);
    glDeleteShader(vs); glDeleteShader(fs);
    GLint ok = 0; glGetProgramiv(program, GL_LINK_STATUS, &ok);
    if (!ok) { warn("program does not link"); glDeleteProgram(program); program = 0; }
    return program != 0;
}

bool open_chain() {
    if (chain) return true;
    auto info = made<XrSwapchainCreateInfo>(XR_TYPE_SWAPCHAIN_CREATE_INFO);
    info.usageFlags = XR_SWAPCHAIN_USAGE_COLOR_ATTACHMENT_BIT | XR_SWAPCHAIN_USAGE_SAMPLED_BIT;
    info.format = GL_SRGB8_ALPHA8; info.sampleCount = info.faceCount = info.arraySize = info.mipCount = 1;
    info.width = static_cast<uint32_t>(xr.width * 2); info.height = static_cast<uint32_t>(xr.height);
    uint32_t count = 0;
    XrResult result = xr.create(xr.session, &info, &chain);
    if (XR_SUCCEEDED(result)) result = xr.enumerate(chain, 0, &count, nullptr);
    std::vector<XrSwapchainImageOpenGLESKHR> found(count, XrSwapchainImageOpenGLESKHR{XR_TYPE_SWAPCHAIN_IMAGE_OPENGL_ES_KHR, nullptr, 0});
    if (XR_SUCCEEDED(result) && count) result = xr.enumerate(chain, count, &count, reinterpret_cast<XrSwapchainImageBaseHeader*>(found.data()));
    if (XR_FAILED(result) || !count) {
        warn("swapchain failed: " + std::to_string(result));
        if (chain) xr.destroy(chain);
        chain = XR_NULL_HANDLE; return false;
    }
    images.clear();
    for (const auto& image : found) images.push_back(image.image);
    return true;
}

/** Both eyes of the picture behind [handle] into the next image. */
bool copy(JNIEnv* env, const VRLayer_Stereo_Immersive& from) {
    if (!open_chain()) return false;
    while (glGetError() != GL_NO_ERROR) {}
    if (!drawable()) return false;
    quest::GlState saved;
    auto frame = static_cast<jfloatArray>(env->CallStaticObjectMethod(textures, acquire_id, static_cast<jlong>(from.textureHandle),
        reinterpret_cast<jlong>(eglGetCurrentContext())));
    if (env->ExceptionCheck()) { env->ExceptionDescribe(); env->ExceptionClear(); return false; }
    if (!frame) return false;
    std::array<float, 17> values{}; env->GetFloatArrayRegion(frame, 0, 17, values.data()); env->DeleteLocalRef(frame);
    uint32_t index = 0;
    auto wait = made<XrSwapchainImageWaitInfo>(XR_TYPE_SWAPCHAIN_IMAGE_WAIT_INFO); wait.timeout = 100'000'000;
    const bool acquired = XR_SUCCEEDED(xr.acquire(chain, nullptr, &index));
    bool done = false;
    if (acquired && xr.wait(chain, &wait) == XR_SUCCESS && index < images.size()) {
        GLuint framebuffer = 0, array = 0;
        glGenFramebuffers(1, &framebuffer); glGenVertexArrays(1, &array);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer); glBindVertexArray(array);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, images[index], 0);
        done = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
        if (done) {
            const GLenum attachment = GL_COLOR_ATTACHMENT0;
            glInvalidateFramebuffer(GL_DRAW_FRAMEBUFFER, 1, &attachment);
            glUseProgram(program); glActiveTexture(GL_TEXTURE0); glBindSampler(0, 0);
            glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(values[16]));
            glUniform1i(glGetUniformLocation(program, "page"), 0);
            glUniformMatrix4fv(glGetUniformLocation(program, "surface_transform"), 1, GL_FALSE, values.data());
            for (int eye = 0; eye < 2; ++eye) {
                const auto& r = eye ? from.rightEyeRect : from.leftEyeRect;
                glViewport(eye * xr.width, 0, xr.width, xr.height);
                glUniform4f(glGetUniformLocation(program, "region"), r.x, r.y, r.width, r.height);
                glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
            }
        }
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0); glBindVertexArray(0);
        glDeleteFramebuffers(1, &framebuffer); glDeleteVertexArrays(1, &array);
        glFlush();
        done = glGetError() == GL_NO_ERROR && done;
    }
    if (acquired) done = XR_SUCCEEDED(xr.release(chain, nullptr)) && done;
    // Kept, the picture would stop the page: most of these textures have one buffer.
    env->CallStaticVoidMethod(textures, release_id);
    if (env->ExceptionCheck()) env->ExceptionClear();
    return done;
}

void close_picture(JNIEnv* env) {
    have = false; last_frame = 0;
    if (textures) { env->CallStaticVoidMethod(textures, clear_id); if (env->ExceptionCheck()) env->ExceptionClear(); }
}

void hand(int side, const float* v, uint64_t frame) {
    auto& c = sys.controllerState[side];
    if (v[kPresent] < 0.5f) {
        // The page counts a hand's actions by these: they outlive the hand.
        const auto keep = c; c = {};
        c.selectActionStartFrameId = keep.selectActionStartFrameId; c.selectActionStopFrameId = keep.selectActionStopFrameId;
        c.squeezeActionStartFrameId = keep.squeezeActionStartFrameId; c.squeezeActionStopFrameId = keep.squeezeActionStopFrameId;
        selecting[side] = squeezing[side] = false;
        return;
    }
    std::strcpy(c.controllerName.data(), side ? "Oculus Touch (Right)" : "Oculus Touch (Left)");
    c.hand = side ? ControllerHand::Right : ControllerHand::Left;
    c.type = VRControllerType::OculusTouch3; c.targetRayMode = TargetRayMode::TrackedPointer; c.mappingType = GamepadMappingType::XRStandard;
    c.numButtons = 6; c.numAxes = 4; c.numHaptics = 0;
    using F = ControllerCapabilityFlags;
    c.flags = static_cast<F>(static_cast<uint16_t>(F::Cap_Position) | static_cast<uint16_t>(F::Cap_Orientation) | static_cast<uint16_t>(F::Cap_GripSpacePosition));
    const auto pose = [&](const float* p) { return seen({{p[3], p[4], p[5], p[6]}, {p[0], p[1], p[2]}}); };
    put(c.pose, pose(v)); put(c.targetRayPose, pose(v + 7));
    c.isPositionValid = c.isOrientationValid = true;
    const auto action = [&](float amount, bool& held, uint64_t& start, uint64_t& stop) {
        const bool down = amount > (held ? 0.4f : 0.6f);
        if (down && !held) start = frame;
        if (!down && held) stop = frame;
        held = down;
    };
    action(v[kTrigger], selecting[side], c.selectActionStartFrameId, c.selectActionStopFrameId);
    action(v[kSqueeze], squeezing[side], c.squeezeActionStartFrameId, c.squeezeActionStopFrameId);
    const float amount[6] = {v[kTrigger], v[kSqueeze], 0, v[kStickClick], v[kLower], v[kUpper]};
    c.buttonPressed = c.buttonTouched = 0;
    for (int i = 0; i < 6; ++i) {
        const bool down = i == 0 ? selecting[side] : i == 1 ? squeezing[side] : amount[i] > 0.5f;
        if (down) c.buttonPressed |= 1ull << i;
        if (amount[i] > 0.05f) c.buttonTouched |= 1ull << i;
        c.triggerValue[static_cast<size_t>(i)] = amount[i];
    }
    c.axisValue[0] = c.axisValue[1] = 0;
    c.axisValue[2] = v[kStickX]; c.axisValue[3] = -v[kStickY]; // WebXR: pushed forward is -1
}

/** The calls and eye size of [session]; a new session has none of the old one's swapchains. */
bool attach(XrInstance instance, XrSession session, XrSystemId system, PFN_xrGetInstanceProcAddr get) {
    if (xr.session == session && xr.instance == instance) return xr.width > 0;
    xr = {}; chain = XR_NULL_HANDLE; images.clear(); have = based = false;
    const auto find = [&](const char* name) { PFN_xrVoidFunction f = nullptr; return XR_FAILED(get(instance, name, &f)) ? nullptr : f; };
    const auto sizes = reinterpret_cast<PFN_xrEnumerateViewConfigurationViews>(find("xrEnumerateViewConfigurationViews"));
    xr.instance = instance; xr.session = session;
    xr.locate = reinterpret_cast<PFN_xrLocateViews>(find("xrLocateViews"));
    xr.create = reinterpret_cast<PFN_xrCreateSwapchain>(find("xrCreateSwapchain"));
    xr.destroy = reinterpret_cast<PFN_xrDestroySwapchain>(find("xrDestroySwapchain"));
    xr.enumerate = reinterpret_cast<PFN_xrEnumerateSwapchainImages>(find("xrEnumerateSwapchainImages"));
    xr.acquire = reinterpret_cast<PFN_xrAcquireSwapchainImage>(find("xrAcquireSwapchainImage"));
    xr.wait = reinterpret_cast<PFN_xrWaitSwapchainImage>(find("xrWaitSwapchainImage"));
    xr.release = reinterpret_cast<PFN_xrReleaseSwapchainImage>(find("xrReleaseSwapchainImage"));
    if (!sizes || !xr.locate || !xr.create || !xr.destroy || !xr.enumerate || !xr.acquire || !xr.wait || !xr.release) return false;
    std::array<XrViewConfigurationView, 2> found{made<XrViewConfigurationView>(XR_TYPE_VIEW_CONFIGURATION_VIEW), made<XrViewConfigurationView>(XR_TYPE_VIEW_CONFIGURATION_VIEW)};
    uint32_t count = 0;
    if (XR_FAILED(sizes(instance, system, XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO, 2, &count, found.data())) || count != 2) return false;
    xr.width = static_cast<int>(found[0].recommendedImageRectWidth); xr.height = static_cast<int>(found[0].recommendedImageRectHeight);
    std::lock_guard<std::mutex> lock(sys_mutex);
    sys.displayState.eyeResolution.width = xr.width; sys.displayState.eyeResolution.height = xr.height;
    return xr.width > 0 && xr.height > 0;
}
}  // namespace

#define WEB_VR(type, name) extern "C" JNIEXPORT type JNICALL Java_org_vrpassthroughplayer_plugin_WebVrNative_##name

// Before Gecko starts: the block it is given. It lives as long as the process, as Gecko does.
WEB_VR(jlong, context)(JNIEnv* env, jclass, jclass owner) {
    if (!ready) {
        acquire_id = env->GetStaticMethodID(owner, "acquire", "(JJ)[F");
        release_id = env->GetStaticMethodID(owner, "release", "()V");
        clear_id = env->GetStaticMethodID(owner, "clear", "()V");
        if (env->ExceptionCheck() || !acquire_id || !release_id || !clear_id) { env->ExceptionClear(); return 0; }
        textures = static_cast<jclass>(env->NewGlobalRef(owner));
        describe();
        ready = textures != nullptr;
    }
    return ready ? static_cast<jlong>(reinterpret_cast<uintptr_t>(&shm)) : 0;
}

// Each frame, once Godot has its time: head and hands to the page. [floor] is how far the real floor lies below
// the play space's origin; [hands] is two hands of kHand values. Whether a page is presenting.
WEB_VR(jboolean, frame)(JNIEnv* env, jclass, jlong instance, jlong session, jlong system, jlong get_proc, jlong space,
        jlong time, jfloat refresh, jfloat floor, jfloatArray hands) {
    if (!ready || !instance || !session || !get_proc || !space || time <= 0 || !hands || env->GetArrayLength(hands) != kHand * 2) return JNI_FALSE;
    if (!attach(reinterpret_cast<XrInstance>(static_cast<uintptr_t>(instance)), reinterpret_cast<XrSession>(static_cast<uintptr_t>(session)),
            static_cast<XrSystemId>(system), reinterpret_cast<PFN_xrGetInstanceProcAddr>(static_cast<uintptr_t>(get_proc)))) return JNI_FALSE;
    began = now(); budget = 0.65 / static_cast<double>(std::clamp(refresh, 60.f, 144.f));
    std::array<float, kHand * 2> held{}; env->GetFloatArrayRegion(hands, 0, kHand * 2, held.data());
    const auto xr_space = reinterpret_cast<XrSpace>(static_cast<uintptr_t>(space));
    auto at = made<XrViewLocateInfo>(XR_TYPE_VIEW_LOCATE_INFO); at.viewConfigurationType = XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO;
    at.displayTime = time; at.space = xr_space;
    auto state = made<XrViewState>(XR_TYPE_VIEW_STATE);
    std::array<XrView, 2> eye{made<XrView>(XR_TYPE_VIEW), made<XrView>(XR_TYPE_VIEW)};
    uint32_t count = 0;
    const XrResult located = xr.locate(xr.session, &at, &state, 2, &count, eye.data());
    constexpr XrViewStateFlags needed = XR_VIEW_STATE_ORIENTATION_VALID_BIT | XR_VIEW_STATE_POSITION_VALID_BIT;
    std::lock_guard<std::mutex> lock(sys_mutex);
    auto& d = sys.displayState; auto& s = sys.sensorState;
    d.suppressFrames = false;
    if (XR_SUCCEEDED(located) && count == 2 && (state.viewStateFlags & needed) == needed) {
        const auto& l = eye[0].pose; const auto& r = eye[1].pose;
        XrPosef head{l.orientation, {(l.position.x + r.position.x) / 2, (l.position.y + r.position.y) / 2, (l.position.z + r.position.z) / 2}};
        if (!based) {
            based = true;
            const XrVector3f ahead = turned(head.orientation, {0, 0, -1});
            const float half = std::atan2(-ahead.x, -ahead.z) / 2;
            base = {{0, std::sin(half), 0, std::cos(half)}, head.position};
            d.sittingToStandingTransform[13] = base.position.y + floor;
        }
        const float dx = r.position.x - l.position.x, dy = r.position.y - l.position.y, dz = r.position.z - l.position.z;
        const float half = std::sqrt(dx*dx + dy*dy + dz*dz) / 2;
        put(s.pose, seen(head));
        ++s.inputFrameID; s.timestamp = static_cast<double>(time) / 1e9;
        Pose& p = drawn[s.inputFrameID % drawn.size()]; p.id = s.inputFrameID;
        for (int e = 0; e < 2; ++e) {
            const auto& f = eye[static_cast<size_t>(e)].fov;
            constexpr float degrees = 180.f / kPi;
            d.eyeFOV[e].upDegrees = f.angleUp * degrees; d.eyeFOV[e].downDegrees = -f.angleDown * degrees;
            d.eyeFOV[e].leftDegrees = -f.angleLeft * degrees; d.eyeFOV[e].rightDegrees = f.angleRight * degrees;
            d.eyeTranslation[e].x = e ? half : -half; d.eyeTranslation[e].y = d.eyeTranslation[e].z = 0;
            // What the page draws from: the head, with the eyes only moved apart.
            const XrVector3f side = turned(head.orientation, {e ? half : -half, 0, 0});
            p.eye[e] = {head.orientation, {head.position.x + side.x, head.position.y + side.y, head.position.z + side.z}};
            p.fov[e] = f;
        }
        for (int h = 0; h < 2; ++h) hand(h, held.data() + h * kHand, s.inputFrameID);
        sys.enumerationCompleted = true;
        layer.space = xr_space;
    }
    push();
    poll(0);
    due = true;
    const bool was = active;
    active = browser.presentationActive;
    if (active && !was) { based = false; leaving = false; unused = 0; close_picture(env); }
    if (!active && was) { leaving = false; close_picture(env); }
    return active && !leaving ? JNI_TRUE : JNI_FALSE;
}

// Godot's frame end: the projection layer to submit, with the page's new picture if there is one; 0 without any.
WEB_VR(jlong, take)(JNIEnv* env, jclass) {
    if (!ready || !xr.session) return 0;
    if (!active) {
        // Two frames after its last use, no frame in flight names it any more.
        if (chain && ++unused > 2) { xr.destroy(chain); chain = XR_NULL_HANDLE; images.clear(); }
        return 0;
    }
    const auto& from = poll(leaving || !due ? 0 : began + budget);
    if (due && browser.presentationActive && browser.layerState[0].type == VRLayerType::LayerType_Stereo_Immersive && from.textureHandle && from.frameId != last_frame) {
        if (!leaving) {
            if (copy(env, from)) {
                const Pose& p = drawn[from.inputFrameId % drawn.size()];
                if (p.id == from.inputFrameId || !have) for (size_t e = 0; e < 2; ++e) {
                    views[e] = made<XrCompositionLayerProjectionView>(XR_TYPE_COMPOSITION_LAYER_PROJECTION_VIEW);
                    views[e].pose = p.eye[e]; views[e].fov = p.fov[e];
                    views[e].subImage.swapchain = chain;
                    views[e].subImage.imageRect = {{static_cast<int>(e) * xr.width, 0}, {xr.width, xr.height}};
                }
                if (p.id != from.inputFrameId) ++unposed;
                have = p.id != 0; ++taken;
            } else if (refused++ % 100 == 0) warn("picture not taken, " + std::to_string(refused) + " times");
        }
        due = false;
        // Gecko draws the next one only after this answer, taken or not.
        last_frame = from.frameId;
        std::lock_guard<std::mutex> lock(sys_mutex);
        sys.displayState.lastSubmittedFrameId = last_frame;
        push();
    }
    if (!have || leaving) return 0;
    layer.type = XR_TYPE_COMPOSITION_LAYER_PROJECTION; layer.next = nullptr; layer.layerFlags = 0;
    layer.viewCount = 2; layer.views = views.data();
    return static_cast<jlong>(reinterpret_cast<uintptr_t>(&layer));
}

// The viewer goes back to the page: Gecko ends the session, and nothing of it is shown meanwhile.
WEB_VR(void, leave)(JNIEnv*, jclass) {
    if (!ready || !active) return;
    leaving = true;
    std::lock_guard<std::mutex> lock(sys_mutex);
    ++generation; push();
}
WEB_VR(void, recenter)(JNIEnv*, jclass) { based = false; }

// Any thread: no frames will come (headset off, app in the background). Gecko's thread would wait for an answer.
WEB_VR(void, suspend)(JNIEnv*, jclass) {
    if (!ready) return;
    std::lock_guard<std::mutex> lock(sys_mutex);
    sys.displayState.suppressFrames = true; push();
}
WEB_VR(jstring, status)(JNIEnv* env, jclass) {
    char text[256];
    std::snprintf(text, sizeof text, "{\"active\":%s,\"leaving\":%s,\"picture\":%s,\"taken\":%llu,\"unposed\":%llu,\"refused\":%llu,\"eye\":[%d,%d]}",
        active ? "true" : "false", leaving ? "true" : "false", have ? "true" : "false", static_cast<unsigned long long>(taken),
        static_cast<unsigned long long>(unposed), static_cast<unsigned long long>(refused), xr.width, xr.height);
    return env->NewStringUTF(text);
}
