#include "../../native/mpv/frame_geometry.h"
#include <iostream>

int main() {
    auto check = [](bool ok) { if (!ok) throw std::runtime_error("Frame geometry expectation failed"); };
    check(quest::frame_rotation(-90) == 270 && quest::frame_rotation(360) == 0);
    const auto portrait = quest::frame_color_size(3840, 2160, 90, 0);
    check(portrait.width == 2160 && portrait.height == 3840);
    const auto capped = quest::frame_color_size(3840, 2160, 270, 1920);
    check(capped.width == 1920 && capped.height == 3412);
    // Normal playback keeps the decoder image unless the cap would shrink it (QIYU Auto is 4096).
    check(!quest::output_cap_shrinks(1920, 1080, 0, 4096) && !quest::output_cap_shrinks(4096, 2048, 0, 4096));
    check(quest::output_cap_shrinks(8192, 4096, 0, 4096) && quest::output_cap_shrinks(3840, 2160, 90, 1920));
    check(!quest::output_cap_shrinks(8192, 4096, 0, 0) && !quest::output_cap_shrinks(2160, 3840, 90, 3840));
    // A film larger than the GPU slots is drawn at the largest size of its shape they hold; others keep theirs.
    const auto square = quest::frame_color_size(8192, 8192, 0, 0), tall = quest::frame_color_size(7680, 7680, 0, 0);
    check(square.width == square.height && square.width == 5948 && tall.width == 5948 && tall.height == 5948);
    check(!quest::exceeds_slots(square.width, square.height) && quest::exceeds_slots(7680, 5760) && !quest::exceeds_slots(8192, 4320));
    const auto wide = quest::frame_color_size(7680, 5760, 0, 0), turned = quest::frame_color_size(7680, 5760, 90, 0);
    check(!quest::exceeds_slots(wide.width, wide.height) && std::abs(wide.width * 5760.0 / 7680 - wide.height) < 2);
    check(turned.width == wide.height && turned.height == wide.width);
    const auto eightk = quest::frame_color_size(8192, 4320, 0, 0), small_cap = quest::frame_color_size(8192, 8192, 0, 4096);
    check(eightk.width == 8192 && eightk.height == 4320 && small_cap.width == 4096 && small_cap.height == 4096);
    const auto upside_down = quest::frame_color_size(3840, 2160, 180, 0);
    check(upside_down.width == 3840 && upside_down.height == 2160);
    check(quest::frame_pixel_aspect(2.0, 90) == 0.5 && quest::frame_pixel_aspect(2.0, 180) == 2.0);
    check(quest::frame_stereo_mode("sbsl", 90) == "abl");
    check(quest::frame_stereo_mode("sbs2l", 270) == "ab2r");
    check(quest::frame_stereo_mode("abl", 90) == "sbsr");
    check(quest::frame_stereo_mode("abr", 270) == "sbsr");
    check(quest::frame_stereo_mode("sbsr", 180) == "sbsl");
    check(quest::frame_stereo_mode("mono", 90) == "mono");
    bool rejected = false;
    try { quest::frame_rotation(45); } catch (const std::runtime_error&) { rejected = true; }
    check(rejected);
    std::cout << "MPV frame geometry checks passed\n";
}
