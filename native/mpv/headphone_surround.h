#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <functional>
#include <iomanip>
#include <locale>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
#include "scene_sound.h"
#include "surround_ears.h"

namespace quest::audio {

// A track's channels as FFmpeg names them, from mpv's name for the layout. Empty when a name is unknown or doubled.
inline std::vector<std::string> track_channels(std::string_view layout) {
    static constexpr std::array<std::pair<std::string_view, std::string_view>, 22> known{{
        {"mono", "fc"}, {"stereo", "fl-fr"}, {"2.1", "fl-fr-lfe"}, {"3.0", "fl-fr-fc"}, {"3.0(back)", "fl-fr-bc"}, {"3.1", "fl-fr-fc-lfe"},
        {"4.0", "fl-fr-fc-bc"}, {"quad", "fl-fr-bl-br"}, {"quad(side)", "fl-fr-sl-sr"}, {"4.1", "fl-fr-fc-lfe-bc"},
        {"5.0", "fl-fr-fc-bl-br"}, {"5.0(side)", "fl-fr-fc-sl-sr"}, {"5.1", "fl-fr-fc-lfe-bl-br"},
        {"5.1(side)", "fl-fr-fc-lfe-sl-sr"}, {"6.0", "fl-fr-fc-bc-sl-sr"}, {"hexagonal", "fl-fr-fc-bl-br-bc"},
        {"6.1", "fl-fr-fc-lfe-bc-sl-sr"}, {"6.1(back)", "fl-fr-fc-lfe-bl-br-bc"}, {"7.0", "fl-fr-fc-bl-br-sl-sr"},
        {"7.1", "fl-fr-fc-lfe-bl-br-sl-sr"}, {"7.1(alsa)", "fl-fr-bl-br-fc-lfe-sl-sr"}, {"1.0", "fc"}}};
    for (const auto& [name, speakers] : known) if (layout == name) { layout = speakers; break; }
    std::vector<std::string> names;
    for (size_t at = 0; at <= layout.size();) {
        const auto end = std::min(layout.find('-', at), layout.size());
        const auto name = layout.substr(at, end - at);
        static constexpr std::string_view kNames[] = {"fl", "fr", "fc", "lfe", "bl", "br", "bc", "sl", "sr"};
        if (std::find(std::begin(kNames), std::end(kNames), name) == std::end(kNames)) return {};
        std::string upper(name);
        for (auto& c : upper) c = static_cast<char>(c - 'a' + 'A');
        if (std::find(names.begin(), names.end(), upper) != names.end()) return {};
        names.push_back(std::move(upper)); at = end + 1;
    }
    return names.size() > 8 ? std::vector<std::string>{} : names;
}

// Float samples, one row per frame.
inline std::string wav_file(const std::vector<float>& samples, uint16_t channels) {
    const uint32_t bytes = static_cast<uint32_t>(samples.size() * 4);
    std::string wav;
    auto put = [&](auto value) { wav.append(reinterpret_cast<const char*>(&value), sizeof(value)); };
    wav.reserve(44 + bytes);
    wav += "RIFF"; put(uint32_t{36 + bytes}); wav += "WAVEfmt "; put(uint32_t{16}); put(uint16_t{3}); put(channels);
    put(uint32_t{48000}); put(uint32_t{48000u * channels * 4}); put(static_cast<uint16_t>(channels * 4)); put(uint16_t{32});
    wav += "data"; put(bytes);
    wav.append(reinterpret_cast<const char*>(samples.data()), bytes);
    return wav;
}

// Where each channel of a surround track stands around the listener. Degrees, positive on the left.
struct SurroundRoom {
    struct Speaker { std::string name; int angle; };
    static constexpr int kLowBass = 1000; // no direction
    std::vector<Speaker> speakers;
    explicit operator bool() const { return !speakers.empty(); }

