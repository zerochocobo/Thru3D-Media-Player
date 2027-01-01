// Private, single-stream worker. Never receives file names, URLs, or credentials.
// A stalled driver, corrupt graph, or ASR crash must not bring down OpenXR.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#undef near
#undef far
#undef small
#define ORT_API_MANUAL_INIT
#include "onnxruntime_cxx_api.h"
#include "moonshine-c-api.h"
#include "depth_stabilizer.h"
#include "picture_bars.h"
#include "photo_depth.h"
#include "pano_stereo.h"
#include <array>
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <future>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

#include "sense_voice.h"

namespace fs = std::filesystem;
using Bytes = std::vector<uint8_t>;
using Floats = std::vector<float>;
static fs::path home;
static fs::path data_dir() {
    if (_wcsicmp(home.filename().c_str(), L"runtime") != 0) return home;
    auto root = home.parent_path();
    if (!fs::is_regular_file(root / L"Thru3D-PCVR.exe")) throw std::runtime_error("missing launcher");
    return root / L"user_data";
}

static void require(bool valid) {
    if (!valid) throw std::runtime_error("invalid worker input");
}
static HMODULE library(const wchar_t* name) {
    auto mod = LoadLibraryExW((home / name).c_str(), nullptr,
                              LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    require(mod != nullptr);
    return mod;
}
template<class T> static T symbol(HMODULE mod, const char* name) {
    auto address = GetProcAddress(mod, name);
    require(address != nullptr);
    return reinterpret_cast<T>(address);
}
#include "pipe.h"

struct Engine {
#ifdef PCVR_FILM
    struct Cue { double start, end; std::string text; };
    std::vector<Cue> cues;
    void note(double start, double end, const std::string& text) {
        if (!text.empty() && std::isfinite(start) && std::isfinite(end) && start < end)
            cues.push_back({start,end,text});
    }
#else
    void note(double, double, const std::string&) {}
#endif
    uint32_t backend = 1; // 1 CPU, 2 DirectML selected. Some operators may still execute on CPU.
    virtual Bytes run(uint32_t flags, const Bytes& data) = 0;
    virtual ~Engine() = default;
};

// A whole 360 picture at 1036x518 in, its near map (float, 0 far .. 1 near) out. One picture at a time.
class Panorama final : public Engine {
    static constexpr int W = 1036, H = 518;
    HMODULE ort;
    std::unique_ptr<Ort::Env> env;
    std::unique_ptr<Ort::Session> session;
    using Attach = OrtStatus* (WINAPI*)(OrtSessionOptions*, int);
    void load(bool gpu, int device) {
        session.reset();
        Ort::SessionOptions opts;
        opts.SetIntraOpNumThreads(3);
        opts.SetInterOpNumThreads(1);
        opts.AddConfigEntry("session.intra_op.allow_spinning", "0");
        opts.SetExecutionMode(ExecutionMode::ORT_SEQUENTIAL);
        opts.DisableMemPattern();
        if (gpu) {
            library(L"DirectML.dll");
            Ort::ThrowOnError(symbol<Attach>(ort, "OrtSessionOptionsAppendExecutionProvider_DML")(opts, device));
        }
        session = std::make_unique<Ort::Session>(*env, (home / L"pcvr-panorama.onnx").c_str(), opts);
        backend = gpu ? 2 : 1;
    }
    Bytes depth(const Bytes& data) {
        require(data.size() == size_t(W) * H * 4);
        Floats src(size_t(W) * H * 3);
        for (size_t i = 0; i < size_t(W) * H; ++i) for (int c = 0; c < 3; ++c) src[size_t(c) * W * H + i] = data[i * 4 + c] / 255.f;
        auto mem = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        int64_t shape[] = {1, 3, H, W};
        auto input = Ort::Value::CreateTensor<float>(mem, src.data(), src.size(), shape, 4);
        const char* in[] = {"src"};
        const char* out[] = {"depth"};
        auto values = session->Run(Ort::RunOptions{nullptr}, in, &input, 1, out, 1);
        require(values[0].GetTensorTypeAndShapeInfo().GetElementCount() == size_t(W) * H);
        const float* found = values[0].GetTensorData<float>();
        for (size_t i = 0; i < size_t(W) * H; ++i) require(std::isfinite(found[i]));
        Bytes result(size_t(W) * H * sizeof(float));
        quest::pano_near_map(found, W, H, reinterpret_cast<float*>(result.data()));
        return result;
    }
public:
    Panorama(bool cpu, int adapter) : ort(library(L"pcvr-ort.dll")) {
        auto api = symbol<decltype(&OrtGetApiBase)>(ort, "OrtGetApiBase")()->GetApi(ORT_API_VERSION);
        require(api != nullptr);
        Ort::InitApi(api);
        env = std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_ERROR, "pcvr");
        if (!cpu) {
            try { load(true, adapter); return; } catch (...) {}
        }
        load(false, 0);
    }
    Bytes run(uint32_t, const Bytes& data) override {
        try { return depth(data); }
        catch (...) {
            if (backend != 2) throw;
            load(false, 0);
            return depth(data);
        }
    }
};

