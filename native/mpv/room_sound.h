#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <iterator>
#include <memory>
#include <mutex>
#include <string>
#include <vector>
#include "scene_sound.h"
#include "surround_ears_people.h"

namespace quest::audio {

// How the viewer's head is turned against the picture: the rotation that takes a direction beside the picture
// (x right, y up, -z towards it) to the same direction beside the head. One number, so that the sound callback
// never sees half of a new one.
class HeadTurn {
public:
    using Turn = std::array<float, 4>; // x y z w
    void set(float x, float y, float z, float w) {
        const float size = std::sqrt(x * x + y * y + z * z + w * w);
        if (!std::isfinite(size) || size < .5f) return;
        uint64_t packed = 0;
        for (const float part : {x, y, z, w})
            packed = packed << 16 | static_cast<uint16_t>(static_cast<int16_t>(std::lround(part / size * 32767)));
        packed_.store(packed, std::memory_order_relaxed);
    }
    Turn get() const {
        const uint64_t packed = packed_.load(std::memory_order_relaxed);
        if (!packed) return {0, 0, 0, 1};
        Turn turn;
        for (int each = 0; each < 4; ++each) turn[each] = static_cast<int16_t>(packed >> (48 - 16 * each)) / 32767.f;
        return turn;
    }
private:
    std::atomic<uint64_t> packed_{0};
};

// 512 complex values at a time, real and imaginary parts apart.
struct Spectrum {
    static constexpr int kSize = 512, kHalf = kSize / 2 + 1;
    alignas(16) float re[kSize], im[kSize];
    void transform() {
        static const auto waves = [] {
            std::array<std::array<float, kSize / 2>, 2> table;
            for (int at = 0; at < kSize / 2; ++at) {
                table[0][at] = static_cast<float>(std::cos(2 * 3.14159265358979323846 * at / kSize));
                table[1][at] = static_cast<float>(-std::sin(2 * 3.14159265358979323846 * at / kSize));
            }
            return table;
        }();
        alignas(16) float other_re[kSize], other_im[kSize];
        float *from_re = re, *from_im = im, *to_re = other_re, *to_im = other_im;
        for (int half = kSize / 2, run = 1; half; half /= 2, run *= 2) {
            for (int part = 0; part < half; ++part) {
                const float cos = waves[0][part * run], sin = waves[1][part * run];
                const float *a_re = from_re + run * part, *a_im = from_im + run * part;
                const float *b_re = a_re + run * half, *b_im = a_im + run * half;
                float *sum_re = to_re + 2 * run * part, *sum_im = to_im + 2 * run * part;
                float *rest_re = sum_re + run, *rest_im = sum_im + run;
                for (int at = 0; at < run; ++at) {
                    const float d_re = a_re[at] - b_re[at], d_im = a_im[at] - b_im[at];
                    sum_re[at] = a_re[at] + b_re[at]; sum_im[at] = a_im[at] + b_im[at];
                    rest_re[at] = d_re * cos - d_im * sin; rest_im[at] = d_re * sin + d_im * cos;
                }
            }
            std::swap(from_re, to_re); std::swap(from_im, to_im);
        }
        if (from_re != re) { std::copy_n(from_re, kSize, re); std::copy_n(from_im, kSize, im); }
    }
};

// The measured ear responses, read at any direction. Between measurements the four nearest are mixed with their
// arrival times lined up (a round head's, which every measurement is close to) and the time put back afterwards;
// mixed as they are, two arrivals a few samples apart would cancel the high notes. A measured direction comes
// out exactly as it was measured.
// The ordinary ears are a dummy head's. How big a head is says little more than how far to the side a sound is;
// front, back and height come from the shape of the outer ear, which differs from one person to the next. So the
// other maps are other people's.
class EarMap {
public:
    using Direction = std::array<float, 3>;
    struct Filter { alignas(16) float re[2][Spectrum::kHalf], im[2][Spectrum::kHalf]; }; // left ear, right ear

