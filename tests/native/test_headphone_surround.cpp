#include "../../native/mpv/headphone_surround.h"
#undef NDEBUG
#include <cassert>
#include <fstream>
#include <iostream>
#include <iterator>
using quest::audio::HeadphoneSurround;
using quest::audio::SceneRoom;
using quest::audio::SurroundRoom;

static std::string read(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), {}};
}
static const std::string kRing = "surround";

// With a folder: checks the filter's life cycle there. With a layout after it: writes its ears and prints its
// graph, for the scene in the file and at the rate that may follow.
int main(int count, char** args) {
    const std::string folder = count > 1 ? args[1] : ".";
    if (count > 2) {
        std::string graph;
        HeadphoneSurround filter([&](const std::vector<std::string>& line) { if (line[1] == "add") graph = line[2]; return 0; });
        filter.request(count > 3 ? read(args[3]) : kRing, folder, 1);
        filter.update(args[2], count > 4 ? std::atoi(args[4]) : 48000, 0, true);
        std::cout << graph; return graph.empty() ? 1 : 0;
    }
    for (const char* plain : {"", "mono", "stereo", "2.1", "3.0", "3.1", "5.1.2", "ambisonic 1", "unknown6", "fl-fr-fc", "fl-fr-bl-br-bl"})
        assert(!SurroundRoom::of(plain));
    for (const char* surround : {"4.0", "quad", "5.0", "5.0(side)", "5.1", "5.1(side)", "6.1", "7.0", "7.1", "7.1(alsa)", "fl-fr-fc-lfe-bl-br"})
        assert(SurroundRoom::of(surround));
    const auto room = SurroundRoom::of("7.1");
    assert(room.map() == "FL|FR|FC|LFE|BL|BR|SL|SR");
    assert(room.speakers[0].angle == 30 && room.speakers[1].angle == -30 && room.speakers[4].angle == 150 && room.speakers[7].angle == -90);
    assert(SurroundRoom::of("5.1").speakers[4].angle == 110 && SurroundRoom::of("5.1(side)").speakers[5].angle == -110);
    assert(room.ears().size() == 44 + 256 * 16 * 4);

    std::vector<std::vector<std::string>> calls; bool ready = true, accept = true;
    HeadphoneSurround filter([&](const std::vector<std::string>& line) {
        calls.push_back(line);
        if (line[0] == "af-command") return ready ? 0 : -1;
        return line[1] == "add" && !accept ? -1 : 0;
    });
    auto run = [&](const char* layout, int from, int to, bool playing = true) { for (int now = from; now <= to; now += 100) filter.update(layout, 48000, now, playing); };
    run("5.1", 0, 1000); assert(calls.empty()); // Off: the player is never told anything.
    filter.request(kRing, folder, 1);
    run("stereo", 1100, 2000); assert(calls.empty() && !filter.active() && filter.error.empty());
    run("", 2100, 2200); assert(calls.empty());
    run("5.1", 2300, 2600); assert(calls[0][1] == "add" && filter.active());
    assert(calls[0][2].find("map=FL|FR|FC|LFE|BL|BR:") != std::string::npos);
    assert(read(folder + "/ears1_FL_FR_FC_LFE_BL_BR.wav") == SurroundRoom::of("5.1").ears());
    const auto steady = calls.size(); run("5.1", 2700, 4000); assert(calls.size() == steady);
    ready = false; filter.invalidate(4100); run("5.1", 4100, 5000); assert(!filter.active() && filter.error.empty());
    ready = true; run("5.1", 5100, 5300); assert(filter.active()); // A slow seek is waited for.
    run("7.1", 5400, 5600); assert(filter.active() && calls[calls.size() - 2][2].find("BL|BR|SL|SR") != std::string::npos);
    calls.clear(); run("stereo", 5700, 5800); assert(calls.size() == 1 && calls[0][1] == "remove" && !filter.active());
    run("5.1", 5900, 6000); assert(filter.active());
    calls.clear(); filter.request("", folder, 2); run("5.1", 6100, 6300);
    assert(calls.size() == 1 && calls[0][1] == "remove" && !filter.active() && filter.serial == 2);
    ready = false; filter.request(kRing, folder, 3);
    run("5.1", 6400, 9500, false); assert(filter.error.empty()); // Paused: nothing flows, nothing is wrong.
    run("5.1", 9600, 12000); assert(!filter.error.empty() && calls.back()[1] == "remove");
    calls.clear(); run("5.1", 12100, 13000); assert(calls.empty()); // Not tried again until asked.
    ready = true; accept = false; filter.request("", folder, 4); filter.update("5.1", 48000, 13100, true); filter.request(kRing, folder, 5);
    run("5.1", 13200, 13400); assert(!filter.active() && !filter.error.empty());
    accept = true; filter.request("", folder, 6); filter.update("5.1", 48000, 13500, true); assert(filter.error.empty());
    filter.request(kRing, folder + "/no such [folder]", 7); run("5.1", 13600, 13700); assert(!filter.error.empty() && !filter.active());

    // A scene also places plain stereo, and a change of scene changes the filter once.
    const std::string attic = "echo -9 -12 0.6 0.52 0.36 10 3 5500\nroom -4.5 0 -4.87 4.5 4.2 2.33\nseat 0 1.15 1.82\n"
        "FL 1 -2.25 1.75 -4.72 0 1.15 1.82\nFR 1 2.25 1.75 -4.72 0 1.15 1.82\nFC 1 0 1.75 -4.72 0 1.15 1.82\n"
        "SL 1 -4.1 1.9 2 0 1.15 1.82\nSR 1 4.1 1.9 2 0 1.15 1.82\n";
    const std::string beach = "open\necho -24 -200 0 0 0 0 1 1600\nseat 0 1.15 6\nFL 1 -5 3.26 -6 0 1.15 6\nFR 1 5 3.26 -6 0 1.15 6\nFC 1 0 3.26 -6 0 1.15 6\n";
    const auto room_of = SceneRoom::parse(attic);
    assert(room_of && SceneRoom::parse(beach) && SceneRoom::parse(beach)->taps() == 5760);
    for (const std::string& broken : {std::string(), attic + "XX 1 2\n", attic + "trim x\n", attic + "seat 9 1 1\n", attic + "BL 1 -1 1 9 0 1 1\n", attic + "echo -9 -12 99 1 1 1 1 1\n",
                                      attic.substr(attic.find("room"), attic.find("FR") - attic.find("room")), attic + "FL 1 nan 0 0 0 0 0\n"})
        assert(!SceneRoom::parse(broken));
    using quest::audio::track_channels;
    assert(track_channels("mono") == std::vector<std::string>{"FC"} && track_channels("5.1.2").empty() && track_channels("fl-fr-fl").empty());
    assert(room_of->heard(track_channels("5.1")) == (std::vector<std::string>{"FL", "FR", "FC", "BL", "BR"}));
    assert(room_of->heard(track_channels("ambisonic 1")).empty() && room_of->heard(track_channels("7.1")).size() == 7);
    assert(SceneRoom::parse(beach)->heard(track_channels("5.1")).empty()); // No surrounds there in this one.
    const auto sound = room_of->ears(track_channels("stereo"));
    assert(sound.size() == static_cast<size_t>(room_of->taps()) * 4);
    double left = 0, right = 0; for (size_t at = 0; at < sound.size(); at += 4) { left += sound[at] * sound[at]; right += sound[at + 1] * sound[at + 1]; }
    assert(left > right * 1.05 && std::isfinite(left)); // The left speaker is louder in the left ear.
    ready = accept = true; calls.clear();
    filter.request(attic, folder, 8); run("stereo", 13800, 14000); assert(filter.active() && filter.error.empty());
    assert(calls[0][2].find("pan=4c|c0=FL|c1=FL|c2=FR|c3=FR[film]") != std::string::npos && calls[0][2].find("pan=stereo|c0=c0+c2|c1=c1+c3") != std::string::npos);
    calls.clear(); filter.request(attic, folder, 9); run("stereo", 14100, 14400); assert(calls.empty());
    filter.request(beach, folder, 10); run("stereo", 14500, 14700); assert(calls[0][1] == "remove" && calls[1][1] == "add" && filter.active());
    calls.clear(); filter.request("no scene", folder, 11); run("5.1", 14800, 15000); assert(calls[1][2].find("headphone=map=") != std::string::npos);
    filter.request(kRing, folder, 12); run("stereo", 15100, 15300); assert(!filter.active() && calls.back()[1] == "remove");
    for (int each = 0; each < 12; ++each) { filter.request(beach + "trim " + std::to_string(each) + "\n", folder, 13); run("mono", 15400 + each * 200, 15500 + each * 200); assert(filter.active()); }
    int kept = 0; for (const auto& file : std::filesystem::directory_iterator(folder)) kept += file.path().filename().string().rfind("scene1_", 0) == 0;
    assert(kept == 8); // Old scenes do not pile up.
    std::cout << "Surround: ring, scenes, ears, seek, track change and failure recovery passed" << std::endl;
}
