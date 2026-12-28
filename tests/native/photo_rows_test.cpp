// native/image/photo_rows.cpp: PNG rows, area reduction and lens circles into equirect eyes, against plain
// versions of the same. Links zlib alone.
//   photo_rows_test <folder for its files>            every check
//   photo_rows_test <photo.png> fisheye|shrink [out]  how long a real picture takes; [out] gets RGBA rows
#include "../../native/image/photo_rows.h"
#include <zlib.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
using namespace thru::image;
namespace {
int checks = 0, failures = 0;
void check(bool ok, const char* what) { checks++; if (!ok && failures++ < 40) std::printf("FAIL %s\n", what); }
uint32_t seed = 7;
int noise(int range) { seed = seed * 1664525u + 1013904223u; return int((seed >> 8) % uint32_t(range)); }
void word(std::vector<uint8_t>& out, uint32_t v) { for (int i = 24; i >= 0; i -= 8) out.push_back(uint8_t(v >> i)); }
void chunk(std::vector<uint8_t>& out, const char* name, const std::vector<uint8_t>& data) {
    word(out, uint32_t(data.size()));
    const size_t from = out.size();
    out.insert(out.end(), name, name + 4); out.insert(out.end(), data.begin(), data.end());
    word(out, uint32_t(crc32(0, out.data() + from, uInt(out.size() - from))));
}
struct Made { std::vector<uint8_t> file; std::vector<uint8_t> rgba; };
// A PNG with every row filter in turn, cut into small IDAT chunks, and the pixels it stands for.
Made png(int w, int h, int color, int depth, const std::function<void(std::vector<uint8_t>&)>& extra = {}, bool interlaced = false) {
    const int channels = color == 0 || color == 3 ? 1 : color == 2 ? 3 : color == 4 ? 2 : 4;
    const size_t bpp = size_t(channels * depth / 8), row = bpp * size_t(w);
    std::vector<uint8_t> raw(row * size_t(h)), packed;
    Made made;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) for (int c = 0; c < channels; c++) {
        const int value = std::clamp((x * (c + 1) * 3 + y * 2) % 256 + noise(17) - 8, 0, 255);
        const size_t at = size_t(y) * row + size_t(x) * bpp + size_t(c * depth / 8);
        raw[at] = uint8_t(value); if (depth == 16) raw[at + 1] = uint8_t(noise(256));
    }
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        const auto part = [&](int c) {
            const uint8_t* p = &raw[size_t(y) * row + size_t(x) * bpp + size_t(c * depth / 8)];
            return depth == 16 ? int(std::lround((p[0] * 256 + p[1]) / 257.0)) : int(p[0]);
        };
        for (int c = 0; c < 3; c++) made.rgba.push_back(uint8_t(part(channels < 3 ? 0 : c)));
        made.rgba.push_back(uint8_t(channels == 2 ? part(1) : channels == 4 ? part(3) : 255));
    }
    for (int y = 0; y < h; y++) {
        const int filter = y % 5;
        packed.push_back(uint8_t(filter));
        for (size_t i = 0; i < row; i++) {
            const int x = raw[size_t(y) * row + i], a = i >= bpp ? raw[size_t(y) * row + i - bpp] : 0;
            const int b = y ? raw[size_t(y - 1) * row + i] : 0, c = y && i >= bpp ? raw[size_t(y - 1) * row + i - bpp] : 0;
            const int p = a + b - c, pa = std::abs(p - a), pb = std::abs(p - b), pc = std::abs(p - c);
            const int guess[5] = {0, a, b, (a + b) / 2, pa <= pb && pa <= pc ? a : pb <= pc ? b : c};
            packed.push_back(uint8_t(x - guess[filter]));
        }
    }
    uLongf size = compressBound(uLong(packed.size()));
    std::vector<uint8_t> body(size);
    compress(body.data(), &size, packed.data(), uLong(packed.size())); body.resize(size);
    auto& out = made.file;
    for (int v : {137, 80, 78, 71, 13, 10, 26, 10}) out.push_back(uint8_t(v));
    std::vector<uint8_t> head; word(head, uint32_t(w)); word(head, uint32_t(h));
    for (int v : {depth, color, 0, 0, interlaced ? 1 : 0}) head.push_back(uint8_t(v));
    chunk(out, "IHDR", head);
    if (extra) extra(out);
    for (size_t at = 0; at < body.size();) {
        const size_t n = std::min<size_t>(body.size() - at, size_t(1 + noise(5000)));
        chunk(out, "IDAT", {body.begin() + long(at), body.begin() + long(at + n)}); at += n;
        if (at == n) chunk(out, "IDAT", {});
    }
    chunk(out, "IEND", {});
    return made;
}
std::string folder;
std::string save(const std::vector<uint8_t>& data) {
    const std::string path = folder + "/photo_rows_test.png";
    FILE* file = std::fopen(path.c_str(), "wb"); std::fwrite(data.data(), 1, data.size(), file); std::fclose(file);
    return path;
}
void png_checks() {
    for (int depth : {8, 16}) for (int color : {0, 2, 4, 6}) for (int w : {1, 2, 5, 131, 700}) {
        const int h = w == 131 ? 1200 : 77;
        const Made made = png(w, h, color, depth);
        auto rows = PngRows::open(save(made.file));
        check(rows && rows->width() == w && rows->height() == h && rows->alpha() == (color >= 4) && rows->profile().empty(), "a plain PNG opens");
        if (!rows) continue;
        const size_t stride = size_t(w) * 4 + 12;
        std::vector<uint8_t> got(stride * size_t(h), 1);
        bool ok = true;
        for (int y = 0; y < h;) { const int n = std::min(h - y, 1 + noise(150)); ok = ok && rows->read(got.data() + size_t(y) * stride, stride, n); y += n; }
        for (int y = 0; ok && y < h; y++) ok = !std::memcmp(got.data() + size_t(y) * stride, made.rgba.data() + size_t(y) * size_t(w) * 4, size_t(w) * 4);
        check(ok, "every pixel of a PNG");
        check(!rows->read(got.data(), stride, 1), "nothing after the last row");
    }
    const auto adds = [](const char* name, std::vector<uint8_t> data) { return [=](std::vector<uint8_t>& out) { chunk(out, name, data); }; };
    std::vector<uint8_t> gamma, linear, odd(32, 0);
    word(gamma, 45455); word(linear, 100000);
    check(!PngRows::open(save(png(9, 9, 3, 8, adds("PLTE", {1, 2, 3})).file)), "palettes are left alone");
    check(!PngRows::open(save(png(9, 9, 2, 8, adds("tRNS", {0, 1, 0, 2, 0, 3})).file)), "colour keys are left alone");
    check(!PngRows::open(save(png(9, 9, 2, 8, {}, true).file)), "interlacing is left alone");
    check(!PngRows::open(save(png(9, 9, 2, 8, adds("gAMA", linear)).file)), "another gamma is left alone");
    check(!PngRows::open(save(png(9, 9, 2, 8, adds("cHRM", odd)).file)), "other primaries are left alone");
    check(!!PngRows::open(save(png(9, 9, 2, 8, adds("gAMA", gamma)).file)), "the usual gamma is sRGB");
    check(!!PngRows::open(save(png(9, 9, 2, 8, [&](std::vector<uint8_t>& out) { chunk(out, "sRGB", {0}); chunk(out, "gAMA", linear); }).file)), "sRGB says it all");
    check(!!PngRows::open(save(png(9, 9, 2, 8, adds("tEXt", std::vector<uint8_t>(70000, 65))).file)), "text is skipped");
    std::vector<uint8_t> profile(90000), wrapped = {'a', 0, 0};
    for (auto& v : profile) v = uint8_t(noise(256));
    uLongf size = compressBound(uLong(profile.size())); std::vector<uint8_t> squeezed(size);
    compress(squeezed.data(), &size, profile.data(), uLong(profile.size()));
    wrapped.insert(wrapped.end(), squeezed.begin(), squeezed.begin() + long(size));
    auto coloured = PngRows::open(save(png(9, 9, 2, 8, adds("iCCP", wrapped)).file));
    check(coloured && coloured->profile() == profile, "a profile is handed over");
    // Cut short or damaged: an end or a refusal, never more.
    const Made whole = png(300, 400, 2, 8);
    std::vector<uint8_t> rgba(300 * 400 * 4);
    for (int i = 0; i < 60; i++) {
        std::vector<uint8_t> part = whole.file;
        if (i % 2) part.resize(size_t(noise(int(part.size())))); else for (int k = 0; k < 5; k++) part[size_t(60 + noise(int(part.size()) - 60))] ^= uint8_t(1 + noise(255));
        auto rows = PngRows::open(save(part));
        if (rows && rows->width() == 300 && rows->height() == 400) rows->read(rgba.data(), 1200, 400);
    }
    check(true, "damaged files end");
    { auto rows = PngRows::open(save(whole.file)); check(rows && rows->read(rgba.data(), 1200, 3), "closing early"); }
}
void shrink_checks() {
    for (bool alpha : {false, true}) for (auto size : {std::array<int, 4>{200, 100, 118, 59}, {64, 64, 32, 32}, {301, 77, 7, 5}, {50, 40, 50, 40}, {97, 200, 96, 199}, {13, 9, 1, 1}}) {
        const auto [sw, sh, w, h] = size;
        std::vector<uint8_t> source(size_t(sw) * size_t(sh) * 4), got(size_t(w) * size_t(h) * 4);
        for (size_t i = 0; i < source.size(); i++) source[i] = uint8_t(i % 4 == 3 ? (alpha ? noise(4) * 85 : 255) : noise(256));
        Shrinker shrink(sw, sh, w, h, alpha);
        int made = 0;
        for (int y = 0; y < sh;) {
            const int n = std::min(sh - y, 1 + noise(20));
            const int rows = shrink.feed(source.data() + size_t(y) * size_t(sw) * 4, size_t(sw) * 4, n, got.data() + size_t(made) * size_t(w) * 4, got.size() - size_t(made) * size_t(w) * 4);
            check(rows >= 0, "room for the rows"); made += std::max(0, rows); y += n;
        }
        check(made == h, "every row is made");
        double worst = 0;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            const double x0 = double(x) * sw / w, x1 = double(x + 1) * sw / w, y0 = double(y) * sh / h, y1 = double(y + 1) * sh / h;
            double sums[4] = {}, area = 0;
            for (int v = int(y0); v < std::min(sh, int(std::ceil(y1 - 1e-9))); v++) for (int u = int(x0); u < std::min(sw, int(std::ceil(x1 - 1e-9))); u++) {
                const double part = (std::min(x1, u + 1.0) - std::max(x0, double(u))) * (std::min(y1, v + 1.0) - std::max(y0, double(v)));
                const uint8_t* p = &source[(size_t(v) * size_t(sw) + size_t(u)) * 4];
                for (int c = 0; c < 3; c++) sums[c] += part * p[c] * p[3] / 255;
                sums[3] += part * p[3]; area += part;
            }
            const uint8_t* q = &got[(size_t(y) * size_t(w) + size_t(x)) * 4];
            worst = std::max(worst, std::abs(q[3] - sums[3] / area));
            // Colour under little alpha is coarse, as anywhere eight bits are premultiplied.
            for (int c = 0; c < 3; c++) if (sums[3] / area > 1) worst = std::max(worst, std::abs(q[c] - sums[c] * 255 / sums[3]) * std::min(1.0, sums[3] / area / 128));
        }
        check(worst < 2.6, "the average of what a pixel covers");
        if (worst >= 2.6) std::printf("  %dx%d -> %dx%d alpha %d: off by %.2f\n", sw, sh, w, h, alpha, worst);
    }
}
// A smooth picture of directions: what the lens drew must come back at the same direction.
double tone(double x, double y, double z, int c) { return 128 + 100 * std::sin(x * (5 + c) + 1) * std::cos(y * (4 + c)) * std::cos(z * 3 + c); }
void fisheye_checks() {
    for (float fov : {180.0f, 190.0f, 200.0f, 220.0f}) for (auto shape : {std::array<int, 4>{600, 600, 2, 1}, {700, 600, 1, 2}, {600, 640, 1, 1}, {500, 500, 2, 1}}) {
        const auto [ew, eh, across, down] = shape;
        const int sw = ew * across, sh = eh * down, w = std::min(ew, eh), h = int(std::lround(w * std::min(180.0f, fov) / fov));
        const double lens = double(fov) * 3.14159265358979 / 180;
        std::vector<uint8_t> source(size_t(sw) * size_t(sh) * 4);
        for (int y = 0; y < sh; y++) for (int x = 0; x < sw; x++) {
            // The shader's lens (video_coordinates.gdshaderinc eye_uv), backwards.
            const int eye = x / ew + y / eh;
            const double dx = (x % ew + 0.5) - ew * 0.5, dy = (y % eh + 0.5) - eh * 0.5, r = std::hypot(dx, dy);
            const double angle = r / (std::min(ew, eh) * 0.5) * lens * 0.5, side = r > 1e-9 ? std::sin(angle) / r : 0;
            for (int c = 0; c < 3; c++) source[(size_t(y) * size_t(sw) + size_t(x)) * 4 + size_t(c)] = uint8_t(std::lround(std::clamp(tone(dx * side + eye * 0.2, -dy * side, -std::cos(angle), c), 0.0, 255.0)));
        }
        FisheyeMap map(sw, sh, across, down, fov, w, h);
        const int step = 32, feed = 50, held = map.window(step, feed);
        check(held < eh * 3 / 4, "a part of the rows is enough");
        map.hold(held);
        const size_t stride = size_t(w * across) * 4;
        std::vector<uint8_t> got(stride * size_t(h * down));
        check(!map.make(0, step, got.data(), stride, 1), "not before its rows are there");
        bool ok = true;
        for (int eye = 0; eye < down; eye++) for (int y = 0; y < h; y += step) {
            const int rows = std::min(step, h - y), row = eye * h + y;
            while (map.fed() < map.need(row + rows)) { const int n = std::min(feed, sh - map.fed()); ok = ok && map.feed(&source[size_t(map.fed()) * size_t(sw) * 4], size_t(sw) * 4, n); }
            ok = ok && map.make(row, rows, got.data() + size_t(row) * stride, stride, 3);
        }
        check(ok, "every row can be made from the rows held");
        double worst = 0, total = 0; long count = 0;
        for (int y = 0; y < h * down; y++) for (int x = 0; x < w * across; x++) {
            const int eye = x / w + y / h;
            const double lon = ((x % w + 0.5) / w - 0.5) * lens, lat = (0.5 - (y % h + 0.5) / h) * std::min(lens, 3.14159265358979);
            for (int c = 0; c < 3; c++) {
                const double off = std::abs(got[size_t(y) * stride + size_t(x) * 4 + size_t(c)] - std::clamp(tone(std::sin(lon) * std::cos(lat) + eye * 0.2, std::sin(lat), -std::cos(lon) * std::cos(lat), c), 0.0, 255.0));
                worst = std::max(worst, off); total += off; count++;
            }
        }
        check(worst < 2.5 && total / double(count) < 0.6, "a direction keeps its colour");
        if (worst >= 2.5 || total / double(count) >= 0.6) std::printf("  fov %.0f eye %dx%d %dx%d: off by %.2f, %.3f on average\n", double(fov), ew, eh, across, down, worst, total / double(count));
    }
}
int measure(const char* path, const std::string& what, const char* target) {
    const auto now = [] { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); };
    const double begun = now();
    auto rows = PngRows::open(path);
    if (!rows) { std::printf("left to Android\n"); return 2; }
    const int sw = rows->width(), sh = rows->height(), feed = 256;
    std::vector<uint8_t> part(size_t(sw) * feed * 4), out;
    FILE* file = target ? std::fopen(target, "wb") : nullptr;
    int w = 0, h = 0; double read = 0;
    const auto take = [&](int n) { const double from = now(); const bool ok = rows->read(part.data(), size_t(sw) * 4, n); read += now() - from; return ok; };
    if (what == "fisheye") {
        w = sw / 2; h = std::min(w, sh);
        FisheyeMap map(sw, sh, 2, 1, 180, w, h);
        const int step = 64, held = map.window(step, feed);
        std::printf("holding %d of %d rows, %.0f MB\n", held, sh, double(held) * sw * 4 / 1048576);
        map.hold(held); out.resize(size_t(sw) * step * 4);
        for (int y = 0; y < h; y += step) {
            const int n = std::min(step, h - y);
            while (map.fed() < map.need(y + n)) { const int k = std::min(feed, sh - map.fed()); if (!take(k) || !map.feed(part.data(), size_t(sw) * 4, k)) return 1; }
            if (!map.make(y, n, out.data(), size_t(sw) * 4, 3)) return 1;
            if (file) std::fwrite(out.data(), 4, size_t(w) * 2 * size_t(n), file);
        }
        w *= 2;
    } else {
        w = 8192; h = int(int64_t(sh) * w / sw);
        Shrinker shrink(sw, sh, w, h, rows->alpha());
        out.resize(size_t(w) * (feed + 2) * 4);
        for (int y = 0; y < sh; y += feed) {
            const int n = std::min(feed, sh - y);
            if (!take(n)) return 1;
            const int made = shrink.feed(part.data(), size_t(sw) * 4, n, out.data(), out.size());
            if (made < 0) return 1;
            if (file) std::fwrite(out.data(), 4, size_t(w) * size_t(made), file);
        }
    }
    if (file) std::fclose(file);
    std::printf("%s %dx%d -> %dx%d in %.0f ms, %.0f of them reading\n", what.c_str(), sw, sh, w, h, now() - begun, read);
    return 0;
}
}
int main(int count, char** values) {
    if (count < 2) return 2;
    if (count > 2) return measure(values[1], values[2], count > 3 ? values[3] : nullptr);
    folder = values[1];
    png_checks(); shrink_checks(); fisheye_checks();
    std::printf("photo rows: %d checks, %d failures\n", checks, failures);
    std::remove((folder + "/photo_rows_test.png").c_str());
    return failures ? 1 : 0;
}
