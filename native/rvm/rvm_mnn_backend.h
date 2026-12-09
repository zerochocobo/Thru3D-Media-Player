#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

struct AHardwareBuffer;
namespace MNN { class Interpreter; class Session; class Tensor; }

namespace quest {
struct MnnRvmReport {
    int width = 0, height = 0;
    bool fp16 = true;
    bool vulkan = false;
    int cpu_threads = 0;                 // > 0: the sessions run on this many CPU threads, no GPU
    int gpu_mode = 0;
    int gpu_ops = 0;                     // ops whose outputs live on the OpenCL device
    std::vector<std::string> host_ops;   // any entry rejects the runtime (no CPU fallback)
    double prepare_ms = 0;
    bool cache_loaded = false;
    // Last successful stereo call, wall ms: validate, upload+run (enqueue), Alpha readback, state copy.
    std::array<double, 4> last_phase_ms{};
    uint64_t state_checks = 0, nonfinite_resets = 0; // zero-copy health checks
    int stereo_batch = 1;                // 2: a batch-2 session for both stream-0 eyes exists
};

/** RVM ratio=1 (pha + four recurrent states) on MNN OpenCL. One session per eye and
 * stream; states stay on the device and are copied output->input only after both
 * eyes produced finite Alpha in [0, 1]. Stream 0 drives display; stream 1 is an
 * independent full-eye scout for ROI placement with its own recurrent states.
 * Not thread-safe. */
class MnnRvmBackend final {
public:
    /** stereo_batch 2 also prepares one batch-2 session that runs both display eyes at once
     * (process_*_batched); the per-eye sessions stay available. */
    MnnRvmBackend(const void* model, size_t bytes, int width, int height, bool fp16, const std::string& cache_file,
                  int stereo_batch = 1, int cpu_threads = 0);
    ~MnnRvmBackend();
    MnnRvmBackend(const MnnRvmBackend&) = delete;
    MnnRvmBackend& operator=(const MnnRvmBackend&) = delete;
    static constexpr int kStreams = 2;
    void reset(int eye, int stream = 0);
    /** rgb: float32 CHW in [0, 1]; alpha: float32 HxW. Both eyes or neither advance.
     * reset_first zeroes this stream's states before inference (ROI window change). */
    void process_alpha_stereo(const std::array<const float*, 2>& rgb, const std::array<float*, 2>& alpha,
                              int stream = 0, bool reset_first = false, int eye_count = 2);
    /** Zero-copy: RGBA8 AHardwareBuffers (width x height) in, Alpha as R of RGBA8 out (rounded
     * alpha*255). The GPU never hands pixels to the CPU. Returns false when a periodic state check
     * found nonfinite values; that stream was reset and the Alpha of this call must not be shown. */
    bool process_ahb(const std::array<AHardwareBuffer*, 2>& rgb, const std::array<AHardwareBuffer*, 2>& alpha,
                     int stream = 0, bool reset_first = false, int eye_count = 2);
    /** True when MNN actually reads and writes AHardwareBuffers on this GPU. Some drivers cannot
     * import them into OpenCL (PICO 4 Pro, Android 10, Adreno 650): MNN then only logs an error
     * and process_ahb returns without writing Alpha. One stereo-free inference; resets stream 0. */
    bool zero_copy_self_test();
    /** Batch-2 counterparts of process_alpha_stereo / process_ahb for stream 0, with their own
     * recurrent states. The zero-copy buffers are RGBA8 width x (2 * height): left eye on top. */
    void process_alpha_batched(const std::array<const float*, 2>& rgb, const std::array<float*, 2>& alpha,
                               bool reset_first = false);
    bool process_ahb_batched(AHardwareBuffer* rgb_stacked, AHardwareBuffer* alpha_stacked, bool reset_first = false);
    void reset_batched();
    const MnnRvmReport& report() const { return report_; }
    int width() const { return report_.width; }
    int height() const { return report_.height; }
private:
    struct Eye;
    void audit_placement();
    std::vector<uint8_t> portable_model_;
    std::shared_ptr<MNN::Interpreter> net_;
    std::array<std::array<std::unique_ptr<Eye>, 2>, kStreams> eyes_;
    MnnRvmReport report_;
    std::string cache_file_;
    // Imported AHardwareBuffers keep their CL buffers on these tensors; keyed by buffer.
    std::unordered_map<AHardwareBuffer*, std::unique_ptr<MNN::Tensor>> shared_;
    std::array<uint64_t, kStreams> zero_copy_calls_{};
    std::unique_ptr<Eye> batched_;
    uint64_t batched_calls_ = 0;
    MNN::Tensor* shared(AHardwareBuffer* buffer, const MNN::Tensor* like);
};
} // namespace quest
