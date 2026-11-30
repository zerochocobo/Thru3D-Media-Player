#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>

namespace quest {

/** Exposure of the video depth model's input. ZipDepth reads a normally exposed picture; a night
 * scene at 5-10 of 255 leaves it guessing, and its guess for a picture that does not change wanders
 * within a second or two (Foundation S01E02: still tiles travel 10 px of disparity in 2 s below
 * luma 10, 3 px above 50; wobble_eval.py). The model is shown the picture with its bright end
 * raised to kTarget; a normally lit shot is untouched (gain 1). Only the model sees the gain; the
 * stabilizer and the display keep the picture as it is.
 *
 * A research switch, off by default. Offline over that segment's 12,996 frames the gain is small:
 * still tiles 5.01 -> 4.79 px on average, the worst 5% 16.7 -> 14.9, shots below luma 8
 * 10.3 -> 8.9, and the share of tiles travelling more than 4 px does not move (0.40); of 429 two
 * second windows 58 improved by more than 1 px and 34 got worse. Not measured on a headset.
 *
 * The gain follows the picture's 99th percentile slowly, so the model's input does not pump with
 * each frame, and moves at once when the level changes by more than kSnap (a cut, lights on).
 * Not thread-safe. */
class DepthInputLift {
public:
    static constexpr float kTarget = 0.75f;  // where the 99th percentile of max(r, g, b) is brought
    static constexpr float kMaxGain = 8.f;   // 8-bit black level noise stays below ~0.15
    static constexpr float kRate = 0.05f;    // per model input
    static constexpr float kSnap = 1.6f;     // level ratio that is a new scene
    static constexpr float kFloor = 0.004f;  // a black frame keeps the gain it had

    void reset() { level_ = 0; }
    float gain() const { return level_ > 0 ? std::clamp(kTarget / level_, 1.f, kMaxGain) : 1.f; }

    /** rgb: float CHW in [0, 1], w x h; multiplied in place. The level is measured inside the
     * picture rectangle (bars excluded; an empty rectangle is the whole input). Returns the gain. */
    float apply(float* rgb, int w, int h, int cx = 0, int cy = 0, int cw = 0, int ch = 0) {
        const size_t n = static_cast<size_t>(w) * h;
        if (cw <= 0 || ch <= 0 || cx < 0 || cy < 0 || cx + cw > w || cy + ch > h) { cx = 0; cy = 0; cw = w; ch = h; }
        unsigned bins[256] = {};
        for (int y = cy; y < cy + ch; ++y) for (int x = cx; x < cx + cw; ++x) {
            const size_t p = static_cast<size_t>(y) * w + x;
            const float v = std::max(rgb[p], std::max(rgb[n + p], rgb[2 * n + p]));
            ++bins[std::clamp(static_cast<int>(v * 255.f + 0.5f), 0, 255)];
        }
        unsigned left = static_cast<unsigned>(static_cast<size_t>(cw) * ch / 100);
        int top = 255;
        while (top > 0 && bins[top] <= left) left -= bins[top--];
        const float peak = top / 255.f;
        if (peak >= kFloor) {
            if (level_ <= 0 || peak > level_ * kSnap || peak * kSnap < level_) level_ = peak;
            else level_ += (peak - level_) * kRate;
        }
        const float g = gain();
        if (g > 1.f) for (size_t p = 0; p < n * 3; ++p) rgb[p] = std::min(1.f, rgb[p] * g);
        return g;
    }

private:
    float level_ = 0; // slow 99th percentile (0: none yet)
};

} // namespace quest
