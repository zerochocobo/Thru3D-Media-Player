#pragma once
#include <cstdint>
#include <limits>

namespace quest {
// A normal head/index round trip does not qualify. Eight alternating stream seeks
// are only a reason to inspect the MP4 index, never to
// change the read policy without that structural confirmation.
class NetworkSeekPattern {
    bool previous_forward = false;
    unsigned turns = 0;
public:
    bool observe(uint64_t from, uint64_t to) {
        if (from > static_cast<uint64_t>(std::numeric_limits<int64_t>::max()) ||
            to > static_cast<uint64_t>(std::numeric_limits<int64_t>::max()) || from == to) {
            turns = 0; return false;
        }
        const bool forward = from < to;
        const bool reverse = turns && forward != previous_forward;
        turns = reverse ? turns + 1 : 1;
        previous_forward = forward;
        return turns >= 8;
    }
};

// An MP4 with its whole audio track ahead of the video is read in file order, so no video
// reaches the decoder until the audio is in. 95 MB of audio ahead of 8K video over
// 2.4 GHz Wi-Fi (about 4 MB/s) outlasted the 15 s output wait while the buffered audio was
// still growing. Growth means the read is still moving toward the video: each one restarts
// the wait, within a bound from the load.
class LeadingAudioWait {
    double cached = -1;
public:
    static constexpr int wait_seconds = 15;
    static constexpr int limit_seconds = 120;
    bool grew(double seconds) {
        if (!(seconds >= 0) || seconds > 1e9) return false; // NaN and nonsense count as no growth
        const bool more = cached >= 0 && seconds > cached;
        cached = seconds;
        return more;
    }
    template<class Time, class Duration>
    static Time extended(Time deadline, Time now, Time limit, Duration wait) {
        const Time next = now + wait < limit ? now + wait : limit;
        return next > deadline ? next : deadline;
    }
};
}
