#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <locale>
#include <map>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>
#include "surround_ears.h"

namespace quest::audio {

// One of the player's scenes as the seat hears it: where its speakers and walls are, and how it echoes.
// scene_sound.gd writes the description, one item per line, metres, x to the right and -z ahead:
//   room x0 y0 z0 x1 y1 z1 | open             the walls, or open air over the ground at y = 0
//   seat x y z
//   echo early late low middle high wait orders corner
//        early and late echo against the direct sound (dB), seconds until each band is gone, when the late
//        echo starts (ms), how many walls a reflection may touch, and the pitch above which walls swallow it
//   shelf db | trim db | band low high        treble given back, loudness, what small speakers can play
//   FL|FR|FC|SL|SR|BL|BR gain x y z tx ty tz  a speaker and the point it is aimed at; several share a channel
class SceneRoom {
public:
    static constexpr int kRate = 48000;
    static constexpr double kLongest = 1.5;

    static std::optional<SceneRoom> parse(const std::string& text) {
        SceneRoom room;
        std::istringstream lines(text);
        std::string line;
        bool walls = false, seat = false;
        while (std::getline(lines, line)) {
            std::istringstream words(line);
            words.imbue(std::locale::classic());
            std::string name;
            if (!(words >> name)) continue;
            std::vector<double> v;
            for (double value; words >> value;) { if (!std::isfinite(value) || std::abs(value) > 1e5) return {}; v.push_back(value); }
            if (!words.eof()) return {};
            if (name == "room" && v.size() == 6) { room.low_ = {v[0], v[1], v[2]}; room.high_ = {v[3], v[4], v[5]}; walls = true; }
            else if (name == "open" && v.empty()) { room.open_ = walls = true; }
            else if (name == "seat" && v.size() == 3) { room.seat_ = {v[0], v[1], v[2]}; seat = true; }
            else if (name == "echo" && v.size() == 8) room.echo_ = {v[0], v[1], {v[2], v[3], v[4]}, v[5], static_cast<int>(v[6]), v[7]};
            else if (name == "shelf" && v.size() == 1) room.shelf_ = v[0];
            else if (name == "trim" && v.size() == 1) room.trim_ = v[0];
            else if (name == "band" && v.size() == 2) { room.band_low_ = v[0]; room.band_high_ = v[1]; }
            else if (known(name) && v.size() == 7) room.speakers_[name].push_back({v[0], {v[1], v[2], v[3]}, {v[4], v[5], v[6]}});
            else return {};
        }
        const auto& echo = room.echo_;
        if (!walls || !seat || echo.orders < 0 || echo.orders > 3 || echo.wait < 0 || echo.wait > 500) return {};
        for (const double seconds : echo.decay) if (seconds < 0 || seconds > 10) return {};
        for (const char* name : {"FL", "FR", "FC"}) if (!room.speakers_.count(name)) return {};
        // Reflections only make sense between walls, or above the ground.
        auto inside = [&](const Point& at) {
            for (int axis = 0; axis < 3; ++axis)
                if (room.open_ ? axis == 1 && at[1] < 0 : at[axis] < room.low_[axis] || at[axis] > room.high_[axis]) return false;
            return true;
        };
        if (!inside(room.seat_)) return {};
        for (const auto& [name, group] : room.speakers_)
            for (const auto& speaker : group) if (!inside(speaker.at) || length(minus(speaker.at, room.seat_)) < .1) return {};
        return room;
    }

    // The channels of a track that this scene plays, in the order the ears file has them. The low bass
    // channel is left out, as in the ordinary stereo mix. Nothing for a layout with other speakers.
    std::vector<std::string> heard(const std::vector<std::string>& channels) const {
        std::vector<std::string> result;
        for (const auto& name : channels) {
            if (name == "LFE") continue;
            if (sources(name, channels).empty()) return {};
            result.push_back(name);
        }
        return result;
    }
    int taps() const {
        const double longest = *std::max_element(echo_.decay.begin(), echo_.decay.end());
        return static_cast<int>(kRate * std::clamp(longest * 1.15, 0.12, kLongest));
    }
    // Left ear then right ear for every heard channel, interleaved.
    std::vector<float> ears(const std::vector<std::string>& channels) const {
        const auto names = heard(channels);
        const size_t frames = taps(), width = names.size() * 2;
        std::vector<float> result(frames * width);
        for (size_t at = 0; at < names.size(); ++at) {
            const auto one = response(sources(names[at], channels), names[at]);
            for (size_t frame = 0; frame < frames; ++frame)
                for (size_t ear = 0; ear < 2; ++ear) result[frame * width + at * 2 + ear] = static_cast<float>(one[ear][frame]);
        }
        return result;
    }

private:
    using Point = std::array<double, 3>;
    using Pair = std::array<std::vector<double>, 2>;
    struct Speaker { double gain; Point at, aim; };
    struct Echo { double early = -200, late = -200; std::array<double, 3> decay{}; double wait = 0; int orders = 0; double corner = 4000; };
    Point low_{}, high_{}, seat_{};
    bool open_ = false;
    Echo echo_;
    double shelf_ = 0, trim_ = 0, band_low_ = 0, band_high_ = 0;
    std::map<std::string, std::vector<Speaker>, std::less<>> speakers_;

