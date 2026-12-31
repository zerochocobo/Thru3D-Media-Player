// Build this file alone as a C++17 host executable.
#include "../../native/ps5-stream/ps5_motion.h"
#undef NDEBUG
#include <cassert>
#include <iostream>
#include <limits>

struct Pad {
    float gyro_x = 0, gyro_y = 0, gyro_z = 0, accel_x = 0, accel_y = 1, accel_z = 0;
    float orient_x = 0, orient_y = 0, orient_z = 0, orient_w = 1;
};

int main() {
    PadMotion motion;
    Pad pad;
    motion.put(pad);
    assert(pad.accel_y == 1 && pad.gyro_x == 0 && pad.orient_w == 1); // off: the core's own values stay
    // A hard shake stays at the limit. Past it the core's 16 bits would turn it around.
    const float hard[] = {50, -50, 1, 9, -9, .5f, 0, 0, 0, 2};
    motion.set(hard, 10);
    motion.put(pad);
    for (float v : {pad.gyro_x, -pad.gyro_y}) {
        assert(v > 29 && v < 30);
        assert(static_cast<int>(0xffff * (v + 30) / 60) < 0x10000);
    }
    assert(pad.accel_x > 4.9f && pad.accel_x < 5 && pad.accel_y < -4.9f && pad.accel_y > -5);
    assert(pad.gyro_z == 1 && pad.accel_z == .5f && pad.orient_w == 1);
    // Broken numbers and a wrong count switch the sensors off instead of reaching the console.
    float broken[] = {0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
    motion.set(broken, 10);
    assert(motion.on);
    broken[4] = std::numeric_limits<float>::quiet_NaN();
    motion.set(broken, 10);
    assert(!motion.on);
    motion.set(hard, 10);
    motion.set(hard, 0);
    assert(!motion.on);
    motion.set(nullptr, 10);
    assert(!motion.on);
    const float lost[] = {0, 0, 0, 0, 1, 0, 0, 0, 0, 0};
    motion.set(lost, 10);
    assert(!motion.on);

    uint8_t note[0x19]{};
    assert(!padInfoRecentres(note, 0x19) && !padInfoRecentres(note, 0x11));
    note[12] = 1;
    assert(padInfoRecentres(note, 0x19) && !padInfoRecentres(note, 0x11));
    note[12] = 0; note[4] = 1;
    assert(!padInfoRecentres(note, 0x19) && padInfoRecentres(note, 0x11));
    assert(!padInfoRecentres(note, 5) && !padInfoRecentres(nullptr, 0x19));
    std::cout << "ps5 motion tests passed\n";
}
