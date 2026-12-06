// PICO's system keyboard takes XR input focus from immersive apps, and the shell ignores clicks
// outside it, so OpenXR gives us neither controller poses nor buttons while it is shown. The
// PICO runtime in our own process reads controllers through libtrackingclient.pxr.so (a public
// system library); its C entry points keep answering without session focus. We copy the raw
// controller pose and key blocks; Godot learns their layout against its own OpenXR input.
// Layout found on PICO 4 OS 5.13.7.
#include <android/log.h>
#include <dlfcn.h>
#include <jni.h>
#include <time.h>

#include <cstdint>
#include <cstring>
#include <mutex>

namespace {

using CreateClient = void *(*)();
using GetControllerTrackingData = int (*)(void *, long, void *, void *);
using GetKeyData = int (*)(void *, void *);

constexpr int kPoseBytes = 0x70;      // six_dof, zeroed whole by the client before filling
constexpr int kKeyBytes = 80;         // controller_data_t entry per hand in the shared block
constexpr int kKeyBuffer = 256;       // room for whatever the client copies past that
constexpr int kOutBytes = 4 + 2 * kPoseBytes + 2 * (4 + kKeyBytes);

struct Api {
    bool tried = false;
    void *client = nullptr;
    GetControllerTrackingData track = nullptr;
    GetKeyData keys = nullptr;
};

std::mutex lock;
Api api;

bool ready() {
    if (api.tried) return api.client != nullptr;
    api.tried = true;
    void *library = dlopen("libtrackingclient.pxr.so", RTLD_NOW);
    if (!library) {
        __android_log_print(ANDROID_LOG_WARN, "PicoInput", "dlopen failed: %s", dlerror());
        return false;
    }
    auto create = reinterpret_cast<CreateClient>(dlsym(library, "CreateClient"));
    api.track = reinterpret_cast<GetControllerTrackingData>(dlsym(library, "GetControllerTrackingData"));
    api.keys = reinterpret_cast<GetKeyData>(dlsym(library, "GetKeyData"));
    if (!create || !api.track || !api.keys) {
        __android_log_print(ANDROID_LOG_WARN, "PicoInput", "symbols missing");
        return false;
    }
    api.client = create();
    __android_log_print(ANDROID_LOG_INFO, "PicoInput", "client=%d", api.client != nullptr);
    return api.client != nullptr;
}

void put_int(uint8_t *out, int offset, int32_t value) { std::memcpy(out + offset, &value, sizeof value); }

}  // namespace

extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_PicoInputNative_sample(JNIEnv *env, jclass, jbyteArray target) {
    if (!target || env->GetArrayLength(target) < kOutBytes) return -10;
    std::lock_guard<std::mutex> guard(lock);
    if (!ready()) return -1;
    alignas(8) uint8_t out[kOutBytes] = {};
    alignas(8) uint8_t left[kPoseBytes] = {};
    alignas(8) uint8_t right[kPoseBytes] = {};
    timespec now{};
    clock_gettime(CLOCK_MONOTONIC, &now);
    put_int(out, 0, api.track(api.client, now.tv_sec * 1000000000L + now.tv_nsec, left, right));
    std::memcpy(out + 4, left, kPoseBytes);
    std::memcpy(out + 4 + kPoseBytes, right, kPoseBytes);
    for (int hand = 0; hand < 2; hand++) {
        alignas(8) uint8_t keys[kKeyBuffer] = {};
        const int32_t id = hand + 1;  // 1 left, 2 right, as the client expects in the first field
        std::memcpy(keys, &id, sizeof id);
        const int base = 4 + 2 * kPoseBytes + hand * (4 + kKeyBytes);
        put_int(out, base, api.keys(api.client, keys));
        std::memcpy(out + base + 4, keys, kKeyBytes);
    }
    env->SetByteArrayRegion(target, 0, kOutBytes, reinterpret_cast<const jbyte *>(out));
    return kOutBytes;
}
