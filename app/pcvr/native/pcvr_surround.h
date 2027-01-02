#pragma once
// Surround sound for two ears, and film sound placed in the player's own scenes. What is heard is the headset's
// (native/mpv/room_sound.h and scene_sound.h: the same ears, rooms, low bass and levels). There mpv does the rest
// of the work; here the decoder hands over whole packets of any length, some time before they are played. A scene's
// echo is worked out then. The speakers are placed as late as this player can, when a packet goes to the engine, so
// that they stay where they are when the head turns.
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

// What a scene gives back of one kind of sound track. Never changes, so films may share it.
class SoundPlan {
public:
    // The response is cut in three: short pieces answer at once, the long echo is worked out in large ones.
    struct Stage { int block, offset, parts; std::shared_ptr<Fourier> fourier; std::vector<Spectrum> pieces; /* channel * parts + part */ };
    std::vector<int> channels; // which of the track's are heard
    std::vector<Stage> stages;
    size_t tracks = 0;

    // Nothing for a track with loudspeakers the scene does not have.
    static std::shared_ptr<const SoundPlan> of(const quest::audio::SceneRoom &scene, const std::vector<std::string> &names) {
        using namespace quest::audio;
        const auto heard = scene.heard(names);
        if (heard.empty()) return {};
        auto plan = std::make_shared<SoundPlan>();
        plan->tracks = names.size();
        for (const auto &name : heard) plan->channels.push_back(int(std::find(names.begin(), names.end(), name) - names.begin()));
        const auto ears = scene.echo(names);
        const int taps = scene.taps();
        const size_t wide = plan->channels.size() * 2;
        if (ears.size() != wide * taps) return {};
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
};

// One sound on its way through a plan. One thread at a time; nothing is allocated after it was made.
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
    explicit SoundRun(std::shared_ptr<const SoundPlan> made) : plan(std::move(made)) {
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
    // from: every channel of the track in its own order. The answer begins with the first sample.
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
    }
};

// One kind of sound track in one place: its speakers, which are placed at the end, and the echo. Never changes.
struct SoundPlace {
    static constexpr int kRate = quest::audio::Room::kRate; // The rooms know no other.
    quest::audio::RoomPlan room;
    std::shared_ptr<const SoundPlan> echo; // of a scene
    size_t tracks = 0;
    // place: "surround" or a scene's description. Nothing where the ordinary mix is to play.
    static std::shared_ptr<const SoundPlace> of(const std::string &place, const std::string &layout) {
        using namespace quest::audio;
        const auto names = track_channels(layout);
        const auto scene = place == HeadphoneSurround::kAround ? std::optional<SceneRoom>() : SceneRoom::parse(place);
        if (names.empty() || (!scene && place != HeadphoneSurround::kAround)) return {};
        quest::audio::Stage stage(nullptr);
        stage.ask(place, scene);
        // The echo's two come behind the track's own. The stage finds their place by counting the names before them,
        // so it needs every name: with "5.1-dl-dr" all channels after the first would move two on.
        std::string speakers;
        for (const auto &name : names) { for (const char c : name) speakers += char(c - 'A' + 'a'); speakers += '-'; }
        auto room = stage.open(scene ? speakers + "dl-dr" : layout);
        if (!room) return {};
        auto made = std::make_shared<SoundPlace>();
        made->room = std::move(*room);
        made->tracks = names.size();
        if (scene && made->room.echo != int(names.size())) return {}; // PlaceFeed puts the echo there.
        if (scene && !(made->echo = SoundPlan::of(*scene, names))) return {};
        EarMap::now(); // Their first use takes some milliseconds, which the picture need not wait for.
        return made;
    }
};

// Working out a hall takes a tenth of a second, so the last few are kept, and only a film that has not been heard yet waits.
class SoundPlaces {
    std::mutex lock;
    std::vector<std::pair<std::string, std::shared_ptr<const SoundPlace>>> kept;
public:
    static SoundPlaces &shared() { static SoundPlaces one; return one; }
    static std::string key(const std::string &place, const std::string &layout) { return layout + "\n" + place; }
    std::shared_ptr<const SoundPlace> known(const std::string &key) {
        std::lock_guard<std::mutex> hold(lock);
        for (const auto &[name, made] : kept) if (name == key) return made;
        return {};
    }
    // Nothing when it cannot be had, short memory included: the ordinary mix plays on.
    std::shared_ptr<const SoundPlace> get(const std::string &place, const std::string &layout) noexcept {
        try {
            const auto name = key(place, layout);
            if (auto made = known(name)) return made;
            auto made = SoundPlace::of(place, layout);
            if (!made) return {};
            std::lock_guard<std::mutex> hold(lock);
            if (kept.size() >= 4) kept.erase(kept.begin());
            kept.emplace_back(name, made);
            return made;
        } catch (...) { return {}; }
    }
};

