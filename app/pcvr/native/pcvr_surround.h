#pragma once
// Surround sound for two ears, and film sound placed in the player's own scenes. What is heard is the headset's
// (native/mpv/headphone_surround.h and scene_sound.h: the same ears, rooms and levels). There FFmpeg's filters do the
// work inside mpv; here the decoder hands over whole packets of any length and wants as much back at once.
// Windows has made macros of two words the shared files use as names.
#pragma push_macro("near")
#pragma push_macro("far")
#undef near
#undef far
#include "headphone_surround.h"
#pragma pop_macro("far")
#pragma pop_macro("near")
#include <atomic>
#include <chrono>
#include <future>
#include <memory>
#include <mutex>
#include <numeric>

namespace pcvr {

class Fourier { // complex, real and imaginary parts apart so the compiler can take many at a time
    int size;
    std::vector<int> place;
    std::vector<float> turn_re, turn_im; // every stage's own, one after the other
public:
    explicit Fourier(int n) : size(n), place(n) {
        for (int i = 1, j = 0; i < n; ++i) {
            int bit = n >> 1;
            for (; j & bit; bit >>= 1) j ^= bit;
            j ^= bit;
            place[i] = j;
        }
        for (int half = 1; half < n; half <<= 1) for (int i = 0; i < half; ++i) {
            const double a = -3.14159265358979323846 * i / half;
            turn_re.push_back(float(std::cos(a)));
            turn_im.push_back(float(std::sin(a)));
        }
    }
    void run(float *re, float *im) const {
        for (int i = 0; i < size; ++i) if (i < place[i]) { std::swap(re[i], re[place[i]]); std::swap(im[i], im[place[i]]); }
        const float *cr = turn_re.data(), *ci = turn_im.data();
        for (int half = 1; half < size; cr += half, ci += half, half <<= 1)
            for (int at = 0; at < size; at += 2 * half) {
                float *ar = re + at, *ai = im + at, *br = ar + half, *bi = ai + half;
                for (int i = 0; i < half; ++i) {
                    const float x = br[i] * cr[i] - bi[i] * ci[i], y = br[i] * ci[i] + bi[i] * cr[i];
                    br[i] = ar[i] - x; bi[i] = ai[i] - y;
                    ar[i] += x; ai[i] += y;
                }
            }
    }
    void back(float *re, float *im) const { run(im, re); } // unscaled
};

struct Spectrum { std::vector<float> re, im; };

// How one kind of sound track is heard in one place. Never changes, so films may share it.
class SoundPlan {
public:
    // The response is cut in three: short pieces answer at once, the long echo is worked out in large ones.
    struct Stage { int block, offset, parts; std::shared_ptr<Fourier> fourier; std::vector<Spectrum> pieces; /* channel * parts + part */ };
    std::vector<int> channels; // which of the track's are heard
    std::vector<Stage> stages;
    size_t tracks = 0;

