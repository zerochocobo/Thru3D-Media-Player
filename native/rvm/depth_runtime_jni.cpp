// Video 2D->3D and portrait depth: the project's own model or ZipDepth base on MNN OpenCL. Still photos use DA2 Small, with a
// 512x512 ZipDepth graph for the fast first map (and the fast-only photo setting).
// The render bridge stages the
// frame as float32 CHW RGB in [0, 1]; the model returns relative inverse depth (larger = nearer).
// DepthStabilizer turns it into the 0..1 near map exactly as PTMediaServer's realtime path does
// (scene cut, smoothed percentile band, VVPS base/detail stabilizer, foreground dilation).
#include "depth_stabilizer.h"
#include "depth_motion.h"
#include "depth_input_lift.h"
#include "picture_bars.h"
#include "photo_depth.h"
#include "portrait_detail.h"
#include "pano_stereo.h"
#include "mnn_gpu.h"
#include <MNN/Interpreter.hpp>
#include <MNN/MNNForwardType.h>
#include <MNN/Tensor.hpp>
#include <android/asset_manager.h>
#include <android/asset_manager_jni.h>
#include <dlfcn.h>
#include <sys/system_properties.h>
#include <jni.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <functional>
#include <memory>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

// MNN fork (tools/mnn/patch_mnn_vrpp.py): GPU priority of OpenCL runtimes created next on this thread.
extern "C" void vrpp_set_cl_priority(int priority);
// The same for the queue of Vulkan devices: 0 asks for a LOW global-priority queue, -1 the default.
extern "C" void vrpp_set_vk_priority(int priority);

namespace {
constexpr const char* kCompatibleModelAsset = "depth-mnn/depth_compat.mnn";
// DA2 Small: OpenCL only. Vulkan headsets (Quest 2) convert photos with the fast ZipDepth graph
// alone; their DA2 graph (prepare_depth_mnn.py --photo --vulkan) is no longer packaged (2026-12-05).
constexpr const char* kPhotoModelAsset = "depth-mnn/photo_depth.mnn";
// Convolutional, so one graph serves OpenCL and Vulkan (prepare_zipdepth_mnn.py --photo).
constexpr const char* kCpuModelAsset = "depth-mnn/depth_cpu.mnn"; // 320x192, for CPU sessions
// The project's own video model (VideoDepthProfiles.kt), with the same picture and map sizes as the two above.
constexpr const char* kOwnModelAsset = "depth-mnn/thru3d_depth.mnn"; // 384x224, for GPU sessions
constexpr const char* kOwnCpuModelAsset = "depth-mnn/thru3d_depth_cpu.mnn"; // 320x192, for CPU sessions
// The own model with a memory of the frames before (Depth::Memory), for videos and pages since 2027-01-01. Without its memory
// it gives the same maps as the two above; it has the same picture and map sizes.
constexpr const char* kMemoryModelAsset = "depth-mnn/thru3d_memory.mnn";
constexpr const char* kMemoryCpuModelAsset = "depth-mnn/thru3d_memory_cpu.mnn";
// Its output says how deep a scene is, so a shallower one is not stretched to the whole parallax (DepthStabilizer::set_floor).
constexpr float kOwnFloor = 0.8f;
constexpr const char* kPhotoFastModelAsset = "depth-mnn/photo_fast.mnn";
// 360 panoramas: DA360 Small, a whole 2:1 picture at 1036x518, 8-bit weights (prepare_pano_depth_mnn.py).
// A download, not in the package (PanoramaModel.kt): one graph for OpenCL headsets and one for Vulkan ones
// (Quest 2), with attention as per-head 2D products and LayerNorm spelt out, so MNN Vulkan keeps every op on
// the GPU (tools/models/export_pano_depth_onnx.py --vulkan). Same network and 8-bit weights.
std::vector<char> read_model(const std::string& path) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    const auto bytes = file ? static_cast<std::streamoff>(file.tellg()) : std::streamoff{0};
    if (bytes <= 0 || bytes > 64 * 1024 * 1024) throw std::runtime_error("Panorama depth model missing");
    std::vector<char> data(static_cast<size_t>(bytes));
    file.seekg(0);
    if (!file.read(data.data(), bytes)) throw std::runtime_error("Panorama depth model unreadable");
    return data;
}


void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}
void fail(JNIEnv* env, const char* message) {
    if (!env->ExceptionCheck()) {
        const auto type = env->FindClass("java/lang/IllegalStateException");
        if (type) env->ThrowNew(type, message);
    }
}
std::string text(JNIEnv* env, jstring value) {
    if (!value) return {};
    const char* chars = env->GetStringUTFChars(value, nullptr);
    require(chars != nullptr, "Depth string conversion failed");
    std::string out(chars);
    env->ReleaseStringUTFChars(value, chars);
    return out;
}

std::string video_asset(JNIEnv* env, jstring value) {
    auto path = text(env, value);
    require(path == kOwnModelAsset || path == kOwnCpuModelAsset || path == kCompatibleModelAsset || path == kCpuModelAsset ||
            path == kMemoryModelAsset || path == kMemoryCpuModelAsset,
            "Unknown video depth profile");
    return path;
}

using AssetPtr = std::unique_ptr<AAsset, decltype(&AAsset_close)>;
AssetPtr open_model(JNIEnv* env, jobject assets, const char* path) {
    require(assets != nullptr, "Depth model needs assets");
    AssetPtr asset(AAssetManager_open(AAssetManager_fromJava(env, assets), path, AASSET_MODE_BUFFER), AAsset_close);
    require(asset != nullptr, "Depth model asset missing");
    require(AAsset_getBuffer(asset.get()) && AAsset_getLength64(asset.get()) > 0, "Depth model asset unreadable");
    return asset;
}
// Compiled programs belong to one graph: the cache is named after the model bytes (as RVM's).
// ZipDepth's convolution graphs use images; the photo ViT keeps buffers. Vulkan tunes only video:
// photo sessions are built while the viewer opens.
// Debug builds can compare: adb shell setprop debug.vrpp.depth.gpumode <MNN_GPU_* bits>.
int gpu_mode(bool photo = false, bool vit = false) {
    if (quest::mnn_uses_vulkan()) return quest::mnn_vulkan_mode(!photo);
    int mode = MNN_GPU_TUNING_FAST | (vit ? MNN_GPU_MEMORY_BUFFER : 0); // Default image mode.
    char value[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.depth.gpumode", value) > 0) {
        const int requested = std::atoi(value);
        if (requested > 0 && requested < 1024) mode = requested;
    }
    return mode;
}

