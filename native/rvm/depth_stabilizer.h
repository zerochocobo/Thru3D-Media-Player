#pragma once

#include "depth_growth.h"

#include <algorithm>
#include <cstdint>
#include <vector>

namespace quest {

/** 2D->3D near map from the depth model's relative inverse depth, ported from PTMediaServer's
 * realtime path (offline/two_dvr_gpu.py _GpuNearPreprocessor + two_dvr_render.py
 * TemporalDepthStabilizer, utils/scene_detection.py):
 *  1. scene cut (HSV hue/saturation histogram, Bhattacharyya; or, beyond PTMediaServer, a large
 *     motion-compensated gray residual with some colour change) resets all state;
 *  2. 5/95 percentile band, smoothed across frames (rebase on a whole-band jump, preserving
 *     temporal history within the same RGB shot);
 *  3. VVPS stabilizer: only the low-frequency base (box, min(h,w)/16) is smoothed in time and
 *     the current frame's detail is always re-added; the previous base is first moved by the
 *     global shift (phase correlation) where the picture shows that movement (kCarryFull; PTMediaServer
 *     moves all of it) and blended per tile by the motion-compensated gray
 *     residual (evidence gate), after a bounded affine match;
 *  4. foreground dilated by round(w/512) px (soft_shift hole fill).
 *  5. For Thru3D video, steady the reintroduced detail where the RGB neighbourhood
 *     is still. This final output is never fed back into the scene anchor.
 * Beyond PTMediaServer, the scene is the unit of depth (set_still_hold, on by default). Inside a
 * shot the model's answer for a picture that does not change wanders within a second or two, in
 * scale and in which part it takes for nearer; filtering frame to frame follows it. Instead:
 *  - the shot's first frame sets its scale; every later frame is brought to the shot's map by a
 *    scale and offset fitted where the picture has not changed, not stretched to its own band,
 *    so what moves is measured with the same ruler as what stays;
 *  - where the picture holds still, judged against the picture the held depth belongs to so that
 *    a fade lets go, the base follows at kSceneHold instead of 0.15;
 *  - a cut ends the scene and all of this starts over.
 * Also: a frame whose model output is flat (a black frame: every value the same)
 * has no depth in it. Inside a shot it repeats the previous map and keeps all history, instead of
 * showing one flat frame and starting over (a 20 px whole-picture flash on Foundation S01E02).
 * Pure C++ (no Android): host-testable. Not thread-safe.
 *
 * The PC path runs once per frame; here the model may skip frames. Every per-frame rate is
 * applied as 1 - (1 - a)^k for k source frames since the previous call, so time constants match. */
class DepthStabilizer {
public:
    DepthStabilizer(int width, int height);
    void reset();
    /** inv: model output (larger = nearer), w*h. rgb: the model input, float CHW in [0, 1].
     * frame_step: source frames since the previous call (>= 1). near: output w*h in [0, 1]. */
    void process(const float* inv, const float* rgb, int frame_step, float* near);
    bool last_cut() const { return last_cut_; }
    float last_dx() const { return last_dx_; }
    float last_dy() const { return last_dy_; }
    float last_response() const { return last_response_; }
    uint64_t cuts() const { return cuts_; }
    /** Diagnostics of the last call: motion residual (0-255), colour distance, the shot's residual level. */
    float last_residual() const { return mc_residual_; }
    float last_distance() const { return hist_distance_; }
    float residual_level() const { return residual_level_; }
    struct Timing { double scene_ms = 0, band_ms = 0, box_ms = 0, motion_ms = 0, blend_ms = 0, stabilize_ms = 0, dilation_ms = 0, detail_ms = 0, growth_ms = 0; };
    const Timing& last_timing() const { return timing_; }
    /** Foreground dilation radius in model pixels; negative restores the default round(w/512), >= 1. */
    void set_dilation(int radius) {
        if (radius != dilation_) previous_rgb_.clear();
        dilation_ = radius;
    }
    void set_detail_hold(bool enabled) {
        if (!enabled) previous_rgb_.clear();
        detail_hold_ = enabled;
    }
    /** Off by default; on with the model that has a memory (depth_runtime_jni.cpp). Still parts keep their depth longer (2 s sway on long real film 1.41 -> 1.04 px
     * at 4K and 50 %), and a surface that is seen to grow or shrink in the picture is moved nearer or farther by that much
     * instead of waiting for the model, whose own direction was wrong in 26 of 60 such places of real stereo films.
     * A change starts the scene again. */
    void set_grow(bool enabled) {
        if (enabled == grow_) return;
        grow_ = enabled;
        reset();
    }
    /** Off (0) by default. The model output that fills the whole near range: a scene whose 5/95 band is narrower is not
     * stretched to all of it. For a model whose output says how deep the scene is (Thru3D since 2026-12-31): people far
     * away then get no more than their share of the parallax, and narrower gaps beside their faces. Before the first frame or
     * at a reset: a change does not start the scene again. */
    void set_floor(float range) { floor_ = range > 0 ? range : 0.f; }
    /** Off by default; needs set_floor. Less parallax for what is far, so that narrower gaps open beside faces far away: only
     * the far part of the near map is pressed together (kFarKnee; what is nearer keeps its place), and a whole shot shallower
     * than the floor loses its parallax in the same proportion once more. Applied to the output alone: nothing that is kept
     * from frame to frame sees it.
     * wide: people who are small in the picture stand in that far part, and pressing it makes them flat. A shot that opens
     * with little of its picture near is therefore pressed less, by up to kFarSpare; how much is decided on its first map and
     * stays until the next cut, so somebody walking up still comes out of the screen. What is nearer than kFarKnee never
     * changes with it. (research/depth_p0/restart/film_wide/) */
    void set_far_ease(bool enabled, bool wide = true) { far_ease_ = enabled; far_wide_ = wide; }
    /** Off by default, for a model that remembers the frames before (depth_runtime_jni.cpp, Depth::Memory): one ruler for a whole
     * shot. Such a model keeps its own scale; fitting every frame to the shot's map or to the frame before then only adds
     * error (films with true depth, off within 2 s: 5.5 % alone, 9.8 % with the fits, 7.5 % with the ruler). The near band
     * widens at kRulerWiden where something leaves it, else drifts at kRulerDrift. Before the first frame or at a reset. */
    void set_ruler(bool enabled) { ruler_ = enabled; }
    /** For the next frame only: it starts a scene (1) or does not (0), known before the model ran (DepthCuts). */
    void set_cut(int known) { known_cut_ = known; }
    /** What the model's output is measured from and to, farthest and nearest. */
    float band_low() const { return lo_; }
    float band_high() const { return hi_; }
    const growth::Field& growth() const { return growth_; }
    /** Temporal smoothing speed: per-frame rates of the depth base and of the near band are multiplied
     * by speed (1 = PTMediaServer defaults, 2 = settles twice as fast, at most rate 1). */
    void set_speed(float speed) { speed_ = speed > 0 ? speed : 1.f; }
    /** Scene lock, on by default: the rate at which the base follows a new frame where the picture
     * holds still (0 turns the scene lock and the scene anchor off: the frame-to-frame filter of
     * before, 0.15 at speed 1.5, each frame stretched to its own band). See the class comment. */
    void set_still_hold(float rate) { still_hold_ = rate > 0 ? std::min(rate, 1.f) : 0.f; }
    /** Gray levels of explained change for a full carry of the history with the global shift (see
     * kCarryFull); 0 carries it everywhere, as before 2026-12-04. */
    void set_carry_full(float levels) { carry_full_ = levels > 0 ? levels : 0.f; }
    /** Frames that repeated the previous map because the model's output was flat. */
    uint64_t flat_frames() const { return flat_frames_; }
    /** Frames whose scale and offset were fitted to the scene's map (scene anchor). */
    uint64_t anchor_fits() const { return anchor_fits_; }
    /** Pixels of the picture inside a letterboxed model input; only they set the near band
     * (empty or invalid: the whole map). */
    void set_content(int x, int y, int width, int height) {
        const bool valid = width > 0 && height > 0 && x >= 0 && y >= 0 && x + width <= w_ && y + height <= h_;
        if (!valid) { x = y = 0; width = w_; height = h_; }
        if (cx_ != x || cy_ != y || cw_ != width || ch_ != height) previous_rgb_.clear();
        cx_ = x; cy_ = y; cw_ = width; ch_ = height;
    }

