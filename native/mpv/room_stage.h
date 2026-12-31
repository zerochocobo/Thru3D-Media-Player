#pragma once
#include <atomic>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <vector>
#include "room_sound.h"

namespace quest::audio {

// A track's channels as FFmpeg names them, from mpv's name for the layout. Empty when a name is unknown or doubled.
inline std::vector<std::string> track_channels(std::string_view layout) {
    static constexpr std::array<std::pair<std::string_view, std::string_view>, 23> known{{
        {"mono", "fc"}, {"stereo", "fl-fr"}, {"2.1", "fl-fr-lfe"}, {"3.0", "fl-fr-fc"}, {"3.0(back)", "fl-fr-bc"}, {"3.1", "fl-fr-fc-lfe"},
        {"4.0", "fl-fr-fc-bc"}, {"quad", "fl-fr-bl-br"}, {"quad(side)", "fl-fr-sl-sr"}, {"4.1", "fl-fr-fc-lfe-bc"},
        {"5.0", "fl-fr-fc-bl-br"}, {"5.0(side)", "fl-fr-fc-sl-sr"}, {"5.1", "fl-fr-fc-lfe-bl-br"},
        {"5.1(side)", "fl-fr-fc-lfe-sl-sr"}, {"6.0", "fl-fr-fc-bc-sl-sr"}, {"hexagonal", "fl-fr-fc-bl-br-bc"},
        {"6.1", "fl-fr-fc-lfe-bc-sl-sr"}, {"6.1(back)", "fl-fr-fc-lfe-bl-br-bc"}, {"7.0", "fl-fr-fc-bl-br-sl-sr"},
        {"7.1", "fl-fr-fc-lfe-bl-br-sl-sr"}, {"7.1(alsa)", "fl-fr-bl-br-fc-lfe-sl-sr"}, {"1.0", "fc"},
        {"7.1(top)", "fl-fr-fc-lfe-bl-br-tfl-tfr"}}};
    for (const auto& [name, speakers] : known) if (layout == name) { layout = speakers; break; }
    std::vector<std::string> names;
    for (size_t at = 0; at <= layout.size();) {
        const auto end = std::min(layout.find('-', at), layout.size());
        const auto name = layout.substr(at, end - at);
        static constexpr std::string_view kNames[] = {"fl", "fr", "fc", "lfe", "bl", "br", "bc", "sl", "sr",
            "tc", "tfl", "tfc", "tfr", "tbl", "tbc", "tbr", "tsl", "tsr"};
        if (std::find(std::begin(kNames), std::end(kNames), name) == std::end(kNames)) return {};
        std::string upper(name);
        for (auto& c : upper) c = static_cast<char>(c - 'a' + 'A');
        if (std::find(names.begin(), names.end(), upper) != names.end()) return {};
        names.push_back(std::move(upper)); at = end + 1;
    }
    return std::count_if(names.begin(), names.end(), [](const auto& name) { return !overhead(name); }) > 8 ? std::vector<std::string>{} : names;
}

// The ring: where each channel of a surround track stands around the listener. Nothing for stereo and for
// layouts with speakers that were never measured; those keep the ordinary stereo mix.
inline std::vector<SceneRoom::Source> ring_speakers(const std::vector<std::string>& channels) {
    auto has = [&](std::string_view name) { return std::find(channels.begin(), channels.end(), name) != channels.end(); };
    const bool sides = has("SL") && has("SR"), backs = has("BL") && has("BR");
    if (!has("FL") || !has("FR") || !(sides || backs || has("BC"))) return {};
    std::vector<SceneRoom::Source> speakers;
    for (size_t channel = 0; channel < channels.size(); ++channel) {
        const auto& name = channels[channel];
        if (name == "LFE") continue; // No direction.
        if (overhead(name)) { speakers.push_back({static_cast<int>(channel), 1, 0, overhead_way(name)}); continue; }
        const double angle = name == "FC" ? 0 : name == "BC" ? 180 : name[0] == 'F' ? 30 : name[0] == 'S' ? (backs ? 90 : 110) : sides ? 150 : 110;
        const double turn = angle * 3.14159265358979323846 / 180;
        speakers.push_back({static_cast<int>(channel), 1, 0, {name.back() == 'R' ? std::sin(turn) : -std::sin(turn), 0, -std::cos(turn)}});
    }
    return speakers;
}

// What one player's sound is to be, and what its output really opened with. Asked for on the player's control
// thread, opened on mpv's, played on the device's.
class Stage {
public:
    static constexpr std::string_view kAround = "surround";
    // The low bass channel against the front. Cinemas play it 10 dB louder than the others, as films are mixed
    // for. 6 dB here: small speakers on a headset have to cope as well.
    static constexpr double kBass = 2;
    const std::shared_ptr<const HeadTurn> turn;
    explicit Stage(std::shared_ptr<const HeadTurn> head) : turn(std::move(head)) {}

    // Nothing for plain stereo, kAround, or a scene. A different wish needs the output opened again.
    void ask(const std::string& place, const std::optional<SceneRoom>& scene) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (place == place_) return;
        place_ = place; scene_ = scene; ++asked_;
    }
    struct State { bool open = false, current = false, renders = false, echo = false; };
    State state() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return {opened_ != 0, opened_ == asked_, renders_, echo_};
    }
    // Per thousand of one processor core that the ears have cost since the last question.
    int load() {
        const auto frames = frames_.exchange(0), spent = spent_.exchange(0);
        return frames ? static_cast<int>(spent * Room::kRate / 1000000 / frames) : 0;
    }

    std::optional<RoomPlan> open(const std::string& layout) {
        std::lock_guard<std::mutex> lock(mutex_);
        opened_ = asked_; renders_ = echo_ = false;
        // Put behind the track's own channels by the scene's filter. FFmpeg's order has only TSL and TSR after it.
        static constexpr std::string_view kEcho = "-dl-dr";
        const auto place = layout.find(kEcho);
        const bool echo = place != std::string::npos;
        std::string own = layout;
        if (echo) own.erase(place, kEcho.size());
        RoomPlan plan;
        plan.channels = track_channels(own);
        if (place_.empty() || plan.channels.empty()) return {};
        if (!scene_) { if (!echo) plan.sources = ring_speakers(plan.channels); plan.bass = kBass; }
        else if (!scene_->heard(plan.channels).empty()) { plan.sources = scene_->direct(plan.channels); plan.voicing = scene_->voicing(); plan.bass = kBass * scene_->bass(); }
        if (plan.sources.empty()) return {};
        if (echo) {
            plan.echo = 1 + static_cast<int>(std::count(layout.begin(), layout.begin() + place, '-'));
            plan.channels.insert(plan.channels.begin() + plan.echo, {"DL", "DR"});
            for (auto& source : plan.sources) if (source.channel >= plan.echo) source.channel += 2;
        }
        renders_ = true; echo_ = echo;
        return plan;
    }
    // The room is gone. The output may play on as stereo.
    void closed() { std::lock_guard<std::mutex> lock(mutex_); renders_ = echo_ = false; }
    void worked(int64_t ns, int frames) { spent_.fetch_add(ns, std::memory_order_relaxed); frames_.fetch_add(frames, std::memory_order_relaxed); }

private:
    mutable std::mutex mutex_;
    std::string place_;
    std::optional<SceneRoom> scene_;
    uint64_t asked_ = 1, opened_ = 0;
    bool renders_ = false, echo_ = false;
    std::atomic<int64_t> spent_{0}, frames_{0};
};
} // namespace quest::audio
