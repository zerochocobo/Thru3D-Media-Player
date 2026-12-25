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
    static void warm_dolby(), warm_fel();
    bool matrix709 = false;
    bool fel = false, fel_refused = false; // the last picture has both of its layers
    const char *sync_mode() const;
    const char *present(AVFrame *source, uint64_t texture);
};

// A small copy of a picture that still waits for its turn, for the depth and matting models.
// Nothing here waits for the graphics card.
struct PcvrAhead {
    struct Impl;
    Impl *state = nullptr;
    double pts = -1; // of the copy on its way, or of the last one
    bool pending = false, unable = false;
    int width = 0, height = 0, layout = 0;
    PcvrAhead() = default;
    ~PcvrAhead();
    PcvrAhead(const PcvrAhead &) = delete;
    void drop() { pending = false; pts = -1; }
    // Layout: one picture, two side by side, or two on top of each other, which end up side by side.
    bool grab(AVFrame *source, int w, int h, int as);
    int read(uint8_t *out); // 1: copied, 0: not there yet, -1: lost
};