// How the head is turned against the film, and against the room that songs play in. The scripts say so in every frame.
inline const std::shared_ptr<quest::audio::HeadTurn> &head_turn(bool music) {
    static const std::shared_ptr<quest::audio::HeadTurn> turns[2] = {std::make_shared<quest::audio::HeadTurn>(), std::make_shared<quest::audio::HeadTurn>()};
    return turns[music];
}

// One packet on its way to its place: every channel of the track and then the echo's two, one row after the other.
// For a moment after a change it goes to the place it leaves as well, so that one can fade into the other.
struct PlacedSound {
    std::shared_ptr<const SoundPlace> place, leaving; // none: the ordinary mix
    std::vector<float> rows, leaving_rows;
    std::vector<float> speakers; // pcvr_speakers.h: the film's own channels, for loudspeakers Windows has
};

// Fills packets for a place, the same one until it is told to go to another.
class PlaceFeed {
    struct One { std::shared_ptr<const SoundPlace> place; std::unique_ptr<SoundRun> echo; int risen = 0; } now, before;
    static constexpr int kRise = 256; // A sound that starts in mid-wave would leave a tick in every echo.
    int left = 0;
    std::vector<const float *> own;
    // A place made for another number of channels is on its way out: it gets those it knows, front left and right first.
    void fill(One &one, const float *const *channels, size_t given, int count, std::vector<float> &rows) {
        const size_t tracks = one.place->tracks;
        rows.resize(one.place->room.channels.size() * count);
        own.clear();
        for (size_t track = 0; track < tracks; ++track) {
            float *row = rows.data() + track * count;
            if (track < given) std::copy_n(channels[track], count, row);
            else std::fill_n(row, count, 0.f);
            for (int at = 0; at < count && one.risen + at < kRise; ++at) row[at] *= float(one.risen + at) / kRise;
            own.push_back(row);
        }
        one.risen = std::min(kRise, one.risen + count);
        if (one.echo) one.echo->run(own.data(), count, rows.data() + tracks * count, rows.data() + (tracks + 1) * count);
        else std::fill(rows.begin() + tracks * count, rows.end(), 0.f);
    }
public:
    static constexpr int kOverlap = 2048;
    const std::shared_ptr<const SoundPlace> &place() const { return now.place; }
    bool resting() const { return !now.place && !before.place; }
    static std::unique_ptr<SoundRun> echo(const std::shared_ptr<const SoundPlace> &place) { return place && place->echo ? std::make_unique<SoundRun>(place->echo) : nullptr; }
    void go(std::shared_ptr<const SoundPlace> place, std::unique_ptr<SoundRun> its_echo) {
        before = std::move(now); left = kOverlap;
        now = {std::move(place), std::move(its_echo)};
    }
    void clear() { now = {}; before = {}; }
    void apply(const float *const *channels, int tracks, int count, PlacedSound &to) {
        to.place = now.place; to.leaving = before.place;
        if (now.place) fill(now, channels, size_t(tracks), count, to.rows);
        if (before.place) { fill(before, channels, size_t(tracks), count, to.leaving_rows); if ((left -= count) <= 0) before = {}; }
    }
};

// What a film's decoder adds to its packets for the place that was asked for.
class FilmSound {
    std::mutex lock;
    std::string asked; // from the scripts
    std::atomic<int> orders{0};
    std::atomic<int> told{0};
    int seen = 0;
    std::string wish, key, refused, tried;
    bool heard = false;
    int loud = 0;
    PlaceFeed feed;
    std::future<std::shared_ptr<const SoundPlace>> coming;

public:
    enum { AVAILABLE = 1, ACTIVE = 2, FAILED = 4 };
    static constexpr const char *kSpeakers = "speakers:"; // and how many Windows has, 6 or 8
    int state() const { return told.load(); }
    int speakers() const { return loud; } // for the packet just applied; 0: none
    void ask(const std::string &place) {
        std::lock_guard<std::mutex> hold(lock);
        if (place == asked) return;
        asked = place;
        ++orders;
    }
    // After a jump nothing of what was heard before may ring on.
    void flush() { feed.clear(); key.clear(); heard = false; }