class Vision final : public Engine {
    HMODULE ort;
    std::unique_ptr<Ort::Env> env;
    std::unique_ptr<Ort::Session> session;
    const bool depth, standard, zip;
    const int photo, adapter, video_side;
    bool used = false;
    std::array<Floats,4> states[2];
    int width, height, pixels; // Fixed, but for the matte of a film: each request brings its own square.
    int content_width = 0;
    std::unique_ptr<quest::DepthStabilizer> stabilizer;
    // Thru3D remembers the frames before within a scene (Depth::infer_frame of the headsets, native/rvm/depth_runtime_jni.cpp).
    std::unique_ptr<quest::DepthCuts> cuts;
    Floats memory[3];
    bool remembers = false; // [memory] holds what was kept of the last frame
    quest::PictureBars bars;
    Floats previous[2], colors[2];
    using Attach = OrtStatus* (WINAPI*)(OrtSessionOptions*, int);
    const wchar_t* model() const {
        if (photo && depth) return photo==518 ? L"pcvr-photo-quality.onnx" : L"pcvr-photo-fast.onnx";
        if (depth) return zip ? L"pcvr-depth.onnx" : L"pcvr-depth-thru3d.onnx";
        if (standard) return L"pcvr-rvm.onnx";
        if (video_side == 512) return L"pcvr-p512.onnx";
        if (video_side == 640) return L"pcvr-p640.onnx";
        if (video_side == 768) return L"pcvr-p768.onnx";
        return width == 256 ? L"pcvr-a256.onnx" : L"pcvr-p320.onnx";
    }

    void load(bool gpu, int device) {
        session.reset();
        Ort::SessionOptions opts;
        opts.SetIntraOpNumThreads(3);
        opts.SetInterOpNumThreads(1);
        opts.AddConfigEntry("session.intra_op.allow_spinning", "0");
        opts.SetExecutionMode(ExecutionMode::ORT_SEQUENTIAL);
        opts.DisableMemPattern();
        if (gpu) {
            library(L"DirectML.dll");
            Ort::ThrowOnError(symbol<Attach>(ort, "OrtSessionOptionsAppendExecutionProvider_DML")(opts, device));
        }
        // Self-trained input sizes stay fixed until frame() creates a new session.
        // Bind the dynamic input axes before DirectML partitions the graph.
        if (gpu && !depth && !standard && !photo) {
            const char* inputs[] = {"src", "r1i", "r2i", "r3i", "r4i"};
            for (int i = 0; i < 5; ++i) {
                for (auto suffix : {"_h", "_w"}) {
                    const auto name = std::string(inputs[i]) + suffix;
                    Ort::ThrowOnError(Ort::GetApi().AddFreeDimensionOverrideByName(
                        opts, name.c_str(), width >> i));
                }
            }
        }
        // Profiling is enabled only by the isolated developer test.
        if (_wgetenv(L"THRU3D_PCVR_MODEL_TEST_PROFILE")) opts.EnableProfiling(L"pcvr-provider");
        session = std::make_unique<Ort::Session>(*env, (home / model()).c_str(), opts);
        backend = gpu ? 2 : 1;
        if (depth) {
            stabilizer = std::make_unique<quest::DepthStabilizer>(width, height);
            stabilizer->set_speed(1.5f);
            stabilizer->set_detail_hold(!zip && !photo);
            // Thru3D's output says how deep a shot is: a shallow one is not stretched, and what is far gets less parallax.
            stabilizer->set_floor(!zip && !photo ? .8f : 0.f);
            stabilizer->set_far_ease(!zip && !photo);
            // The model with a memory and these two were measured together.
            stabilizer->set_ruler(!zip && !photo);
            stabilizer->set_grow(!zip && !photo);
            cuts = !zip && !photo ? std::make_unique<quest::DepthCuts>(width, height) : nullptr;
            bars = {};
        }
        forget();
    }

