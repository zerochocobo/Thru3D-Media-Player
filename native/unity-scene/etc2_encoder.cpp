#include "etc2_encoder.h"

#include <algorithm>
#include <climits>
#include <cmath>
#include <cstring>
#include <thread>
#include <vector>

namespace {

const int kModifiers[8][2] = {{2, 8}, {5, 17}, {9, 29}, {13, 42}, {18, 60}, {24, 80}, {33, 106}, {47, 183}};
const int kAlphaTables[16][8] = {
    {-3, -6, -9, -15, 2, 5, 8, 14}, {-3, -7, -10, -13, 2, 6, 9, 12}, {-2, -5, -8, -13, 1, 4, 7, 12}, {-2, -4, -6, -13, 1, 3, 5, 12},
    {-3, -6, -8, -12, 2, 5, 7, 11}, {-3, -7, -9, -11, 2, 6, 8, 10}, {-4, -7, -8, -11, 3, 6, 7, 10}, {-3, -5, -8, -11, 2, 4, 7, 10},
    {-2, -6, -8, -10, 1, 5, 7, 9},  {-2, -5, -8, -10, 1, 4, 7, 9},  {-2, -4, -8, -10, 1, 3, 7, 9},  {-2, -5, -7, -10, 1, 4, 6, 9},
    {-3, -4, -7, -10, 2, 3, 6, 9},  {-1, -2, -3, -10, 0, 1, 2, 9},  {-4, -6, -8, -9, 3, 5, 7, 8},   {-3, -5, -7, -9, 2, 4, 6, 8}};

inline int clamp255(int value) { return value < 0 ? 0 : value > 255 ? 255 : value; }

// Pixels of a block arrive column-major (index = x * 4 + y), the order the format numbers them.
struct Block { uint8_t rgba[16][4]; };

struct Half {
    int base[3];        // expanded 8-bit base colour
    int table = 0;
    uint8_t index[8];   // per pixel: bit1 = negative, bit0 = large
    long error = 0;
};

// Best modifier table and per-pixel choices for the eight pixels of one half block.
void fit_half(const Block& block, const int* pixels, Half& half) {
    half.error = LONG_MAX;
    for (int table = 0; table < 8; table++) {
        long total = 0;
        uint8_t choice[8];
        for (int p = 0; p < 8 && total < half.error; p++) {
            const uint8_t* colour = block.rgba[pixels[p]];
            long best = LONG_MAX;
            for (int m = 0; m < 4; m++) {
                int delta = kModifiers[table][m & 1] * ((m & 2) ? -1 : 1);
                long error = 0;
                for (int c = 0; c < 3; c++) {
                    int difference = clamp255(half.base[c] + delta) - colour[c];
                    error += difference * difference;
                }
                if (error < best) { best = error; choice[p] = uint8_t(m); }
            }
            total += best;
        }
        if (total < half.error) {
            half.error = total;
            half.table = table;
            std::memcpy(half.index, choice, 8);
        }
    }
}

inline int extend6(int value) { return value << 2 | value >> 4; }
inline int extend7(int value) { return value << 1 | value >> 6; }
inline int signed3(int bits) { return bits >= 4 ? bits - 8 : bits; }

// Planar mode: three corner colours (6/7/6 bits) blended across the block. Smooth shading and
// dark flat areas need it: ETC1's 5-bit base colours show there as patches of shifted hue.
// `limit` is the error to beat; LONG_MAX back, and nothing written, once that is out of reach.
long encode_planar(const Block& block, uint8_t* out, long limit) {
    const int bits[3] = {6, 7, 6};
    int corner[3][3];   // [origin, horizontal, vertical][channel], quantised
    // Most blocks of a photo have edges no plane follows: the least error of any plane, less what rounding
    // could take off it, tells so without the search below.
    double least = 0;
    for (int c = 0; c < 3; c++) {
        int sum = 0, squares = 0, across = 0, down = 0;
        for (int i = 0; i < 16; i++) {
            const int value = block.rgba[i][c];
            sum += value; squares += value * value;
            across += (2 * (i >> 2) - 3) * value; down += (2 * (i & 3) - 3) * value;
        }
        const double residual = squares - sum * double(sum) / 16 - (across * double(across) + down * double(down)) / 80;
        if (residual > 16) least += residual - 4 * std::sqrt(residual);
    }
    if (least >= double(limit)) return LONG_MAX;
    long total = 0;
    for (int c = 0; c < 3; c++) {
        // Least-squares plane a + b x + d y over the 4x4 grid; the corners sit at x or y = 4.
        double mean = 0, slope_x = 0, slope_y = 0;
        for (int i = 0; i < 16; i++) {
            double value = block.rgba[i][c];
            mean += value;
            slope_x += ((i >> 2) - 1.5) * value;
            slope_y += ((i & 3) - 1.5) * value;
        }
        mean /= 16; slope_x /= 20; slope_y /= 20;
        double origin = mean - 1.5 * slope_x - 1.5 * slope_y;
        const double ideal[3] = {origin, origin + 4 * slope_x, origin + 4 * slope_y};
        int top = (1 << bits[c]) - 1, guess[3];
        for (int k = 0; k < 3; k++)
            guess[k] = std::min(top, std::max(0, int(ideal[k] * top / 255.0 + 0.5)));
        // Rounding each corner on its own is not the best fit once clamping enters: try neighbours.
        long best = LONG_MAX;
        for (int o = std::max(0, guess[0] - 1); o <= std::min(top, guess[0] + 1); o++)
            for (int h = std::max(0, guess[1] - 1); h <= std::min(top, guess[1] + 1); h++)
                for (int v = std::max(0, guess[2] - 1); v <= std::min(top, guess[2] + 1); v++) {
                    int eo = bits[c] == 7 ? extend7(o) : extend6(o);
                    int eh = bits[c] == 7 ? extend7(h) : extend6(h);
                    int ev = bits[c] == 7 ? extend7(v) : extend6(v);
                    long error = 0;
                    for (int i = 0; i < 16 && error < best; i++) {
                        int x = i >> 2, y = i & 3;
                        int difference = clamp255((x * (eh - eo) + y * (ev - eo) + 4 * eo + 2) >> 2) - block.rgba[i][c];
                        error += difference * difference;
                    }
                    if (error < best) { best = error; corner[0][c] = o; corner[1][c] = h; corner[2][c] = v; }
                }
        total += best;
        if (total >= limit) return LONG_MAX;
    }
    const int ro = corner[0][0], go = corner[0][1], bo = corner[0][2];
    const int rh = corner[1][0], gh = corner[1][1], bh = corner[1][2];
    const int rv = corner[2][0], gv = corner[2][1], bv = corner[2][2];
    // The layout reuses differential mode's fields: red and green must stay in range, blue must
    // overflow, so the spare bits are set to steer the decoder.
    out[0] = uint8_t(ro << 1 | go >> 6);
    if ((out[0] >> 3) + signed3(out[0] & 7) < 0) out[0] |= 0x80;
    out[1] = uint8_t((go & 0x3f) << 1 | bo >> 5);
    if ((out[1] >> 3) + signed3(out[1] & 7) < 0) out[1] |= 0x80;
    int high = (bo >> 3) & 3, low = (bo >> 1) & 3;
    out[2] = uint8_t(high << 3 | low | (high + low < 4 ? 0x04 : 0xe0));
    out[3] = uint8_t((bo & 1) << 7 | (rh >> 1) << 2 | 0x02 | (rh & 1));
    out[4] = uint8_t(gh << 1 | bh >> 5);
    out[5] = uint8_t((bh & 0x1f) << 3 | rv >> 3);
    out[6] = uint8_t((rv & 7) << 5 | gv >> 2);
    out[7] = uint8_t((gv & 3) << 6 | bv);
    return total;
}

void encode_colour(const Block& block, uint8_t* out) {
    long best_error = LONG_MAX;
    uint8_t best[8] = {};
    for (int flip = 0; flip < 2; flip++) {
        int pixels[2][8];
        int count[2] = {0, 0};
        for (int i = 0; i < 16; i++) {
            int x = i >> 2, y = i & 3;
            int side = flip ? (y >= 2) : (x >= 2);
            pixels[side][count[side]++] = i;
        }
        int sum[2][3] = {};
        for (int side = 0; side < 2; side++)
            for (int p = 0; p < 8; p++)
                for (int c = 0; c < 3; c++) sum[side][c] += block.rgba[pixels[side][p]][c];
        // Differential when the two halves are close enough for 5 bits + a 3-bit step.
        int five[2][3], four[2][3];
        bool differential = true;
        for (int side = 0; side < 2; side++)
            for (int c = 0; c < 3; c++) {
                int average = (sum[side][c] + 4) / 8;
                five[side][c] = (average * 31 + 127) / 255;
                four[side][c] = (average * 15 + 127) / 255;
            }
        for (int c = 0; c < 3; c++) {
            int step = five[1][c] - five[0][c];
            if (step < -4 || step > 3) differential = false;
        }
        Half half[2];
        for (int side = 0; side < 2; side++) {
            for (int c = 0; c < 3; c++)
                half[side].base[c] = differential ? (five[side][c] << 3 | five[side][c] >> 2) : four[side][c] * 17;
            fit_half(block, pixels[side], half[side]);
        }
        long error = half[0].error + half[1].error;
        if (error >= best_error) continue;
        best_error = error;
        uint8_t bytes[8] = {};
        for (int c = 0; c < 3; c++)
            bytes[c] = differential ? uint8_t(five[0][c] << 3 | ((five[1][c] - five[0][c]) & 7)) : uint8_t(four[0][c] << 4 | four[1][c]);
        bytes[3] = uint8_t(half[0].table << 5 | half[1].table << 2 | (differential ? 2 : 0) | flip);
        uint32_t bits = 0;
        for (int side = 0; side < 2; side++)
            for (int p = 0; p < 8; p++) {
                int pixel = pixels[side][p], choice = half[side].index[p];
                if (choice & 2) bits |= 1u << (16 + pixel);
                if (choice & 1) bits |= 1u << pixel;
            }
        bytes[4] = uint8_t(bits >> 24); bytes[5] = uint8_t(bits >> 16); bytes[6] = uint8_t(bits >> 8); bytes[7] = uint8_t(bits);
        std::memcpy(best, bytes, 8);
    }
    uint8_t planar[8];
    if (encode_planar(block, planar, best_error) < best_error) std::memcpy(best, planar, 8);
    std::memcpy(out, best, 8);
}

// One channel as an EAC block. The 8-bit form (ETC2 RGBA8's alpha) and the unsigned 11-bit one
// (R11 / RG11) share their bits: the latter decodes to the same value times eight plus four.
void encode_channel(const Block& block, int channel, uint8_t* out) {
    int low = 255, high = 0;
    for (const auto& pixel : block.rgba) { low = std::min<int>(low, pixel[channel]); high = std::max<int>(high, pixel[channel]); }
    int best_base = low, best_multiplier = 1, best_table = 13;
    uint8_t best_index[16];
    std::memset(best_index, 4, 16);   // table 13, entry 4 is +0: an exact flat block
    if (low != high) {
        long best_error = LONG_MAX;
        int base = (low + high + 1) / 2;
        for (int table = 0; table < 16; table++) {
            int span = kAlphaTables[table][7] - kAlphaTables[table][3];
            int centre = (high - low + span / 2) / span;
            for (int multiplier = std::max(1, centre - 1); multiplier <= std::min(15, centre + 1); multiplier++) {
                long total = 0;
                uint8_t index[16];
                for (int p = 0; p < 16 && total < best_error; p++) {
                    long best = LONG_MAX;
                    for (int i = 0; i < 8; i++) {
                        int difference = clamp255(base + kAlphaTables[table][i] * multiplier) - block.rgba[p][channel];
                        if (long(difference) * difference < best) { best = long(difference) * difference; index[p] = uint8_t(i); }
                    }
                    total += best;
                }
                if (total < best_error) {
                    best_error = total; best_base = base; best_multiplier = multiplier; best_table = table;
                    std::memcpy(best_index, index, 16);
                }
            }
        }
    }
    out[0] = uint8_t(best_base);
    out[1] = uint8_t(best_multiplier << 4 | best_table);
    uint64_t bits = 0;
    for (int p = 0; p < 16; p++) bits = bits << 3 | best_index[p];
    for (int i = 0; i < 6; i++) out[2 + i] = uint8_t(bits >> (40 - 8 * i));
}

void encode_rows(const uint8_t* rgba, size_t stride, int width, int height, int alpha, uint8_t* out, int first_row, int last_row) {
    int columns = (width + 3) / 4;
    size_t block_bytes = alpha ? 16 : 8;
    for (int by = first_row; by < last_row; by++)
        for (int bx = 0; bx < columns; bx++) {
            Block block;
            for (int x = 0; x < 4; x++)
                for (int y = 0; y < 4; y++) {
                    // Edge blocks of odd sizes repeat the last row and column.
                    int sx = std::min(bx * 4 + x, width - 1), sy = std::min(by * 4 + y, height - 1);
                    std::memcpy(block.rgba[x * 4 + y], rgba + size_t(sy) * stride + size_t(sx) * 4, 4);
                }
            uint8_t* at = out + (size_t(by) * size_t(columns) + size_t(bx)) * block_bytes;
            if (alpha == THRU3D_ETC2_NORMAL) {
                encode_channel(block, 0, at);
                encode_channel(block, 1, at + 8);
                continue;
            }
            if (alpha) { encode_channel(block, 3, at); at += 8; }
            encode_colour(block, at);
        }
}

void encode_level(const uint8_t* rgba, size_t stride, int width, int height, int alpha, uint8_t* out, int threads) {
    int rows = (height + 3) / 4;
    int workers = std::max(1, std::min(threads, rows / 8));
    if (workers == 1) { encode_rows(rgba, stride, width, height, alpha, out, 0, rows); return; }
    std::vector<std::thread> pool;
    for (int w = 0; w < workers; w++)
        pool.emplace_back(encode_rows, rgba, stride, width, height, alpha, out, rows * w / workers, rows * (w + 1) / workers);
    for (std::thread& worker : pool) worker.join();
}

// sRGB code to 16-bit linear light and back to the nearest code.
struct Light {
    uint16_t linear[256];
    uint8_t code[65536];
    Light() {
        for (int i = 0; i < 256; i++) {
            double c = i / 255.0;
            linear[i] = uint16_t((c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4)) * 65535 + 0.5);
        }
        for (int i = 0; i < 65536; i++) {
            double l = i / 65535.0;
            code[i] = uint8_t((l <= 0.0031308 ? l * 12.92 : 1.055 * std::pow(l, 1 / 2.4) - 0.055) * 255 + 0.5);
        }
    }
};

