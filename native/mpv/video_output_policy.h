#pragma once
#include <cstdint>
#include <string_view>

namespace quest {
enum class SourceSlotPhase { free, rendering, ready, acquired, retiring };

// acquire_frame only offers tokens newer than the last acquired token. Return skipped
// decoder images to MediaCodec as soon as their existing producer fences complete.
template<class Slots>
unsigned retire_superseded_decoder_images(Slots& slots, uint64_t acquired_token) {
    unsigned retired = 0;
    for (auto& slot : slots) {
        if (slot.phase == SourceSlotPhase::ready && slot.image && slot.token < acquired_token) {
            slot.phase = SourceSlotPhase::retiring;
            ++retired;
        }
    }
    return retired;
}

// The producer may overwrite its own RGBA texture in command order. Returning a
// decoder image to MediaCodec also requires its GPU read to have finished.
template<class Slots, class ImageReady>
auto writable_source_slot(Slots& slots, ImageReady image_ready, bool& waiting) -> typename Slots::value_type* {
    waiting = false;
    typename Slots::value_type* oldest = nullptr;
    for (auto& slot : slots) {
        if (slot.phase == SourceSlotPhase::free) return &slot;
        if (slot.phase == SourceSlotPhase::ready && (!oldest || slot.token < oldest->token))
            oldest = &slot;
    }
    if (oldest && oldest->image && !image_ready(*oldest)) {
        waiting = true;
        return nullptr;
    }
    return oldest;
}

// Decoder OES sampling converts YUV to RGB, but cannot tone-map PQ/HLG or map
// their wide gamut into the SDR eye-buffer contract. Profile 5 additionally
// needs the existing RPU/IPT conversion, even without a container transfer tag.
inline bool needs_sdr_color_conversion(std::string_view transfer, bool dolby_profile5) {
    return dolby_profile5 || transfer == "pq" || transfer == "hlg" ||
        transfer == "smpte2084" || transfer == "arib-std-b67";
}

// The first frames of a file can sit just before zero (MP4 edit lists, B-frame delay:
// -0.067 s in a playback report). Godot keeps the source paused after a seek until the
// first frame arrives, so refusing such a frame froze every seek back to the start.
// They are shown as zero.
inline int64_t shown_pts_us(int64_t pts_us) { return pts_us < 0 ? 0 : pts_us; }
// A file opened from the beginning is told to start precisely at 0, for MP4 edit lists. MPEG-TS has no
// index: mpv then searches it by time, jumping between its tail and head a dozen times, and lands past
// the first keyframe, so the picture began at the second one, seconds in (0.20.6). Reading
// from the first packet is already the beginning.
inline bool reads_from_first_packet(std::string_view file_format, int start_ms) {
    return start_ms == 0 && file_format == "mpegts";
}
// A saved loop (original_clip_core.h) can hold up to ten seconds of pictures before its beginning, hidden by its edit
// list. A jump to a keyframe near the start would land on them and show them.
inline bool jumps_exactly(bool requested, int64_t target_ms, bool hidden_lead) {
    return requested || (hidden_lead && target_ms < 10000);
}
inline double shown_position(double seconds) { return seconds < 0 ? 0.0 : seconds; }

inline bool can_export_decoder_image(bool requested, bool redraw, int rotation,
                                     bool hardware, bool color_conversion) {
    return requested && !redraw && rotation == 0 && hardware && !color_conversion;
}

// Only a failed hardware render during a paused seek can trigger a retry. Give MPV
// time to deliver a fresh frame after an invalid retained redraw.
struct SeekFrameRetry {
    int64_t position_ms = -1;
    bool exact = false;
    uint64_t floor = 0;
    int64_t retry_after_us = -1;

    // Godot queues the seek before pausing, so the play intent read with the seek
    // can still be the old one. Arm regardless; may_issue checks the latest intent.
    static SeekFrameRetry arm(int64_t position_ms, bool exact, uint64_t floor, bool layer, bool hardware) {
        return {position_ms, exact, !layer && hardware ? floor : 0};
    }