    void forget() {
        remembers = false;
        for (int i = 0; i < 2; ++i) {
            previous[i].assign(2 * pixels / 16, 0);
            colors[i].clear();
            for (auto& v : states[i]) v.clear();
        }
    }

    // One run of Thru3D. alone: as the first frame of a scene, without what is kept. kept: what to keep of this frame.
    Floats recall(const Floats& src, bool alone, Floats (&kept)[3]) {
        static const int channels[] = {128, 128, 32}, rows[] = {9, 18, 36}, columns[] = {16, 32, 64};
        auto mem = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        std::vector<Ort::Value> inputs;
        const auto add = [&](const Floats& v, std::array<int64_t,4> shape) {
            inputs.push_back(Ort::Value::CreateTensor<float>(mem, const_cast<float*>(v.data()), v.size(), shape.data(), 4));
        };
        add(src, {1, 3, height, width});
        Floats blank[3];
        for (int i=0; i<3; ++i) {
            if (alone) blank[i].assign(size_t(channels[i]) * rows[i] * columns[i], 0.f);
            add(alone ? blank[i] : memory[i], {1, channels[i], rows[i], columns[i]});
        }
        const Floats alive(1, alone ? 0.f : 1.f);
        add(alive, {1, 1, 1, 1});
        const char* in[] = {"src", "r1i", "r2i", "r3i", "alive"};
        const char* out[] = {"depth", "r1o", "r2o", "r3o"};
        auto values = session->Run(Ort::RunOptions{nullptr}, in, inputs.data(), inputs.size(), out, 4);
        require(values[0].GetTensorTypeAndShapeInfo().GetElementCount() == size_t(pixels));
        const float* map = values[0].GetTensorData<float>();
        for (int i=0; i<pixels; ++i) require(std::isfinite(map[i]));
        for (int i=0; i<3; ++i) {
            const size_t count = size_t(channels[i]) * rows[i] * columns[i];
            require(values[i+1].GetTensorTypeAndShapeInfo().GetElementCount() == count);
            const float* v = values[i+1].GetTensorData<float>();
            kept[i].assign(v, v + count);
        }
        return Floats(map, map + pixels);
    }

    // The next frame of a film, page or desktop. Nearly every one goes on with its scene: the model runs as if this one did,
    // and the look for a cut runs beside it. Only where that looks like one the picture is also run alone.
    Floats follow(const Floats& src, bool reset, int step) {
        const bool first = reset || !remembers;
        if (first) cuts->reset();
        auto look = std::async(std::launch::async, [&] { return cuts->suspect(src.data(), step); });
        Floats kept[3];
        auto map = recall(src, first, kept); // what it throws waits for the look: the future does so when it is destroyed
        bool cut = false;
        if (look.get() && !first) {
            Floats fresh[3];
            auto alone = recall(src, true, fresh);
            cut = cuts->confirm(alone.data());
            if (cut) {
                map.swap(alone);
                for (int i=0; i<3; ++i) kept[i].swap(fresh[i]);
            }
        }
        for (int i=0; i<3; ++i) memory[i].swap(kept[i]);
        remembers = true;
        cuts->settle(cut, map.data());
        if (reset) stabilizer->reset();
        stabilizer->set_cut(cut);
        return map;
    }