// OpenCL priority: LOW for video too (user choice, 2026-10-30, replacing that day's NORMAL): with the
// pipelined 384x224 model on Quest 3, NORMAL gave 25.6 depth maps/s but XR 56.5 fps, LOW 19.0/s with
// XR 69 (depth off: 67). Independent still photos retain LOW: at
// normal a 518x518 photo inference (0.38 s) held the XR frames back (42 stalls of 25-51 frames in
// 187 s, 64.6 fps); at low it took 0.50 s with 1 stall in 394 s (71.9 fps, Quest 3 photo browsing).
// Debug builds can compare: adb shell setprop debug.vrpp.depth.priority (video) or
// debug.vrpp.depth.photo_priority (photo) low|normal|high.
int depth_priority(bool photo = false) {
    char value[PROP_VALUE_MAX] = {};
    if (__system_property_get(photo ? "debug.vrpp.depth.photo_priority" : "debug.vrpp.depth.priority", value) > 0) {
        if (std::strcmp(value, "low") == 0) return 0;
        if (std::strcmp(value, "normal") == 0) return 1;
        if (std::strcmp(value, "high") == 0) return 2;
    }
    return 0;
}

// ZipDepth on CPU threads instead of the GPU (0: the GPU). An XR2 Gen 1 GPU cannot carry a depth map per
// film frame beside the eye buffers: PICO 4 at 384x224 made 3-4 maps/s at 70 XR fps, or 19 with XR at 30,
// while two CPU threads ran the same graph in 42 ms beside the player and the 320x192 one in 33 ms, a map
// for every frame (2026-12-08). The caller asks (the user's setting, by default the chip); the DA2 and
// panorama graphs stay on the GPU. A/B: adb shell setprop debug.vrpp.depth.cpu <threads> (video, web) or
// debug.vrpp.depth.photo_cpu <threads> (the fast photo graph) replaces the request; 0 is the GPU.
int cpu_threads(bool photo, bool vit, int requested) {
    if (vit) return 0;
    char value[PROP_VALUE_MAX] = {};
    if (__system_property_get(photo ? "debug.vrpp.depth.photo_cpu" : "debug.vrpp.depth.cpu", value) > 0) return std::clamp(std::atoi(value), 0, 8);
    return std::clamp(requested, 0, 8);
}

std::string cache_path(const void* model, size_t bytes, const std::string& directory, bool photo = false, bool vit = false) {
    if (directory.empty()) return {};
    const auto* data = static_cast<const unsigned char*>(model);
    uint64_t hash = 1469598103934665603ull; // FNV-1a over 8-byte words, then the tail (as RVM's cache name)
    size_t i = 0;
    for (; i + 8 <= bytes; i += 8) {
        uint64_t word;
        std::memcpy(&word, data + i, 8);
        hash = (hash ^ word) * 1099511628211ull;
    }
    for (; i < bytes; ++i) hash = (hash ^ data[i]) * 1099511628211ull;
    char tag[17];
    snprintf(tag, sizeof(tag), "%016llx", static_cast<unsigned long long>(hash));
    // Tuned kernels belong to one memory mode: each mode keeps its own cache.
    return directory + (quest::mnn_uses_vulkan() ? "/mnn_depth_vulkan_fp32_" : "/mnn_depth_fp16_") + tag + "_m" + std::to_string(gpu_mode(photo, vit)) + ".cache";
}

// Changes with every installation: Android loads this library from a directory named anew for
// each install or update, so a recorded audit belongs to one installed build.
std::string build_tag() {
    Dl_info own{};
    const char* path = dladdr(reinterpret_cast<const void*>(&fail), &own) != 0 ? own.dli_fname : nullptr;
    uint64_t hash = 1469598103934665603ull;
    for (const char* c = path ? path : __DATE__ " " __TIME__; *c; ++c) hash = (hash ^ static_cast<unsigned char>(*c)) * 1099511628211ull;
    char tag[17];
    snprintf(tag, sizeof(tag), "%016llx", static_cast<unsigned long long>(hash));
    return tag;
}

/** One thread that works on the CPU while the calling one is busy with the model. Made by the first job, so it has the priority
 * of the thread that gives them. */
class Beside {
public:
    ~Beside() {
        if (!worker_.joinable()) return;
        { std::lock_guard<std::mutex> lock(mutex_); closing_ = true; }
        changed_.notify_all();
        worker_.join();
    }
    template <typename Job> void start(Job job) {
        { std::lock_guard<std::mutex> lock(mutex_); job_ = std::move(job); busy_ = true; }
        if (!worker_.joinable()) worker_ = std::thread([this] { work(); });
        changed_.notify_all();
    }
    void wait() {
        std::unique_lock<std::mutex> lock(mutex_);
        changed_.wait(lock, [this] { return !busy_; });
    }
private:
    void work() {
        std::unique_lock<std::mutex> lock(mutex_);
        for (;;) {
            changed_.wait(lock, [this] { return closing_ || busy_; });
            if (closing_) return;
            lock.unlock();
            job_();
            lock.lock();
            busy_ = false;
            changed_.notify_all();
        }
    }
    std::mutex mutex_;
    std::condition_variable changed_;
    std::function<void()> job_;
    std::thread worker_;
    bool busy_ = false, closing_ = false;
};

struct Depth final {
    std::shared_ptr<MNN::Interpreter> net;
    MNN::Session* session = nullptr;
    MNN::Tensor* src = nullptr;
    MNN::Tensor* out = nullptr;
    std::unique_ptr<MNN::Tensor> src_host, out_host;
    int width = 0, height = 0, gpu_ops = 0;
    std::vector<std::string> host_ops;
    double prepare_ms = 0, last_ms = 0, stabilize_ms = 0;
    double upload_ms = 0, dispatch_ms = 0, readback_ms = 0, cuts_ms = 0;
    std::unique_ptr<quest::DepthStabilizer> stabilizer;
    quest::PictureBars bars; // video only: burned-in letterbox of the model input (GPU stage)
    quest::DepthInputLift lift; // video only: exposure of the model input (GPU stage)
    int lift_enabled = -1;      // -1: not read yet
    float input_gain = 1.f;
    uint64_t frames = 0, cuts = 0;
    std::mutex operation;
    std::mutex post; // Stabilizer state: CPU stage, may overlap the next inference.
    std::atomic<bool> closed{false};
    int grow_forced = -1; // the debug property: -1 not set
    bool photo = false;
    bool vit = false; // DA2 photo graph; the fast photo graph is ZipDepth
    int mode = 0;
    int cpu = 0; // threads of a CPU session (cpu_threads); 0: the GPU
    bool own = false; // Thru3D video model

    /** A graph that is given what it kept of the frames before (r1i..r3i -> r1o..r3o) and told whether that belongs to this
     * scene ([alive]; at 0 it sees the picture alone). Infer stage only, apart from the stabilizer. */
    struct Memory {
        static constexpr int count = 3;
        MNN::Tensor* in[count] = {};
        MNN::Tensor* out[count] = {};
        MNN::Tensor* alive = nullptr;
        std::unique_ptr<MNN::Tensor> host[count], kept_host[count], alive_host;
        std::vector<float> kept_map;
        std::unique_ptr<quest::DepthCuts> cuts;
        bool filled = false; // there is a last frame: [out] holds what is kept of it
        bool on_host = false; // or [host], after a cut that was none
        int scene = 0;       // one more with every scene: stabilize() starts over when it changes, also if frames between were dropped
        uint64_t suspected = 0, kept = 0;
    };
    std::unique_ptr<Memory> memory;
    Beside beside; // for infer_frame, which waits for it: what it uses outlives the job
    int stabilized_scene = -1; // CPU stage

