// One step of making a voice from a recording, in a process of its own: list the audio
// tracks, find speech, read captions, cut out the sample, or turn it into the codes the
// narration engine speaks with. The work is native/narration's. This file gives it the
// input, checks the model first and passes the answers on.
//
// In: u32 bytes, u32 bytes of JSON, the JSON, then a WAV for "encode".
// Out: frames of u32 bytes, u32 kind. KIND_END closes a finished job. KIND_FAILED carries a
// fixed word, never an address, a title or a path. Ending the process, or closing its input, cancels a job.
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <bcrypt.h>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <memory>
#include "../pdf/source.h"
#include "voice_jni.h"
#undef avformat_open_input
#include "onnxruntime_cxx_api.h"
#include "json.hpp"
#include "voice_models.h"
#include "pipe.h"

#define VOICE(name) Java_org_vrpassthroughplayer_plugin_VoiceCloneNative_##name
#define READER(name) Java_org_vrpassthroughplayer_plugin_NarrationNative_##name
extern "C" {
jlong VOICE(createJob)(JNIEnv *, jclass);
jstring VOICE(probe)(JNIEnv *, jclass, jlong, jstring, jstring, jboolean, jint);
void VOICE(scan)(JNIEnv *, jclass, jlong, jstring, jint, jstring, jdouble, jdouble, jboolean, jint, jstring, jobject);
void VOICE(extract)(JNIEnv *, jclass, jlong, jstring, jint, jstring, jdouble, jdouble, jstring, jboolean, jint);
void VOICE(encode)(JNIEnv *, jclass, jstring, jstring, jstring);
jlong READER(openReaderConfigured)(JNIEnv *, jclass, jstring, jint, jstring, jboolean, jint);
jstring READER(readBatch)(JNIEnv *, jclass, jlong, jdouble, jdouble);
}

namespace fs = std::filesystem;
using json = nlohmann::json;
enum Kind : uint32_t { KIND_END = 1, KIND_JSON = 2, KIND_FRAMES = 3, KIND_WAV = 4, KIND_DIALOGUE = 5, KIND_CODES = 6, KIND_FAILED = 9 };

static HANDLE out_pipe;
static std::unique_ptr<Source> input;

std::map<std::string, std::string> &voice_files() { static std::map<std::string, std::string> files; return files; }
std::wstring voice_path(const std::string &utf8) { return fs::u8path(utf8).wstring(); }

struct Refused { const char *word; };

static void frame(uint32_t kind, const void *data = nullptr, size_t bytes = 0) {
    uint32_t header[]{uint32_t(bytes), kind};
    // The player closed the pipe: nobody waits for the rest.
    if (!transfer(out_pipe, header, sizeof(header), true) || (bytes && !transfer(out_pipe, const_cast<void *>(data), DWORD(bytes), true))) ExitProcess(4);
}

static wstring wide(const std::string &text) {
    const int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), int(text.size()), nullptr, 0);
    if (n <= 0 && !text.empty()) throw Refused{"voice_input_unavailable"};
    wstring value(size_t(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text.data(), int(text.size()), value.data(), n);
    return value;
}

struct Cursor { int64_t at = 0; };
static int take(void *opaque, uint8_t *to, int count) {
    auto &cursor = *static_cast<Cursor *>(opaque);
    const auto part = int(std::min<int64_t>(count, input->size - cursor.at));
    if (part <= 0) return AVERROR_EOF;
    if (!input->read(cursor.at, to, uint32_t(part))) return AVERROR(EIO);
    cursor.at += part;
    return part;
}
static int64_t go(void *opaque, int64_t move, int whence) {
    auto &cursor = *static_cast<Cursor *>(opaque);
    whence &= ~AVSEEK_FORCE;
    if (whence == AVSEEK_SIZE) return input->size;
    const int64_t base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? cursor.at : whence == SEEK_END ? input->size : -1;
    if (base < 0 || move < -base) return AVERROR(EINVAL);
    return cursor.at = base + move;
}
// A playlist or a side file named by the recording is never opened.
static int refuse(AVFormatContext *, AVIOContext **, const char *, int, AVDictionary **) { return AVERROR(EACCES); }

int voice_input(AVFormatContext **format, const AVInputFormat *demuxer, AVDictionary **options) {
    static Cursor cursor;
    cursor.at = 0;
    auto *buffer = static_cast<uint8_t *>(av_malloc(65536));
    auto *io = buffer ? avio_alloc_context(buffer, 65536, 0, &cursor, take, nullptr, go) : nullptr;
    if (!io) return AVERROR(ENOMEM);
    (*format)->pb = io;
    (*format)->flags |= AVFMT_FLAG_CUSTOM_IO;
    (*format)->io_open = refuse;
    av_dict_set(options, "format_whitelist", "matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,mpegts,mpeg,avi,flv,asf,ogg,wav,w64,mp3,aac,flac,ape,wv,aiff,ac3,eac3,dts,dtshd,truehd,amr,caf,rm,tta,dsf,srt,ass,webvtt", 0);
    return avformat_open_input(format, "recording", demuxer, options);
}