    Floats infer(const Floats& src, int eye, bool reset, int step, uint32_t flags) {
        auto mem = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        std::vector<Ort::Value> inputs;
        auto tensor = [&](const Floats& v, int channels, int scale) {
            int64_t shape[] = {1, channels, height / scale, width / scale};
            inputs.push_back(Ort::Value::CreateTensor<float>(mem, const_cast<float*>(v.data()), v.size(), shape, 4));
        };
        tensor(src, depth || standard ? 3 : 4, 1);
        Floats result(pixels);
        if (depth) {
            Floats map;
            std::vector<Ort::Value> values;
            const float* inv = nullptr;
            if (cuts) {
                Floats unused[3];
                map = flags & 4u ? recall(src, true, unused) : follow(src, reset, step); // a still has no frame before
                inv = map.data();
            } else {
                const char* in[] = {!photo && zip ? "image" : "src"};
                const char* out[] = {"depth"};
                values = session->Run(Ort::RunOptions{nullptr}, in, inputs.data(), 1, out, 1);
                require(values[0].GetTensorTypeAndShapeInfo().GetElementCount() == pixels);
                inv = values[0].GetTensorData<float>();
                for (int i=0; i<pixels; ++i) require(std::isfinite(inv[i]));
            }
            if (reset && (flags & 4u)) remembers = false;
            if (reset && (!cuts || (flags & 4u))) stabilizer->reset();
            if (flags & 4u) {
                // Padded photos: the inference input repeats the nearest edge, but
                // normalization and foreground growth only see the actual content.
                const int w = photo ? int((flags >> 12) & 1023u)+1 : flags & 16u ? int((flags >> 14) & 511u)+1 : width;
                const int h = photo ? int(flags >> 22)+1 : flags & 16u ? int(flags >> 23)+1 : height;
                require(w<=width && h<=height);
                quest::photo_near_map(inv,width,height,(width-w)/2,(height-h)/2,w,h,result.data());
            } else
                stabilizer->process(inv, src.data(), step, result.data());
            if ((flags & 12u) && !(flags & 16u)) {
                // Unlike the video renderer, stills and webpages inverse-warp a
                // single map. Keep both eye lookups monotone even at full boost.
                const float shift = quest::photo_half_shift(width, 2.f);
                quest::photo_limit_gradient(result.data(), width, height, 0, 0, width, height, shift);
            }
        } else {
            // Same quarter-resolution hold state as research/matte_net/wrap.py.
            // Do not carry a person's silhouette across a cut or between eyes.
            auto& old = colors[eye];
            Floats sample;
            float diff = 0;
            for (int i=0; i<3*pixels; i+=67) {
                if (!old.empty()) diff += std::abs(src[i] - old[sample.size()]);
                sample.push_back(src[i]);
            }
            const bool cut = reset || diff > (standard ? 54.f/255.f : 54.f) * sample.size();
            old.swap(sample);
            if (standard) {
                // RVM at downsample_ratio=1. Fixed per-eye shapes avoid passing
                // previous-frame GPU pointers between sessions or providers.
                const int channels[] = {16,20,40,64};
                for (int i=0; i<4; ++i) {
                    const int scale = 2 << i;
                    auto& v = states[eye][i];
                    if (cut || v.empty()) v.assign(channels[i]*pixels/(scale*scale),0.f);
                    tensor(v,channels[i],scale);
                }
                float ratio = 1.f;
                int64_t shape[] = {1};
                inputs.push_back(Ort::Value::CreateTensor<float>(mem,&ratio,1,shape,1));
                const char* in[] = {"src","r1i","r2i","r3i","r4i","downsample_ratio"};
                const char* out[] = {"pha","r1o","r2o","r3o","r4o"};
                auto values = session->Run(Ort::RunOptions{nullptr},in,inputs.data(),inputs.size(),out,5);
                require(values[0].GetTensorTypeAndShapeInfo().GetElementCount()==pixels);
                std::copy_n(values[0].GetTensorData<float>(),pixels,result.begin());
                for (int i=0; i<4; ++i) {
                    auto& v = states[eye][i];
                    require(values[i+1].GetTensorTypeAndShapeInfo().GetElementCount()==v.size());
                    std::copy_n(values[i+1].GetTensorData<float>(),v.size(),v.begin());
                }
                return result;
            }
            if (cut) std::fill(previous[eye].begin(), previous[eye].end(), 0.f);
            Floats half(pixels/4), eighth(pixels/64), sixteenth(pixels/256);
            tensor(half, 1, 2);
            tensor(previous[eye], 2, 4);
            tensor(eighth, 1, 8);
            tensor(sixteenth, 1, 16);
            const char* in[] = {"src", "r1i", "r2i", "r3i", "r4i"};
            const char* out[] = {"pha", "r2o"};
            auto values = session->Run(Ort::RunOptions{nullptr}, in, inputs.data(), inputs.size(), out, 2);
            require(values[0].GetTensorTypeAndShapeInfo().GetElementCount() == pixels &&
                    values[1].GetTensorTypeAndShapeInfo().GetElementCount() == previous[eye].size());
            std::copy_n(values[0].GetTensorData<float>(), pixels, result.begin());
            std::copy_n(values[1].GetTensorData<float>(), previous[eye].size(), previous[eye].begin());
        }
        return result;
    }

