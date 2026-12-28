#include "image_core.h"
#include "insv_jpeg.h"
#include "animation_input.h"
#include "photo_rows.h"
#include <android/bitmap.h>
#include <lcms2.h>
#include <jni.h>
#include <GLES3/gl3.h>
#include <EGL/egl.h>
#include <atomic>
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <unordered_map>
namespace {
using namespace thru::image;
struct Record {std::mutex lock;std::unique_ptr<Decoder> decoder;};
std::mutex registry_lock;
std::atomic<int64_t> sequence{1};
std::unordered_map<int64_t,std::shared_ptr<Record>> decoders;
std::unordered_map<int64_t,std::shared_ptr<Frame>> frames;
std::string text(JNIEnv* env,jstring path){if(!path)throw std::runtime_error("path");const char* chars=env->GetStringUTFChars(path,nullptr);if(!chars)throw std::runtime_error("path");std::string out(chars);env->ReleaseStringUTFChars(path,chars);return out;}
template<class T>std::shared_ptr<T> get(const std::unordered_map<int64_t,std::shared_ptr<T>>& values,int64_t id){std::lock_guard<std::mutex> lock(registry_lock);auto item=values.find(id);return item==values.end()?nullptr:item->second;}
jlongArray longs(JNIEnv* env,std::initializer_list<jlong> values){auto out=env->NewLongArray(jsize(values.size()));if(out)env->SetLongArrayRegion(out,0,jsize(values.size()),values.begin());return out;}
void failure(JNIEnv* env,const char* message){if(env->ExceptionCheck())return;auto cls=env->FindClass("java/lang/IllegalStateException");if(cls){env->ThrowNew(cls,message);env->DeleteLocalRef(cls);}}
}
extern "C" JNIEXPORT jlong JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_openBudgeted(JNIEnv* env,jobject,jstring path,jint edge,jboolean preview,jlong available,jlong output){
    try{auto item=std::make_shared<Record>();item->decoder=thru::image::open(text(env,path),edge,preview,{},uint64_t(std::max<jlong>(0,available)),uint64_t(std::max<jlong>(0,output)));auto id=sequence.fetch_add(1);std::lock_guard<std::mutex> lock(registry_lock);decoders[id]=item;return id;}
    catch(const std::bad_alloc&){failure(env,"PHOTO_OUT_OF_MEMORY");return 0;}
    catch(const std::exception& e){failure(env,e.what());return 0;}
    catch(...){failure(env,"PHOTO_DECODE_FAILED");return 0;}
}
extern "C" JNIEXPORT jbyteArray JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_insvPanorama(JNIEnv* env,jobject,jstring path,jstring target,jint edge,jlong available,jobject checkpoint){
    struct Close{void operator()(FILE* file)const{std::fclose(file);}};
    try{
        std::vector<uint8_t> data;
        {std::unique_ptr<FILE,Close> in(std::fopen(text(env,path).c_str(),"rb"));if(!in||fseeko(in.get(),0,SEEK_END))return nullptr;
            const auto size=ftello(in.get());if(size<1024||size>256LL*1024*1024||uint64_t(size)*2>uint64_t(std::max<jlong>(0,available)))return nullptr;
            data.resize(size_t(size));std::rewind(in.get());if(std::fread(data.data(),1,data.size(),in.get())!=data.size())return nullptr;}
        auto cls=env->GetObjectClass(checkpoint);const auto run=env->GetMethodID(cls,"run","()V");env->DeleteLocalRef(cls);if(!run)return nullptr;
        const auto made=insv_panorama(data.data(),data.size(),edge,uint64_t(available)-data.size(),[&]{env->CallVoidMethod(checkpoint,run);if(env->ExceptionCheck())throw std::runtime_error("cancelled");});
        if(made.empty())return nullptr;
        if(target){std::unique_ptr<FILE,Close> to(std::fopen(text(env,target).c_str(),"wb"));if(!to||std::fwrite(made.data(),1,made.size(),to.get())!=made.size()||std::fflush(to.get()))throw std::runtime_error("PHOTO_UNAVAILABLE");return env->NewByteArray(0);}
        auto result=env->NewByteArray(jsize(made.size()));if(result)env->SetByteArrayRegion(result,0,jsize(made.size()),reinterpret_cast<const jbyte*>(made.data()));return result;
    }catch(const std::bad_alloc&){failure(env,"PHOTO_OUT_OF_MEMORY");return nullptr;}
    catch(const std::exception& e){failure(env,e.what());return nullptr;}
    catch(...){failure(env,"PHOTO_DECODE_FAILED");return nullptr;}
}
extern "C" JNIEXPORT jint JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_kind(JNIEnv* env,jobject,jstring path,jboolean raw){try{return int(thru::image::sniff(text(env,path),raw));}catch(...){return 0;}}
extern "C" JNIEXPORT jlongArray JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_info(JNIEnv* env,jobject,jlong id){auto item=get(decoders,id);if(!item)return nullptr;std::lock_guard<std::mutex> lock(item->lock);const auto& i=item->decoder->info;return longs(env,{int(i.kind),i.width,i.height,i.frames,i.plays,i.orientation,i.alpha?1:0,i.preview?1:0});}
extern "C" JNIEXPORT jlongArray JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_nextBudgeted(JNIEnv* env,jobject,jlong id,jobject checkpoint,jlong available,jlong output){
    auto item=get(decoders,id);if(!item)return nullptr;
    try{jmethodID run=nullptr;if(checkpoint){auto cls=env->GetObjectClass(checkpoint);run=env->GetMethodID(cls,"run","()V");env->DeleteLocalRef(cls);}if(env->ExceptionCheck())return nullptr;
        auto frame=std::make_shared<Frame>();std::lock_guard<std::mutex> work(item->lock);
        item->decoder->memory_budget=uint64_t(std::max<jlong>(0,available));item->decoder->output_budget=uint64_t(std::max<jlong>(0,output));
        if(!item->decoder->next(*frame,[&]{if(checkpoint&&run)env->CallVoidMethod(checkpoint,run);if(env->ExceptionCheck())throw std::runtime_error("cancelled");}))return longs(env,{0,0,0,0});
        const auto token=sequence.fetch_add(1);{std::lock_guard<std::mutex> lock(registry_lock);frames[token]=frame;}
        return longs(env,{token,frame->width,frame->height,frame->duration_us});
    }catch(const std::bad_alloc&){failure(env,"PHOTO_OUT_OF_MEMORY");return nullptr;}
    catch(const std::exception& e){failure(env,e.what());return nullptr;}
    catch(...){failure(env,"PHOTO_DECODE_FAILED");return nullptr;}
}
extern "C" JNIEXPORT void JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_reset(JNIEnv*,jobject,jlong id){auto item=get(decoders,id);if(item){std::lock_guard<std::mutex> lock(item->lock);try{item->decoder->reset();}catch(...){}}}
extern "C" JNIEXPORT jbyteArray JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_pixels(JNIEnv* env,jobject,jlong token){auto frame=get(frames,token);if(!frame)return nullptr;auto out=env->NewByteArray(jsize(frame->rgba.size()));if(out)env->SetByteArrayRegion(out,0,jsize(frame->rgba.size()),reinterpret_cast<const jbyte*>(frame->rgba.data()));return out;}
extern "C" JNIEXPORT jintArray JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_depthInput(JNIEnv* env,jobject,jlong token,jobject input,jint width,jint height){
    auto frame=get(frames,token);if(!frame||!input)return nullptr;
    auto data=static_cast<float*>(env->GetDirectBufferAddress(input));
    const auto capacity=env->GetDirectBufferCapacity(input);
    if(!data||width<1||height<1||width>1024||height>1024||capacity!=int64_t(width)*height*12)return nullptr;
    try {
        const auto rect=animation_input(frame->rgba.data(),frame->rgba.size(),frame->width,frame->height,data,size_t(capacity)/4,width,height);
        auto out=env->NewIntArray(4);if(out)env->SetIntArrayRegion(out,0,4,rect.data());return out;
    }catch(...){return nullptr;}
}
extern "C" JNIEXPORT jboolean JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_upload(JNIEnv*,jobject,jlong token,jint texture,jboolean mipmaps){
    auto frame=get(frames,token);if(!frame||texture<=0||eglGetCurrentContext()==EGL_NO_CONTEXT)return false;
    GLint binding=0,pbo=0,alignment=0,row=0,skipx=0,skipy=0;
    glGetIntegerv(GL_TEXTURE_BINDING_2D,&binding);glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING,&pbo);glGetIntegerv(GL_UNPACK_ALIGNMENT,&alignment);
    glGetIntegerv(GL_UNPACK_ROW_LENGTH,&row);glGetIntegerv(GL_UNPACK_SKIP_PIXELS,&skipx);glGetIntegerv(GL_UNPACK_SKIP_ROWS,&skipy);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER,0);glPixelStorei(GL_UNPACK_ALIGNMENT,1);glPixelStorei(GL_UNPACK_ROW_LENGTH,0);glPixelStorei(GL_UNPACK_SKIP_PIXELS,0);glPixelStorei(GL_UNPACK_SKIP_ROWS,0);
    glBindTexture(GL_TEXTURE_2D,GLuint(texture));glTexSubImage2D(GL_TEXTURE_2D,0,0,0,frame->width,frame->height,GL_RGBA,GL_UNSIGNED_BYTE,frame->rgba.data());
    if(mipmaps)glGenerateMipmap(GL_TEXTURE_2D);
    const bool ok=glGetError()==GL_NO_ERROR;
    glBindTexture(GL_TEXTURE_2D,GLuint(binding));glBindBuffer(GL_PIXEL_UNPACK_BUFFER,GLuint(pbo));glPixelStorei(GL_UNPACK_ALIGNMENT,alignment);
    glPixelStorei(GL_UNPACK_ROW_LENGTH,row);glPixelStorei(GL_UNPACK_SKIP_PIXELS,skipx);glPixelStorei(GL_UNPACK_SKIP_ROWS,skipy);return ok;
}
extern "C" JNIEXPORT void JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_releaseFrame(JNIEnv*,jobject,jlong token){std::lock_guard<std::mutex> lock(registry_lock);frames.erase(token);}
extern "C" JNIEXPORT void JNICALL Java_org_vrpassthroughplayer_plugin_ExtendedImageNative_close(JNIEnv*,jobject,jlong id){std::shared_ptr<Record> item;{std::lock_guard<std::mutex> lock(registry_lock);auto found=decoders.find(id);if(found!=decoders.end()){item=std::move(found->second);decoders.erase(found);}}}

