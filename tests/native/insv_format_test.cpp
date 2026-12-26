// Build with a C++17 host compiler and -I native/mpv. With files as arguments it also prints where a few
// directions land. It never prints the serial number from the metadata.
#undef NDEBUG
#include <cassert>
#include <cstdio>
#include <fstream>
#include "insv/insv_lens.h"
#include "insv/nal_units.h"
#include "insv/insv_seam.h"
#include "insv/insv_motion.h"
using namespace quest::insv;

namespace {
std::string varint(uint64_t v) { std::string s; do { s += static_cast<char>((v & 127) | (v > 127 ? 128 : 0)); v >>= 7; } while (v); return s; }
std::string text(int field, const std::string& v) { return varint(field << 3 | 2) + varint(v.size()) + v; }
std::string number(int field, uint64_t v) { return varint(field << 3) + varint(v); }
template<class T> std::string raw(T v) { return {reinterpret_cast<const char*>(&v), sizeof(v)}; }
std::string lens(double cx, double side) {
    // xi fx fy cx cy, yaw pitch roll, 3 unused, k0..k3, 10 unused, width height
    std::string s = "_1.5_2500_2500_" + std::to_string(cx) + "_2010_0.5_-0.25_90_0_0_0_0.1_0.02_0.003_0.0004";
    for (int i = 0; i < 10; ++i) s += "_0";
    return s + "_" + std::to_string(side) + "_" + std::to_string(side);
}
std::string metadata(double side = 4000, double centre = 1990) {
    return text(2, "Insta360 Test") + text(3, "v1") + text(27, number(1, 4000) + number(3, 3900)) +
        text(111, "2" + lens(centre, side) + lens(centre + side, side) + "_0");
}
std::string attitude(int count, int64_t first, double norm = 1) {
    std::string s(25, '\0');
    for (int i = 0; i < count; ++i) {
        const double half = i * 0.01;
        s += raw<int64_t>(first + i * 33333);
        for (const double q : {0.0, 0.0, std::sin(half) * norm, std::cos(half) * norm}) s += raw(q);
        s += std::string(20, '\0');
    }
    return s;
}
std::string finish(std::string body, const std::string& footer) {
    // 6-byte footer, 32 bytes of padding, total size and version, magic
    const auto total = static_cast<uint32_t>(body.size() + 78);
    return body + footer + std::string(32, '\0') + raw(total) + raw<uint32_t>(3) + "8db42d694ccc418790edff439fe026bf";
}
using Parts = std::vector<std::pair<int, std::string>>;
std::string indexed(const Parts& parts) {
    std::string body, index;
    for (const auto& [kind, data] : parts) {
        index += std::string{static_cast<char>(kind), 0} + raw<uint32_t>(data.size()) + raw<uint32_t>(body.size());
        body += data;
    }
    return finish(body + index, std::string{0, 0} + raw<uint32_t>(index.size()));
}
std::string chained(const Parts& parts) {
    std::string body;
    for (size_t i = 0; i < parts.size(); ++i) {
        const auto footer = std::string{1, static_cast<char>(parts[i].first)} + raw<uint32_t>(parts[i].second.size());
        body += parts[i].second;
        if (i + 1 == parts.size()) return finish(body, footer);
        body += footer;
    }
    return body;
}
bool load(const std::string& file, Recording* out, std::string* why) {
    return parse(static_cast<int64_t>(file.size()), [&](int64_t at, void* to, size_t bytes) {
        if (at < 0 || at + static_cast<int64_t>(bytes) > static_cast<int64_t>(file.size())) return false;
        std::memcpy(to, file.data() + at, bytes);
        return true;
    }, out, why);
}
void units() {
    using Bytes = std::vector<uint8_t>;
    // avcC: one SPS, one PPS, 4-byte lengths.
    const Bytes avc{1, 77, 0, 51, 0xff, 0xe1, 0, 3, 0x67, 1, 2, 1, 0, 2, 0x68, 9};
    const Bytes sets{0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 9};
    assert(avc_parameter_sets(avc.data(), avc.size()) == sets);
    for (size_t cut = 0; cut < avc.size(); ++cut) assert(avc_parameter_sets(avc.data(), cut).empty());
    Bytes other = avc; other[4] = 0xfd;                   // 2-byte lengths
    assert(avc_parameter_sets(other.data(), other.size()).empty() && avc_parameter_sets(nullptr, 9).empty());
    assert(hevc_parameter_sets(avc.data(), avc.size()).empty());
    Bytes hevc(23, 0); hevc[0] = 1; hevc[21] = 3; hevc[22] = 1;
    for (const int v : {0x20, 0, 1, 0, 2, 0x40, 5}) hevc.push_back(static_cast<uint8_t>(v));
    assert((hevc_parameter_sets(hevc.data(), hevc.size()) == Bytes{0, 0, 0, 1, 0x40, 5}));
    const Bytes sample{0, 0, 0, 2, 0x65, 7, 0, 0, 0, 1, 0x41};
    Bytes out(64);
    assert(start_codes(&sets, sample.data(), sample.size(), out.data(), out.size()) == sets.size() + sample.size());
    assert(std::equal(sets.begin(), sets.end(), out.begin()));
    assert((Bytes(out.begin() + 13, out.begin() + 24) == Bytes{0, 0, 0, 1, 0x65, 7, 0, 0, 0, 1, 0x41}));
    assert(start_codes(&sets, sample.data(), sample.size(), out.data(), 20) == 0);   // no room
    assert(start_codes(nullptr, sample.data(), sample.size() - 1, out.data(), out.size()) == 0); // cut short
}
// A minute of a camera on a slowly turning, tilted mount, as the X5 (raw numbers) or the ONE X (doubles) writes it.
// It stands still for the first 20 s and the last 10; `error` is the gyroscope's own, degrees a second.
struct Filmed { std::string bytes; int64_t first; double tilt; };
Filmed motion(bool numbers, int64_t start, double tilt, double turning, double error, double gravity = 1) {
    Filmed out{{}, start + 1500000, tilt};
    const double rad = M_PI / 180, x = std::sin(tilt * rad), y = std::cos(tilt * rad); // the vertical, in the picture's x and y
    for (int i = 0; i < 60000; i += numbers ? 1 : 2) {
        const double rate = i > 20000 && i < 50000 ? turning : 0;
        // Picture axes; the camera turns about the vertical, so gravity stays where it is. At rest the sensor reads up.
        const double pull[3] = {-x * gravity, -y * gravity, 0}, turn[3] = {x * rate + error, y * rate - error, error / 2};
        out.bytes += raw<int64_t>(numbers ? start + i * 1000LL : (start / 1000) + i);
        // X5: picture x, y, z are the sensor's z, x, y. ONE X: -x, z, y.
        const double accel[3] = {numbers ? pull[1] : -pull[0], pull[2], numbers ? pull[0] : pull[1]};
        const double gyro[3] = {numbers ? turn[1] : -turn[0], turn[2], numbers ? turn[0] : turn[1]};
        for (const double v : accel) out.bytes += numbers ? raw<uint16_t>(static_cast<uint16_t>(std::lround(v / 32 * 32768) + 32768)) : raw<double>(v);
        for (const double v : gyro) out.bytes += numbers ? raw<uint16_t>(static_cast<uint16_t>(std::lround(v / 2000 * 32768) + 32768)) : raw<double>(v * rad);
    }
    return out;
}
std::string moving(const std::string& camera, bool numbers, int64_t first, int roll) {
    std::string glass = numbers ? "2" + lens(1990, 4000) + lens(5990, 4000) + "_0" : "2_1480_1500_1520_0_0_" + std::to_string(roll) + "_1480_4540_1520_0_0_0_6080_3040_3105";
    if (numbers) for (size_t at = 0; (at = glass.find("_90_", at)) != std::string::npos; ++at) glass.replace(at, 4, "_" + std::to_string(roll) + "_");
    return text(2, camera) + text(numbers ? 111 : 5, glass) + number(24, static_cast<uint64_t>(numbers ? first : first / 1000)) +
        varint(28 << 3 | 1) + raw<double>(numbers ? 1.6 : -4) + (numbers ? number(62, 1) + text(65, number(1, 32) + number(2, 2000)) : "");
}
bool near(double a, double b, double by = 1e-6) { return std::fabs(a - b) <= by; }

void show(const char* path) {
    std::ifstream in(path, std::ios::binary);
    in.seekg(0, std::ios::end);
    const int64_t size = in.tellg();
    Recording file;
    std::string why;
    const auto began = std::chrono::steady_clock::now();
    const bool ok = parse(size, [&](int64_t at, void* to, size_t bytes) {
        in.clear();
        in.seekg(at);
        in.read(static_cast<char*>(to), static_cast<std::streamsize>(bytes));
        return in.gcount() == static_cast<std::streamsize>(bytes);
    }, &file, &why);
    if (!ok) { std::printf("FILE refused: %s\n", why.c_str()); return; }
    std::printf("FILE %s side %.0f shown %.0f tracks %d attitude %zu %s still %d%% in %.0f ms\n", file.camera.c_str(), file.calibrated, file.shown, file.two_tracks ? 2 : 1, file.attitude.size(),
                file.attitude_from, file.still_percent, std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count());
    for (int index = 0; index < 2; ++index) {
        const auto numbers = lens_numbers(file, index);
        for (const auto& d : {std::pair{0.3, 0.2}, {-1.2, 0.4}, {1.5, -0.7}}) {
            const double back = index ? M_PI : 0, v[3] = {std::cos(d.second) * std::sin(d.first + back), std::sin(d.second), std::cos(d.second) * std::cos(d.first + back)};
            double u, w;
            lens_project(numbers, v, &u, &w);
            std::printf("P %d %.6f %.6f\n", index, u, w);
        }
    }
    for (const int64_t at : {0, 5000000, 12345678}) {
        const auto view = steady_view(file, at);
        std::printf("V");
        for (const double m : view.m) std::printf(" %.6f", m);
        std::printf("\n");
    }
}
// Where the camera's axis `axis` points in the levelled panorama.
void where(const Recording& file, double seconds, int axis, double out[3]) {
    const auto view = steady_view(file, static_cast<int64_t>(seconds * 1e6));
    for (int i = 0; i < 3; ++i) out[i] = view.m[axis * 3 + i];
}
void levelled() {
    const double rad = M_PI / 180;
    for (const bool numbers : {true, false}) {
        const std::string camera = numbers ? "Insta360 X5" : "Insta360 One2";
        const int roll = numbers ? 90 : 0;
        for (const double tilt : {0.0, 25.0, 90.0, 180.0}) {
            const auto film = motion(numbers, 900000000, tilt, 12, 0.4);
            const std::string frames = raw<int64_t>(film.first - 200000) + raw(0.01);
            Recording file;
            std::string why;
            assert(load(indexed({{3, film.bytes}, {4, frames}, {10, std::string(35, '\0')}, {1, moving(camera, numbers, film.first, roll)}}), &file, &why));
            assert(file.attitude_from == std::string("computed") && file.first_us == film.first && file.still_percent > 40 && file.still_percent < 60);
            for (const double at : {0.0, 15.0, 30.0, 57.0}) {
                // The camera's x and y axes, tilted as filmed: their height in the panorama is the tilt, however it turned.
                double x[3], y[3], z[3];
                where(file, at, 0, x); where(file, at, 1, y); where(file, at, 2, z);
                assert(near(x[1], std::sin(tilt * rad), 0.01) && near(y[1], std::cos(tilt * rad), 0.01) && near(z[1], 0, 0.01));
                // 12 degrees a second from 18.5 s of film on, the sensor's own error taken off: still means still.
                const double turned = std::min(std::max(at - 18.5, 0.0), 30.0) * 12 * rad;
                // The raw numbers count in steps of 0.06 degrees a second: up to a degree in the half minute of turning.
                const double by = numbers ? 0.03 : 0.002;
                assert(near(z[0], std::sin(turned), by) && near(z[2], std::cos(turned), by));
            }
        }
    }
    const auto film = motion(true, 900000000, 25, 12, 0.4);
    const std::string frames = raw<int64_t>(film.first) + raw(0.01), known = moving("Insta360 X5", true, film.first, 90);
    const auto from = [&](const std::string& bytes, const std::string& meta) {
        Recording file;
        std::string why;
        assert(load(indexed({{3, bytes}, {4, frames}, {1, meta}}), &file, &why)); // still a film
        assert(file.attitude.empty() == (file.attitude_from != std::string("computed")));
        const auto view = steady_view(file, 1000000);
        for (int i = 0; i < 9 && file.attitude.empty(); ++i) assert(near(view.m[i], i % 4 == 0));
        return std::string(file.attitude_from);
    };
    assert(from(film.bytes, known) == "computed");
    assert(from(film.bytes, moving("Insta360 X3", true, film.first, 90)) == "unknown mounting");
    assert(from(film.bytes, moving("Insta360 X5", true, film.first, 0)) == "unknown mounting"); // another lens module
    assert(from(film.bytes.substr(0, film.bytes.size() - 7), known) == "motion record");
    assert(from(film.bytes.substr(0, 20 * 40), known) == "motion record");
    assert(from(motion(true, 900000000, 25, 12, 0.4, 3).bytes, known) == "no gravity");
    assert(from(motion(true, 1900000000, 25, 12, 0.4).bytes, known) == "no gravity");           // another clock
    assert(from(std::string(film.bytes.size(), '\x7f'), known) == "motion samples");
    // A camera's own attitude is used where there is one.
    Recording file;
    std::string why;
    assert(load(indexed({{3, film.bytes}, {4, frames}, {10, attitude(60, film.first - 100000)}, {1, known}}), &file, &why));
    assert(file.attitude_from == std::string("recorded") && file.attitude.size() == 60);
    // A list cover needs none of it.
    int64_t most = 0;
    const auto whole = indexed({{3, film.bytes}, {4, frames}, {1, known}});
    assert(parse(static_cast<int64_t>(whole.size()), [&](int64_t at, void* to, size_t bytes) {
        most = std::max(most, static_cast<int64_t>(bytes)); std::memcpy(to, whole.data() + at, bytes); return true;
    }, &file, &why, false) && most < 4096);
}
} // namespace