    Bytes frame(uint32_t flags, const Bytes& data) {
        const int eyes = (flags & 2) ? 2 : 1;
        if(photo && depth) require((flags & 20u)==20u);
        // Mono portrait films send only the visible columns. The network and
        // its history remain square. Other modes have their own flag layout.
        const int square = (!depth && !standard && !photo) ? int(flags >> 16) : 0;
        if (!depth && !photo && !video_side &&
                (!session || (square ? square != width : data.size() != size_t(4 * pixels * eyes)))) {
            const int side = square ? square : int(std::lround(std::sqrt(data.size() / (4. * eyes))));
            require(side == 256 || side == 320 || side == 384 || side == 512);
            width = height = side;
            pixels = side * side;
            // DirectML prepares a model for the first size it sees. Any other is prepared again at every picture.
            if (used || !standard) load(backend == 2, adapter);
            else forget();
        }
        if (square) require(square == width && eyes == 1 && !(flags & 12u));
        const int visible = square ? int(data.size() / (4 * height)) : width;
        require(visible > 0 && visible <= width && (!depth || eyes == 1) && data.size() == size_t(4 * visible * height * eyes));
        const int offset = (width-visible)/2;
        if (content_width && content_width != visible) flags |= 1u;
        content_width = visible;
        used = true;
        Bytes packed(2 * visible * height);
        for (int eye=0; eye<eyes; ++eye) {
            Floats src(pixels * (depth || standard ? 3 : 4), 255);
            if (square) std::fill_n(src.begin(), 3*pixels, 0.f);
            for (int y=0; y<height; ++y) for (int x=0; x<visible; ++x) {
                int k = (y*eyes+eye)*visible+x;
                for (int c=0; c<3; ++c) src[c*pixels+y*width+x+offset] = data[k*4+c] / (depth || standard ? 255.f : 1.f);
            }
            // A short reflection moves the hard black boundary away from the
            // visible outline. Never duplicate the whole person into a margin.
            if (square) {
                const int band = std::min(width/16, visible-1);
                const int left = std::min(band,offset);
                const int right = std::min(band,width-offset-visible);
                for (int i=0; i<3*height; ++i) {
                    float* row = src.data() + i*width + offset;
                    for (int x=1; x<=left; ++x) row[-x] = row[x];
                    for (int x=1; x<=right; ++x) row[visible-1+x] = row[visible-1-x];
                }
            }
            if (depth && !(flags & 4u)) {
                if (flags & 1u) bars = {};
                const auto picture = bars.apply(src.data(), width, height);
                stabilizer->set_content(picture[0], picture[1], picture[2], picture[3]);
                if (cuts) cuts->set_content(picture[0], picture[1], picture[2], picture[3]);
            }
            auto map = infer(src, eye, flags & 1, std::clamp(int((flags >> 8) & (square ? 255u : ~0u)), 1, 60), flags);
            for (int y=0; y<height; ++y) for (int x=0; x<visible; ++x) {
                float v = map[y*width+x+offset];
                require(std::isfinite(v));
                int k = (y*2+eye)*visible+x;
                packed[k] = uint8_t(std::clamp(v, 0.f, 1.f)*255.f+.5f);
                if (eyes == 1) packed[k+visible] = packed[k];
            }
        }
        return packed;
    }
public:
    Vision(bool is_depth, bool is_standard, bool cpu, int device, int photo_size, int video_size, bool is_zip)
        : ort(library(L"pcvr-ort.dll")), depth(is_depth), standard(is_standard), zip(is_zip), photo(photo_size), adapter(device), video_side(video_size),
          width(photo ? photo : depth ? 512 : video_side ? video_side : 256), height(photo ? photo : depth ? 288 : width), pixels(width*height) {
        auto base = symbol<decltype(&OrtGetApiBase)>(ort,"OrtGetApiBase")();
        auto api = base->GetApi(ORT_API_VERSION);
        require(api != nullptr);
        Ort::InitApi(api);
        env = std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_ERROR, "pcvr");
        // A light worker learns its size from the first frame. Avoid opening
        // the 256 graph only to discard it when 320, 384 or 512 was selected.
        if (!depth && !photo && !standard && !video_side) {
            backend = cpu ? 1 : 2;
            return;
        }
        if (!cpu) {
            try { load(true, adapter); return; } catch (...) {}
        }
        load(false, 0);
    }
    Bytes run(uint32_t flags, const Bytes& data) override {
        try { return frame(flags, data); }
        catch (...) {
            if (backend != 2) throw;
            load(false, 0);
            return frame(flags | 1, data);
        }
    }
    ~Vision() {
        if (session && _wgetenv(L"THRU3D_PCVR_MODEL_TEST_PROFILE")) {
            try { session->EndProfilingAllocated(Ort::AllocatorWithDefaultOptions()); } catch (...) {}
        }
    }
};

