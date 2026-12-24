// An OpenXR runtime with no headset behind it, for tests of what the player really hands over.
// Two eyes, one projection layer, no controllers. Chosen with XR_RUNTIME_JSON for one process only
// (tests/pcvr/openxr_stand_in.py), so no installed runtime or its settings are touched.
//   THRU3D_XR_LOG    file that gets a line of pixel counts for every 15th pair of eye images
//   THRU3D_XR_BLEND  "alpha": also report the alpha blend mode, as a runtime with a camera would
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <unknwn.h>
#include <GL/gl.h>
#define XR_USE_PLATFORM_WIN32
#define XR_USE_GRAPHICS_API_OPENGL
#include "openxr/openxr.h"
#include "openxr/openxr_platform.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <string>
#include <vector>

namespace {
const uint32_t SIDE = 1024;
const int64_t PERIOD = 1000000000 / 72;
struct Chain { std::vector<GLuint> images; uint32_t next = 0, layers = 1; bool color = false; XrStructureType type = XR_TYPE_UNKNOWN; };
std::deque<XrSessionState> pending;
std::map<std::string, XrPath> paths;
std::vector<std::string> names{""};
uint64_t handles = 1;
XrTime clock_now = 1000000000;
XrSessionState state = XR_SESSION_STATE_UNKNOWN;
int submitted = 0;
int until_seen = 0; // frames before anyone looks, as while a real headset is being put on
bool blends() { const char* v = std::getenv("THRU3D_XR_BLEND"); return v && !std::strcmp(v, "alpha"); }

template <typename T> T handle() { return reinterpret_cast<T>(++handles); }
template <typename T, typename F> XrResult list(uint32_t room, uint32_t* count, T* out, uint32_t total, F fill) {
    *count = total;
    if (!room) return XR_SUCCESS;
    if (room < total) return XR_ERROR_SIZE_INSUFFICIENT;
    for (uint32_t i = 0; i < total; ++i) fill(out[i], i);
    return XR_SUCCESS;
}
XrPosef identity() { return {{0, 0, 0, 1}, {0, 0, 0}}; }

void report(const Chain& chain, GLuint image) {
    const char* path = std::getenv("THRU3D_XR_LOG");
    if (!path || chain.layers != 2 || ++submitted % 15) return;
    std::vector<unsigned char> pixels(size_t(SIDE) * SIDE * 2 * 4);
    GLint bound = 0;
    glGetIntegerv(0x8C1D /* TEXTURE_BINDING_2D_ARRAY */, &bound);
    glBindTexture(0x8C1A, image);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
    glGetTexImage(0x8C1A, 0, GL_RGBA, GL_UNSIGNED_BYTE, pixels.data());
    const GLenum fault = glGetError();
    glBindTexture(0x8C1A, bound);
    int green[2] = {}, clear[2] = {}, total = 0;
    for (int eye = 0; eye < 2; ++eye) for (size_t i = 0; i < size_t(SIDE) * SIDE; i += 7) {
        const unsigned char* p = &pixels[(eye * size_t(SIDE) * SIDE + i) * 4];
        green[eye] += p[0] < 3 && p[1] > 252 && p[2] < 3 && p[3] == 255;
        clear[eye] += p[3] < 128;
        total += eye == 0;
    }
    if (FILE* f = std::fopen(path, "a")) {
        std::fprintf(f, "frame=%d green=%.3f,%.3f clear=%.3f,%.3f error=%u\n", submitted, double(green[0]) / total, double(green[1]) / total,
                     double(clear[0]) / total, double(clear[1]) / total, fault);
        std::fclose(f);
    }
}

#define CALL XRAPI_ATTR XrResult XRAPI_CALL
CALL xrEnumerateInstanceExtensionProperties_(const char*, uint32_t room, uint32_t* count, XrExtensionProperties* out) {
    return list(room, count, out, 1, [](auto& e, uint32_t) { strcpy_s(e.extensionName, XR_KHR_OPENGL_ENABLE_EXTENSION_NAME); e.extensionVersion = 10; });
}
CALL xrCreateInstance_(const XrInstanceCreateInfo*, XrInstance* out) { *out = handle<XrInstance>(); return XR_SUCCESS; }
CALL xrDestroyInstance_(XrInstance) { return XR_SUCCESS; }
CALL xrGetInstanceProperties_(XrInstance, XrInstanceProperties* p) { strcpy_s(p->runtimeName, "Thru3D stand-in"); p->runtimeVersion = XR_MAKE_VERSION(1, 0, 0); return XR_SUCCESS; }
CALL xrResultToString_(XrInstance, XrResult v, char* out) { sprintf_s(out, XR_MAX_RESULT_STRING_SIZE, "XR_%d", int(v)); return XR_SUCCESS; }
CALL xrStructureTypeToString_(XrInstance, XrStructureType v, char* out) { sprintf_s(out, XR_MAX_STRUCTURE_NAME_SIZE, "TYPE_%d", int(v)); return XR_SUCCESS; }
CALL xrGetSystem_(XrInstance, const XrSystemGetInfo*, XrSystemId* out) { *out = 1; return XR_SUCCESS; }
CALL xrGetSystemProperties_(XrInstance, XrSystemId, XrSystemProperties* p) {
    p->systemId = 1; p->vendorId = 0; strcpy_s(p->systemName, "Thru3D stand-in");
    p->graphicsProperties = {4096, 4096, 16}; p->trackingProperties = {XR_TRUE, XR_TRUE};
    return XR_SUCCESS;
}
CALL xrEnumerateViewConfigurations_(XrInstance, XrSystemId, uint32_t room, uint32_t* count, XrViewConfigurationType* out) {
    return list(room, count, out, 1, [](auto& v, uint32_t) { v = XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO; });
}
CALL xrGetViewConfigurationProperties_(XrInstance, XrSystemId, XrViewConfigurationType t, XrViewConfigurationProperties* p) { p->viewConfigurationType = t; p->fovMutable = XR_FALSE; return XR_SUCCESS; }
CALL xrEnumerateViewConfigurationViews_(XrInstance, XrSystemId, XrViewConfigurationType, uint32_t room, uint32_t* count, XrViewConfigurationView* out) {
    return list(room, count, out, 2, [](auto& v, uint32_t) {
        v.recommendedImageRectWidth = v.recommendedImageRectHeight = SIDE; v.maxImageRectWidth = v.maxImageRectHeight = 4096;
        v.recommendedSwapchainSampleCount = 1; v.maxSwapchainSampleCount = 1;
    });
}
CALL xrEnumerateEnvironmentBlendModes_(XrInstance, XrSystemId, XrViewConfigurationType, uint32_t room, uint32_t* count, XrEnvironmentBlendMode* out) {
    return list(room, count, out, blends() ? 2 : 1, [](auto& v, uint32_t i) { v = i ? XR_ENVIRONMENT_BLEND_MODE_ALPHA_BLEND : XR_ENVIRONMENT_BLEND_MODE_OPAQUE; });
}
CALL xrGetOpenGLGraphicsRequirementsKHR_(XrInstance, XrSystemId, XrGraphicsRequirementsOpenGLKHR* r) { r->minApiVersionSupported = XR_MAKE_VERSION(3, 0, 0); r->maxApiVersionSupported = XR_MAKE_VERSION(4, 6, 0); return XR_SUCCESS; }
CALL xrCreateSession_(XrInstance, const XrSessionCreateInfo*, XrSession* out) {
    *out = handle<XrSession>(); pending = {XR_SESSION_STATE_IDLE, XR_SESSION_STATE_READY}; return XR_SUCCESS;
}
CALL xrDestroySession_(XrSession) { return XR_SUCCESS; }
CALL xrBeginSession_(XrSession, const XrSessionBeginInfo*) {
    pending.push_back(XR_SESSION_STATE_SYNCHRONIZED); until_seen = 40;
    return XR_SUCCESS;
}
CALL xrEndSession_(XrSession) { return XR_SUCCESS; }
CALL xrRequestExitSession_(XrSession) { for (auto s : {XR_SESSION_STATE_STOPPING, XR_SESSION_STATE_IDLE, XR_SESSION_STATE_EXITING}) pending.push_back(s); return XR_SUCCESS; }
CALL xrPollEvent_(XrInstance, XrEventDataBuffer* out) {
    if (pending.empty()) return XR_EVENT_UNAVAILABLE;
    state = pending.front(); pending.pop_front();
    XrEventDataSessionStateChanged event{XR_TYPE_EVENT_DATA_SESSION_STATE_CHANGED};
    event.session = reinterpret_cast<XrSession>(uint64_t(1)); event.state = state; event.time = clock_now;
    std::memcpy(out, &event, sizeof(event));
    return XR_SUCCESS;
}
CALL xrEnumerateReferenceSpaces_(XrSession, uint32_t room, uint32_t* count, XrReferenceSpaceType* out) {
    return list(room, count, out, 3, [](auto& v, uint32_t i) { const XrReferenceSpaceType all[] = {XR_REFERENCE_SPACE_TYPE_VIEW, XR_REFERENCE_SPACE_TYPE_LOCAL, XR_REFERENCE_SPACE_TYPE_STAGE}; v = all[i]; });
}
CALL xrCreateReferenceSpace_(XrSession, const XrReferenceSpaceCreateInfo*, XrSpace* out) { *out = handle<XrSpace>(); return XR_SUCCESS; }
CALL xrGetReferenceSpaceBoundsRect_(XrSession, XrReferenceSpaceType, XrExtent2Df* out) { *out = {0, 0}; return XR_SPACE_BOUNDS_UNAVAILABLE; }
CALL xrDestroySpace_(XrSpace) { return XR_SUCCESS; }
CALL xrLocateSpace_(XrSpace, XrSpace, XrTime, XrSpaceLocation* out) { out->locationFlags = 15; out->pose = identity(); return XR_SUCCESS; }
CALL xrEnumerateSwapchainFormats_(XrSession, uint32_t room, uint32_t* count, int64_t* out) {
    static const int64_t all[] = {0x8C43, 0x8058, 0x88F0, 0x81A6}; // SRGB8_ALPHA8, RGBA8, DEPTH24_STENCIL8, DEPTH_COMPONENT24
    return list(room, count, out, 4, [](auto& v, uint32_t i) { v = all[i]; });
}
CALL xrCreateSwapchain_(XrSession, const XrSwapchainCreateInfo* info, XrSwapchain* out) {
    using Image3D = void(APIENTRY*)(GLenum, GLint, GLint, GLsizei, GLsizei, GLsizei, GLint, GLenum, GLenum, const void*);
    const auto image3d = reinterpret_cast<Image3D>(wglGetProcAddress("glTexImage3D"));
    auto* chain = new Chain;
    chain->layers = info->arraySize; chain->color = info->format == 0x8C43 || info->format == 0x8058;
    chain->images.resize(3); glGenTextures(3, chain->images.data());
    const GLenum target = info->arraySize > 1 ? 0x8C1A : GL_TEXTURE_2D;
    const GLenum layout = chain->color ? GL_RGBA : info->format == 0x88F0 ? 0x84F9 : GL_DEPTH_COMPONENT;
    const GLenum type = chain->color ? GL_UNSIGNED_BYTE : info->format == 0x88F0 ? 0x84FA : GL_UNSIGNED_INT;
    for (const GLuint image : chain->images) {
        glBindTexture(target, image);
        if (info->arraySize > 1) image3d(target, 0, GLint(info->format), info->width, info->height, info->arraySize, 0, layout, type, nullptr);
        else glTexImage2D(target, 0, GLint(info->format), info->width, info->height, 0, layout, type, nullptr);
        glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_LINEAR); glTexParameteri(target, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    }
    glBindTexture(target, 0);
    *out = reinterpret_cast<XrSwapchain>(chain);
    return glGetError() == GL_NO_ERROR ? XR_SUCCESS : XR_ERROR_RUNTIME_FAILURE;
}
Chain& chain_of(XrSwapchain s) { return *reinterpret_cast<Chain*>(s); }
CALL xrDestroySwapchain_(XrSwapchain s) { auto& c = chain_of(s); if (wglGetCurrentContext()) glDeleteTextures(GLsizei(c.images.size()), c.images.data()); delete &c; return XR_SUCCESS; }
CALL xrEnumerateSwapchainImages_(XrSwapchain s, uint32_t room, uint32_t* count, XrSwapchainImageBaseHeader* out) {
    auto& c = chain_of(s);
    return list(room, count, reinterpret_cast<XrSwapchainImageOpenGLKHR*>(out), uint32_t(c.images.size()), [&](auto& v, uint32_t i) { v.image = c.images[i]; });
}
CALL xrAcquireSwapchainImage_(XrSwapchain s, const XrSwapchainImageAcquireInfo*, uint32_t* index) { auto& c = chain_of(s); *index = c.next; return XR_SUCCESS; }
CALL xrWaitSwapchainImage_(XrSwapchain, const XrSwapchainImageWaitInfo*) { return XR_SUCCESS; }
// What the runtime would get.
CALL xrReleaseSwapchainImage_(XrSwapchain s, const XrSwapchainImageReleaseInfo*) {
    auto& c = chain_of(s);
    if (c.color) report(c, c.images[c.next]);
    c.next = (c.next + 1) % c.images.size();
    return XR_SUCCESS;
}
CALL xrWaitFrame_(XrSession, const XrFrameWaitInfo*, XrFrameState* out) {
    Sleep(13);
    clock_now += PERIOD;
    if (until_seen && !--until_seen) for (auto s : {XR_SESSION_STATE_VISIBLE, XR_SESSION_STATE_FOCUSED}) pending.push_back(s);
    out->predictedDisplayTime = clock_now; out->predictedDisplayPeriod = PERIOD;
    out->shouldRender = state == XR_SESSION_STATE_VISIBLE || state == XR_SESSION_STATE_FOCUSED;
    return XR_SUCCESS;
}
CALL xrBeginFrame_(XrSession, const XrFrameBeginInfo*) { return XR_SUCCESS; }
CALL xrEndFrame_(XrSession, const XrFrameEndInfo*) { return XR_SUCCESS; }
CALL xrLocateViews_(XrSession, const XrViewLocateInfo*, XrViewState* view, uint32_t room, uint32_t* count, XrView* out) {
    view->viewStateFlags = 15;
    return list(room, count, out, 2, [](auto& v, uint32_t i) { v.pose = identity(); v.pose.position.x = i ? 0.032f : -0.032f; v.fov = {-0.8f, 0.8f, 0.8f, -0.8f}; });
}
CALL xrStringToPath_(XrInstance, const char* text, XrPath* out) {
    auto& known = paths[text];
    if (!known) { known = names.size(); names.push_back(text); }
    *out = known; return XR_SUCCESS;
}
CALL xrPathToString_(XrInstance, XrPath path, uint32_t room, uint32_t* count, char* out) {
    if (path == 0 || path >= names.size()) return XR_ERROR_PATH_INVALID;
    *count = uint32_t(names[path].size() + 1);
    if (room) strcpy_s(out, room, names[path].c_str());
    return XR_SUCCESS;
}
CALL xrCreateActionSet_(XrInstance, const XrActionSetCreateInfo*, XrActionSet* out) { *out = handle<XrActionSet>(); return XR_SUCCESS; }
CALL xrDestroyActionSet_(XrActionSet) { return XR_SUCCESS; }
CALL xrCreateAction_(XrActionSet, const XrActionCreateInfo*, XrAction* out) { *out = handle<XrAction>(); return XR_SUCCESS; }
CALL xrDestroyAction_(XrAction) { return XR_SUCCESS; }
CALL xrSuggestInteractionProfileBindings_(XrInstance, const XrInteractionProfileSuggestedBinding*) { return XR_SUCCESS; }
CALL xrAttachSessionActionSets_(XrSession, const XrSessionActionSetsAttachInfo*) { return XR_SUCCESS; }
CALL xrGetCurrentInteractionProfile_(XrSession, XrPath, XrInteractionProfileState* out) { out->interactionProfile = XR_NULL_PATH; return XR_SUCCESS; }
CALL xrSyncActions_(XrSession, const XrActionsSyncInfo*) { return XR_SUCCESS; }
template <typename T> CALL still(XrSession, const XrActionStateGetInfo*, T* out) { const auto type = out->type; std::memset(out, 0, sizeof(T)); out->type = type; return XR_SUCCESS; }
CALL xrCreateActionSpace_(XrSession, const XrActionSpaceCreateInfo*, XrSpace* out) { *out = handle<XrSpace>(); return XR_SUCCESS; }
CALL xrApplyHapticFeedback_(XrSession, const XrHapticActionInfo*, const XrHapticBaseHeader*) { return XR_SUCCESS; }
CALL xrStopHapticFeedback_(XrSession, const XrHapticActionInfo*) { return XR_SUCCESS; }
CALL xrEnumerateBoundSourcesForAction_(XrSession, const XrBoundSourcesForActionEnumerateInfo*, uint32_t, uint32_t* count, XrPath*) { *count = 0; return XR_SUCCESS; }

CALL xrGetInstanceProcAddr_(XrInstance, const char* name, PFN_xrVoidFunction* out) {
#define ENTRY(n) {#n, reinterpret_cast<PFN_xrVoidFunction>(n##_)}
    static const std::map<std::string, PFN_xrVoidFunction> all{
        ENTRY(xrGetInstanceProcAddr), ENTRY(xrEnumerateInstanceExtensionProperties), ENTRY(xrCreateInstance), ENTRY(xrDestroyInstance), ENTRY(xrGetInstanceProperties),
        ENTRY(xrResultToString), ENTRY(xrStructureTypeToString), ENTRY(xrGetSystem), ENTRY(xrGetSystemProperties), ENTRY(xrEnumerateViewConfigurations),
        ENTRY(xrGetViewConfigurationProperties), ENTRY(xrEnumerateViewConfigurationViews), ENTRY(xrEnumerateEnvironmentBlendModes), ENTRY(xrGetOpenGLGraphicsRequirementsKHR),
        ENTRY(xrCreateSession), ENTRY(xrDestroySession), ENTRY(xrBeginSession), ENTRY(xrEndSession), ENTRY(xrRequestExitSession), ENTRY(xrPollEvent),
        ENTRY(xrEnumerateReferenceSpaces), ENTRY(xrCreateReferenceSpace), ENTRY(xrGetReferenceSpaceBoundsRect), ENTRY(xrDestroySpace), ENTRY(xrLocateSpace),
        ENTRY(xrEnumerateSwapchainFormats), ENTRY(xrCreateSwapchain), ENTRY(xrDestroySwapchain), ENTRY(xrEnumerateSwapchainImages), ENTRY(xrAcquireSwapchainImage),
        ENTRY(xrWaitSwapchainImage), ENTRY(xrReleaseSwapchainImage), ENTRY(xrWaitFrame), ENTRY(xrBeginFrame), ENTRY(xrEndFrame), ENTRY(xrLocateViews),
        ENTRY(xrStringToPath), ENTRY(xrPathToString), ENTRY(xrCreateActionSet), ENTRY(xrDestroyActionSet), ENTRY(xrCreateAction), ENTRY(xrDestroyAction),
        ENTRY(xrSuggestInteractionProfileBindings), ENTRY(xrAttachSessionActionSets), ENTRY(xrGetCurrentInteractionProfile), ENTRY(xrSyncActions),
        ENTRY(xrCreateActionSpace), ENTRY(xrApplyHapticFeedback), ENTRY(xrStopHapticFeedback), ENTRY(xrEnumerateBoundSourcesForAction),
        {"xrGetActionStateBoolean", reinterpret_cast<PFN_xrVoidFunction>(still<XrActionStateBoolean>)}, {"xrGetActionStateFloat", reinterpret_cast<PFN_xrVoidFunction>(still<XrActionStateFloat>)},
        {"xrGetActionStateVector2f", reinterpret_cast<PFN_xrVoidFunction>(still<XrActionStateVector2f>)}, {"xrGetActionStatePose", reinterpret_cast<PFN_xrVoidFunction>(still<XrActionStatePose>)}};
    const auto found = all.find(name);
    *out = found == all.end() ? nullptr : found->second;
    return *out ? XR_SUCCESS : XR_ERROR_FUNCTION_UNSUPPORTED;
}
}

// openxr_loader_negotiation.h, which is not among the headers here.
struct RuntimeRequest { int type; uint32_t version; size_t size; uint32_t interface_version; XrVersion api; PFN_xrGetInstanceProcAddr get; };
extern "C" __declspec(dllexport) XrResult XRAPI_CALL xrNegotiateLoaderRuntimeInterface(const void*, RuntimeRequest* request) {
    request->interface_version = 1; request->api = XR_MAKE_VERSION(1, 0, 34); request->get = xrGetInstanceProcAddr_;
    return XR_SUCCESS;
}
