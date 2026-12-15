#pragma once
#include <jni.h>
#include <stdexcept>
#include <string>

namespace quest {
#ifdef __ANDROID__
// The Kotlin policy only produces an empty string or a validated HTTP proxy with no credentials.
inline std::string proxy_text(JNIEnv* env, jstring value) {
    if (!value) throw std::runtime_error("Playback proxy unavailable");
    const char* chars = env->GetStringUTFChars(value, nullptr);
    if (!chars) throw std::runtime_error("Playback proxy unavailable");
    std::string result(chars);
    env->ReleaseStringUTFChars(value, chars);
    if (!result.empty() && (result.rfind("http://", 0) != 0 ||
            result.find_first_of("@?#/ \t\n\r", 7) != std::string::npos))
        throw std::runtime_error("Invalid playback proxy");
    return result;
}

// Independent FFmpeg jobs can reopen a resolved source, or a different audio URL.
// Consult the same process snapshot as the main player at open, never during reads.
inline std::string playback_proxy(JNIEnv* env, jstring path) {
    if (!path) return {};
    auto policy = env->FindClass("org/vrpassthroughplayer/plugin/NativePlaybackProxy");
    auto lookup = policy ? env->GetStaticMethodID(policy, "forInput", "(Ljava/lang/String;)Ljava/lang/String;") : nullptr;
    if (!lookup) throw std::runtime_error("Playback proxy unavailable");
    auto value = static_cast<jstring>(env->CallStaticObjectMethod(policy, lookup, path));
    if (env->ExceptionCheck()) throw std::runtime_error("Playback proxy unavailable");
    return proxy_text(env, value);
}
#else
// Host-side codec fixtures have neither Android settings nor a Java runtime.
inline std::string playback_proxy(JNIEnv*, jstring) { return {}; }
#endif
}