static Floats pcm(uint32_t flags, const Bytes& data) {
    const size_t channels = flags & 4 ? 2 : 1;
    const auto rate = flags >> 8;
    require(data.size() % (sizeof(float) * channels) == 0 && rate >= 8000 && rate <= 192000);
    Floats mono(data.size() / sizeof(float));
    if (!data.empty()) memcpy(mono.data(), data.data(), data.size());
    if (channels == 2) {
        for (size_t i = 0; i < mono.size()/2; ++i) mono[i] = (mono[i*2] + mono[i*2+1]) * .5f;
        mono.resize(mono.size() / 2);
    }
    return mono;
}

class Sense final : public Engine {
    std::unique_ptr<SenseVoice> recognizer;
    std::unique_ptr<SpeechSegmenter> vad;
    double phase = 0;
    void restart() {
        vad = std::make_unique<SpeechSegmenter>((home / L"pcvr-vad.onnx").c_str());
        vad->maxSpeech = 4 * 16000;
        phase = 0;
    }
public:
    explicit Sense(const std::string& lang) {
        auto ort = library(L"pcvr-ort.dll");
        auto api = symbol<decltype(&OrtGetApiBase)>(ort,"OrtGetApiBase")()->GetApi(ORT_API_VERSION);
        require(api != nullptr);
        Ort::InitApi(api);
        recognizer = std::make_unique<SenseVoice>(data_dir() / L"sensevoice-c71f0ce00bec.onnx",
                                                   data_dir() / L"sensevoice-f449eb28dc56.txt", lang);
    }
    Bytes run(uint32_t flags, const Bytes& data) override {
        if ((flags & 1) || !vad) restart();
        auto mono = pcm(flags, data);
        Floats frames;
        const double step = double(flags >> 8) / 16000;
        while (phase < mono.size()) {
            size_t a = size_t(phase), b = std::min(a+1,mono.size()-1);
            frames.push_back(mono[a]+float(phase-a)*(mono[b]-mono[a]));
            phase += step;
        }
        phase -= mono.size();
        float zero = 0;
        std::string line;
        for (const auto& part : vad->accept(frames.empty() ? &zero : frames.data(), frames.size(), flags & 2)) {
            if (part.samples.size() < 1600) continue;
            auto text = recognizer->decode(part.samples.data(),part.samples.size()).text;
            note(double(part.start)/16000.,double(part.start+part.samples.size())/16000.,text);
            if (!line.empty()) line += " ";
            line += text;
        }
        return Bytes(line.begin(), line.end());
    }
};