    static constexpr float kRulerDrift = 0.005f, kRulerWiden = 0.03f, kRulerMargin = 0.05f; // set_ruler: per source frame; share of the band
    static constexpr float kFarKnee = 0.6f;     // far ease: near values below this are pressed together, those above are left alone
    static constexpr float kFarPress = 0.6f;    // far ease: how much the farthest loses
    static constexpr float kFarSpare = 0.75f;   // wide shot: how much of that press it is spared
    static constexpr float kFarWide = 0.3f, kFarClose = 0.8f; // wide shot: a quarter of the picture is nearer than this, all of it at the first, none at the second
    static constexpr float kFarFollow = 0.01f;  // far ease: how fast a shot's gain follows its spread, per source frame (4 s at 24 fps)
    // Scene lock. Foundation S01E02 4:58-14:00, 12,996 frames, 4K px of disparity at strength 50%:
    // still 24 px tiles travelled 5.01 px within 2 s (worst 5% 16.7, 40% of them above 4 px) with the
    // frame-to-frame filter, and 2.07 / 1.73 / 1.53 px at 0.02 / 0.01 / 0.005 with the scene anchor
    // (at 0.01, with kCutMinResidual: 1.48, worst 5% 4.9, 8% above 4 px). The step between what moves
    // and the still picture beside it differs from the model's by 0.74 px before and 0.77 / 0.82 / 0.85
    // after. Depth edges are 13% lower (2.62 -> 2.27 px per model pixel): frames are no longer stretched
    // to their own band.
    static constexpr float kSceneHold = 0.01f;
    // Scene anchor: the model must agree this well with the scene's map where the picture holds
    // still, and its scale stay within this factor of the band's, to be fitted; else the scene's last
    // scale is used. The scale returns to the band's at kAnchorRecentre per frame.
    static constexpr float kAnchorCorrelation = 0.5f, kAnchorScaleRange = 2.5f, kAnchorRecentre = 0.01f;
    // The base history follows the global shift only where the picture shows that it moved: in each cell
    // of the small grid (3 x 3 box), by how much closer its gray is to the shifted previous frame than to
    // the unshifted one, fully at kCarryFull gray levels (0-255). An even area (a dark coat, a sky) cannot
    // show a movement, and carried there at the scene hold the history drifted past the model, which kept
    // its layout: Foundation S01E02 4:58-14:00, still tiles 1.48 -> 1.17 px in 2 s (worst 5% 4.92 -> 4.00),
    // the whole picture 0.95 -> 0.53, worst window 22.4 -> 14.0 px. On 3,404 pan frames depth edges stay as
    // close to the model's own as on still frames (+0.07 px both); carrying nowhere left them behind
    // (+0.32, worst 5% 6.7 -> 8.1).
    static constexpr float kCarryFull = 3.0f;
    // grow_: how much slower the base follows where nothing changes; how fast detail kept from the last frame is given up;
    // how fast the base may follow the model along a growing surface, and how far beyond the growth itself; depth of the far end of the
    // 0..1 map, whose zero is not infinity; how far past the front limit the base is remembered.
    static constexpr float kQuietLock = 0.92f, kDetailLeave = 0.035f, kGrowthFollow = 0.25f, kGrowthLimit = 3.f, kNearOffset = 0.25f, kFront = 1.6f;
    // A band narrower than this share of the shot's band is a failed frame, not a flat scene.
    static constexpr float kFlatBand = 0.02f;
    // Parameters (PTMediaServer defaults).
    static constexpr float kNormAlpha = 0.10f, kNormReset = 1.0f;
    static constexpr float kDepthAlpha = 0.20f, kEvidenceLock = 0.5f;
    static constexpr float kAffineMaxScale = 0.20f, kAffineMaxBias = 0.12f;
    static constexpr float kMcMinResponse = 0.05f, kMcMaxShift = 96.0f;
    static constexpr float kEvidLo = 6.0f, kEvidHi = 36.0f;
    static constexpr float kCutThreshold = 0.4f, kCutRefEma = 0.95f;
    static constexpr int kCutCooldown = 24;
    // Second cut signal (not in PTMediaServer): a shot change inside one grade keeps its colours
    // (distance 0.10-0.14, as ordinary motion) but not its picture. Mean gray residual after the
    // global shift, 0-255 on the small grid: portrait_cuts cuts 10.7-11.8, its other frames <= 5.9.
    // Quiet for kCutResidualHold source frames after any cut: right after a cut in an HDR10 action
    // montage, fast motion and grain flicker repeated it 2-9 frames later.
    static constexpr float kCutResidual = 8.5f, kCutResidualDistance = 0.08f;
    static constexpr int kCutResidualHold = 12;
    // The residual must also jump above the shot's own recent level (an EMA of its residual), or rise
    // less while the colours jump too: rippling water, grain or a handheld camera hold it at 20-28 for
    // seconds, and Foundation S01E02 (4:58-14:00) then re-cut every hold, 13-14 frames, resetting the
    // map each time (156 of its 301 cuts were inside a shot). portrait_cuts' 10.7-11.8 stand on <= 5.9.
    static constexpr float kCutResidualRise = 1.8f, kCutResidualLevelRate = 0.2f;
    static constexpr float kCutResidualRiseWithJump = 1.25f, kCutResidualJump = 0.10f;
    // A colour cut (distance > kCutThreshold) must also jump by kCutJump against the previous call
    // or change the picture (residual > kCutResidual). Same film: its real cuts jumped by a median
    // 0.36 with residual < 8.5 in 3%; fire and slowly lit sets drifted past 0.4 at +0.03-0.07 with
    // residual 3-7, against a reference that trails them.
    static constexpr float kCutJump = 0.12f;
    // No cut without a change of picture. Same film: its 148 real cuts change the gray by 6.6 or more
    // (mean absolute, 0-255); 7 of 26 verdicts off them sat in shots at luma 4-18 that changed by 0.7-3.4.
    static constexpr float kCutMinResidual = 3.0f;

