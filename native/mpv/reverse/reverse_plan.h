#pragma once
// Playing a film backwards: which pictures of a group to decode, in how many passes, and how large and how many of
// them this decoder can show in time. Plain C++, built by the host test too.
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <vector>

namespace quest::reverse {
enum class Codec { h264, hevc, other };

struct Picture {
    int64_t pts = 0;
    bool needed = true; // another picture is, or may be, decoded from it
    int layer = 0;      // HEVC temporal layer
};

// What the picture in `data` is to the others. `prefixed`: units carry a 4-byte length, otherwise start codes.
inline Picture inspect(Codec codec, const uint8_t* data, size_t bytes, bool prefixed) {
    Picture out;
    if (codec == Codec::other || !data) return out;
    const auto slice = [&](size_t at) {
        if (at + 2 > bytes) return false;
        const int head = data[at];
        if (codec == Codec::h264) {
            const int type = head & 31;
            if (type != 1 && type != 5) return false;
            out.needed = (head & 0x60) != 0;
            return true;
        }
        const int type = head >> 1 & 63;
        if (type >= 32) return false;
        out.layer = std::max(0, (data[at + 1] & 7) - 1);
        out.needed = type > 14 || (type & 1) == 1;
        return true;
    };
    if (prefixed) {
        for (size_t at = 0; at + 4 <= bytes;) {
            const size_t length = static_cast<size_t>(data[at]) << 24 | static_cast<size_t>(data[at + 1]) << 16 |
                static_cast<size_t>(data[at + 2]) << 8 | data[at + 3];
            if (!length || length > bytes - at - 4) break;
            if (slice(at + 4)) break;
            at += 4 + length;
        }
    } else {
        const size_t end = std::min<size_t>(bytes, 1 << 16);
        for (size_t at = 0; at + 4 < end; ++at)
            if (data[at] == 0 && data[at + 1] == 0 && data[at + 2] == 1 && slice(at + 3)) break;
    }
    return out;
}

// A picture nothing in its own layer uses may still serve a higher one.
inline void settle(std::vector<Picture>& group) {
    int top = 0;
    for (const auto& picture : group) top = std::max(top, picture.layer);
    for (auto& picture : group) if (picture.layer < top) picture.needed = true;
}

// One pass of the decoder over a group: what it is fed, and which of the results are kept.
struct Pass {
    std::vector<size_t> feed;  // indices into the group, in decoding order
    std::vector<int64_t> show; // ascending
};

// The passes over `group` (decoding order; what follows the group's own pictures is the next keyframe with the
// pictures shown before it), last stretch of the film first. Shown are the pictures of [start, end) up to `from`,
// one in `every`, at most `longest` a pass.
inline std::vector<Pass> plan(const std::vector<Picture>& group, int64_t start, int64_t end, int64_t from, int every, size_t longest) {
    std::vector<Pass> out;
    std::vector<size_t> shown;
    for (size_t i = 0; i < group.size(); ++i)
        if (group[i].pts >= start && group[i].pts < end && group[i].pts <= from) shown.push_back(i);
    if (shown.empty() || every < 1 || longest < 1) return out;
    std::sort(shown.begin(), shown.end(), [&](size_t a, size_t b) { return group[a].pts < group[b].pts; });
    // Thinned out, keep those that are decoded anyway.
    std::vector<size_t> best;
    size_t least = std::numeric_limits<size_t>::max();
    for (size_t phase = 0; phase < static_cast<size_t>(every); ++phase) {
        std::vector<size_t> kept;
        size_t extra = 0;
        for (size_t i = phase; i < shown.size(); i += static_cast<size_t>(every)) { kept.push_back(shown[i]); extra += !group[shown[i]].needed; }
        if (!kept.empty() && extra < least) { least = extra; best = std::move(kept); }
    }
    for (size_t stop = best.size(); stop > 0;) {
        const size_t first = stop > longest ? stop - longest : 0;
        Pass pass;
        std::vector<bool> kept(group.size(), false);
        size_t last = 0;
        for (size_t i = first; i < stop; ++i) { kept[best[i]] = true; last = std::max(last, best[i]); pass.show.push_back(group[best[i]].pts); }
        for (size_t i = 0; i <= last; ++i) if (group[i].needed || kept[i]) pass.feed.push_back(i);
        out.push_back(std::move(pass));
        stop = first;
    }
    return out;
}

inline size_t decoded(const std::vector<Pass>& passes) {
    size_t count = 0;
    for (const auto& pass : passes) count += pass.feed.size();
    return count;
}

// How a film is shown backwards: `size` of its width, one picture in `every`.
struct Gear { double size = 1; int every = 1; };

struct Film {
    int width = 0, height = 0;
    double fps = 30;
    double group_seconds = 2;   // between two keyframes
    double needed = 0.5;        // share of the pictures others are decoded from
    double pixels() const { return static_cast<double>(width) * height; }
};

inline int every_for(double fps, double wanted) { return std::max(1, static_cast<int>(std::lround(fps / wanted))); }

// From the best picture to the least work.
inline std::vector<Gear> gears(const Film& film) {
    std::vector<Gear> out;
    const auto add = [&](double size, int every) {
        for (const auto& gear : out) if (gear.size == size && gear.every == every) return;
        out.push_back({size, every});
    };
    const double fps = film.fps;
    if (film.pixels() <= 4096.0 * 2304.0) {
        add(1, 1); add(1, every_for(fps, 30)); add(0.75, every_for(fps, 30)); add(0.5, every_for(fps, 30));
        add(0.5, every_for(fps, 20)); add(0.5, every_for(fps, 15)); add(0.35, every_for(fps, 15)); add(0.35, every_for(fps, 10));
    } else {
        // VR films: a third of 8K is about what an eye of these headsets shows of it, at the 15 pictures a second
        // the user chose for them (2026-12-26).
        add(0.5, 1); add(0.5, every_for(fps, 30)); add(0.35, every_for(fps, 30)); add(0.35, every_for(fps, 15));
        add(0.35, every_for(fps, 12)); add(0.35, every_for(fps, 10)); add(0.35, every_for(fps, 7.5));
    }
    return out;
}

inline int even(double value) { return std::max(2, static_cast<int>(std::lround(value)) & ~1); }

// Pictures kept in memory: brightness at full and colour at half size, one byte a sample, or two for HDR.
struct Store {
    int width = 0, height = 0;
    size_t slots = 0;
    size_t longest() const { return slots / 2; } // one stretch on its way to the screen, one being decoded
};
inline Store store(const Film& film, const Gear& gear, double bytes, bool deep) {
    Store out;
    out.width = even(film.width * gear.size); out.height = even(film.height * gear.size);
    const double each = out.width * static_cast<double>(out.height) * (deep ? 3.0 : 1.5);
    out.slots = std::clamp<size_t>(static_cast<size_t>(bytes / each), 6, 96);
    return out;
}

// Pictures the decoder has to decode for one second of the film shown backwards.
inline double load(const Film& film, const Gear& gear, size_t longest) {
    const size_t count = std::clamp<size_t>(static_cast<size_t>(std::lround(film.fps * film.group_seconds)), 1, 1200);
    std::vector<Picture> group(count);
    double due = 0;
    for (size_t i = 0; i < count; ++i) {
        due += film.needed;
        group[i].pts = static_cast<int64_t>(i);
        group[i].needed = i == 0 || due >= 1;
        if (due >= 1) due -= 1;
    }
    const auto passes = plan(group, 0, static_cast<int64_t>(count), static_cast<int64_t>(count), gear.every, longest);
    return static_cast<double>(decoded(passes)) * film.fps / static_cast<double>(count);
}

constexpr double kRoom = 1.35; // how much faster than needed the decoder should be on paper

// Pixels a second a headset's decoder takes when fed without a pause, as measured on Quest 3 (2026-12-26): 8K keeps
// both of its pipes busy. Only the first guess; Decoder below watches the real one.
inline double capacity(const Film& film, Codec codec) {
    if (film.pixels() <= 4096.0 * 2304.0) return 1.75e9;
    return codec == Codec::other ? 1.95e9 : 2.85e9;
}

// The first of `all`, from `at` on, that a decoder of `pixels` a second keeps up with; the last if none does.
inline size_t choose(const Film& film, const std::vector<Gear>& all, size_t at, double pixels, double bytes, bool deep) {
    for (size_t i = at; i < all.size(); ++i)
        if (load(film, all[i], store(film, all[i], bytes, deep).longest()) * film.pixels() * kRoom <= pixels) return i;
    return all.empty() ? 0 : all.size() - 1;
}

// When each picture is due. Late pictures push the rest back rather than being skipped: every one kept was paid for.
class Pace {
    int64_t anchor_ns = 0, anchor_pts = 0;
    bool set = false;
public:
    static constexpr int64_t kLate = 14000000;
    int64_t stalled_ns = 0; // since the last take()
    uint64_t late = 0;
    void restart() { set = false; }
    // Nanoseconds to wait before showing `pts` (microseconds, falling).
    int64_t wait(int64_t pts, int64_t now_ns) {
        if (!set) { set = true; anchor_ns = now_ns; anchor_pts = pts; return 0; }
        const int64_t due = anchor_ns + (anchor_pts - pts) * 1000;
        if (due >= now_ns) return due - now_ns;
        if (now_ns - due > kLate) { ++late; stalled_ns += now_ns - due; anchor_ns += now_ns - due; }
        return 0;
    }
    int64_t take() { const int64_t out = stalled_ns; stalled_ns = 0; return out; }
};
} // namespace quest::reverse
