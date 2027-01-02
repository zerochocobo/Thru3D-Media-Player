#pragma once
// Films with 5.1 or 7.1 sound on loudspeakers of the same kind, where Windows has them. The engine's video player
// carries two channels and gives both to every pair of loudspeakers, so the channels travel beside it: what the engine
// carries is a mark that says which moment is due, and each pair's part on the film's bus (pcvr_ears.h) replaces the
// mark by its own two channels. That way pauses, jumps, speed, volume and the distance to the picture stay the engine's.
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace pcvr {
class SpeakerLine {
public:
    static constexpr int kFrames = 1 << 16; // over a second; the engine holds half of one
    static constexpr int kWide = 8, kRow = kWide + 2; // front, middle and bass, back, side; then the mix for two ears
    // Should a mark ever be heard, it is 60 dB down.
    static constexpr float kMark = 1.f / 1024;
private:
    static void smooth(float *place, int count) {
        bool whole = true;
        for (int i = 0; i < count && whole; ++i) whole = std::abs(place[i] - std::round(place[i])) < .03f;
        if (whole) { for (int i = 0; i < count; ++i) place[i] = std::round(place[i]); return; }
        const double start = place[0], step = count > 1 ? (double(place[count - 1]) - start) / (count - 1) : 0;
        for (int i = 0; i < count; ++i) if (std::abs(place[i] - (start + step * i)) > .05) return; // the speed changed in between
        for (int i = 0; i < count; ++i) place[i] = float(start + step * i);
    }
    std::vector<float> ring;
    uint64_t next = 0; // only the writer's
    int rested = 0;
    std::atomic<bool> used{false};
public:
    struct Frame { float left, right; };
    static SpeakerLine &shared() { static SpeakerLine one; return one; }
    SpeakerLine() : ring(size_t(kFrames) * kRow, 0.f) {}

    // rows: kWide of them, each `count` long. mix: what two ears would get; the marks take its place.
    void put(const float *rows, float *mix, int count) {
        rested = 0;
        used = true;
        for (int i = 0; i < count; ++i, ++next) {
            const int at = int(next % kFrames);
            float *to = ring.data() + size_t(at) * kRow;
            for (int channel = 0; channel < kWide; ++channel) to[channel] = rows[size_t(channel) * count + i];
            to[kWide] = mix[2 * i]; to[kWide + 1] = mix[2 * i + 1];
            mix[2 * i] = kMark * (float(at) + .5f) / kFrames;
            mix[2 * i + 1] = kMark;
        }
    }

    // Ordinary sound went to the engine instead. After a while none of it can be a mark any more.
    void rest(int count) { if (used && (rested += count) > 2 * kFrames) used = false; }
    bool in_use() const { return used; }

    // Where each of the frames points to, or -1 for sound that is no mark. The engine may have put the marks at another
    // rate, which leaves them halfway between two moments, and at another volume, which changes both sides of a whole block alike.
    template <class Any> static void find(const Any *from, int count, std::vector<float> &places) {
        places.resize(size_t(count));
        const auto moment = [&](int i) {
            const float right = from[i].right, left = from[i].left;
            return right > 0 && right <= 8 * kMark && left >= 0 && left <= right ? left / right * kFrames - .5f : -1.f;
        };
        const auto follows = [&](int i) { // frame i and the next are two marks in a row
            if (i < 0 || i + 1 >= count) return false;
            const float a = moment(i), b = moment(i + 1);
            if (a < -.9f || b < -.9f || from[i].right != from[i + 1].right) return false;
            float step = b - a;
            if (step < -kFrames / 2) step += kFrames;
            return step > .1f && step < 9.f;
        };
        bool before = false;
        for (int i = 0; i < count; ++i) {
            const bool after = follows(i);
            places[i] = before || after ? std::max(moment(i), 0.f) : -1.f;
            before = after;
        }
        // Between the end of the ring and its start a converted rate makes one frame of nonsense.
        const auto wrapped = [](float place) { return place < 0 ? place + kFrames : std::fmod(place, float(kFrames)); };
        for (int i = 0; i < count; ++i) if (places[i] < 0 && moment(i) >= 0) {
            if (i > 1 && places[i - 1] > kFrames - 20 && places[i - 2] >= 0) places[i] = wrapped(2 * places[i - 1] - places[i - 2]);
            else if (i + 2 < count && places[i + 1] >= 0 && places[i + 1] < 20 && places[i + 2] > places[i + 1]) places[i] = wrapped(2 * places[i + 1] - places[i + 2]);
        }
        // A float knows such a place to a hundredth of a frame, which would be heard as a faint hiss in high notes.
        for (int first = 0; first < count;) {
            if (places[first] < 0) { ++first; continue; }
            int last = first;
            while (last + 1 < count && places[last + 1] > places[last] && places[last + 1] - places[last] < 9) ++last;
            smooth(places.data() + first, last - first + 1);
            first = last + 1;
        }
    }

    // The two channels from `first` on at a place found above.
    Frame take(float place, float volume, int first) const {
        const int at = std::min(int(place), kFrames - 1);
        const float part = place - float(at);
        const float *a = ring.data() + size_t(at) * kRow + first;
        const float *b = part > 1e-3f ? ring.data() + size_t((at + 1) % kFrames) * kRow + first : a;
        return {(a[0] + (b[0] - a[0]) * part) * volume, (a[1] + (b[1] - a[1]) * part) * volume};
    }
    static float volume(float right) { return right / kMark; }
};
} // namespace pcvr
