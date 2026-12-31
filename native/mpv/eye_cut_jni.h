#pragma once
#include "eye_cut.h"
#include <jni.h>
namespace quest::capture {
// Mirrors CaptureView.cut: which picture, one above the other, squeezed.
inline EyeCut eye_cut(JNIEnv* env, jintArray value) {
    if (!value) return {};
    if (env->GetArrayLength(value) != 3) throw std::runtime_error(cannot_cut);
    jint v[3]; env->GetIntArrayRegion(value, 0, 3, v);
    return {v[0], bool(v[1]), bool(v[2])};
}
}
