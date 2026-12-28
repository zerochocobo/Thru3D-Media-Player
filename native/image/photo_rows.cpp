#include "photo_rows.h"
#include <zlib.h>
#include <algorithm>
#include <array>
#include <climits>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <thread>
#ifdef __ARM_NEON
#include <arm_neon.h>
#endif
namespace thru::image {
namespace {
uint32_t be32(const uint8_t* p) { return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3]; }
constexpr uint32_t tag(const char (&name)[5]) {
    return uint32_t(uint8_t(name[0])) << 24 | uint32_t(uint8_t(name[1])) << 16 | uint32_t(uint8_t(name[2])) << 8 | uint8_t(name[3]);
}

// PNG's own row filters, undone in place. `up` is the row above, zeros for the first.
uint8_t paeth(int a, int b, int c) {
    const int pa = std::abs(b - c), pb = std::abs(a - c), pc = std::abs(a + b - 2 * c);
    return uint8_t(pa <= pb && pa <= pc ? a : pb <= pc ? b : c);
}
void undo_paeth(uint8_t* row, const uint8_t* up, size_t size, size_t bpp) {
    size_t at = 0;
    for (; at < bpp && at < size; at++) row[at] = uint8_t(row[at] + up[at]);
#ifdef __ARM_NEON
    // A photo is mostly this filter: whole pixels at once, short of the last one (four bytes are read).
    if ((bpp == 3 || bpp == 4) && size > 2 * bpp) {
        const auto load = [](const uint8_t* p) { uint32_t v; std::memcpy(&v, p, 4); return vcreate_u8(v); };
        const auto wide = [](uint8x8_t v) { return vget_low_s16(vreinterpretq_s16_u16(vmovl_u8(v))); };
        uint8x8_t left = load(row);
        int16x4_t a = wide(left), c = wide(load(up));
        for (; at + 4 <= size; at += bpp) {
            const uint8x8_t up8 = load(up + at);
            const int16x4_t b = wide(up8), bc = vsub_s16(b, c), ac = vsub_s16(a, c);
            const int16x4_t pa = vabs_s16(bc), pb = vabs_s16(ac), pc = vabs_s16(vadd_s16(bc, ac));
            const uint16x4_t first = vand_u16(vcle_s16(pa, pb), vcle_s16(pa, pc));
            const int16x4_t guess = vbsl_s16(first, a, vbsl_s16(vcle_s16(pb, pc), b, c));
            const uint8x8_t made = vadd_u8(load(row + at), vmovn_u16(vreinterpretq_u16_s16(vcombine_s16(guess, guess))));
            const uint32_t value = vget_lane_u32(vreinterpret_u32_u8(made), 0);
            std::memcpy(row + at, &value, bpp == 3 ? 3 : 4);
            a = wide(made); c = b;
        }
    }
#endif
    for (; at < size; at++) row[at] = uint8_t(row[at] + paeth(row[at - bpp], up[at], up[at - bpp]));
}
bool undo(int filter, uint8_t* row, const uint8_t* up, size_t size, size_t bpp) {
    switch (filter) {
        case 0: return true;
        case 1: for (size_t at = bpp; at < size; at++) row[at] = uint8_t(row[at] + row[at - bpp]); return true;
        case 2: for (size_t at = 0; at < size; at++) row[at] = uint8_t(row[at] + up[at]); return true;
        case 3:
            for (size_t at = 0; at < std::min(bpp, size); at++) row[at] = uint8_t(row[at] + up[at] / 2);
            for (size_t at = bpp; at < size; at++) row[at] = uint8_t(row[at] + (row[at - bpp] + up[at]) / 2);
            return true;
        case 4: undo_paeth(row, up, size, bpp); return true;
        default: return false;
    }
}
}

