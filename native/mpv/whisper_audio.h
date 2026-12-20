#pragma once
#include <algorithm>
#include <cstdint>
#include <cmath>
#include <iomanip>
#include <locale>
#include <sstream>
#include <functional>
#include <string>
#include <stdexcept>
#include <utility>
#include <vector>

namespace quest {
// Control thread only. Negative dB lives on the AO, independently of lavfi
// (which is destroyed on seek), base volume, mute, and narration ducking.
class WhisperAudio {
public:
    using Command = std::function<int(const std::vector<std::string>&)>;
    explicit WhisperAudio(Command command) : command_(std::move(command)) {}
    // Catch attacks on the parallel branch before they push the dry sound
    // down through the shared limiter during the following syllable.
    static const char* graph() {
        return "@thru_whisper:lavfi=[acompressor=threshold=0.0316227766:ratio=6:"
               "attack=0.1:release=250:makeup=1:knee=2.8284271247:"
               "link=maximum:detection=peak:mix=0,volume=1:precision=double,"
               "alimiter=limit=0.95:attack=5:release=80:level=false:latency=true]";
    }
    static bool valid(int step) { return step >= -100 && step <= 100; }
    static double db(int step) { return step * (20.0 * std::log10(5.0) / 100); }
    int step = 0;
    bool enhanced = false;
    uint64_t serial = 0;
    std::string error;
    bool pending() const { return pending_; }

    void request(int value, bool boost, uint64_t sequence, int64_t now_ms) {
        if (!valid(value)) return;
        sequence_ = sequence;
        if (pending_ && value == target_ && boost == boost_) return;
        target_ = value; boost_ = boost;
        error.clear();
        // While a graph is starting, new drag events replace its goal, not its timeout.
        if (!installed_ && needs_graph()) {
            if (command_({"af", "add", graph()}) < 0) { fail(); return; }
            installed_ = true;
            invalidate(now_ms);
        } else if (pending_) {
            // Continuous drags can deliver a new target every control tick.
            // Keep the elapsed time since the last applied sample so the
            // ramp actually follows the hand instead of waiting for release.
            start_gain_ = gain_; start_wet_ = wet_;
            started_ = std::max(last_step_, now_ms - 30);
        } else {
            begin(now_ms);
        }
    }
    void invalidate(int64_t now_ms) {
        if (!installed_) return;
        ready_ = false; ready_since_ = -1; last_probe_ = now_ms - 100;
        wet_ = 0; gain_ = std::min(0.0, gain_);
        begin(now_ms);
    }
    void tick(int64_t now_ms, bool playing = true) {
        if (!pending_) return;
        if (now_ms - last_step_ < 15 && (playing || db(target_) >= attenuation_)) return;
        last_step_ = now_ms;
        // First request and changes while paused must protect the very first
        // output buffer. Do not wait for a graph that needs playback to initialize.
        if (!started_audio_ || !playing || (installed_ && !ready_)) {
            const double initial = std::min(0.0, db(target_));
            if (initial < attenuation_) attenuate(initial);
            if (initial < gain_) start_gain_ = gain_ = initial;
            started_audio_ = true;
        }
        if (installed_ && !ready_) {
            if (!needs_graph()) {
                remove();
            } else {
                if (!playing) ready_since_ = -1;
                if (now_ms - last_probe_ < 100) return;
                last_probe_ = now_ms;
                if (!mix(0) || !scale(1)) {
                    if (playing && ready_since_ < 0) ready_since_ = now_ms;
                    if (playing && now_ms - ready_since_ >= 2000) fail();
                    return;
                }
                ready_ = true; ready_since_ = -1;
                start_wet_ = wet_ = 0; start_gain_ = gain_ = attenuation_;
                started_ = now_ms;
            }
        }
        const double t = std::clamp((now_ms - started_) / 150.0, 0.0, 1.0);
        const double next = start_gain_ + (db(target_) - start_gain_) * t;
        const double wet = start_wet_ + ((boost_ ? 1.0 : 0.0) - start_wet_) * t;
        // A single signed ramp crosses unity. Apply decreases first. The
        // compressor blends dry/wet, so (1 + wet) restores the dry coefficient.
        const double cut = std::min(0.0, next);
        if (cut < attenuation_) attenuate(cut);
        if (installed_) {
            const double multiplier = (1 + wet) * std::pow(10.0, std::max(0.0, next) / 20);
            const double fraction = wet / (1 + wet);
            if (wet > wet_ && !mix(fraction)) { fail(); return; }
            if (!scale(multiplier)) { fail(); return; }
            if (wet < wet_ && !mix(fraction)) { fail(); return; }
        }
        if (cut > attenuation_) attenuate(cut);
        gain_ = next; wet_ = wet;
        if (t < 1 && (start_gain_ != db(target_) || start_wet_ != (boost_ ? 1.0 : 0.0))) return;
        if (installed_ && !needs_graph()) remove();
        finish();
    }

private:
    Command command_;
    bool installed_ = false, ready_ = false, pending_ = false, started_audio_ = false;
    int target_ = 0;
    bool boost_ = false;
    uint64_t sequence_ = 0;
    int64_t started_ = 0, last_step_ = 0, ready_since_ = -1, last_probe_ = -100;
    double wet_ = 0, start_wet_ = 0, gain_ = 0, start_gain_ = 0, attenuation_ = 0;
    bool needs_graph() const { return target_ > 0 || boost_; }
    void begin(int64_t now) {
        pending_ = true; started_ = now; last_step_ = now - 15;
        start_gain_ = gain_; start_wet_ = wet_;
    }
    void finish() {
        step = target_; enhanced = boost_; serial = sequence_; pending_ = false;
    }
    void attenuate(double value) {
        if (command_({"set", "volume-gain", decimal(value)}) < 0) {
            // Do not start an attenuated file at unity on an incompatible core.
            throw std::runtime_error("MPV file attenuation failed");
        }
        attenuation_ = value;
    }
    void remove() {
        if (command_({"af", "remove", "@thru_whisper"}) < 0)
            throw std::runtime_error("MPV file gain removal failed");
        installed_ = ready_ = false;
    }
    void fail() {
        if (installed_) remove();
        // Never discard an existing attenuation when an optional effect fails.
        target_ = std::min({target_, 0, static_cast<int>(std::floor(attenuation_ / db(1) + 1e-8))});
        target_ = std::max(-100, target_);
        gain_ = db(target_);
        if (gain_ != attenuation_) attenuate(gain_);
        boost_ = false; wet_ = 0;
        error = "whisper_filter_unavailable"; finish();
    }
    bool mix(double value) {
        return command_({"af-command", "thru_whisper", "mix", decimal(value), "acompressor"}) >= 0;
    }
    bool scale(double value) {
        return command_({"af-command", "thru_whisper", "volume", decimal(value), "volume"}) >= 0;
    }
    static std::string decimal(double value) {
        std::ostringstream stream;
        stream.imbue(std::locale::classic());
        stream << std::fixed << std::setprecision(8) << value;
        return stream.str();
    }
};
} // namespace quest
