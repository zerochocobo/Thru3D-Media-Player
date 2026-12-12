#pragma once

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <vector>

namespace quest {

/** Brings a near map to a later picture of the same shot: the frames between two maps of video 2D->3D.
 * The map belongs to one picture (the reference). For a later picture, each 16 px block of it is found
 * in the reference (coarse to fine over quarter, half and full size gray, sum of absolute differences;
 * the still position wins ties), and every pixel then takes the map's value from where its picture was:
 * the vector of one of the four blocks around it, whichever shows the reference's picture best there.
 * What the later picture uncovers (the wall behind someone who stepped aside) has no value in the old
 * map and keeps a wrong one until the next map.
 * Sizes are the depth model's input (384 x 224, 320 x 192). Pure C++ (no Android): host-testable.
 * Not thread-safe. */
class DepthMotion {
public:
    DepthMotion(int width, int height) : bw_((width + kBlock - 1) / kBlock), bh_((height + kBlock - 1) / kBlock) {
        level_[0].size(width, height); level_[1].size(width / 2, height / 2); level_[2].size(width / 4, height / 4);
        const size_t blocks = size_t(bw_) * bh_;
        for (auto* v : {&cx_, &cy_, &mx_, &my_, &fx_, &fy_, &tx_, &ty_}) v->assign(blocks, 0);
        px_.assign(size_t(width) * height, 0.f); py_.assign(px_.size(), 0.f); box_.assign(px_.size(), 0.f);
    }

    /** Gray (0-255) of a model input, float CHW in [0, 1]. */
    static void gray(const float* rgb, int plane, uint8_t* out) {
        for (int i = 0; i < plane; ++i) {
            const float v = (0.299f * rgb[i] + 0.587f * rgb[plane + i] + 0.114f * rgb[2 * plane + i]) * 255.f + 0.5f;
            out[i] = uint8_t(std::clamp(v, 0.f, 255.f));
        }
    }

    /** The picture the maps moved from now on belong to. */
    void reference(const uint8_t* gray) {
        pyramid(gray, 1);
        std::fill(fx_.begin(), fx_.end(), 0); std::fill(fy_.begin(), fy_.end(), 0);
    }

    /** near_out: near_ref (the reference's map) as the picture gray shows it. Returns the mean gray
     * difference left between the two pictures after the move (0-255); large across a cut. */
    float move(const uint8_t* gray, const float* near_ref, float* near_out) {
        pyramid(gray, 0);
        estimate();
        return assign(near_ref, near_out);
    }

    /** Every pixel's vector of the last move (model pixels, smoothed): the pixel was at + (x, y) in the reference. */
    const std::vector<float>& pixel_x() const { return px_; }
    const std::vector<float>& pixel_y() const { return py_; }
    /** Block vectors of the last move (model pixels): this picture's block is at + (x, y) in the reference. */
    int blocks_wide() const { return bw_; }
    int blocks_high() const { return bh_; }
    const std::vector<int16_t>& field_x() const { return fx_; }
    const std::vector<int16_t>& field_y() const { return fy_; }
    /** Blocks of the last move that left the still position. */
    int moved() const { return moved_; }

    // Tuning (research/video_depth_replay/warp_eval.py).
    int range = 6;       // coarse search, quarter-size pixels each way (24 model pixels)
    int still = 1;       // gray levels per pixel by which another position must beat the still one
    int own = 2;         // gray levels per pixel by which a neighbour's vector must beat the pixel's own block
    bool median = true;  // 3 x 3 median of the block vectors
    bool choose = true;  // per pixel choice among the four blocks around it (else its own block's vector)
    bool smooth = true;  // 5 x 5 mean of the pixels' vectors

private:
    static constexpr int kBlock = 16, kPad = 2;
    struct Level {
        int w = 0, h = 0;
        std::vector<uint8_t> cur, ref;
        void size(int width, int height) { w = width; h = height; cur.assign(size_t(w) * h, 0); ref.assign(size_t(w) * h, 0); }
    };
    Level level_[3];
    int bw_, bh_, moved_ = 0;
    std::vector<int16_t> cx_, cy_, mx_, my_, fx_, fy_, tx_, ty_;
    std::vector<float> px_, py_, box_; // each pixel's vector, model pixels

