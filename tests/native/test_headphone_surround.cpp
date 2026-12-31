#include "../../native/mpv/headphone_surround.h"
#undef NDEBUG
#include <cassert>
#include <fstream>
#include <iostream>
#include <iterator>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif
using namespace quest::audio;

static std::string read(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), {}};
}
static const std::string kRing = "surround";

// A player as mpv behaves: opens its output again when the filters change the channels, or when it is told to.
struct Player {
    std::shared_ptr<Stage> stage = std::make_shared<Stage>(std::make_shared<HeadTurn>());
    std::string layout, folder;
    std::vector<std::vector<std::string>> calls;
    bool accept = true, works = true, open = false, echo = false;
    int opened = 0;
    void output() { opened += 1; open = true; const auto plan = stage->open(layout + (echo ? "-dl-dr" : "")); rooms = bool(plan); if (!works) stage->closed(); }
    bool rooms = false;
    int run(const std::vector<std::string>& line) {
        calls.push_back(line);
        if (line[0] == "ao-reload") { if (open) output(); return 0; }
        if (line[1] == "add" && !accept) return -1;
        echo = line[1] == "add";
        if (open) output();
        return 0;
    }
    HeadphoneSurround filter{[this](const std::vector<std::string>& line) { return run(line); }};
    int64_t now = 0;
    Player() { filter.attach(stage); }
    void play(const std::string& track, int ms, bool playing = true) { // names of every speaker, as in fl-fr
        if (track != layout) { layout = track; output(); }
        for (int64_t end = now + ms; now < end; now += 100) filter.update(track, 48000, now, playing);
    }
};

// "graph FOLDER LAYOUT SCENE [RATE]" writes a scene's echo there and prints its filter. "play LAYOUT SCENE|ring LEFT
// [BASS]" is the rest: every channel in, 48 kHz, and what the ears get out with the head turned left by so many
// degrees. BASS changes the level of the low bass channel, 0 leaves it out.
static int tool(int count, char** args) {
    const std::string what = args[1];
    if (what == "graph" && count > 4) {
        std::string graph;
        HeadphoneSurround filter([&](const std::vector<std::string>& line) { if (line.size() > 1 && line[1] == "add") graph = line[2]; return 0; });
        filter.attach(std::make_shared<Stage>(std::make_shared<HeadTurn>()));
        filter.request(read(args[4]), args[2], 1);
        filter.update(args[3], count > 5 ? std::atoi(args[5]) : 48000, 0, true);
        std::cout << graph; return graph.empty() ? 1 : 0;
    }
    if (what == "play" && count > 4) {
#ifdef _WIN32
        _setmode(_fileno(stdin), _O_BINARY); _setmode(_fileno(stdout), _O_BINARY);
#endif
        auto turn = std::make_shared<HeadTurn>();
        const double half = -std::atof(args[4]) * 3.14159265358979323846 / 360;
        turn->set(0, float(std::sin(half)), 0, float(std::cos(half)));
        Stage stage(turn);
        const std::string scene = args[3];
        stage.ask(scene == "ring" ? kRing : read(scene), scene == "ring" ? std::nullopt : SceneRoom::parse(read(scene)));
        auto plan = stage.open(args[2]);
        if (!plan) return 1;
        if (count > 5) plan->bass *= std::atof(args[5]);
        const size_t channels = plan->channels.size();
        Room room(std::move(*plan), turn);
        std::vector<float> in(channels * 480), out(960);
        size_t skip = Room::kDelay * 2, got;
        while ((got = std::fread(in.data(), 4 * channels, 480, stdin)) > 0) {
            room.render(in.data(), int(got), out.data(), nullptr);
            const size_t late = std::min(skip, got * 2); skip -= late;
            std::fwrite(out.data() + late, 4, got * 2 - late, stdout);
        }
        std::fill(in.begin(), in.end(), 0.f); room.render(in.data(), Room::kDelay, out.data(), nullptr);
        std::fwrite(out.data(), 4, Room::kDelay * 2, stdout);
        return 0;
    }
    return 2;
}

