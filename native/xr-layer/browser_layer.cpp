// Browser quads use the same Android Surface swapchain path as video_layer.cpp.
// A real subImage crop keeps Gecko's viewport/session intact and cannot leak into peer holes.
#include <jni.h>
#include <array>
#include <cmath>
#define XR_USE_PLATFORM_ANDROID
#include <openxr/openxr.h>
#include <openxr/openxr_platform.h>
#include "layer_layout.h"

namespace {
// A flat page, or one bent round a cylinder (left/right) or over a sphere by longitude and latitude.
struct Shape {
    XrCompositionLayerQuad quad{};
    XrCompositionLayerCylinderKHR cylinder{};
    XrCompositionLayerEquirect2KHR equirect{};
    int type = 0;
    bool swapEyes = false;
    void* address() { return type == 1 ? static_cast<void*>(&cylinder) : type == 2 ? static_cast<void*>(&equirect) : static_cast<void*>(&quad); }
};
// The three layer structures share their leading members (flags, space, visibility, image, pose).
template <class F> void each(Shape& shape, F apply) {
    if (shape.type == 1) apply(shape.cylinder); else if (shape.type == 2) apply(shape.equirect); else apply(shape.quad);
}
struct BrowserLayer {
    XrSession session = XR_NULL_HANDLE;
    XrSwapchain swapchain = XR_NULL_HANDLE;
    PFN_xrDestroySwapchain destroy = nullptr;
    jobject surface = nullptr;
    int width = 0, height = 0;
    Shape whole;
    std::array<Shape, 2> eyes{};
    XrCompositionLayerImageLayoutFB layout{};
};
// Accessed only on Godot's frame thread, like VideoLayer's provider addresses.
// Four browser slots, login, two alternating AirPlay producers, PC desktop and PC stereo pair.
std::array<BrowserLayer, 9> layers;
BrowserLayer* slot(int id) { return id >= 1 && id <= static_cast<int>(layers.size()) ? &layers[id - 1] : nullptr; }
void release(JNIEnv* env, BrowserLayer& layer, bool destroy) {
    if (destroy && layer.swapchain && layer.destroy) layer.destroy(layer.swapchain);
    if (layer.surface) env->DeleteGlobalRef(layer.surface);
    layer = {};
}


}

extern "C" JNIEXPORT jobject JNICALL
Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_create(JNIEnv* env, jclass, jint id,
        jlong instance, jlong session, jlong get_proc, jint width, jint height) {
    auto* layer = slot(id);
    if (!layer || !instance || !session || !get_proc || width < 16 || height < 16) return nullptr;
    if (id == 9) {
        if (width < 32 || width % 2 || width > 7680 || height > 2160) return nullptr;
    } else if (width > 4096 || height > 4096) return nullptr;
    auto xr_session = reinterpret_cast<XrSession>(static_cast<uintptr_t>(session));
    // A destroyed session already destroyed its children. Never destroy an old handle again.
    if (layer->swapchain && layer->session != xr_session) release(env, *layer, false);
    if (layer->swapchain) return nullptr; // Only the acknowledged detach path may replace a live producer.
    auto get = reinterpret_cast<PFN_xrGetInstanceProcAddr>(static_cast<uintptr_t>(get_proc));
    auto xr_instance = reinterpret_cast<XrInstance>(static_cast<uintptr_t>(instance));
    PFN_xrVoidFunction create_fn = nullptr, destroy_fn = nullptr;
    if (XR_FAILED(get(xr_instance, "xrCreateSwapchainAndroidSurfaceKHR", &create_fn)) || !create_fn ||
        XR_FAILED(get(xr_instance, "xrDestroySwapchain", &destroy_fn)) || !destroy_fn) return nullptr;
    XrSwapchainCreateInfo info{};
    info.type = XR_TYPE_SWAPCHAIN_CREATE_INFO;
    info.usageFlags = XR_SWAPCHAIN_USAGE_SAMPLED_BIT | XR_SWAPCHAIN_USAGE_COLOR_ATTACHMENT_BIT | XR_SWAPCHAIN_USAGE_MUTABLE_FORMAT_BIT;
    info.width = static_cast<uint32_t>(width); info.height = static_cast<uint32_t>(height);
    jobject surface = nullptr;
    XrSwapchain swapchain = XR_NULL_HANDLE;
    auto destroy = reinterpret_cast<PFN_xrDestroySwapchain>(destroy_fn);
    auto result = reinterpret_cast<PFN_xrCreateSwapchainAndroidSurfaceKHR>(create_fn)(xr_session, &info, &swapchain, &surface);
    if (XR_FAILED(result) || !swapchain || !surface) {
        if (swapchain) destroy(swapchain);
        if (surface) env->DeleteLocalRef(surface);
        return nullptr;
    }
    layer->surface = env->NewGlobalRef(surface);
    if (!layer->surface) { destroy(swapchain); env->DeleteLocalRef(surface); return nullptr; }
    layer->session = xr_session; layer->swapchain = swapchain; layer->destroy = destroy;
    layer->width = width; layer->height = height;
    return surface;
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_destroy(JNIEnv* env, jclass, jint id) {
    if (auto* layer = slot(id)) release(env, *layer, true);
}

// Borrow only on Godot's frame thread; stop the decoder before destroying its swapchain.
extern "C" JNIEXPORT jobject JNICALL
Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_surface(JNIEnv* env, jclass, jint id) {
    auto* layer = slot(id);
    return id >= 6 && id <= 8 && layer && layer->surface ? env->NewLocalRef(layer->surface) : nullptr;
}

// Android decoder producers can change buffer dimensions without replacing their swapchain.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_producerSize(JNIEnv*, jclass, jint id, jint width, jint height) {
    auto* layer = slot(id);
    if (id < 6 || id > 7 || !layer || !layer->swapchain || width < 16 || height < 16 || width > 1920 || height > 1920) return false;
    layer->width = width; layer->height = height;
    return true;
}

