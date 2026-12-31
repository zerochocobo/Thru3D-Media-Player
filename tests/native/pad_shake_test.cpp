// Build this file alone as a C++17 host executable.
#include "../../native/pc-stream/pad_shake.h"
#undef NDEBUG
#include <cassert>
#include <iostream>
#include <thread>

int main() {
    PadShake pad;
    assert(pad.look(1000) == 0);
    // It goes on until the game changes it, however often anyone looks.
    pad.set(65535, 0, 1000);
    for (int now = 1000; now < 9000; now += 50) assert(pad.look(now) == 255 << 8);
    pad.set(0, 0, 9000);
    assert(pad.look(9010) == 0);
    // A pulse between two looks is not lost, and the two motors stay apart.
    pad.set(0x4000, 0, 9100);
    pad.set(0, 0x8000, 9110);
    pad.set(0, 0, 9120);
    assert(pad.look(9150) == (0x40 << 8 | 0x80));
    assert(pad.look(9200) == 0);
    // The faintest vibration is not rounded away.
    pad.set(1, 255, 9300);
    assert(pad.look(9300) == (1 << 8 | 1));
    // A game that hangs does not shake the controllers for ever.
    pad.set(65535, 65535, 10000);
    assert(pad.look(10000 + PadShake::LONGEST_MS - 1) == 0xffff);
    assert(pad.look(10000 + PadShake::LONGEST_MS) == 0);
    pad.set(65535, 65535, 80000);
    pad.reset();
    assert(pad.look(80001) == 0);
    // The network thread and the player at once: nothing but whole levels comes out.
    std::thread game([&] { for (int i = 0; i < 200000; ++i) pad.set(i & 1 ? 65535 : 0, i & 1 ? 0 : 65535, 90000); });
    for (int i = 0; i < 200000; ++i) {
        const int now = pad.look(90000);
        assert((now >> 8 == 0 || now >> 8 == 255) && ((now & 255) == 0 || (now & 255) == 255));
    }
    game.join();
    std::cout << "pad shake passed\n";
}