// Two strips of a made-up scene that the lenses see `apart(column)` degrees apart, the first lens `brighter` times as
// bright; `plain` columns are a bare wall.
template<class Apart, class Plain> std::vector<uint8_t> strips(Apart apart, Plain plain, double brighter = 1, double seed = 0) {
    std::vector<uint8_t> out(SeamFinder::kStrip);
    for (int lens = 0; lens < 2; ++lens) for (int r = 0; r < SeamFinder::kRows; ++r) for (int c = 0; c < SeamFinder::kColumns; ++c) {
        const double x = (r - SeamFinder::kRows / 2) * SeamFinder::kStep + (lens ? 0.5 : -0.5) * apart(c), a = c * 0.5 + seed;
        const double v = plain(c) ? 120 : 110 + 30 * std::sin(x * 2.1 + a * 0.9) + 25 * std::sin(x * 4.7 - a * 1.7) + 20 * std::cos(a * 2.3 + x);
        for (int k = 0; k < 3; ++k) out[((lens * SeamFinder::kRows + r) * SeamFinder::kColumns + c) * 4 + k] =
            static_cast<uint8_t>(std::min(std::max(v * (lens ? 1 : brighter), 0.0), 255.0));
    }
    return out;
}
void seam() {
    auto textured = [](int) { return false; };
    auto away = [](int c) { return std::abs(std::remainder((c + 0.5) * 0.5 - 90, 360)); }; // from the stick
    // A wall that comes closer round the ring, one lens a little brighter: found everywhere but towards the stick.
    auto wall = [](int c) { return 2.5 + 2 * std::sin(c * M_PI / 360); };
    SeamFinder finder(90);
    const auto near_table = finder.feed(strips(wall, textured, 1.1).data(), 0, true);
    for (int c = 0; c < SeamTable::kColumns; ++c) {
        const double got = near_table.values[c * 4];
        if (away(c) > 30) assert(near(got, wall(c), 0.15));
        if (away(c) < 8) assert(got <= 0.01);
        if (away(c) > 30) for (int k = 1; k < 4; ++k) assert(near(near_table.values[c * 4 + k], std::log(1.1), 0.03));
    }
    // Far away, and a calibration a little off the other way: next to nothing, and not a guess.
    SeamFinder far_finder(90);
    const auto far_table = far_finder.feed(strips([](int) { return -0.3; }, textured).data(), 0, true);
    for (int c = 0; c < SeamTable::kColumns; ++c) assert(near(far_table.values[c * 4], -0.3, 0.1));
    // A bare stretch of wall says nothing itself; what is beside it goes on across, without a step anywhere.
    SeamFinder bare(270);
    const auto bridged = bare.feed(strips([](int) { return 3.0; }, [](int c) { return c > 100 && c < 260; }).data(), 0, true);
    for (int c = 0; c < SeamTable::kColumns; ++c) {
        if (c > 60 && c < 300) assert(near(bridged.values[c * 4], 3, 0.6));
        assert(std::abs(bridged.values[c * 4] - bridged.values[(c + 1) % SeamTable::kColumns * 4]) < 0.3);
    }
    // Nothing at all to go by: cut as if far away.
    SeamFinder blank(90);
    const auto nothing = blank.feed(strips([](int) { return 0.0; }, [](int) { return true; }).data(), 0, true);
    for (const float v : nothing.values) assert(near(v, 0, 0.05));
    // A curtain with hardly a pattern between two hems, each a dark edge beside a bright one: both lenses see it in the
    // same place, however alike the hems are. Taking one for the other bent the window frame around it.
    auto curtain = strips([](int) { return 0.0; }, textured);
    for (int lens = 0; lens < 2; ++lens) for (int r = 0; r < SeamFinder::kRows; ++r) for (int c = 400; c < 560; ++c) {
        const double x = (r - SeamFinder::kRows / 2) * SeamFinder::kStep, hem = std::min(std::max((std::abs(x) - 1.6) / 1.2, 0.0), 1.0);
        const double v = 130 + 7 * std::sin(x * 2.3 + c * 0.05) + (x > 0 ? 45 : 25) * hem * std::sin(x * M_PI / 4);
        for (int k = 0; k < 3; ++k) curtain[((lens * SeamFinder::kRows + r) * SeamFinder::kColumns + c) * 4 + k] = static_cast<uint8_t>(v);
    }
    SeamFinder window(90);
    const auto hung = window.feed(curtain.data(), 0, true);
    for (int c = 0; c < SeamTable::kColumns; ++c) assert(near(hung.values[c * 4], 0, 0.3));
    // It moves over from one distance to the next within half a second, and at once after a seek.
    const auto closer = strips([](int) { return 6.0; }, textured, 1, 40);
    auto table = finder.feed(closer.data(), 0.07, false);
    assert(table.values[500 * 4] < 5.5);
    for (int i = 0; i < 10; ++i) table = finder.feed(closer.data(), 0.07, false);
    assert(near(table.values[500 * 4], 6, 0.3));
    SeamFinder again(90);
    again.feed(strips(wall, textured).data(), 0, true);
    assert(near(again.feed(closer.data(), 0, true).values[500 * 4], 6, 0.15));
    // The stick leaves along the sensor's first axis; the turn of the picture stands in where the sensor is unknown.
    Recording file;
    auto stick = [&](const char* camera, double roll) { file.camera = camera; file.lens[0].angles[2] = roll; return stick_direction(file); };
    assert(stick("Insta360 X6", 89.9) == 90 && stick("Insta360 OneRS", 179.4) == 270 && stick("Insta360 One2", 0) == 180);
    assert(stick("Insta360 X3", 90.1) == 90);
}

