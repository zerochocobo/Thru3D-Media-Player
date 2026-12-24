// Build with a C++17 host compiler and -I native/mpv: how far the second lens is read, and when a held film goes on.
#undef NDEBUG
#include <cassert>
#include <cstdio>
#include "insv/read_reach.h"
using namespace quest::insv;

int main() {
    constexpr int64_t second = 1000000;
    const ReadAhead shared{20 * second, size_t(256) << 20, true, true}, own{20 * second, size_t(256) << 20, true, false}, local{};
    {   // One file over a network: until MPV reads, no further than the proxy's window reaches.
        Reach reach(shared);
        assert(reach.more(INT64_MIN, 0, 0, false));
        assert(reach.more(499999, 0, 0, false) && !reach.more(500000, 0, 0, false));
        assert(!reach.more(10 * second + 500000, 10 * second, 0, true));
        // From the keyframe before a seek up to it, however far that is.
        assert(reach.more(2 * second, 6 * second, 0, true));
        // MPV has read four seconds: this lens stays beside it, and gets its cushion there.
        reach.beside(14 * second);
        assert(reach.more(14 * second, 10 * second, 0, true) && !reach.more(14 * second + 500000, 10 * second, 0, true));
        assert(reach.more(11 * second, 10 * second, 0, false) && !reach.more(12 * second, 10 * second, 0, false));
        // A seek back: the old place of MPV's reader must not let the lens run.
        reach.moved();
        assert(!reach.more(3 * second, 2 * second, 0, true));
        // MPV cannot say where it reads right after a seek.
        reach.beside(0);
        assert(!reach.more(300 * second + 500000, 300 * second, 0, true) && reach.more(300 * second, 300 * second, 0, true));
    }
    {   // Held for this lens: normally two seconds; never for ever when it may not read that far.
        Reach reach(shared);
        reach.beside(10 * second); // MPV itself has nothing ahead
        assert(!reach.enough(INT64_MIN, 10 * second, 0, true, 60 * second));
        assert(!reach.enough(10 * second + 500000, 10 * second, 0, true, second));
        assert(reach.enough(10 * second + 500000, 10 * second, 0, true, 1500000));
        assert(!reach.enough(10 * second + 400000, 10 * second, 0, true, 60 * second)); // and it is still reading
        assert(reach.enough(12 * second, 10 * second, 0, true, 0));
        assert(reach.enough(10 * second, 10 * second, shared.bytes, true, 0));
        // Whatever is read, a loader that has stopped always lets the film go on in the end.
        for (int64_t read = 0; read <= 30 * second; read += second / 2) for (int64_t loaded = 0; loaded <= 40 * second; loaded += second / 10) {
            reach.beside(read);
            assert(reach.more(loaded, 10 * second, 0, true) || reach.enough(loaded, 10 * second, 0, true, 1500000));
        }
    }
    for (const auto& ahead : {own, local}) { // The camera's other file, or a file on the headset: nothing is shared, as before.
        Reach reach(ahead);
        const int64_t cushion = ahead.us < 2 * second ? ahead.us : 2 * second;
        assert(reach.more(cushion - 1, 0, 0, false) && !reach.more(cushion, 0, 0, false));
        assert(reach.more(ahead.us - 1, 0, 0, true) && !reach.more(ahead.us, 0, 0, true));
        assert(!reach.more(0, 0, ahead.bytes, true));
        assert(!reach.enough(cushion - 1, 0, 0, true, 60 * second) && reach.enough(cushion, 0, 0, true, 0));
    }
    std::puts("insv reach: ok");
    return 0;
}