    // place: "surround" or a scene's description. Nothing where the ordinary mix is to play.
    static std::shared_ptr<const SoundPlan> of(const std::string &place, const std::string &layout, int rate) {
        using namespace quest::audio;
        const auto names = track_channels(layout);
        if (names.empty() || rate < 8000 || rate > 384000) return {};
        auto plan = std::make_shared<SoundPlan>();
        plan->tracks = names.size();
        std::vector<float> ears;
        int taps = 0;
        const auto scene = place == HeadphoneSurround::kAround ? std::optional<SceneRoom>() : SceneRoom::parse(place);
        if (scene) {
            const auto heard = scene->heard(names);
            if (heard.empty()) return {};
            for (const auto &name : heard) plan->channels.push_back(int(std::find(names.begin(), names.end(), name) - names.begin()));
            ears = scene->ears(names);
            taps = scene->taps();
        } else {
            const auto room = SurroundRoom::of(layout);
            if (!room) return {};
            const auto wav = room.ears();
            std::vector<float> all((wav.size() - 44) / 4);
            std::memcpy(all.data(), wav.data() + 44, all.size() * 4);
            taps = kEarTaps;
            const size_t wide = room.speakers.size() * 2;
            // The filter lets the low bass through by 20 dB less, straight to both ears.
            for (size_t i = 0; i < room.speakers.size(); ++i) {
                plan->channels.push_back(int(i));
                if (room.speakers[i].angle == SurroundRoom::kLowBass) all[i * 2] = all[i * 2 + 1] = 0.1f;
            }
            if (all.size() == wide * taps) ears = std::move(all);
        }
        const size_t wide = plan->channels.size() * 2;
        if (ears.size() != wide * taps) return {};
        if (rate != SceneRoom::kRate) { ears = at_rate(ears, wide, taps, rate); taps = int(ears.size() / wide); }
        for (const auto &[block, offset, end] : {std::array<int, 3>{128, 0, 1024}, {1024, 1024, 8192}, {8192, 8192, taps}}) {
            const int last = std::min(end, taps);
            if (last <= offset) break;
            Stage stage{block, offset, (last - offset + block - 1) / block, std::make_shared<Fourier>(block * 2), {}};
            for (size_t channel = 0; channel < plan->channels.size(); ++channel) for (int part = 0; part < stage.parts; ++part) {
                // The left ear is the real part and the right one the imaginary: one turn answers both.
                Spectrum piece{std::vector<float>(block * 2), std::vector<float>(block * 2)};
                const float scale = 0.5f / block;
                for (int i = 0; i < block && offset + part * block + i < last; ++i) {
                    const float *from = &ears[(offset + part * block + i) * wide + channel * 2];
                    piece.re[i] = from[0] * scale; piece.im[i] = from[1] * scale;
                }
                stage.fourier->run(piece.re.data(), piece.im.data());
                stage.pieces.push_back(std::move(piece));
            }
            plan->stages.push_back(std::move(stage));
        }
        return plan;
    }

private:
    // The ears are brought to the track's rate, never the other way round. Whole response as loud as before.
    static std::vector<float> at_rate(const std::vector<float> &from, size_t wide, int taps, int rate) {
        const int base = quest::audio::SceneRoom::kRate, phases = rate / std::gcd(rate, base), step = base / std::gcd(rate, base);
        const double low = std::min(1.0, double(rate) / base) * 0.97, pi = 3.14159265358979323846;
        const int reach = int(std::ceil(24 / low));
        std::vector<double> table(size_t(phases) * reach * 2);
        for (int phase = 0; phase < phases; ++phase) for (int i = 0; i < reach * 2; ++i) {
            const double x = double(phase) / phases - (i - reach + 1), w = x / reach;
            if (std::abs(w) >= 1) continue;
            const double wave = x == 0 ? low : std::sin(pi * low * x) / (pi * x);
            table[size_t(phase) * reach * 2 + i] = wave * (.42 + .5 * std::cos(pi * w) + .08 * std::cos(2 * pi * w)) * base / rate;
        }
        const int count = int(int64_t(taps) * rate / base);
        std::vector<float> result(size_t(count) * wide);
        for (int at = 0; at < count; ++at) {
            const int64_t exact = int64_t(at) * step;
            const int whole = int(exact / phases);
            const double *row = &table[size_t(exact % phases) * reach * 2];
            for (int i = 0; i < reach * 2; ++i) {
                const int source = whole + i - reach + 1;
                if (source < 0 || source >= taps) continue;
                for (size_t ear = 0; ear < wide; ++ear) result[at * wide + ear] += float(from[source * wide + ear] * row[i]);
            }
        }
        return result;
    }
};

// The filter chain ends in FFmpeg's alimiter at 0.86. This one looks ahead 5 ms and lets go over 80.
class Ceiling {
    static constexpr float kLimit = 0.86f;
    int ahead;
    float ease;
    std::vector<float> held, wait_l, wait_r, need;
    std::vector<int> queue; // rising needs of the last stretch, by place in need
    size_t first = 0, used = 0;
    int at = 0;
    double sum;
    float gain = 1;
public:
    explicit Ceiling(int rate) : ahead(std::max(8, rate / 200)), ease(1 - std::exp(-1.f / (rate * 0.08f))), held(ahead, 1.f), wait_l(ahead), wait_r(ahead),
            need(ahead + 1, 1.f), queue(ahead + 2), sum(ahead) {}
    int delay() const { return ahead; }
    void run(float *left, float *right, int count) {
        const int slots = ahead + 1, room = int(queue.size());
        for (int i = 0; i < count; ++i, ++clock) {
            const int slot = int(clock % slots);
            const float peak = std::max(std::abs(left[i]), std::abs(right[i]));
            if (used && queue[first] == slot) { first = (first + 1) % room; --used; } // it has left the stretch
            need[slot] = peak > kLimit ? kLimit / peak : 1.f;
            while (used && need[queue[(first + used - 1) % room]] >= need[slot]) --used;
            queue[(first + used++) % room] = slot;
            gain = std::min(need[queue[first]], gain + (1 - gain) * ease);
            sum += gain - held[at];
            held[at] = gain;
            const float level = std::min(1.f, float(sum / ahead));
            std::swap(left[i], wait_l[at]);
            std::swap(right[i], wait_r[at]);
            left[i] *= level; right[i] *= level;
            if (++at == ahead) at = 0;
        }
    }
private:
    int64_t clock = 0;
};

// One film's sound on its way through a plan. One thread at a time; nothing is allocated after it was made.
class SoundRun {
    struct State {
        std::vector<std::vector<float>> input; // by channel, one block
        std::vector<Spectrum> past; // channel * parts + slot
        Spectrum old, work;
        std::vector<float> over_l, over_r, ready_l, ready_r;
        int slot = 0, fill = 0;
    };
    std::shared_ptr<const SoundPlan> plan;
    std::vector<State> states;
    Ceiling ceiling;

