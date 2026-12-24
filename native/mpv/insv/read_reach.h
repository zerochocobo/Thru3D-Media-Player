#pragma once
// How far the second lens is read ahead, and when a film held for it may go on. No Android here: tested on the host.
#include <algorithm>
#include <cstddef>
#include <cstdint>

namespace quest::insv {

// How far the second lens's file is read ahead of its decoder: enough to ride out what MPV's own cache does.
// `shared`: over a network, both lenses from one file. The loopback proxy keeps about 0.7 s of a 180 Mbit/s film for
// its two readers. Within that every byte is fetched once; a lens that has left it has the whole film fetched twice.
struct ReadAhead { int64_t us = 1000000; size_t bytes = 48 << 20; bool network = false, shared = false; };

struct Reach {
    static constexpr int64_t kNobody = INT64_MIN; // MPV's own place is not known
    ReadAhead ahead;
    int64_t leash = kNobody;                      // a shared file: MPV's own reader is about here

    explicit Reach(const ReadAhead& wanted) : ahead(wanted) {}
    // Without this much the film is not started again; read before anything is known of MPV's reader.
    int64_t cushion() const { return std::min<int64_t>(ahead.us, 2000000); }
    int64_t near() const { return ahead.shared ? std::min<int64_t>(ahead.us, 500000) : cushion(); }
    void beside(int64_t us) { leash = us + 500000; }
    void moved() { leash = kNobody; }             // a seek: MPV reads somewhere else now
    // `loaded`: the latest time read; INT64_MIN: nothing yet. `place`: where the film is.
    bool more(int64_t loaded, int64_t place, size_t held, bool begun) const {
        if (held >= ahead.bytes) return false;
        if (loaded == INT64_MIN || loaded - place < near()) return true;
        return loaded - place < (begun ? ahead.us : cushion()) && (!ahead.shared || loaded < leash);
    }
    // The film was held for this lens. Beside MPV's reader it may never get the whole cushion: after a while what it
    // was allowed to read has to do.
    bool enough(int64_t loaded, int64_t place, size_t held, bool begun, int64_t waited_us) const {
        if (held >= ahead.bytes) return true;
        if (loaded == INT64_MIN) return false;
        return loaded - place >= cushion() || (waited_us >= 1500000 && !more(loaded, place, held, begun));
    }
};
} // namespace quest::insv
