#include "../../native/mpv/room_stage.h"
#undef NDEBUG
#include <cassert>
#include <chrono>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <random>
using namespace quest::audio;

constexpr double kPi = 3.14159265358979323846;
using Sound = std::vector<float>;

// The viewer's head turned left, then tipped up. Degrees.
static std::shared_ptr<HeadTurn> looking(double left, double up = 0) {
    auto turn = std::make_shared<HeadTurn>();
    const double y = -left * kPi / 360, x = -up * kPi / 360;
    turn->set(float(std::cos(y) * std::sin(x)), float(std::sin(y) * std::cos(x)), float(std::sin(x) * -std::sin(y)), float(std::cos(x) * std::cos(y)));
    return turn;
}
static Sound noise(size_t frames, size_t channels, float level, int only = -1) {
    std::mt19937 random(7);
    std::uniform_real_distribution<float> any(-level, level);
    Sound sound(frames * channels);
    for (size_t at = 0; at < sound.size(); ++at) { const float value = any(random); sound[at] = only < 0 || int(at % channels) == only ? value : 0; }
    return sound;
}
static Sound play(Room& room, const Sound& in, size_t channels, size_t step = 480, Sound* recorded = nullptr) {
    const size_t frames = in.size() / channels;
    Sound out(frames * 2);
    if (recorded) recorded->resize(frames * 2);
    for (size_t at = 0; at < frames; at += step)
        room.render(&in[at * channels], int(std::min(step, frames - at)), &out[at * 2], recorded ? &(*recorded)[at * 2] : nullptr);
    return out;
}
// What a ring that never turns gives, straight from the measurements.
static Sound expected(const RoomPlan& plan, const Sound& in, double left = 0) {
    const size_t channels = plan.channels.size(), frames = in.size() / channels;
    Sound out(frames * 2);
    for (const auto& source : plan.sources) {
        const double a = left * kPi / 180, x = source.toward[0], z = source.toward[2];
        const std::array<double, 3> way{x * std::cos(a) - z * std::sin(a), source.toward[1], x * std::sin(a) + z * std::cos(a)};
        const auto& ear = SceneRoom::measured(way);
        for (int side = 0; side < 2; ++side) {
            const int16_t* taps = (way[0] > 1e-9) == (side == 1) ? ear.near_ear : ear.far_ear;
            for (size_t at = 0; at < frames; ++at) {
                double sum = 0;
                for (size_t tap = 0; tap < size_t(kEarTaps) && tap <= at; ++tap) sum += taps[tap] * double(in[(at - tap) * channels + source.channel]);
                out[at * 2 + side] += float(sum * kEarScale * source.gain);
            }
        }
    }
    // The bass channel goes to both ears alike, as loud as the front is down there.
    double re = 0, im = 0;
    for (int tap = 0; tap < kEarTaps; ++tap) { const double at = 2 * kPi * tap / Spectrum::kSize, value = SceneRoom::measured({0, 0, -1}).near_ear[tap] * kEarScale; re += value * std::cos(at); im += value * std::sin(at); }
    for (size_t channel = 0; channel < channels; ++channel) if (plan.channels[channel] == "LFE") {
        auto deep = Biquad::pass(150, false);
        for (size_t at = 0; at < frames; ++at) {
            const double value = deep.next(in[at * channels + channel]) * plan.bass * -std::hypot(re, im);
            for (int side = 0; side < 2; ++side) out[at * 2 + side] += float(value);
        }
    }
    return out;
}
// dB of the difference against the wanted sound, once the room's own delay is taken off.
static double off(const Sound& got, const Sound& want) {
    double wrong = 0, all = 0;
    for (size_t at = 2048; at + Room::kDelay * 2 < got.size(); ++at) { const double d = got[at + Room::kDelay * 2] - want[at]; wrong += d * d; all += want[at] * want[at]; }
    return 10 * std::log10(wrong / all + 1e-20);
}
static RoomPlan ring(const char* layout) {
    RoomPlan plan;
    plan.channels = track_channels(layout); plan.sources = ring_speakers(plan.channels); plan.bass = Stage::kBass;
    return plan;
}
static std::array<double, 2> levels(const Sound& sound, size_t from = 4096) {
    std::array<double, 2> sum{};
    for (size_t at = from; at < sound.size(); ++at) sum[at % 2] += double(sound[at]) * sound[at];
    return {10 * std::log10(sum[0] + 1e-20), 10 * std::log10(sum[1] + 1e-20)};
}