    static constexpr int kPeople = static_cast<int>(std::size(kPersonEars)), kEveryone = 1 + kPeople; // The ordinary ears come first.
    static const EarMap& get(int whose = 0) {
        static const EarMap ordinary;
        if (whose < 1 || whose > kPeople) return ordinary;
        static std::array<std::once_flag, kPeople> once;
        static std::array<std::unique_ptr<const EarMap>, kPeople> people;
        std::call_once(once[whose - 1], [&] { people[whose - 1].reset(new EarMap(&kPersonEars[whose - 1])); });
        return *people[whose - 1];
    }
    // The ears every room plays for. The callback picks a new one up in its next block; choosing works it out
    // first, which takes a while, so not on a thread that draws.
    static void choose(int whose) { chosen().store(&get(whose), std::memory_order_release); }
    static const EarMap& now() { const auto* map = chosen().load(std::memory_order_acquire); return map ? *map : get(); }

    void aim(const Direction& to, float gain, Filter& into) const {
        const float side = std::clamp(to[0], -1.f, 1.f);
        const double height = std::asin(std::clamp(to[1], -1.f, 1.f)) * kDegrees, angle = std::atan2(std::abs(side), -to[2]) * kDegrees;
        size_t above = 1;
        while (above + 1 < rings_.size() && rings_[above].height < height) ++above;
        const auto &low = rings_[above - 1], &high = rings_[above];
        const double up = std::clamp((height - low.height) / (high.height - low.height), 0.0, 1.0);
        std::array<std::pair<int, float>, 4> mix;
        size_t count = 0;
        for (const auto& [ring, share] : {std::pair{&low, 1 - up}, std::pair{&high, up}}) {
            if (share <= 0) continue;
            size_t next = 0;
            while (next + 1 < ring->places.size() && ring->places[next].angle < angle) ++next;
            const size_t last = next ? next - 1 : 0;
            const double span = ring->places[next].angle - ring->places[last].angle;
            const double on = span > 0 ? std::clamp((angle - ring->places[last].angle) / span, 0.0, 1.0) : 1;
            if (on < 1) mix[count++] = {ring->places[last].index, static_cast<float>(share * (1 - on))};
            if (on > 0) mix[count++] = {ring->places[next].index, static_cast<float>(share * on)};
        }
        for (int ear = 0; ear < 2; ++ear) {
            const bool near = (side > 0) == (ear == 1);
            float *re = into.re[ear], *im = into.im[ear];
            std::fill_n(re, Spectrum::kHalf, 0.f); std::fill_n(im, Spectrum::kHalf, 0.f);
            for (size_t each = 0; each < count; ++each) {
                const auto& one = ears_[mix[each].first * 2 + (near ? 0 : 1)];
                const float share = mix[each].second * gain;
                for (int at = 0; at < Spectrum::kHalf; ++at) { re[at] += one.re[at] * share; im[at] += one.im[at] * share; }
            }
            shift(re, im, -arrival(near ? std::abs(side) : -std::abs(side)) * size_);
        }
    }

private:
    static constexpr double kDegrees = 180 / 3.14159265358979323846;
    struct Ear { alignas(16) float re[Spectrum::kHalf], im[Spectrum::kHalf]; };
    struct Place { int angle, index; };
    struct Ring { int height; std::vector<Place> places; };
    std::vector<Ring> rings_;
    std::vector<Ear> ears_; // Near then far, their arrivals lined up.
    const double size_; // Of the round head that has their arrival times.

    static std::atomic<const EarMap*>& chosen() { static std::atomic<const EarMap*> map{nullptr}; return map; }
    // The dummy head turns low notes upside down and higher ones not. A person's ears have to do the same, or the low
    // bass channel, which is made to join the dummy's, would not add up with the bass in the other channels.
    static void joined(const PersonEars& person, const int16_t (&taps)[kPersonTaps], Spectrum& sound) {
        constexpr double kCorner = 175, kLater = 29; // What fits the dummy's timing best up to 1500 Hz.
        constexpr int kStart = static_cast<int>(kLater), kLong = kEarTaps - kStart - 26, kFade = 24; // Room for the way round the head.
        const double turn = std::tan(kQuarter * 2 * kCorner / 48000), share = (1 - turn) / (1 + turn);
        double before = 0, last = 0;
        for (int at = 0; at < kLong; ++at) {
            const double value = at < kPersonTaps ? taps[at] * double(person.scale) : 0;
            last = share * (value + last) - before; before = value;
            sound.re[kStart + at] = static_cast<float>(last * (at < kLong - kFade ? 1 : .5 + .5 * std::cos(kQuarter * 2 * (at - kLong + kFade) / kFade)));
        }
        sound.transform();
    }

