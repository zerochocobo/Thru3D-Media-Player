#pragma once

#include <cmath>
#include <cstdint>

namespace quest {

/**
 * Whether MPV may throw away pictures that come late, while a hardware decoder feeds the eye buffers.
 *
 * Skipping late pictures saves their drawing, which lets a slow GPU keep up with the sound. It saves nothing
 * where the decoder is the slow part: a 66 Mbit/s 4K film decoded at four fifths of its speed fell ever further
 * behind its sound and showed 4.5 of 24 pictures a second, every other decoded one having come too late
 * (AXN2FPZT, 2026-12-24). Staying behind although late pictures are skipped tells the two apart: show them then.
 */
class LateFrames {
public:
    static constexpr double behind_seconds = 0.5, caught_up_seconds = 0.1;
    static constexpr int64_t behind_us = 2000000, caught_up_us = 5000000;

    bool shown() const { return shown_; }
    /** The clock jumped or stands still on purpose: what was seen before says nothing about now. */
    void interrupted() { since_us_ = -1; }
    /** [behind]: how far the picture trails the sound, in seconds. True when the choice changed. */
    bool observe(double behind, int64_t now_us) {
        if (!std::isfinite(behind) || !(shown_ ? behind < caught_up_seconds : behind >= behind_seconds)) {
            since_us_ = -1;
            return false;
        }
        if (since_us_ < 0) since_us_ = now_us;
        if (now_us - since_us_ < (shown_ ? caught_up_us : behind_us)) return false;
        shown_ = !shown_;
        since_us_ = -1;
        return true;
    }
private:
    bool shown_ = false;
    int64_t since_us_ = -1;
};

}  // namespace quest
