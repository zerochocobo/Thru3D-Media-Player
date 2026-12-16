#include "scan_refine.h"

#include <jni.h>
#include <memory>

// The capture session joins its one worker before allowing another scan.
static std::atomic<int> progress{0};

extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_QuestPlayerPlugin_scanControl(JNIEnv*, jobject, jint action) {
    if (action>0) progress.store(0);
    if (action<0) progress.store(-1);
    return progress.load();
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_QuestPlayerPlugin_scanRefine(
        JNIEnv* env, jobject, jbyteArray core, jbyteArray views) {
    constexpr jsize stride = 16 * sizeof(float);
    static_assert(stride == 64);
    if (!core || !views) return nullptr;
    const jsize bytes = env->GetArrayLength(core);
    const jsize size = env->GetArrayLength(views);
    if (bytes < stride || bytes > jsize(scan_refine::max_points)*stride || bytes % stride != 0 ||
            size <= 0 || size > jsize(scan_refine::max_packet)) return nullptr;

    try {
        // Region copies leave the Java heap unpinned throughout the fit.
        // The caller keeps its original splats if any step fails.
        std::unique_ptr<float[]> points(new float[bytes / sizeof(float)]);
        env->GetByteArrayRegion(core, 0, bytes, reinterpret_cast<jbyte*>(points.get()));
        if (env->ExceptionCheck()) return nullptr;
        std::vector<float> children;
        {
            std::unique_ptr<uint8_t[]> packet(new uint8_t[size]);
            env->GetByteArrayRegion(views, 0, size, reinterpret_cast<jbyte*>(packet.get()));
            if (env->ExceptionCheck()) return nullptr;
            if (!scan_refine::fit(points.get(), bytes / stride, packet.get(), size, &progress, &children)) return nullptr;
        }
        const jsize extra=jsize(children.size()*sizeof(float));
        const auto result = env->NewByteArray(bytes+extra);
        if (!result) return nullptr;
        env->SetByteArrayRegion(result, 0, bytes, reinterpret_cast<const jbyte*>(points.get()));
        if (extra && !env->ExceptionCheck())
            env->SetByteArrayRegion(result, bytes, extra, reinterpret_cast<const jbyte*>(children.data()));
        return env->ExceptionCheck() ? nullptr : result;
    } catch (...) {
        // No C++ exception, including allocation failure, may cross the JNI boundary.
        return nullptr;
    }
}
