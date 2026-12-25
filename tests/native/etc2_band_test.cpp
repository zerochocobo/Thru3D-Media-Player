// thru3d_etc2_encode_band against the whole-picture encoder: the same blocks whatever the bands, the
// smaller levels halved in linear light, and nothing written outside the part.
#include "../../native/unity-scene/etc2_encoder.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

static int failures = 0;
static void check(bool ok, const char* what) { if (!ok) { failures++; std::printf("FAIL %s\n", what); } }

// Two parts side by side, as the eyes of a photo: smooth shading, noise and hard edges.
static std::vector<uint8_t> picture(int width, int height) {
    std::vector<uint8_t> rgba(size_t(width) * height * 4);
    uint32_t seed = 7;
    for (int y = 0; y < height; y++)
        for (int x = 0; x < width; x++) {
            uint8_t* p = &rgba[(size_t(y) * width + x) * 4];
            seed = seed * 1664525u + 1013904223u;
            const int noise = (x / 64 + y / 64) % 3 == 0 ? int(seed >> 27) : 0;
            p[0] = uint8_t(std::min(255, x * 200 / width + noise)); p[1] = uint8_t(std::min(255, y * 200 / height + noise));
            p[2] = uint8_t((x / 32 + y / 32) % 2 ? 230 : 20); p[3] = 255;
        }
    return rgba;
}
static double linear(double c) { c /= 255; return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4); }
static double code(double l) { return (l <= 0.0031308 ? l * 12.92 : 1.055 * std::pow(l, 1 / 2.4) - 0.055) * 255; }
static std::vector<uint8_t> halved(const std::vector<uint8_t>& from, int width, int height) {
    const int w = width / 2, h = height / 2;
    std::vector<uint8_t> out(size_t(w) * h * 4, 255);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) for (int c = 0; c < 3; c++) {
        double sum = 0;   // in 16-bit steps, as the encoder's tables
        for (int k = 0; k < 4; k++) sum += std::floor(linear(from[(size_t(y * 2 + k / 2) * width + x * 2 + k % 2) * 4 + c]) * 65535 + 0.5);
        out[(size_t(y) * w + x) * 4 + c] = uint8_t(code(std::floor(sum / 4 + 0.5) / 65535) + 0.5);
    }
    return out;
}

static void compare(int width, int height, int band) {
    const auto full = picture(width * 2, height);
    const int levels = thru3d_etc2_band_levels(width, height);
    const size_t size = thru3d_etc2_levels_size(width, height, levels);
    for (int side = 0; side < 2; side++) {
        std::vector<uint8_t> part(size + 16, 0xA5);
        for (int y = 0; y < height; y += band)
            check(thru3d_etc2_encode_band(&full[size_t(y) * width * 8 + size_t(side) * width * 4], size_t(width) * 8, width, height, y,
                                          std::min(band, height - y), levels, part.data(), size, 3) == 0, "band encodes");
        for (int i = 0; i < 16; i++) check(part[size + i] == 0xA5, "nothing past the part");
        std::vector<uint8_t> level(size_t(width) * height * 4);
        for (int y = 0; y < height; y++) std::memcpy(&level[size_t(y) * width * 4], &full[(size_t(y) * 2 + side) * width * 4], size_t(width) * 4);
        size_t offset = 0; int w = width, h = height;
        for (int l = 0; l < levels; l++) {
            const size_t bytes = thru3d_etc2_level_size(w, h, 0);
            std::vector<uint8_t> expected(bytes);
            check(thru3d_etc2_encode(level.data(), level.size(), w, h, 0, 0, expected.data(), bytes, 4) == 0, "reference encodes");
            size_t same = 0;
            for (size_t at = 0; at < bytes; at += 8) same += std::memcmp(&expected[at], &part[offset + at], 8) == 0;
            check(same * 8 == bytes, "level matches the reference");
            if (same * 8 != bytes) std::printf("  %dx%d level %d: %zu of %zu blocks\n", width, height, l, same, bytes / 8);
            offset += bytes;
            level = halved(level, w, h); w /= 2; h /= 2;
        }
        check(offset == size, "levels fill the part");
    }
}

int main(int argc, char** argv) {
    if (argc > 1) {   // timing: megapixels per second with the given threads
        const int width = 8192, rows = 1024, threads = std::atoi(argv[1]);
        const auto rgba = picture(width, rows);
        std::vector<uint8_t> out(thru3d_etc2_levels_size(width, 8192, 9));
        const auto start = std::chrono::steady_clock::now();
        const int failed = thru3d_etc2_encode_band(rgba.data(), size_t(width) * 4, width, 8192, 0, rows, 9, out.data(), out.size(), threads);
        const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
        std::printf("%d threads: %.2f s for 8.4 MP, %.1f MP/s%s\n", threads, seconds, width * rows / 1e6 / seconds, failed ? " FAILED" : "");
        return failed;
    }
    check(thru3d_etc2_band_levels(8192, 8192) == 9 && thru3d_etc2_band_levels(8192, 512) == 8 && thru3d_etc2_band_levels(6, 9000) == 1, "levels stop at 4 pixels");
    compare(512, 2600, 1024);
    compare(334, 2053, 1024);   // odd sizes at the smaller levels, a last band of five rows
    compare(256, 2048, 2048);
    std::vector<uint8_t> out(thru3d_etc2_levels_size(256, 2048, 2)), rgba(256 * 2048 * 4);
    check(thru3d_etc2_encode_band(rgba.data(), 1024, 256, 2048, 512, 1024, 2, out.data(), out.size(), 1) != 0, "a band off its grid is refused");
    check(thru3d_etc2_encode_band(rgba.data(), 1024, 256, 2048, 0, 1000, 2, out.data(), out.size(), 1) != 0, "a short band in the middle is refused");
    check(thru3d_etc2_encode_band(rgba.data(), 1024, 256, 2048, 1024, 1025, 2, out.data(), out.size(), 1) != 0, "rows past the part are refused");
    check(thru3d_etc2_encode_band(rgba.data(), 1024, 256, 2048, 0, 1024, 2, out.data(), out.size() - 1, 1) != 0, "a small buffer is refused");
    std::printf("%s\n", failures ? "etc2 band: FAILED" : "etc2 band: passed");
    return failures != 0;
}
