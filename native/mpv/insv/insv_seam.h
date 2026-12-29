#pragma once
// Where the two lenses meet. They sit about 3 cm apart, one behind the other, so cutting both at 90 degrees leaves
// out a slab that thick: next to nothing of a far wall, a finger's width of a face. What one lens sees at the cut the
// other sees at the same place round the ring, only further across it - by an angle that grows as things come closer.
// One such angle for each direction round the ring is all it takes to make them meet. Plain C++: runs in the host test.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <vector>

namespace quest::insv {
// What the shader gets for each direction round the ring, a row of each: the angle the lenses are apart (degrees)
// and, per colour, the logarithm of how much brighter the first lens is; then what it still has on top (0 to 1) and
// over how many degrees to either side the one picture passes into the other.
struct SeamTable {
    static constexpr int kColumns = 720;
    std::array<float, kColumns * 8> values{};
};

class SeamFinder {
public:
    static constexpr int kColumns = SeamTable::kColumns;
    static constexpr double kStep = 0.15;             // degrees from row to row
    static constexpr int kRows = 135;                 // of each lens, 90 degrees from its axis of view in the middle one
    static constexpr int kStrip = kColumns * kRows * 2 * 4;
    static constexpr float kWidest = 5;               // degrees the pictures pass over to either side; 1 where they agree
    // Where the camera's body and the stick are, degrees round the ring from the first picture's right by way of its
    // bottom. They are in the way of both lenses there. The cut at 90 degrees is what hides the stick: it stays in
    // that direction, and what may be pulled across grows with the distance from it, as the body's outline does.
    explicit SeamFinder(double stick) {
        for (int c = 0; c < kColumns; ++c)
            limit[c] = static_cast<float>(std::clamp((std::abs(std::remainder((c + 0.5) * 360 / kColumns - stick, 360)) - 8) * 0.4, 0.0, 99.0));
    }
    // `rgba`: both strips, the first lens's above; rows go from the first lens's side to the second's, columns round
    // the ring. `seconds`: film time since the last strips; `fresh`: they have nothing to do with the last ones.
    const SeamTable& feed(const uint8_t* rgba, double seconds, bool fresh) {
        fresh = fresh || cost.empty();
        score(rgba);
        const float keep = fresh ? 0 : static_cast<float>(std::exp(-seconds / scores_settle));
        if (cost.empty()) cost = now;
        else for (size_t i = 0; i < cost.size(); ++i) cost[i] = cost[i] * keep + now[i] * (1 - keep);
        chain();
        settled = weight;
        smooth();
        // Quick where the match is sure, slow where it is a guess: a guess that jumps about is what one would see.
        blur(settled.data(), 1, 6);
        for (int c = 0; c < kColumns; ++c) {
            const float hold = fresh ? 0 : static_cast<float>(std::exp(-seconds / (angles_settle + 0.25 * (1 - settled[c]))));
            apart[c] = apart[c] * hold + found[c] * (1 - hold);
        }
        const float slow = fresh ? 0 : static_cast<float>(std::exp(-seconds / 0.6));
        tint(rgba, slow);
        for (int c = 0; c < kColumns; ++c) {
            table.values[c * 4] = apart[c];
            table.values[(kColumns + c) * 4 + 3] = wide[c];
            for (int k = 0; k < 3; ++k) { table.values[c * 4 + 1 + k] = colour[c * 3 + k]; table.values[(kColumns + c) * 4 + k] = haze[c * 3 + k]; }
        }
        return table;
    }
    double scores_settle = 0.15, angles_settle = 0.06;  // seconds
    const std::array<float, kColumns>& raw() const { return best; }
    const std::array<float, kColumns>& trust() const { return weight; }

private:
    static constexpr int kFirst = -8, kShifts = 89;   // rows apart: -1.2 to 12 degrees
    static constexpr int kHalf = 16, kWindow = 2 * kHalf + 1; // rows compared: 2.4 degrees to either side
    static constexpr int kBeside = 3, kBox = 2 * kBeside + 1; // and neighbours
    static constexpr int kMiddle = kRows / 2;
    std::vector<float> now, cost, path, total;        // kShifts x kColumns; path and total the other way round
    std::array<float, kColumns> limit{}, best{}, weight{}, settled{}, found{}, apart{}, wide{};
    std::array<float, kColumns * 3> colour{}, haze{};
    SeamTable table;

