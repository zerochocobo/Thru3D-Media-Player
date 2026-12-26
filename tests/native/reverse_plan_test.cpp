// Playing backwards: which pictures are decoded, in what passes, and what this decoder keeps up with.
#include "../../native/mpv/reverse/reverse_plan.h"
#include <cstdio>
#include <cstdlib>
#include <set>

using namespace quest::reverse;

#define CHECK(condition) do { if (!(condition)) { std::printf("line %d: %s\n", __LINE__, #condition); std::exit(1); } } while (0)

// A group as an encoder stores it: I, then every second picture ahead of the unneeded one shown before it.
static std::vector<Picture> group_of(int count, int64_t from = 0) {
    std::vector<Picture> out{{from, true, 0}};
    for (int i = 2; i < count + 1; i += 2) {
        if (i < count) out.push_back({from + i, true, 0});
        out.push_back({from + i - 1, false, 0});
    }
    return out;
}

static void check_passes(const std::vector<Picture>& group, const std::vector<Pass>& passes, int64_t from, int every, size_t longest) {
    int64_t before = from + 1;
    for (const auto& pass : passes) {
        CHECK(!pass.show.empty() && pass.show.size() <= longest);
        std::set<int64_t> fed;
        size_t last = 0;
        for (size_t i = 0; i < pass.feed.size(); ++i) {
            CHECK(i == 0 || pass.feed[i] > last); // decoding order
            last = pass.feed[i]; fed.insert(group[last].pts);
        }
        // Everything another picture may need comes first.
        for (size_t i = 0; i <= last; ++i) if (group[i].needed) CHECK(fed.count(group[i].pts));
        for (size_t i = pass.show.size(); i-- > 0;) {
            CHECK(pass.show[i] < before); // the screen only ever goes back
            if (before <= from && i + 1 < pass.show.size()) CHECK(before - pass.show[i] == every);
            before = pass.show[i];
            CHECK(fed.count(before));
        }
    }
}

