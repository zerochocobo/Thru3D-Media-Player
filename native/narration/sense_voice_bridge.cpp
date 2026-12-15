#include "sense_voice.h"
#include <mutex>

// Own the ORT lease in quest_narration, alongside the Silero lease. Returned
// strings belong to this worker's handle until the next segment or destruction.
namespace {
// A queued job can take over recognition before the playback worker has
// retired its reader. Only the weights are shared, never VAD, audio or results.
// ListeningWorkGate serializes inference, and the last reader frees the session.
std::shared_ptr<SenseVoice> acquire(const char* model, const char* tokens, const char* language) {
    static std::mutex mutex;
    static std::weak_ptr<SenseVoice> active;
    static std::string identity;
    const std::string key = std::string(model) + '\n' + tokens + '\n' + language;
    std::lock_guard<std::mutex> guard(mutex);
    if (key == identity) {
        if (auto voice = active.lock()) return voice;
    }
    auto voice = std::make_shared<SenseVoice>(model, tokens, language);
    identity = key;
    active = voice;
    return voice;
}
struct Recognizer {
    std::shared_ptr<SenseVoice> voice;
    SenseVoice::Result result;
    Recognizer(const char* model, const char* tokens, const char* language)
        : voice(acquire(model, tokens, language)) {}
};
}
extern "C" __attribute__((visibility("default"))) void* thru3d_sense_create(
        const char* model, const char* tokens, const char* language) {
    try { return new Recognizer(model, tokens, language); }
    catch (...) { return nullptr; }
}
extern "C" __attribute__((visibility("default"))) void thru3d_sense_destroy(void* handle) {
    delete static_cast<Recognizer*>(handle);
}
extern "C" __attribute__((visibility("default"))) int thru3d_sense_decode(
        void* handle, const float* samples, int64_t count, const char** text, const char** language) {
    try {
        auto& r = *static_cast<Recognizer*>(handle);
        r.result = r.voice->decode(samples, size_t(count));
        auto& tag = r.result.language;
        if (tag.size() >= 5 && tag.compare(0, 2, "<|") == 0 && tag.compare(tag.size()-2, 2, "|>") == 0)
            tag = tag.substr(2, tag.size()-4);
        else tag.clear();
        *language = tag.c_str();
        *text = tag == "nospeech" ? "" : r.result.text.c_str();
        return 0;
    } catch (...) { return -1; }
}
