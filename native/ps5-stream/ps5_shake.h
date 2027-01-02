#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>

// The vibration of a PS5 game for a gamepad with two motors. The game sends a wave for each grip: 16-bit
// stereo at 3 kHz, ten milliseconds a packet. What a motor should do is how strong the wave is on average,
// not its strongest moment: an engine or a road is a row of short taps, and holding each of them until the
// next look made one long shake at full strength out of it. The mean is on chiaki-ng's scale.
//
// The mean is not what the motors get. Games keep a faint wave going all the time while one walks, which
// the real grips turn into next to nothing. Motors, and a DualSense that plays one, hum at any strength
// above nothing: 10 to 30 of 255 for minutes on end was "very strong" to the player (2027-01-02). So what
// is faint is left out, and what is weak is made weaker. What is strong stays so.
class PadWave {
    std::mutex lock;
    int64_t sum[2]{};
    float moved[2]{};
    float before[2]{};
    int packets = 0;
    int last = 0;
    int heard = 0;
    int64_t at = 0;

    // The grips do not follow what is slower than about 40 Hz, and not at all a wave that stands still.
    static constexpr float kFollow = .923f;

public:
    // How a mean becomes a strength: percent left out, exponent in tenths, percent of the result.
    struct Curve { int quiet = 2, bend = 15, gain = 100; };
    // A motor told less than this would only hum.
    static constexpr int kLeast = 3;
    static int felt(int level, const Curve& curve) {
        const float quiet = curve.quiet / 100.f, part = (level / 255.f - quiet) / (1 - quiet);
        if (part <= 0) return 0;
        const int told = static_cast<int>(std::lround(255 * std::pow(part, curve.bend / 10.f) * curve.gain / 100));
        return told < kLeast ? 0 : std::min(told, 255);
    }

    // Twice the mean of a packet, 0..65535. Noise below this is no vibration.
    static constexpr int kQuiet = 100;
    // Packets come every ten milliseconds. Without one for this long the game has stopped.
    static constexpr int64_t kGapMs = 150;

    // The console's setting for the vibration strength: 1 strong, 2 medium, 3 weak, 0 off.
    static int scaled(int level, int intensity) {
        if (level <= 0 || intensity == 0) return 0;
        const int share = intensity == 2 ? 50 : intensity == 3 ? 33 : 100;
        return std::clamp(level * share / 100, 1, 255);
    }
    static int both(int value, int intensity) {
        return scaled(value >> 8 & 255, intensity) << 8 | scaled(value & 255, intensity);
    }

    void reset() {
        std::lock_guard<std::mutex> guard(lock);
        sum[0] = sum[1] = 0;
        for (int side = 0; side < 2; ++side) moved[side] = before[side] = 0;
        packets = last = heard = 0;
        at = 0;
    }

    void packet(const uint8_t* data, size_t bytes, int64_t now) {
        const int samples = static_cast<int>(bytes / 4);
        if (!samples) return;
        std::lock_guard<std::mutex> guard(lock);
        if (now - at >= kGapMs) for (int side = 0; side < 2; ++side) moved[side] = before[side] = 0;
        float mean[2]{};
        for (int i = 0; i < samples; ++i) for (int side = 0; side < 2; ++side) {
            int16_t value;
            std::memcpy(&value, data + i * 4 + side * 2, 2);
            moved[side] = kFollow * (moved[side] + value - before[side]);
            before[side] = value;
            mean[side] += std::abs(moved[side]);
        }
        for (int side = 0; side < 2; ++side) {
            const auto level = static_cast<int64_t>(mean[side] * 2 / samples);
            if (level > kQuiet) sum[side] += level;
        }
        ++packets;
        at = now;
    }

    // Left grip << 8 | right grip, 0..255 each, over everything that came since the last look.
    // Bits 16 to 23: the stronger mean it was made of, for the record.
    int look(int64_t now, const Curve& curve) {
        std::lock_guard<std::mutex> guard(lock);
        if (packets) {
            int level[2];
            for (int side = 0; side < 2; ++side) {
                level[side] = sum[side] ? static_cast<int>(std::clamp<int64_t>(sum[side] / packets >> 8, 1, 255)) : 0;
                sum[side] = 0;
            }
            packets = 0;
            heard = std::max(level[0], level[1]);
            last = felt(level[0], curve) << 8 | felt(level[1], curve);
        } else if (now - at >= kGapMs) last = heard = 0;
        return heard << 16 | last;
    }
};
