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
#include <memory>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
#include "room_stage.h"

namespace quest::audio {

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

// Control thread only. Asked for with Stage::kAround, a ring of speakers around the head, or with the description
// of one of the player's scenes (scene_sound.h). The speakers themselves are placed in the last moment before the
// device (room_sound.h), so that they stay where they are when the head turns. The output does that by itself for
// each track it opens; here it is told what to do and opened again when a wish changes under a running track.
// A scene also has an echo, too long to work out that late and not turning anyway: a filter adds it to the track
// as two more channels. mpv rebuilds that filter after each seek and reads the echo's file again.
class HeadphoneSurround {
public:
    using Command = std::function<int(const std::vector<std::string>&)>;
    static constexpr std::string_view kAround = Stage::kAround;
    explicit HeadphoneSurround(Command command) : command_(std::move(command)) {}

    bool wanted = false;
    uint64_t serial = 0;
    std::string error;
    bool active() const { return active_; }

    static bool available(const std::string& layout) { return !ring_speakers(track_channels(layout)).empty(); }

    // Once, before the player loads anything. Without one this mpv can only mix to stereo.
    void attach(std::shared_ptr<Stage> stage) { stage_ = std::move(stage); }
    // Nothing for the ordinary stereo mix. A scene that cannot be read plays as the ring.
    void request(const std::string& place, const std::string& folder, uint64_t sequence) {
        if (place != place_) failed_.clear();
        wanted = !place.empty(); place_ = place; folder_ = folder; serial = sequence;
        scene_ = wanted && place != kAround ? SceneRoom::parse(place) : std::nullopt;
        if (!wanted || failed_.empty()) error.clear();
        tell();
    }
    void invalidate() { waiting_since_ = -1; }
    // layout and rate as the decoder delivers them. Empty while nothing has been decoded: leave the chain
    // alone until the next track says what it is. playing: sound is on its way to a real device.
    void update(const std::string& layout, int rate, int64_t now_ms, bool playing) {
        if (!stage_) { if (wanted && error.empty()) error = kUnavailable; return; }
        if (wanted && layout.empty()) return;
        const bool heard = wanted && rate > 0 && (scene_ ? !scene_->heard(track_channels(layout)).empty() : available(layout));
        const auto key = heard ? layout + "@" + std::to_string(rate) + place_ : std::string();
        if (heard && !failed_.empty() && key != failed_) { failed_.clear(); error.clear(); tell(); }
        const auto echo = heard && scene_ && failed_.empty() ? key : std::string();
        if (echo != installed_) {
            if (!installed_.empty()) remove();
            if (!echo.empty()) {
                const auto line = echo_graph(layout, rate);
                if (line.empty() || command_({"af", "add", line}) < 0) fail(key);
                else installed_ = echo;
            }
            waiting_since_ = -1;
        }
        const auto state = stage_->state();
        active_ = heard && state.renders && state.current && state.echo == !installed_.empty();
        if (active_) { waiting_since_ = -1; error.clear(); return; }
        if (state.open && !state.current && reopened_ != asked_ && (state.renders || (heard && failed_.empty()))) {
            reopened_ = asked_; command_({"ao-reload"}); return;
        }
        if (!heard || !playing || !failed_.empty()) waiting_since_ = -1;
        else if (waiting_since_ < 0) waiting_since_ = now_ms;
        else if (now_ms - waiting_since_ >= 2000) { remove(); fail(key); }
    }

