#include "../../native/mpv/late_frames.h"
#include <cassert>
#include <iostream>
#include <limits>

using quest::LateFrames;

// Feeds the same distance every 100 ms, as the player's snapshot does.
static int changes(LateFrames& late, double behind, int64_t& now, int64_t for_us) {
    int count = 0;
    for (const int64_t end = now + for_us; now < end; now += 100000) count += late.observe(behind, now);
    return count;
}

int main() {
    int64_t now = 0;
    LateFrames late;
    // A GPU that is the slow part: skipping keeps the picture close, so skipping stays.
    assert(changes(late, 0.03, now, 60000000) == 0 && changes(late, 0.3, now, 60000000) == 0 && !late.shown());
    // A hitch the picture recovers from.
    assert(changes(late, 1.2, now, 1500000) == 0 && changes(late, 0.02, now, 1000000) == 0);
    assert(changes(late, 1.2, now, 1500000) == 0 && !late.shown());
    // AXN2FPZT: 0.18 s further behind every second.
    late = {}; now = 0;
    double behind = 0;
    int64_t changed_at = -1;
    for (; now < 89000000; now += 100000, behind += 0.018) if (late.observe(behind, now)) { assert(changed_at < 0); changed_at = now; }
    assert(late.shown() && changed_at > 4000000 && changed_at < 6000000);
    // A seek brings the picture back to the sound for a moment only.
    late.interrupted();
    behind = 0;
    for (const int64_t end = now + 20000000; now < end; now += 100000, behind += 0.018) assert(!late.observe(behind, now));
    assert(late.shown());
    // The heavy part is over: skipping again, for a GPU that may be the slow part next.
    assert(changes(late, 0.01, now, 6000000) == 1 && !late.shown());
    // Unknown distances (no sound, an unavailable property) count as nothing.
    late = {};
    assert(changes(late, std::numeric_limits<double>::quiet_NaN(), now, 10000000) == 0 && !late.shown());
    // Pauses and seeks in between start the wait over.
    for (int i = 0; i < 10; ++i) { assert(changes(late, 2.0, now, 1500000) == 0); late.interrupted(); }
    assert(!late.shown());
    // Ahead of the sound is not behind it.
    assert(changes(late, -3.0, now, 10000000) == 0 && !late.shown());
    std::cout << "late_frames_test passed\n";
    return 0;
}
