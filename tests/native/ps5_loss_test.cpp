// Build this file alone as a C++17 host executable.
#include "../../native/ps5-stream/ps5_loss.h"
#undef NDEBUG
#include <cassert>
#include <iostream>

static void frames(ps5::PacketCount& count, int from, int to, int units, int missing = 0) {
    for (int i = from; i < to; ++i)
        for (int u = missing; u < units; ++u) count.packet(static_cast<uint16_t>(i), static_cast<uint16_t>(units));
}

int main() {
    ps5::PacketCount count;
    // A frame is counted once the next one begins. None missing, also when a frame is a single packet.
    frames(count, 1, 101, 1);
    assert(count.sent == 99 && count.lost == 0);
    frames(count, 101, 201, 20);
    assert(count.sent == 100 + 99 * 20 && count.lost == 0);
    // Two of twenty missing in each of ten frames.
    count.reset();
    frames(count, 1, 11, 20, 2);
    frames(count, 11, 12, 20);
    assert(count.sent == 200 && count.lost == 20);
    // Frames 12 to 14 never came; a packet of one of them that still does changes nothing.
    frames(count, 15, 16, 20);
    assert(count.sent == 280 && count.lost == 80);
    count.packet(13, 20);
    frames(count, 16, 17, 20);
    assert(count.sent == 300 && count.lost == 80);
    // The frame number starts over after 65535.
    count.reset();
    frames(count, 65530, 65536 + 10, 4);
    assert(count.sent == 15 * 4 && count.lost == 0);
    // Packets that come twice do not make up for others.
    count.reset();
    for (int i = 0; i < 9; ++i) count.packet(1, 4);
    count.packet(2, 4);
    assert(count.sent == 4 && count.lost == 0);
    count.packet(3, 0);
    assert(count.sent == 4);
    std::cout << "ps5 loss: ok\n";
}