    static bool known(std::string_view name) {
        for (const char* each : {"FL", "FR", "FC", "SL", "SR", "BL", "BR"}) if (name == each) return true;
        return false;
    }
    std::vector<Speaker> named(std::string_view name) const {
        const auto found = speakers_.find(name);
        return found == speakers_.end() ? std::vector<Speaker>{} : found->second;
    }
    // A film with one pair of surrounds plays it from the side and rear walls alike, as cinemas do.
    std::vector<Speaker> sources(const std::string& name, const std::vector<std::string>& channels) const {
        auto has = [&](const char* each) { return std::find(channels.begin(), channels.end(), each) != channels.end(); };
        auto join = [](std::vector<Speaker> first, const std::vector<Speaker>& second) { first.insert(first.end(), second.begin(), second.end()); return first; };
        if (name == "FL" || name == "FR" || name == "FC") return named(name);
        if (name == "BC") {
            auto rear = join(named("BL"), named("BR"));
            return rear.empty() ? join(named("SL"), named("SR")) : rear;
        }
        if (name != "SL" && name != "SR" && name != "BL" && name != "BR") return {};
        const std::string side = std::string("S") + name[1], back = std::string("B") + name[1];
        if (!has("SL") || !has("BL")) return join(named(side), named(back));
        const auto own = named(name);
        return own.empty() ? named(side) : own;
    }