    // The track as it is, and behind it what the scene gives back of it: every heard channel once for each ear,
    // each through its own long response, then summed per ear. The echo is brought to the track's own rate.
    // One thread: mpv builds the graph anew after every seek, and by default each build starts a thread per
    // core. On a busy machine that alone held a seek up for 0.2 s; the work itself needs no more than one.
    std::string echo_graph(const std::string& layout, int rate) const {
        const auto channels = track_channels(layout);
        const auto names = scene_->heard(channels);
        // What is above has no echo of its own, so the file is the one of the same track without it.
        std::vector<std::string> above, below;
        for (const auto& name : channels) (overhead(name) ? above : below).push_back(name);
        const auto path = store_echo(below, names.size());
        if (path.empty()) return {};
        const size_t lines = names.size() * 2;
        // FFmpeg keeps speakers in one order of its own.
        std::string speakers, copies;
        for (const char* name : {"FL", "FR", "FC", "LFE", "BL", "BR", "BC", "SL", "SR", "TC", "TFL", "TFC", "TFR", "TBL", "TBC", "TBR", "TSL", "TSR"})
            if (std::find(channels.begin(), channels.end(), name) != channels.end()) {
                speakers += (speakers.empty() ? "" : "+") + std::string(name); copies += "|" + std::string(name) + "=" + name;
            }
        std::ostringstream text;
        text.imbue(std::locale::classic());
        text << std::fixed << std::setprecision(4) << "@thru_surround:lavfi=[asplit[film][wall];[film]pan=" << speakers << copies
             << "[straight];[wall]pan=" << lines << "c";
        for (size_t at = 0; at < lines; ++at) {
            text << "|c" << at << "=" << names[at / 2];
            for (const auto& name : above)
                for (const auto& [under, share] : SceneRoom::beneath(name, names)) if (under == names[at / 2]) text << "+" << share << "*" << name;
        }
        text << "[each];amovie=filename=" << path << ",aresample=" << rate << ",pan=" << lines << "c";
        for (size_t at = 0; at < lines; ++at) text << "|c" << at << "=c" << at;
        text << "[ears];[each][ears]afir=irnorm=-1:irfmt=input:minp=4096:maxp=4096:wet=" << 48000.0 / rate << ",pan=DL+DR";
        for (size_t ear = 0; ear < 2; ++ear) {
            text << "|c" << ear << "=";
            for (size_t at = ear; at < lines; at += 2) text << (at > 1 ? "+c" : "c") << at;
        }
        text << "[echo];[straight][echo]amerge=inputs=2]:o=[threads=1]";
        return text.str();
    }

private:
    static constexpr const char* kUnavailable = "surround_filter_unavailable";
    Command command_;
    std::shared_ptr<Stage> stage_;
    std::string place_, folder_, installed_, failed_, told_;
    std::optional<SceneRoom> scene_;
    bool active_ = false;
    uint64_t asked_ = 0, reopened_ = 0;
    int64_t waiting_since_ = -1;

    // What cannot be played is not asked of the output either: it then mixes to stereo as for any track.
    void tell() {
        const std::string place = !failed_.empty() || !wanted ? "" : scene_ ? place_ : std::string(kAround);
        if (place != told_) { told_ = place; ++asked_; }
        if (stage_) stage_->ask(place, scene_);
    }
    void remove() {
        if (!installed_.empty()) command_({"af", "remove", "@thru_surround"});
        installed_.clear(); active_ = false;
    }
    void fail(const std::string& key) { failed_ = key; error = kUnavailable; tell(); }
    bool usable() const { return !folder_.empty() && folder_.find_first_of("[]:,;='\\ ") == std::string::npos; }

    // Working out a scene takes a moment and the file is large, so the last few are kept. The name stands for
    // everything the content depends on.
    std::string store_echo(const std::vector<std::string>& channels, size_t heard) const {
        if (!usable() || !heard) return {};
        uint64_t hash = 14695981039346656037ull;
        auto mix = [&](const std::string& part) { for (const unsigned char c : part + "\n") hash = (hash ^ c) * 1099511628211ull; };
        mix(place_);
        for (const auto& name : channels) mix(name);
        std::ostringstream name;
        name << "scene2_" << std::hex << hash << ".wav";
        const auto path = folder_ + "/" + name.str();
        std::error_code problem;
        namespace files = std::filesystem;
        if (files::file_size(path, problem) == 44 + static_cast<uintmax_t>(scene_->taps()) * heard * 8 && !problem) {
            files::last_write_time(path, files::file_time_type::clock::now(), problem);
            return path;
        }
        std::vector<std::pair<files::file_time_type, files::path>> kept;
        for (files::directory_iterator each(folder_, problem), end; !problem && each != end; each.increment(problem)) {
            const auto file = each->path().filename().string();
            // Up to 0.20.13 the whole sound of a scene and of the ring was kept here.
            if (file.rfind("scene1_", 0) == 0 || file.rfind("ears1_", 0) == 0) { std::error_code gone; files::remove(each->path(), gone); }
            else if (file.rfind("scene", 0) == 0) kept.emplace_back(each->last_write_time(problem), each->path());
        }
        std::sort(kept.begin(), kept.end());
        for (size_t at = 0; at + 7 < kept.size(); ++at) files::remove(kept[at].second, problem);
        const auto wav = wav_file(scene_->echo(channels), static_cast<uint16_t>(heard * 2));
        const auto part = path + ".part";
        FILE* file = std::fopen(part.c_str(), "wb");
        if (!file) return {};
        const bool written = std::fwrite(wav.data(), 1, wav.size(), file) == wav.size();
        const bool closed = std::fclose(file) == 0;
        if (closed && written) files::rename(part, path, problem);
        if (!closed || !written || problem) {
            std::remove(part.c_str());
            return {};
        }
        return path;
    }
};
} // namespace quest::audio