static void open_input(const json &q) {
    try {
        if (q.contains("file")) input = std::make_unique<Disk>(wide(q.at("file").get<std::string>()));
        else input = std::make_unique<Web>(wide(q.at("url").get<std::string>()), wide(q.value("headers", "")), wide(q.value("proxy", "")));
    } catch (const Failure &failure) {
        throw Refused{wcsstr(failure.code, L"NETWORK") || wcsstr(failure.code, L"SEEKABLE") ? "voice_input_network" : "voice_input_unavailable"};
    }
}

static fs::path home() {
    wchar_t file[32768];
    const DWORD n = GetModuleFileNameW(nullptr, file, DWORD(std::size(file)));
    if (!n || n >= std::size(file)) throw Refused{"voice_model_missing"};
    return fs::path(file).parent_path();
}

// Another program can damage or delete a file beside this one. Say so instead of failing somewhere inside.
static void verify(const fs::path &folder, bool encoder) {
    for (const auto &model : voice_models) {
        if (model.encoder != encoder) continue;
        std::ifstream file(folder / model.name, std::ios::binary);
        if (!file) throw Refused{"voice_model_missing"};
        BCRYPT_ALG_HANDLE algorithm = nullptr;
        BCRYPT_HASH_HANDLE hash = nullptr;
        unsigned char digest[32]{};
        std::vector<char> block(1 << 20);
        uint64_t total = 0;
        bool fine = !BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) && !BCryptCreateHash(algorithm, &hash, nullptr, 0, nullptr, 0, 0);
        while (fine && file) {
            file.read(block.data(), std::streamsize(block.size()));
            const auto got = file.gcount();
            total += uint64_t(got);
            fine = !BCryptHashData(hash, reinterpret_cast<PUCHAR>(block.data()), ULONG(got), 0);
        }
        fine = fine && !BCryptFinishHash(hash, digest, sizeof(digest), 0);
        if (hash) BCryptDestroyHash(hash);
        if (algorithm) BCryptCloseAlgorithmProvider(algorithm, 0);
        char text[65]{};
        for (int i = 0; i < 32; ++i) snprintf(text + i * 2, 3, "%02x", digest[i]);
        if (!fine || total != model.bytes || strcmp(text, model.sha256)) throw Refused{"voice_model_damaged"};
    }
}

