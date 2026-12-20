#include "../../native/mpv/whisper_audio.h"
#include <cassert>
#include <cmath>
#include <iostream>

int main() {
    using Filter = quest::WhisperAudio;
    assert(!Filter::valid(-101) && !Filter::valid(101));
    assert(Filter::valid(-100) && Filter::valid(100));
    assert(std::abs(Filter::db(100) - 13.9794) < .0001);
    double cut = 0, scale = 1, mix = 0;
    bool ready = true;
    int adds = 0, removes = 0;
    Filter filter([&](const std::vector<std::string>& args) {
        if (args[0] == "set") {
            assert(args[1] == "volume-gain");
            cut = std::stod(args[2]);
            assert(cut <= 0 && cut >= -14);
        } else if (args[0] == "af") {
            if (args[1] == "add") {
                ++adds;
                assert(args[2] == Filter::graph());
            } else {
                ++removes;
                assert(args[1] == "remove" && args[2] == "@thru_whisper");
                scale = 1; mix = 0;
            }
        } else {
            assert(args[0] == "af-command" && args[1] == "thru_whisper");
            if (!ready) return -1;
            assert(args[3].find(',') == std::string::npos);
            if (args[2] == "mix") {
                assert(args[4] == "acompressor");
                mix = std::stod(args[3]);
            } else {
                assert(args[2] == "volume" && args[4] == "volume");
                scale = std::stod(args[3]);
            }
        }
        return 0;
    });
    auto advance = [&](int start, int end, bool playing = true) {
        for (int t = start; t <= end; t += 15) filter.tick(t, playing);
    };
    auto gain = [&] { return std::pow(10., cut / 20) * scale; };
    filter.request(-100, false, 1, 0);
    filter.tick(0, false);
    assert(std::abs(gain() - .2) < 1e-7 && !adds && filter.serial == 1);
    for (int t = 100; t < 1000; t += 100) {
        filter.invalidate(t);
        filter.tick(t);
        assert(std::abs(gain() - .2) < 1e-7 && filter.serial == 1);
    }
    ready = false;
    filter.request(-100, true, 2, 1000);
    advance(1000, 6000, false);
    assert(filter.pending() && filter.serial == 1 && cut < -13.97);
    ready = true;
    advance(6100, 6300);
    assert(filter.enhanced && filter.step == -100 && mix == .5 && scale == 2);
    for (int t = 6400; t < 7000; t += 50) {
        filter.invalidate(t);
        filter.tick(t);
        assert(cut < -13.97 && gain() <= .40001);
    }
    filter.request(-100, false, 3, 7000);
    advance(7000, 7200);
    assert(removes == 1 && cut < -13.97 && scale == 1);
    for (int direction : {1, -1}) {
        const int start = direction > 0 ? 7300 : 7600;
        filter.request(direction * 100, false, direction > 0 ? 4 : 5, start);
        double previous = gain();
        for (int i = 0; i <= 12; ++i) {
            filter.tick(start + i * 15);
            assert(direction * (gain() - previous) >= -1e-7);
            assert(scale <= 1 || cut == 0);
            previous = gain();
        }
        assert(std::abs(previous - (direction > 0 ? 5.0 : .2)) < 1e-6);
    }
    filter.request(100, true, 6, 8000);
    advance(8000, 8200);
    assert(filter.serial == 6 && mix == .5 && scale == 10);
    filter.request(0, false, 7, 8300);
    advance(8300, 8350);
    filter.request(30, true, 8, 8360);
    advance(8360, 8600);
    assert(filter.serial == 8 && filter.step == 30 && filter.enhanced);
    assert(adds == 3 && removes == 2);
    ready = false;
    filter.invalidate(8700);
    filter.request(-100, true, 9, 8700);
    advance(8700, 10900);
    assert(!filter.pending() && !filter.error.empty() && !filter.enhanced);
    assert(filter.serial == 9 && filter.step == -100 && cut < -13.97);
    ready = true;
    filter.request(0, false, 10, 11000);
    advance(11000, 11200);
    assert(filter.serial == 10 && filter.error.empty() && gain() == 1);
    double prior = gain();
    for (int i = 1; i <= 20; ++i) {
        const int now = 11300 + i * 15;
        filter.request(5 * i, false, 10 + i, now);
        filter.tick(now);
        assert(gain() >= prior);
        prior = gain();
    }
    assert(gain() > 2 && gain() < 5); // Already audible during the drag.
    advance(11615, 11800);
    assert(filter.serial == 30 && gain() == 5);
    filter.request(50, false, 31, 11900);
    filter.tick(11900);
    filter.request(-100, false, 32, 11901);
    filter.tick(11901, false);
    assert(cut < -13.97 && gain() < .201); // Paused early retarget protects first buffer.
    std::cout << "File gain, seek-safe attenuation, crossover, boost and failure recovery passed" << std::endl;
}