    // channels: the packet as it was decoded, at the rooms' rate.
    void apply(const std::string &layout, const float *const *channels, int tracks, int count, PlacedSound &to) {
        if (count < 1) return;
        const bool changed = feed.place() && feed.place()->tracks != size_t(tracks); // a broadcast going from six channels to two
        if (const int order = orders.load(); order != seen) {
            std::lock_guard<std::mutex> hold(lock);
            seen = order; wish = asked; refused.clear(); tried.clear();
        }
        const bool around = quest::audio::HeadphoneSurround::available(layout);
        loud = wish.rfind(kSpeakers, 0) == 0 ? wish == std::string(kSpeakers) + "8" ? 8 : 6 : 0;
        const bool scene = !wish.empty() && !loud && wish != quest::audio::HeadphoneSurround::kAround;
        std::string wanted;
        if (!wish.empty() && !loud && (around || scene) && !quest::audio::track_channels(layout).empty()) wanted = SoundPlaces::key(wish, layout);
        if (wanted == refused) wanted.clear();
        if (wanted.empty()) { if (feed.place()) feed.go({}, {}); key.clear(); }
        else if (wanted != key) {
            auto next = SoundPlaces::shared().known(wanted);
            if (coming.valid() && coming.wait_for(std::chrono::seconds(0)) == std::future_status::ready) {
                const auto made = coming.get();
                if (!next && tried == wanted) next = made;
            }
            if (!next && (!heard || changed)) { next = SoundPlaces::shared().get(wish, layout); tried = wanted; }
            else if (!next && tried != wanted && !coming.valid()) {
                tried = wanted;
                coming = std::async(std::launch::async, [](std::string place, std::string speakers) { return SoundPlaces::shared().get(place, speakers); }, wish, layout);
            }
            if (next) {
                feed.go(next, PlaceFeed::echo(next)); key = wanted;
            } else if (tried == wanted && !coming.valid()) refused = wanted;
        }
        if (changed && key != wanted) feed.go({}, {}); // None could be made for it.
        feed.apply(channels, tracks, count, to);
        heard = true;
        if (!around) loud = 0;
        told = (around ? AVAILABLE : 0) | (feed.place() || loud ? ACTIVE : 0) | (!refused.empty() ? FAILED : 0);
    }
};

// The last step: packets become sound for two ears. A room is 8 ms late and its ears ring a little, so when a place
// changes the old one plays on until the new one is all there, and then gives way.
class PlacedMix {
    struct Playing { std::shared_ptr<const SoundPlace> place; std::unique_ptr<quest::audio::Room> room; } now, before;
    std::shared_ptr<const quest::audio::HeadTurn> head;
    static constexpr int kSettle = quest::audio::Room::kDelay + quest::audio::Spectrum::kSize, kFade = 512;
    static_assert(kSettle + kFade <= PlaceFeed::kOverlap);
    int since = kSettle + kFade; // the last change
    bool heard = false;
    std::vector<float> woven, one, other;

    // What the ears get of a packet in one of the two: the ordinary mix where there is no room.
    const float *hear(Playing &in, const std::shared_ptr<const SoundPlace> &place, const std::vector<float> &rows, int count, const float *mix, std::vector<float> &to) {
        if (!in.room) return mix;
        const size_t wide = in.place->room.channels.size();
        woven.assign(wide * count, 0.f); to.resize(size_t(count) * 2);
        if (place == in.place) for (size_t channel = 0; channel < wide; ++channel)
            for (int at = 0; at < count; ++at) woven[at * wide + channel] = rows[channel * count + at];
        in.room->render(woven.data(), count, to.data(), nullptr);
        return to.data();
    }
    bool changing() const { return since < kSettle + kFade; }

public:
    explicit PlacedMix(bool music) : head(head_turn(music)) {}
    void jump() { now = {}; before = {}; heard = false; since = kSettle + kFade; }
    bool resting() const { return !now.room && !changing(); }
    // The packet stays the ordinary mix it is, and play() need not be called.
    bool passes(const PlacedSound &from) { if (from.place != now.place || !resting()) return false; return heard = true; }
    // mix: the ordinary mix of the packet, two by two. What the ears get takes its place.
    void play(const PlacedSound &from, int count, float *mix) {
        if (from.place != now.place) {
            before = std::move(now);
            if (heard) since = 0;
            now = {from.place, from.place ? std::make_unique<quest::audio::Room>(from.place->room, head) : nullptr};
        }
        heard = true;
        if (resting()) return;
        const float *next = hear(now, from.place, from.rows, count, mix, one);
        if (!changing()) { std::copy_n(next, count * 2, mix); return; }
        const float *last = hear(before, from.leaving, from.leaving_rows, count, mix, other);
        const int settled = now.room ? kSettle : 0; // the ordinary mix is there at once
        for (int at = 0; at < count; ++at) {
            const float part = std::clamp((since + at - settled) / float(kFade), 0.f, 1.f);
            for (int ear = 0; ear < 2; ++ear) { const int i = at * 2 + ear; mix[i] = last[i] + (next[i] - last[i]) * part; }
        }
        since += count;
        if (!changing()) before = {};
    }
};
} // namespace pcvr