int main(int argc, char** argv) {
    if (argc > 1) { for (int i = 1; i < argc; ++i) show(argv[i]); return 0; }
    units();
    levelled();
    seam();
    const int64_t first = 61000000;
    const std::string frames = raw(first) + raw(0.01);
    const Parts parts{{2, "thumb"}, {4, frames}, {10, attitude(60, first - 100000)}, {1, metadata()}};
    for (const auto& data : {indexed(parts), chained(parts)}) {
        Recording file;
        std::string why;
        assert(load("video" + data, &file, &why));
        assert(file.camera == "Insta360 Test" && file.two_tracks);
        assert(near(file.calibrated, 4000) && near(file.shown, 3900));
        assert(near(file.lens[0].cx, 1990) && near(file.lens[1].cx, 1990) && near(file.lens[1].k[3], 0.0004));
        assert(file.attitude.size() == 60 && file.first_us == first);
        assert(file.thumbnail_at == 5 && file.thumbnail_bytes == 5);
        // The turn about the vertical is held still; the view stays a rotation and starts straight ahead.
        const auto start = steady_view(file, 0), later = steady_view(file, 1000000);
        for (int i = 0; i < 9; ++i) assert(near(start.m[i], i % 4 == 0 ? 1 : 0));
        const auto square = later * transpose(later);
        for (int i = 0; i < 9; ++i) assert(near(square.m[i], i % 4 == 0 ? 1 : 0));
        assert(near(std::fabs(std::atan2(later.m[2], later.m[8])), 2 * 0.01 * 30, 1e-3) && near(later.m[4], 1));
        steady_view(file, -5000000); steady_view(file, 900000000); // outside the recorded span: the nearest one
    }
    Recording file;
    std::string why;
    // No attitude, an unusable one, or one on another clock: still a film, only not steadied.
    for (const auto& turns : {std::string(35, '\0'), attitude(60, first - 100000, 2), attitude(60, first + 90000000)}) {
        file = {};
        assert(load(indexed({{4, frames}, {10, turns}, {1, metadata()}}), &file, &why) && file.attitude.empty());
        const auto view = steady_view(file, 1000000);
        for (int i = 0; i < 9; ++i) assert(view.m[i] == (i % 4 == 0 ? 1 : 0));
    }
    // Everything else is refused and plays the ordinary way.
    const auto whole = indexed(parts);
    for (const auto& bad : {std::string(), std::string(200, 'x'), whole.substr(0, whole.size() - 1), whole.substr(whole.size() - 90),
                            indexed({{4, frames}}), indexed({{1, "\x0f\xff\xff"}}), indexed({{1, metadata(100)}}), indexed({{1, metadata(4000, 900)}}),
                            indexed({{1, text(111, "2_nan_1")}})}) {
        file = {}; why.clear();
        assert(!load(bad, &file, &why) && !why.empty());
    }
    // Damage anywhere in the trailer must neither crash nor read outside the file.
    for (size_t at = 0; at < whole.size(); ++at) for (const char bit : {'\x01', '\x80', '\xff'}) {
        auto data = whole;
        data[at] = static_cast<char>(data[at] ^ bit);
        file = {};
        load(data, &file, &why);
    }
    // X4: places on two 8000 by 6000 sensors, the video a centred square of them; the first block is the second track's
    // lens. Numbers as published for one camera, the angles made up.
    const auto x4 = [&](int order) {
        const std::string rest = "_0_0_-0.0314_0.21_-0.15_-0.9_0.001_-0.002_16000_6000_71";
        return text(2, "Insta360 X4") + text(3, "v1.9.21_build5") + text(27, number(1, 8000) + number(2, 6000) + number(3, 5632) + number(4, 5632)) +
            text(54, "2_1.948_4609_4599_3995_3022_0.7_-0.3_90.2" + rest + "_1.95_4610_4601_12008_3010_-0.4_0.5_89.6" + rest + "_199680") +
            text(111, "") + (order ? number(80, static_cast<uint64_t>(order)) : std::string());
    };
    for (const int order : {1, 2, 0}) {
        file = {}; why.clear();
        assert(load(indexed({{4, frames}, {1, x4(order)}}), &file, &why));
        const int first_block = order == 2 ? 0 : 1; // without the field: the camera's usual way
        const double sign = order == 2 ? 1 : -1;
        const Lens &a = file.lens[first_block], &b = file.lens[1 - first_block];
        assert(near(file.calibrated, 6000) && near(file.frame, 8000) && near(file.shown, 5632) && file.two_tracks);
        assert(near(a.cx, 2995) && near(a.cy, 3022) && near(b.cx, 3008) && near(b.cy, 3010) && near(a.fx, 4609) && near(b.xi, 1.95));
        assert(near(a.angles[0], sign * 0.7) && near(a.angles[1], sign * -0.3) && near(a.angles[2], 90.2) && near(b.angles[0], sign * -0.4));
        // Straight ahead lands in the middle of the picture, and 90 degrees out is inside it.
        for (int index = 0; index < 2; ++index) {
            const auto numbers = lens_numbers(file, index);
            double u, w;
            const double ahead[3] = {0, 0, index ? -1.0 : 1.0};
            lens_project(numbers, ahead, &u, &w);
            assert(near(u, 0.5, 0.02) && near(w, 0.5, 0.02));
            for (int at = 0; at < 360; at += 5) {
                const double rim[3] = {std::cos(at * M_PI / 180), std::sin(at * M_PI / 180), 0};
                lens_project(numbers, rim, &u, &w);
                assert(u > 0 && u < 1 && w > 0 && w < 1);
            }
        }
    }
    // A calibration of another shape says which camera and what shape, never more.
    file = {}; why.clear();
    auto strange = x4(1);
    for (size_t at = 0; (at = strange.find("_3995_", at)) != std::string::npos; ++at) strange.replace(at, 6, "_1995_");
    assert(!load(indexed({{4, frames}, {1, strange}}), &file, &why) && why == "calibration Insta360 X4 v1.9.21_buil f54 n40 2 16000x6000");
    file = {}; why.clear();
    assert(!load(indexed({{1, text(2, "Insta360 New") + text(111, "3_1_2")}}), &file, &why) && why == "calibration Insta360 New  f111 n3 3");
    file = {}; why.clear();
    assert(!load(indexed({{1, text(2, "Insta360 New") + text(54, "2_1e300_4")}}), &file, &why) && why == "calibration Insta360 New  f54 n3 2");
    file = {}; why.clear();
    assert(!load(indexed({{1, text(2, "Insta360 One")}}), &file, &why) && why == "calibration Insta360 One  f0 n0");
    // ONE X: radius only, both lenses in one picture.
    file = {};
    assert(load(chained({{1, text(2, "Insta360 ONE X") + text(5, "2_1400_1520_1520_0_0_90_1400_4560_1520_0_0_90_6080_3040_0")}}), &file, &why));
    assert(!file.two_tracks && file.lens[1].radial && near(file.lens[1].cx, 1520));
    const double ahead[3] = {0, 0, 1};
    double u, w;
    lens_project(lens_numbers(file, 0), ahead, &u, &w);
    assert(near(u, 0.5) && near(w, 0.5));
    std::puts("insv_format_test passed");
}