// Half the size: the mean light of each 2x2 pixels. An odd last row or column is left out, as levels round down.
void halve(const uint8_t* rgba, size_t stride, int width, int height, uint8_t* out) {
    static const Light light;
    for (int y = 0; y < height / 2; y++) {
        const uint8_t* a = rgba + size_t(y) * 2 * stride;
        const uint8_t* b = a + stride;
        for (int x = 0; x < width / 2; x++, a += 8, b += 8, out += 4) {
            for (int c = 0; c < 3; c++)
                out[c] = light.code[(uint32_t(light.linear[a[c]]) + light.linear[a[c + 4]] + light.linear[b[c]] + light.linear[b[c + 4]] + 2) >> 2];
            out[3] = 255;
        }
    }
}

bool usable(int width, int height) { return width > 0 && height > 0 && width <= 16384 && height <= 16384; }

}  // namespace

size_t thru3d_etc2_level_size(int width, int height, int alpha) {
    if (!usable(width, height)) return 0;
    return size_t((width + 3) / 4) * size_t((height + 3) / 4) * (alpha ? 16 : 8);
}

size_t thru3d_etc2_chain_size(int width, int height, int alpha) {
    if (!usable(width, height)) return 0;
    size_t total = 0;
    for (;;) {
        total += thru3d_etc2_level_size(width, height, alpha);
        if (width == 1 && height == 1) return total;
        width = std::max(width / 2, 1); height = std::max(height / 2, 1);
    }
}

