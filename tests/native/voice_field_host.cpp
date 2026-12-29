// The production voice pickers on desktop FFmpeg, without Android: a stand-in for the few JNI calls they make.
// voice_field_host extract|scan <file> <track> <start> <end> <output>
//   extract writes the reference WAV, scan the 16 kHz samples that reach the voice detector.
#include <array>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <limits>
#include <vector>
static std::vector<float> scanned;
struct VoiceVad { // The detector itself is not under test.
    explicit VoiceVad(const char*) {}
    float run(const float* samples) { scanned.insert(scanned.end(),samples,samples+512); return 0; }
};
#include "../../native/narration/voice_segment.cpp"
#include "voice_scan_host.inc" // voice_scan.cpp without its include of the detector.

static bool failed=false;
int main(int argc,char** argv) {
    if(argc!=7)return 2;
    JNINativeInterface table{};
    table.GetStringLength=[](JNIEnv*,jstring s){return jsize(reinterpret_cast<std::u16string*>(s)->size());};
    table.GetStringChars=[](JNIEnv*,jstring s,jboolean*){return reinterpret_cast<const jchar*>(reinterpret_cast<std::u16string*>(s)->data());};
    table.ReleaseStringChars=[](JNIEnv*,jstring,const jchar*){};
    table.ExceptionCheck=[](JNIEnv*)->jboolean{return failed;};
    table.FindClass=[](JNIEnv*,const char*)->jclass{return nullptr;};
    table.ThrowNew=[](JNIEnv*,jclass,const char* message)->jint{std::cerr<<message<<'\n';failed=true;return 0;};
    table.GetObjectClass=[](JNIEnv*,jobject)->jclass{return nullptr;};
    table.GetMethodID=[](JNIEnv*,jclass,const char*,const char*){return reinterpret_cast<jmethodID>(&failed);};
    table.DeleteLocalRef=[](JNIEnv*,jobject){};
    table.NewFloatArray=[](JNIEnv*,jsize){return reinterpret_cast<jfloatArray>(&failed);};
    table.SetFloatArrayRegion=[](JNIEnv*,jfloatArray,jsize,jsize,const jfloat*){};
    table.CallBooleanMethodV=[](JNIEnv*,jobject,jmethodID,va_list)->jboolean{return JNI_TRUE;};
    JNIEnv env{&table};
    auto text=[](const char* s){return reinterpret_cast<jstring>(new std::u16string(s,s+std::strlen(s)));};
    const auto job=Java_org_vrpassthroughplayer_plugin_VoiceCloneNative_createJob(&env,nullptr);
    const std::string way=argv[1];const double start=std::atof(argv[4]),end=std::atof(argv[5]);
    if(way=="extract")Java_org_vrpassthroughplayer_plugin_VoiceCloneNative_extract(&env,nullptr,job,text(argv[2]),std::atoi(argv[3]),nullptr,start,end,text(argv[6]),JNI_FALSE,-1);
    else {
        Java_org_vrpassthroughplayer_plugin_VoiceCloneNative_scan(&env,nullptr,job,text(argv[2]),std::atoi(argv[3]),nullptr,start,end,JNI_FALSE,-1,text("vad"),reinterpret_cast<jobject>(&failed));
        std::ofstream(argv[6],std::ios::binary).write(reinterpret_cast<const char*>(scanned.data()),std::streamsize(scanned.size()*4));
    }
    return failed?1:0;
}