    void pyramid(const uint8_t* gray, int which) {
        auto& top = which ? level_[0].ref : level_[0].cur;
        std::copy(gray, gray + top.size(), top.begin());
        for (int l = 1; l < 3; ++l) {
            const auto& a = which ? level_[l - 1].ref : level_[l - 1].cur;
            auto& b = which ? level_[l].ref : level_[l].cur;
            const int aw = level_[l - 1].w, w = level_[l].w, h = level_[l].h;
            for (int y = 0; y < h; ++y) {
                const uint8_t* r0 = a.data() + size_t(2 * y) * aw; const uint8_t* r1 = r0 + aw;
                uint8_t* o = b.data() + size_t(y) * w;
                for (int x = 0; x < w; ++x) o[x] = uint8_t((r0[2 * x] + r0[2 * x + 1] + r1[2 * x] + r1[2 * x + 1] + 2) >> 2);
            }
        }
    }

    /** Stops once the sum reaches limit: the position has lost already. */
    static uint32_t sad(const uint8_t* a, const uint8_t* b, int stride, int size, uint32_t limit) {
        uint32_t sum = 0;
        for (int y = 0; y < size && sum < limit; ++y, a += stride, b += stride)
            for (int x = 0; x < size; ++x) sum += uint32_t(std::abs(int(a[x]) - int(b[x])));
        return sum;
    }

    /** Tries one position of a window; keeps it when it is better. */
    void probe(const Level& l, int x0, int y0, int size, int vx, int vy, uint32_t& best, int& bx, int& by) const {
        vx = std::clamp(vx, -x0, l.w - size - x0); vy = std::clamp(vy, -y0, l.h - size - y0);
        if (vx == bx && vy == by && best != UINT32_MAX) return;
        const uint32_t bonus = vx == 0 && vy == 0 ? uint32_t(size * size * still) : 0u;
        uint32_t cost = sad(l.cur.data() + size_t(y0) * l.w + x0, l.ref.data() + size_t(y0 + vy) * l.w + x0 + vx, l.w, size,
                            best > UINT32_MAX - bonus ? UINT32_MAX : best + bonus);
        cost = cost > bonus ? cost - bonus : 0;
        if (cost < best) { best = cost; bx = vx; by = vy; }
    }

