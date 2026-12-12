// Motion between the pictures of two finished masks, for the frames shown between them (AI portrait
// passthrough, debug.vrpp.alpha.vector 1). A frame between two masks shows them blended; where the person
// moved more than a few model pixels the blend is two outlines side by side. Here the motion is searched once
// per mask (depth_motion.h, the block matching of the depth fill) on the model's own input, and the mask draw
// moves each mask along its share of it before blending (native/xr-layer/video_layer.cpp, drawMask): no
// picture of the frame in between is needed, so frames made by the video interpolation are served too.
// Offline (benchmarks/mask_fill_sim.py, "player"): the same as the blend on slow motion, 18-60 % less edge
// error at 15 masks a second once the picture moves about 4 model pixels between two masks.
// The model's input is in host memory with matting on CPU threads, in hardware buffers with matting on the GPU.
#include "depth_motion.h"
#include <jni.h>
#include <android/hardware_buffer.h>
#include <cstring>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <memory>
#include <vector>

namespace {
struct MaskMotion final {
    const int w, h;
    std::array<std::unique_ptr<quest::DepthMotion>, 2> motion;
    std::array<std::vector<uint8_t>, 2> last; // the earlier mask's picture, per eye
    std::vector<uint8_t> gray;
    std::vector<float> none, moved;
    bool held = false;
    int eyes = 0;
    MaskMotion(int width, int height) : w(width), h(height), gray(size_t(width) * height),
        none(size_t(width) * height, 0.f), moved(size_t(width) * height, 0.f) {
        for (auto& m : motion) m = std::make_unique<quest::DepthMotion>(width, height);
        for (auto& l : last) l.assign(size_t(width) * height, 0);
    }
};
// The model's host input is float32 CHW, 0..1 or 0..255 by the graph: told apart by its values.
void to_gray(const float* rgb, size_t plane, uint8_t* out) {
    float top = 0.f;
    for (size_t i = 0; i < plane; i += 97) top = std::max(top, rgb[plane + i]);
    const float scale = top > 1.5f ? 1.f : 255.f;
    for (size_t i = 0; i < plane; ++i) {
        const float v = (0.299f * rgb[i] + 0.587f * rgb[plane + i] + 0.114f * rgb[2 * plane + i]) * scale + 0.5f;
        out[i] = static_cast<uint8_t>(std::clamp(v, 0.f, 255.f));
    }
}
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_RvmNative_maskMotionCreate(JNIEnv*, jclass, jint width, jint height) {
    if (width < 64 || height < 64 || width % 4 || height % 4) return 0;
    return reinterpret_cast<jlong>(new MaskMotion(width, height));
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_RvmNative_maskMotionDestroy(JNIEnv*, jclass, jlong handle) {
    delete reinterpret_cast<MaskMotion*>(handle);
}

/** The pictures (float32 CHW model inputs; one eye: left twice) of a finished mask. With the pictures of the
 * mask before it kept (not [restart], same eye count), writes into [out] where every quarter-size pixel of
 * this picture was in the earlier one: 2 x (width / 4) by (height / 4) pixels (left | right), two bytes
 * each, x then y, in quarter model pixels around 128. Returns whether [out] was written. */
namespace {
/** [gray](eye, out) fills one eye's picture and says whether it could. */
template <typename Gray>
bool field(MaskMotion* m, int eyes, bool restart, uint8_t* target, Gray gray) {
    const int qw = m->w / 4, qh = m->h / 4;
    const bool written = m->held && !restart && m->eyes == eyes;
    for (int eye = 0; eye < eyes; ++eye) {
        if (!gray(eye, m->gray.data())) { m->held = false; return false; }
        if (written) {
            auto& motion = *m->motion[eye];
            motion.reference(m->last[eye].data());
            motion.move(m->gray.data(), m->none.data(), m->moved.data());
            const auto& px = motion.pixel_x(); const auto& py = motion.pixel_y();
            for (int y = 0; y < qh; ++y) for (int x = 0; x < qw; ++x) {
                float sx = 0.f, sy = 0.f;
                for (int j = 0; j < 4; ++j) for (int i = 0; i < 4; ++i) {
                    const size_t at = size_t(y * 4 + j) * m->w + (x * 4 + i);
                    sx += px[at]; sy += py[at];
                }
                // Sixteen pixels' vectors in quarter pixels: their sum over four.
                uint8_t* cell = target + (size_t(y) * qw * 2 + size_t(eye) * qw + x) * 2;
                cell[0] = static_cast<uint8_t>(std::clamp(std::lround(sx * 0.25f) + 128L, 1L, 255L));
                cell[1] = static_cast<uint8_t>(std::clamp(std::lround(sy * 0.25f) + 128L, 1L, 255L));
            }
        }
        m->last[eye].swap(m->gray);
    }
    if (written && eyes == 1)
        for (int y = 0; y < qh; ++y) std::copy_n(target + size_t(y) * qw * 4, size_t(qw) * 2, target + size_t(y) * qw * 4 + size_t(qw) * 2);
    m->held = true; m->eyes = eyes;
    return written;
}
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_RvmNative_maskMotionField(JNIEnv* env, jclass, jlong handle, jobject left, jobject right,
                                                              jint eyes, jboolean restart, jobject out) {
    auto* m = reinterpret_cast<MaskMotion*>(handle);
    if (!m || (eyes != 1 && eyes != 2) || !left || !right || !out) return JNI_FALSE;
    const size_t plane = size_t(m->w) * m->h;
    const float* inputs[2] = {static_cast<const float*>(env->GetDirectBufferAddress(left)), static_cast<const float*>(env->GetDirectBufferAddress(right))};
    auto* target = static_cast<uint8_t*>(env->GetDirectBufferAddress(out));
    if (!inputs[0] || !inputs[1] || !target || env->GetDirectBufferCapacity(left) < jlong(plane * 12) ||
        env->GetDirectBufferCapacity(right) < jlong(plane * 12) || env->GetDirectBufferCapacity(out) < jlong(plane / 4)) return JNI_FALSE;
    return field(m, eyes, restart == JNI_TRUE, target, [&](int eye, uint8_t* gray) { to_gray(inputs[eye], plane, gray); return true; })
        ? JNI_TRUE : JNI_FALSE;
}

/** The same from the pictures matting on the GPU read: RGBA8 hardware buffers of the model's size, or one of
 * twice its height with the left eye's rows on top (the batch of two). Locked for reading once a mask. */
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_RvmNative_maskMotionFieldBuffers(JNIEnv* env, jclass, jlong handle, jlong left, jlong right,
                                                                     jint eyes, jboolean restart, jobject out) {
    auto* m = reinterpret_cast<MaskMotion*>(handle);
    AHardwareBuffer* buffers[2] = {reinterpret_cast<AHardwareBuffer*>(static_cast<uintptr_t>(left)),
                                   reinterpret_cast<AHardwareBuffer*>(static_cast<uintptr_t>(right))};
    if (!m || (eyes != 1 && eyes != 2) || !buffers[0] || !buffers[1] || !out) return JNI_FALSE;
    auto* target = static_cast<uint8_t*>(env->GetDirectBufferAddress(out));
    if (!target || env->GetDirectBufferCapacity(out) < jlong(size_t(m->w) * m->h / 4)) return JNI_FALSE;
    std::vector<uint32_t> row(size_t(m->w));
    return field(m, eyes, restart == JNI_TRUE, target, [&](int eye, uint8_t* gray) {
        AHardwareBuffer_Desc desc{};
        AHardwareBuffer_describe(buffers[eye], &desc);
        const bool stacked = eyes == 2 && buffers[0] == buffers[1] && int(desc.height) == m->h * 2;
        if (desc.format != AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM || int(desc.width) != m->w || (!stacked && int(desc.height) != m->h)) return false;
        void* address = nullptr;
        if (AHardwareBuffer_lock(buffers[eye], AHARDWAREBUFFER_USAGE_CPU_READ_RARELY, -1, nullptr, &address) != 0 || !address) return false;
        // Uncached for the CPU: whole rows with wide loads first.
        const auto* rgba = static_cast<const uint8_t*>(address) + (stacked && eye == 1 ? size_t(m->h) * desc.stride * 4 : 0);
        for (int y = 0; y < m->h; ++y) {
            std::memcpy(row.data(), rgba + size_t(y) * desc.stride * 4, size_t(m->w) * 4);
            uint8_t* line = gray + size_t(y) * m->w;
            for (int x = 0; x < m->w; ++x) { // little-endian R, G, B
                const uint32_t p = row[x];
                line[x] = static_cast<uint8_t>(((p & 0xff) * 77 + ((p >> 8) & 0xff) * 150 + ((p >> 16) & 0xff) * 29 + 128) >> 8);
            }
        }
        AHardwareBuffer_unlock(buffers[eye], nullptr);
        return true;
    }) ? JNI_TRUE : JNI_FALSE;
}
