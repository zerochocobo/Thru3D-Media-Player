#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>

// The motion sensors of a DualSense, played by a VR controller. X is to its right, Y out of its face,
// Z to the player. Without values the core's own ones stay: a pad lying still on a table.
struct PadMotion {
    // Turning in rad/s, acceleration in g (1 up at rest), and how it lies as x, y, z, w.
    std::array<float, 10> values{};
    bool on = false;

    // The core packs turning and acceleration into 16 bits without looking at the limits, so a hard
    // shake would come out as one the other way.
    static constexpr float kTurn = 29.9f, kPull = 4.99f;

    // Anything but ten sound numbers switches the sensors off.
    void set(const float* from, size_t count) {
        on = false;
        if (!from || count != values.size()) return;
        for (size_t i = 0; i < count; ++i)
            if (!std::isfinite(from[i])) return;
        const float length = std::sqrt(from[6] * from[6] + from[7] * from[7] + from[8] * from[8] + from[9] * from[9]);
        if (length < .5f) return;
        for (size_t i = 0; i < count; ++i)
            values[i] = i < 3 ? std::clamp(from[i], -kTurn, kTurn)
                : i < 6 ? std::clamp(from[i], -kPull, kPull) : from[i] / length;
        on = true;
    }

    template <class State> void put(State& pad) const {
        if (!on) return;
        pad.gyro_x = values[0]; pad.gyro_y = values[1]; pad.gyro_z = values[2];
        pad.accel_x = values[3]; pad.accel_y = values[4]; pad.accel_z = values[5];
        pad.orient_x = values[6]; pad.orient_y = values[7]; pad.orient_z = values[8]; pad.orient_w = values[9];
    }
};

// The console's notes about the pad (light bar, player number) carry a flag when the game takes the way
// the pad is held right now as its new middle, as many do on aiming. chiaki-ng reads both sizes.
inline bool padInfoRecentres(const uint8_t* note, size_t size) {
    return note && ((size == 0x19 && note[12]) || (size == 0x11 && note[4]));
}