    // Samples between a sound's arrival at the ear and at the middle of the head. Half widths that fit the
    // measured pair best: the far side is the longer way round.
    static double arrival(double towards_ear) {
        const double angle = std::acos(std::clamp(towards_ear, -1.0, 1.0));
        return angle < kQuarter ? -.0825 / 343 * 48000 * towards_ear : .095 / 343 * 48000 * (angle - kQuarter);
    }
    static constexpr double kQuarter = 3.14159265358979323846 / 2;
    // Earlier by so many samples.
    static void shift(float* re, float* im, double samples) {
        const double step = 2 * 3.14159265358979323846 * samples / Spectrum::kSize, cos = std::cos(step), sin = std::sin(step);
        double c = 1, s = 0;
        for (int at = 0; at < Spectrum::kHalf; ++at) {
            const float r = re[at], i = im[at];
            re[at] = static_cast<float>(r * c - i * s); im[at] = static_cast<float>(r * s + i * c);
            const double next = c * cos - s * sin; s = c * sin + s * cos; c = next;
        }
    }
    explicit EarMap(const PersonEars* person = nullptr) : size_(person ? person->size : 1) {
        int index = 0;
        for (const auto& entry : kEarResponses) {
            auto ring = std::find_if(rings_.begin(), rings_.end(), [&](const auto& each) { return each.height == entry.height; });
            if (ring == rings_.end()) ring = rings_.insert(rings_.end(), Ring{entry.height, {}});
            const double side = std::sin(entry.angle / kDegrees) * std::cos(entry.height / kDegrees);
            for (int far = 0; far < 2; ++far) {
                auto& ear = ears_.emplace_back();
                Spectrum sound{};
                if (person) joined(*person, person->taps[index][far], sound);
                else {
                    const auto& taps = far ? entry.far_ear : entry.near_ear;
                    for (int tap = 0; tap < kEarTaps; ++tap) sound.re[tap] = taps[tap] * kEarScale;
                    sound.transform();
                }
                std::copy_n(sound.re, Spectrum::kHalf, ear.re); std::copy_n(sound.im, Spectrum::kHalf, ear.im);
                if (!person) shift(ear.re, ear.im, arrival(far ? -side : side));
            }
            ring->places.push_back({entry.angle, index++});
        }
        std::sort(rings_.begin(), rings_.end(), [](const auto& a, const auto& b) { return a.height < b.height; });
        for (auto& ring : rings_) std::sort(ring.places.begin(), ring.places.end(), [](const auto& a, const auto& b) { return a.angle < b.angle; });
    }
};

// Keeps stereo under the ceiling the stereo mix has always had. Looks ahead, so nothing is cut off square.
// Low bass comes on its own and makes way: it gets what the rest leaves free, so that a rumble does not turn
// the voices down. Only when the rest is loud itself do both give in.
class PeakGuard {
public:
    static constexpr int kAhead = 128;
    static constexpr float kCeiling = .86f, kBassRoom = .3f;
    void reset() {
        std::fill(std::begin(held_), std::end(held_), 0.f); std::fill(std::begin(held_bass_), std::end(held_bass_), 0.f);
        limit_ = gain_ = bass_limit_ = bass_gain_ = 1;
    }
    void run(float* sound, const float* bass = nullptr) { // kAhead frames in, the kAhead before them out.
        float peak = 0;
        for (int at = 0; at < kAhead * 2; ++at) peak = std::max(peak, std::abs(sound[at]));
        float ramp[kAhead]{};
        if (bass) {
            float deep = 0;
            for (int at = 0; at < kAhead; ++at) deep = std::max(deep, std::abs(bass[at]));
            const float room = std::max(kBassRoom, kCeiling - peak), limit = deep > room ? room / deep : 1;
            const float next = std::min({bass_limit_, limit, bass_gain_ + 1.f / 150}); // Back within 0.4 s: slower than the waves themselves.
            for (int at = 0; at < kAhead; ++at) {
                ramp[at] = held_bass_[at] * (bass_gain_ + (next - bass_gain_) * at / kAhead);
                held_bass_[at] = bass[at];
            }
            bass_limit_ = limit; bass_gain_ = next; peak += deep * limit;
        }
        const float limit = peak > kCeiling ? kCeiling / peak : 1;
        const float next = std::min({limit_, limit, gain_ + 1.f / 30}); // Back to full within 80 ms.
        for (int at = 0; at < kAhead; ++at) {
            const float gain = gain_ + (next - gain_) * at / kAhead;
            for (int ear = 0; ear < 2; ++ear) {
                const float fresh = sound[at * 2 + ear];
                sound[at * 2 + ear] = (held_[at * 2 + ear] + ramp[at]) * gain;
                held_[at * 2 + ear] = fresh;
            }
        }
        limit_ = limit; gain_ = next;
    }
private:
    float held_[kAhead * 2]{}, held_bass_[kAhead]{}, limit_ = 1, gain_ = 1, bass_limit_ = 1, bass_gain_ = 1;
};

// The speakers of one track around one listener: the ring, or a scene. A scene's echo comes ready for the two
// ears in the channels DL and DR and does not turn; only what arrives straight from a speaker says where it is.
struct RoomPlan {
    std::vector<std::string> channels;
    std::vector<SceneRoom::Source> sources;
    std::vector<Biquad> voicing; // Each channel on its way to the speakers.
    int echo = -1;               // DL, with DR behind it.
    double bass = 0;             // The low bass channel against a voice from the front. It has no direction.
};

// Turns the speakers of a track into sound for two ears, on the thread that feeds the device and in the last
// moment before it does: further ahead lies a fifth of a second of finished sound that no longer turns with the
// head. Allocates only while it is made.
class Room {
public:
    static constexpr int kRate = 48000, kBlock = Spectrum::kSize / 2, kDelay = kBlock + PeakGuard::kAhead;

