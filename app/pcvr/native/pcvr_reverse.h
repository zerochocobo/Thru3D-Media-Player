#pragma once
// Plays a file on this PC or its network backwards, by itself: one thread reads it, one decodes it, and the player's own
// thread asks for the picture that is due. It exists only while the viewer plays backwards; the film's own decoder stands
// still meanwhile. Which pictures of a group are decoded, and how often, is the headsets' plan (reverse_plan.h). Here every
// picture keeps its full size: a graphics card has room for them, so only their number a second goes down.
#include <atomic>
#include <cstdint>
#include <memory>
#include <string>

struct AVFrame;

class PcvrReverse {
public:
    enum Phase { OFF, STARTING, SHOWING, BEGINNING, FAILED }; // as in reverse_playback.gd
    enum Fault { NONE, OPEN, FORMAT, DECODER, SURFACE, READ, MEMORY };
    struct Wish {
        std::wstring path;
        int stream = -1;                // the film's picture track
        int64_t zero = INT64_MIN;       // and the stamp of its first picture, in the track's own time
        int64_t from_us = 0;
        bool playing = true, gpu = true; // gpu: pictures may stay on the graphics card
    };
    struct State {
        std::atomic<int> phase{0}, fault{0}, width{0}, height{0}, millifps{0}, first_ms{0};
        std::atomic<int64_t> position_us{0}, stalled_us{0};
        std::atomic<uint32_t> shown{0};
    };
    struct Picture;
    explicit PcvrReverse(const Wish &wish);
    ~PcvrReverse();
    PcvrReverse(const PcvrReverse &) = delete;
    void play(bool playing);
    void seek(int64_t position_us);
    // The picture to show now, or nothing. It has to be given back before the next one is asked for.
    Picture *due();
    void shown(Picture *picture, bool well);
    const State &state() const;
private:
    struct Core;
    std::unique_ptr<Core> core;
};
