// Insta360 photos (.insp) into panoramas, native/image/insv_jpeg.h.
//   insv_photo_test <photo.insp> <edge> [out.jpg] : exit code 0 when a panorama came out
#include "../../native/image/insv_jpeg.h"
#include <chrono>
#include <cstdio>
int main(int count, char** values) {
    if (count < 3) return 2;
    FILE* in = std::fopen(values[1], "rb");
    if (!in) return 2;
    std::vector<uint8_t> data, part(1 << 20);
    for (size_t got; (got = std::fread(part.data(), 1, part.size(), in)) > 0;) data.insert(data.end(), part.begin(), part.begin() + static_cast<long>(got));
    std::fclose(in);
    const auto from = std::chrono::steady_clock::now();
    const auto made = thru::image::insv_panorama(data.data(), data.size(), std::atoi(values[2]), 1ull << 30, {});
    std::printf("%zu bytes, %lld ms\n", made.size(), static_cast<long long>(std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - from).count()));
    if (count > 3 && !made.empty()) { FILE* out = std::fopen(values[3], "wb"); std::fwrite(made.data(), 1, made.size(), out); std::fclose(out); }
    // Its own picture is a panorama already, and one cut short or without its trailer is left alone.
    if (!made.empty() && !thru::image::insv_panorama(made.data(), made.size(), 1024, 1ull << 30, {}).empty()) return 3;
    if (!thru::image::insv_panorama(data.data(), data.size() - 100, 1024, 1ull << 30, {}).empty()) return 4;
    return made.empty();
}
