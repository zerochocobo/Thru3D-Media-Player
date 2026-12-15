#pragma once
// Android-only still photo export is unavailable in the desktop render bridge fixture.
#include <jni.h>
#include <cstdint>
struct AndroidBitmapInfo { uint32_t width, height, stride; int32_t format; uint32_t flags; };
enum { ANDROID_BITMAP_RESULT_SUCCESS = 0, ANDROID_BITMAP_FORMAT_RGBA_8888 = 1 };
inline int AndroidBitmap_getInfo(JNIEnv*, jobject, AndroidBitmapInfo*) { return -1; }
inline int AndroidBitmap_lockPixels(JNIEnv*, jobject, void**) { return -1; }
inline int AndroidBitmap_unlockPixels(JNIEnv*, jobject) { return -1; }