struct PngRows::State {
    static constexpr int BLOCK_ROWS = 64, BLOCKS = 8;
    std::FILE* file = nullptr;
    int width = 0, height = 0, depth = 0, channels = 0;
    size_t row_bytes = 0, bpp = 0;
    std::vector<uint8_t> icc;
    uint32_t left = 0;      // of the current IDAT chunk
    bool ended = false;     // no IDAT follows
    // Unpacking is most of the work and cannot be divided: a thread of its own stays some rows ahead.
    std::array<std::vector<uint8_t>, BLOCKS> blocks;
    int filled = 0, used = 0; // blocks so far
    bool failed = false, stop = false;
    std::mutex lock;
    std::condition_variable turn;
    std::thread unpacker;
    std::vector<uint8_t> above;
    int row = 0;

    ~State() {
        { std::lock_guard<std::mutex> hold(lock); stop = true; }
        turn.notify_all();
        if (unpacker.joinable()) unpacker.join();
        if (file) std::fclose(file);
    }
    bool take(void* out, size_t size) { return std::fread(out, 1, size, file) == size; }
    // Everything before the first IDAT. False: not a picture for this reader.
    bool head() {
        uint8_t bytes[25];
        static constexpr uint8_t signature[8] = {137, 80, 78, 71, 13, 10, 26, 10};
        if (!take(bytes, 8) || std::memcmp(bytes, signature, 8) || !take(bytes, 25) || be32(bytes) != 13 || be32(bytes + 4) != tag("IHDR")) return false;
        const uint32_t w = be32(bytes + 8), h = be32(bytes + 12);
        depth = bytes[16];
        const int color = bytes[17];
        if (w < 1 || h < 1 || w > 65535 || h > 65535 || (depth != 8 && depth != 16) || bytes[18] || bytes[19] || bytes[20]) return false;
        channels = color == 0 ? 1 : color == 2 ? 3 : color == 4 ? 2 : color == 6 ? 4 : 0;
        if (!channels) return false;
        width = int(w); height = int(h);
        bpp = size_t(channels) * size_t(depth / 8); row_bytes = bpp * w;
        bool srgb = false, odd_gamma = false, odd_primaries = false;
        for (;;) {
            if (!take(bytes, 8)) return false;
            const uint32_t size = be32(bytes), name = be32(bytes + 4);
            if (name == tag("IDAT")) { left = size; break; }
            if (size > INT32_MAX || name == tag("IEND") || name == tag("tRNS") || name == tag("acTL") || name == tag("cICP")) return false;
            const bool known = name == tag("iCCP") || name == tag("gAMA") || name == tag("cHRM");
            if (known && size <= 4 * 1024 * 1024) {
                std::vector<uint8_t> data(size);
                if (!take(data.data(), size)) return false;
                if (name == tag("gAMA")) odd_gamma = size != 4 || std::abs(int(be32(data.data())) - 45455) > 100;
                else if (name == tag("cHRM")) {
                    static constexpr int primaries[8] = {31270, 32900, 64000, 33000, 30000, 60000, 15000, 6000};
                    odd_primaries = size != 32;
                    for (size_t i = 0; i < 8 && !odd_primaries; i++) odd_primaries = std::abs(int(be32(data.data() + i * 4)) - primaries[i]) > 100;
                } else {
                    const auto end = std::find(data.begin(), data.end(), uint8_t(0));
                    if (data.end() - end < 3) return false;
                    const auto from = size_t(end - data.begin()) + 2;
                    for (uLongf room = 64 * 1024;; room *= 4) {
                        if (room > 4 * 1024 * 1024) return false;
                        icc.resize(room);
                        const int result = uncompress(icc.data(), &room, data.data() + from, uLong(size - from));
                        if (result == Z_OK) { icc.resize(room); break; }
                        if (result != Z_BUF_ERROR) return false;
                        room = uLongf(icc.size());
                    }
                }
            } else {
                if (known) return false;
                srgb = srgb || name == tag("sRGB");
                if (std::fseek(file, long(size), SEEK_CUR)) return false;
            }
            if (std::fseek(file, 4, SEEK_CUR)) return false;
        }
        return srgb || !icc.empty() || !(odd_gamma || odd_primaries);
    }
    size_t compressed(uint8_t* out, size_t size) {
        while (!left && !ended) {
            uint8_t next[12];
            if (!take(next, 12) || be32(next + 8) != tag("IDAT")) { ended = true; return 0; }
            left = be32(next + 4);
        }
        const size_t got = ended ? 0 : std::fread(out, 1, std::min<size_t>(size, left), file);
        left -= uint32_t(got);
        return got;
    }
    void unpack() {
        z_stream stream = {};
        bool good = inflateInit(&stream) == Z_OK;
        const bool open = good;
        std::vector<uint8_t> input(256 * 1024);
        for (int from = 0; good && from < height; from += BLOCK_ROWS) {
            std::vector<uint8_t>* block;
            {
                std::unique_lock<std::mutex> hold(lock);
                turn.wait(hold, [&] { return stop || filled - used < BLOCKS; });
                if (stop) break;
                block = &blocks[size_t(filled % BLOCKS)];
            }
            const size_t size = (row_bytes + 1) * size_t(std::min(BLOCK_ROWS, height - from));
            block->resize(size);
            size_t made = 0;
            while (good && made < size) {
                if (!stream.avail_in) {
                    stream.avail_in = uInt(compressed(input.data(), input.size()));
                    stream.next_in = input.data();
                    if (!stream.avail_in) { good = false; break; }
                }
                const size_t room = std::min<size_t>(size - made, 1u << 30);
                stream.next_out = block->data() + made; stream.avail_out = uInt(room);
                const int result = inflate(&stream, Z_NO_FLUSH);
                made += room - stream.avail_out;
                good = result == Z_OK || (result == Z_STREAM_END && made == size);
            }
            std::lock_guard<std::mutex> hold(lock);
            if (good) filled++;
            turn.notify_all();
        }
        if (open) inflateEnd(&stream);
        std::lock_guard<std::mutex> hold(lock);
        failed = failed || !good;
        turn.notify_all();
    }
    void convert(const uint8_t* in, uint8_t* out) const {
        if (depth == 16) {
            const auto part = [&](size_t at) { return uint8_t(((uint32_t(in[at * 2]) << 8 | in[at * 2 + 1]) * 255u + 32895u) >> 16); };
            for (size_t x = 0; x < size_t(width); x++, out += 4) {
                const size_t at = x * size_t(channels);
                const bool gray = channels < 3;
                out[0] = part(at); out[1] = gray ? out[0] : part(at + 1); out[2] = gray ? out[0] : part(at + 2);
                out[3] = channels == 2 ? part(at + 1) : channels == 4 ? part(at + 3) : 255;
            }
            return;
        }
        if (channels == 4) { std::memcpy(out, in, row_bytes); return; }
        int x = 0;
#ifdef __ARM_NEON
        if (channels == 3) for (; x + 16 <= width; x += 16) {
            const uint8x16x3_t p = vld3q_u8(in + size_t(x) * 3);
            uint8x16x4_t q;
            q.val[0] = p.val[0]; q.val[1] = p.val[1]; q.val[2] = p.val[2]; q.val[3] = vdupq_n_u8(255);
            vst4q_u8(out + size_t(x) * 4, q);
        }
#endif
        for (; x < width; x++) {
            const uint8_t* p = in + size_t(x) * size_t(channels);
            uint8_t* q = out + size_t(x) * 4;
            q[0] = p[0]; q[1] = channels == 3 ? p[1] : p[0]; q[2] = channels == 3 ? p[2] : p[0]; q[3] = channels == 2 ? p[1] : 255;
        }
    }
    bool read(uint8_t* rgba, size_t stride, int rows) {
        if (rows < 0 || rows > height - row || stride < size_t(width) * 4) return false;
        if (above.empty()) above.assign(row_bytes, 0);
        for (; rows > 0; rows--, row++, rgba += stride) {
            const int block = row / BLOCK_ROWS, line = row % BLOCK_ROWS;
            if (!line) {
                std::unique_lock<std::mutex> hold(lock);
                turn.wait(hold, [&] { return filled > block || failed; });
                if (filled <= block) return false;
            }
            std::vector<uint8_t>& held = blocks[size_t(block % BLOCKS)];
            uint8_t* packed = held.data() + size_t(line) * (row_bytes + 1);
            const uint8_t* up = line ? packed - row_bytes : above.data();
            if (!undo(packed[0], packed + 1, up, row_bytes, bpp)) return false;
            convert(packed + 1, rgba);
            if (line + 1 == BLOCK_ROWS || row + 1 == height) {
                std::memcpy(above.data(), packed + 1, row_bytes);
                std::lock_guard<std::mutex> hold(lock);
                used++;
                turn.notify_all();
            }
        }
        return true;
    }
};

