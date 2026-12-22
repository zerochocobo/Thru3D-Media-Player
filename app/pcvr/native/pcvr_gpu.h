#pragma once
#include <cstdint>
#include <chrono>
inline int64_t pcvr_ticks() {
    using namespace std::chrono;
    return duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count();
}
struct AVFrame;

// Owned by one playback, used only on Godot's GL thread.
struct PcvrGpu {
    struct Impl;
    Impl *state = nullptr, *spare = nullptr;
    bool single = false;
    int64_t reuse_us = 0, reuse_max_us = 0, busy = 0, switches = 0, drains = 0;
    ~PcvrGpu();
    PcvrGpu() = default;
    PcvrGpu(const PcvrGpu &) = delete;
    static bool supported();
    bool matrix709 = false;
    const char *sync_mode() const;
    const char *present(AVFrame *source, uint64_t texture);
};