    void estimate() {
        const Level& l2 = level_[2]; const Level& l1 = level_[1]; const Level& l0 = level_[0];
        // Coarse: every position within the range. The window is twice the block, so an even area finds its surround.
        for (int j = 0; j < bh_; ++j) for (int i = 0; i < bw_; ++i) {
            const int size = std::min({8, l2.w, l2.h});
            const int x0 = std::clamp(i * 4 - 2, 0, l2.w - size), y0 = std::clamp(j * 4 - 2, 0, l2.h - size);
            uint32_t best = UINT32_MAX; int bx = 0, by = 0;
            probe(l2, x0, y0, size, 0, 0, best, bx, by);
            for (int vy = -range; vy <= range; ++vy) for (int vx = -range; vx <= range; ++vx) probe(l2, x0, y0, size, vx, vy, best, bx, by);
            cx_[size_t(j) * bw_ + i] = int16_t(bx); cy_[size_t(j) * bw_ + i] = int16_t(by);
        }
        // Half size: the coarse answers of this block and its neighbours, the last move's vector, then one step around.
        for (int j = 0; j < bh_; ++j) for (int i = 0; i < bw_; ++i) {
            const int size = std::min({16, l1.w, l1.h});
            const int x0 = std::clamp(i * 8 - 4, 0, l1.w - size), y0 = std::clamp(j * 8 - 4, 0, l1.h - size);
            uint32_t best = UINT32_MAX; int bx = 0, by = 0;
            probe(l1, x0, y0, size, 0, 0, best, bx, by);
            const size_t at = size_t(j) * bw_ + i;
            probe(l1, x0, y0, size, fx_[at] / 2, fy_[at] / 2, best, bx, by);
            for (int dj = -1; dj <= 1; ++dj) for (int di = -1; di <= 1; ++di) {
                const int ni = std::clamp(i + di, 0, bw_ - 1), nj = std::clamp(j + dj, 0, bh_ - 1);
                probe(l1, x0, y0, size, cx_[size_t(nj) * bw_ + ni] * 2, cy_[size_t(nj) * bw_ + ni] * 2, best, bx, by);
            }
            const int sx = bx, sy = by;
            for (int dy = -1; dy <= 1; ++dy) for (int dx = -1; dx <= 1; ++dx) probe(l1, x0, y0, size, sx + dx, sy + dy, best, bx, by);
            mx_[at] = int16_t(bx); my_[at] = int16_t(by);
        }
        // Full size: one step around.
        for (int j = 0; j < bh_; ++j) for (int i = 0; i < bw_; ++i) {
            const int size = std::min({kBlock, l0.w, l0.h});
            const int x0 = std::clamp(i * kBlock, 0, l0.w - size), y0 = std::clamp(j * kBlock, 0, l0.h - size);
            const size_t at = size_t(j) * bw_ + i;
            uint32_t best = UINT32_MAX; int bx = 0, by = 0;
            probe(l0, x0, y0, size, 0, 0, best, bx, by);
            const int sx = mx_[at] * 2, sy = my_[at] * 2;
            for (int dy = -1; dy <= 1; ++dy) for (int dx = -1; dx <= 1; ++dx) probe(l0, x0, y0, size, sx + dx, sy + dy, best, bx, by);
            tx_[at] = int16_t(bx); ty_[at] = int16_t(by);
        }
        moved_ = 0;
        for (int j = 0; j < bh_; ++j) for (int i = 0; i < bw_; ++i) {
            const size_t at = size_t(j) * bw_ + i;
            if (median) {
                int16_t xs[9], ys[9]; int n = 0;
                for (int dj = -1; dj <= 1; ++dj) for (int di = -1; di <= 1; ++di) {
                    const size_t from = size_t(std::clamp(j + dj, 0, bh_ - 1)) * bw_ + std::clamp(i + di, 0, bw_ - 1);
                    xs[n] = tx_[from]; ys[n++] = ty_[from];
                }
                std::nth_element(xs, xs + 4, xs + 9); std::nth_element(ys, ys + 4, ys + 9);
                fx_[at] = xs[4]; fy_[at] = ys[4];
            } else { fx_[at] = tx_[at]; fy_[at] = ty_[at]; }
            if (fx_[at] || fy_[at]) moved_++;
        }
    }

    /** 5 x 5 mean in place, edges repeated. */
    void box(std::vector<float>& plane) {
        const int w = level_[0].w, h = level_[0].h;
        for (int y = 0; y < h; ++y) {
            const float* r = plane.data() + size_t(y) * w; float* o = box_.data() + size_t(y) * w;
            for (int x = 0; x < w; ++x) {
                float sum = 0;
                for (int d = -2; d <= 2; ++d) sum += r[std::clamp(x + d, 0, w - 1)];
                o[x] = sum;
            }
        }
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            float sum = 0;
            for (int d = -2; d <= 2; ++d) sum += box_[size_t(std::clamp(y + d, 0, h - 1)) * w + x];
            plane[size_t(y) * w + x] = sum * (1.f / 25.f);
        }
    }