    static int wrap(int c) { return c < 0 ? c + kColumns : c >= kColumns ? c - kColumns : c; }
    template<typename T> static void ring_sum(const T* in, float* out) {
        T sum = 0;
        for (int c = -kBeside; c <= kBeside; ++c) sum += in[wrap(c)];
        for (int c = 0; c < kColumns; ++c) { out[c] = static_cast<float>(sum); sum += in[wrap(c + kBeside + 1)] - in[wrap(c - kBeside)]; }
    }
    // How alike the two strips are, moved apart by each number of rows: correlation, so that brightness does not
    // matter, with a floor under the variances so that noise on a plain wall does not count as likeness. And how
    // little is left of one after taking the other away: a curtain is only faintly like itself, while its two hems,
    // each a dark edge beside a bright one, are very alike without being the same place.
    void score(const uint8_t* rgba) {
        now.assign(static_cast<size_t>(kShifts) * kColumns, 0);
        std::vector<int16_t> grey(static_cast<size_t>(kRows) * 2 * kColumns);
        for (size_t i = 0; i < grey.size(); ++i) grey[i] = static_cast<int16_t>((77 * rgba[i * 4] + 151 * rgba[i * 4 + 1] + 28 * rgba[i * 4 + 2]) >> 8);
        // Sums over a window of rows, for each place of the window: value and square.
        std::vector<int32_t> sums(static_cast<size_t>(kRows) * 2 * kColumns), squares(sums.size());
        for (int lens = 0; lens < 2; ++lens) {
            const int16_t* g = grey.data() + static_cast<size_t>(lens) * kRows * kColumns;
            int32_t *s = sums.data() + static_cast<size_t>(lens) * kRows * kColumns, *q = squares.data() + static_cast<size_t>(lens) * kRows * kColumns;
            for (int r = 0; r < kWindow; ++r) for (int c = 0; c < kColumns; ++c) {
                const int32_t v = g[r * kColumns + c];
                s[kHalf * kColumns + c] += v; q[kHalf * kColumns + c] += v * v;
            }
            for (int r = kHalf + 1; r < kRows - kHalf; ++r) for (int c = 0; c < kColumns; ++c) {
                const int32_t in = g[(r + kHalf) * kColumns + c], out = g[(r - kHalf - 1) * kColumns + c];
                s[r * kColumns + c] = s[(r - 1) * kColumns + c] + in - out;
                q[r * kColumns + c] = q[(r - 1) * kColumns + c] + in * in - out * out;
            }
        }
        std::array<int32_t, kColumns> both{};
        std::array<float, kColumns> sa, sb, qa, qb, ab;
        constexpr float count = kWindow * kBox, floor = 30, same = 0.8f, rest = 8; // `rest`: levels of grey
        for (int n = 0; n < kShifts; ++n) {
            const int shift = kFirst + n, up = shift >= 0 ? (shift + 1) / 2 : -((-shift) / 2), a = kMiddle + up, b = kMiddle - (shift - up);
            both.fill(0);
            const int16_t *ga = grey.data(), *gb = grey.data() + static_cast<size_t>(kRows) * kColumns;
            for (int r = -kHalf; r <= kHalf; ++r) {
                const int16_t *x = ga + (a + r) * kColumns, *y = gb + (b + r) * kColumns;
                for (int c = 0; c < kColumns; ++c) both[c] += static_cast<int32_t>(x[c]) * y[c];
            }
            const size_t second = static_cast<size_t>(kRows) * kColumns;
            ring_sum(sums.data() + a * kColumns, sa.data()); ring_sum(sums.data() + second + b * kColumns, sb.data());
            ring_sum(squares.data() + a * kColumns, qa.data()); ring_sum(squares.data() + second + b * kColumns, qb.data());
            ring_sum(both.data(), ab.data());
            float* out = now.data() + static_cast<size_t>(n) * kColumns;
            for (int c = 0; c < kColumns; ++c) {
                const float ma = sa[c] / count, mb = sb[c] / count;
                const float va = std::max(qa[c] / count - ma * ma, 0.0f), vb = std::max(qb[c] / count - mb * mb, 0.0f);
                const float common = ab[c] / count - ma * mb, left = std::max(va + vb - 2 * common, 0.0f);
                out[c] = shift * static_cast<float>(kStep) > limit[c] + 0.1f ? 0
                    : (std::max(common / std::sqrt((va + floor) * (vb + floor)), 0.0f) + same * std::exp(-left / (2 * rest * rest))) / (1 + same);
            }
        }
    }
    // The best shift for each direction under what a change from one to the next costs, exact on the ring but for
    // where the two passes start: they go round twice.
    void chain() {
        constexpr float step = 0.04f, jump = 0.5f, lean = 0.01f * static_cast<float>(kStep);
        const size_t size = static_cast<size_t>(kShifts) * kColumns;
        total.assign(size, 0); path.resize(kShifts * 2);
        auto own = [&](int n, int c) { return lean * std::abs(kFirst + n) - cost[static_cast<size_t>(n) * kColumns + c]; };
        for (const int way : {1, -1}) {
            float *last = path.data(), *next = path.data() + kShifts;
            for (int n = 0; n < kShifts; ++n) last[n] = own(n, 0);
            for (int i = 1; i < 2 * kColumns; ++i) {
                const int c = way > 0 ? i % kColumns : (2 * kColumns - i) % kColumns;
                const float low = *std::min_element(last, last + kShifts);
                for (int n = 0; n < kShifts; ++n) {
                    const float beside = std::min(n ? last[n - 1] : 1e9f, n + 1 < kShifts ? last[n + 1] : 1e9f) + step;
                    next[n] = own(n, c) + std::min(std::min(last[n], beside), low + jump) - low;
                }
                std::swap(last, next);
                if (i >= kColumns) for (int n = 0; n < kShifts; ++n) total[static_cast<size_t>(c) * kShifts + n] += last[n];
            }
        }
        std::array<float, kShifts> column;
        for (int c = 0; c < kColumns; ++c) {
            for (int n = 0; n < kShifts; ++n) total[static_cast<size_t>(c) * kShifts + n] -= own(n, c);
            const float* t = total.data() + static_cast<size_t>(c) * kShifts;
            const int n = static_cast<int>(std::min_element(t, t + kShifts) - t);
            float part = 0;
            if (n > 0 && n + 1 < kShifts) part = std::clamp(0.5f * (t[n - 1] - t[n + 1]) / std::max(t[n - 1] - 2 * t[n] + t[n + 1], 1e-6f), -0.5f, 0.5f);
            best[c] = (kFirst + n + part) * static_cast<float>(kStep);
            // A score hardly better than the others in its column says nothing: its neighbours decide.
            for (int k = 0; k < kShifts; ++k) column[k] = cost[static_cast<size_t>(k) * kColumns + c];
            const float peak = column[n];
            std::nth_element(column.begin(), column.begin() + kShifts / 2, column.end());
            weight[c] = std::clamp((peak - column[kShifts / 2]) * 1.6f, 0.0f, 1.0f) * std::clamp(peak * 1.5f - 0.3f, 0.0f, 1.0f);
        }
    }
    // A line through what is trusted, straight where nothing is; then no steeper than half a degree for each degree
    // round the ring, giving way to the nearer side: too much of the background repeats, too little of a person is missed.
    void smooth() {
        constexpr double pull = 12;
        std::array<double, kColumns> diagonal, right, corner, x, z;
        for (int c = 0; c < kColumns; ++c) { diagonal[c] = weight[c] + 1e-4 + 2 * pull; right[c] = (weight[c] + 1e-4) * best[c]; corner[c] = 0; }
        // Round the ring: Sherman-Morrison on top of the plain three-diagonal solution.
        const double gamma = -diagonal[0];
        diagonal[0] -= gamma; diagonal[kColumns - 1] -= pull * pull / gamma;
        corner[0] = gamma; corner[kColumns - 1] = -pull;
        auto solve = [&](const std::array<double, kColumns>& r, std::array<double, kColumns>& out) {
            std::array<double, kColumns> above;
            double b = diagonal[0];
            out[0] = r[0] / b;
            for (int c = 1; c < kColumns; ++c) {
                above[c] = -pull / b;
                b = diagonal[c] + pull * above[c];
                out[c] = (r[c] + pull * out[c - 1]) / b;
            }
            for (int c = kColumns - 2; c >= 0; --c) out[c] -= above[c + 1] * out[c + 1];
        };
        solve(right, x); solve(corner, z);
        const double factor = (x[0] - pull * x[kColumns - 1] / gamma) / (1 + z[0] - pull * z[kColumns - 1] / gamma);
        for (int c = 0; c < kColumns; ++c) found[c] = static_cast<float>(x[c] - factor * z[c]);
        constexpr float slope = 0.5f * 360 / kColumns;
        for (int i = 0; i < 2 * kColumns; ++i) { const int c = i % kColumns; found[c] = std::max(found[c], found[wrap(c - 1)] - slope); }
        for (int i = 2 * kColumns - 1; i >= 0; --i) { const int c = i % kColumns; found[c] = std::max(found[c], found[wrap(c + 1)] - slope); }
        blur(found.data(), 1, 1.2f);
        for (int c = 0; c < kColumns; ++c) found[c] = std::min(found[c], limit[c]);
    }
    static void blur(float* values, int stride, float sigma) {
        const int reach = static_cast<int>(std::ceil(sigma * 3));
        std::vector<float> weights(reach + 1), in(kColumns);
        float sum = 0;
        for (int i = 0; i <= reach; ++i) { weights[i] = std::exp(-0.5f * i * i / (sigma * sigma)); sum += (i ? 2 : 1) * weights[i]; }
        for (int c = 0; c < kColumns; ++c) in[c] = values[c * stride];
        for (int c = 0; c < kColumns; ++c) {
            float out = in[c] * weights[0];
            for (int i = 1; i <= reach; ++i) out += weights[i] * (in[wrap(c - i)] + in[wrap(c + i)]);
            values[c * stride] = out / sum;
        }
    }
    // Each lens has its own exposure and white balance: how they differ on what both see at the cut.
    void tint(const uint8_t* rgba, float hold) {
        constexpr int samples = 11;                   // 1.5 degrees to either side
        std::array<float, kColumns * 3> ratio, light[2];
        std::array<float, kColumns> trusted;
        for (int c = 0; c < kColumns; ++c) {
            float mean[2][3] = {};
            for (int lens = 0; lens < 2; ++lens) {
                const uint8_t* strip = rgba + static_cast<size_t>(lens) * kRows * kColumns * 4;
                for (int i = 0; i < samples; ++i) {
                    const float row = kMiddle + ((i - samples / 2) * 0.3f + (lens ? -0.5f : 0.5f) * apart[c]) / static_cast<float>(kStep);
                    const int r = std::clamp(static_cast<int>(row), 0, kRows - 2);
                    const float part = std::clamp(row - r, 0.0f, 1.0f);
                    for (int k = 0; k < 3; ++k)
                        mean[lens][k] += (strip[(r * kColumns + c) * 4 + k] * (1 - part) + strip[((r + 1) * kColumns + c) * 4 + k] * part) / samples;
                }
            }
            const float high = std::max({mean[0][0], mean[0][1], mean[0][2], mean[1][0], mean[1][1], mean[1][2]});
            const float low = std::min(std::max({mean[0][0], mean[0][1], mean[0][2]}), std::max({mean[1][0], mean[1][1], mean[1][2]}));
            trusted[c] = high < 240 && low > 20 && limit[c] > 3 ? 0.05f + weight[c] : 0; // clipped or black says nothing
            for (int k = 0; k < 3; ++k) {
                ratio[c * 3 + k] = std::clamp(std::log((mean[0][k] + 8) / (mean[1][k] + 8)), -0.5f, 0.5f);
                for (int lens = 0; lens < 2; ++lens) light[lens][c * 3 + k] = mean[lens][k];
            }
        }
        // What differs far more than the rest is something else, not the same thing in another light.
        float middle[3] = {};
        std::vector<float> list;
        for (int k = 0; k < 3; ++k) {
            list.clear();
            for (int c = 0; c < kColumns; ++c) if (trusted[c] > 0) list.push_back(ratio[c * 3 + k]);
            if (list.empty()) break;
            std::nth_element(list.begin(), list.begin() + list.size() / 2, list.end());
            middle[k] = list[list.size() / 2];
        }
        std::array<float, kColumns * 4> sums;
        for (int c = 0; c < kColumns; ++c) {
            float away = 0;
            for (int k = 0; k < 3; ++k) away = std::max(away, std::abs(ratio[c * 3 + k] - middle[k]) / 0.12f);
            const float w = trusted[c] / (1 + away * away);
            for (int k = 0; k < 3; ++k) sums[c * 4 + k] = ratio[c * 3 + k] * w;
            sums[c * 4 + 3] = w;
        }
        for (int k = 0; k < 4; ++k) blur(sums.data() + k, 4, 24);
        for (int c = 0; c < kColumns; ++c) for (int k = 0; k < 3; ++k)
            colour[c * 3 + k] = colour[c * 3 + k] * hold + sums[c * 4 + k] / (sums[c * 4 + 3] + 0.01f) * (1 - hold);
        // What is left is light scattered in one lens: a lamp near its edge greys a dark sky on that side only.
        std::array<float, kColumns * 3> rest;
        for (int c = 0; c < kColumns; ++c) for (int k = 0; k < 3; ++k) {
            const float half = std::exp(colour[c * 3 + k] / 2);
            // As the shader does it: white stays white.
            auto lit = [](float v, float by) { v /= 255; return v + (by - 1) * v * (1 - v * v * v * v); };
            rest[c * 3 + k] = limit[c] > 3 ? std::clamp(lit(light[0][c * 3 + k], 1 / half) - lit(light[1][c * 3 + k], half), -0.15f, 0.15f) : 0;
        }
        // A hand round the camera touches both lenses: no angle makes its two halves meet, and a sharp cut slices it.
        // Where the pictures do not show the same thing they pass into each other slowly instead. Not beside the stick,
        // which only the sharp cut hides.
        std::array<float, kColumns> soft;
        for (int c = 0; c < kColumns; ++c) {
            // Of a colour over 1.5 degrees, on this side of the cut and on that: a fine pattern hardly out of place is
            // the same thing, and passing over it slowly would only smear it.
            float off = 0;
            for (int half = 0; half < 2; ++half) for (int k = 0; k < 3; ++k) {
                float mean[2] = {};
                for (int lens = 0; lens < 2; ++lens) for (int i = 0; i < samples / 2; ++i) {
                    const float row = kMiddle + ((i + (half ? 1 : -samples / 2)) * 0.3f + (lens ? -0.5f : 0.5f) * apart[c]) / static_cast<float>(kStep);
                    const size_t at = static_cast<size_t>(lens) * kRows + std::clamp(static_cast<int>(std::lround(row)), 0, kRows - 1);
                    for (int near = -kBeside; near <= kBeside; ++near) mean[lens] += rgba[(at * kColumns + wrap(c + near)) * 4 + k];
                }
                const float by = std::exp(0.5f * colour[c * 3 + k]);
                off = std::max(off, std::abs(mean[0] / by - mean[1] * by) / (255.0f * (samples / 2) * kBox));
            }
            soft[c] = 1 + std::min(kWidest - 1, limit[c]) * std::clamp((off - 0.06f) / 0.1f, 0.0f, 1.0f);
        }
        blur(soft.data(), 1, 4);
        for (int c = 0; c < kColumns; ++c) wide[c] = wide[c] * hold + soft[c] * (1 - hold);
        for (int k = 0; k < 3; ++k) blur(rest.data() + k, 3, 5);
        for (size_t i = 0; i < haze.size(); ++i) haze[i] = haze[i] * hold + rest[i] * (1 - hold);
    }
};
} // namespace quest::insv