size_t thru3d_rgba_chain_size(int width, int height) {
    if (!usable(width, height)) return 0;
    size_t total = 0;
    for (;;) {
        total += size_t(width) * size_t(height) * 4;
        if (width == 1 && height == 1) return total;
        width = std::max(width / 2, 1); height = std::max(height / 2, 1);
    }
}

int thru3d_etc2_encode(const uint8_t* rgba, size_t rgba_size, int width, int height, int alpha, int chain,
                       uint8_t* out, size_t out_size, int threads) {
    if (!rgba || !out || !usable(width, height)) return 1;
    size_t need_in = chain ? thru3d_rgba_chain_size(width, height) : size_t(width) * size_t(height) * 4;
    size_t need_out = chain ? thru3d_etc2_chain_size(width, height, alpha) : thru3d_etc2_level_size(width, height, alpha);
    if (rgba_size < need_in || out_size < need_out) return 1;
    try {
        for (;;) {
            encode_level(rgba, size_t(width) * 4, width, height, alpha, out, std::max(threads, 1));
            if (!chain || (width == 1 && height == 1)) return 0;
            rgba += size_t(width) * size_t(height) * 4;
            out += thru3d_etc2_level_size(width, height, alpha);
            width = std::max(width / 2, 1); height = std::max(height / 2, 1);
        }
    } catch (...) {
        return 1;   // thread creation failed
    }
}