    Depth(const void* model, size_t bytes, const std::string& cache, bool for_photo = false, bool for_vit = false, int threads = 0)
        : photo(for_photo), vit(for_vit) {
        cpu = cpu_threads(photo, vit, threads);
        mode = cpu > 0 ? 0 : gpu_mode(photo, vit);
        const auto started = std::chrono::steady_clock::now();
        net.reset(MNN::Interpreter::createFromBuffer(model, bytes), MNN::Interpreter::destroy);
        require(net != nullptr, "MNN depth model rejected");
        if (!cache.empty() && cpu == 0) net->setCacheFile(cache.c_str());
        MNN::ScheduleConfig config;
        config.type = cpu > 0 ? MNN_FORWARD_CPU : quest::mnn_gpu_backend();
        config.backupType = MNN_FORWARD_CPU; // Only so placement can be audited and rejected.
        config.numThread = cpu > 0 ? cpu : mode;
        MNN::BackendConfig backend;
        // FP16 selected by normalized-depth/disparity and temporal comparison, not raw
        // depth-scale error. Quest 3 384x224: ~19 ms, 0.4 px temporal difference P95
        // at 1080p/50% strength on the short reference sequence (see ZipDepth review).
        backend.precision = quest::mnn_uses_vulkan() && cpu == 0 ? MNN::BackendConfig::Precision_High : MNN::BackendConfig::Precision_Low;
        backend.power = MNN::BackendConfig::Power_High;
        config.backendConfig = &backend;
        // Low-priority queue (see depth_priority): XR frames take precedence over depth.
        // Throughput, frame age and XR pacing are measured together; priority alone
        // does not establish that the 30 Hz target is met.
        vrpp_set_cl_priority(depth_priority(photo));
        // Vulkan: only the photo model yields. On the default queue its 3 s inference held the
        // player at 4-10 of 72 fps on Quest 2; LOW kept 63-71 fps for a 5.4 s inference. Video
        // depth keeps the default queue, where LOW cost depth updates (2026-11-09).
        vrpp_set_vk_priority(photo ? depth_priority(true) : -1);
        session = net->createSession(config);
        vrpp_set_cl_priority(-1);
        vrpp_set_vk_priority(-1);
        require(session != nullptr, "MNN depth GPU session creation failed");
        MNNForwardType main = MNN_FORWARD_CPU;
        net->getSessionInfo(session, MNN::Interpreter::BACKENDS, &main);
        // A CPU session at low precision reports MNN's ARM82 backend, not MNN_FORWARD_CPU.
        require(cpu > 0 || main == config.type, "MNN GPU backend unavailable; refusing CPU depth");
        src = net->getSessionInput(session, "src");
        out = net->getSessionOutput(session, "depth");
        require(src && out && src->channel() == 3 && src->width() > 0 && src->height() > 0, "Depth model I/O differs");
        width = src->width(); height = src->height();
        require(out->width() == width && out->height() == height, "Depth output size differs from its input");
        src_host.reset(new MNN::Tensor(src, MNN::Tensor::CAFFE));
        out_host.reset(new MNN::Tensor(out, MNN::Tensor::CAFFE));
        std::memset(src_host->host<float>(), 0, src_host->size());
        if (!photo) find_memory();
        // A LOW-priority Vulkan photo run is slow on Quest 2 (5 s for the DA2 graph it used to load),
        // and the audit is one more run before the first picture. Placement depends on this library, the model and the device:
        // one passed audit per installed build is recorded beside the program cache.
        // (Auditing the first real inference instead returned a constant map: do not read the
        // output of a callback run on Vulkan.)
        const std::string placed = photo && quest::mnn_uses_vulkan() && !cache.empty() ? cache + "." + build_tag() + ".placed" : "";
        std::ifstream recorded(placed);
        if (cpu == 0 && (placed.empty() || !(recorded >> gpu_ops) || gpu_ops <= 0)) {
            gpu_ops = 0;
            audit();
            if (!placed.empty()) std::ofstream(placed) << gpu_ops;
        }
        if (!cache.empty() && cpu == 0) net->updateCacheFile(session);
        prepare_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - started).count();
    }
    ~Depth() { if (net && session) net->releaseSession(session); }

    void find_memory() {
        const auto& inputs = net->getSessionInputAll(session);
        const auto& outputs = net->getSessionOutputAll(session);
        if (!inputs.count("alive")) return;
        auto found = std::make_unique<Memory>();
        found->alive = inputs.at("alive");
        found->alive_host.reset(new MNN::Tensor(found->alive, MNN::Tensor::CAFFE));
        for (int i = 0; i < Memory::count; ++i) {
            const auto name = "r" + std::to_string(i + 1);
            require(inputs.count(name + "i") && outputs.count(name + "o"), "Depth memory missing");
            found->in[i] = inputs.at(name + "i"); found->out[i] = outputs.at(name + "o");
            require(found->in[i]->shape() == found->out[i]->shape(), "Depth memory size differs");
            found->host[i].reset(new MNN::Tensor(found->in[i], MNN::Tensor::CAFFE));
            found->kept_host[i].reset(new MNN::Tensor(found->in[i], MNN::Tensor::CAFFE));
        }
        found->cuts = std::make_unique<quest::DepthCuts>(width, height);
        memory = std::move(found);
        feed_memory(Keep::none, false);
    }
    enum class Keep { none, last, host };
    /** Every input is written before every run: a session may reuse their storage. */
    void feed_memory(Keep from, bool alive) {
        auto& m = *memory;
        for (int i = 0; i < Memory::count; ++i) {
            if (from == Keep::last && cpu == 0) { m.in[i]->copyFromHostTensor(m.out[i]); continue; } // device to device, as the matting model's
            if (from == Keep::none) std::memset(m.host[i]->host<float>(), 0, m.host[i]->size());
            if (from == Keep::last) m.out[i]->copyToHostTensor(m.host[i].get());
            m.in[i]->copyFromHostTensor(m.host[i].get());
        }
        m.alive_host->host<float>()[0] = alive ? 1.f : 0.f;
        m.alive->copyFromHostTensor(m.alive_host.get());
    }

    void audit() {
        src->copyFromHostTensor(src_host.get());
        const MNN::TensorCallBackWithInfo before = [](const std::vector<MNN::Tensor*>&, const MNN::OperatorInfo*) { return true; };
        const MNN::TensorCallBackWithInfo after = [this](const std::vector<MNN::Tensor*>& outputs, const MNN::OperatorInfo* info) {
            bool host = false;
            for (const auto* tensor : outputs) host |= tensor->host<void>() != nullptr;
            if (host) host_ops.push_back(info->type() + ":" + info->name()); else ++gpu_ops;
            return true;
        };
        require(net->runSessionWithCallBackInfo(session, before, after, true) == MNN::NO_ERROR, "MNN depth audit run failed");
        require(gpu_ops > 0, "MNN depth executed no GPU ops");
        if (!host_ops.empty()) {
            // Every offender at once: each needs its own graph rewrite.
            std::string names;
            for (size_t i = 0; i < host_ops.size() && i < 12; ++i) names += (i ? ", " : "") + host_ops[i];
            throw std::runtime_error("MNN placed " + std::to_string(host_ops.size()) + " depth ops on CPU: " + names);
        }
    }

    /** The picture as the model gets it, in src_host. */
    void stage(const float* rgb, bool video) {
        const size_t plane = static_cast<size_t>(width) * height;
        std::memcpy(src_host->host<float>(), rgb, plane * 3 * sizeof(float));
        if (video) {
            const auto picture = bars.apply(src_host->host<float>(), width, height);
            if (lift_enabled < 0) {
                // Research A/B, off by default: adb shell setprop debug.vrpp.depth.input_lift 1 (see DepthInputLift).
                char value[PROP_VALUE_MAX] = {};
                lift_enabled = __system_property_get("debug.vrpp.depth.input_lift", value) > 0 && value[0] == '1';
            }
            if (lift_enabled) input_gain = lift.apply(src_host->host<float>(), width, height, picture[0], picture[1], picture[2], picture[3]);
        }
    }

    /** src_host -> out_host. */
    void run(std::chrono::steady_clock::time_point start) {
        src->copyFromHostTensor(src_host.get());
        const auto uploaded = std::chrono::steady_clock::now();
        require(net->runSession(session) == MNN::NO_ERROR, "MNN depth inference failed");
        const auto dispatched = std::chrono::steady_clock::now();
        out->copyToHostTensor(out_host.get()); // Blocking read completes the queue.
        const auto finished = std::chrono::steady_clock::now();
        upload_ms = std::chrono::duration<double, std::milli>(uploaded - start).count();
        dispatch_ms = std::chrono::duration<double, std::milli>(dispatched - uploaded).count();
        readback_ms = std::chrono::duration<double, std::milli>(finished - dispatched).count();
    }

    /** One picture by itself: what the graph kept is neither used nor carried on. */
    void infer(const float* rgb) {
        const auto start = std::chrono::steady_clock::now();
        stage(rgb, false);
        if (memory) { feed_memory(Keep::none, false); memory->filled = memory->on_host = false; }
        run(start);
    }

    /** The next frame of a video. [content]: the picture inside a letterboxed input, a width of 0 for all of it. Returns the
     * number of the scene for stabilize(), or -1 where the stabilizer finds the cuts itself. */
    int infer_frame(const float* rgb, bool reset, int frame_step, const std::array<int, 4>& content) {
        const auto start = std::chrono::steady_clock::now();
        stage(rgb, true);
        if (!memory) { run(start); return -1; }
        auto& m = *memory;
        const auto& seen = bars.picture();
        int x0 = seen[0], y0 = seen[1], x1 = x0 + seen[2], y1 = y0 + seen[3];
        const int l = std::max(x0, content[0]), t = std::max(y0, content[1]);
        const int r = std::min(x1, content[0] + content[2]), b = std::min(y1, content[1] + content[3]);
        if (r > l && b > t) { x0 = l; y0 = t; x1 = r; y1 = b; } // as DepthVideoProbe does for the stabilizer
        const bool first = reset || !m.filled;
        if (first) { m.cuts->reset(); ++m.scene; }
        m.cuts->set_content(x0, y0, x1 - x0, y1 - y0);
        // Nearly every frame goes on with its scene: the model runs as if this one did, and the look for a cut beside it costs no
        // time of its own. Only where that looks like one the picture is also run alone.
        bool suspect = false;
        double looked = 0;
        beside.start([&] {
            const auto begun = std::chrono::steady_clock::now();
            suspect = m.cuts->suspect(src_host->host<float>(), frame_step) && !first;
            looked = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - begun).count();
        });
        try {
            feed_memory(first ? Keep::none : m.on_host ? Keep::host : Keep::last, !first);
            run(start);
        } catch (...) { beside.wait(); throw; }
        beside.wait();
        cuts_ms = looked;
        m.on_host = false;
        bool cut = false;
        if (suspect) {
            ++m.suspected;
            const float* map = out_host->host<float>();
            m.kept_map.assign(map, map + static_cast<size_t>(width) * height);
            for (int i = 0; i < Memory::count; ++i) m.out[i]->copyToHostTensor(m.kept_host[i].get()); // the run overwrites both
            feed_memory(Keep::none, false);
            run(std::chrono::steady_clock::now());
            cut = m.cuts->confirm(out_host->host<float>());
            if (!cut) {
                ++m.kept;
                std::copy(m.kept_map.begin(), m.kept_map.end(), out_host->host<float>());
                for (int i = 0; i < Memory::count; ++i) std::swap(m.host[i], m.kept_host[i]);
                m.on_host = true;
            }
        }
        m.filled = true;
        if (cut) ++m.scene;
        m.cuts->settle(cut, out_host->host<float>());
        return m.scene;
    }

    /** rgb: float32 CHW in [0, 1]. near: float32 HxW in [0, 1], 1 = nearest. */
    void process(const float* rgb, float* near, bool reset, int frame_step) {
        require(!photo, "Video processing needs the video depth model");
        const auto started = std::chrono::steady_clock::now();
        const int scene = infer_frame(rgb, reset, frame_step, {});
        const auto& picture = bars.picture();
        stabilize(out_host->host<float>(), rgb, near, reset, frame_step, picture[0], picture[1], picture[2], picture[3], scene);
        last_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - started).count();
    }

    /** GPU stage of the pipelined video path: raw relative inverse depth, HxW. Returns the scene (infer_frame). */
    int infer_raw(const float* rgb, float* raw, bool reset, int frame_step, const std::array<int, 4>& content) {
        require(!photo, "Video processing needs the video depth model");
        const auto started = std::chrono::steady_clock::now();
        const int scene = infer_frame(rgb, reset, frame_step, content);
        std::memcpy(raw, out_host->host<float>(), static_cast<size_t>(width) * height * sizeof(float));
        last_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - started).count();
        return scene;
    }

    /** CPU stage: frames in source order (a skipped frame only counts in frame_step). */
    void stabilize(const float* raw, const float* rgb, float* near, bool reset, int frame_step,
                   int cx, int cy, int cw, int ch, int scene) {
        if (!stabilizer) {
            reset = true;
            stabilizer = std::make_unique<quest::DepthStabilizer>(width, height);
            // Preserve the validated video smoothing rate while replacing the model.
            // Skipped source frames still count, so faster inference does not slow convergence.
            // Debug A/B: adb shell setprop debug.vrpp.depth.stab_speed <speed>.
            float speed = 1.5f;
            char value[PROP_VALUE_MAX] = {};
            if (__system_property_get("debug.vrpp.depth.stab_speed", value) > 0 && std::strtof(value, nullptr) > 0) speed = std::strtof(value, nullptr);
            stabilizer->set_speed(speed);
            char detail[PROP_VALUE_MAX] = {};
            const bool disabled = __system_property_get("debug.vrpp.depth.detail_hold", detail) > 0 && detail[0] == '0';
            stabilizer->set_detail_hold(own && !disabled);
            // A/B: adb shell setprop debug.vrpp.depth.floor 0 stretches every shot of the own model to the whole parallax, as before
            // 2026-12-31, and with it goes the easing of what is far; debug.vrpp.depth.far 0 takes away the easing alone.
            char least[PROP_VALUE_MAX] = {};
            stabilizer->set_floor(!own ? 0.f : __system_property_get("debug.vrpp.depth.floor", least) > 0 ? std::strtof(least, nullptr) : kOwnFloor);
            char far_ease[PROP_VALUE_MAX] = {};
            const bool asked = __system_property_get("debug.vrpp.depth.far", far_ease) > 0;
            // 2: without the exception for wide shots. Only the model with a memory has that one; the single-frame one stays as it was.
            stabilizer->set_far_ease(own && !(asked && far_ease[0] == '0'), memory != nullptr && !(asked && far_ease[0] == '2'));
            // A/B: adb shell setprop debug.vrpp.depth.grow 1 | 0. Otherwise only with the model that has a memory: the two were measured together.
            char grow[PROP_VALUE_MAX] = {};
            if (__system_property_get("debug.vrpp.depth.grow", grow) > 0) grow_forced = grow[0] == '1' ? 1 : 0;
            // A/B of the scene lock (on by default): adb shell setprop debug.vrpp.depth.still_hold 0 restores the
            // frame-to-frame filter; another value is the hold rate (see set_still_hold).
            char hold[PROP_VALUE_MAX] = {};
            if (__system_property_get("debug.vrpp.depth.still_hold", hold) > 0) stabilizer->set_still_hold(std::strtof(hold, nullptr));
            // A/B of carrying the depth history only where the picture shows the movement: carry_gate 0 carries it
            // everywhere as before 2026-12-04; another value is the gray change of a full carry (see kCarryFull).
            char carry[PROP_VALUE_MAX] = {};
            if (__system_property_get("debug.vrpp.depth.carry_gate", carry) > 0) stabilizer->set_carry_full(std::strtof(carry, nullptr));
        }
        stabilizer->set_content(cx, cy, cw, ch);
        stabilizer->set_grow(own && (grow_forced < 0 ? memory != nullptr : grow_forced == 1));
        stabilizer->set_ruler(memory != nullptr);
        if (reset) stabilizer->reset();
        stabilizer->set_cut(scene < 0 ? -1 : !reset && scene != stabilized_scene ? 1 : 0);
        stabilized_scene = scene;
        const auto inferred = std::chrono::steady_clock::now();
        stabilizer->process(raw, rgb, frame_step, near);
        stabilize_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - inferred).count();
        if (stabilizer->last_cut()) ++cuts;
        ++frames;
    }

    void process_crop(const float* rgb, float* near, int x, int y, int cw, int ch) {
        require(x >= 0 && y >= 0 && cw > 0 && ch > 0 && cw <= width && ch <= height &&
                x <= width - cw && y <= height - ch, "Invalid depth content rectangle");
        const auto started = std::chrono::steady_clock::now();
        infer(rgb);
        const auto inferred = std::chrono::steady_clock::now();
        quest::photo_near_map(out_host->host<float>(), width, height, x, y, cw, ch, near);
        stabilize_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - inferred).count();
        ++frames;
        last_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - started).count();
    }
};