    float assign(const float* near_ref, float* near_out) {
        const Level& l = level_[0];
        const int w = l.w, h = l.h;
        uint64_t left = 0;
        int errors[4][(kBlock + 2 * kPad) * (kBlock + 2 * kPad)], rows[(kBlock + 2 * kPad) * kBlock], sums[4][kBlock * kBlock];

        // Cells between four block centres: every pixel of one has the same four vectors to choose from.
        for (int cj = -1; cj < bh_; ++cj) for (int ci = -1; ci < bw_; ++ci) {
            const int rx0 = std::max(ci * kBlock + kBlock / 2, 0), rx1 = std::min(ci * kBlock + kBlock / 2 + kBlock, w);
            const int ry0 = std::max(cj * kBlock + kBlock / 2, 0), ry1 = std::min(cj * kBlock + kBlock / 2 + kBlock, h);
            if (rx0 >= rx1 || ry0 >= ry1) continue;
            const int rw = rx1 - rx0, rh = ry1 - ry0;
            int vx[4], vy[4], count = 0, slot[4];
            for (int k = 0; k < 4; ++k) {
                const size_t at = size_t(std::clamp(cj + (k >> 1), 0, bh_ - 1)) * bw_ + std::clamp(ci + (k & 1), 0, bw_ - 1);
                int found = -1;
                for (int c = 0; c < count; ++c) if (vx[c] == fx_[at] && vy[c] == fy_[at]) found = c;
                if (found < 0 || !choose) { found = count; vx[count] = fx_[at]; vy[count++] = fy_[at]; }
                slot[k] = found;
            }
            if (count == 1) {
                for (int y = ry0; y < ry1; ++y) {
                    const int sy = std::clamp(y + vy[0], 0, h - 1);
                    for (int x = rx0; x < rx1; ++x) {
                        const int sx = std::clamp(x + vx[0], 0, w - 1);
                        px_[size_t(y) * w + x] = float(vx[0]); py_[size_t(y) * w + x] = float(vy[0]);
                        left += uint64_t(std::abs(int(l.cur[size_t(y) * w + x]) - int(l.ref[size_t(sy) * w + sx])));
                    }
                }
                continue;
            }
            // 5 x 5 sums of each vector's gray difference over the cell.
            const int pw = rw + 2 * kPad, ph = rh + 2 * kPad, span = 2 * kPad + 1;
            if (choose) for (int c = 0; c < count; ++c) {
                for (int y = 0; y < ph; ++y) {
                    const int py = std::clamp(ry0 + y - kPad, 0, h - 1), sy = std::clamp(py + vy[c], 0, h - 1);
                    for (int x = 0; x < pw; ++x) {
                        const int px = std::clamp(rx0 + x - kPad, 0, w - 1), sx = std::clamp(px + vx[c], 0, w - 1);
                        errors[c][y * pw + x] = std::abs(int(l.cur[size_t(py) * w + px]) - int(l.ref[size_t(sy) * w + sx]));
                    }
                }
                for (int y = 0; y < ph; ++y) for (int x = 0; x < rw; ++x) {
                    int sum = 0;
                    for (int dx = 0; dx < span; ++dx) sum += errors[c][y * pw + x + dx];
                    rows[y * rw + x] = sum;
                }
                for (int y = 0; y < rh; ++y) for (int x = 0; x < rw; ++x) {
                    int sum = 0;
                    for (int dy = 0; dy < span; ++dy) sum += rows[(y + dy) * rw + x];
                    sums[c][y * rw + x] = sum;
                }
            }
            for (int y = ry0; y < ry1; ++y) for (int x = rx0; x < rx1; ++x) {
                // The pixel's own block is the nearest centre.
                const int mine = slot[(cj + 1 < bh_ && y >= (cj + 1) * kBlock ? 2 : 0) + (ci + 1 < bw_ && x >= (ci + 1) * kBlock ? 1 : 0)];
                int pick = mine;
                if (choose) {
                    const int at = (y - ry0) * rw + (x - rx0);
                    int best = sums[mine][at] - span * span * own;
                    for (int c = 0; c < count; ++c) if (c != mine && sums[c][at] < best) { best = sums[c][at]; pick = c; }
                }
                const int sx = std::clamp(x + vx[pick], 0, w - 1), sy = std::clamp(y + vy[pick], 0, h - 1);
                px_[size_t(y) * w + x] = float(vx[pick]); py_[size_t(y) * w + x] = float(vy[pick]);
                left += uint64_t(std::abs(int(l.cur[size_t(y) * w + x]) - int(l.ref[size_t(sy) * w + sx])));
            }
        }
        // Pixels choosing one by one leave the map ragged where vectors meet: the vectors are averaged over
        // 5 x 5 first and the map read between its pixels.
        if (smooth) { box(px_); box(py_); }
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            const float fx = std::clamp(float(x) + px_[size_t(y) * w + x], 0.f, float(w - 1));
            const float fy = std::clamp(float(y) + py_[size_t(y) * w + x], 0.f, float(h - 1));
            const int x0 = std::min(int(fx), w - 2), y0 = std::min(int(fy), h - 2);
            const float ax = fx - float(x0), ay = fy - float(y0);
            const float* r = near_ref + size_t(y0) * w + x0;
            near_out[size_t(y) * w + x] = (r[0] * (1 - ax) + r[1] * ax) * (1 - ay) + (r[w] * (1 - ax) + r[w + 1] * ax) * ay;
        }
        return float(left) / float(size_t(w) * h);
    }
};