    // Exposed for tests: phase correlation of two equally sized float images (Hann windowed).
    // Returns the shift (dx, dy) that registers a onto b, b(x) ~ a(x - d); response in [0, 1].
    static void phase_correlate(const std::vector<float>& a, const std::vector<float>& b, int w, int h,
                                float* dx, float* dy, float* response);

private:
    friend class DepthCuts;
    int w_, h_, sw_, sh_;
    bool have_band_ = false, initialized_ = false, have_small_ = false;
    float speed_ = 1.f, still_hold_ = kSceneHold, carry_full_ = kCarryFull;
    std::vector<float> moved_small_, moved_box_, moved_; // carry weight: small grid, boxed, model grid
    bool flat_ = false;
    bool anchored_ = false, have_scale_ = false; // scene anchor: this frame was fitted; the scene has a scale
    float scale_s_ = 1.f, scale_b_ = 0.f; // the scale and offset last fitted in this scene
    uint64_t flat_frames_ = 0, anchor_fits_ = 0;
    int cx_ = 0, cy_ = 0, cw_ = 0, ch_ = 0; // content rectangle (cw_ 0: the whole map)
    float lo_ = 0, hi_ = 1, floor_ = 0;
    bool far_ease_ = false, far_wide_ = true, ruler_ = false;
    int known_cut_ = -1;
    bool compared_ = false; // this frame's colours were compared with the shot's
    float depth_ = 0; // the scene's own spread, followed slowly (far ease)
    float press_ = kFarPress; // how much the farthest loses in this shot
    void open_far(const float* near);
    void ease_far(float* near) const;
    float range() const { return std::max(hi_ - lo_, floor_); } // what is brought to 0..1, from lo_ up
    std::vector<float> near_, base_cur_, base_prev_, base_warp_, tmp_, alpha_;
    std::vector<uint8_t> gray_;
    std::vector<float> small_cur_, small_prev_, resid_small_;
    std::vector<float> ref_small_; // still hold: gray the held base belongs to
    std::vector<float> last_near_; // previous output, repeated by a flat frame
    bool detail_hold_ = false, grow_ = false;
    growth::Field growth_;
    std::vector<float> open_, surface_; // grow_: growth at each pixel (empty: none), the near map on the small grid
    std::vector<float> previous_rgb_; // picture corresponding to last_near_, only for detail hold
    std::vector<float> held_;      // scene anchor: the scene's map so far (before dilation)
    // Scene cut detector.
    std::vector<float> ref_hist_, hist_;
    float hist_distance_ = 0, previous_distance_ = 0;
    bool have_ref_ = false;
    int cooldown_left_ = 0;
    int dilation_ = -1;
    bool last_cut_ = false;
    int since_cut_ = 1 << 20; // source frames since the last cut
    // Motion of this frame against the previous model input (small grid), shared by the cut test and the stabilizer.
    bool mc_valid_ = false;
    float mc_dx_ = 0, mc_dy_ = 0, mc_residual_ = 0;
    float residual_level_ = 0; // EMA of this shot's motion residual (0: none yet)
    float last_dx_ = 0, last_dy_ = 0, last_response_ = 0;
    uint64_t cuts_ = 0;
    Timing timing_;

