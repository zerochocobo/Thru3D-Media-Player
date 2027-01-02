// Host test of the panorama near map and ODS pair (native/rvm/pano_stereo.h).
// With arguments it is a CLI for visual checks: pano_stereo_test rgba w h near nw nh strength pair_out
#include "../../native/rvm/pano_stereo.h"
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <algorithm>
#include <cmath>
#include <string>

namespace {
int failures = 0;
void check(bool condition, const char* what) {
    if (!condition) { std::fprintf(stderr, "FAIL: %s\n", what); ++failures; }
}
uint32_t pixel(int value) { return 0xff000000u | static_cast<uint32_t>(value & 0xffffff); }

} // namespace

int main(int argc, char** argv) {
    using namespace quest;
    if (argc == 9) {
        const int w = std::atoi(argv[2]), h = std::atoi(argv[3]), nw = std::atoi(argv[5]), nh = std::atoi(argv[6]);
        std::vector<uint32_t> colour(static_cast<size_t>(w) * h), pair(static_cast<size_t>(w) * h * 2);
        std::vector<float> raw(static_cast<size_t>(nw) * nh), near(raw.size());
        std::ifstream(argv[1], std::ios::binary).read(reinterpret_cast<char*>(colour.data()), static_cast<std::streamsize>(colour.size() * 4));
        std::ifstream(argv[4], std::ios::binary).read(reinterpret_cast<char*>(raw.data()), static_cast<std::streamsize>(raw.size() * 4));
        pano_near_map(raw.data(), nw, nh, near.data());
        pano_ods_pair(colour.data(), w, h, near.data(), nw, nh, std::strtof(argv[7], nullptr), pair.data());
        std::ofstream(argv[8], std::ios::binary).write(reinterpret_cast<const char*>(pair.data()), static_cast<std::streamsize>(pair.size() * 4));
        return 0;
    }
    // Near map: percentile band, clamped; constant input stays at infinity.
    {
        const int w = 64, h = 32;
        std::vector<float> raw(static_cast<size_t>(w) * h), near(raw.size());
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) raw[static_cast<size_t>(y) * w + x] = static_cast<float>(x);
        pano_near_map(raw.data(), w, h, near.data());
        check(near[0] == 0.f && near[w - 1] == 1.f, "near map spans 0..1");
        check(near[10] < near[20] && near[20] < near[30], "near map keeps the order");
        std::fill(raw.begin(), raw.end(), 5.f);
        pano_near_map(raw.data(), w, h, near.data());
        check(*std::max_element(near.begin(), near.end()) == 0.f, "constant disparity is all far");
    }
    // One row's source positions: a uniform shift is exact and fractional, left eye right, wrapping round.
    {
        const int width = 400;
        const float scale = 2.67f;
        std::vector<float> row(width, 1.f), position(width), depth(width);
        pano_eye_positions(row.data(), width, 1.f, scale, position.data(), depth.data());
        bool exact = true;
        for (int c = 0; c < width; ++c) {
            float expected = c - scale;
            if (expected < 0) expected += width;
            exact &= std::fabs(position[c] - expected) < 1e-3f;
        }
        check(exact, "left eye: every column takes the pixel 2.67 columns to its left, across the seam too");
        pano_eye_positions(row.data(), width, -1.f, scale, position.data(), depth.data());
        check(std::fabs(position[width - 1] - std::fmod(width - 1 + scale, static_cast<float>(width))) < 1e-3f, "right eye shifts left across the seam");
        // A smooth slope of depth gives a smooth slope of shifts, not a few whole-column layers.
        for (int x = 0; x < width; ++x) row[x] = 0.5f + 0.5f * std::sin(x * 2 * 3.14159265f / width);
        pano_eye_positions(row.data(), width, 1.f, 14.f, position.data(), depth.data());
        std::vector<int> shifts;
        bool steady = true;
        for (int c = 1; c < width; ++c) {
            float shift = c - position[c];
            if (shift < -width / 2.f) shift += width;
            shifts.push_back(static_cast<int>(std::lround(shift * 100)));
            float before = (c - 1) - position[c - 1];
            if (before < -width / 2.f) before += width;
            steady &= std::fabs(shift - before) < 0.5f;
        }
        std::sort(shifts.begin(), shifts.end());
        const auto distinct = std::unique(shifts.begin(), shifts.end()) - shifts.begin();
        check(distinct > 200, "a depth slope shifts by hundreds of fractional amounts");
        check(steady, "neighbouring columns shift by nearly the same amount");
        // A near block in a far row: it moves whole and in front; the uncovered columns stretch the
        // background pixel beside it.
        std::fill(row.begin(), row.end(), 0.f);
        for (int x = 100; x < 120; ++x) row[x] = 1.f;
        pano_eye_positions(row.data(), width, 1.f, 10.f, position.data(), depth.data());
        bool block = true;
        for (int c = 110; c < 129; ++c) block &= std::fabs(position[c] - (c - 10.f)) < 1e-3f;
        check(block, "the near block lands 10 columns right, over the background");
        bool stretch = true;
        for (int c = 101; c < 110; ++c) stretch &= position[c] == 99.f || position[c] == 100.f;
        check(stretch, "the uncovered columns repeat the background beside the block's edge");
    }
    const int w = 400, h = 200, nw = 100, nh = 50;
    std::vector<uint32_t> colour(static_cast<size_t>(w) * h), pair(static_cast<size_t>(w) * h * 2);
    // Green is the row, so a pixel mixed from neighbours of its row still names its row.
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) colour[static_cast<size_t>(y) * w + x] = pixel((y << 8) | (x & 255) | ((x >> 8) << 16));
    std::vector<float> near(static_cast<size_t>(nw) * nh, 0.f);
    // Zero strength or all far: both eyes are the picture.
    pano_ods_pair(colour.data(), w, h, near.data(), nw, nh, 1.f, pair.data(), 3);
    bool same = true;
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x)
        same &= pair[static_cast<size_t>(y) * w * 2 + x] == colour[static_cast<size_t>(y) * w + x] &&
                pair[static_cast<size_t>(y) * w * 2 + w + x] == colour[static_cast<size_t>(y) * w + x];
    check(same, "far picture gives identical eyes");
    for (int y = 0; y < nh; ++y) for (int x = 0; x < nw; ++x) near[static_cast<size_t>(y) * nw + x] = 0.5f + 0.5f * std::sin(x * 0.3f + y * 0.2f);
    pano_ods_pair(colour.data(), w, h, near.data(), nw, nh, 2.f, pair.data(), 3);
    bool rows = true;
    for (int y = 0; y < h; ++y) for (int x = 0; x < 2 * w; ++x) rows &= static_cast<int>((pair[static_cast<size_t>(y) * w * 2 + x] >> 8) & 255) == y;
    check(rows, "pixels stay in their row");
    // Rows at the poles carry no parallax.
    bool pole = true;
    for (int x = 0; x < w; ++x) pole &= pair[x] == colour[x] && pair[w + x] == colour[x];
    check(pole, "the top row has no parallax");
    // One eye moving alone: the other is the picture itself, the moving one what both eyes give at twice the strength.
    std::vector<uint32_t> alone(pair.size());
    pano_ods_pair(colour.data(), w, h, near.data(), nw, nh, 2.f, pair.data(), 3);
    for (int eyes = 1; eyes < 3; ++eyes) {
        pano_ods_pair(colour.data(), w, h, near.data(), nw, nh, 1.f, alone.data(), 3, eyes);
        bool still = true, moving = true;
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            const size_t left = static_cast<size_t>(y) * w * 2 + x, moved = left + (eyes == 1 ? 0 : w), other = left + (eyes == 1 ? w : 0);
            still &= alone[other] == colour[static_cast<size_t>(y) * w + x]; moving &= alone[moved] == pair[moved];
        }
        check(still, "the eye that does not move sees the picture itself");
        check(moving, "the eye that moves alone moves twice as far");
    }
    // Reconstruct independently decoded source strips (including wrapped halo pixels).
    // Compare both eyes of each tile with a full panorama rendered at the same resolution.
    for (const float strength : {0.f, 0.25f, 2.f}) for (int eyes = 0; eyes < 3; ++eyes) {
        pano_ods_pair(colour.data(), w, h, near.data(), nw, nh, strength, pair.data(), 1, eyes);
        bool matches = true;
        for (int y = 0; y < h; y += 47) for (int x = 0; x < w; x += 71) {
            const int tw = std::min(71, w - x), th = std::min(47, h - y);
            const int margin = pano_tile_margin(w, h, y, th, strength, eyes), stride = tw + 2 * margin;
            std::vector<uint32_t> strip(stride * th), tile(tw * th * 2);
            for (int j = 0; j < th; ++j) for (int i = 0; i < stride; ++i)
                strip[j * stride + i] = colour[(y + j) * w + (w + x - margin + i) % w];
            pano_ods_tile(strip.data(), w, h, x, y, tw, th, margin, near.data(), nw, nh, strength, tile.data(), eyes);
            for (int j = 0; j < th; ++j) for (int eye = 0; eye < 2; ++eye) for (int i = 0; i < tw; ++i) {
                uint32_t a = tile[(2 * j + eye) * tw + i], b = pair[((y + j) * 2 + eye) * w + x + i];
                for (int channel = 0; channel < 4; ++channel, a >>= 8, b >>= 8)
                    matches &= std::abs(static_cast<int>(a & 255u) - static_cast<int>(b & 255u)) <= 1;
            }
        }
        check(matches, "both tile eyes match the full warp at interior boundaries, seam and poles");
    }
    if (failures) return 1;
    std::printf("pano_stereo_test passed\n");
    return 0;
}
