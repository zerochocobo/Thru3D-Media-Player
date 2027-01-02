#pragma once
#include <algorithm>
#if defined(__ARM_NEON)
#include <arm_neon.h>
#endif
#include <cmath>
#include <stdexcept>
#include <vector>

namespace quest {
// Still-photo range: cap the 100% base first, then apply strength. Capping after strength
// made large photographs hit 96px before 100%, leaving the 100..200% rail ineffective.
// Video retains its own realtime cap. Fractional strengths must not snap to a 2px minimum.
// 2D->3D "eye shift" (depth_eyes.gd): what each eye takes of the parallax, in halves of it. 0: both eyes move half each.
// 1, 2: the left or the right eye moves all of it and the other one shows the picture as it is. The places on the
// screen plane are the same ones in all three, and so is the distance between the eyes' pictures of anything.
struct EyeShares {
    float left = 1.f, right = 1.f;
    float operator[](int eye) const { return eye == 0 ? left : right; }
    float most() const { return left > right ? left : right; }
    bool operator==(const EyeShares& o) const { return left == o.left && right == o.right; }
    bool operator!=(const EyeShares& o) const { return !(*this == o); }
};
inline EyeShares eye_shares(int mode) { return mode == 1 ? EyeShares{2.f, 0.f} : mode == 2 ? EyeShares{0.f, 2.f} : EyeShares{}; }
inline float photo_half_shift(int width, float strength) {
    if (width < 1 || !std::isfinite(strength) || strength < 0.f || strength > 2.f)
        throw std::invalid_argument("Invalid photo disparity strength");
    return std::max(2.f, std::min(96.f, width * 0.035f)) * strength * 0.5f;
}

// Still-image normalization. Only the content rectangle contributes to the band or
// foreground dilation; the surrounding padding is extended from its nearest content
// pixel so linear sampling cannot pull artificial depth into the picture's edges.
// Constant/invalid depth stays on the screen plane. Throws for an invalid rectangle.
void photo_near_map(const float* inverse, int width, int height,
                    int x, int y, int content_width, int content_height, float* near);

// Disparity-gradient limit for a still about to be warped: near may fall by at most
// 0.9 / half_columns per model column, where half_columns is one eye's shift in model columns
// at the strength being rendered. The shared warp fills a disocclusion by the inverse warp at
// the hole's own depth; behind a sharper fall that lookup reaches back across the silhouette and
// repeats the subject's contour (hair, face, arms floating outside). Within the limit the lookup
// stays monotone and the background beside the subject is stretched instead. Header-only so the
// render bridge (a separate library) and the host tests share it. Padding is re-extended.
inline void photo_limit_gradient(float* near, int width, int height,
                                 int x, int y, int cw, int ch, float half_columns) {
    if (!near || width < 1 || height < 1 || x < 0 || y < 0 || cw < 1 || ch < 1 ||
        x > width - cw || y > height - ch || !std::isfinite(half_columns))
        throw std::invalid_argument("Invalid photo gradient limit");
    if (half_columns <= 0.f) return;
    const float slope = 0.9f / half_columns;
    const int reach = static_cast<int>(std::ceil(1.f / slope));
    // Distance outside, columns inside: branch-free loops the compiler vectorizes (2D->3D limits
    // every video depth map). Near values are in [0, 1], so falls that reach zero leave the max
    // unchanged and the result equals stopping at the first non-positive fall.
    std::vector<float> line(static_cast<size_t>(cw));
    for (int row = y; row < y + ch; ++row) {
        float* r = near + static_cast<size_t>(row) * width + x;
        std::copy(r, r + cw, line.begin());
        const float* l = line.data();
        for (int d = 1; d <= reach && d < cw; ++d) {
            const float drop = slope * d;
            for (int col = d; col < cw; ++col) r[col - d] = std::max(r[col - d], l[col] - drop);
            for (int col = 0; col + d < cw; ++col) r[col + d] = std::max(r[col + d], l[col] - drop);
        }
    }
    for (int row = 0; row < height; ++row) for (int col = 0; col < width; ++col)
        if (row < y || row >= y + ch || col < x || col >= x + cw)
            near[static_cast<size_t>(row) * width + col] =
                near[static_cast<size_t>(std::clamp(row, y, y + ch - 1)) * width + std::clamp(col, x, x + cw - 1)];
}
// One eye's near map for edge stretching (video, windows, stills): a map for each eye instead of one for both.
//   the side this eye uncovers: what is behind follows the near thing and lets go of it over some twelve times the
//     gap, level at both ends, so nothing is widened by more than an eighth and the band has no visible outer edge;
//   the other side is left as it is: the picture folds there and the nearest surface is drawn, a plain cut. Limited
//     as well (photo_limit_gradient), it squeezed the background into a few pixels: broken, dotted lines.
// The lift fades up and down the rows over the same or a farther surface and returns to nothing along them, so no row
// is sheared against the next. Toward the side the near things move to, the picture's edge is held on the screen plane:
// what lies behind it there would move in and leave nothing to show. positive: this eye's near side moves toward higher columns (the left eye of an upright
// picture), uncovering what is on its lower side. half_columns as photo_limit_gradient. plane: the near value that
// stays on the screen; beside the picture's edge the lift stays under what would pull the edge into view.
// trim_*: what the view cuts off the picture at its lower and higher columns, in picture widths. even: the map evened over
// the neighbours at the end, where no steady-edge pass follows: a cut contour shows every step of it.
// Measured against a recording of another player: docs/design/PICO_2D3D_WARP_STABILITY_20270101_CN.md.
// The offline twin, with the reasons for the numbers, is research/photo_edge_halo/fill_mesh.py.
// For the loops below: what these pointers reach never overlaps, and the lanes are worth it (clang's estimate says no).
#define QUEST_ALONE __restrict
#if defined(__clang__)
#define QUEST_LANES _Pragma("clang loop vectorize(enable) interleave(enable)")
#else
#define QUEST_LANES
#endif
// std::max and std::min by value: the PC's compiler makes no lanes of the ones that take references.
inline float larger(float a, float b) { return a < b ? b : a; }
inline float smaller(float a, float b) { return b < a ? b : a; }
inline void photo_eye_map(float* near, int width, int height, int x, int y, int cw, int ch,
                          float half_columns, bool positive, float plane,
                          float trim_start = 0.f, float trim_end = 0.f, bool even = false,
                          std::vector<float>* scratch = nullptr) { // scratch: kept by the caller between maps
    if (!near || width < 1 || height < 1 || x < 0 || y < 0 || cw < 1 || ch < 1 ||
        x > width - cw || y > height - ch || !std::isfinite(half_columns) || !std::isfinite(plane))
        throw std::invalid_argument("Invalid eye map");
    if (half_columns <= 0.f) return;
    const size_t across = static_cast<size_t>(cw), tall = static_cast<size_t>(ch), cells = across * tall;
    const float let_go = .08f / half_columns, steepest = 1.5f * let_go, down = .4f / half_columns,
                squeeze = .5f / half_columns, closing = .9f / half_columns, same = .04f;
    const float cut_low = (positive ? trim_start : trim_end) * cw, cut_high = (positive ? trim_end : trim_start) * cw;
    constexpr int kLarger = 3; // texels: the network's outline is a slope, and a cut inside it takes the contour off the near thing
    // What runs along a row is worked column by column over all rows at once (the maps lie on their side for it), what
    // runs down the rows row by row: every inner loop is free of branches and of its own results, so it vectorizes.
    const auto turned = [](const float* from, float* to, size_t w, size_t h) {
        for (size_t r0 = 0; r0 < h; r0 += 16) {
            const size_t r1 = std::min(r0 + 16, h); size_t c = 0;
#if defined(__ARM_NEON)
            if (r1 - r0 == 16) for (; c + 4 <= w; c += 4) for (size_t r = r0; r < r1; r += 4) {
                const float* f = from + r * w + c; float* t = to + c * h + r;
                const float32x4x2_t a = vtrnq_f32(vld1q_f32(f), vld1q_f32(f + w)), b = vtrnq_f32(vld1q_f32(f + 2 * w), vld1q_f32(f + 3 * w));
                vst1q_f32(t, vcombine_f32(vget_low_f32(a.val[0]), vget_low_f32(b.val[0])));
                vst1q_f32(t + h, vcombine_f32(vget_low_f32(a.val[1]), vget_low_f32(b.val[1])));
                vst1q_f32(t + 2 * h, vcombine_f32(vget_high_f32(a.val[0]), vget_high_f32(b.val[0])));
                vst1q_f32(t + 3 * h, vcombine_f32(vget_high_f32(a.val[1]), vget_high_f32(b.val[1])));
            }
#endif
            for (; c < w; ++c) for (size_t r = r0; r < r1; ++r) to[c * h + r] = from[r * w + c];
        }
    };
    const size_t longest = std::max(across, tall);
    std::vector<float> own_scratch; std::vector<float>& room = scratch ? *scratch : own_scratch;
    if (room.size() < 5 * cells + 2 * longest) room.resize(5 * cells + 2 * longest);
    float *n = room.data(), *side = n + cells, *lift = side + cells, *rows = lift + cells, *least = rows + cells, *gap = least + cells, *level = gap + longest;
    std::fill_n(gap, longest, 0.f);
    for (int row = 0; row < ch; ++row) {
        const float* r = near + static_cast<size_t>(y + row) * width + x;
        if (positive) std::copy(r, r + cw, &n[row * across]); else std::reverse_copy(r, r + cw, &n[row * across]);
    }
    for (int pass = 0; pass < kLarger; ++pass) {
        for (int row = 0; row < ch; ++row) {
            const float *QUEST_ALONE r = &n[row * across], *QUEST_ALONE above = &n[std::max(row - 1, 0) * across], *QUEST_ALONE below = &n[std::min(row + 1, ch - 1) * across];
            float* QUEST_ALONE out = &rows[row * across];
            const auto widest = [&](int col, int before, int after) { out[col] = larger(larger(r[col], larger(above[col], below[col])), larger(r[before], r[after])); };
            widest(0, 0, cw > 1 ? 1 : 0); if (cw > 1) widest(cw - 1, cw - 2, cw - 1);
            QUEST_LANES for (int col = 1; col < cw - 1; ++col) out[col] = larger(larger(r[col], larger(above[col], below[col])), larger(r[col - 1], r[col + 1]));
        }
        std::swap(n, rows);
    }
    if (plane > 0.f) for (int col = cw - 1; col >= 0; --col) {
        const float t = smaller(1.f, 1.f - (cw - .5f - col - cut_high) * .08f / half_columns / plane), held = plane * t * t * (3.f - 2.f * t);
        if (t <= 0.f) break;
        for (int row = 0; row < ch; ++row) n[row * across + col] = larger(n[row * across + col], held);
    }
    turned(n, side, across, tall);
    std::copy_n(side + cells - tall, tall, level);
    std::fill_n(least + cells - tall, tall, 0.f);
    for (int col = cw - 2; col >= 0; --col) {
        const float* QUEST_ALONE r = &side[col * tall]; float *QUEST_ALONE l = &least[col * tall], *QUEST_ALONE top = level, *QUEST_ALONE g = gap;
        QUEST_LANES for (int i = 0; i < ch; ++i) {
            const float high = larger(r[i], top[i] - let_go), raised = high - r[i];
            const float most = larger(g[i], raised), whole = raised > 0.f ? most : 0.f, t = raised / larger(whole, 1e-6f);
            top[i] = high; g[i] = whole; l[i] = whole * t * t * (3.f - 2.f * t);
        }
    }
    turned(least, rows, tall, across);
    std::copy_n(rows, cells, lift);
    // Down the rows and up again: `level` is what is left of the lift, `gap` the lift it is fading from; level at both ends too.
    for (const int step : {1, -1}) {
        const int first = step > 0 ? 0 : ch - 1;
        std::copy_n(&lift[first * across], across, level); std::copy_n(&lift[first * across], across, gap);
        for (int row = first + step; row >= 0 && row < ch; row += step) {
            const float *QUEST_ALONE r = &n[row * across], *QUEST_ALONE o = &n[(row - step) * across], *QUEST_ALONE own = &lift[row * across];
            float *QUEST_ALONE out = &rows[row * across], *QUEST_ALONE left = level, *QUEST_ALONE from = gap;
            QUEST_LANES for (int col = 0; col < cw; ++col) {
                const float less = left[col] - down, mine = own[col], before = from[col], carried = r[col] <= o[col] + same ? less : 0.f;
                const float now = larger(carried, mine), whole = carried > mine ? before : mine, t = now / larger(whole, 1e-6f);
                left[col] = now; from[col] = whole;
                out[col] = larger(out[col], whole * t * t * (3.f - 2.f * t));
            }
        }
    }
    turned(rows, lift, across, tall);
    for (int col = 1; col < cw; ++col) {
        const float *QUEST_ALONE r = &side[col * tall], *QUEST_ALONE o = r - tall; float *QUEST_ALONE l = &lift[col * tall], *QUEST_ALONE a = l - tall;
        QUEST_LANES for (int i = 0; i < ch; ++i) { const float less = a[i] - squeeze, carried = std::fabs(r[i] - o[i]) <= same ? less : 0.f; l[i] = larger(l[i], carried); }
    }
    for (int col = cw - 2; col >= 0; --col) {
        const float *QUEST_ALONE r = &side[col * tall], *QUEST_ALONE o = r + tall; float *QUEST_ALONE l = &lift[col * tall], *QUEST_ALONE a = l + tall;
        QUEST_LANES for (int i = 0; i < ch; ++i) { const float less = a[i] - steepest, carried = r[i] <= o[i] + same ? less : 0.f; l[i] = larger(l[i], carried); }
    }
    for (int col = cw - 1; col >= 0; --col) {
        const float *QUEST_ALONE r = &side[col * tall], *QUEST_ALONE l = &lift[col * tall], *QUEST_ALONE keep = &least[col * tall];
        const float *QUEST_ALONE before = &lift[std::max(col - 1, 0) * tall], *QUEST_ALONE after = &lift[std::min(col + 1, cw - 1) * tall];
        const float edge = plane + .5f * larger(col + .5f - cut_low, 0.f) / half_columns;
        float *QUEST_ALONE out = &rows[col * tall]; const float* QUEST_ALONE next = &rows[std::min(col + 1, cw - 1) * tall];
        // evened over the neighbours, never under what closes the gap
        const auto placed = [edge](float depth, float closes, float own, float around) {
            return smaller(smaller(depth + larger(closes, (around + 4.f * own) * .125f), 1.f), larger(depth, edge));
        };
        const int last = ch - 1, second = std::min(1, last), other = std::max(last - 1, 0);
        out[0] = placed(r[0], keep[0], l[0], l[0] + l[second] + before[0] + after[0]);
        out[last] = placed(r[last], keep[last], l[last], l[other] + l[last] + before[last] + after[last]);
        QUEST_LANES for (int i = 1; i < last; ++i) out[i] = placed(r[i], keep[i], l[i], l[i - 1] + l[i + 1] + before[i] + after[i]);
        if (col < cw - 1) QUEST_LANES for (int i = 0; i < ch; ++i) out[i] = larger(out[i], next[i] - closing);
    }
    turned(rows, n, tall, across);
    if (even) {
        for (int row = 0; row < ch; ++row) for (int col = 0; col < cw; ++col) {
            const float* r = &n[row * across];
            rows[row * across + col] = (r[std::max(col - 1, 0)] + 2.f * r[col] + r[std::min(col + 1, cw - 1)]) * .25f;
        }
        for (int row = 0; row < ch; ++row) {
            const float *r = &rows[row * across], *above = &rows[std::max(row - 1, 0) * across], *below = &rows[std::min(row + 1, ch - 1) * across];
            for (int col = 0; col < cw; ++col) n[row * across + col] = (above[col] + 2.f * r[col] + below[col]) * .25f;
        }
    }
    for (int row = 0; row < ch; ++row) {
        float* r = &n[row * across];
        if (!positive) std::reverse(r, r + cw);
        std::copy(r, r + cw, near + static_cast<size_t>(y + row) * width + x);
    }
    for (int row = 0; row < height; ++row) for (int col = 0; col < width; ++col)
        if (row < y || row >= y + ch || col < x || col >= x + cw)
            near[static_cast<size_t>(row) * width + col] =
                near[static_cast<size_t>(std::clamp(row, y, y + ch - 1)) * width + std::clamp(col, x, x + cw - 1)];
}
#undef QUEST_ALONE
#undef QUEST_LANES
}
