// A film's channels must come out of pcvr_speakers.h as they went in, whatever rate and volume the engine gave the marks.
#include "pcvr_speakers.h"
#include <cstdio>
#include <random>
#include <string>
using namespace pcvr;

struct Two { float left, right; };
constexpr double kPi = 3.14159265358979323846;
static float tone(int channel, double at) { return float(.4 * std::sin(2 * kPi * (channel == 9 ? 9000 : 300 + 400 * channel) * at / 48000)); }

int main() {
    int failed = 0;
    const auto check = [&](bool ok, const std::string &what) { if (!ok) { ++failed; std::printf("FAILED %s\n", what.c_str()); } };
    for (const double rate : {48000., 44100., 96000.}) for (const float volume : {1.f, .37f, 1e-4f}) for (const double speed : {1., 1.5}) {
        SpeakerLine line;
        std::vector<Two> marks;
        constexpr int kPacket = 1024, kPackets = 200; // three times around the ring
        double at = 0, worst = 0, sum = 0, all = 0;
        int lost = 0, heard = 0;
        const double step = 48000 / rate * speed;
        std::vector<float> places;
        for (int packet = 0; packet < kPackets; ++packet) {
            std::vector<float> rows(size_t(SpeakerLine::kWide) * kPacket), mix(size_t(kPacket) * 2);
            for (int i = 0; i < kPacket; ++i) {
                for (int channel = 0; channel < SpeakerLine::kWide; ++channel) rows[size_t(channel) * kPacket + i] = tone(channel, double(packet) * kPacket + i);
                mix[2 * i] = tone(8, double(packet) * kPacket + i); mix[2 * i + 1] = tone(9, double(packet) * kPacket + i);
            }
            line.put(rows.data(), mix.data(), kPacket);
            for (int i = 0; i < kPacket; ++i) marks.push_back({mix[2 * i], mix[2 * i + 1]});
            while (at + 512 * step + 1 < double(marks.size())) { // what the engine hands on, a block at a time
                Two block[512];
                for (int i = 0; i < 512; ++i) {
                    const double from = at + i * step;
                    const int whole = int(from);
                    const float part = float(from - whole);
                    const Two a = marks[whole], b = marks[whole + 1];
                    block[i] = {(a.left + (b.left - a.left) * part) * volume, (a.right + (b.right - a.right) * part) * volume};
                }
                SpeakerLine::find(block, 512, places);
                for (int i = 0; i < 512; ++i) {
                    if (places[i] < 0) { ++lost; continue; }
                    for (int pair = 0; pair < 5; ++pair) {
                        const auto f = line.take(places[i], SpeakerLine::volume(block[i].right), 2 * pair);
                        for (int side = 0; side < 2; ++side) {
                            const double from = at + i * step;
                            const int whole = int(from);
                            const double part = from - whole; // the engine draws straight lines between two frames too
                            const double want = (tone(2 * pair + side, whole) * (1 - part) + tone(2 * pair + side, whole + 1) * part) * volume;
                            const double off = (side ? f.right : f.left) - want;
                            worst = std::max(worst, std::abs(off) / volume); sum += off * off; all += want * want; ++heard;
                        }
                    }
                }
                at += 512 * step;
            }
        }
        const double quiet = 10 * std::log10(sum / all);
        const auto name = std::to_string(int(rate)) + " Hz, volume " + std::to_string(volume) + ", speed " + std::to_string(speed);
        std::printf("%s: %d values, lost %d, error %.0f dB, worst %.5f\n", name.c_str(), heard, lost, quiet, worst);
        check(heard > 100000 && lost == 0 && quiet < -55 && worst < .01, name);
    }
    // Ordinary sound must never be taken for marks.
    std::mt19937 dice(7);
    std::normal_distribution<float> noise(0, .002f);
    std::vector<Two> plain(1 << 16);
    std::vector<float> places;
    for (int kind = 0; kind < 4; ++kind) {
        for (size_t i = 0; i < plain.size(); ++i) {
            const float wave = float(.003 * std::sin(i * .01));
            plain[i] = kind == 0 ? Two{0, 0} : kind == 1 ? Two{wave, wave} : kind == 2 ? Two{noise(dice), noise(dice)} : Two{.001f, .002f};
        }
        SpeakerLine::find(plain.data(), int(plain.size()), places);
        check(std::all_of(places.begin(), places.end(), [](float at) { return at < 0; }), "plain sound " + std::to_string(kind));
    }
    std::printf("%s\n", failed ? "FAILED" : "OK");
    return failed != 0;
}
