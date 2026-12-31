#pragma once
#include <algorithm>
#include <atomic>
#include <cstdint>

// The vibration a game on the computer asks of its gamepad, as heavy motor << 8 | light motor, 0..255
// each. The network thread sets it and the player looks at it a few times a second, so a pulse that
// begins and ends between two looks is kept for the next one.
class PadShake {
    std::atomic<int> strongest{0}, latest{0};
    std::atomic<int64_t> changed{0};
    // The motors arrive as 0..65535. The faintest one is still a vibration.
    static int level(unsigned value) { return value ? std::max(1u, value >> 8) : 0; }
public:
    // A game that hangs never switches its motors off.
    static constexpr int64_t LONGEST_MS = 60000;

    void reset() { strongest = latest = 0; }

    void set(unsigned heavy, unsigned light, int64_t now) {
        const int left = level(heavy), right = level(light);
        changed = now;
        latest = left << 8 | right;
        int seen = strongest.load(), next;
        do next = std::max(seen >> 8, left) << 8 | std::max(seen & 255, right);
        while (!strongest.compare_exchange_weak(seen, next));
    }

    int look(int64_t now) {
        const int peak = strongest.exchange(0);
        const int still = now - changed < LONGEST_MS ? latest.load() : 0;
        return std::max(peak >> 8, still >> 8) << 8 | std::max(peak & 255, still & 255);
    }
};
