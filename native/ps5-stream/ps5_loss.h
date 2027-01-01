#pragma once
#include <algorithm>
#include <atomic>
#include <cstdint>

namespace ps5 {
// How many of the picture's packets did not arrive in time, those that repair a frame included. Every
// packet names its frame and how many that one has. The core's own number leaves out the frames of which
// nothing came, and counts one missing in every frame that is sent without repair packets.
// One thread counts, any may read.
class PacketCount {
    bool open = false;
    uint16_t frame = 0;
    uint32_t units = 0, got = 0;
public:
    std::atomic<uint32_t> sent{0}, lost{0};
    void reset() { open = false; sent = lost = 0; }
    void packet(uint16_t index, uint16_t total) {
        if (!total) return;
        if (open) {
            const int ahead = static_cast<int16_t>(index - frame);
            if (ahead < 0) return;              // too late for its frame, which counted it as lost
            if (!ahead) { ++got; return; }
            // Nothing tells how large a frame was that never came. Its neighbour is the best guess.
            const uint32_t skipped = static_cast<uint32_t>(ahead - 1) * units;
            sent += units + skipped;
            lost += units - std::min(got, units) + skipped;
        }
        open = true;
        frame = index;
        units = total;
        got = 1;
    }
};
}
