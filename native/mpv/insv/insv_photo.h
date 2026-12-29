#pragma once
// An Insta360 photo, .insp: a JPEG of both lens circles side by side with the trailer of a recording behind it. The same
// lenses, seam and attitude as for film (insv_gpu.h draws that on the GPU), worked out once on the CPU: a photo has the
// time, and its picture can then go wherever a JPEG goes. Plain C++: runs in the host test.
#include "insv_lens.h"
#include "insv_seam.h"

namespace quest::insv {
// Both circles, `side` pixels square each, in one picture of three bytes a pixel.
struct PhotoPixels { const uint8_t* rgb = nullptr; size_t stride = 0; int side = 0; };

class PhotoStitcher {
    static constexpr int kNet = 16; // pixels from knot to knot: the lenses are worked out at the knots only
    struct Knot { float at[2][2]; float dim[3], haze[3], ahead, beside; };
    PhotoPixels from;
    LensNumbers lens[2];
    Matrix view;
    SeamTable seam;
    int width, height, columns;

    static float mix(float a, float b, float t) { return a + (b - a) * t; }
    static float smooth(double t) { t = std::clamp(t, 0.0, 1.0); return static_cast<float>(t * t * (3 - 2 * t)); }
    // Four by four, Catmull-Rom: a photo is looked at closely, and straight lines between pixels soften it.
    static constexpr int kSteps = 256, kOne = 1 << 11; // places between two pixels; what the four weights add up to
    int16_t weights[kSteps][4];
    void weigh() {
        for (int s = 0; s < kSteps; ++s) {
            const double t = (s + 0.5) / kSteps, a = t * t, b = a * t;
            const double w[4] = {0.5 * (-b + 2 * a - t), 0.5 * (3 * b - 5 * a + 2), 0.5 * (-3 * b + 4 * a + t), 0.5 * (b - a)};
            for (int i : {0, 2, 3}) weights[s][i] = static_cast<int16_t>(std::lround(w[i] * kOne));
            weights[s][1] = static_cast<int16_t>(kOne - weights[s][0] - weights[s][2] - weights[s][3]);
        }
    }
    // `x`, `y` in pixels of one circle's square, whose left edge is column `left`; nothing is read across that edge.
    void sample(int left, float x, float y, int* out) const {
        const float most = static_cast<float>(from.side - 1);
        x = std::clamp(x - 0.5f, 0.0f, most); y = std::clamp(y - 0.5f, 0.0f, most);
        const int i = std::min(static_cast<int>(x), from.side - 2), j = std::min(static_cast<int>(y), from.side - 2);
        const int16_t *across = weights[std::min(static_cast<int>((x - static_cast<float>(i)) * kSteps), kSteps - 1)],
            *down = weights[std::min(static_cast<int>((y - static_cast<float>(j)) * kSteps), kSteps - 1)];
        int sum[3] = {};
        const bool inside = i > 0 && i < from.side - 2;
        for (int r = 0; r < 4; ++r) {
            const uint8_t* line = from.rgb + static_cast<size_t>(std::clamp(j - 1 + r, 0, from.side - 1)) * from.stride + static_cast<size_t>(left) * 3;
            int part[3];
            if (inside) {
                const uint8_t* p = line + (i - 1) * 3;
                for (int k = 0; k < 3; ++k) part[k] = across[0] * p[k] + across[1] * p[3 + k] + across[2] * p[6 + k] + across[3] * p[9 + k];
            } else {
                part[0] = part[1] = part[2] = 0;
                for (int c = 0; c < 4; ++c) for (int k = 0; k < 3; ++k) part[k] += across[c] * line[std::clamp(i - 1 + c, 0, from.side - 1) * 3 + k];
            }
            for (int k = 0; k < 3; ++k) sum[k] += down[r] * part[k];
        }
        for (int k = 0; k < 3; ++k) out[k] = std::clamp((sum[k] + (1 << 21)) >> 22, 0, 255);
    }
    void look(double x, double y, double z, int n, float* to) const {
        const double v[3] = {x, y, z};
        double u = 0, w = 0;
        lens_project(lens[n], v, &u, &w);
        // Straight behind a lens there is no place for a direction; nothing reads it there.
        to[0] = std::isfinite(u) ? static_cast<float>(std::clamp(u, -4.0, 4.0) * from.side) : 0;
        to[1] = std::isfinite(w) ? static_cast<float>(std::clamp(w, -4.0, 4.0) * from.side) : 0;
    }
    // One row of the table at `around` (0 to 1), between its columns.
    void found(double around, int row, float* out) const {
        const double at = (around - std::floor(around)) * SeamTable::kColumns - 0.5;
        const int low = static_cast<int>(std::floor(at));
        const float part = static_cast<float>(at - low);
        auto column = [](int c) { return (c + SeamTable::kColumns) % SeamTable::kColumns; };
        for (int k = 0; k < 4; ++k)
            out[k] = mix(seam.values[(row * SeamTable::kColumns + column(low)) * 4 + k], seam.values[(row * SeamTable::kColumns + column(low + 1)) * 4 + k], part);
    }
    Knot knot(int column, int row) const {
        const double longitude = (static_cast<double>(column) * kNet / width * 2 - 1) * M_PI, latitude = (0.5 - static_cast<double>(row) * kNet / height) * M_PI;
        const double level = std::cos(latitude), p[3] = {level * std::sin(longitude), -std::sin(latitude), level * std::cos(longitude)};
        double v[3];
        for (int r = 0; r < 3; ++r) v[r] = view.m[r * 3] * p[0] + view.m[r * 3 + 1] * p[1] + view.m[r * 3 + 2] * p[2];
        Knot out{};
        out.ahead = static_cast<float>(v[2]);
        out.beside = smooth(1 - std::fabs(v[2]) * 2);
        for (float& d : out.dim) d = 1;
        const double across = std::hypot(v[0], v[1]);
        float apart = 0;
        if (out.beside > 0) {
            float first[4], second[4];
            const double around = std::atan2(v[1], v[0]) / (2 * M_PI);
            found(around, 0, first); found(around, 1, second);
            apart = first[0];
            out.ahead /= std::max(second[3], 1.0f);
            for (int k = 0; k < 3; ++k) { out.dim[k] = std::exp(first[1 + k] * out.beside * -0.5f); out.haze[k] = second[k] * out.beside * 0.5f; }
        }
        for (int n = 0; n < 2; ++n) {
            const bool own = n ? v[2] < 0 : v[2] > 0;
            const double a = (own ? out.beside : 1.0f) * apart * (n ? -M_PI / 360 : M_PI / 360), c = std::cos(a), s = std::sin(a);
            const double by = across > 1e-9 ? c + v[2] / across * s : c;
            look(v[0] * by, v[1] * by, v[2] * c - across * s, n, out.at[n]);
        }
        return out;
    }
    void align(double stick) {
        std::vector<uint8_t> strips(SeamFinder::kStrip);
        for (int n = 0; n < 2; ++n) for (int r = 0; r < SeamFinder::kRows; ++r) {
            const double a = M_PI / 2 + (r - SeamFinder::kRows / 2) * SeamFinder::kStep * M_PI / 180;
            for (int c = 0; c < SeamFinder::kColumns; ++c) {
                int sum[3] = {};
                for (int i = 0; i < 4; ++i) {
                    const double b = (c + i * 0.25 + 0.125) * 2 * M_PI / SeamFinder::kColumns;
                    float at[2];
                    int one[3];
                    look(std::sin(a) * std::cos(b), std::sin(a) * std::sin(b), std::cos(a), n, at);
                    sample(n * from.side, at[0], at[1], one);
                    for (int k = 0; k < 3; ++k) sum[k] += one[k];
                }
                uint8_t* to = &strips[(static_cast<size_t>(n * SeamFinder::kRows + r) * SeamFinder::kColumns + c) * 4];
                for (int k = 0; k < 3; ++k) to[k] = static_cast<uint8_t>((sum[k] + 2) / 4);
                to[3] = 255;
            }
        }
        seam = SeamFinder(stick).feed(strips.data(), 0, true);
    }
public:
    // `wide`: columns of the panorama; it is half as high.
    PhotoStitcher(const Recording& file, const PhotoPixels& pixels, int wide)
        : from(pixels), lens{lens_numbers(file, 0), lens_numbers(file, 1)}, view(steady_view(file, 0)), width(wide), height(wide / 2),
          columns((wide + kNet - 1) / kNet + 1) { weigh(); align(stick_direction(file)); }
    const SeamTable& apart() const { return seam; }