    void restarted(int64_t now_us) {
        if (floor && retry_after_us < 0) retry_after_us = now_us + 500000;
    }

    bool ready(uint64_t active_floor, uint64_t published_epoch, uint64_t failed_floor, int64_t now_us) const {
        return floor && floor == active_floor && floor == failed_floor && published_epoch < floor &&
            retry_after_us >= 0 && now_us >= retry_after_us;
    }

    // A playing source delivers fresh frames itself; a newer seek replaces this one.
    bool may_issue(bool desired_play, bool seek_pending, uint64_t active_floor, uint64_t published_epoch,
                   uint64_t failed_floor, int64_t now_us) const {
        return !desired_play && !seek_pending && ready(active_floor, published_epoch, failed_floor, now_us);
    }
};

// A speed-mode skip forward. MPV rounds an absolute keyframe seek back to the keyframe at or
// before the target; 8K VR keyframes are about 5 s apart, so a 3 s skip landed on the keyframe
// it started from, every time. MPV rounds a relative keyframe seek forward instead, so the skip
// becomes "this far from MPV's own clock" and lands on the first keyframe at or after the target.
// Its clock is the one MPV's seek adds to (time-pos). A clock already at or past the target
// (still the last requested time) still moves on to the next keyframe. Without a clock or a
// duration, or close to the end where there may be no later keyframe for a forward seek to
// find, it stays the absolute keyframe seek.
struct KeyframeSeek {
    bool relative = false;
    double seconds = 0.0; // relative: the step from MPV's clock; absolute: the target
};

inline constexpr double FORWARD_KEYFRAME_TAIL_S = 10.0;

inline KeyframeSeek forward_keyframe_seek(int64_t target_ms, bool clock_known, double clock_s,
                                          bool duration_known, double duration_s) {
    const double target_s = static_cast<double>(target_ms) / 1000.0;
    if (!clock_known || !duration_known || !(clock_s >= 0.0) || !(duration_s > 0.0) ||
        target_s > duration_s - FORWARD_KEYFRAME_TAIL_S)
        return {false, target_s};
    const double step = target_s - clock_s;
    return {true, step > 0.001 ? step : 0.001};
}

// A paused source shows its next frame by resuming until that frame is out; MPV then pauses again.
// MPV forgets to when the data runs out on the way (its cache pause ends the step, and the film
// would play on once the data is back) and this ends such a step instead.
struct FrameStepWatch {
    static constexpr int64_t LIMIT_US = 2000000;
    int64_t issued_us = -1;
    void issue(int64_t now_us) { issued_us = now_us; }
    void cancel() { issued_us = -1; }
    bool active() const { return issued_us >= 0; }
    // True when the source must be paused by hand.
    bool poll(bool paused, bool waiting_for_data, int64_t now_us) {
        if (!active()) return false;
        if (!paused && !waiting_for_data && now_us - issued_us < LIMIT_US) return false;
        issued_us = -1;
        return !paused;
    }
};

inline bool layer_video_chain_failed(bool layer, bool software_layer, bool error,
                                     std::string_view prefix, std::string_view message) {
    return layer && !software_layer && error && prefix == "cplayer" &&
        message.find("Could not initialize video chain.") != std::string_view::npos;
}

// MediaCodec refused the stream (H.264 High 10 on Quest) and MPV decodes it in software:
// frames the layer's decoder surface cannot take.
inline bool layer_software_decoder(bool layer, bool software_layer, std::string_view prefix,
                                   std::string_view message) {
    return layer && !software_layer && prefix == "vd" &&
        message.find("Using software decoding.") != std::string_view::npos;
}

// A file with no audio has nothing left once its software frames are refused: it ends as
// "nothing to play" before the video chain error or a snapshot moves it off the layer.
inline bool layer_end_is_software_fallback(bool layer, bool software_layer, bool software_decoder,
                                           bool nothing_to_play) {
    return layer && !software_layer && software_decoder && nothing_to_play;
}
}
