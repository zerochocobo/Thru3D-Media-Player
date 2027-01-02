// Build this file alone as a C++17 host executable.
#include "../../native/ps5-stream/ps5_shake.h"
#undef NDEBUG
#include <cassert>
#include <cmath>
#include <functional>
#include <iostream>
#include <vector>

constexpr double kPi = 3.14159265358979;

// The strengths a gamepad is told while the game plays [wave] for 600 ms, looked at every 50 ms.
static std::vector<int> told(const std::function<double(double)>& wave, int intensity = 1) {
    PadWave pad;
    std::vector<int> levels;
    for (int packet = 0; packet < 60; ++packet) {
        int16_t sound[60];
        for (int i = 0; i < 30; ++i) {
            sound[i * 2] = static_cast<int16_t>(std::lround(32767 * wave((packet * 30 + i) / 3000.0)));
            sound[i * 2 + 1] = 0;
        }
        pad.packet(reinterpret_cast<const uint8_t*>(sound), sizeof sound, packet * 10);
        if (packet % 5 == 4) {
            const int both = PadWave::both(pad.look(packet * 10, {}), intensity);
            assert((both & 255) == 0); // the right grip stays still
            levels.push_back(both >> 8);
        }
    }
    return levels;
}
static double mean(const std::vector<int>& of) {
    double sum = 0;
    for (int v : of) sum += v;
    return sum / of.size() / 255;
}
static double most(const std::vector<int>& of) { return *std::max_element(of.begin(), of.end()) / 255.0; }

int main() {
    const auto steady = [](double a) { return [a](double t) { return a * std::sin(2 * kPi * 160 * t); }; };
    const auto taps = [](double a, double hz) { return [a, hz](double t) {
        return a * std::sin(2 * kPi * 160 * t) * std::exp(-std::fmod(t * hz, 1) / hz * 120); }; };
    const auto slow = [](double a, double hz) { return [a, hz](double t) { return a * std::sin(2 * kPi * hz * t); }; };
    // The stronger the game, the stronger the hand, from nothing to half for the loudest sine.
    double before = -1;
    for (double a : {.02, .1, .2, .4, .6, .8, 1.}) { const double now = mean(told(steady(a))); assert(now >= before); before = now; }
    assert(before > .42 && before < .55);
    // The faint wave under a walk, which shook the gamepad without an end, is nothing now.
    for (double a : {.01, .03, .05, .08}) assert(most(told(steady(a))) == 0);
    // A step on top of it is felt, and lightly.
    assert(most(told(steady(.2))) > .01 && most(told(steady(.2))) < .06);
    assert(most(told(steady(.4))) > .07 && most(told(steady(.4))) < .15);
    // Short taps, as of an engine or a road, stay light. Each of them held made 72 % and 38 %.
    assert(most(told(taps(1, 20))) > .02 && most(told(taps(1, 20))) < .1);
    assert(most(told(taps(1, 8))) > .02 && most(told(taps(1, 8))) < .1);
    // The grips do not move for a wave that stands still, and little for a slow one.
    assert(told([](double) { return .5; }).back() == 0);
    assert(mean(told(slow(.5, 10))) < mean(told(steady(.5))) / 5);
    // The console's own setting.
    const double strong = mean(told(steady(.8)));
    assert(std::abs(mean(told(steady(.8), 2)) - strong / 2) < .01 && std::abs(mean(told(steady(.8), 3)) - strong / 3) < .01);
    assert(mean(told(steady(.8), 0)) == 0);
    assert(PadWave::both(0xff01, 1) == 0xff01 && PadWave::both(0xff01, 2) == (127 << 8 | 1) && PadWave::both(0xffff, 0) == 0);
    // Silence and noise are no vibration.
    assert(most(told(steady(0))) == 0 && most(told(steady(.002))) == 0);

    // The curve alone, and another one for a comparison on a headset.
    assert(PadWave::felt(0, {}) == 0 && PadWave::felt(16, {}) == 0 && PadWave::felt(30, {}) == 8 && PadWave::felt(255, {}) == 255);
    assert(PadWave::felt(30, {0, 10, 100}) == 30 && PadWave::felt(30, {0, 10, 50}) == 15 && PadWave::felt(200, {0, 10, 300}) == 255);

    PadWave pad;
    const PadWave::Curve even{0, 10, 100};
    assert(pad.look(1000, even) == 0);
    int16_t loud[60];
    for (int i = 0; i < 60; ++i) loud[i] = i / 2 % 2 ? 16384 : -16384;
    const auto bytes = reinterpret_cast<const uint8_t*>(loud);
    pad.packet(bytes, sizeof loud, 1000);
    const int level = pad.look(1010, even);
    assert((level & 255) > 110 && (level & 255) <= 128 && level == (level & 255) * 0x10101);
    // A late packet makes no gap, a game that has stopped does.
    assert(pad.look(1149, even) == level);
    assert(pad.look(1150, even) == 0);
    pad.packet(bytes, sizeof loud, 2000);
    pad.reset();
    assert(pad.look(2001, even) == 0);
    pad.packet(bytes, 0, 3000);
    assert(pad.look(3001, even) == 0);
    // The record keeps what the game asked for where the gamepad is told nothing.
    for (int i = 0; i < 60; ++i) loud[i] = i / 2 % 2 ? 1500 : -1500;
    pad.packet(bytes, sizeof loud, 4000);
    assert(pad.look(4001, {}) >> 16 > 8 && (pad.look(4001, {}) & 0xffff) == 0);
    for (int i = 0; i < 60; ++i) loud[i] = i / 2 % 2 ? 32767 : -32768;
    pad.packet(bytes, sizeof loud, 5000);
    assert((pad.look(5001, even) & 255) > 220);
    std::cout << "ps5 shake passed\n";
}