    // mpv's names for the decoder's output. Stereo, sound fields and layouts with speakers that were
    // never measured return nothing and keep the ordinary stereo mix.
    static SurroundRoom of(std::string_view layout) {
        SurroundRoom room;
        const auto names = track_channels(layout);
        auto has = [&](std::string_view name) { return std::find(names.begin(), names.end(), name) != names.end(); };
        const bool sides = has("SL") && has("SR"), backs = has("BL") && has("BR");
        if (!has("FL") || !has("FR") || !(sides || backs || has("BC"))) return {};
        for (const auto& name : names) {
            int angle = 0;
            if (name == "FL" || name == "FR") angle = 30;
            else if (name == "LFE") angle = kLowBass;
            else if (name == "BC") angle = 180;
            else if (name == "SL" || name == "SR") angle = backs ? 90 : 110;
            else if (name == "BL" || name == "BR") angle = sides ? 150 : 110;
            room.speakers.push_back({name, name.back() == 'R' ? -angle : angle});
        }
        return room;
    }
    std::string map() const {
        std::string text;
        for (const auto& speaker : speakers) text += (text.empty() ? "" : "|") + speaker.name;
        return text;
    }
    // One WAV, float, left ear then right ear for every speaker in map() order.
    std::string ears() const {
        std::vector<float> samples;
        for (int tap = 0; tap < kEarTaps; ++tap)
            for (const auto& speaker : speakers) {
                const EarResponse* response = nullptr;
                for (const auto& entry : kEarResponses) if (!entry.height && entry.angle == std::abs(speaker.angle)) response = &entry;
                const float near_ear = response ? response->near_ear[tap] * kEarScale : 0;
                const float far_ear = response ? response->far_ear[tap] * kEarScale : 0;
                samples.push_back(speaker.angle >= 0 ? near_ear : far_ear);
                samples.push_back(speaker.angle >= 0 ? far_ear : near_ear);
            }
        return wav_file(samples, static_cast<uint16_t>(speakers.size() * 2));
    }
};

// Control thread only. Asked for with kAround, a ring of speakers around the head, or with the description of
// one of the player's scenes (scene_sound.h). The ring is installed only while the playing track really has
// surround speakers, so that every other track keeps the filter chain it always had; a scene places plain
// stereo too. mpv rebuilds the graph after each seek and reads the ears file again; a graph that will not
// start is taken out and the ordinary stereo mix plays on.
class HeadphoneSurround {
public:
    using Command = std::function<int(const std::vector<std::string>&)>;
    static constexpr std::string_view kAround = "surround";
    explicit HeadphoneSurround(Command command) : command_(std::move(command)) {}

    bool wanted = false;
    uint64_t serial = 0;
    std::string error;
    bool active() const { return !installed_.empty() && ready_; }

    // Nothing for the ordinary stereo mix. A scene that cannot be read plays as the ring.
    void request(const std::string& place, const std::string& folder, uint64_t sequence) {
        if (place != place_) failed_.clear();
        wanted = !place.empty(); place_ = place; folder_ = folder; serial = sequence;
        scene_ = wanted && place != kAround ? SceneRoom::parse(place) : std::nullopt;
        if (!wanted || failed_.empty()) error.clear();
    }
    void invalidate(int64_t now_ms) {
        ready_ = false; waiting_since_ = -1; last_probe_ = now_ms - 100;
    }
    // layout and rate as the decoder delivers them. Empty while nothing has been decoded: leave the chain
    // alone until the next track says what it is.
    void update(const std::string& layout, int rate, int64_t now_ms, bool playing) {
        if (wanted && layout.empty()) return;
        const bool heard = wanted && rate > 0 && (scene_ ? !scene_->heard(track_channels(layout)).empty() : static_cast<bool>(SurroundRoom::of(layout)));
        const auto key = heard ? layout + "@" + std::to_string(rate) + (scene_ ? place_ : "") : std::string();
        if (key != installed_) {
            if (!installed_.empty()) remove();
            if (key.empty() || key == failed_) return;
            const auto line = scene_ ? scene_graph(layout, rate) : ring_graph(layout, rate);
            if (line.empty() || command_({"af", "add", line}) < 0) { fail(key); return; }
            installed_ = key;
            invalidate(now_ms);
        }
        if (installed_.empty() || ready_ || now_ms - last_probe_ < 100) return;
        last_probe_ = now_ms;
        if (command_({"af-command", "thru_surround", "volume", "1", "volume"}) >= 0) { ready_ = true; error.clear(); return; }
        if (!playing) waiting_since_ = -1;
        else if (waiting_since_ < 0) waiting_since_ = now_ms;
        else if (now_ms - waiting_since_ >= 2000) { const auto lost = installed_; remove(); fail(lost); }
    }