    static double length(const Point& v) { return std::sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]); }
    static Point minus(const Point& a, const Point& b) { return {a[0] - b[0], a[1] - b[1], a[2] - b[2]}; }

    // The nearest measured direction. The right side mirrors the left.
    static const EarResponse& toward(const Point& v) {
        const double far = length(v), turn = 3.14159265358979323846 / 180;
        const EarResponse* best = nullptr;
        double closest = -2;
        for (const auto& entry : kEarResponses) {
            const double flat = std::cos(entry.height * turn);
            const double match = (std::abs(v[0]) * std::sin(entry.angle * turn) * flat + v[1] * std::sin(entry.height * turn)
                - v[2] * std::cos(entry.angle * turn) * flat) / far;
            if (match > closest) { closest = match; best = &entry; }
        }
        return *best;
    }

    struct Biquad {
        double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
        void run(std::vector<double>& x) const {
            double s1 = 0, s2 = 0;
            for (auto& v : x) { const double y = b0 * v + s1; s1 = b1 * v - a1 * y + s2; s2 = b2 * v - a2 * y; v = y; }
        }
        static Biquad soft(double corner) { // First order.
            const double k = std::tan(3.14159265358979323846 * corner / kRate);
            return {k / (1 + k), k / (1 + k), 0, (k - 1) / (k + 1), 0};
        }
        static Biquad pass(double corner, bool above) {
            const double w = 2 * 3.14159265358979323846 * corner / kRate, c = std::cos(w), alpha = std::sin(w) / std::sqrt(2.0), a0 = 1 + alpha;
            const double edge = above ? (1 + c) / 2 : (1 - c) / 2;
            return {edge / a0, (above ? -2 : 2) * edge / a0, edge / a0, -2 * c / a0, (1 - alpha) / a0};
        }
        static Biquad treble(double db) {
            const double a = std::pow(10, db / 40), w = 2 * 3.14159265358979323846 * 2500 / kRate, c = std::cos(w), q = std::sin(w) * std::sqrt(2 * a);
            const double a0 = a + 1 - (a - 1) * c + q;
            return {a * (a + 1 + (a - 1) * c + q) / a0, -2 * a * (a - 1 + (a + 1) * c) / a0, a * (a + 1 + (a - 1) * c - q) / a0,
                2 * (a - 1 - (a + 1) * c) / a0, (a + 1 - (a - 1) * c - q) / a0};
        }
    };
    static double energy(const Pair& x) {
        double sum = 0;
        for (const auto& ear : x) for (const double v : ear) sum += v * v;
        return sum;
    }

    // One channel heard from the seat. Whatever arrives first is at time zero, so lips stay in step in every scene.
    Pair response(std::vector<Speaker> group, const std::string& name) const {
        const int frames = taps();
        Pair direct{std::vector<double>(frames), std::vector<double>(frames)}, early = direct;
        std::stable_sort(group.begin(), group.end(), [&](const auto& a, const auto& b) { return length(minus(a.at, seat_)) < length(minus(b.at, seat_)); });
        const double near = length(minus(group.front().at, seat_));
        double power = 0;
        for (const auto& speaker : group) power += std::pow(near / length(minus(speaker.at, seat_)), 2);
        power = std::sqrt(power);
        const auto soft = Biquad::soft(echo_.corner);
        const Point size = minus(high_, low_);
        const int orders = open_ ? 1 : echo_.orders;
        for (size_t index = 0; index < group.size(); ++index) {
            const auto& speaker = group[index];
            Point axis = minus(speaker.aim, speaker.at);
            const double reach = std::max(1e-6, length(axis));
            for (auto& part : axis) part /= reach;
            // Neighbouring speakers of one wall play the same thing: a few ms of scatter, the nearest first and
            // the same on both sides, keeps them from hollowing it out.
            static constexpr std::array<double, 6> kScatter{0, .0061, .0097, .0043, .0112, .0079};
            const double scatter = name[0] == 'F' ? 0 : kScatter[index % kScatter.size()];
            for (int x = -orders; x <= orders; ++x) for (int y = -orders; y <= orders; ++y) for (int z = -orders; z <= orders; ++z) {
                const int count = std::abs(x) + std::abs(y) + std::abs(z);
                if (count > orders || (open_ && (x || z || y > 0))) continue;
                const std::array<int, 3> turns{x, y, z};
                Point image, facing;
                for (int each = 0; each < 3; ++each) {
                    const bool odd = turns[each] % 2 != 0;
                    image[each] = open_ ? (odd ? -speaker.at[each] : speaker.at[each])
                        : odd ? 2 * low_[each] + (turns[each] + 1) * size[each] - speaker.at[each] : speaker.at[each] + turns[each] * size[each];
                    facing[each] = odd ? -axis[each] : axis[each];
                }
                const Point way = minus(image, seat_);
                const double far = length(way);
                const double front = -(facing[0] * way[0] + facing[1] * way[1] + facing[2] * way[2]) / far;
                const double gain = speaker.gain * near / far * (.5 + .5 * front) / power * std::pow(.75, count) * kEarScale;
                const int start = static_cast<int>((std::max(0.0, far - near) / 343 + scatter) * kRate);
                if (start >= frames) continue;
                const auto& ear = toward(way);
                for (int side = 0; side < 2; ++side) {
                    const int16_t* measured = (way[0] > 0) == (side == 1) ? ear.near_ear : ear.far_ear;
                    std::vector<double> sound(measured, measured + kEarTaps);
                    for (int bounce = 0; bounce < count; ++bounce) soft.run(sound);
                    auto& into = (count ? early : direct)[side];
                    for (int tap = 0; tap < kEarTaps && start + tap < frames; ++tap) into[start + tap] += sound[tap] * gain;
                }
            }
        }
        const double base = energy(direct), bounced = energy(early);
        auto add = [&](const Pair& echo, double level) {
            for (int side = 0; side < 2; ++side) for (int tap = 0; tap < frames; ++tap) direct[side][tap] += echo[side][tap] * level;
        };
        if (bounced > 0) add(early, std::sqrt(base * std::pow(10, echo_.early / 10) / bounced));
        if (echo_.decay[1] > 0) {
            const Pair late = tail(name, frames);
            add(late, std::sqrt(base * std::pow(10, echo_.late / 10) / energy(late)));
        }
        for (auto& ear : direct) {
            if (shelf_ != 0) Biquad::treble(shelf_).run(ear);
            if (band_low_ > 0) Biquad::pass(band_low_, true).run(ear);
            if (band_high_ > 0) Biquad::soft(band_high_).run(ear);
            const double level = std::pow(10, trim_ / 20);
            const int fade = frames / 8;
            for (int tap = 0; tap < frames; ++tap) ear[tap] *= level * std::min(1.0, static_cast<double>(frames - tap) / fade);
        }
        return direct;
    }

    // The late echo: noise that dies away, faster the higher it is. The same every time for one channel.
    Pair tail(const std::string& name, int frames) const {
        Pair result{std::vector<double>(frames), std::vector<double>(frames)};
        uint64_t state = 0x9e3779b97f4a7c15ull ^ (static_cast<uint64_t>(name[0]) << 40 | static_cast<uint64_t>(name[1]) << 8);
        auto noise = [&] { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return static_cast<double>(static_cast<int64_t>(state)) / 9.3e18; };
        static constexpr std::array<std::array<double, 2>, 3> kBands{{{90, 500}, {500, 3000}, {3000, 12000}}};
        for (int warm = 0; warm < 16; ++warm) noise();
        for (size_t band = 0; band < kBands.size(); ++band) {
            Pair wave{std::vector<double>(frames), std::vector<double>(frames)};
            for (int tap = 0; tap < frames; ++tap) {
                const double one = noise(), two = noise();
                wave[0][tap] = one;
                wave[1][tap] = band ? two : .8 * one + .6 * two; // Both ears hear nearly the same low end.
            }
            const double fall = std::pow(10, -3 / (std::max(.01, echo_.decay[band]) * kRate));
            for (int side = 0; side < 2; ++side) {
                Biquad::pass(kBands[band][0], true).run(wave[side]);
                Biquad::pass(kBands[band][1], false).run(wave[side]);
                double level = 1;
                for (int tap = 0; tap < frames; ++tap, level *= fall) result[side][tap] += wave[side][tap] * level;
            }
        }
        for (auto& ear : result) for (int tap = 0; tap < frames; ++tap)
            ear[tap] *= std::clamp((static_cast<double>(tap) / kRate - echo_.wait / 1000) / (.02 + echo_.wait / 1500), 0.0, 1.0);
        return result;
    }
};
} // namespace quest::audio
