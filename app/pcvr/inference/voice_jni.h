// Stands in for jni_text.h and reader_network.h, so native/narration/voice_*.cpp and
// subtitle_reader.cpp compile for Windows as they are. Strings are plain UTF-8, a thrown
// Java exception is a word kept for the caller, and every input comes through voice_input().
#pragma once
#include <cmath>
#include <cstdint>
#include <limits>
#include <map>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
extern "C" {
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libswresample/swresample.h>
}
#define JNIEXPORT
#define JNICALL
#define JNI_TRUE 1
#define JNI_FALSE 0
using jclass = void *;
using jboolean = int;
using jint = int;
using jsize = int;
using jlong = long long;
using jdouble = double;
using jmethodID = int;
struct VoiceText { std::string value; };
using jstring = VoiceText *;
using jfloatArray = std::vector<float> *;
struct VoiceListener {
    virtual ~VoiceListener() = default;
    virtual bool frames(double start, const std::vector<float> &probability, const std::vector<float> &rms,
                        const std::vector<float> &peak, bool finished) = 0;
};
using jobject = VoiceListener *;

struct JNIEnv {
    std::string failure;
    VoiceText reply;
    jstring NewStringUTF(const char *text) { reply.value = text; return &reply; }
    jclass GetObjectClass(jobject) { return this; }
    jmethodID GetMethodID(jclass, const char *, const char *) { return 1; }
    void DeleteLocalRef(jclass) {}
    void DeleteLocalRef(jfloatArray array) { delete array; }
    jfloatArray NewFloatArray(jsize count) { return new std::vector<float>(size_t(count)); }
    void SetFloatArrayRegion(jfloatArray array, jsize at, jsize count, const float *from) { std::copy_n(from, count, array->begin() + at); }
    int CallBooleanMethod(jobject to, jmethodID, double start, jfloatArray a, jfloatArray b, jfloatArray c, int finished) {
        return to->frames(start, *a, *b, *c, finished != 0) ? JNI_TRUE : JNI_FALSE;
    }
    bool ExceptionCheck() const { return !failure.empty(); }
};
inline std::string narration_utf8(JNIEnv *, jstring text) { return text ? text->value : std::string(); }
inline void narration_error(JNIEnv *env, const char *message) { if (env->failure.empty()) env->failure = message; }

namespace quest {
inline AVDictionary *reader_network(const std::string &) { return nullptr; }
inline std::string playback_proxy(JNIEnv *, jstring) { return {}; }
}
// The address the shared code passes along is only a label. The one input of this process is already open.
int voice_input(AVFormatContext **format, const AVInputFormat *demuxer, AVDictionary **options);
#define avformat_open_input(format, path, demuxer, options) voice_input(format, demuxer, options)

// Recordings and codes stay in memory. A name takes the place of a path.
std::map<std::string, std::string> &voice_files();
struct VoiceOut : std::ostringstream {
    std::string name;
    explicit VoiceOut(std::string to) : std::ostringstream(std::ios::binary), name(std::move(to)) {}
    ~VoiceOut() override { voice_files()[name] = str(); }
};
struct VoiceIn : std::istringstream {
    explicit VoiceIn(const std::string &name) : std::istringstream(voice_files().at(name), std::ios::binary) {}
};
// Model paths may hold any character. Windows' narrow paths may not.
std::wstring voice_path(const std::string &utf8);
