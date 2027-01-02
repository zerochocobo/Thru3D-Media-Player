#pragma once
// 360 panorama 2D->3D: the near map of the panorama depth model and an omnidirectional stereo (ODS)
// pair made from it. Header-only so the depth runtime and the host tests share it.
// docs/PANORAMA_2D3D_PROTOTYPE_20261205_CN.md describes the method (research/pano3d/pano3d_prototype.py).
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <stdexcept>
#include <thread>
#include <vector>

namespace quest {
constexpr double kPanoPi = 3.14159265358979323846;

// Latitude (radians, +pi/2 at the top row) of row [y] of an equirectangular picture [height] rows tall.
inline float pano_latitude(int y, int height) {
    return static_cast<float>(kPanoPi * 0.5 - (y + 0.5) * kPanoPi / height);
}

// Disparity of the model (larger = nearer) -> near in [0, 1]: the 1st..99th percentile of the band within
// 60 degrees of the horizon, where the picture is least stretched. Constant input stays at 0 (infinity).
inline void pano_near_map(const float* disparity, int width, int height, float* near) {
    if (!disparity || !near || width < 2 || height < 2) throw std::invalid_argument("Invalid panorama depth map");
    std::vector<float> band;
    band.reserve(static_cast<size_t>(width) * height);
    for (int y = 0; y < height; ++y) {
        if (std::fabs(pano_latitude(y, height)) >= static_cast<float>(kPanoPi / 3)) continue;
        for (int x = 0; x < width; ++x) {
            const float value = disparity[static_cast<size_t>(y) * width + x];
            if (std::isfinite(value)) band.push_back(value);
        }
    }
    if (band.empty()) throw std::invalid_argument("Panorama depth map has no finite values");
    const auto at = [&](float fraction) {
        auto nth = band.begin() + static_cast<ptrdiff_t>(fraction * static_cast<float>(band.size() - 1));
        std::nth_element(band.begin(), nth, band.end());
        return *nth;
    };
    const float low = at(0.01f), high = at(0.99f);
    const float range = high - low;
    for (size_t i = 0; i < static_cast<size_t>(width) * height; ++i) {
        const float value = disparity[i];
        near[i] = range > 1e-6f && std::isfinite(value) ? std::clamp((value - low) / range, 0.f, 1.f) : 0.f;
    }
}

// Each eye's angular shift at a near value of 1 (an object about 1.5 m away), at strength 1.
constexpr float kPanoEyeDegrees = 1.2f;
// What each eye takes of it, as quest::EyeShares (photo_depth.h): 0 both, 1 the left eye alone, 2 the right one.
inline float pano_eye_share(int mode, int eye) { return mode == 0 ? 1.f : (mode == 1) == (eye == 0) ? 2.f : 0.f; }

// Parallax fades from 50 degrees of latitude to none at 85: ODS stereo is only right for a level head,
// and towards the poles the longitude shift would grow without bound.
inline float pano_pole_fade(float latitude) {
    const float t = std::clamp((std::fabs(latitude) - static_cast<float>(kPanoPi * 50 / 180)) / static_cast<float>(kPanoPi * 35 / 180), 0.f, 1.f);
    return 1.f - t * t * (3.f - 2.f * t);
}

inline float pano_row_shift(int width, int height, int y, float strength) {
    const float latitude = pano_latitude(y, height);
    const float eye = static_cast<float>(kPanoEyeDegrees * strength * kPanoPi / 180);
    return eye * pano_pole_fade(latitude) / std::max(std::cos(latitude), 0.15f) / static_cast<float>(2 * kPanoPi) * width;
}

// Bilinear sample of the near map at eye pixel (x, y) of a width x height eye, wrapping in longitude.
inline float pano_sample(const float* near, int nw, int nh, float u, float v) {
    const float fx = u * nw - 0.5f, fy = std::clamp(v * nh - 0.5f, 0.f, nh - 1.f);
    const int y0 = static_cast<int>(fy), y1 = std::min(y0 + 1, nh - 1);
    const float wy = fy - y0;
    const float floor_x = std::floor(fx);
    const float wx = fx - floor_x;
    const int x0 = ((static_cast<int>(floor_x) % nw) + nw) % nw, x1 = (x0 + 1) % nw;
    const float top = near[static_cast<size_t>(y0) * nw + x0] * (1 - wx) + near[static_cast<size_t>(y0) * nw + x1] * wx;
    const float bottom = near[static_cast<size_t>(y1) * nw + x0] * (1 - wx) + near[static_cast<size_t>(y1) * nw + x1] * wx;
    return top * (1 - wy) + bottom * wy;
}

// Source position (a fractional column of the same row) of every column of one eye. Each pair of
// neighbouring source pixels spans the columns between where they land (shift: near * scale, left eye
// right, right eye left), so the parallax is continuous: rounding each pixel to a whole column left only
// ~14 shifts at strength 1 (1.2 degrees of a 4096-column eye) and the picture fell into flat layers.
// Between neighbours that land more than kPanoHole columns apart (the background uncovered beside a near
// edge) the farther one stretches; where they cross, the nearer surface wins. Columns wrap round.
constexpr float kPanoHole = 2.f;
inline void pano_eye_positions(const float* row_near, int width, float sign, float scale, float* position, float* depth) {
    const auto wrap = [width](int column) { return (column % width + width) % width; };
    std::fill(depth, depth + width, -2.f);
    for (int x = 0; x < width; ++x) {
        const float n0 = row_near[x], n1 = row_near[x + 1 < width ? x + 1 : 0];
        const float t0 = x + sign * n0 * scale, t1 = x + 1 + sign * n1 * scale;
        if (!(t1 > t0)) continue; // folded under a nearer surface
        const bool hole = t1 - t0 > kPanoHole;
        const float far_position = n0 <= n1 ? static_cast<float>(x) : static_cast<float>(x + 1);
        const float far_depth = std::min(n0, n1) - 1e-4f; // real surfaces win over a stretch
        for (int c = static_cast<int>(std::ceil(t0)); static_cast<float>(c) < t1; ++c) {
            const float f = (c - t0) / (t1 - t0);
            const float d = hole ? far_depth : n0 + (n1 - n0) * f;
            const int column = wrap(c);
            if (d > depth[column]) { depth[column] = d; position[column] = hole ? far_position : x + f; }
        }
    }
    // Every column is covered (the landing points run once round the row); kept in case of rounding.
    for (int x = 0; x < width; ++x) if (depth[x] < -1.f) { depth[x] = 0.f; position[x] = static_cast<float>(x); }
}

// The colour at fractional column [s] of a row (linear between its neighbours, wrapping round).
inline uint32_t pano_lerp(const uint32_t* colour, int width, float s) {
    const float base = std::floor(s);
    const int weight = static_cast<int>((s - base) * 256.f + 0.5f);
    const int x0 = ((static_cast<int>(base) % width) + width) % width;
    if (weight <= 0) return colour[x0];
    const int x1 = (x0 + 1) % width;
    if (weight >= 256) return colour[x1];
    const uint32_t a = colour[x0], b = colour[x1];
    uint32_t out = 0;
    for (int shift = 0; shift < 32; shift += 8) {
        const uint32_t ca = (a >> shift) & 255u, cb = (b >> shift) & 255u;
        out |= ((ca * static_cast<uint32_t>(256 - weight) + cb * static_cast<uint32_t>(weight) + 128u) >> 8) << shift;
    }
    return out;
}

// One row of one eye (see pano_eye_positions).
inline void pano_eye_row(const uint32_t* colour, const float* row_near, int width, float sign, float scale,
                         uint32_t* out, float* depth, float* position) {
    pano_eye_positions(row_near, width, sign, scale, position, depth);
    for (int x = 0; x < width; ++x) out[x] = pano_lerp(colour, width, position[x]);
}

// rgba: the eye-sized colour (RGBA8, width x height, 2:1). near: the model's near map (nw x nh).
// pair: 2 * width x height RGBA8, left eye in the left half. strength: 0..2 (the photo 3D slider).
inline void pano_ods_pair(const uint32_t* rgba, int width, int height, const float* near, int nw, int nh, float strength,
                          uint32_t* pair, int threads = 0, int eyes = 0) {
    if (!rgba || !near || !pair || width < 2 || height < 2 || nw < 2 || nh < 2 || !std::isfinite(strength) || strength < 0.f || strength > 2.f)
        throw std::invalid_argument("Invalid panorama stereo input");
    const int count = std::clamp(threads > 0 ? threads : static_cast<int>(std::thread::hardware_concurrency()), 1, 8);
    const auto band = [&](int part) {
        std::vector<float> row_near(static_cast<size_t>(width)), depth(static_cast<size_t>(width));
        std::vector<float> source(static_cast<size_t>(width));
        for (int y = part; y < height; y += count) {
            // Angular shift -> columns: 2 pi is the eye's width; longitude spreads by 1 / cos(latitude).
            const float scale = pano_row_shift(width, height, y, strength);
            const float v = (y + 0.5f) / height;
            for (int x = 0; x < width; ++x) row_near[x] = pano_sample(near, nw, nh, (x + 0.5f) / width, v);
            const uint32_t* colour = rgba + static_cast<size_t>(y) * width;
            uint32_t* row = pair + static_cast<size_t>(y) * width * 2;
            if (scale <= 0.f) { std::copy(colour, colour + width, row); std::copy(colour, colour + width, row + width); continue; }
            for (int eye = 0; eye < 2; ++eye) {
                const float own = scale * pano_eye_share(eyes, eye); uint32_t* out = row + static_cast<size_t>(eye) * width;
                if (own > 0.f) pano_eye_row(colour, row_near.data(), width, eye == 0 ? 1.f : -1.f, own, out, depth.data(), source.data());
                else std::copy(colour, colour + width, out);
            }
        }
    };
    std::vector<std::thread> workers;
    for (int part = 1; part < count; ++part) workers.emplace_back(band, part);
    band(0);
    for (auto& worker : workers) worker.join();
}

// Reach of any contributing source pixel, including the two interpolation neighbours.
inline int pano_tile_margin(int width, int height, int top, int rows, float strength, int eyes = 0) {
    float reach = 0.f;
    for (int y = top; y < top + rows; ++y)
        reach = std::max(reach, pano_row_shift(width, height, y, strength));
    return static_cast<int>(std::ceil(reach * (eyes ? 2.f : 1.f))) + 2;
}

// Source strip starts at (left-margin, top), wrapped by the region decoder. Cropping away
// that margin makes the existing full-row visibility and hole rules valid at tile boundaries.
inline void pano_ods_tile(const uint32_t* strip, int full_width, int full_height, int left, int top,
                          int width, int height, int margin, const float* near, int nw, int nh,
                          float strength, uint32_t* pair, int eyes = 0) {
    const int stride = width + 2 * margin;
    std::vector<float> row_near(stride), depth(stride), position(stride);
    for (int y = 0; y < height; ++y) {
        const float scale = pano_row_shift(full_width, full_height, top + y, strength);
        const uint32_t* colour = strip + static_cast<size_t>(y) * stride;
        const float v = (top + y + 0.5f) / full_height;
        for (int x = 0; x < stride; ++x)
            row_near[x] = pano_sample(near, nw, nh, (left - margin + x + 0.5f) / full_width, v);
        for (int eye = 0; eye < 2; ++eye) {
            pano_eye_positions(row_near.data(), stride, eye == 0 ? 1.f : -1.f, scale * pano_eye_share(eyes, eye), position.data(), depth.data());
            uint32_t* dst = pair + (static_cast<size_t>(y) * 2 + eye) * width;
            for (int x = 0; x < width; ++x) dst[x] = pano_lerp(colour, stride, position[x + margin]);
        }
    }
}

} // namespace quest