PngRows::PngRows(std::unique_ptr<State> state) : state_(std::move(state)) {}
PngRows::~PngRows() = default;
std::unique_ptr<PngRows> PngRows::open(const std::string& path) {
    auto state = std::make_unique<State>();
    state->file = std::fopen(path.c_str(), "rb");
    if (!state->file || !state->head()) return nullptr;
    State* running = state.get();
    state->unpacker = std::thread([running] {
        try { running->unpack(); }
        catch (...) { std::lock_guard<std::mutex> hold(running->lock); running->failed = true; running->turn.notify_all(); }
    });
    return std::unique_ptr<PngRows>(new PngRows(std::move(state)));
}
int PngRows::width() const { return state_->width; }
int PngRows::height() const { return state_->height; }
bool PngRows::alpha() const { return state_->channels % 2 == 0; }
const std::vector<uint8_t>& PngRows::profile() const { return state_->icc; }
bool PngRows::read(uint8_t* rgba, size_t stride, int rows) { return state_->read(rgba, stride, rows); }

Shrinker::Shrinker(int source_width, int source_height, int width, int height, bool alpha)
    : sw_(source_width), sh_(source_height), w_(std::clamp(width, 1, std::max(1, source_width))), h_(std::clamp(height, 1, std::max(1, source_height))), alpha_(alpha) {
    taps_.resize(size_t(w_)); row_.resize(size_t(w_) * 4); sum_.assign(size_t(w_) * 4, 0);
    for (int x = 0; x < w_; x++) {
        const int64_t start = int64_t(x) * sw_, end = start + sw_;
        Tap& tap = taps_[size_t(x)];
        tap.from = int(start / w_); tap.count = int((end + w_ - 1) / w_) - tap.from; tap.first = int(weights_.size());
        int before = 0;
        for (int i = 0; i < tap.count; i++) {
            const int64_t covered = std::min((int64_t(tap.from) + i + 1) * w_, end) - start;
            const int upto = int((covered * 512 + sw_) / (2 * int64_t(sw_)));
            weights_.push_back(uint16_t(upto - before)); before = upto; // 256 in all
        }
    }
}
void Shrinker::across(const uint8_t* rgba) {
    for (int x = 0; x < w_; x++) {
        const Tap& tap = taps_[size_t(x)];
        const uint8_t* p = rgba + size_t(tap.from) * 4;
        const uint16_t* weight = weights_.data() + tap.first;
        uint16_t* out = row_.data() + size_t(x) * 4;
        if (alpha_) {
            uint32_t sums[4] = {};
            for (int i = 0; i < tap.count; i++, p += 4) {
                for (int c = 0; c < 3; c++) sums[c] += (uint32_t(p[c]) * p[3] + 127) / 255 * weight[i];
                sums[3] += uint32_t(p[3]) * weight[i];
            }
            for (int c = 0; c < 4; c++) out[c] = uint16_t(sums[c]);
            continue;
        }
#ifdef __ARM_NEON
        uint16x4_t sums = vdup_n_u16(0);
        for (int i = 0; i < tap.count; i++, p += 4) {
            uint32_t pixel; std::memcpy(&pixel, p, 4);
            sums = vmla_n_u16(sums, vget_low_u16(vmovl_u8(vcreate_u8(pixel))), weight[i]);
        }
        vst1_u16(out, sums);
#else
        uint32_t sums[3] = {};
        for (int i = 0; i < tap.count; i++, p += 4) for (int c = 0; c < 3; c++) sums[c] += uint32_t(p[c]) * weight[i];
        for (int c = 0; c < 3; c++) out[c] = uint16_t(sums[c]);
        out[3] = 255 * 256;
#endif
    }
}
int Shrinker::feed(const uint8_t* rgba, size_t stride, int rows, uint8_t* out, size_t out_size) {
    int count = 0;
    const size_t line = size_t(w_) * 4;
    for (; rows > 0 && source_ < sh_; rows--, rgba += stride, source_++) {
        across(rgba);
        const int64_t top = int64_t(source_) * h_, bottom = top + h_;
        while (made_ < h_) {
            const int64_t start = int64_t(made_) * sh_, end = start + sh_;
            const auto upto = [&](int64_t at) { return uint32_t(((at - start) * 512 + sh_) / (2 * int64_t(sh_))); };
            const uint32_t weight = upto(std::min(bottom, end)) - upto(std::max(top, start));
            const uint16_t* from = row_.data();
            uint32_t* to = sum_.data();
            for (size_t i = 0; i < line; i++) to[i] += uint32_t(from[i]) * weight;
            if (bottom < end) break;
            if (size_t(count + 1) * line > out_size) return -1;
            uint8_t* made = out + size_t(count) * line;
            if (!alpha_) for (size_t i = 0; i < line; i++) made[i] = uint8_t((to[i] + 32768) >> 16);
            else for (size_t i = 0; i < line; i += 4) {
                const uint64_t a = to[i + 3];
                for (size_t c = 0; c < 3; c++) made[i + c] = a ? uint8_t(std::min<uint64_t>(255, (uint64_t(to[i + c]) * 255 + a / 2) / a)) : 0;
                made[i + 3] = uint8_t((a + 32768) >> 16);
            }
            std::fill(sum_.begin(), sum_.end(), 0u);
            count++; made_++;
            if (bottom == end) break;
        }
    }
    return count;
}

