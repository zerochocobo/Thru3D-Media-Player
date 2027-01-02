#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <deque>
#include <mutex>
#include <string>
#include <string_view>

namespace quest {

// MPV's "vd" line when a MediaCodec decoder was given up on mid-file and the next method is tried.
inline bool hardware_decoder_abandoned(std::string_view prefix, std::string_view message) {
    return prefix == "vd" && message.rfind("Attempting next decoding method after failure of", 0) == 0 &&
        message.find("mediacodec") != std::string_view::npos;
}

// MPV's player line when a jump in the audio timestamps (a recording spliced every few seconds)
// makes it start decoding afresh where it is: no seek, but the decoder's queued images are gone.
constexpr bool playback_reset(std::string_view prefix, std::string_view message) {
    return prefix == "cplayer" && message.rfind("Reset playback due to audio timestamp reset", 0) == 0;
}

// Up to 1080p a software decoder keeps pace on every supported headset; beyond it the hardware
// decoder is worth another attempt. An unknown size is not remembered.
inline bool software_can_carry(long long width, long long height) {
    return width > 0 && height > 0 && width * height <= 1920LL * 1088LL;
}

// MediaCodec KEY_OPERATING_RATE for a film: its own frame rate, rounded up (59.94 -> 60), as ExoPlayer asks; 0 when
// unknown. H.264 beyond 4K asks for 60 pictures a second at least: the Snapdragon 865 sizes the decoder's clock for an
// average picture, and the 2 MB key pictures of a 77 Mbit/s 7680x3840 film at 29.97 then came too late, three to four
// pictures lost every second (PICO 4, 2027-01-02; none at 60). 8K HEVC and 4K H.264 at 82-87 Mbit/s keep up at their own
// rate and keep it. Never more than the 7,776,000 blocks a second that decoder states (56 at 8192x4320).
inline int decoder_operating_rate(double fps, std::string_view codec, long long width, long long height) {
    const int rate = fps >= 1.0 && fps <= 240.0 ? static_cast<int>(std::ceil(fps - 0.01)) : 0;
    if (rate == 0 || codec != "h264" || width <= 0 || height <= 0 || width * height <= 4096LL * 2304LL) return rate;
    const long long blocks = ((width + 15) / 16) * ((height + 15) / 16);
    return std::max(rate, static_cast<int>(std::min(60LL, 7776000LL / blocks)));
}

// AVI carries no presentation times, and the MediaCodec decoders of the Android 10 headsets (PICO 4, 4 Pro,
// Neo3) then return no picture: "Input packet is missing PTS" until the output deadline.
// An HTTP address (cloud, server, SMB or USB through the local proxy) differs on every open, so AbandonedHardware never finds it again:
// such a file starts in software. Newer headsets were not seen to fail and keep the hardware decoder.
// Matroska files of that age hold the same MPEG-4 video as "V_MS/VFW/FOURCC": only decoding times again (S24JQ2WR).
inline bool remote_untimed_in_software(std::string_view path, int device_api, std::string_view format, std::string_view codec,
                                       long long width, long long height) {
    const bool remote = path.rfind("http://", 0) == 0 || path.rfind("https://", 0) == 0;
    const bool untimed = format == "avi" || (codec == "mpeg4" && (format == "mkv" || format.rfind("matroska", 0) == 0));
    return remote && device_api > 0 && device_api <= 29 && untimed && software_can_carry(width, height);
}

// Sources whose hardware decoder was abandoned in this process. A later open of the same source
// (a mode change reopens it) starts in software instead of waiting on that decoder again: its
// second stall is not always caught before the output deadline (MPEG-4 ASP in AVI).
// Process lifetime only; a proxy address that changes per open is simply not found.
class AbandonedHardware {
public:
    explicit AbandonedHardware(size_t capacity = 32) : capacity_(capacity) {}
    void remember(const std::string& source) {
        if (source.empty()) return;
        std::lock_guard<std::mutex> lock(mutex_);
        for (const auto& known : sources_) if (known == source) return;
        if (sources_.size() >= capacity_) sources_.pop_front();
        sources_.push_back(source);
    }
    bool contains(const std::string& source) const {
        std::lock_guard<std::mutex> lock(mutex_);
        for (const auto& known : sources_) if (known == source) return true;
        return false;
    }
private:
    const size_t capacity_;
    mutable std::mutex mutex_;
    std::deque<std::string> sources_;
};

}  // namespace quest
