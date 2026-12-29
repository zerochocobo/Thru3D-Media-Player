#pragma once
#include <charconv>
#include <cstdint>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include "json_quote.h"

namespace quest::audio {

// The decoder owns the determination that a layout cannot be converted. Do
// not infer it from missing PTS, a silent channel or generic libavcodec errors.
struct Layout {
    int track = 0, channels = 0, rate = 0;
    std::string status, order, roles, format, reason;

    bool rejected() const { return status == "rejected"; }
    // The sound around a 360 camera, already mixed to a ring of speakers. The
    // track itself has directions, no speakers to name.
    bool field() const { return status == "field"; }
    bool speakers() const { return order == "native" || order == "custom"; }

    static int number(std::string_view field) {
        if (field.empty()) return 0;
        int n = 0;
        auto result = std::from_chars(field.data(), field.data() + field.size(), n);
        return result.ec == std::errc{} && result.ptr == field.data() + field.size() && n > 0 ? n : 0;
    }
    // Only the private decoder event. Never retain a general log message or
    // an arbitrary stream-supplied channel name in diagnostics.
    static Layout parse(std::string_view module, std::string_view line) {
        constexpr std::string_view prefix = "THRU3D_AUDIO_LAYOUT ";
        if (module != "ad" || line.size() > 512 || line.substr(0, prefix.size()) != prefix) return {};
        line.remove_prefix(prefix.size());
        while (!line.empty() && (line.back() == '\r' || line.back() == '\n')) line.remove_suffix(1);
        auto read = [&](std::string_view key) -> std::string_view {
            if (line.substr(0, key.size()) != key) return {};
            line.remove_prefix(key.size());
            const auto token = line.substr(0, line.find(' '));
            line.remove_prefix(token.size() + (token.size() < line.size()));
            return token;
        };
        Layout result;
        result.track = number(read("track="));
        result.status = read("status=");
        result.order = read("order=");
        result.roles = read("roles=");
        result.channels = number(read("channels="));
        result.rate = number(read("rate="));
        result.format = read("format=");
        result.reason = read("reason=");
        if (!line.empty() || !result.track || !result.channels || !result.rate ||
            result.roles.empty() || result.roles.size() > 256 ||
            result.roles.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+_") != std::string::npos ||
            result.format.empty() || result.format.size() > 16 ||
            result.format.find_first_not_of("abcdefghijklmnopqrstuvwxyz0123456789_") != std::string::npos)
            return {};
        if (result.rejected()) {
            if (result.order == "native" || result.order == "unspec") {
                if (result.reason != "too_many") return {};
            } else if (result.order != "ambisonic" && result.order != "custom") return {};
            if (result.reason != "ambisonic" && result.reason != "unsupported" &&
                result.reason != "duplicate" && result.reason != "unknown" &&
                result.reason != "too_many") return {};
        } else if (result.reason != "none" ||
                   !((result.status == "native" && result.order == "native") ||
                     (result.status == "unspecified" && result.order == "unspec") ||
                     (result.status == "reordered" && result.order == "custom") ||
                     (result.field() && result.order == "ambisonic"))) {
            return {};
        }
        return result;
    }
};

// One instance per mpv client. Accessed only on that client's event thread.
class LayoutState {
    std::unordered_map<int, Layout> tracks_;
    int requested_ = -1, failed_ = 0;
    uint64_t serial_ = 0;
public:
    void select(int id) {
        if (requested_ != id) failed_ = 0;
        requested_ = id;
    }
    const Layout* track(int id) const {
        auto it = tracks_.find(id);
        return it == tracks_.end() ? nullptr : &it->second;
    }
    bool observe(std::string_view prefix, std::string_view line) {
        auto layout = Layout::parse(prefix, line);
        if (!layout.track) return false;
        const int id = layout.track;
        if (!layout.rejected()) {
            if (failed_ == id) failed_ = 0;
        } else if (requested_ < 0 || requested_ == id) {
            failed_ = id;
            ++serial_;
        }
        tracks_[id] = std::move(layout);
        return true;
    }
    // mpv may have given up on the track before the next snapshot. Keep
    // the original id in that case, never reassign a delayed event to a new aid.
    const Layout* failure(int active) {
        if (active && active != failed_) failed_ = 0;
        return failed_ ? track(failed_) : nullptr;
    }
    std::string failure_json(int active) {
        const auto* entry = failure(active);
        if (!entry) return "{}";
        return "{\"track_id\":" + std::to_string(entry->track) +
            ",\"serial\":" + std::to_string(serial_) + ",\"reason\":" + json_quote(entry->reason) + "}";
    }
};

// A channel count alone cannot distinguish 5.1 from 6.0 or a sound field.
// Prefer the real decoded layout after a successful conversion. For tracks not
// yet opened only publish names backed by an explicit channel assignment.
inline std::string input_layout(const Layout* decoded, const std::string& actual,
                                const std::string& order, const std::string& demux) {
    if (decoded && (!decoded->speakers() || decoded->rejected())) return {};
    if (decoded && !actual.empty()) return actual;
    return order == "native" || order == "custom" ? demux : "";
}
} // namespace quest::audio