namespace {
constexpr double PI = 3.14159265358979323846;
// Angle over its sine by the angle's cosine: how much further out the lens draws a direction than a sphere seen flat.
constexpr int STRETCH_STEPS = 4096;
constexpr float STRETCH_FROM = -0.52f;
const std::array<float, STRETCH_STEPS + 2>& stretch_table() {
    static const auto table = [] {
        std::array<float, STRETCH_STEPS + 2> made;
        for (int i = 0; i < STRETCH_STEPS + 2; i++) {
            const double c = double(STRETCH_FROM) + (1.0 - double(STRETCH_FROM)) * i / STRETCH_STEPS;
            made[size_t(i)] = float(c > 0.99999 ? 1 + (1 - c) / 3 : std::acos(c) / std::sqrt(1 - c * c));
        }
        return made;
    }();
    return table;
}
float stretch(float cosine) {
    const auto& table = stretch_table();
    const float at = std::clamp((cosine - STRETCH_FROM) * (STRETCH_STEPS / (1.0f - STRETCH_FROM)), 0.0f, float(STRETCH_STEPS));
    const int i = int(at);
    return table[size_t(i)] + (table[size_t(i) + 1] - table[size_t(i)]) * (at - float(i));
}
// Catmull-Rom over four pixels at 1/256 pixel, 2048 in all.
const std::array<std::array<int16_t, 4>, 256>& cubic_table() {
    static const auto table = [] {
        std::array<std::array<int16_t, 4>, 256> made;
        for (int i = 0; i < 256; i++) {
            const double t = i / 256.0;
            const double w[4] = {(-t + 2 * t * t - t * t * t) / 2, (2 - 5 * t * t + 3 * t * t * t) / 2, (t + 4 * t * t - 3 * t * t * t) / 2, (-t * t + t * t * t) / 2};
            int sum = 0;
            for (int k = 0; k < 4; k++) { made[size_t(i)][size_t(k)] = int16_t(std::lround(w[k] * 2048)); sum += made[size_t(i)][size_t(k)]; }
            made[size_t(i)][t < 0.5 ? 1 : 2] = int16_t(made[size_t(i)][t < 0.5 ? 1 : 2] + 2048 - sum);
        }
        return made;
    }();
    return table;
}
void cubic(const uint8_t* const rows[4], const int16_t* wx, const int16_t* wy, uint8_t* out) {
#ifdef __ARM_NEON
    int32x4_t columns[4];
    for (int r = 0; r < 4; r++) {
        const uint8x16_t p = vld1q_u8(rows[r]);
        const int16x8_t a = vreinterpretq_s16_u16(vmovl_u8(vget_low_u8(p))), b = vreinterpretq_s16_u16(vmovl_u8(vget_high_u8(p)));
        const int16x4_t part[4] = {vget_low_s16(a), vget_high_s16(a), vget_low_s16(b), vget_high_s16(b)};
        for (int c = 0; c < 4; c++) columns[c] = r ? vmlal_n_s16(columns[c], part[c], wy[r]) : vmull_n_s16(part[c], wy[0]);
    }
    int32x4_t sum = vmull_n_s16(vrshrn_n_s32(columns[0], 5), wx[0]);
    for (int c = 1; c < 4; c++) sum = vmlal_n_s16(sum, vrshrn_n_s32(columns[c], 5), wx[c]);
    const int16x4_t value = vqmovn_s32(vrshrq_n_s32(sum, 17));
    const uint32_t pixel = vget_lane_u32(vreinterpret_u32_u8(vqmovun_s16(vcombine_s16(value, value))), 0) | 0xFF000000u;
    std::memcpy(out, &pixel, 4);
#else
    for (int k = 0; k < 3; k++) {
        int sum = 0;
        for (int c = 0; c < 4; c++) {
            int column = 0;
            for (int r = 0; r < 4; r++) column += rows[r][c * 4 + k] * wy[r];
            sum += ((column + 16) >> 5) * wx[c];
        }
        out[k] = uint8_t(std::clamp((sum + 65536) >> 17, 0, 255));
    }
    out[3] = 255;
#endif
}
}