// xyz, quaternion xyzw, size xy, crop xywh in top-left producer pixels, image-layout mode; then, for a
// bent page, shape (1 cylinder, 2 sphere) and radius: xyz is then the centre of the cylinder or sphere,
// the page's middle along its -Z, and size xy the page's width and height along the surface.
// Optional field 16: the page producer writes straight-alpha screen coverage, for passthrough.
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_update(JNIEnv* env, jclass, jint id, jlong space, jfloatArray values) {
    auto* layer = slot(id);
    const auto count = values ? env->GetArrayLength(values) : 0;
    // Optional field 17 is the eye order of an already packed desktop.
    if (!layer || !layer->swapchain || !space || (count != 14 && count != 16 && count != 17 && !(count == 18 && id == 8))) return 0;
    std::array<float, 18> v{}; env->GetFloatArrayRegion(values, 0, count, v.data());
    if (env->ExceptionCheck()) return 0;
    for (auto f : v) if (!std::isfinite(f)) return 0;
    if (v[7] <= 0 || v[8] <= 0 || !quest::image_rect_valid(v.data() + 9, layer->width, layer->height)) return 0;
    const float norm = std::sqrt(v[3]*v[3] + v[4]*v[4] + v[5]*v[5] + v[6]*v[6]);
    if (norm < 0.001f) return 0;
    const int type = static_cast<int>(v[14]);
    const float radius = v[15];
    constexpr float kPi = 3.14159265358979f;
    if (type < 0 || type > 2 || (type != 0 && radius <= 0.001f)) return 0;
    if (type == 1 && v[7] / radius > kPi * 2) return 0;
    if (type == 2 && (v[7] / radius > kPi * 2 || v[8] / radius > kPi)) return 0;
    auto& shape = layer->whole;
    shape = {}; shape.type = type;
    shape.swapEyes = v[17] == 1.0f;
    shape.quad.type = XR_TYPE_COMPOSITION_LAYER_QUAD;
    shape.quad.size = {v[7], v[8]};
    shape.cylinder.type = XR_TYPE_COMPOSITION_LAYER_CYLINDER_KHR;
    shape.cylinder.radius = radius; shape.cylinder.centralAngle = type == 1 ? v[7] / radius : 0; shape.cylinder.aspectRatio = v[7] / v[8];
    shape.equirect.type = XR_TYPE_COMPOSITION_LAYER_EQUIRECT2_KHR;
    shape.equirect.radius = radius;
    if (type == 2) {
        shape.equirect.centralHorizontalAngle = v[7] / radius;
        shape.equirect.upperVerticalAngle = v[8] / radius / 2; shape.equirect.lowerVerticalAngle = -v[8] / radius / 2;
    }
    each(shape, [&](auto& target) {
        target.space = reinterpret_cast<XrSpace>(static_cast<uintptr_t>(space));
        target.eyeVisibility = XR_EYE_VISIBILITY_BOTH;
        target.pose = {{v[3]/norm, v[4]/norm, v[5]/norm, v[6]/norm}, {v[0], v[1], v[2]}};
        target.subImage.swapchain = layer->swapchain;
        target.subImage.imageRect = quest::browser_image_rect(v.data() + 9);
        target.next = quest::image_layout_next(layer->layout, v[13], nullptr);
        if (v[16] == 1.0f) {
            // Keep the original RGB through the browser's sharpening and grading passes.
            target.layerFlags |= XR_COMPOSITION_LAYER_BLEND_TEXTURE_SOURCE_ALPHA_BIT |
                                 XR_COMPOSITION_LAYER_UNPREMULTIPLIED_ALPHA_BIT;
        }
    });
    return static_cast<jlong>(reinterpret_cast<uintptr_t>(shape.address()));
}

// Processed browser producer packs both eyes into a single Android Surface.
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_updateEye(JNIEnv* env, jclass cls, jint id, jlong space, jfloatArray values, jint eye) {
    if (eye != 1 && eye != 2) return 0;
    auto address = Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_update(env, cls, id, space, values);
    if (!address) return 0;
    auto* layer = slot(id);
    auto& shape = layer->eyes[static_cast<size_t>(eye - 1)];
    shape = layer->whole;
    bool even = true;
    each(shape, [&](auto& target) {
        auto& rect = target.subImage.imageRect;
        even = rect.extent.width % 2 == 0;
        target.eyeVisibility = eye == 1 ? XR_EYE_VISIBILITY_LEFT : XR_EYE_VISIBILITY_RIGHT;
        rect.extent.width /= 2;
        rect.offset.x += (shape.swapEyes ? 2 - eye : eye - 1) * rect.extent.width;
    });
    return even ? static_cast<jlong>(reinterpret_cast<uintptr_t>(shape.address())) : 0;
}
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_updateEyeAlpha(JNIEnv* env, jclass cls, jint id, jlong space, jfloatArray values, jint eye, jboolean alpha) {
    auto address = Java_org_vrpassthroughplayer_plugin_WebBrowserLayerNative_updateEye(env,cls,id,space,values,eye);
    if (address && alpha) {
        // Browser effects write premultiplied RGBA, including feathered human silhouettes.
        each(slot(id)->eyes[static_cast<size_t>(eye - 1)], [](auto& target) { target.layerFlags |= XR_COMPOSITION_LAYER_BLEND_TEXTURE_SOURCE_ALPHA_BIT; });
    }
    return address;
}