/** Fits a near map to a picture's outlines: the other way to carry a map to a later frame of video 2D->3D.
 * Around every pixel (a 9 x 9 window) the map is written as a line of the brightness of the picture it was
 * made from, and read back with the brightness of the picture shown (a guided filter): where a bright
 * thing moved against a dark ground, the step in the map goes with it. Nothing is searched, so it costs a
 * fraction of [DepthMotion]; it cannot follow a thing whose brightness matches its ground, and softens
 * detail the size of the window. made == shown fits a map to its own picture (after a move).
 * research/video_depth_replay/warp_eval.py --guide 4. Not thread-safe. */
class DepthRefit {
public:
    DepthRefit(int width, int height) : w_(width), h_(height) {
        for (auto* v : {&a_, &b_, &c_, &d_, &t_}) v->assign(size_t(width) * height, 0.f);
        acc_.assign(size_t(width), 0.f);
    }
    int radius = 4;
    float eps = 1e-3f;

    void apply(const float* depth, const uint8_t* made, const uint8_t* shown, float* out) {
        const size_t n = size_t(w_) * h_;
        for (size_t i = 0; i < n; ++i) {
            const float g = float(made[i]) * (1.f / 255.f);
            a_[i] = g; b_[i] = g * depth[i]; c_[i] = g * g;
        }
        box(a_.data(), a_.data()); box(depth, d_.data()); box(b_.data(), b_.data()); box(c_.data(), c_.data());
        for (size_t i = 0; i < n; ++i) {
            const float slope = (b_[i] - a_[i] * d_[i]) / (c_[i] - a_[i] * a_[i] + eps);
            c_[i] = d_[i] - slope * a_[i]; b_[i] = slope;
        }
        box(b_.data(), b_.data()); box(c_.data(), c_.data());
        for (size_t i = 0; i < n; ++i) out[i] = std::clamp(b_[i] * float(shown[i]) * (1.f / 255.f) + c_[i], 0.f, 1.f);
    }

private:
    int w_, h_;
    std::vector<float> a_, b_, c_, d_, t_, acc_;

    /** Mean over the window, edges repeated. dst may be src. */
    void box(const float* src, float* dst) {
        const int r = radius, w = w_, h = h_;
        const float norm = 1.f / float((2 * r + 1) * (2 * r + 1));
        for (int y = 0; y < h; ++y) {
            const float* s = src + size_t(y) * w; float* o = t_.data() + size_t(y) * w;
            float sum = 0;
            for (int d = -r; d <= r; ++d) sum += s[std::clamp(d, 0, w - 1)];
            for (int x = 0; x < w; ++x) {
                o[x] = sum;
                sum += s[std::min(x + r + 1, w - 1)] - s[std::max(x - r, 0)];
            }
        }
        std::fill(acc_.begin(), acc_.end(), 0.f);
        for (int d = -r; d <= r; ++d) {
            const float* s = t_.data() + size_t(std::clamp(d, 0, h - 1)) * w;
            for (int x = 0; x < w; ++x) acc_[x] += s[x];
        }
        for (int y = 0; y < h; ++y) {
            float* o = dst + size_t(y) * w;
            for (int x = 0; x < w; ++x) o[x] = acc_[x] * norm;
            const float* in = t_.data() + size_t(std::min(y + r + 1, h - 1)) * w; const float* gone = t_.data() + size_t(std::max(y - r, 0)) * w;
            for (int x = 0; x < w; ++x) acc_[x] += in[x] - gone[x];
        }
    }
};

} // namespace quest