    Room(RoomPlan plan, std::shared_ptr<const HeadTurn> head) : Room(std::move(plan), std::move(head), EarMap::now()) { follows_ = true; }
    // For these ears whatever is chosen for the films.
    Room(RoomPlan plan, std::shared_ptr<const HeadTurn> head, const EarMap& ears) : plan_(std::move(plan)), head_(std::move(head)), ears_(&ears) {
        const size_t channels = plan_.channels.size();
        int longest = 0;
        for (const auto& source : plan_.sources) longest = std::max(longest, source.delay);
        reach_ = longest + Spectrum::kSize;
        length_ = std::max(reach_ * 2, reach_ + kBlock * 8);
        past_.resize(channels * length_);
        waiting_.resize(channels * kBlock);
        voices_.resize(channels, plan_.voicing);
        filters_.resize(plan_.sources.size() * 2);
        for (const auto& name : plan_.channels) {
            const float side = name == "FL" || name == "FR" ? 1.f : name == "LFE" || name[0] == 'D' ? 0.f
                : name == "BC" || (overhead(name) && name.back() == 'C') ? .5f : .7071f;
            plain_.push_back({name.back() == 'R' ? 0.f : side, name.back() == 'L' ? 0.f : side});
            if (name == "LFE" && plan_.bass > 0) bass_ = static_cast<int>(&name - plan_.channels.data());
        }
        EarMap::Filter front;
        ears_->aim({0, 0, -1}, static_cast<float>(plan_.bass), front);
        bass_gain_ = -std::hypot(front.re[0][1], front.im[0][1]); // As loud as the front is at 94 Hz, and as upside down.
        reset();
    }
    // Nothing of what was heard before a jump is left over. Never while render() runs.
    void reset() {
        std::fill(past_.begin(), past_.end(), 0.f); std::fill(waiting_.begin(), waiting_.end(), 0.f);
        voices_.assign(voices_.size(), plan_.voicing);
        std::fill(std::begin(ready_), std::end(ready_), 0.f); std::fill(std::begin(kept_), std::end(kept_), 0.f);
        guard_.reset(); keep_guard_.reset(); deep_ = Biquad::pass(kDeepest, false);
        end_ = reach_; fill_ = 0; aimed_ = false;
    }
    // Interleaved frames of every channel in; for the ears, and for a recording as plain stereo that does not
    // turn, out. Both are kDelay frames behind.
    void render(const float* in, int frames, float* out, float* recorded) {
        const int channels = static_cast<int>(plan_.channels.size());
        while (frames > 0) {
            const int count = std::min(frames, kBlock - fill_);
            for (int channel = 0; channel < channels; ++channel)
                for (int at = 0; at < count; ++at) {
                    const float value = in[at * channels + channel];
                    waiting_[channel * kBlock + fill_ + at] = std::isfinite(value) ? value : 0;
                }
            std::copy_n(ready_ + fill_ * 2, count * 2, out);
            if (recorded) { std::copy_n(kept_ + fill_ * 2, count * 2, recorded); recorded += count * 2; }
            in += count * channels; out += count * 2; frames -= count; fill_ += count;
            if (fill_ == kBlock) { fill_ = 0; block(); }
        }
    }

private:
    RoomPlan plan_;
    std::shared_ptr<const HeadTurn> head_;
    const EarMap* ears_;
    bool follows_ = false; // The choice of ears, as it changes.
    std::vector<float> past_, waiting_;
    std::vector<std::vector<Biquad>> voices_;
    std::vector<EarMap::Filter> filters_; // Of each source, now and before the last turn.
    std::vector<std::array<float, 2>> plain_;
    // Some tracks carry more than bass in there, which would then sound from inside the head. The filter also
    // lags much as the ears do for the front: many films have the same bass in both, and it has to add up. It is
    // 1.3 ms short of them on purpose, as this channel mostly comes 2 to 6 ms late already.
    static constexpr double kDeepest = 150;
    Biquad deep_ = Biquad::pass(kDeepest, false);
    int bass_ = -1;
    float bass_gain_ = 0;
    int reach_ = 0, length_ = 0, end_ = 0, fill_ = 0, now_ = 0;
    bool aimed_ = false;
    HeadTurn::Turn turn_{}, aimed_at_{};
    PeakGuard guard_, keep_guard_;
    float ready_[kBlock * 2]{}, kept_[kBlock * 2]{};
    struct Sum { alignas(16) float re[2][Spectrum::kHalf], im[2][Spectrum::kHalf]; } sums_[2];

