#include "pip_screenshot_core.h"
#include "pip_screenshot_jpeg.h"
#include <android/bitmap.h>
#include <jni.h>
#include <memory>
#include <string>

namespace {
class Bitmap {
    JNIEnv* env; jobject bitmap;void* pixels=nullptr;
public:
    quest::pipshot::Image image;
    Bitmap(JNIEnv* e,jobject b):env(e),bitmap(b) {
        AndroidBitmapInfo info{};
        if(!b||AndroidBitmap_getInfo(env,b,&info)!=ANDROID_BITMAP_RESULT_SUCCESS||info.format!=ANDROID_BITMAP_FORMAT_RGBA_8888||
           !info.width||!info.height||int64_t(info.width)*info.height>40*1024*1024||
           AndroidBitmap_lockPixels(env,b,&pixels)!=ANDROID_BITMAP_RESULT_SUCCESS||!pixels)
            throw std::runtime_error("Bitmap unavailable");
        image={static_cast<const uint8_t*>(pixels),int(info.width),int(info.height),int(info.stride),
            (info.flags&ANDROID_BITMAP_FLAGS_ALPHA_MASK)==ANDROID_BITMAP_FLAGS_ALPHA_PREMUL};
    }
    uint8_t* writable() const { return static_cast<uint8_t*>(pixels); }
    ~Bitmap(){if(pixels)AndroidBitmap_unlockPixels(env,bitmap);env->DeleteLocalRef(bitmap);}
};
quest::pipshot::Mode layout(JNIEnv* env,jintArray flags) {
    if(!flags||env->GetArrayLength(flags)!=6)throw std::runtime_error("Invalid layout");
    jint m[6];env->GetIntArrayRegion(flags,0,6,m);
    return {m[0],bool(m[1]),bool(m[2]),bool(m[3]),bool(m[4]),double(m[5])};
}
quest::pipshot::Region part(JNIEnv* env,jintArray region) {
    if(!region||env->GetArrayLength(region)!=4)throw std::runtime_error("Invalid region");
    jint r[4];env->GetIntArrayRegion(region,0,4,r);return {r[0],r[1],r[2],r[3]};
}
std::vector<quest::pipshot::Window> windows_of(JNIEnv* env,jfloatArray recipe) {
    if(!recipe||!quest::pipshot::valid_recipe_length(env->GetArrayLength(recipe)))throw std::runtime_error("Invalid recipe");
    std::vector<float> values(env->GetArrayLength(recipe));env->GetFloatArrayRegion(recipe,0,jsize(values.size()),values.data());
    std::vector<quest::pipshot::Window> windows;
    for(size_t i=0;i<values.size();i+=quest::pipshot::stride)windows.emplace_back(values.data()+i);
    return windows;
}
struct Pictures {
    std::vector<std::unique_ptr<Bitmap>> locks;std::vector<quest::pipshot::Image> images;
    Pictures(JNIEnv* env,jobjectArray pictures) {
        if(!pictures||env->GetArrayLength(pictures)>3)throw std::runtime_error("Invalid pictures");
        for(jsize i=0;i<env->GetArrayLength(pictures);++i) {
            locks.emplace_back(std::make_unique<Bitmap>(env,env->GetObjectArrayElement(pictures,i)));
            images.push_back(locks.back()->image);
        }
    }
};
std::function<bool()> stopping(JNIEnv* env,jobject cancelled) {
    if(!cancelled)throw std::runtime_error("No cancellation");
    const jclass type=env->GetObjectClass(cancelled);const auto get=env->GetMethodID(type,"getAsBoolean","()Z");env->DeleteLocalRef(type);
    if(!get||env->ExceptionCheck())throw std::runtime_error("No cancellation");
    return [=]{return env->CallBooleanMethod(cancelled,get)||env->ExceptionCheck();};
}
}
extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_PipScreenshotNative_version(JNIEnv*,jclass){return 3;}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_PipScreenshotNative_compose(JNIEnv* env,jclass,jobject source,jobjectArray pictures,
    jstring output,jintArray flags,jfloatArray recipe,jobject cancelled) {
    try {
        if(!source||!output)return false;
        const auto mode=layout(env,flags);const auto windows=windows_of(env,recipe);
        const char* chars=env->GetStringUTFChars(output,nullptr);if(!chars)return false;
        const std::string path(chars);env->ReleaseStringUTFChars(output,chars);
        Bitmap main(env,env->NewLocalRef(source));
        const Pictures previews(env,pictures);
        quest::pipshot::Jpeg jpeg(path.c_str(),main.image.width,main.image.height);
        quest::pipshot::compose_rows(main.image,previews.images,mode,windows,[&](const uint8_t* row){jpeg.row(row);},stopping(env,cancelled));
        jpeg.finish();
        return true;
    } catch(...) {return false;}
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_PipScreenshotNative_region(JNIEnv* env,jclass,jobject source,jobjectArray pictures,
    jobject target,jintArray flags,jfloatArray recipe,jintArray region,jobject cancelled) {
    try {
        const auto mode=layout(env,flags);const auto windows=windows_of(env,recipe);const auto kept=part(env,region);
        Bitmap main(env,env->NewLocalRef(source)),out(env,env->NewLocalRef(target));const Pictures previews(env,pictures);
        if(out.image.width!=kept.width||out.image.height!=kept.height)return false;
        quest::pipshot::compose_region(main.image,previews.images,mode,windows,kept,out.writable(),size_t(out.image.pitch),stopping(env,cancelled));
        return true;
    } catch(...) {return false;}
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_PipScreenshotNative_look(JNIEnv* env,jclass,jobject source,jobject target,
    jintArray flags,jintArray region,jfloatArray view,jobject cancelled) {
    try {
        if(!view||env->GetArrayLength(view)!=quest::pipshot::Look::count)return false;
        float values[quest::pipshot::Look::count];env->GetFloatArrayRegion(view,0,quest::pipshot::Look::count,values);
        Bitmap main(env,env->NewLocalRef(source)),out(env,env->NewLocalRef(target));
        quest::pipshot::project(main.image,layout(env,flags),part(env,region),quest::pipshot::Look(values),
            out.image.width,out.image.height,out.writable(),size_t(out.image.pitch),stopping(env,cancelled));
        return true;
    } catch(...) {return false;}
}