    // Rows `begin` to `end` as RGB, `width` * 3 bytes each. Any number of threads, each with rows of its own.
    void draw(int begin, int end, uint8_t* out) const {
        std::vector<Knot> above(static_cast<size_t>(columns)), below(above.size());
        int have = -1;
        auto fill = [&](std::vector<Knot>& line, int row) { for (int c = 0; c < columns; ++c) line[static_cast<size_t>(c)] = knot(c, row); };
        for (int y = begin; y < end; ++y) {
            const int row = y / kNet;
            if (row != have) {
                if (row == have + 1 && have >= 0) std::swap(above, below); else fill(above, row);
                fill(below, row + 1);
                have = row;
            }
            const float down = (static_cast<float>(y - row * kNet) + 0.5f) / kNet;
            for (int x = 0; x < width; x += kNet) {
                const auto column = static_cast<size_t>(x / kNet);
                const Knot &a = above[column], &b = above[column + 1], &c = below[column], &d = below[column + 1];
                // A number of the knots along this row: where the square of the net begins, and a pixel's step.
                struct Line { float start, step; float at(int i) const { return start + step * (static_cast<float>(i) + 0.5f); } };
                auto net = [&](float p, float q, float r, float s) { const float first = mix(p, r, down); return Line{first, (mix(q, s, down) - first) / kNet}; };
                const Line ahead = net(a.ahead, b.ahead, c.ahead, d.ahead), beside = net(a.beside, b.beside, c.beside, d.beside);
                Line at[2][2], dim[3], haze[3];
                for (int n = 0; n < 2; ++n) for (int k = 0; k < 2; ++k) at[n][k] = net(a.at[n][k], b.at[n][k], c.at[n][k], d.at[n][k]);
                for (int k = 0; k < 3; ++k) { dim[k] = net(a.dim[k], b.dim[k], c.dim[k], d.dim[k]); haze[k] = net(a.haze[k], b.haze[k], c.haze[k], d.haze[k]); }
                for (int i = 0; i < std::min(kNet, width - x); ++i, out += 3) {
                    const float forward = ahead.at(i);
                    int one[3];
                    if (beside.at(i) <= 0) { // one picture as it is
                        const int n = forward < 0;
                        sample(n * from.side, at[n][0].at(i), at[n][1].at(i), one);
                        for (int k = 0; k < 3; ++k) out[k] = static_cast<uint8_t>(one[k]);
                        continue;
                    }
                    // The seam is the first lens's 90 degree ring, 2 degrees wide; wider where `ahead` was divided.
                    const float front = smooth((forward + 0.0174524) / 0.0349048);
                    float sum[3] = {};
                    for (int n = 0; n < 2; ++n) {
                        const float share = n ? 1 - front : front;
                        if (share <= 0) continue;
                        sample(n * from.side, at[n][0].at(i), at[n][1].at(i), one);
                        for (int k = 0; k < 3; ++k) {
                            const float v = static_cast<float>(one[k]) / 255, square = v * v, by = dim[k].at(i); // white stays white
                            sum[k] += share * (v + ((n ? 1 / by : by) - 1) * v * (1 - square * square) + (n ? haze[k].at(i) : -haze[k].at(i)));
                        }
                    }
                    for (int k = 0; k < 3; ++k) out[k] = static_cast<uint8_t>(std::clamp(sum[k], 0.0f, 1.0f) * 255 + 0.5f);
                }
            }
        }
    }
};
} // namespace quest::insv
