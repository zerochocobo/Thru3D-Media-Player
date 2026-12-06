// Call the production Surface JNI entry points; only OpenXR/JNI are test doubles.
#include <jni.h>
#include <EGL/egl.h>
#undef DrawState
#undef near
#undef far
#undef JNIEXPORT
#define JNIEXPORT
#include VIDEO_LAYER_SOURCE
#include <iostream>

bool thru3d_color_scale_bias_enabled() { return false; }
bool thru3d_qiyu_passthrough_enabled() { return false; }
namespace fixture {
int created = 0, destroyed = 0, refs = 0, premature = 0;
bool exception_pending = false;
XrSwapchain writing = XR_NULL_HANDLE;
jobject JNICALL global(JNIEnv*, jobject value) { ++refs; return value; }
jobject JNICALL local(JNIEnv*, jobject value) { return value; }
void JNICALL delete_global(JNIEnv*, jobject) { --refs; }
void JNICALL delete_local(JNIEnv*, jobject) {}
jboolean JNICALL exception(JNIEnv*) { return exception_pending; }
jclass JNICALL find_class(JNIEnv*, const char*) { return reinterpret_cast<jclass>(1); }
jint JNICALL throw_new(JNIEnv*, jclass, const char*) { exception_pending = true; return 0; }
XrResult XRAPI_CALL create_surface(XrSession, const XrSwapchainCreateInfo*, XrSwapchain* swapchain, jobject* surface) {
    *swapchain = reinterpret_cast<XrSwapchain>(static_cast<uintptr_t>(100 + ++created));
    *surface = reinterpret_cast<jobject>(static_cast<uintptr_t>(200 + created));
    return XR_SUCCESS;
}
XrResult XRAPI_CALL destroy_surface(XrSwapchain swapchain) {
    ++destroyed;
    if (swapchain == writing) ++premature;
    return XR_SUCCESS;
}
}
int main() {
    JNINativeInterface_ table{};
    table.NewGlobalRef = fixture::global; table.NewLocalRef = fixture::local;
    table.DeleteGlobalRef = fixture::delete_global; table.DeleteLocalRef = fixture::delete_local;
    table.ExceptionCheck = fixture::exception; table.FindClass = fixture::find_class; table.ThrowNew = fixture::throw_new;
    JNIEnv env{&table};
    state.session = reinterpret_cast<XrSession>(1);
    state.create_surface = fixture::create_surface; state.destroy_swapchain = fixture::destroy_surface;
    int checks = 0, failures = 0;
    auto check = [&](bool ok, const char* message) { ++checks; if (!ok) { ++failures; std::cerr << message << '\n'; } };
    auto create = [&]() { fixture::exception_pending = false; return Java_org_vrpassthroughplayer_plugin_VideoLayerNative_createSurface(&env, nullptr, 2048, 2048); };
    auto release = [&]() { Java_org_vrpassthroughplayer_plugin_VideoLayerNative_destroySurface(&env, nullptr); };
    for (int source = 0; source < 4; ++source) {
        // Web/Beta, DLNA, external and ordinary files share these same JNI calls.
        check(create() != nullptr, "Initial decoder Surface creates");
        const auto previous = state.swapchain;
        const int created_before = fixture::created, destroyed_before = fixture::destroyed;
        fixture::writing = previous;
        // Simulate requestClose followed by a fast local open while MediaCodec still drains.
        check(create() == nullptr && fixture::exception_pending, "Replacement is refused until the old decoder acknowledges close");
        check(state.swapchain == previous && fixture::created == created_before && fixture::destroyed == destroyed_before,
              "A pending replacement preserves the original Surface and swapchain");
        fixture::writing = XR_NULL_HANDLE; // Native MPV close acknowledgement.
        // Eye-buffer playback (or a photo) may already have submitted its own picture layout.
        state.count = 1;
        state.layers[0].quad.subImage.swapchain = reinterpret_cast<XrSwapchain>(1);
        release();
        check(state.count == 1, "Late decoder release preserves an independent picture layout");
        check(fixture::refs == 0, "Acknowledged close releases its Surface global reference");
        check(create() != nullptr, "The next source opens after acknowledgement");
        check(fixture::refs == 1, "Only one producer Surface is owned");
        state.layers[0].quad.subImage.swapchain = state.swapchain;
        release();
        check(state.count == 0, "A layout referencing the retired decoder Surface is withdrawn");
    }
    check(fixture::premature == 0, "No swapchain is destroyed while a decoder can still write");
    check(fixture::refs == 0 && fixture::created == fixture::destroyed, "Every created Surface is released once");
    std::cout << "Native video Surface lifetime: " << checks << " checks, " << failures << " failures\n";
    return failures ? 1 : 0;
}
