#pragma once
#include "frame_geometry.h"
#include <string>
#include <string_view>

namespace quest {
struct PlaybackFailure {
    std::string reason, stage, detail;
};

// Only fixed descriptions cross JNI. Log text may contain signed URLs or credentials.
inline PlaybackFailure playback_log_failure(const std::string& prefix, const std::string& text) {
    if (prefix.find("sub") != std::string::npos || prefix.find("audio") != std::string::npos || prefix == "ad") return {};
    const bool network = prefix.find("stream") == 0 || prefix.find("curl") == 0 || prefix.find("ffmpeg") == 0;
    if (network && (text.find("certificate verification failed") != std::string::npos || text.find("SSL peer certificate") != std::string::npos))
        return {"tls_failed", "reading", "TLS certificate verification failed"};
    if (network && (text.find("timed out") != std::string::npos || text.find("Timeout") != std::string::npos))
        return {"network_timeout", "reading", "Network read timed out"};
    // An HTTP address cast by a phone failed six times within 2 s each and nothing said why.
    // stream_curl logs "transfer failed: " and libcurl's own fixed wording for the error.
    if (prefix == "curl" && text.find("transfer failed") == 0) {
        const auto says = [&](const char* part) { return text.find(part) != std::string::npos; };
        if (says("resolve host")) return {"host_not_found", "opening", "Host name not resolved"};
        if (says("connect to server") || says("onnection refused")) return {"connection_failed", "opening", "Connection refused or unreachable"};
        if (says("SSL connect error")) return {"tls_failed", "opening", "TLS handshake failed"};
        if (says("returned nothing") || says("receiving data from the peer") || says("sending data to the peer"))
            return {"connection_failed", "reading", "Connection closed by the server"};
        // Headers with the film's size, then nothing, six times over.
        if (says("Transferred a partial file")) return {"source_cut", "reading", "Server closed the connection before the announced data"};
    }
    if ((prefix == "vd" || prefix == "cplayer" || prefix.find("vd/") == 0) &&
        (text.find("Error opening decoder") != std::string::npos || text.find("Failed to initialize a video decoder") != std::string::npos))
        return {"decoder_failed", "decoding", "Video decoder could not be started"};
    // The system refused a file on the headset's own storage (resumed from recent files 16 s
    // after a cold start, reported as a loading failure with no cause), or it is gone.
    if (prefix == "file" && text.find("Cannot open file") == 0) {
        if (text.find("Permission denied") != std::string::npos) return {"file_access_denied", "opening", "Local file permission denied"};
        if (text.find("No such file or directory") != std::string::npos) return {"not_found", "opening", "Local file not found"};
    }
    // An MP4 whose index was never written: the parser reached the end without one.
    if (prefix.find("ffmpeg") == 0 && text.find("moov atom not found") != std::string::npos)
        return {"media_incomplete", "parsing", "MP4 index not found"};
    return {};
}

// A proxied source logs what any other source logs. The one addition is the address the
// user typed for the proxy, so write that as <proxy> and keep the rest of the line.
// proxy is "http://host:port" or "http://[v6]:port", as validated in playback_proxy_jni.h.
inline std::string proxied_mpv_log(std::string_view module, std::string_view text, std::string_view proxy) {
    std::string line = "[" + std::string(module) + "] " + std::string(text);
    const auto authority = proxy.substr(proxy.rfind("http://", 0) == 0 ? 7 : 0);
    const auto colon = authority.rfind(':');
    auto host = colon == authority.npos ? authority : authority.substr(0, colon);
    const auto lower = [](char c) { return c >= 'A' && c <= 'Z' ? char(c + 32) : c; };
    const auto erase = [&](std::string_view part) {
        if (part.empty()) return;
        for (size_t at = 0; at + part.size() <= line.size();) {
            size_t n = 0;
            while (n < part.size() && lower(line[at + n]) == lower(part[n])) n++;
            if (n < part.size()) { at++; continue; }
            line.replace(at, part.size(), "<proxy>");
            at += 7;
        }
    };
    erase(authority);
    // A short name alone could be part of an unrelated word. With its port it is still removed above.
    if (host.size() >= 4) erase(host);
    if (host.size() >= 6 && host.front() == '[' && host.back() == ']') erase(host.substr(1, host.size() - 2));
    return line;
}

// MPV patch 0011 logs this fixed text once per playlist from another host that lists loopback
// addresses: a TVBox-style sender's own proxy, cast with only the outer address made reachable.
constexpr const char* kHlsLoopbackLog = "Thru3D HLS loopback reference ";
inline bool hls_loopback_log(const std::string& text) { return text.rfind(kHlsLoopbackLog, 0) == 0; }
// Opening still failed, without an HTTP status of its own: name the sender's playlist as the cause.
inline PlaybackFailure hls_loopback_failure(const PlaybackFailure& failure, bool seen) {
    if (!seen || (failure.reason != "unknown" && failure.reason != "network_timeout" && !failure.reason.empty())) return failure;
    return {"sender_local_address", "reading", "HLS playlist references the sending device's own address"};
}

inline PlaybackFailure playback_end_failure(int code, const PlaybackFailure& hint) {
    if (code == -14) return {"audio_output_failed", "output", "Audio output initialization failed"};
    if (code == -15) return {"video_output_failed", "output", "Video output initialization failed"};
    if (code == -16) return hint.reason == "decoder_failed" ? hint : PlaybackFailure{"nothing_to_play", "parsing", "No playable audio or video streams"};
    if (code == -17 && (hint.reason == "media_incomplete" || hint.reason == "source_cut")) return hint;
    if (code == -17) return {"unknown_format", "parsing", "Media format could not be determined or the file is damaged"};
    if (!hint.reason.empty()) return hint;
    return {"unknown", "opening", ""};
}

// The shared GPU slots hold at most 8192 on a side and 8192x4320 pixels, whatever the decoder.
// [tall]: PICO Space Pro's HEVC decoder takes pictures up to 8192x8192 (7680x7680 at 90 a second, 8192x8192 at
// 80; research/decode_limit_probe). The layer shows them whole; a copy is made at a size the slots hold.
constexpr long long kTallMaxPixels = 8192LL * 8192;
inline bool source_dimensions_supported(long long width, long long height, bool tall = false) {
    return width > 0 && height > 0 && (!exceeds_slots(width, height) ||
        (tall && width <= kSlotMaxSide && height <= kSlotMaxSide && width * height <= kTallMaxPixels));
}
// Measured on that headset only. Quest 3 refuses such pictures, and its and Space Pro's AV1 decoders do too;
// the decoder's own claims are no guide (Space Pro says it does not take them). PICO 4 Ultra counts as Quest 3.
inline bool tall_hevc_device(std::string_view manufacturer, std::string_view brand, std::string_view device) {
    const auto equal = [](std::string_view a, std::string_view b) {
        if (a.size() != b.size()) return false;
        for (size_t i = 0; i < a.size(); ++i) if ((a[i] >= 'A' && a[i] <= 'Z' ? a[i] + 32 : a[i]) != b[i]) return false;
        return true;
    };
    return (equal(manufacturer, "pico") || equal(brand, "pico")) && equal(device, "swan");
}
constexpr const char* kSourceDimensionsExceeded = "MPV source dimensions exceed the current GPU slot contract";

// A splice (an inserted HLS segment, joined transport streams) can change the decoded size or
// rotation in the middle of a file. A session's GPU slots keep one format, so the player reopens
// just past the change instead of ending playback.
constexpr const char* kSourceSizeChanged = "MPV midstream size change requires a new format generation";
constexpr const char* kSourceRotationChanged = "MPV midstream rotation change requires a new format generation";
constexpr const char* kSourceFrameFormatChanged = "MPV transformed source needs an explicit format mapping before publication";
inline bool source_format_changed(const std::string& text) {
    return text == kSourceSizeChanged || text == kSourceRotationChanged || text == kSourceFrameFormatChanged;
}

// a PICO 4 Ultra recording whose stream does not say which view is which eye. Every picture is
// refused, so waiting out the 15 s only hides why; three of that viewer's five tries were closed before then.
constexpr const char* kSpatialEyesUnknown = "MPV spatial video does not mark its left and right views";
constexpr int kSpatialRefusalLimit = 12;

// Some decoders reject the first packets of the new size instead (Quest 2, OMX.qcom.video.decoder.avc):
// after three errors MPV restarts decoding, the decoder images still queued for display are gone,
// and rendering one fails. The player reopens the same way.
constexpr const char* kSourceFrameLost = "MPV immutable color render: something happened";
inline const char* render_failure_reason(const std::string& text) {
    return source_format_changed(text) ? "source_format_changed" : text == kSourceFrameLost ? "source_frame_lost" : "video_output_failed";
}

// The render thread stores render_error and then render_failed; the control thread publishes the
// failure reason a little later. A status read in between must still carry the classified reason,
// or a lost source frame reports as a plain output failure and skips the reopen.
inline PlaybackFailure published_failure(const std::string& reason, const std::string& stage, bool render_failed,
    const std::string& render_error) {
    if (!reason.empty() || !render_failed) return {reason, stage, ""};
    return {render_failure_reason(render_error), "output", ""};
}

inline PlaybackFailure playback_exception_failure(const std::string& text) {
    if (source_format_changed(text))
        return {"source_format_changed", "output", ""};
    if (text == "MPV video output format did not become ready within 15 seconds")
        return {"output_timeout", "output", ""};
    if (text == kSourceDimensionsExceeded)
        return {"resolution_unsupported", "decoding", ""};
    if (text == kSpatialEyesUnknown)
        return {"spatial_unsupported", "decoding", ""};
    if (text == "MPV shared renderer failed to initialize")
        return {"video_output_failed", "output", ""};
    return {"unknown", "opening", ""};
}
}