std::mutex registry_mutex;
std::vector<std::pair<jlong, std::shared_ptr<Depth>>> registry;
jlong next_handle = 1;

std::shared_ptr<Depth> find(jlong handle) {
    std::lock_guard<std::mutex> guard(registry_mutex);
    for (auto& entry : registry) if (entry.first == handle && !entry.second->closed.load()) return entry.second;
    throw std::runtime_error("Depth runtime closed or unknown handle");
}
float* direct(JNIEnv* env, jobject buffer, size_t floats) {
    require(buffer && env->GetDirectBufferCapacity(buffer) == static_cast<jlong>(floats * sizeof(float)),
            "Depth requires exact-capacity direct ByteBuffers");
    auto* data = static_cast<float*>(env->GetDirectBufferAddress(buffer));
    require(data != nullptr, "Depth direct buffer inaccessible");
    return data;
}
const float* checked_rgb(JNIEnv* env, jobject rgb, size_t plane) {
    const float* input = direct(env, rgb, plane * 3);
    for (size_t p = 0; p < plane * 3; ++p)
        if (!(input[p] >= 0.f && input[p] <= 1.f)) throw std::runtime_error("Depth RGB outside [0,1]");
    return input;
}
// Wall times: dispatch may enqueue work; readback includes its GPU wait.
std::string infer_stages(const Depth& depth) {
    std::ostringstream json;
    json << "\"upload_ms\":" << depth.upload_ms << ",\"dispatch_ms\":" << depth.dispatch_ms << ",\"readback_wait_ms\":" << depth.readback_ms;
    if (depth.memory) json << ",\"cuts_ms\":" << depth.cuts_ms << ",\"suspected\":" << depth.memory->suspected << ",\"kept\":" << depth.memory->kept;
    return json.str();
}
std::string stabilize_stages(const Depth& depth) {
    const auto& timing = depth.stabilizer->last_timing();
    std::ostringstream json;
    json << "\"scene_ms\":" << timing.scene_ms << ",\"band_ms\":" << timing.band_ms
         << ",\"box_ms\":" << timing.box_ms << ",\"motion_ms\":" << timing.motion_ms
         << ",\"blend_ms\":" << timing.blend_ms << ",\"dilation_ms\":" << timing.dilation_ms
         << ",\"detail_ms\":" << timing.detail_ms << ",\"growth_ms\":" << timing.growth_ms;
    return json.str();
}
} // namespace

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_cachePathAsset(JNIEnv* env, jclass, jobject assets, jstring directory, jstring modelAsset) {
    try {
        const auto model = open_model(env, assets, video_asset(env, modelAsset).c_str());
        return env->NewStringUTF(cache_path(AAsset_getBuffer(model.get()), static_cast<size_t>(AAsset_getLength64(model.get())),
                                            text(env, directory)).c_str());
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_createAsset(JNIEnv* env, jclass, jobject assets, jstring directory, jstring modelAsset, jint threads) {
    try {
        const auto path = video_asset(env, modelAsset);
        const auto model = open_model(env, assets, path.c_str());
        const void* data = AAsset_getBuffer(model.get());
        const auto bytes = static_cast<size_t>(AAsset_getLength64(model.get()));
        auto depth = std::make_shared<Depth>(data, bytes, cache_path(data, bytes, text(env, directory)), false, false, threads);
        const bool remembers = path == kMemoryModelAsset || path == kMemoryCpuModelAsset;
        depth->own = remembers || path == kOwnModelAsset || path == kOwnCpuModelAsset;
        require((depth->memory != nullptr) == remembers, "Depth model memory differs from its profile");
        std::lock_guard<std::mutex> guard(registry_mutex);
        const jlong handle = next_handle++;
        registry.emplace_back(handle, std::move(depth));
        return handle;
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_portraitDetail(JNIEnv* env, jclass, jobject assets, jstring model,
                                                               jbyteArray rgb, jint width, jint height) {
    try {
        constexpr int bytes = quest::PortraitDetail::pixels * 3;
        require(rgb && env->GetArrayLength(rgb) == bytes, "Invalid photo dimensions");
        std::vector<uint8_t> image(bytes);
        env->GetByteArrayRegion(rgb, 0, bytes, reinterpret_cast<jbyte*>(image.data()));
        const auto matte = open_model(env, assets, "rvm-mnn/rvm.mnn");
        auto data = quest::PortraitDetail::predict(text(env, model).c_str(), image.data(), width, height,
            AAsset_getBuffer(matte.get()), static_cast<size_t>(AAsset_getLength64(matte.get())));
        auto result = env->NewByteArray(static_cast<jsize>(data.size()));
        if (result) env->SetByteArrayRegion(result, 0, static_cast<jsize>(data.size()), reinterpret_cast<const jbyte*>(data.data()));
        return result;
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

/** Debug A/B of the video input size: a converted video model file instead of the packaged asset. */
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_createFromFile(JNIEnv* env, jclass, jstring modelPath, jstring directory, jint threads) {
    try {
        std::ifstream file(text(env, modelPath), std::ios::binary | std::ios::ate);
        require(file.good(), "Depth model file unreadable");
        std::vector<char> model(static_cast<size_t>(file.tellg()));
        file.seekg(0);
        require(file.read(model.data(), static_cast<std::streamsize>(model.size())).good(), "Depth model file short read");
        auto depth = std::make_shared<Depth>(model.data(), model.size(), cache_path(model.data(), model.size(), text(env, directory)), false, false, threads);
        std::lock_guard<std::mutex> guard(registry_mutex);
        const jlong handle = next_handle++;
        registry.emplace_back(handle, std::move(depth));
        return handle;
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_describe(JNIEnv* env, jclass, jlong handle) {
    try {
        const auto depth = find(handle);
        std::ostringstream json;
        json << "{\"width\":" << depth->width << ",\"height\":" << depth->height << ",\"gpu_mode\":" << depth->mode << ",\"priority\":" << depth_priority(depth->photo) << ",\"prepare_ms\":" << depth->prepare_ms
             << ",\"model\":\"" << (depth->vit ? "DA2 Small" : depth->memory ? "Thru3D with memory" : depth->own ? "Thru3D" : "ZipDepth base") << "\",\"precision\":\"" << (quest::mnn_uses_vulkan() ? "fp32" : "fp16") << "\""
             << ",\"backend\":\"" << (depth->cpu > 0 ? "MNN_CPU" : quest::mnn_uses_vulkan() ? "MNN_Vulkan" : "MNN_OpenCL") << "\",\"cpu_threads\":" << depth->cpu
             << ",\"gpu_ops\":" << depth->gpu_ops << ",\"cpu_fallback_ops\":" << depth->host_ops.size() << '}';
        return env->NewStringUTF(json.str().c_str());
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_createPhotoFast(JNIEnv* env, jclass, jobject assets, jstring directory, jint threads) {
    try {
        const auto model = open_model(env, assets, kPhotoFastModelAsset);
        const void* data = AAsset_getBuffer(model.get());
        const auto bytes = static_cast<size_t>(AAsset_getLength64(model.get()));
        auto depth = std::make_shared<Depth>(data, bytes, cache_path(data, bytes, text(env, directory), true, false), true, false, threads);
        require(depth->width == 512 && depth->height == 512, "Fast photo depth model shape differs");
        std::lock_guard<std::mutex> guard(registry_mutex);
        const jlong handle = next_handle++;
        registry.emplace_back(handle, std::move(depth));
        return handle;
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_createPhoto(JNIEnv* env, jclass, jobject assets, jstring directory) {
    try {
        require(!quest::mnn_uses_vulkan(), "Quality photo depth needs OpenCL");
        const auto model = open_model(env, assets, kPhotoModelAsset);
        const void* data = AAsset_getBuffer(model.get());
        const auto bytes = static_cast<size_t>(AAsset_getLength64(model.get()));
        auto depth = std::make_shared<Depth>(data, bytes, cache_path(data, bytes, text(env, directory), true, true), true, true);
        require(depth->width == 518 && depth->height == 518, "Photo depth model shape differs");
        std::lock_guard<std::mutex> guard(registry_mutex);
        const jlong handle = next_handle++;
        registry.emplace_back(handle, std::move(depth));
        return handle;
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

// Whether the GPU backend is OpenCL: the quality photo model (DA2) runs only there.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_openClAvailable(JNIEnv*, jclass) {
    try { return quest::mnn_uses_vulkan() ? JNI_FALSE : JNI_TRUE; }
    catch (...) { return JNI_FALSE; }
}

// Whether this headset runs the panorama model at all: either GPU backend has its graph.
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_panoramaBackend(JNIEnv* env, jclass) {
    try {
        quest::mnn_gpu_backend();
        return env->NewStringUTF(quest::mnn_uses_vulkan() ? "vulkan" : "opencl");
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

// Whether this headset's panorama graph has its compiled GPU programs in [directory] already. Without them
// the first conversion after install builds them first (Quest 3: about 10 s more), which the menu says.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_panoramaPrepared(JNIEnv* env, jclass, jstring path, jstring directory) {
    try {
        const auto model = read_model(text(env, path));
        const void* data = model.data();
        const auto bytes = model.size();
        std::ifstream cache(cache_path(data, bytes, text(env, directory), true, true), std::ios::binary | std::ios::ate);
        return cache && cache.tellg() > 0 ? JNI_TRUE : JNI_FALSE;
    } catch (...) { return JNI_FALSE; }
}

// The same for a flat photo's graph on the GPU: the fast one (ZipDepth) or the quality one (DA2).
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_photoPrepared(JNIEnv* env, jclass, jobject assets, jstring directory, jboolean fast) {
    try {
        const auto model = open_model(env, assets, fast ? kPhotoFastModelAsset : kPhotoModelAsset);
        const void* data = AAsset_getBuffer(model.get());
        const auto bytes = static_cast<size_t>(AAsset_getLength64(model.get()));
        std::ifstream cache(cache_path(data, bytes, text(env, directory), true, !fast), std::ios::binary | std::ios::ate);
        return cache && cache.tellg() > 0 ? JNI_TRUE : JNI_FALSE;
    } catch (...) { return JNI_FALSE; }
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_createPanorama(JNIEnv* env, jclass, jstring path, jstring directory) {
    try {
        const auto model = read_model(text(env, path));
        const void* data = model.data();
        const auto bytes = model.size();
        auto depth = std::make_shared<Depth>(data, bytes, cache_path(data, bytes, text(env, directory), true, true), true, true);
        require(depth->width == 1036 && depth->height == 518, "Panorama depth model shape differs");
        std::lock_guard<std::mutex> guard(registry_mutex);
        const jlong handle = next_handle++;
        registry.emplace_back(handle, std::move(depth));
        return handle;
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

/** rgb: float32 CHW 1036x518 in [0, 1], the whole panorama. near: float32 1036x518 in [0, 1] (pano_near_map). */
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_processPanorama(JNIEnv* env, jclass, jlong handle, jobject rgb, jobject near) {
    try {
        const auto depth = find(handle);
        require(depth->photo && depth->width == 1036 && depth->height == 518, "Panorama processing needs the panorama model");
        std::unique_lock<std::mutex> guard(depth->operation, std::try_to_lock);
        require(guard.owns_lock(), "Depth runtime busy; no requests queued");
        const size_t plane = static_cast<size_t>(depth->width) * depth->height;
        const float* input = checked_rgb(env, rgb, plane);
        float* output = direct(env, near, plane);
        const auto started = std::chrono::steady_clock::now();
        depth->infer(input);
        const auto inferred = std::chrono::steady_clock::now();
        quest::pano_near_map(depth->out_host->host<float>(), depth->width, depth->height, output);
        ++depth->frames;
        depth->stabilize_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - inferred).count();
        depth->last_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - started).count();
        std::ostringstream json;
        json << "{\"state\":\"" << (depth->closed.load() ? "stale" : "ready") << "\",\"depth_ms\":" << depth->last_ms
             << ",\"normalize_ms\":" << depth->stabilize_ms << ',' << infer_stages(*depth) << '}';
        return env->NewStringUTF(json.str().c_str());
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

/** CPU, any thread: the omnidirectional stereo pair of a panorama. rgba: width x height RGBA8 (one eye's
 * colour, 2:1), near: nw x nh float32 from processPanorama, pair: 2 * width x height RGBA8 (left eye left).
 * Returns the time taken in microseconds. */
extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_panoStereo(JNIEnv* env, jclass, jobject rgba, jint width, jint height,
                                                         jobject near, jint nw, jint nh, jfloat strength, jint eyes, jobject pair) {
    try {
        require(width >= 2 && height >= 2 && width <= 8192 && height <= 4096 && nw >= 2 && nh >= 2 && nw <= 2048 && nh <= 1024,
                "Panorama stereo size invalid");
        const size_t pixels = static_cast<size_t>(width) * height;
        require(rgba && env->GetDirectBufferCapacity(rgba) == static_cast<jlong>(pixels * 4), "Panorama colour buffer size differs");
        require(pair && env->GetDirectBufferCapacity(pair) == static_cast<jlong>(pixels * 8), "Panorama pair buffer size differs");
        const auto* colour = static_cast<const uint32_t*>(env->GetDirectBufferAddress(rgba));
        auto* out = static_cast<uint32_t*>(env->GetDirectBufferAddress(pair));
        require(colour && out, "Panorama buffers inaccessible");
        const float* map = direct(env, near, static_cast<size_t>(nw) * nh);
        const auto started = std::chrono::steady_clock::now();
        quest::pano_ods_pair(colour, width, height, map, nw, nh, strength, out, 0, eyes);
        return std::max<jlong>(1, std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - started).count());
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_panoTileMargin(JNIEnv* env, jclass, jint w, jint h, jint top, jint rows, jfloat strength, jint eyes) {
    try {
        require(w > 0 && w <= 65535 && h > 0 && h <= 65535 && rows > 0 && rows <= 1028 && top >= 0 && top <= h - rows &&
                std::isfinite(strength) && strength >= 0 && strength <= 2, "Invalid panorama tile");
        return quest::pano_tile_margin(w, h, top, rows, strength, eyes);
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_panoTile(JNIEnv* env, jclass, jintArray argb, jint w, jint h, jint x, jint y,
        jint width, jint height, jint margin, jobject near, jfloat strength, jint eyes, jobject rgba) {
    try {
        require(w > 0 && w <= 65535 && h > 0 && h <= 65535 && width > 0 && width <= 1028 && height > 0 && height <= 1028 &&
                x >= 0 && x <= w - width && y >= 0 && y <= h - height && std::isfinite(strength) && strength >= 0 && strength <= 2 &&
                margin == quest::pano_tile_margin(w, h, y, height, strength, eyes), "Invalid panorama tile region");
        const int count = (width + 2 * margin) * height;
        require(argb && env->GetArrayLength(argb) >= count && rgba && env->GetDirectBufferCapacity(rgba) >= 8LL * width * height,
                "Invalid panorama tile buffers");
        auto* out = static_cast<uint32_t*>(env->GetDirectBufferAddress(rgba));
        require(out != nullptr, "No tile output");
        const float* map = direct(env, near, 1036 * 518);
        std::vector<uint32_t> strip(count);
        env->GetIntArrayRegion(argb, 0, count, reinterpret_cast<jint*>(strip.data()));
        if (env->ExceptionCheck()) return;
        // Android getPixels gives straight-alpha ARGB. The transfer file contains RGBA bytes.
        for (auto& p : strip) p = (p & 0xff00ff00u) | ((p & 0xffu) << 16) | ((p >> 16) & 0xffu);
        quest::pano_ods_tile(strip.data(), w, h, x, y, width, height, margin, map, 1036, 518, strength, out, eyes);
    } catch (const std::exception& error) { fail(env, error.what()); }
}

static jstring process_crop(JNIEnv* env, jlong handle, jobject rgb, jobject near,
                            jint x, jint y, jint width, jint height, bool photo) {
    try {
        const auto depth = find(handle);
        require(depth->photo == photo, "Crop processing model type differs");
        std::unique_lock<std::mutex> guard(depth->operation, std::try_to_lock);
        require(guard.owns_lock(), "Depth runtime busy; no requests queued");
        const size_t plane = static_cast<size_t>(depth->width) * depth->height;
        const float* input = direct(env, rgb, plane * 3);
        float* output = direct(env, near, plane);
        for (size_t p = 0; p < plane * 3; ++p)
            if (!(input[p] >= 0.f && input[p] <= 1.f)) throw std::runtime_error("Depth RGB outside [0,1]");
        depth->process_crop(input, output, x, y, width, height);
        std::ostringstream json;
        json << "{\"state\":\"" << (depth->closed.load() ? "stale" : "ready") << "\",\"depth_ms\":" << depth->last_ms
             << ",\"normalize_ms\":" << depth->stabilize_ms << ",\"frames\":" << depth->frames << '}';
        return env->NewStringUTF(json.str().c_str());
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_processPhoto(JNIEnv* env, jclass, jlong handle, jobject rgb, jobject near,
                                                            jint x, jint y, jint width, jint height) {
    return process_crop(env, handle, rgb, near, x, y, width, height, true);
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_processPortrait(JNIEnv* env, jclass, jlong handle, jobject rgb, jobject near,
                                                               jint x, jint y, jint width, jint height) {
    // Reuse content-only normalization, but retain the video model and its low-priority queue.
    // Moving portrait ROIs must not share the full-frame video's temporal depth band.
    return process_crop(env, handle, rgb, near, x, y, width, height, false);
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_process(JNIEnv* env, jclass, jlong handle, jobject rgb, jobject near,
                                                       jboolean reset, jint frameStep) {
    try {
        const auto depth = find(handle);
        std::unique_lock<std::mutex> guard(depth->operation, std::try_to_lock);
        require(guard.owns_lock(), "Depth runtime busy; no requests queued");
        std::lock_guard<std::mutex> post(depth->post);
        const size_t plane = static_cast<size_t>(depth->width) * depth->height;
        const float* input = checked_rgb(env, rgb, plane);
        float* output = direct(env, near, plane);
        depth->process(input, output, reset == JNI_TRUE, frameStep < 1 ? 1 : frameStep);
        std::ostringstream json;
        json << "{\"state\":\"" << (depth->closed.load() ? "stale" : "ready") << "\",\"depth_ms\":" << depth->last_ms
             << ",\"stabilize_ms\":" << depth->stabilize_ms << ",\"frames\":" << depth->frames
             << ",\"stages\":{" << infer_stages(*depth) << ',' << stabilize_stages(*depth) << "},\"cuts\":" << depth->cuts << '}';
        return env->NewStringUTF(json.str().c_str());
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

/** Pipelined video GPU stage: rgb -> raw inverse depth. One call at a time per handle. */
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_infer(JNIEnv* env, jclass, jlong handle, jobject rgb, jobject raw,
                                                     jboolean reset, jint frameStep, jint x, jint y, jint width, jint height) {
    try {
        const auto depth = find(handle);
        std::unique_lock<std::mutex> guard(depth->operation, std::try_to_lock);
        require(guard.owns_lock(), "Depth runtime busy; no requests queued");
        const size_t plane = static_cast<size_t>(depth->width) * depth->height;
        const float* input = checked_rgb(env, rgb, plane);
        const int scene = depth->infer_raw(input, direct(env, raw, plane), reset == JNI_TRUE, frameStep < 1 ? 1 : frameStep, {x, y, width, height});
        const auto& picture = depth->bars.picture();
        std::ostringstream json;
        json << "{\"state\":\"" << (depth->closed.load() ? "stale" : "ready") << "\",\"depth_ms\":" << depth->last_ms
             << ",\"picture\":[" << picture[0] << ',' << picture[1] << ',' << picture[2] << ',' << picture[3] << ']'
             << ",\"input_gain\":" << depth->input_gain << ",\"scene\":" << scene << ",\"stages\":{" << infer_stages(*depth) << "}}";
        return env->NewStringUTF(json.str().c_str());
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

/** Pipelined video CPU stage, in source order; may run while the next frame infers. */
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_stabilize(JNIEnv* env, jclass, jlong handle, jobject raw, jobject rgb, jobject near,
                                                         jboolean reset, jint frameStep, jint x, jint y, jint width, jint height, jint scene) {
    try {
        const auto depth = find(handle);
        require(!depth->photo, "Video processing needs the video depth model");
        std::lock_guard<std::mutex> post(depth->post);
        const size_t plane = static_cast<size_t>(depth->width) * depth->height;
        depth->stabilize(direct(env, raw, plane), direct(env, rgb, plane * 3), direct(env, near, plane),
                         reset == JNI_TRUE, frameStep < 1 ? 1 : frameStep, x, y, width, height, scene);
        std::ostringstream json;
        json << "{\"state\":\"" << (depth->closed.load() ? "stale" : "ready") << "\",\"stabilize_ms\":" << depth->stabilize_ms
             << ",\"shift_x\":" << depth->stabilizer->last_dx() << ",\"shift_y\":" << depth->stabilizer->last_dy()
             << ",\"frames\":" << depth->frames << ",\"stages\":{" << stabilize_stages(*depth) << "},\"cuts\":" << depth->cuts
             << ",\"flat_frames\":" << depth->stabilizer->flat_frames() << '}';
        return env->NewStringUTF(json.str().c_str());
    } catch (const std::exception& error) { fail(env, error.what()); return nullptr; }
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_close(JNIEnv*, jclass, jlong handle) {
    std::shared_ptr<Depth> released; // An in-flight process keeps its own reference.
    std::lock_guard<std::mutex> guard(registry_mutex);
    for (auto it = registry.begin(); it != registry.end(); ++it) if (it->first == handle) {
        released = it->second; released->closed.store(true); registry.erase(it); break;
    }
}

// Video 2D->3D, frames between two maps (depth_motion.h). One object per playback generation, used by
// one thread at a time (DepthVideoProbe publishes in order).
namespace {
struct Motion {
    Motion(int w, int h) : plane(static_cast<size_t>(w) * h), motion(w, h), refit(w, h) {}
    size_t plane;
    quest::DepthMotion motion;
    quest::DepthRefit refit;
};
uint8_t* bytes(JNIEnv* env, jobject buffer, size_t count) {
    require(buffer && env->GetDirectBufferCapacity(buffer) == static_cast<jlong>(count), "Depth motion requires exact-capacity direct ByteBuffers");
    auto* data = static_cast<uint8_t*>(env->GetDirectBufferAddress(buffer));
    require(data != nullptr, "Depth motion buffer inaccessible");
    return data;
}
} // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_motionCreate(JNIEnv* env, jclass, jint width, jint height) {
    try {
        require(width >= 64 && height >= 64 && width <= 1024 && height <= 1024, "Depth motion size out of range");
        return reinterpret_cast<jlong>(new Motion(width, height));
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_motionClose(JNIEnv*, jclass, jlong handle) {
    delete reinterpret_cast<Motion*>(handle);
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_motionGray(JNIEnv* env, jclass, jobject rgb, jobject gray) {
    try {
        const auto plane = static_cast<size_t>(env->GetDirectBufferCapacity(gray));
        quest::DepthMotion::gray(direct(env, rgb, plane * 3), static_cast<int>(plane), bytes(env, gray, plane));
    } catch (const std::exception& error) { fail(env, error.what()); }
}

extern "C" JNIEXPORT jfloat JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_motionMove(JNIEnv* env, jclass, jlong handle, jobject reference, jboolean fresh,
                                                          jobject gray, jobject nearReference, jobject nearOut) {
    try {
        auto* motion = reinterpret_cast<Motion*>(handle);
        require(motion != nullptr, "Depth motion closed");
        if (fresh == JNI_TRUE) motion->motion.reference(bytes(env, reference, motion->plane));
        return motion->motion.move(bytes(env, gray, motion->plane), direct(env, nearReference, motion->plane), direct(env, nearOut, motion->plane));
    } catch (const std::exception& error) { fail(env, error.what()); return 0; }
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_DepthNative_motionRefit(JNIEnv* env, jclass, jlong handle, jobject near, jobject made, jobject shown, jobject nearOut) {
    try {
        auto* motion = reinterpret_cast<Motion*>(handle);
        require(motion != nullptr, "Depth motion closed");
        motion->refit.apply(direct(env, near, motion->plane), bytes(env, made, motion->plane), bytes(env, shown, motion->plane), direct(env, nearOut, motion->plane));
    } catch (const std::exception& error) { fail(env, error.what()); }
}