    bool scene_cut(const float* rgb, int frame_step);
    void look(const float* rgb, int frame_step);    // last_cut_: does the picture say that a scene starts?
    void settle(int frame_step, bool denied = false); // what the next look() compares with
    void follow_reference(int frame_step);
    void motion(const float* rgb);
    void band(const float* inv, int frame_step);
    bool anchor(const float* inv, int frame_step);
    void stabilize(int frame_step);
    void hold_detail(const float* rgb, int frame_step, float* near);
    void measure_growth(int frame_step);
    void carry_where_moved(); // base_warp_ back towards base_prev_ where the picture shows no movement
};

/** Does a scene start with this picture? Asked before the model runs, for one that remembers the frames before: it must not
 * see a new scene through the memory of the old one, nor lose its memory without need. What DepthStabilizer goes by on its
 * own is only a suspicion here. About a quarter of those were no cuts (fast movement, flashes, smoke: 41 flat films), and each started the depth of the whole picture over. So the model is asked for the
 * depth of the suspected picture without its memory: where most of the last picture is still found nearby and the depth has
 * the same layout, the scene goes on. Not thread-safe; its own object, apart from the stabilizer, which runs a frame behind. */
class DepthCuts {
public:
    DepthCuts(int width, int height) : eye_(width, height) {}
    void reset() { eye_.reset(); layout_.clear(); spread_ = 0; }
    void set_content(int x, int y, int width, int height) { eye_.set_content(x, y, width, height); }
    /** rgb: the model input, CHW in [0, 1]. Every frame, then settle(). */
    bool suspect(const float* rgb, int frame_step);
    /** [alone]: the model's output for the suspected picture without its memory. */
    bool confirm(const float* alone) const;
    /** [inv]: the output that was used. */
    void settle(bool cut, const float* inv);
    /** How much of the last picture is found again near its place in this one, 0..1 (0 too where it has no texture). */
    float found_again() const;

    static constexpr float kFoundAgain = 0.7f, kSameLayout = 0.6f;

private:
    static constexpr int kLayoutW = 48, kLayoutH = 28;
    DepthStabilizer eye_;
    std::vector<float> layout_; // the last output, small
    float spread_ = 0;          // and its 5/95 band
    int step_ = 1;
    std::vector<float> small(const float* inv, float* spread) const;
};

} // namespace quest