int thru3d_etc2_band_levels(int width, int height) {
    if (!usable(width, height)) return 0;
    int levels = 1;
    while (levels < THRU3D_ETC2_BAND_LEVELS && std::min(width, height) >> levels >= 4) levels++;
    return levels;
}

size_t thru3d_etc2_levels_size(int width, int height, int levels) {
    if (levels < 1 || levels > thru3d_etc2_band_levels(width, height)) return 0;
    size_t total = 0;
    for (int level = 0; level < levels; level++) total += thru3d_etc2_level_size(width >> level, height >> level, 0);
    return total;
}

int thru3d_etc2_encode_band(const uint8_t* rgba, size_t stride, int width, int height, int y, int rows, int levels,
                            uint8_t* out, size_t out_size, int threads) {
    const size_t need = thru3d_etc2_levels_size(width, height, levels);
    if (!rgba || !out || need == 0 || out_size < need || stride < size_t(width) * 4) return 1;
    if (y < 0 || rows < 1 || rows > height - y || y % THRU3D_ETC2_BAND || (rows % THRU3D_ETC2_BAND && y + rows != height)) return 1;
    try {
        std::vector<uint8_t> held, next;
        for (int level = 0;; level++) {
            const int w = width >> level, h = height >> level;
            // The band starts on a whole block at every level, so bands never share one.
            encode_level(rgba, stride, w, rows, 0, out + thru3d_etc2_level_size(w, std::max(y >> level, 1), 0) * (y ? 1 : 0), std::max(threads, 1));
            out += thru3d_etc2_level_size(w, h, 0);
            if (level + 1 == levels || rows / 2 == 0) return 0;
            next.resize(size_t(w / 2) * size_t(rows / 2) * 4);
            const int workers = std::max(1, std::min(threads, rows / 32)), lines = rows / 2;
            std::vector<std::thread> pool;
            for (int k = 0; k < workers; k++) {
                const int from = lines * k / workers, count = lines * (k + 1) / workers - from;
                pool.emplace_back(halve, rgba + size_t(from) * 2 * stride, stride, w, count * 2, next.data() + size_t(from) * size_t(w / 2) * 4);
            }
            for (std::thread& worker : pool) worker.join();
            held.swap(next);
            rgba = held.data(); stride = size_t(w / 2) * 4; rows /= 2;
        }
    } catch (...) {
        return 1;   // memory or a thread could not be had
    }
}