int main(int count, char** args) {
    if (count > 2) return tool(count, args);
    const std::string folder = count > 1 ? args[1] : ".";
    std::cout << std::unitbuf;
    const std::string five = "fl-fr-fc-lfe-bl-br", seven = "fl-fr-fc-lfe-bl-br-sl-sr", two = "fl-fr";
    for (const char* plain : {"", "mono", "stereo", "3.1", "5.1.2", "ambisonic 1", "unknown6"}) assert(!HeadphoneSurround::available(plain));
    for (const char* surround : {"4.0", "quad", "5.1", "5.1(side)", "6.1", "7.1", "7.1(top)", "fl-fr-fc-lfe-bl-br-sl-sr-tfl-tfr-tbl-tbr"}) assert(HeadphoneSurround::available(surround));

    Player player; auto& filter = player.filter; auto& calls = player.calls;
    player.play(five, 1000); assert(calls.empty() && !player.rooms); // Off: the player is never told anything.
    filter.request(kRing, folder, 1);
    player.play(five, 200); assert(calls.size() == 1 && calls[0][0] == "ao-reload" && filter.active() && player.rooms);
    player.play(five, 5000); assert(calls.size() == 1 && player.opened == 2);
    player.play(two, 5000); assert(!filter.active() && filter.error.empty() && !player.rooms); // Stereo stays as it is.
    player.play(seven, 200); assert(filter.active() && calls.size() == 1); // The next track by itself.
    filter.invalidate(); player.play(seven, 5000); assert(filter.active() && calls.size() == 1);
    filter.request("", folder, 2); player.play(seven, 200); assert(calls.size() == 2 && !filter.active() && !player.rooms && filter.serial == 2);
    player.play(two, 200); filter.request(kRing, folder, 3); player.play(two, 3000); assert(calls.size() == 2 && filter.error.empty()); // Nothing would change.
    filter.update("", 48000, player.now, true); assert(calls.size() == 2);

    // No room to be had: ordinary stereo, said once, and not tried again until asked.
    player.play(five, 200); player.works = false; filter.request("", folder, 4); player.play(five, 200); filter.request(kRing, folder, 5);
    player.play(five, 6000, false); assert(filter.error.empty()); // Paused: nothing flows, nothing is wrong.
    calls.clear(); player.play(five, 6000); assert(!filter.error.empty() && !filter.active());
    calls.clear(); player.play(five, 3000); assert(calls.empty());
    player.works = true; filter.request("", folder, 6); player.play(five, 200); assert(filter.error.empty());
    filter.request(kRing, folder, 7); player.play(five, 300); assert(filter.active() && filter.error.empty());
    HeadphoneSurround old([](const auto&) { return 0; }); // An mpv that cannot do it.
    old.request(kRing, folder, 1); old.update(five, 48000, 0, true); assert(!old.active() && !old.error.empty());

    // A scene also places plain stereo, and adds its echo once.
    const std::string attic = "echo -9 -12 0.6 0.52 0.36 10 3 5500\nroom -4.5 0 -4.87 4.5 4.2 2.33\nseat 0 1.15 1.82\n"
        "FL 1 -2.25 1.75 -4.72 0 1.15 1.82\nFR 1 2.25 1.75 -4.72 0 1.15 1.82\nFC 1 0 1.75 -4.72 0 1.15 1.82\n"
        "SL 1 -4.1 1.9 2 0 1.15 1.82\nSR 1 4.1 1.9 2 0 1.15 1.82\n";
    const std::string beach = "open\necho -24 -200 0 0 0 0 1 1600\nseat 0 1.15 6\nFL 1 -5 3.26 -6 0 1.15 6\nFR 1 5 3.26 -6 0 1.15 6\nFC 1 0 3.26 -6 0 1.15 6\n";
    const auto room_of = SceneRoom::parse(attic);
    assert(room_of && SceneRoom::parse(beach) && SceneRoom::parse(beach)->taps() == 5760);
    for (const std::string& broken : {std::string(), attic + "XX 1 2\n", attic + "trim x\n", attic + "seat 9 1 1\n", attic + "BL 1 -1 1 9 0 1 1\n", attic + "echo -9 -12 99 1 1 1 1 1\n",
                                      attic.substr(attic.find("room"), attic.find("FR") - attic.find("room")), attic + "FL 1 nan 0 0 0 0 0\n"})
        assert(!SceneRoom::parse(broken));
    assert(track_channels("mono") == std::vector<std::string>{"FC"} && track_channels("5.1.2").empty() && track_channels("fl-fr-fl").empty());
    assert(room_of->heard(track_channels("5.1")) == (std::vector<std::string>{"FL", "FR", "FC", "BL", "BR"}));
    assert(room_of->heard(track_channels("ambisonic 1")).empty() && room_of->heard(track_channels("7.1")).size() == 7);
    assert(SceneRoom::parse(beach)->heard(track_channels("5.1")).empty()); // No surrounds there in this one.
    const auto sound = room_of->ears(track_channels("stereo"));
    assert(sound.size() == static_cast<size_t>(room_of->taps()) * 4);
    double left = 0, right = 0; for (size_t at = 0; at < sound.size(); at += 4) { left += sound[at] * sound[at]; right += sound[at + 1] * sound[at + 1]; }
    assert(left > right * 1.05 && std::isfinite(left)); // The left speaker is louder in the left ear.

    player.play(two, 200); calls.clear();
    filter.request(attic, folder, 8); player.play(two, 5000); assert(filter.active() && filter.error.empty() && calls.size() == 1 && calls[0][1] == "add");
    assert(calls[0][2].find("[film]pan=FL+FR|FL=FL|FR=FR[straight]") != std::string::npos && calls[0][2].find("pan=4c|c0=FL|c1=FL|c2=FR|c3=FR[each]") != std::string::npos);
    // What is above goes into the echo of the speaker below it, in the file the same track without it has.
    const auto file = [](const std::string& graph) { const auto at = graph.find("scene2_"); return graph.substr(at, graph.find(".wav", at) - at); };
    player.play(seven, 300); const auto flat = calls.back()[2]; player.play(seven + "-tfl-tfr-tbl-tbr", 300); const auto tall = calls.back()[2];
    assert(filter.active() && filter.error.empty() && tall != flat && file(tall) == file(flat));
    assert(tall.find("c0=FL+1.0000*TFL|c1=FL+1.0000*TFL") != std::string::npos && tall.find("=BL+1.0000*TBL") != std::string::npos && tall.find("=FC|") != std::string::npos && tall.find("|TBR=TBR") != std::string::npos);
    player.play("fl-fr-fc-lfe-sl-sr-tsl-tsr", 300); assert(filter.active() && player.rooms && calls.back()[2].find("=SL+1.0000*TSL") != std::string::npos);
    using Shares = std::vector<std::pair<std::string, double>>;
    assert(SceneRoom::beneath("TBL", {"FL", "FR", "SL", "SR"}) == (Shares{{"SL", 1}}) && SceneRoom::beneath("TSR", {"FL", "FR", "BL", "BR"}) == (Shares{{"BR", 1}}));
    assert(SceneRoom::beneath("TFR", {"FL", "FR"}) == (Shares{{"FR", 1}}) && SceneRoom::beneath("TC", {"FL", "FR", "SL", "SR"}).size() == 2 && SceneRoom::beneath("TFC", {"FL", "FR", "FC"}) == (Shares{{"FC", 1}}));
    player.play(two, 300); calls.clear();
    calls.clear(); filter.request(attic, folder, 9); player.play(two, 500); assert(calls.empty());
    filter.request(beach, folder, 10); player.play(two, 300); assert(calls[0][1] == "remove" && calls[1][1] == "add" && filter.active());
    calls.clear(); filter.request("no scene", folder, 11); player.play(five, 300); assert(filter.active() && !player.echo); // Plays as the ring.
    filter.request(kRing, folder, 12); player.play(two, 300); assert(!filter.active() && !player.rooms);
    player.accept = false; filter.request(attic, folder, 13); player.play(two, 300); assert(!filter.error.empty() && !filter.active() && !player.rooms);
    player.accept = true; filter.request(attic, folder + "/no such [folder]", 14); filter.request("", folder, 14); filter.request(attic, folder + "/no such [folder]", 15);
    player.play(two, 300); assert(!filter.error.empty() && !filter.active());
    std::ofstream(folder + "/scene1_old.wav") << "old"; std::ofstream(folder + "/ears1_old.wav") << "old";
    for (int each = 0; each < 12; ++each) { filter.request(beach + "trim " + std::to_string(each) + "\n", folder, 16); player.play("fc", 200); assert(filter.active()); }
    int kept = 0; for (const auto& file : std::filesystem::directory_iterator(folder)) { const auto name = file.path().filename().string(); kept += name.rfind("scene2_", 0) == 0; assert(name.rfind("scene1_", 0) && name.rfind("ears1_", 0)); }
    assert(kept == 8); // Old scenes do not pile up.
    std::cout << "Surround: ring, scenes, echo, seek, track change and failure recovery passed" << std::endl;
}