static void load_runtime(const fs::path &folder) {
    const auto dll = LoadLibraryExW((folder / L"pcvr-ort.dll").c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    const auto get = dll ? reinterpret_cast<decltype(&OrtGetApiBase)>(GetProcAddress(dll, "OrtGetApiBase")) : nullptr;
    const auto *api = get ? get()->GetApi(ORT_API_VERSION) : nullptr;
    if (!api) throw Refused{"voice_model_missing"};
    Ort::InitApi(api);
}

static void checked(const JNIEnv &env) { if (!env.failure.empty()) throw std::runtime_error(env.failure); }

struct Frames : VoiceListener {
    bool frames(double start, const std::vector<float> &probability, const std::vector<float> &rms, const std::vector<float> &peak, bool finished) override {
        std::string data(16 + probability.size() * 12, '\0');
        const uint32_t head[]{uint32_t(probability.size()), finished ? 1u : 0u};
        memcpy(data.data(), &start, 8);
        memcpy(data.data() + 8, head, 8);
        size_t at = 16;
        for (const auto *row : {&probability, &rms, &peak}) {
            if (!row->empty()) memcpy(data.data() + at, row->data(), row->size() * 4);
            at += row->size() * 4;
        }
        frame(KIND_FRAMES, data.data(), data.size());
        return true;
    }
};

static void run(const json &q, const std::string &wav) {
    const auto op = q.at("op").get<std::string>();
    const auto folder = home();
    JNIEnv env;
    VoiceText source{"recording"}, none;
    if (op == "encode") {
        verify(folder, true);
        load_runtime(folder);
        voice_files()["sample"] = wav;
        VoiceText model{(folder / "moss_audio_tokenizer_encode.onnx").u8string()}, from{"sample"}, to{"codes"};
        VOICE(encode)(&env, nullptr, &model, &from, &to);
        checked(env);
        const auto &codes = voice_files().at("codes");
        frame(KIND_CODES, codes.data(), codes.size());
        return;
    }
    if (op == "scan") {
        verify(folder, false);
        load_runtime(folder);
    }
    open_input(q);
    const int index = q.value("index", -1);
    if (op == "probe") {
        const auto *reply = VOICE(probe)(&env, nullptr, VOICE(createJob)(&env, nullptr), &source, &none, JNI_FALSE, -1);
        checked(env);
        frame(KIND_JSON, reply->value.data(), reply->value.size());
    } else if (op == "scan") {
        Frames listener;
        VoiceText model{(folder / "pcvr-vad.onnx").u8string()};
        VOICE(scan)(&env, nullptr, VOICE(createJob)(&env, nullptr), &source, index, &none, q.at("start"), q.at("end"), JNI_FALSE, -1, &model, &listener);
        checked(env);
    } else if (op == "extract") {
        VoiceText to{"reference"};
        VOICE(extract)(&env, nullptr, VOICE(createJob)(&env, nullptr), &source, index, &none, q.at("start"), q.at("end"), &to, JNI_FALSE, -1);
        checked(env);
        const auto &mix = voice_files().at("reference");
        frame(KIND_WAV, mix.data(), mix.size());
        const auto dialogue = voice_files().find("reference.dialogue.wav");
        if (dialogue != voice_files().end()) frame(KIND_DIALOGUE, dialogue->second.data(), dialogue->second.size());
    } else if (op == "subtitles") {
        // The player adds the lines up and closes this process once it has enough.
        const auto reader = READER(openReaderConfigured)(&env, nullptr, &source, index, &none, JNI_FALSE, -1);
        checked(env);
        double at = q.value("start", 0.0);
        for (int window = 0; window < 1920; ++window, at += 45) {
            const auto *reply = READER(readBatch)(&env, nullptr, reader, at, at + 45);
            checked(env);
            auto lines = json::parse(reply->value);
            const double length = lines.value("duration", 0.0);
            const bool last = lines.value("eof", false) || (length > 0 && at + 45 >= length);
            lines["to"] = at + 45;
            lines["last"] = last;
            const auto text = lines.dump(-1, ' ', true);
            frame(KIND_JSON, text.data(), text.size());
            if (last) break;
        }
    } else throw Refused{"voice_unavailable"};
}

// The player is gone when its end of the pipe is. A long step is not finished for nobody.
static DWORD WINAPI watch(void *pipe) {
    char byte;
    DWORD count;
    ReadFile(pipe, &byte, 1, &count, nullptr);
    ExitProcess(4);
}

int wmain() {
    const HANDLE in_pipe = GetStdHandle(STD_INPUT_HANDLE);
    if (!DuplicateHandle(GetCurrentProcess(), GetStdHandle(STD_OUTPUT_HANDLE), GetCurrentProcess(), &out_pipe, 0, FALSE, DUPLICATE_SAME_ACCESS)) return 1;
    FILE *sink = nullptr;
    freopen_s(&sink, "NUL", "w", stdout);
    freopen_s(&sink, "NUL", "w", stderr);
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32 | LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
    av_log_set_level(AV_LOG_QUIET);
    std::string word = "voice_unavailable";
    try {
        uint32_t header[2];
        if (!transfer(in_pipe, header, sizeof(header), false) || header[1] > header[0] || header[1] > 65536 || header[0] - header[1] > 192000 * 10 + 44) return 2;
        std::string text(header[1], '\0'), wav(header[0] - header[1], '\0');
        if ((!text.empty() && !transfer(in_pipe, text.data(), DWORD(text.size()), false)) || (!wav.empty() && !transfer(in_pipe, wav.data(), DWORD(wav.size()), false))) return 2;
        const auto packet = json::parse(text);
        if (const HANDLE thread = CreateThread(nullptr, 65536, watch, in_pipe, 0, nullptr)) CloseHandle(thread);
        run(packet, wav);
        frame(KIND_END);
        ExitProcess(0); // Nothing here needs tidying, and a request still under way must not hold it up.
    } catch (const Refused &refused) { word = refused.word;
    } catch (const std::exception &failure) {
        const std::string said = failure.what();
        // Only the fixed words of the shared code. Anything else could quote its input.
        if (said.rfind("voice_", 0) == 0 || said.rfind("subtitle_", 0) == 0) word = said.substr(0, 120);
        if (said == "Unable to encode voice reference") word = "voice_encode_failed";
        if (input && input->failed && said.rfind("voice_extract:Incomplete", 0) != 0) word = "voice_input_network";
    }
    frame(KIND_FAILED, word.data(), word.size());
    ExitProcess(3);
}
