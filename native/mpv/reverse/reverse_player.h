#pragma once
// Plays one local or loopback file backwards onto an Android surface, on its own: a reader, a decoder and a thread
// that shows the pictures. It exists only while the viewer plays backwards; MPV has given the surface up before, and
// takes it back afterwards. See reverse_plan.h for what is decoded.
#include <android/native_window.h>
#include <atomic>
#include <cstdint>
#include <memory>
#include <string>

namespace quest::reverse {
// `starting` again after each seek, until its first picture is on show.
enum class Phase : int { off = 0, starting = 1, showing = 2, beginning = 3, failed = 4 };
enum class Fault : int { none = 0, open = 1, format = 2, decoder = 3, surface = 4, read = 5, memory = 6 };

// The time stamped on each picture is the film's own, this much later: the decoder's times stay positive.
constexpr int64_t kStamp = 100000000;

// How the film's colours are to be drawn: as they are, or an HDR film's as SDR for a surface that has no colours to name.
enum class Tone : int { none = 0, pq = 1, hlg = 2 };

// Read by the player's owner from any thread; outlives the player.
struct State {
    std::atomic<int> phase{0};          // Phase: `beginning` is the film's first picture, reached backwards
    std::atomic<int> fault{0};
    std::atomic<int64_t> position_us{0}; // the picture on show, on MPV's timeline
    std::atomic<uint32_t> shown{0}, late{0}, serial{0};
    std::atomic<int64_t> stalled_us{0};
    std::atomic<int> width{0}, height{0}, millifps{0}, first_ms{0}, gear{0};
};

struct Config {
    std::string path, authorities, proxy;
    int64_t zero_us = 0;     // MPV's demuxer-start-time, taken off every time
    int64_t from_us = 0;
    bool playing = true;
    int data_space = 0;      // HDR: the surface's colour space; 0 leaves it alone
    Tone tone = Tone::none;  // drawn as SDR, the way MPV does it (mpv_source.cpp: mobius 0.6)
    double peak_nits = 0;    // the brightest the film goes, 0 when not known
    double fps = 0;          // the container's, when known
};

class Player {
    struct Core;
    std::unique_ptr<Core> core;
public:
    // Takes over a reference to `window`.
    Player(ANativeWindow* window, const Config& config, State& state);
    ~Player(); // the surface is free again afterwards
    void play(bool playing);
    void seek(int64_t position_us);
};
} // namespace quest::reverse
