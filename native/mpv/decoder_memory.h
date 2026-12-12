#pragma once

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

// Up to 1080p a software decoder keeps pace on every supported headset; beyond it the hardware
// decoder is worth another attempt. An unknown size is not remembered.
inline bool software_can_carry(long long width, long long height) {
    return width > 0 && height > 0 && width * height <= 1920LL * 1088LL;
}

// Sources whose hardware decoder was abandoned in this process. A later open of the same source
// (a mode change reopens it) starts in software instead of waiting on that decoder again: its
// second stall is not always caught before the output deadline (UND3H467, MPEG-4 ASP in AVI).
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