int main() {
    { // what a picture is to the others
        const uint8_t avc_b[] = {0, 0, 0, 1, 0x09, 0, 0, 0, 3, 0x01, 0x9a, 0x22}, avc_p[] = {0, 0, 0, 3, 0x41, 0x9a, 0x22};
        CHECK(!inspect(Codec::h264, avc_b, sizeof avc_b, true).needed);
        CHECK(inspect(Codec::h264, avc_p, sizeof avc_p, true).needed);
        const uint8_t annexb[] = {0, 0, 0, 1, 0x67, 1, 2, 3, 0, 0, 1, 0x01, 0x9a, 0x22, 0x33};
        CHECK(!inspect(Codec::h264, annexb, sizeof annexb, false).needed);
        const uint8_t hevc_n[] = {0, 0, 0, 4, 0x00, 0x02, 1, 2}, hevc_r[] = {0, 0, 0, 4, 0x02, 0x01, 1, 2}, idr[] = {0, 0, 0, 4, 0x26, 0x01, 1, 2};
        const auto dropped = inspect(Codec::hevc, hevc_n, sizeof hevc_n, true);
        CHECK(!dropped.needed && dropped.layer == 1);
        CHECK(inspect(Codec::hevc, hevc_r, sizeof hevc_r, true).needed && inspect(Codec::hevc, idr, sizeof idr, true).needed);
        CHECK(inspect(Codec::other, hevc_n, sizeof hevc_n, true).needed);
        const uint8_t broken[] = {0, 0, 9, 9, 0x01};
        CHECK(inspect(Codec::h264, broken, sizeof broken, true).needed);
        // A lower layer's unreferenced picture still serves the layer above.
        std::vector<Picture> layered{{0, true, 0}, {1, false, 0}, {2, false, 1}};
        settle(layered);
        CHECK(layered[1].needed && !layered[2].needed);
    }
    for (const int count : {1, 2, 7, 120, 300}) for (const int every : {1, 2, 4}) for (const size_t longest : {size_t{3}, size_t{16}, size_t{64}}) {
        const auto group = group_of(count, 1000);
        for (const int64_t from : {1000, 1000 + count / 2, 1000 + count}) {
            const auto passes = plan(group, 1000, 1000 + count, from, every, longest);
            CHECK(!passes.empty());
            check_passes(group, passes, from, every, longest);
            size_t shown = 0;
            for (const auto& pass : passes) shown += pass.show.size();
            const size_t wanted = static_cast<size_t>(std::min<int64_t>(from - 1000 + 1, count));
            CHECK(shown >= wanted / static_cast<size_t>(every) && shown <= (wanted + static_cast<size_t>(every) - 1) / static_cast<size_t>(every));
        }
    }
    { // one in two: only pictures that are decoded anyway
        const auto group = group_of(120);
        for (const auto& pass : plan(group, 0, 120, 119, 2, 200)) for (const size_t i : pass.feed) CHECK(group[i].needed);
    }
    { // an open group: 8 and 9 are stored after the next keyframe (10) and need it
        std::vector<Picture> group = group_of(8);
        group.push_back({10, true, 0}); group.push_back({9, true, 0}); group.push_back({8, false, 0});
        const auto passes = plan(group, 0, 10, 9, 1, 4);
        CHECK(passes.front().show.back() == 9 && passes.front().feed.size() > 3);
        bool key = false;
        for (const size_t i : passes.front().feed) key |= group[i].pts == 10;
        CHECK(key);
        for (const auto& pass : passes) for (const int64_t pts : pass.show) CHECK(pts != 10);
        // Later passes do not pay for it.
        for (const size_t i : passes.back().feed) CHECK(group[i].pts != 10);
    }
    CHECK(plan(group_of(10), 0, 10, -1, 1, 8).empty() && plan({}, 0, 10, 5, 1, 8).empty());

    // Quest 3, measured without a clock on 2026-12-26: film
    // seconds shown a second. The plan has to predict which of them keep up.
    struct Measured { const char* name; Film film; Gear gear; double decoder, speed; };
    const Measured measured[] = {
        {"1080p60 hevc", {1920, 1080, 59.84, 3.7, 0.50}, {1, 1}, 831, 8.16},
        {"1080p30 avc", {1920, 1080, 29.91, 6.9, 0.62}, {1, 1}, 805, 16.15},
        {"1080p60 avc", {1920, 1080, 59.94, 2.0, 0.52}, {1, 1}, 707, 10.07},
        {"4K30 avc", {3840, 2160, 29.94, 5.0, 0.35}, {1, 1}, 299, 4.16},
        {"4K60 hevc", {3840, 2160, 60, 4.2, 0.50}, {1, 1}, 218, 0.63},
        {"4K60 hevc /2", {3840, 2160, 60, 4.2, 0.50}, {1, 2}, 207, 1.41},
        {"4K60 hevc 3/4", {3840, 2160, 60, 4.2, 0.50}, {0.75, 1}, 221, 1.05},
        {"8K60 half /4", {8192, 4096, 59.94, 5.0, 0.48}, {0.5, 4}, 83, 0.86},
        {"8K60 half /5", {8192, 4096, 59.94, 5.0, 0.48}, {0.5, 5}, 84, 1.02},
        {"8K60 third /4", {8192, 4096, 59.94, 5.0, 0.48}, {0.35, 4}, 83, 1.68},
        {"8K60 third /3", {8192, 4096, 59.94, 5.0, 0.48}, {0.35, 3}, 84, 1.18},
    };
    constexpr double kBytes = 400e6;
    for (const auto& row : measured) {
        const double speed = row.decoder / load(row.film, row.gear, store(row.film, row.gear, kBytes, false).longest());
        std::printf("%-14s measured %5.2f predicted %5.2f\n", row.name, row.speed, speed);
        CHECK(speed > row.speed * 0.6 && speed < row.speed * 1.6);
    }
    const auto chosen = [&](const Film& film, Codec codec) {
        const auto all = gears(film);
        return all[choose(film, all, 0, capacity(film, codec), kBytes, false)];
    };
    const auto is = [](const Gear& gear, double size, int every) { return gear.size == size && gear.every == every; };
    CHECK(is(chosen({1920, 1080, 60, 3.7, 0.5}, Codec::hevc), 1, 1));
    CHECK(is(chosen({3840, 2160, 24, 5, 0.5}, Codec::hevc), 1, 1));
    CHECK(is(chosen({3840, 2160, 30, 5, 0.35}, Codec::h264), 1, 1));
    CHECK(is(chosen({3840, 2160, 60, 4.2, 0.5}, Codec::hevc), 1, 2));
    CHECK(is(chosen({8192, 4096, 59.94, 5, 0.48}, Codec::hevc), 0.35, 4)); // the user's choice
    CHECK(is(chosen({7680, 3840, 59.94, 5, 0.5}, Codec::h264), 0.35, 4));
    CHECK(is(chosen({8192, 4096, 60, 5, 0.52}, Codec::hevc), 0.35, 4)); // Quest 3, in the player: 2.98 Gpx/s
    const auto av1 = chosen({5760, 4320, 60, 5, 1}, Codec::other);
    std::printf("5.7K60 AV1: %.2f 1/%d\n", av1.size, av1.every);
    CHECK(av1.every > 4); // one in four broke off for 1.6 s in 12
    // Whatever the film, there is an answer, and a slower decoder never gets the better picture.
    for (const int width : {640, 1920, 3840, 4096, 5760, 8192}) for (const double fps : {10.0, 23.976, 30.0, 60.0, 120.0}) for (const double seconds : {0.1, 2.0, 10.0}) {
        const Film film{width, width / 2, fps, seconds, 0.6};
        const auto all = gears(film);
        CHECK(!all.empty());
        size_t before = 0;
        for (const double pixels : {4e9, 2e9, 1e9, 0.3e9}) {
            const size_t at = choose(film, all, 0, pixels, kBytes, false);
            CHECK(at < all.size() && at >= before);
            before = at;
            const auto kept = store(film, all[at], kBytes, true);
            CHECK(kept.longest() >= 3 && kept.width % 2 == 0 && kept.height % 2 == 0);
        }
    }
    { // the clock
        Pace pace;
        CHECK(pace.wait(1000000, 5000000000) == 0);
        CHECK(pace.wait(960000, 5010000000) == 30000000);      // 40 ms after the first
        CHECK(pace.wait(920000, 5085000000) == 0 && pace.late == 0); // a little late: caught up
        CHECK(pace.wait(880000, 5120000000) == 0);
        CHECK(pace.wait(840000, 5660000000) == 0 && pace.late == 1 && pace.take() == 500000000 && pace.take() == 0);
        CHECK(pace.wait(800000, 5660000000) == 40000000);      // half a second late: the rest moves with it
        pace.restart();
        CHECK(pace.wait(100000, 9000000000) == 0);
    }
    std::puts("reverse_plan_test passed");
}