int main() {
    std::cout << std::unitbuf;
    // The transform against the sum it stands for.
    Spectrum fast{}, slow{};
    std::mt19937 random(3); std::uniform_real_distribution<float> any(-1, 1);
    for (int at = 0; at < Spectrum::kSize; ++at) { fast.re[at] = any(random); fast.im[at] = any(random); }
    for (int k = 0; k < Spectrum::kSize; ++k) {
        double re = 0, im = 0;
        for (int at = 0; at < Spectrum::kSize; ++at) { const double a = -2 * kPi * (k * at % Spectrum::kSize) / Spectrum::kSize; re += fast.re[at] * std::cos(a) - fast.im[at] * std::sin(a); im += fast.re[at] * std::sin(a) + fast.im[at] * std::cos(a); }
        slow.re[k] = float(re); slow.im[k] = float(im);
    }
    fast.transform();
    for (int at = 0; at < Spectrum::kSize; ++at) assert(std::abs(fast.re[at] - slow.re[at]) < 2e-4 && std::abs(fast.im[at] - slow.im[at]) < 2e-4);

    // Which tracks have a ring, and where it stands.
    for (const char* plain : {"", "mono", "stereo", "2.1", "3.0", "3.1", "5.1.2", "ambisonic 1", "unknown6", "fl-fr-fc", "fl-fr-bl-br-bl"}) assert(ring(plain).sources.empty());
    for (const char* surround : {"4.0", "quad", "5.0", "5.0(side)", "5.1", "5.1(side)", "6.1", "7.0", "7.1", "7.1(alsa)", "fl-fr-fc-lfe-bl-br"}) assert(!ring(surround).sources.empty());
    auto angle = [](const RoomPlan& plan, const char* name) {
        for (const auto& each : plan.sources) if (plan.channels[each.channel] == name) return std::lround(std::atan2(each.toward[0], -each.toward[2]) * 180 / kPi);
        return 999l;
    };
    const auto wide = ring("7.1"), film = ring("5.1");
    assert(angle(wide, "FL") == -30 && angle(wide, "FR") == 30 && angle(wide, "FC") == 0 && angle(wide, "BL") == -150 && angle(wide, "SR") == 90 && angle(wide, "LFE") == 999);
    assert(angle(film, "BL") == -110 && angle(ring("5.1(side)"), "SR") == 110);

    // Speakers above: half way up, in the order FFmpeg gives them, up to the largest set a film's sound comes in.
    const char* const tall = "fl-fr-fc-lfe-bl-br-sl-sr-tfl-tfr-tbl-tbr";
    for (const char* above : {"7.1(top)", "fl-fr-fc-lfe-sl-sr-tsl-tsr", "fl-fr-fc-lfe-bl-br-tfl-tfr-tbl-tbr", tall}) {
        const auto plan = ring(above); int high = 0;
        for (const auto& each : plan.sources) if (overhead(plan.channels[each.channel])) { ++high; assert(std::abs(each.toward[1] - std::sqrt(.5)) < 1e-9); }
        assert(high == (std::strlen(above) > 30 ? 4 : 2) && plan.sources.size() == plan.channels.size() - 1);
        assert(angle(plan, "TFL") == (std::strstr(above, "tfl") || above[0] == '7' ? -45 : 999) && (angle(plan, "TBR") == 135 || !std::strstr(above, "tbr")) && (angle(plan, "TSL") == -90 || !std::strstr(above, "tsl")));
    }
    assert(ring("fl-fr-fc-lfe-bl-br-sl-sr-bc").sources.empty() && ring("fl-fr-fc-tcc").sources.empty());

    // Nobody turns: exactly the measured ring that the player has always had.
    for (const char* layout : {"5.1", "7.1", "6.1"}) {
        const auto plan = ring(layout); const auto in = noise(9000, plan.channels.size(), .05f);
        Room room(plan, looking(0));
        const double wrong = off(play(room, in, plan.channels.size()), expected(plan, in));
        std::cout << layout << " still: " << wrong << " dB off\n"; assert(wrong < -75);
    }
    // Turned to a place where every speaker was measured as well.
    for (const double left : {90., -90., 180., 20., -40.}) {
        const auto in = noise(9000, 6, .05f);
        Room room(film, looking(left));
        const double wrong = off(play(room, in, 6), expected(film, in, left));
        std::cout << "turned " << left << ": " << wrong << " dB off\n"; assert(wrong < -60);
    }
    // What is above adds itself to what is around and changes nothing in it, and turns with the rest.
    {
        const auto plan = ring(tall); const auto around = noise(9000, 8, .05f); Sound in(9000 * 12);
        for (size_t at = 0; at < 9000; ++at) for (int channel = 0; channel < 8; ++channel) in[at * 12 + channel] = around[at * 8 + channel];
        Room high(plan, looking(35)), flat(ring("7.1"), looking(35));
        const auto one = play(high, in, 12), two = play(flat, around, 8);
        for (size_t at = 0; at < one.size(); ++at) assert(std::abs(one[at] - two[at]) < 1e-6);
        const auto drop = noise(24000, 12, .05f, 8); // Front left, above.
        Room still(plan, looking(0)), round(plan, looking(-90)); // Turned right it is above and behind.
        const auto before = levels(play(still, drop, 12)), after = levels(play(round, drop, 12));
        std::cout << "above front left: left ear " << before[0] - before[1] << " dB louder, " << after[0] - after[1] << " after a turn to the right\n";
        assert(before[0] - before[1] > 3 && after[0] - after[1] > 3);
        const auto voice = levels(play(still, noise(24000, 12, .05f, 2), 12)); // About as loud as from the front.
        assert(std::abs(10 * std::log10((std::pow(10, before[0] / 10) + std::pow(10, before[1] / 10)) / (std::pow(10, voice[0] / 10) + std::pow(10, voice[1] / 10)))) < 3);
        Sound recorded; play(still, drop, 12, 480, &recorded); // Sent elsewhere as stereo it is there too, at its side.
        const auto sent = levels(recorded); assert(sent[0] > -60 && sent[1] < -150);
    }
    // The size of the device's steps changes nothing, and nothing is left after a flush.
    {
        const auto in = noise(8000, 6, .05f);
        Room one(film, looking(33, 12)), two(film, looking(33, 12));
        const auto even = play(one, in, 6, 192), odd = play(two, in, 6, 77);
        assert(even == odd);
        one.reset();
        for (const float value : play(one, Sound(6 * 4000), 6)) assert(value == 0);
        one.reset(); assert(play(one, in, 6) == even);
    }
    // The voice stays at the screen: turned left it is louder in the right ear, and the other way round.
    for (const double left : {-60., -30., 30., 60.}) {
        const auto in = noise(24000, 6, .05f, 2);
        Room room(film, looking(left));
        const auto [l, r] = levels(play(room, in, 6));
        std::cout << "voice, head turned " << left << " left: right ear " << r - l << " dB louder\n";
        assert((r - l) * left > 0 && std::abs(r - l) > 3);
    }
    // Between the measured directions nothing gets quieter or jumps.
    {
        const auto in = noise(12000, 6, .05f, 2);
        double least = 1e9, most = -1e9, jump = 0; std::array<double, 2> last{};
        for (int left = 0; left <= 360; left += 3) {
            Room room(film, looking(left, 7));
            const auto now = levels(play(room, in, 6));
            const double all = 10 * std::log10(std::pow(10, now[0] / 10) + std::pow(10, now[1] / 10));
            least = std::min(least, all); most = std::max(most, all);
            if (left) for (int ear = 0; ear < 2; ++ear) jump = std::max(jump, std::abs(now[ear] - last[ear]));
            last = now;
        }
        std::cout << "all the way round: loudness " << most - least << " dB, largest step per 3 degrees " << jump << " dB\n";
        assert(jump < 2.5);
    }
    // A fast turn makes no noise of its own: a low tone stays a low tone.
    {
        Sound in(48000 * 6);
        for (int at = 0; at < 48000; ++at) in[at * 6 + 2] = float(.3 * std::sin(2 * kPi * 400 * at / 48000.));
        double clean = 0;
        for (const bool turning : {false, true}) {
            auto head = looking(0); Room room(film, head); Sound out(48000 * 2);
            for (int at = 0; at < 48000; at += 192) {
                if (turning && at % 576 == 0) { const double y = -200. * at / 48000 * kPi / 360; head->set(0, float(std::sin(y)), 0, float(std::cos(y))); }
                room.render(&in[at * 6], 192, &out[at * 2], nullptr);
            }
            double high = 0, all = 0; Biquad first = Biquad::pass(3000, true), second = first;
            for (int at = 0; at < 48000; ++at) { const double y = second.next(first.next(out[at * 2])); if (at > 4800) { high += y * y; all += double(out[at * 2]) * out[at * 2]; } }
            const double noise_level = 10 * std::log10(high / all + 1e-20);
            std::cout << (turning ? "turning 200 degrees a second" : "still") << ": above 3 kHz " << noise_level << " dB\n";
            if (turning) assert(noise_level < -60); else clean = noise_level;
        }
        assert(clean < -70);
    }
    // Loud tracks stay under the ceiling, broken samples stay out, the recording is plain stereo that does not turn.
    {
        auto in = noise(48000, 6, 1.f); in[6 * 5000 + 1] = NAN; in[6 * 6000] = INFINITY;
        Room room(film, looking(50)); Sound recorded;
        for (const float value : play(room, in, 6, 480, &recorded)) assert(std::abs(value) <= PeakGuard::kCeiling + 1e-4f);
        for (const float value : recorded) assert(std::abs(value) <= PeakGuard::kCeiling + 1e-4f);
        const auto quiet = noise(12000, 6, .05f); Room turned(film, looking(120)); play(turned, quiet, 6, 480, &recorded);
        for (size_t at = 0; at + Room::kDelay < 12000; ++at) {
            const float* from = &quiet[at * 6]; const float* got = &recorded[(at + Room::kDelay) * 2];
            assert(std::abs(got[0] - (from[0] + .7071f * (from[2] + from[4]))) < 1e-4 && std::abs(got[1] - (from[1] + .7071f * (from[2] + from[5]))) < 1e-4);
        }
    }

    // Low bass: 6 dB over a voice from the front, the same in both ears wherever the head looks, and only bass.
    {
        const auto tone = [](double pitch, int channel, float level) { Sound in(48000 * 6); for (int at = 0; at < 48000; ++at) in[at * 6 + channel] = float(level * std::sin(2 * kPi * pitch * at / 48000)); return in; };
        const auto heard = [&](const Sound& in, double left, double pitch) { // Level of one tone in both ears.
            Room room(film, looking(left)); const auto out = play(room, in, 6); std::array<double, 2> level{};
            for (int ear = 0; ear < 2; ++ear) {
                double re = 0, im = 0;
                for (int at = 24000; at < 48000; ++at) { const double a = 2 * kPi * pitch * at / 48000; re += out[at * 2 + ear] * std::cos(a); im += out[at * 2 + ear] * std::sin(a); }
                level[ear] = 20 * std::log10(std::hypot(re, im) / 12000 + 1e-12);
            }
            return level;
        };
        const auto low = tone(60, 3, .05f);
        const auto still = heard(low, 0, 60), turned = heard(low, 90, 60), front = heard(tone(60, 2, .05f), 0, 60);
        std::cout << "bass: " << still[0] - front[0] << " dB over the front\n";
        assert(std::abs(still[0] - still[1]) < .01 && std::abs(still[0] - turned[0]) < .01 && still[0] - front[0] > 5 && still[0] - front[0] < 7);
        assert(heard(tone(1000, 3, .05f), 0, 1000)[0] < front[0] - 15); // What does not belong there stays far behind.
        // The same bass in the front and in there adds up instead of cancelling out.
        for (const double pitch : {30., 45., 60., 80., 110.}) {
            auto both = tone(pitch, 2, .05f); const auto one = heard(both, 0, pitch), other = heard(tone(pitch, 3, .05f), 0, pitch); const auto more = tone(pitch, 3, .05f);
            for (size_t at = 0; at < both.size(); ++at) both[at] += more[at];
            const double whole = std::pow(10, one[0] / 20) + std::pow(10, other[0] / 20), got = std::pow(10, heard(both, 0, pitch)[0] / 20);
            std::cout << pitch << " Hz in both: " << 20 * std::log10(got / whole) << " dB short\n"; assert(got > whole * .93);
        }
        // A rumble as loud as a disc can hold takes nothing from the voice, and adds no noise of its own.
        auto both = tone(1000, 2, .3f); const auto alone = heard(both, 0, 1000); const auto rumble = tone(40, 3, .95f);
        for (size_t at = 0; at < both.size(); ++at) both[at] += rumble[at];
        const auto voice = heard(both, 0, 1000); std::cout << "voice under a rumble: " << voice[0] - alone[0] << " dB\n";
        assert(std::abs(voice[0] - alone[0]) < .1);
        Room room(film, looking(0)); const auto deep = play(room, rumble, 6); double most = 0, high = 0, all = 0; Biquad first = Biquad::pass(400, true), second = first;
        for (size_t at = 0; at < deep.size() / 2; ++at) { const double y = second.next(first.next(deep[at * 2])); most = std::max(most, std::abs(double(deep[at * 2]))); if (at > 9600) { high += y * y; all += double(deep[at * 2]) * deep[at * 2]; } }
        std::cout << "rumble: peak " << most << ", above 400 Hz " << 10 * std::log10(high / all + 1e-20) << " dB\n";
        assert(most <= PeakGuard::kCeiling + 1e-4 && most > .7 && 10 * std::log10(high / all) < -50);
        // Everything as loud as it gets.
        auto loud = noise(48000, 6, 1.f); for (size_t at = 0; at < loud.size(); at += 6) loud[at + 3] = rumble[at + 3];
        Room full(film, looking(20)); for (const float value : play(full, loud, 6)) assert(std::abs(value) <= PeakGuard::kCeiling + 1e-4f);
    }

    // A scene: what comes straight from its speakers turns, its echo does not.
    const std::string attic = "echo -9 -12 0.6 0.52 0.36 10 3 5500\nroom -4.5 0 -4.87 4.5 4.2 2.33\nseat 0 1.15 1.82\ntone -2 -1.5 0 0\n"
        "FL 1 -2.25 1.75 -4.72 0 1.15 1.82\nFR 1 2.25 1.75 -4.72 0 1.15 1.82\nFC 1 0 1.75 -4.72 0 1.15 1.82\nSL 1 -4.1 1.9 2 0 1.15 1.82\nSR 1 4.1 1.9 2 0 1.15 1.82\n";
    const std::string plain_attic = [&] { auto text = attic; text.erase(text.find("tone"), text.find("FL") - text.find("tone")); return text; }();
    const auto scene = SceneRoom::parse(plain_attic);
    assert(scene);
    {
        const auto names = track_channels("5.1"); const auto direct = scene->direct(names);
        assert(direct.size() == 5 && direct[0].delay == 0 && direct[0].toward[0] < 0 && direct[0].toward[2] < -.9);
        // The two halves are the whole the player had before.
        const auto whole = scene->ears(names), echo = scene->echo(names);
        double rest = 0, all = 0;
        for (size_t at = 0; at < whole.size(); ++at) { all += double(whole[at]) * whole[at]; rest += double(echo[at]) * echo[at]; }
        assert(rest > 0 && rest < all * .5);
        // From a seat that looks to the right at its screen everything is heard that much further left, and no louder.
        const auto side = SceneRoom::parse(plain_attic + "front 40\n"); const auto seen = side->direct(names);
        for (size_t at = 0; at < direct.size(); ++at) {
            const auto &was = direct[at].toward, &is = seen[at].toward;
            const double before = std::atan2(was[0], -was[2]), after = std::atan2(is[0], -is[2]);
            assert(std::abs(std::remainder(before - after, 2 * 3.14159265358979) * 180 / 3.14159265358979 - 40) < .01 && std::abs(was[1] - is[1]) < 1e-12);
            assert(direct[at].gain == seen[at].gain && direct[at].delay == seen[at].delay);
        }
        const auto moved = side->ears(names); double left = 0, right = 0; // The voice comes in at the left ear first and louder, its echo with it.
        for (size_t at = 4; at + 1 < moved.size(); at += 10) { left += double(moved[at]) * moved[at]; right += double(moved[at + 1]) * moved[at + 1]; }
        assert(left > right * 1.5 && SceneRoom::parse(plain_attic + "front 0\n")->ears(names) == whole && !SceneRoom::parse(plain_attic + "front\n"));
        auto stage = std::make_shared<Stage>(looking(0));
        stage->ask(plain_attic, scene);
        auto plan = stage->open("fl-fr-dl-dr"); assert(plan && plan->echo == 2 && plan->channels.size() == 4 && plan->sources.size() == 2 && plan->bass > 0);
        assert(stage->state().open && stage->state().current && stage->state().renders && stage->state().echo);
        Room room(*plan, looking(90)); Sound in(4 * 6000); in[2] = .5f; in[4 * 3000 + 3] = .25f;
        const auto out = play(room, in, 4);
        for (size_t at = 0; at < out.size(); ++at) assert(std::abs(out[at] - (at == Room::kDelay * 2 ? .5f : at == (Room::kDelay + 3000) * 2 + 1 ? .25f : 0)) < 1e-5);
        stage->closed(); assert(!stage->state().renders && !stage->state().echo);
        // Overhead speakers in it: straight from above, no echo of their own, no change to the others.
        const auto high = track_channels(tall); const auto placed = scene->direct(high);
        assert(scene->heard(high) == scene->heard(track_channels("7.1")) && placed.size() == 11);
        const auto usual = scene->direct(track_channels("7.1"));
        for (size_t at = 0; at < usual.size(); ++at) assert(placed[at].toward == usual[at].toward && placed[at].gain == usual[at].gain && placed[at].delay == usual[at].delay);
        assert(placed[7].gain == 1 && placed[7].delay == 0 && placed[7].toward[0] < 0 && placed[7].toward[1] > .7 && placed[7].toward[2] < 0);
        // FFmpeg puts the two of the echo before TSL and TSR, behind all the others.
        plan = stage->open("fl-fr-fc-lfe-sl-sr-dl-dr-tsl-tsr"); assert(plan && plan->echo == 6 && plan->channels.size() == 10 && plan->channels[8] == "TSL");
        for (const auto& each : plan->sources) assert(each.channel < 6 || (each.channel > 7 && overhead(plan->channels[each.channel])));
        plan = stage->open(std::string(tall) + "-dl-dr"); assert(plan && plan->echo == 12 && plan->channels.size() == 14 && plan->sources.size() == 11);
        stage->closed();
        plan = stage->open("mono"); assert(plan && plan->echo < 0 && !stage->state().echo && plan->sources.size() == 1); // The echo follows with the next opening.
        assert(!stage->open("ambisonic 1") && !stage->state().renders && stage->state().current);
        stage->ask(std::string(Stage::kAround), {}); assert(!stage->state().current);
        assert(!stage->open("stereo") && stage->open("5.1") && stage->state().renders && stage->state().current);
        assert(!stage->open("fl-fr-fc-bl-br-dl-dr")); // Another scene's filter is still there: wait for the next opening.
        stage->ask("", {}); assert(!stage->open("5.1") && !stage->state().renders);
        assert(scene->bass() > .3 && scene->bass() < 3 && SceneRoom::parse(plain_attic + "band 110 11000\n")->bass() == 0); // A television has none.
    }
    // Finer than a wish: the head's direction survives its short form.
    {
        const auto turn = looking(123.4, -20)->get(); double size = 0; for (const float part : turn) size += part * part;
        assert(std::abs(size - 1) < 1e-3); HeadTurn none; assert(none.get()[3] == 1);
        none.set(NAN, 0, 0, 1); assert(none.get()[3] == 1); none.set(0, 0, 0, 0); assert(none.get()[3] == 1);
    }
    {
        const auto in = noise(48000, 8, .05f); auto head = looking(0); Room room(wide, head); Sound out(96000);
        for (const bool turning : {false, true}) {
            const auto from = std::chrono::steady_clock::now();
            for (int at = 0; at < 48000; at += 192) {
                if (turning) { const double y = at / 48000.; head->set(0, float(std::sin(y)), 0, float(std::cos(y))); }
                room.render(&in[at * 8], 192, &out[at * 2], &out[at * 2]);
            }
            std::cout << "7.1, " << (turning ? "turning" : "still") << ": " << std::chrono::duration<double>(std::chrono::steady_clock::now() - from).count() * 100 << " % of a core here\n";
        }
    }
    // Other people's ears: as loud on the whole, voices in the middle, the low bass adds up as before, but front
    // and back sound different in another way than with the ordinary ones.
    assert(EarMap::kEveryone == 5);
    {
        const auto in = noise(24000, 6, .05f, 2);
        const Sound ordinary = [&] { Room room(film, looking(40)); return play(room, in, 6); }();
        const auto at = [](int whose, double angle, double up) {
            EarMap::Filter one; const double flat = std::cos(up * kPi / 180);
            EarMap::get(whose).aim({float(flat * std::sin(angle * kPi / 180)), float(std::sin(up * kPi / 180)), float(-flat * std::cos(angle * kPi / 180))}, 1, one);
            return one;
        };
        // Decibels in thirds of an octave, or any other band, as a voice or music is spread.
        const auto level = [](const EarMap::Filter& one, int ear, double from, double to) {
            double sum = 0, weight = 0;
            for (int bin = std::max(1, int(std::lround(from * Spectrum::kSize / 48000))); bin <= std::lround(to * Spectrum::kSize / 48000); ++bin) {
                sum += (std::pow(one.re[ear][bin], 2) + std::pow(one.im[ear][bin], 2)) / bin; weight += 1. / bin;
            }
            return 10 * std::log10(sum / weight);
        };
        // How the change from front to back sounds in the bands that tell them apart.
        const auto turned_round = [&](int whose) {
            std::vector<double> change;
            for (const int angle : {0, 30, 60}) for (double pitch = 1000; pitch < 14000; pitch *= std::pow(2, 1. / 3))
                change.push_back(level(at(whose, angle, 0), 1, pitch, pitch * 1.26) - level(at(whose, 180 - angle, 0), 1, pitch, pitch * 1.26));
            return change;
        };
        for (int whose = 1; whose < EarMap::kEveryone; ++whose) {
            const auto from = std::chrono::steady_clock::now();
            EarMap::choose(whose);
            const double took = std::chrono::duration<double>(std::chrono::steady_clock::now() - from).count() * 1000;
            double most = 0, deep = 0, middle = 0;
            for (int angle = -180; angle < 180; angle += 15) for (const int up : {-30, 0, 30}) {
                const auto usual = at(0, angle, up), own = at(whose, angle, up), across = at(whose, -angle, up);
                std::array<double, 2> loud{};
                for (int ear = 0; ear < 2; ++ear) {
                    loud[0] += std::pow(10, level(usual, ear, 100, 8000) / 10); loud[1] += std::pow(10, level(own, ear, 100, 8000) / 10);
                    deep = std::max(deep, std::abs(level(own, ear, 90, 190) - level(usual, ear, 90, 190)));
                    middle = std::max(middle, std::abs(level(own, ear, 100, 8000) - level(across, 1 - ear, 100, 8000)));
                }
                most = std::max(most, std::abs(10 * std::log10(loud[1] / loud[0])));
            }
            // The timing of low notes against the ordinary ears: what the low bass channel has to add up with.
            const auto usual = at(0, 0, 0), own = at(whose, 0, 0); double apart = 0;
            for (const int bin : {1, 2}) apart = std::max(apart, std::abs(std::remainder(std::atan2(own.im[0][bin], own.re[0][bin]) - std::atan2(usual.im[0][bin], usual.re[0][bin]), 2 * kPi)) * 180 / kPi);
            double other = 0; const auto here = turned_round(whose), there = turned_round(0);
            for (size_t each = 0; each < here.size(); ++each) other += std::abs(here[each] - there[each]) / here.size();
            Room room(film, looking(40)); const auto heard = play(room, in, 6);
            const double differs = off(heard, Sound(ordinary.begin() + Room::kDelay * 2, ordinary.end()));
            std::cout << "ears " << whose << ": at most " << most << " dB louder or quieter, " << deep << " dB in the bass, low notes " << apart << " degrees apart, front against back "
                      << other << " dB another way, " << differs << " dB apart, made in " << took << " ms\n";
            assert(most < 2.5 && deep < .6 && middle < 1e-3 && apart < 20 && other > 1.5 && differs > -12);
        }
        // Chosen while something plays: a short cross-fade, and from then on as if they had always been these.
        Sound tone(6 * 24000); for (size_t at = 0; at < 24000; ++at) tone[at * 6 + 2] = float(.2 * std::sin(2 * kPi * 440 * at / 48000));
        EarMap::choose(0); Room room(film, looking(40)); Sound first(tone.begin(), tone.begin() + 6 * 12000), second(tone.begin() + 6 * 12000, tone.end());
        auto heard = play(room, first, 6); EarMap::choose(2); const auto rest = play(room, second, 6); heard.insert(heard.end(), rest.begin(), rest.end());
        double jump = 0, step = 0;
        for (size_t at = 2048; at + 2 < heard.size(); ++at) (at > 23000 && at < 26000 ? jump : step) = std::max(at > 23000 && at < 26000 ? jump : step, std::abs(double(heard[at + 2]) - heard[at]));
        std::cout << "new ears while playing: steps " << jump << " against " << step << "\n"; assert(jump < step * 1.3);
        Room large(film, looking(40)); const auto always = play(large, tone, 6);
        assert(std::equal(always.end() - 8000, always.end(), heard.end() - 8000, [](float one, float two) { return std::abs(one - two) < 1e-5; }));
        for (const int back : {0, 7, -1}) { EarMap::choose(back); Room again(film, looking(40)); assert(play(again, in, 6) == ordinary); }
        // The knocks to try them with: from the front on to the right, whoever's ears the films are played for.
        EarMap::choose(3);
        for (int whose = 0; whose < EarMap::kEveryone; ++whose) {
            const auto round = ears_round(whose); assert(round.size() == size_t(kEarSteps) * kEarKnock * 2);
            double peak = 0, early = 0; std::vector<double> lean, loud;
            for (int step = 0; step < kEarSteps; ++step) {
                std::array<double, 2> sum{}; double most = 0, first = 1e9;
                const auto* knock = round.data() + size_t(step) * kEarKnock * 2;
                for (int at = 0; at < kEarKnock * 2; ++at) { const double value = knock[at] / 32768.; sum[at % 2] += value * value; most = std::max(most, std::abs(value)); }
                for (int at = 0; at < kEarKnock * 2; ++at) if (std::abs(knock[at] / 32768.) > most * .1) { first = at / 2; break; }
                early = std::max(early, first); peak = std::max(peak, most);
                assert(std::abs(knock[kEarKnock * 2 - 1]) < 40 && std::abs(knock[kEarKnock * 2 - 2]) < 40); // It has died away.
                lean.push_back(10 * std::log10(sum[1] / sum[0])); loud.push_back(10 * std::log10(sum[0] + sum[1]));
            }
            std::cout << "knocks " << whose << ": right ear louder by"; for (const double value : lean) std::cout << " " << std::lround(value);
            std::cout << " dB, " << *std::max_element(loud.begin(), loud.end()) - *std::min_element(loud.begin(), loud.end()) << " dB between the loudest and the softest, peak " << peak << ", heard after " << early << " samples\n";
            assert(std::abs(lean[0]) < .1 && std::abs(lean[12]) < .1 && lean[6] > 6 && lean[18] < -6 && peak > .2 && peak < .86 && early < 400);
        }
        assert(&EarMap::now() == &EarMap::get(3));
        EarMap::choose(0);
    }
    std::cout << "Room: directions, turning, flushing, ceiling, recording, scenes and wishes passed" << std::endl;
}