    static void add(const Spectrum &a, const Spectrum &b, Spectrum &to) {
        const float *ar = a.re.data(), *ai = a.im.data(), *br = b.re.data(), *bi = b.im.data();
        float *tr = to.re.data(), *ti = to.im.data();
        for (int i = 0, n = int(a.re.size()); i < n; ++i) { tr[i] += ar[i] * br[i] - ai[i] * bi[i]; ti[i] += ar[i] * bi[i] + ai[i] * br[i]; }
    }
    // Turns the block of every channel, puts it at the current place and adds the answers of parts [from, parts).
    void turn(const SoundPlan::Stage &stage, State &state, Spectrum &to, int from) const {
        for (size_t channel = 0; channel < plan->channels.size(); ++channel) {
            auto &now = state.past[channel * stage.parts + state.slot];
            std::fill(now.re.begin(), now.re.end(), 0.f);
            std::fill(now.im.begin(), now.im.end(), 0.f);
            std::copy(state.input[channel].begin(), state.input[channel].end(), now.re.begin());
            stage.fourier->run(now.re.data(), now.im.data());
            for (int part = from; part < stage.parts; ++part)
                add(state.past[channel * stage.parts + (state.slot + stage.parts - part) % stage.parts], stage.pieces[channel * stage.parts + part], to);
        }
    }

public:
    SoundRun(std::shared_ptr<const SoundPlan> made, int rate) : plan(std::move(made)), ceiling(rate) {
        for (const auto &stage : plan->stages) {
            State state;
            const std::vector<float> empty(stage.block);
            const Spectrum none{std::vector<float>(stage.block * 2), std::vector<float>(stage.block * 2)};
            state.input.assign(plan->channels.size(), empty);
            state.past.assign(plan->channels.size() * stage.parts, none);
            state.old = state.work = none;
            state.over_l = state.over_r = state.ready_l = state.ready_r = empty;
            states.push_back(std::move(state));
        }
    }
    size_t tracks() const { return plan->tracks; }
    // from: every channel of the track in its own order. The answer begins with the first sample, 5 ms late.
    void run(const float *const *from, int count, float *left, float *right) {
        for (int done = 0; done < count;) {
            auto &first = states[0];
            const auto &quick = plan->stages[0];
            const int n = std::min(count - done, quick.block - first.fill);
            for (size_t channel = 0; channel < plan->channels.size(); ++channel) {
                const float *source = from[plan->channels[channel]] + done;
                for (auto &state : states) std::copy(source, source + n, state.input[channel].begin() + state.fill);
            }
            if (!first.fill) {
                std::fill(first.old.re.begin(), first.old.re.end(), 0.f);
                std::fill(first.old.im.begin(), first.old.im.end(), 0.f);
                for (size_t channel = 0; channel < plan->channels.size(); ++channel) for (int part = 1; part < quick.parts; ++part)
                    add(first.past[channel * quick.parts + (first.slot + quick.parts - part) % quick.parts], quick.pieces[channel * quick.parts + part], first.old);
            }
            first.work = first.old;
            Spectrum &work = first.work;
            for (size_t channel = 0; channel < plan->channels.size(); ++channel) {
                auto &now = first.past[channel * quick.parts + first.slot];
                std::fill(now.re.begin(), now.re.end(), 0.f);
                std::fill(now.im.begin(), now.im.end(), 0.f);
                std::copy(first.input[channel].begin(), first.input[channel].begin() + first.fill + n, now.re.begin());
                quick.fourier->run(now.re.data(), now.im.data());
                add(now, quick.pieces[channel * quick.parts], work);
            }
            quick.fourier->back(work.re.data(), work.im.data());
            for (int i = 0; i < n; ++i) {
                left[done + i] = work.re[first.fill + i] + first.over_l[first.fill + i];
                right[done + i] = work.im[first.fill + i] + first.over_r[first.fill + i];
            }
            first.fill += n;
            if (first.fill == quick.block) {
                std::copy(work.re.begin() + quick.block, work.re.end(), first.over_l.begin());
                std::copy(work.im.begin() + quick.block, work.im.end(), first.over_r.begin());
                first.slot = (first.slot + 1) % quick.parts;
                first.fill = 0;
            }
            for (size_t index = 1; index < states.size(); ++index) {
                auto &state = states[index];
                const auto &stage = plan->stages[index];
                for (int i = 0; i < n; ++i) { left[done + i] += state.ready_l[state.fill + i]; right[done + i] += state.ready_r[state.fill + i]; }
                state.fill += n; // the larger blocks are whole numbers of the small one
                if (state.fill < stage.block) continue;
                std::fill(state.work.re.begin(), state.work.re.end(), 0.f);
                std::fill(state.work.im.begin(), state.work.im.end(), 0.f);
                turn(stage, state, state.work, 0);
                stage.fourier->back(state.work.re.data(), state.work.im.data());
                for (int i = 0; i < stage.block; ++i) {
                    state.ready_l[i] = state.work.re[i] + state.over_l[i]; state.over_l[i] = state.work.re[stage.block + i];
                    state.ready_r[i] = state.work.im[i] + state.over_r[i]; state.over_r[i] = state.work.im[stage.block + i];
                }
                state.slot = (state.slot + 1) % stage.parts;
                state.fill = 0;
            }
            done += n;
        }
        ceiling.run(left, right, count);
    }
};

// Working out a hall takes a tenth of a second, so the last few are kept, and only a film that has not been heard yet waits.
class SoundPlans {
    std::mutex lock;
    std::vector<std::pair<std::string, std::shared_ptr<const SoundPlan>>> kept;
public:
    static SoundPlans &shared() { static SoundPlans one; return one; }
    static std::string key(const std::string &place, const std::string &layout, int rate) { return layout + "@" + std::to_string(rate) + "\n" + place; }
    std::shared_ptr<const SoundPlan> known(const std::string &key) {
        std::lock_guard<std::mutex> hold(lock);
        for (const auto &[name, plan] : kept) if (name == key) return plan;
        return {};
    }
    // Nothing when it cannot be had, short memory included: the ordinary mix plays on.
    std::shared_ptr<const SoundPlan> get(const std::string &place, const std::string &layout, int rate) noexcept {
        try {
            const auto name = key(place, layout, rate);
            if (auto plan = known(name)) return plan;
            auto plan = SoundPlan::of(place, layout, rate);
            if (!plan) return {};
            std::lock_guard<std::mutex> hold(lock);
            if (kept.size() >= 4) kept.erase(kept.begin());
            kept.emplace_back(name, plan);
            return plan;
        } catch (...) { return {}; }
    }
};

// What a film's decoder plays: the ordinary mix of two channels, or that mix replaced by a run.
class FilmSound {
    std::mutex lock;
    std::string asked; // from the scripts
    std::atomic<int> orders{0};
    std::atomic<int> told{0};
    int seen = 0;
    std::string place, layout, key, refused, tried;
    int rate = 0;
    bool heard = false;
    std::unique_ptr<SoundRun> run;
    std::future<std::shared_ptr<const SoundPlan>> coming;
    std::vector<float> left, right;

public:
    enum { AVAILABLE = 1, ACTIVE = 2, FAILED = 4 };
    int state() const { return told.load(); }
    void ask(const std::string &wish) {
        std::lock_guard<std::mutex> hold(lock);
        if (wish == asked) return;
        asked = wish;
        ++orders;
    }
    // After a jump nothing of what was heard before may ring on.
    void flush() { if (run) { run.reset(); key.clear(); } heard = false; }

