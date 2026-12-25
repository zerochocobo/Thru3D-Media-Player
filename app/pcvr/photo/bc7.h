// A picture as a graphics card keeps it: BC7 blocks with all smaller levels. A quarter of the memory of plain
// pixels, which is what lets one texture hold a 16K picture. Only BC7's mode 6 is used, one line of sixteen
// colours per 4x4 block: fast, and above 42 dB on photographs.
#pragma once
#include <emmintrin.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <stdexcept>
#include <thread>
#include <vector>

namespace thru::pc::bc7 {
inline constexpr int WEIGHTS[16] = {0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64};

struct Ends { int c[2][3]; }; // 0..255, always odd: the shared low bit is set, which also makes alpha whole

inline Ends quantise(const float (&line)[2][3]) {
    Ends out;
    for (int e = 0; e < 2; ++e) for (int c = 0; c < 3; ++c)
        out.c[e][c] = std::clamp(int(std::floor(line[e][c] * .5f)), 0, 127) * 2 + 1;
    return out;
}

/** Picks each pixel's place on the line and returns the squared error. */
inline int place(const uint8_t (&rgb)[16][3], const Ends& ends, uint8_t (&index)[16]) {
    int palette[16][3];
    float d[3], length = 0;
    for (int c = 0; c < 3; ++c) { d[c] = float(ends.c[1][c] - ends.c[0][c]); length += d[c] * d[c]; }
    for (int i = 0; i < 16; ++i) for (int c = 0; c < 3; ++c)
        palette[i][c] = (ends.c[0][c] * (64 - WEIGHTS[i]) + ends.c[1][c] * WEIGHTS[i] + 32) >> 6;
    const float scale = length > 0 ? 15.f / length : 0.f;
    int error = 0;
    for (int p = 0; p < 16; ++p) {
        const float t = ((rgb[p][0] - ends.c[0][0]) * d[0] + (rgb[p][1] - ends.c[0][1]) * d[1] + (rgb[p][2] - ends.c[0][2]) * d[2]) * scale;
        const int i = std::clamp(_mm_cvtss_si32(_mm_set_ss(t)), 0, 15);
        index[p] = uint8_t(i);
        for (int c = 0; c < 3; ++c) { const int e = rgb[p][c] - palette[i][c]; error += e * e; }
    }
    return error;
}

inline void write(const Ends& ends, const uint8_t (&index)[16], uint8_t* out) {
    uint64_t bits[2] = {uint64_t(1) << 6, 0};
    int at = 7;
    auto put = [&](uint64_t value, int count) {
        bits[at >> 6] |= value << (at & 63);
        if ((at & 63) + count > 64) bits[1] |= value >> (64 - (at & 63));
        at += count;
    };
    // The first pixel's top index bit is not stored, so it has to be in the lower half.
    const int turn = index[0] > 7;
    for (int c = 0; c < 3; ++c) for (int e = 0; e < 2; ++e) put(ends.c[e ^ turn][c] >> 1, 7);
    put(127, 7); put(127, 7); put(1, 1); put(1, 1);
    for (int p = 0; p < 16; ++p) put(turn ? 15 - index[p] : index[p], p ? 4 : 3);
    std::memcpy(out, bits, 16);
}

inline void block(const uint8_t (&rgb)[16][3], uint8_t* out) {
    float mean[3] = {}, cov[6] = {};
    for (const auto& p : rgb) for (int c = 0; c < 3; ++c) mean[c] += p[c];
    for (float& m : mean) m /= 16;
    for (const auto& p : rgb) {
        const float r = p[0] - mean[0], g = p[1] - mean[1], b = p[2] - mean[2];
        cov[0] += r * r; cov[1] += r * g; cov[2] += r * b; cov[3] += g * g; cov[4] += g * b; cov[5] += b * b;
    }
    float axis[3] = {cov[0] + cov[1] + cov[2], cov[1] + cov[3] + cov[4], cov[2] + cov[4] + cov[5]};
    if (std::abs(axis[0]) + std::abs(axis[1]) + std::abs(axis[2]) < 1e-3f) { // its colours cancel out: start at the widest
        const int wide = cov[0] >= cov[3] && cov[0] >= cov[5] ? 0 : cov[3] >= cov[5] ? 1 : 2;
        const float rows[3][3] = {{cov[0], cov[1], cov[2]}, {cov[1], cov[3], cov[4]}, {cov[2], cov[4], cov[5]}};
        std::copy(rows[wide], rows[wide] + 3, axis);
    }
    for (int turn = 0; turn < 4; ++turn) {
        const float x = cov[0] * axis[0] + cov[1] * axis[1] + cov[2] * axis[2], y = cov[1] * axis[0] + cov[3] * axis[1] + cov[4] * axis[2],
                    z = cov[2] * axis[0] + cov[4] * axis[1] + cov[5] * axis[2];
        const float most = std::max({std::abs(x), std::abs(y), std::abs(z)});
        if (most < 1e-6f) break;
        axis[0] = x / most; axis[1] = y / most; axis[2] = z / most;
    }
    const float length = axis[0] * axis[0] + axis[1] * axis[1] + axis[2] * axis[2];
    float low = 0, high = 0;
    if (length > 1e-6f) for (const auto& p : rgb) {
        const float t = ((p[0] - mean[0]) * axis[0] + (p[1] - mean[1]) * axis[1] + (p[2] - mean[2]) * axis[2]) / length;
        low = std::min(low, t); high = std::max(high, t);
    }
    float line[2][3];
    for (int c = 0; c < 3; ++c) { line[0][c] = mean[c] + axis[c] * low; line[1][c] = mean[c] + axis[c] * high; }
    Ends best = quantise(line);
    uint8_t index[16];
    int error = place(rgb, best, index);
    // The ends that suit these places best, as long as that helps.
    for (int turn = 0; turn < 2 && error > 24; ++turn) {
        float aa = 0, ab = 0, bb = 0, ax[3] = {}, bx[3] = {};
        for (int p = 0; p < 16; ++p) {
            const float b = WEIGHTS[index[p]] / 64.f, a = 1 - b;
            aa += a * a; ab += a * b; bb += b * b;
            for (int c = 0; c < 3; ++c) { ax[c] += a * rgb[p][c]; bx[c] += b * rgb[p][c]; }
        }
        const float det = aa * bb - ab * ab;
        if (det < 1e-3f) break;
        for (int c = 0; c < 3; ++c) { line[0][c] = (ax[c] * bb - bx[c] * ab) / det; line[1][c] = (bx[c] * aa - ax[c] * ab) / det; }
        const Ends next = quantise(line);
        uint8_t moved[16];
        const int now = place(rgb, next, moved);
        if (now >= error) break;
        error = now; best = next; std::memcpy(index, moved, 16);
    }
    write(best, index, out);
}

inline unsigned hands() { return std::clamp(std::thread::hardware_concurrency() / 2, 1u, 8u); }

template <typename Job> void share(int count, const Job& job) {
    std::atomic<int> next{0};
    auto work = [&] { for (int i; (i = next++) < count;) job(i); };
    std::vector<std::thread> more;
    for (unsigned i = 1; i < std::min(hands(), unsigned(std::max(count, 1))); ++i) more.emplace_back(work);
    work();
    for (auto& thread : more) thread.join();
}

/** Rows of blocks from [rows] rows of pixels. What is missing at the right and bottom repeats the last pixel. */
inline void encode(const uint8_t* rgba, int width, int rows, uint8_t* out) {
    const int across = (width + 3) / 4;
    share((rows + 3) / 4, [&](int by) {
        for (int bx = 0; bx < across; ++bx) {
            uint8_t rgb[16][3];
            for (int p = 0; p < 16; ++p) {
                const int x = std::min(bx * 4 + p % 4, width - 1), y = std::min(by * 4 + p / 4, rows - 1);
                std::memcpy(rgb[p], rgba + (size_t(y) * width + x) * 4, 3);
            }
            block(rgb, out + (size_t(by) * across + bx) * 16);
        }
    });
}

struct Light { // averaging is done on light, not on its code
    uint16_t to[256]; uint8_t from[4097];
    Light() {
        for (int i = 0; i < 256; ++i) { const double v = i / 255.; to[i] = uint16_t(std::lround((v <= .04045 ? v / 12.92 : std::pow((v + .055) / 1.055, 2.4)) * 65535)); }
        for (int i = 0; i <= 4096; ++i) { const double v = i / 4096.; from[i] = uint8_t(std::lround((v <= .0031308 ? v * 12.92 : 1.055 * std::pow(v, 1 / 2.4) - .055) * 255)); }
    }
    uint8_t mean(int a, int b, int c, int d) const {
        const uint32_t sum = uint32_t(to[a]) + to[b] + to[c] + to[d];
        // Near black one step of the table is several of the code: search from there.
        if (sum < 4096) { int v = 0; while (v < 255 && uint32_t(to[v] + to[v + 1]) * 2 <= sum) ++v; return uint8_t(v); }
        return from[(sum + 32) >> 6 > 4096 ? 4096 : (sum + 32) >> 6];
    }
};

/** Half the size. [rows] is even unless these are the picture's last. */
inline void halve(const Light& light, const uint8_t* rgba, int width, int rows, uint8_t* out) {
    const int wide = std::max(1, width / 2), high = std::max(1, rows / 2);
    share((high + 63) / 64, [&](int part) {
        for (int y = part * 64; y < std::min(high, part * 64 + 64); ++y) {
            const uint8_t *a = rgba + size_t(std::min(y * 2, rows - 1)) * width * 4, *b = rgba + size_t(std::min(y * 2 + 1, rows - 1)) * width * 4;
            uint8_t* to = out + size_t(y) * wide * 4;
            for (int x = 0; x < wide; ++x, to += 4) {
                const int l = std::min(x * 2, width - 1) * 4, r = std::min(x * 2 + 1, width - 1) * 4;
                for (int c = 0; c < 3; ++c) to[c] = light.mean(a[l + c], a[r + c], b[l + c], b[r + c]);
                to[3] = 255;
            }
        }
    });
}

inline size_t bytes(int width, int height) { return size_t((width + 3) / 4) * ((height + 3) / 4) * 16; }

inline int levels(int width, int height) { int count = 1; while (width > 1 || height > 1) { width = std::max(1, width / 2); height = std::max(1, height / 2); ++count; } return count; }

/** All levels of a picture that [read] gives from top to bottom, BAND rows at a time: (first row, rows, where to). */
template <typename Read> std::vector<uint8_t> picture(int width, int height, const Read& read) {
    constexpr int BAND = 512;
    static const Light light;
    size_t total = 0;
    const int count = levels(width, height);
    for (int i = 0, w = width, h = height; i < count; ++i, w = std::max(1, w / 2), h = std::max(1, h / 2)) total += bytes(w, h);
    std::vector<uint8_t> out(total);
    const int wide = std::max(1, width / 2), high = std::max(1, height / 2);
    std::vector<uint8_t> band(size_t(width) * BAND * 4), half(size_t(wide) * high * 4), next;
    for (int y = 0; y < height; y += BAND) {
        const int rows = std::min(BAND, height - y);
        read(y, rows, band.data());
        // The room is to show through a cut-out picture, and these blocks have no alpha: the plain one stays.
        uint8_t whole = 255;
        for (size_t i = 3; i < size_t(rows) * width * 4; i += 4) whole &= band[i];
        if (whole != 255) throw std::runtime_error("PHOTO_TRANSPARENT");
        encode(band.data(), width, rows, out.data() + bytes(width, y));
        if (y / 2 < high) halve(light, band.data(), width, rows == 1 || y / 2 + rows / 2 <= high ? rows : (high - y / 2) * 2, half.data() + size_t(y / 2) * wide * 4);
    }
    std::vector<uint8_t>().swap(band);
    size_t at = bytes(width, height);
    for (int i = 1, w = wide, h = high; i < count; ++i) {
        encode(half.data(), w, h, out.data() + at);
        at += bytes(w, h);
        const int w2 = std::max(1, w / 2), h2 = std::max(1, h / 2);
        next.resize(size_t(w2) * h2 * 4);
        halve(light, half.data(), w, h, next.data());
        std::swap(half, next);
        w = w2; h = h2;
    }
    return out;
}
}