    // The ears are brought to the track's own rate, never the other way round: the output keeps its format,
    // so switching does not reopen the sound device. headphone subtracts 3 dB per channel on its own.
    // One thread: mpv builds the graph anew after every seek, and by default each build starts a thread per
    // core. On a busy machine that alone held a seek up for 0.2 s; the work itself needs no more than one.
    std::string ring_graph(const std::string& layout, int rate) const {
        const auto room = SurroundRoom::of(layout);
        auto name = room.map();
        for (auto& c : name) if (c == '|') c = '_';
        const auto path = store("ears1_" + name + ".wav", room.ears());
        if (path.empty()) return {};
        std::ostringstream text;
        text.imbue(std::locale::classic());
        text << std::fixed << std::setprecision(3)
             << "@thru_surround:lavfi=[anull[film];amovie=filename=" << path << ",aresample=" << rate << "[ears];"
             << "[film][ears]headphone=map=" << room.map() << ":hrir=multich:type=freq:lfe=-20:gain="
             << 3.0 * room.speakers.size() + 20 * std::log10(48000.0 / rate) << kFinish;
        return text.str();
    }
    // Every heard channel once for each ear, each through its own long response, then summed per ear.
    std::string scene_graph(const std::string& layout, int rate) const {
        const auto channels = track_channels(layout);
        const auto names = scene_->heard(channels);
        const auto path = store_scene(channels, names.size());
        if (path.empty()) return {};
        const size_t lines = names.size() * 2;
        std::ostringstream text;
        text.imbue(std::locale::classic());
        text << std::fixed << std::setprecision(4) << "@thru_surround:lavfi=[pan=" << lines << "c";
        for (size_t at = 0; at < lines; ++at) text << "|c" << at << "=" << names[at / 2];
        text << "[film];amovie=filename=" << path << ",aresample=" << rate << ",pan=" << lines << "c";
        for (size_t at = 0; at < lines; ++at) text << "|c" << at << "=c" << at;
        text << "[ears];[film][ears]afir=irnorm=-1:irfmt=input:minp=4096:maxp=4096:wet=" << 48000.0 / rate << ",pan=stereo";
        for (size_t ear = 0; ear < 2; ++ear) {
            text << "|c" << ear << "=";
            for (size_t at = ear; at < lines; at += 2) text << (at > 1 ? "+c" : "c") << at;
        }
        text << kFinish;
        return text.str();
    }
    static constexpr const char* kFinish =
        ",volume=volume=1:precision=float,alimiter=limit=0.86:attack=5:release=80:level=false:latency=true]:o=[threads=1]";

private:
    Command command_;
    std::string place_, folder_, installed_, failed_;
    std::optional<SceneRoom> scene_;
    bool ready_ = false;
    int64_t waiting_since_ = -1, last_probe_ = 0;

    void remove() {
        command_({"af", "remove", "@thru_surround"});
        installed_.clear(); ready_ = false;
    }
    void fail(const std::string& key) { failed_ = key; error = "surround_filter_unavailable"; }
    bool usable() const { return !folder_.empty() && folder_.find_first_of("[]:,;='\\ ") == std::string::npos; }

    // Working out a scene takes a moment and the file is large, so the last few are kept. The name stands for
    // everything the content depends on.
    std::string store_scene(const std::vector<std::string>& channels, size_t heard) const {
        if (!usable() || !heard) return {};
        uint64_t hash = 14695981039346656037ull;
        auto mix = [&](const std::string& part) { for (const unsigned char c : part + "\n") hash = (hash ^ c) * 1099511628211ull; };
        mix(place_);
        for (const auto& name : channels) mix(name);
        std::ostringstream name;
        name << "scene1_" << std::hex << hash << ".wav";
        const auto path = folder_ + "/" + name.str();
        std::error_code problem;
        namespace files = std::filesystem;
        if (files::file_size(path, problem) == 44 + static_cast<uintmax_t>(scene_->taps()) * heard * 8 && !problem) {
            files::last_write_time(path, files::file_time_type::clock::now(), problem);
            return path;
        }
        std::vector<std::pair<files::file_time_type, files::path>> kept;
        for (files::directory_iterator each(folder_, problem), end; !problem && each != end; each.increment(problem))
            if (each->path().filename().string().rfind("scene", 0) == 0) kept.emplace_back(each->last_write_time(problem), each->path());
        std::sort(kept.begin(), kept.end());
        for (size_t at = 0; at + 7 < kept.size(); ++at) files::remove(kept[at].second, problem);
        return store(name.str(), wav_file(scene_->ears(channels), static_cast<uint16_t>(heard * 2)));
    }
    std::string store(const std::string& name, const std::string& wav) const {
        if (!usable()) return {};
        const auto path = folder_ + "/" + name;
        if (FILE* file = std::fopen(path.c_str(), "rb")) {
            std::string saved(wav.size() + 1, 0);
            saved.resize(std::fread(saved.data(), 1, saved.size(), file));
            std::fclose(file);
            if (saved == wav) return path;
        }
        const auto part = path + ".part";
        FILE* file = std::fopen(part.c_str(), "wb");
        if (!file) return {};
        const bool written = std::fwrite(wav.data(), 1, wav.size(), file) == wav.size();
        std::error_code problem;
        const bool closed = std::fclose(file) == 0;
        if (closed && written) std::filesystem::rename(part, path, problem);
        if (!closed || !written || problem) {
            std::remove(part.c_str());
            return {};
        }
        return path;
    }
};
} // namespace quest::audio