    // The head as it is now, a little smoothed: it is told once a picture, the sound moves on in smaller steps.
    // True when the speakers have to be aimed again.
    bool follow() {
        const auto to = head_->get();
        float along = 0;
        for (int each = 0; each < 4; ++each) along += turn_[each] * to[each];
        if (!aimed_) turn_ = to;
        else {
            const float share = 1 - std::exp(-float(kBlock) / kRate / .008f), toward = along < 0 ? -share : share;
            float size = 0;
            for (int each = 0; each < 4; ++each) { turn_[each] += toward * to[each] - share * turn_[each]; size += turn_[each] * turn_[each]; }
            if (size < 1e-6f) turn_ = to;
            else for (auto& part : turn_) part /= std::sqrt(size);
        }
        float same = 0;
        for (int each = 0; each < 4; ++each) same += turn_[each] * aimed_at_[each];
        if (aimed_ && 1 - std::abs(same) < 4e-7f) return false; // A tenth of a degree.
        aimed_at_ = turn_;
        return true;
    }
    EarMap::Direction turned(const std::array<double, 3>& v) const {
        const auto [x, y, z, w] = turn_;
        const float a = static_cast<float>(v[0]), b = static_cast<float>(v[1]), c = static_cast<float>(v[2]);
        const float p = 2 * (y * c - z * b), q = 2 * (z * a - x * c), r = 2 * (x * b - y * a);
        return {a + w * p + y * r - z * q, b + w * q + z * p - x * r, c + w * r + x * q - y * p};
    }
    static void add(Sum& sum, const float* re, const float* im, const EarMap::Filter& filter) {
        for (int ear = 0; ear < 2; ++ear) {
            float *to_re = sum.re[ear], *to_im = sum.im[ear];
            const float *f_re = filter.re[ear], *f_im = filter.im[ear];
            for (int at = 0; at < Spectrum::kHalf; ++at) {
                to_re[at] += re[at] * f_re[at] - im[at] * f_im[at];
                to_im[at] += re[at] * f_im[at] + im[at] * f_re[at];
            }
        }
    }
    // Both ears with one transform: the left one in the real part, the right one in the imaginary.
    static void sound(const Sum& sum, Spectrum& both) {
        constexpr int last = Spectrum::kHalf - 1;
        for (int at = 1; at < last; ++at) {
            const float l_re = sum.re[0][at], l_im = sum.im[0][at], r_re = sum.re[1][at], r_im = sum.im[1][at];
            // Real and imaginary change places, which turns the transform round.
            both.im[at] = l_re - r_im; both.re[at] = l_im + r_re;
            both.im[Spectrum::kSize - at] = l_re + r_im; both.re[Spectrum::kSize - at] = r_re - l_im;
        }
        both.im[0] = sum.re[0][0]; both.re[0] = sum.re[1][0];
        both.im[last] = sum.re[0][last]; both.re[last] = sum.re[1][last];
        both.transform();
    }
    void block() {
        const int channels = static_cast<int>(plan_.channels.size());
        if (end_ + kBlock > length_) {
            for (int channel = 0; channel < channels; ++channel) {
                float* line = past_.data() + channel * length_;
                std::copy(line + end_ - reach_, line + end_, line);
            }
            end_ = reach_;
        }
        float mix[kBlock * 2]{}, plain[kBlock * 2]{};
        for (int channel = 0; channel < channels; ++channel) {
            const float* fresh = waiting_.data() + channel * kBlock;
            float* line = past_.data() + channel * length_ + end_;
            const auto [left, right] = plain_[channel];
            for (int at = 0; at < kBlock; ++at) { plain[at * 2] += fresh[at] * left; plain[at * 2 + 1] += fresh[at] * right; }
            if (plan_.echo >= 0 && channel >= plan_.echo) {
                for (int at = 0; at < kBlock; ++at) mix[at * 2 + channel - plan_.echo] += fresh[at];
                continue;
            }
            auto& voice = voices_[channel];
            for (int at = 0; at < kBlock; ++at) {
                double value = fresh[at];
                for (auto& step : voice) value = step.next(value);
                line[at] = static_cast<float>(value);
            }
        }
        float bass[kBlock];
        if (bass_ >= 0) for (int at = 0; at < kBlock; ++at) bass[at] = static_cast<float>(deep_.next(past_[bass_ * length_ + end_ + at])) * bass_gain_;
        end_ += kBlock;

        const EarMap* ears = follows_ ? &EarMap::now() : ears_;
        const bool moved = follow() || ears != ears_, blend = moved && aimed_;
        ears_ = ears;
        if (moved) {
            now_ ^= 1;
            for (size_t each = 0; each < plan_.sources.size(); ++each)
                ears_->aim(turned(plan_.sources[each].toward), static_cast<float>(plan_.sources[each].gain), filters_[each * 2 + now_]);
            aimed_ = true;
        }
        sums_[0] = {}; if (blend) sums_[1] = {};
        // Two speakers go through one transform.
        for (size_t first = 0; first < plan_.sources.size(); first += 2) {
            const bool pair = first + 1 < plan_.sources.size();
            Spectrum both;
            auto load = [&](size_t each, float* into) {
                const auto& source = plan_.sources[each];
                std::copy_n(past_.data() + source.channel * length_ + end_ - source.delay - Spectrum::kSize, Spectrum::kSize, into);
            };
            load(first, both.re);
            if (pair) load(first + 1, both.im); else std::fill_n(both.im, Spectrum::kSize, 0.f);
            both.transform();
            alignas(16) float a_re[Spectrum::kHalf], a_im[Spectrum::kHalf], b_re[Spectrum::kHalf], b_im[Spectrum::kHalf];
            for (int at = 0; at < Spectrum::kHalf; ++at) {
                const int back = at ? Spectrum::kSize - at : 0;
                a_re[at] = (both.re[at] + both.re[back]) * .5f; a_im[at] = (both.im[at] - both.im[back]) * .5f;
                b_re[at] = (both.im[at] + both.im[back]) * .5f; b_im[at] = (both.re[back] - both.re[at]) * .5f;
            }
            for (int old = 0; old <= (blend ? 1 : 0); ++old) {
                add(sums_[old], a_re, a_im, filters_[first * 2 + (now_ ^ old)]);
                if (pair) add(sums_[old], b_re, b_im, filters_[first * 2 + 2 + (now_ ^ old)]);
            }
        }
        Spectrum fresh, before;
        sound(sums_[0], fresh);
        if (blend) sound(sums_[1], before);
        constexpr float scale = 1.f / Spectrum::kSize;
        for (int at = 0; at < kBlock; ++at) {
            const int from = Spectrum::kSize - kBlock + at;
            float left = fresh.im[from], right = fresh.re[from];
            if (blend) {
                const float share = (at + .5f) / kBlock;
                left = before.im[from] + (left - before.im[from]) * share; right = before.re[from] + (right - before.re[from]) * share;
            }
            mix[at * 2] += left * scale; mix[at * 2 + 1] += right * scale;
        }
        for (int part = 0; part < kBlock; part += PeakGuard::kAhead) { guard_.run(mix + part * 2, bass_ >= 0 ? bass + part : nullptr); keep_guard_.run(plain + part * 2); }
        std::copy_n(mix, kBlock * 2, ready_); std::copy_n(plain, kBlock * 2, kept_);
    }
};

// For trying ears on: a soft knock with a little hiss, easy to place, from every direction at ear height as [whose]
// ears hear it. From straight ahead on to the right, kEarSteps of kEarKnock frames each: stereo, 16 bits, 48000 a second.
constexpr int kEarSteps = 24, kEarKnock = 8192;
inline std::vector<int16_t> ears_round(int whose) {
    constexpr int kLong = 7200;
    std::vector<float> knock(kEarKnock);
    auto body = Biquad::pass(350, true), air = Biquad::pass(14000, false);
    uint32_t dice = 1;
    for (int at = 0; at < kLong; ++at) {
        dice = dice * 1664525 + 1013904223;
        const double t = at / 48000., hiss = air.next(body.next(static_cast<int32_t>(dice) / 2147483648.));
        knock[at] = static_cast<float>(hiss * .4 * std::min(1., t / .002) * std::exp(-t / .035) * std::min(1., (kLong - at) / 480.));
    }
    std::vector<int16_t> sound;
    sound.reserve(size_t(kEarSteps) * kEarKnock * 2);
    std::vector<float> out((kEarKnock + Room::kDelay) * 2), in(kEarKnock + Room::kDelay);
    std::copy(knock.begin(), knock.end(), in.begin());
    const auto still = std::make_shared<HeadTurn>();
    for (int step = 0; step < kEarSteps; ++step) {
        const double angle = 2 * 3.14159265358979323846 * step / kEarSteps;
        RoomPlan plan;
        plan.channels = {"FC"}; plan.sources = {{0, 1, 0, {std::sin(angle), 0, -std::cos(angle)}}};
        Room room(std::move(plan), still, EarMap::get(whose));
        room.render(in.data(), kEarKnock + Room::kDelay, out.data(), nullptr);
        for (int at = Room::kDelay * 2; at < (kEarKnock + Room::kDelay) * 2; ++at)
            sound.push_back(static_cast<int16_t>(std::lround(std::clamp(out[at], -1.f, 1.f) * 32767)));
    }
    return sound;
}
} // namespace quest::audio
