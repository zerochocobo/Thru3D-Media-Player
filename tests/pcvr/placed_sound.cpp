// Changing the place of a film's sound must neither click nor leave a hole, however long its packets are.
#include "pcvr_surround.h"
#include <cstdio>
#include <random>
#include <thread>
using namespace pcvr;

static const std::string kHall = "room -10 0 -12 10 8 12\nseat 0 1.2 2\necho -8 -12 0.5 0.4 0.3 20 2 4000\nshelf 1\ntrim 0\nbass 0\n"
    "FL 1 -4 2 -11 0 1 2\nFR 1 4 2 -11 0 1 2\nFC 1 0 2 -11 0 1 2\nSL .7 -9 3 0 0 1 2\nSL .7 -9 3 4 0 1 2\n"
    "SR .7 9 3 0 0 1 2\nSR .7 9 3 4 0 1 2\nBL .7 -3 3 11 0 1 2\nBR .7 3 3 11 0 1 2\n";

struct Part { std::string place, layout; int length; };

int main() {
    constexpr double kTurn = 2 * 3.14159265358979323846 * 220 / 48000;
    int failed = 0;
    std::vector<std::vector<Part>> films;
    std::vector<std::string> names;
    std::vector<int> lengths;
    for (const int length : {1024, 40, 1536}) {
        const std::string packets = "packets of " + std::to_string(length) + ", ";
        for (const char *layout : {"5.1", "7.1", "stereo"}) {
            std::vector<Part> film;
            for (const std::string &place : {std::string(), std::string("surround"), kHall, std::string(), kHall, std::string("surround"), std::string()}) film.push_back({place, layout, 48000});
            films.push_back(film); lengths.push_back(length); names.push_back(packets + layout);
        }
        // A broadcast that changes its channels, also just after the listener has changed the place.
        films.push_back({{kHall, "5.1", 48000}, {kHall, "stereo", 48000}, {kHall, "5.1", 48000}, {kHall, "7.1", 24000}, {kHall, "5.1", 24000}});
        lengths.push_back(length); names.push_back(packets + "other channels in the hall");
        films.push_back({{"surround", "7.1", 48000}, {"surround", "stereo", 24000}, {"surround", "5.1", 48000}, {"", "5.1", length}, {"", "stereo", 24000}, {kHall, "7.1", 24000}, {"", "7.1", length}, {"", "stereo", 24000}});
        lengths.push_back(length); names.push_back(packets + "other channels in the ring");
    }
    for (size_t each = 0; each < films.size(); ++each) {
        FilmSound film;
        PlacedMix mix(false);
        std::vector<float> heard;
        int64_t at = 0;
        double spent = 0;
        for (const auto &[place, layout, frames] : films[each]) {
            const int length = lengths[each];
            const int tracks = layout[0] == '5' ? 6 : layout[0] == '7' ? 8 : 2;
            film.ask(place);
            for (int done = 0; done < frames; done += length) {
                std::vector<std::vector<float>> rows(tracks, std::vector<float>(length));
                std::vector<const float *> channels;
                std::vector<float> two(size_t(length) * 2);
                for (int i = 0; i < length; ++i) two[i * 2] = two[i * 2 + 1] = rows[0][i] = rows[1][i] = float(.2 * std::sin(kTurn * (at + i)));
                for (const auto &row : rows) channels.push_back(row.data());
                PlacedSound placed;
                film.apply(layout, channels.data(), tracks, length, placed);
                const auto before = std::chrono::steady_clock::now();
                if (!mix.passes(placed)) mix.play(placed, length, two.data());
                spent += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - before).count();
                heard.insert(heard.end(), two.begin(), two.end());
                at += length;
                if (done % 4800 < length) std::this_thread::sleep_for(std::chrono::milliseconds(2)); // Places are made beside the film.
            }
        }
        double step = 0, quiet = 9, loud = 0;
        for (size_t i = 2; i < heard.size(); ++i) step = std::max(step, double(std::abs(heard[i] - heard[i - 2])));
        for (size_t from = 9600; from + 960 < heard.size(); from += 480) { // Ten milliseconds at a time.
            double sum = 0;
            for (size_t i = from; i < from + 960; i += 2) sum += double(heard[i]) * heard[i];
            quiet = std::min(quiet, std::sqrt(sum / 480)); loud = std::max(loud, std::sqrt(sum / 480));
        }
        const double wave = loud * std::sqrt(2.) * kTurn;
        const bool fine = step < wave * 1.5 && quiet > loud * .25;
        failed += !fine;
        std::printf("%s %s: step %.4f, the wave's own %.4f, level %.3f to %.3f, %.1f ms for each second\n", fine ? "ok" : "FAILED",
            names[each].c_str(), step, wave, quiet, loud, spent / (at / 48000.));
    }
    // A voice stays where it is while the head turns: 60 degrees to the left bring it to the right ear.
    double ears[2][2]{};
    for (const bool turned : {false, true}) {
        FilmSound film;
        PlacedMix mix(false);
        film.ask("surround");
        head_turn(false)->set(0, turned ? -.5f : 0, 0, turned ? .8660254f : 1);
        for (int packet = 0; packet < 40; ++packet) {
            std::vector<float> voice(1024), none(1024), two(2048);
            for (int i = 0; i < 1024; ++i) voice[i] = float(.2 * std::sin(kTurn * 6 * (packet * 1024 + i)));
            const float *const channels[6] = {none.data(), none.data(), voice.data(), none.data(), none.data(), none.data()};
            PlacedSound placed;
            film.apply("5.1(side)", channels, 6, 1024, placed);
            if (!mix.passes(placed)) mix.play(placed, 1024, two.data());
            if (packet > 10) for (int i = 0; i < 2048; ++i) ears[turned][i % 2] += double(two[i]) * two[i];
        }
    }
    const double ahead = 10 * std::log10(ears[0][1] / ears[0][0]), aside = 10 * std::log10(ears[1][1] / ears[1][0]);
    const bool stays = std::abs(ahead) < .5 && aside > 3;
    failed += !stays;
    std::printf("%s a voice ahead %.1f dB, with the head turned to the left %.1f dB louder on the right\n", stays ? "ok" : "FAILED", ahead, aside);
    // In a hall every channel comes from its own side, whichever way the decoder names the layout.
    for (const auto &[layout, names] : {std::pair<std::string, std::string>{"5.1", "LRC.LR"}, {"5.1(side)", "LRC.LR"}, {"7.1", "LRC.LRLR"}, {"stereo", "LR"}})
        for (size_t track = 0; track < names.size(); ++track) {
            if (names[track] == '.') continue;
            FilmSound film;
            PlacedMix mix(false);
            film.ask(kHall);
            head_turn(false)->set(0, 0, 0, 1);
            std::mt19937 dice(7);
            std::normal_distribution<float> hiss(0, .1f);
            double level[2]{};
            for (int packet = 0; packet < 120; ++packet) {
                std::vector<float> voice(1024), none(1024), two(2048);
                for (auto &value : voice) value = hiss(dice);
                std::vector<const float *> channels(names.size(), none.data());
                channels[track] = voice.data();
                PlacedSound placed;
                film.apply(layout, channels.data(), int(names.size()), 1024, placed);
                if (!mix.passes(placed)) mix.play(placed, 1024, two.data());
                if (packet > 50) for (int i = 0; i < 2048; ++i) level[i % 2] += double(two[i]) * two[i];
            }
            const double lean = 10 * std::log10(level[0] / level[1]);
            const bool right = names[track] == 'C' ? std::abs(lean) < 1.5 : names[track] == 'L' ? lean > 1.5 : lean < -1.5;
            failed += !right;
            std::printf("%s channel %d of %s in the hall: %.1f dB louder on the left\n", right ? "ok" : "FAILED", int(track), layout.c_str(), lean);
        }
    std::printf(failed ? "PCVR_PLACED_SOUND_FAILED\n" : "PCVR_PLACED_SOUND_OK\n");
    return failed;
}