class Speech final : public Engine {
    HMODULE dll = library(L"moonshine.dll");
#define MOON(x) symbol<decltype(&moonshine_##x)>(dll, "moonshine_" #x)
    std::vector<Bytes> weights;
    int model = -1, stream = -1;
    size_t emitted = 0;
    void restart() {
        if (stream >= 0) MOON(free_stream)(model, stream);
        emitted = 0;
        stream = MOON(create_stream)(model, 0);
        require(stream >= 0 && MOON(start_stream)(model, stream) >= 0);
    }
public:
    explicit Speech(const std::string& lang) {
        const char* names[] = {"adapter.ort","cross_kv.ort","decoder_kv.ort","encoder.ort","frontend.model.ort",
                               "frontend.weights.ort","streaming_config.json","tokenizer.bin"};
        std::vector<const uint8_t*> ptrs;
        std::vector<uint64_t> sizes;
        const auto models = (lang == "de" || lang == "es" || lang == "ar") ? data_dir() : home;
        for (auto name : names) {
            std::ifstream f(models / ("moon-" + lang + "-" + name), std::ios::binary | std::ios::ate);
            auto bytes = f.tellg();
            require(bytes > 0 && bytes < 100000000);
            f.seekg(0);
            auto& v = weights.emplace_back(size_t(bytes));
            require(bool(f.read(reinterpret_cast<char*>(v.data()), v.size())));
            ptrs.push_back(v.data());
            sizes.push_back(v.size());
        }
        moonshine_option_t opts[] = {{"ort_providers","CPUExecutionProvider"},{"identify_speakers","false"},
            {"return_audio_data","false"},{"max_tokens_per_second",lang=="en"?"6.5":"13"},
            {"vad_max_segment_duration","5.0"},{"decode_incomplete_lines","false"},{"vad_threshold","0.65"}};
        model = MOON(load_transcriber_from_memory_files)(names, ptrs.data(), sizes.data(), sizes.size(),
            MOONSHINE_MODEL_ARCH_TINY_STREAMING, opts, std::size(opts), MOONSHINE_HEADER_VERSION);
        require(model >= 0);
        restart();
    }
    Bytes run(uint32_t flags, const Bytes& data) override {
        if (flags & 1) restart();
        auto rate = int(flags >> 8);
        auto audio = pcm(flags, data);
        if (!audio.empty()) require(MOON(transcribe_add_audio_to_stream)(model, stream, audio.data(), audio.size(), rate, 0) >= 0);
        if (flags & 2) require(MOON(stop_stream)(model, stream) >= 0);
        transcript_t* text = nullptr;
        require(MOON(transcribe_stream)(model, stream, 0, &text) >= 0);
        std::string latest;
        while (text && emitted < text->line_count && text->lines[emitted].is_complete) {
            const auto& line = text->lines[emitted++];
            if (!line.text || !line.text[0]) continue;
            note(line.start_time,line.start_time+line.duration,line.text);
            if (!latest.empty()) latest += " ";
            latest += line.text;
        }
        require(latest.size() <= 8192);
        return Bytes(latest.begin(), latest.end());
    }
    ~Speech() {
        if (stream >= 0) MOON(free_stream)(model, stream);
        if (model >= 0) MOON(free_transcriber)(model);
    }
#undef MOON
};