// PhotoRows.kt. Each object belongs to the one thread that opened it, so its address is its handle.
namespace {
// A band of rows in an RGBA_8888 Bitmap; none when it is another kind or smaller than asked for.
struct Band {
    JNIEnv* env; jobject bitmap; AndroidBitmapInfo info = {}; uint8_t* pixels = nullptr;
    Band(JNIEnv* env, jobject bitmap, int width, int rows) : env(env), bitmap(bitmap) {
        void* data = nullptr;
        if (!bitmap || rows < 0 || AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS || info.format != ANDROID_BITMAP_FORMAT_RGBA_8888
            || int64_t(info.width) < width || int64_t(info.height) < rows) return;
        if (AndroidBitmap_lockPixels(env, bitmap, &data) == ANDROID_BITMAP_RESULT_SUCCESS) pixels = static_cast<uint8_t*>(data);
    }
    ~Band() { if (pixels) AndroidBitmap_unlockPixels(env, bitmap); }
};
// Most profiles in photos are sRGB itself under some name. Anything else is Android's to convert.
bool profile_is_srgb(const std::vector<uint8_t>& icc) {
    bool same = false;
    cmsHPROFILE from = cmsOpenProfileFromMem(icc.data(), cmsUInt32Number(icc.size())), to = cmsCreate_sRGBProfile();
    if (from && to && cmsGetColorSpace(from) == cmsSigRgbData) {
        std::vector<uint8_t> colors, shown;
        for (int r = 0; r <= 255; r += 51) for (int g = 0; g <= 255; g += 51) for (int b = 0; b <= 255; b += 51) for (int v : {r, g, b}) colors.push_back(uint8_t(v));
        shown.resize(colors.size());
        if (cmsHTRANSFORM transform = cmsCreateTransform(from, TYPE_RGB_8, to, TYPE_RGB_8, INTENT_RELATIVE_COLORIMETRIC, 0)) {
            cmsDoTransform(transform, colors.data(), shown.data(), cmsUInt32Number(colors.size() / 3));
            cmsDeleteTransform(transform);
            same = true;
            for (size_t i = 0; i < colors.size(); i++) same = same && std::abs(int(colors[i]) - int(shown[i])) <= 2;
        }
    }
    if (from) cmsCloseProfile(from);
    if (to) cmsCloseProfile(to);
    return same;
}
}
#define ROWS(name) Java_org_vrpassthroughplayer_plugin_PhotoRowsNative_##name
extern "C" JNIEXPORT jlong JNICALL ROWS(open)(JNIEnv* env, jobject, jstring path) {
    try {
        auto rows = PngRows::open(text(env, path));
        return rows && (rows->profile().empty() || profile_is_srgb(rows->profile())) ? reinterpret_cast<jlong>(rows.release()) : 0;
    } catch (...) { return 0; }
}
extern "C" JNIEXPORT jintArray JNICALL ROWS(info)(JNIEnv* env, jobject, jlong id) {
    const auto* rows = reinterpret_cast<const PngRows*>(id);
    const jint values[3] = {rows->width(), rows->height(), rows->alpha() ? 1 : 0};
    auto out = env->NewIntArray(3); if (out) env->SetIntArrayRegion(out, 0, 3, values); return out;
}
extern "C" JNIEXPORT jboolean JNICALL ROWS(read)(JNIEnv* env, jobject, jlong id, jobject bitmap, jint count) {
    auto* rows = reinterpret_cast<PngRows*>(id);
    const Band band(env, bitmap, rows->width(), count);
    try { return band.pixels && rows->read(band.pixels, band.info.stride, count); } catch (...) { return JNI_FALSE; }
}
extern "C" JNIEXPORT void JNICALL ROWS(close)(JNIEnv*, jobject, jlong id) { delete reinterpret_cast<PngRows*>(id); }
extern "C" JNIEXPORT jlong JNICALL ROWS(shrinkOpen)(JNIEnv*, jobject, jint source_width, jint source_height, jint width, jint height, jboolean alpha) {
    try { return reinterpret_cast<jlong>(new Shrinker(source_width, source_height, width, height, alpha)); } catch (...) { return 0; }
}
extern "C" JNIEXPORT jint JNICALL ROWS(shrink)(JNIEnv* env, jobject, jlong id, jobject bitmap, jint width, jint count, jbyteArray out) {
    const Band band(env, bitmap, width, count);
    if (!band.pixels || !out) return -1;
    const jsize size = env->GetArrayLength(out);
    auto* data = static_cast<uint8_t*>(env->GetPrimitiveArrayCritical(out, nullptr));
    if (!data) return -1;
    const int made = reinterpret_cast<Shrinker*>(id)->feed(band.pixels, band.info.stride, count, data, size_t(size));
    env->ReleasePrimitiveArrayCritical(out, data, 0);
    return made;
}
extern "C" JNIEXPORT void JNICALL ROWS(shrinkClose)(JNIEnv*, jobject, jlong id) { delete reinterpret_cast<Shrinker*>(id); }
extern "C" JNIEXPORT jlong JNICALL ROWS(lensOpen)(JNIEnv*, jobject, jint source_width, jint source_height, jint across, jint down, jint fov, jint width, jint height) {
    if (source_width < across || source_height < down || across < 1 || down < 1 || width < 1 || height < 1) return 0;
    try { return reinterpret_cast<jlong>(new FisheyeMap(source_width, source_height, across, down, float(fov), width, height)); } catch (...) { return 0; }
}
extern "C" JNIEXPORT jint JNICALL ROWS(lensWindow)(JNIEnv*, jobject, jlong id, jint step, jint chunk) { return reinterpret_cast<const FisheyeMap*>(id)->window(step, chunk); }
extern "C" JNIEXPORT jboolean JNICALL ROWS(lensHold)(JNIEnv*, jobject, jlong id, jint rows) {
    try { reinterpret_cast<FisheyeMap*>(id)->hold(rows); return JNI_TRUE; } catch (...) { return JNI_FALSE; }
}
extern "C" JNIEXPORT jint JNICALL ROWS(lensNeed)(JNIEnv*, jobject, jlong id, jint row) { return reinterpret_cast<const FisheyeMap*>(id)->need(row); }
extern "C" JNIEXPORT jboolean JNICALL ROWS(lensFeed)(JNIEnv* env, jobject, jlong id, jobject bitmap, jint count) {
    const Band band(env, bitmap, 1, count);
    return band.pixels && reinterpret_cast<FisheyeMap*>(id)->feed(band.pixels, band.info.stride, count);
}
extern "C" JNIEXPORT jboolean JNICALL ROWS(lensMake)(JNIEnv* env, jobject, jlong id, jint row, jint count, jobject bitmap, jint y, jint threads) {
    if (y < 0) return JNI_FALSE;
    const Band band(env, bitmap, 1, y + count);
    try { return band.pixels && reinterpret_cast<FisheyeMap*>(id)->make(row, count, band.pixels + size_t(y) * band.info.stride, band.info.stride, threads); }
    catch (...) { return JNI_FALSE; }
}
extern "C" JNIEXPORT void JNICALL ROWS(lensClose)(JNIEnv*, jobject, jlong id) { delete reinterpret_cast<FisheyeMap*>(id); }
