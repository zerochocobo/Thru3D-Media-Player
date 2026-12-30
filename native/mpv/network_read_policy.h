#pragma once
#include <cstdint>
#include <limits>
#include <string_view>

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

// An http address on another machine, not the headset's own relay.
inline bool other_host(std::string_view address) {
    if (address.rfind("http://", 0) == 0) address.remove_prefix(7);
    else if (address.rfind("https://", 0) == 0) address.remove_prefix(8);
    else return false;
    return address.rfind("127.", 0) != 0 && address.rfind("localhost", 0) != 0 && address.rfind("[::1]", 0) != 0;
}

// Thru3D Media Server (live matting) holds the opening request for up to 30 s and then
// answers 503 while its encoder keeps going; other servers answer 503 at once when all their slots
// are taken. Either way the same request a moment later can succeed, so it is asked once more.
// the same server answers 409 with "Retry-After: 1" when a newer request took the stream's place.
// MPV passes on the status alone, so any 409 is asked once more; one that stands is the answer two seconds later.
// The headset's own relay already retries its upstream and is left alone.
class BusyServerRetry {
    bool tried = false;
public:
    static constexpr int pause_ms = 2000;
    bool take(int http_status, bool loaded, std::string_view address) {
        if (tried || loaded || (http_status != 503 && http_status != 409) || !other_host(address)) return false;
        return tried = true;
    }
};

// A DLNA server answered 206 with the film's size and closed without sending a byte. MPV asked six
// times within 150 ms and gave up; the headset called the film an unknown format. The server is asked again a
// second later and two seconds after that, then the cut itself is the reason.
class CutAnswerRetry {
    int asked = 0;
public:
    // How long to wait before asking again; 0 when the answer stands.
    int pause_ms(bool cut, bool loaded, std::string_view address) {
        return cut && !loaded && asked < 2 && other_host(address) ? 1000 * ++asked : 0;
    }
};

// a 4K MPEG-TS film resumed halfway was located by timestamp bisection: about fifteen
// stream seeks across tens of gigabytes, each a new connection to the drive (about half a second),
// so the 15 s output wait ended while every read still moved the search on. While such seeks keep
// coming before the first picture, the wait restarts from the latest one, within a bound from the load.
class OpeningSeekWait {
    unsigned seeks = 0;
public:
    static constexpr int wait_seconds = 15;
    static constexpr int limit_seconds = 60;
    // A resume or a container index read takes a seek or two; a search takes many.
    static constexpr unsigned minimum = 4;
    void reset() { seeks = 0; }
    bool searching() { return ++seeks >= minimum; }
};

// A cloud film whose bytes came in batches two seconds apart had received about 100 KB when the
// 15 s output wait ended, three opens in a row, each starting over. While the player's relay still counts new
// bytes and next to nothing is buffered, the picture is waiting for the network and the wait restarts, within
// a bound from the load. A film the decoder cannot show fills its buffer instead and still fails after 15 s.
class ArrivingDataWait {
    int64_t received = -1;
public:
    static constexpr int wait_seconds = 15;
    static constexpr int limit_seconds = 60;
    static constexpr double starved_seconds = 2;
    // [bytes] so far, negative when nobody counts them; [buffered] seconds, NaN or negative when unknown.
    bool arriving(int64_t bytes, double buffered) {
        const bool more = received >= 0 && bytes > received;
        if (bytes >= 0) received = bytes;
        return more && !(buffered >= starved_seconds);
    }
};
}