FisheyeMap::FisheyeMap(int source_width, int source_height, int across, int down, float fov, int width, int height)
    : sw_(source_width), sh_(source_height), across_(std::max(1, across)), down_(std::max(1, down)),
      eye_w_(source_width / across_), eye_h_(source_height / down_), w_(std::max(1, width)), h_(std::max(1, height)) {
    const double lens = std::clamp(double(fov), 90.0, 240.0) * PI / 180, upright = std::min(lens, PI);
    scale_ = float(std::min(eye_w_, eye_h_) / lens);
    sine_.resize(size_t(w_)); cosine_.resize(size_t(w_));
    for (int x = 0; x < w_; x++) { const double at = ((x + 0.5) / w_ - 0.5) * lens; sine_[size_t(x)] = float(std::sin(at)); cosine_[size_t(x)] = float(std::cos(at)); }
    low_.resize(size_t(h_) * size_t(down_)); high_.resize(low_.size());
    for (int y = 0; y < h_; y++) {
        const double up = (0.5 - (y + 0.5) / h_) * upright;
        const float vertical = float(std::sin(up)), level = float(std::cos(up));
        // Within a row the lens moves the picture steadily from its middle to its ends.
        const float middle = float(eye_h_) * 0.5f - 0.5f - scale_ * stretch(level * cosine_[size_t(w_ / 2)]) * vertical;
        const float end = float(eye_h_) * 0.5f - 0.5f - scale_ * stretch(level * cosine_[0]) * vertical;
        for (int eye = 0; eye < down_; eye++) {
            low_[size_t(eye * h_ + y)] = eye * eye_h_ + std::clamp(int(std::floor(std::min(middle, end))) - 2, 0, eye_h_ - 1);
            high_[size_t(eye * h_ + y)] = eye * eye_h_ + std::clamp(int(std::floor(std::max(middle, end))) + 4, 1, eye_h_);
        }
    }
    for (size_t y = 1; y < high_.size(); y++) high_[y] = std::max(high_[y], high_[y - 1]);
    for (size_t y = low_.size() - 1; y > 0; y--) low_[y - 1] = std::min(low_[y - 1], low_[y]);
}
int FisheyeMap::need(int row) const { return row < 1 ? 0 : high_[size_t(std::min(row, int(high_.size())) - 1)]; }
int FisheyeMap::window(int step, int chunk) const {
    int most = 0;
    for (int row = 0; row < int(low_.size()); row++) most = std::max(most, need(row + step) - low_[size_t(row)]);
    return std::min(most + chunk, sh_);
}
void FisheyeMap::hold(int rows) { held_ = std::max(1, rows); ring_.assign(size_t(held_) * size_t(sw_) * 4, 0); }
bool FisheyeMap::feed(const uint8_t* rgba, size_t stride, int rows) {
    if (!held_ || rows < 0 || rows > sh_ - fed_ || stride < size_t(sw_) * 4) return false;
    for (; rows > 0; rows--, fed_++, rgba += stride) std::memcpy(ring_.data() + size_t(fed_ % held_) * size_t(sw_) * 4, rgba, size_t(sw_) * 4);
    return true;
}
bool FisheyeMap::make(int row, int rows, uint8_t* out, size_t stride, int threads) {
    if (row < 0 || rows < 1 || row + rows > int(low_.size()) || stride < size_t(w_) * size_t(across_) * 4) return false;
    if (need(row + rows) > fed_ || low_[size_t(row)] < fed_ - held_) return false;
    std::vector<std::thread> pool;
    const int workers = std::clamp(threads, 1, rows);
    for (int k = 1; k < workers; k++) pool.emplace_back([=] {
        for (int y = rows * k / workers; y < rows * (k + 1) / workers; y++) line(row + y, out + size_t(y) * stride);
    });
    for (int y = 0; y < rows / workers; y++) line(row + y, out + size_t(y) * stride);
    for (std::thread& worker : pool) worker.join();
    return true;
}
void FisheyeMap::line(int row, uint8_t* out) const {
    const int eye_row = row / h_, y = row % h_, top = eye_row * eye_h_;
    const double upright = std::min(double(std::min(eye_w_, eye_h_)) / double(scale_), PI), up = (0.5 - (y + 0.5) / h_) * upright;
    const float vertical = float(std::sin(up)), level = float(std::cos(up));
    const float centre_x = float(eye_w_) * 0.5f - 0.5f, centre_y = float(eye_h_) * 0.5f - 0.5f;
    const auto& weights = cubic_table();
    const int first = std::max(top, fed_ - held_), last = std::min(top + eye_h_, fed_) - 1;
    const auto source = [&](int at) { return ring_.data() + size_t(std::clamp(top + at, first, last) % held_) * size_t(sw_) * 4; };
    const uint8_t* lines[4] = {};
    int lines_at = INT_MIN;
    for (int x = 0; x < w_; x++) {
        const float away = scale_ * stretch(level * cosine_[size_t(x)]);
        const int sx = int(std::lround((centre_x + away * level * sine_[size_t(x)]) * 256.0f));
        const int sy = int(std::lround((centre_y - away * vertical) * 256.0f));
        const int px = (sx >> 8) - 1, py = (sy >> 8) - 1;
        const int16_t* wx = weights[size_t(sx & 255)].data();
        const int16_t* wy = weights[size_t(sy & 255)].data();
        if (py != lines_at) { for (int r = 0; r < 4; r++) lines[r] = source(py + r); lines_at = py; }
        for (int eye = 0; eye < across_; eye++) {
            uint8_t* pixel = out + (size_t(eye) * size_t(w_) + size_t(x)) * 4;
            const uint8_t* rows[4];
            uint8_t edge[4][16];
            if (px >= 0 && px + 4 <= eye_w_) for (int r = 0; r < 4; r++) rows[r] = lines[r] + size_t(eye * eye_w_ + px) * 4;
            else for (int r = 0; r < 4; r++) {
                for (int c = 0; c < 4; c++) std::memcpy(edge[r] + c * 4, lines[r] + size_t(eye * eye_w_ + std::clamp(px + c, 0, eye_w_ - 1)) * 4, 4);
                rows[r] = edge[r];
            }
            cubic(rows, wx, wy, pixel);
        }
    }
}
}