#ifndef PCVR_FILM
int wmain(int argc, wchar_t** argv) {
    HANDLE input = GetStdHandle(STD_INPUT_HANDLE), output = GetStdHandle(STD_OUTPUT_HANDLE);
    // Reserve stdout for the framed protocol, including when a library prints diagnostics.
    HANDLE pipe;
    if (!DuplicateHandle(GetCurrentProcess(), output, GetCurrentProcess(), &pipe, 0, FALSE, DUPLICATE_SAME_ACCESS)) return 1;
    FILE* sink = nullptr;
    freopen_s(&sink, "NUL", "w", stdout);
    freopen_s(&sink, "NUL", "w", stderr);
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32 | LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
    try {
        wchar_t exe[32768];
        DWORD n = GetModuleFileNameW(nullptr, exe, std::size(exe));
        require(n && n < std::size(exe) && argc >= 2);
        home = fs::path(exe).parent_path();
        auto mode = std::wstring(argv[1]);
        const int photo = mode==L"photo-fast" ? 512 : mode==L"photo-quality" ? 518 : mode==L"photo-matte" ? 512 : 0;
        const int video = mode==L"p512" ? 512 : mode==L"p640" ? 640 : mode==L"p768" ? 768 : 0;
        std::unique_ptr<Engine> engine;
        for (;;) {
            uint32_t header[2];
            if (!transfer(input, header, sizeof(header), false)) break;
            const unsigned square = (video || mode==L"matte") ? header[1] >> 16 : 0;
            if (square) {
                require(!(header[1] & 14u) && (video ? square == unsigned(video) :
                        (square == 256 || square == 320 || square == 384 || square == 512)));
                require(header[0] >= 4*square && header[0] < 4*square*square && header[0] % (4*square) == 0);
            } else if (video) require(header[0] == unsigned(video*video*4*((header[1] & 2u) ? 2 : 1)));
            else require(header[0] <= (photo ? unsigned(photo*photo*4) : mode == L"panorama" ? 1036u*518u*4u : 2u*512u*512u*4u));
            Bytes payload(header[0]);
            if (!transfer(input, payload.data(), header[0], false)) break;
            // The parent checks every downloaded weight before writing its first request.
            if (!engine) {
                if (mode == L"panorama") {
                    auto adapter = _wgetenv(L"THRU3D_PCVR_ADAPTER");
                    engine = std::make_unique<Panorama>(argc>2 && std::wstring(argv[2])==L"cpu", adapter ? _wtoi(adapter) : 0);
                } else if (photo || video || mode == L"depth" || mode == L"depth-zip" || mode == L"matte" || mode == L"rvm") {
                    auto adapter = _wgetenv(L"THRU3D_PCVR_ADAPTER");
                    int device = adapter ? _wtoi(adapter) : 0;
                    engine = std::make_unique<Vision>(mode==L"depth" || mode==L"depth-zip" || (photo && mode!=L"photo-matte"), mode==L"rvm" || mode==L"photo-matte", argc>2 && std::wstring(argv[2])==L"cpu", device,photo,video,mode==L"depth-zip");
                } else {
                    const bool sense = mode.rfind(L"sense-", 0) == 0;
                    if (sense) mode.erase(0,6);
                    std::string code;
                    for (auto lang : {"ja","zh","en","de","es","ar","ko","yue"}) {
                        if (mode == std::wstring(lang, lang + strlen(lang))) code = lang;
                    }
                    if (code.empty()) return 2;
                    if (sense) engine = std::make_unique<Sense>(code);
                    else engine = std::make_unique<Speech>(code);
                }
            }
            auto result = engine->run(header[1], payload);
            uint32_t response[] = {uint32_t(result.size()), engine->backend};
            if (!transfer(pipe, response, sizeof(response), true) ||
                !transfer(pipe, result.data(), response[0], true)) break;
        }
        return 0;
    } catch (...) {
        uint32_t failure[2] = {};
        transfer(pipe, failure, sizeof(failure), true);
        return 3;
    }
}
#endif