    // channels: the packet as it was decoded. mix: the ordinary mix, two by two, which this may replace.
    void apply(const std::string &name, int hertz, const float *const *channels, int tracks, float *mix, int count) {
        if (count < 1) return;
        if (run && run->tracks() != size_t(tracks)) flush(); // a broadcast going from six channels to two
        if (const int now = orders.load(); now != seen) {
            std::lock_guard<std::mutex> hold(lock);
            seen = now; place = asked; refused.clear(); tried.clear();
        }
        layout = name; rate = hertz;
        const bool around = bool(quest::audio::SurroundRoom::of(layout));
        const bool scene = !place.empty() && place != quest::audio::HeadphoneSurround::kAround;
        std::string wanted;
        if (!place.empty() && (around || scene) && !quest::audio::track_channels(layout).empty()) wanted = SoundPlans::key(place, layout, rate);
        if (wanted == refused) wanted.clear();
        std::unique_ptr<SoundRun> next;
        bool change = wanted.empty() && run;
        if (!wanted.empty() && wanted != key) {
            auto plan = SoundPlans::shared().known(wanted);
            if (coming.valid() && coming.wait_for(std::chrono::seconds(0)) == std::future_status::ready) {
                const auto made = coming.get();
                if (!plan && tried == wanted) plan = made;
            }
            if (!plan && !heard) { plan = SoundPlans::shared().get(place, layout, rate); tried = wanted; }
            else if (!plan && tried != wanted && !coming.valid()) {
                tried = wanted;
                coming = std::async(std::launch::async, [](std::string at, std::string speakers, int hz) { return SoundPlans::shared().get(at, speakers, hz); }, place, layout, rate);
            }
            if (plan) { next = std::make_unique<SoundRun>(plan, rate); change = true; }
            else if (tried == wanted && !coming.valid()) refused = wanted;
        }
        if (run || next) { left.resize(count); right.resize(count); }
        if (run) {
            run->run(channels, count, left.data(), right.data());
            blend(mix, count, change, true);
        }
        if (change) { run = std::move(next); key = run ? wanted : std::string(); }
        if (change && run) {
            run->run(channels, count, left.data(), right.data());
            blend(mix, count, heard, false);
        }
        heard = true;
        told = (around ? AVAILABLE : 0) | (run ? ACTIVE : 0) | (!refused.empty() ? FAILED : 0);
    }

private:
    // over: across this packet, away from the run or towards it. Otherwise the run is all there is.
    void blend(float *mix, int count, bool over, bool away) const {
        for (int i = 0; i < count; ++i) {
            const float part = !over ? 1.f : away ? 1.f - (i + 1.f) / count : (i + 1.f) / count;
            mix[i * 2] += (left[i] - mix[i * 2]) * part;
            mix[i * 2 + 1] += (right[i] - mix[i * 2 + 1]) * part;
        }
    }
};
} // namespace pcvr
