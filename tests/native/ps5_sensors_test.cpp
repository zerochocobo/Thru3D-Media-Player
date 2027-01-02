// The sensors of a gamepad through the core's own filter. Build as C++17 together with orientation.c of
// the core, with its include folder.
#include "../../native/ps5-stream/ps5_sensors.h"
#undef NDEBUG
#include <cassert>
#include <iostream>

struct Seen {
    float gyro_x = 0, gyro_y = 0, gyro_z = 0, accel_x = 0, accel_y = 1, accel_z = 0;
    float orient_x = 0, orient_y = 0, orient_z = 0, orient_w = 1;
    float turned() const { return 2 * std::acos(std::min(1.f, std::abs(orient_w))) * 57.29578f; }
};

static Seen play(PadSensors& pad, PadMotion& out, uint32_t& us, int ms, std::array<float, 6> numbers, int asked) {
    for (int t = 0; t < ms; t += 5) pad.put(numbers.data(), us += 5000, asked, out);
    Seen seen;
    out.put(seen);
    return seen;
}

int main() {
    PadSensors pad;
    PadMotion out;
    uint32_t us = 4294900000u; // the clock runs over on the way
    // Flat on a table.
    auto seen = play(pad, out, us, 1000, {0, 0, 0, 0, 1, 0}, 0);
    assert(out.on && seen.turned() < 1 && std::abs(seen.accel_y - 1) < .01f && seen.gyro_x == 0);
    // Leaning to one side by 30 degrees in half a second: turning about Z, and the pull follows.
    for (int i = 1; i <= 100; ++i) {
        const float angle = i * .3f / 57.29578f;
        const float now[] = {0, 0, .3f / 57.29578f / .005f, std::sin(angle), std::cos(angle), 0};
        pad.put(now, us += 5000, 0, out);
    }
    out.put(seen);
    assert(std::abs(seen.turned() - 30) < 2 && std::abs(seen.orient_z) > .2f && std::abs(seen.orient_x) < .03f && std::abs(seen.orient_y) < .03f);
    assert(seen.orient_z * seen.orient_w > 0 && seen.gyro_z > 1 && seen.accel_x > .49f);
    // Turning about the upright axis is kept, there is no pull to correct it.
    PadSensors other;
    PadMotion turned;
    play(other, turned, us, 500, {0, 0, 0, 0, 1, 0}, 0);
    seen = play(other, turned, us, 500, {0, 1, 0, 0, 1, 0}, 0);
    assert(std::abs(seen.turned() - 28.6f) < 2 && seen.orient_y * seen.orient_w > 0);
    // A game asks for a new middle: as it is held now is level from here on.
    seen = play(pad, out, us, 500, {0, 0, 0, .5f, .866f, 0}, 1);
    assert(seen.turned() < 2 && std::abs(seen.accel_x) < .01f && std::abs(seen.accel_y - 1) < .01f);
    // A hard shake stays within what the console can be told, a broken number is left out.
    seen = play(pad, out, us, 5, {80, 0, 0, 20, 1, 0}, 1);
    assert(seen.gyro_x < 30 && seen.gyro_x > 29 && seen.accel_x < 5 && seen.accel_x > 4.9f);
    const float broken[] = {NAN, 0, 0, 0, 1, 0};
    pad.put(broken, us += 5000, 1, out);
    Seen same;
    out.put(same);
    assert(same.gyro_x == seen.gyro_x);
    // Switched off and on again it starts afresh.
    pad.stop();
    seen = play(pad, out, us, 1000, {0, 0, 0, 0, 1, 0}, 1);
    assert(seen.turned() < 1 && std::abs(seen.accel_x) < .01f);
    std::cout << "ps5 sensors passed\n";
}
