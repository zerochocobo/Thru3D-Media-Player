// Host test of the video depth model's input exposure (native/rvm/depth_input_lift.h).
// Build (Windows): tools/Test-DepthStabilizer.ps1 -Lift
#include "../../native/rvm/depth_input_lift.h"

#include <cmath>
#include <cstdio>
#include <vector>

using quest::DepthInputLift;
static int failures = 0, checks = 0;
static void check(bool ok, const char* what) {
    ++checks;
    if (!ok) { ++failures; std::printf("FAIL: %s\n", what); }
}

// CHW picture: a ramp up to `peak` inside rows [top, h - top), black bars outside.
static std::vector<float> frame(int w, int h, float peak, int top = 0) {
    std::vector<float> rgb(static_cast<size_t>(w) * h * 3, 0.f);
    for (int c = 0; c < 3; ++c) for (int y = top; y < h - top; ++y) for (int x = 0; x < w; ++x)
        rgb[static_cast<size_t>(c) * w * h + static_cast<size_t>(y) * w + x] = peak * (0.2f + 0.8f * x / (w - 1)) * (c == 1 ? 0.8f : 1.f);
    return rgb;
}
static float top_of(const std::vector<float>& rgb) { float m = 0; for (float v : rgb) m = std::fmax(m, v); return m; }

int main() {
    const int w = 96, h = 56;
    {
        DepthInputLift lift;
        auto bright = frame(w, h, 0.9f);
        const auto copy = bright;
        check(lift.apply(bright.data(), w, h) == 1.f && bright == copy, "a normally lit picture is passed as it is");
    }
    {
        DepthInputLift lift;
        auto dark = frame(w, h, 0.06f);
        const float g = lift.apply(dark.data(), w, h);
        check(g > 7.9f && g <= DepthInputLift::kMaxGain, "a night scene gets the largest gain");
        check(top_of(dark) > 0.4f && top_of(dark) <= 1.f, "the lifted input stays inside [0, 1]");
        auto dim = frame(w, h, 0.3f);
        DepthInputLift other;
        const float g2 = other.apply(dim.data(), w, h);
        check(std::fabs(top_of(dim) - 0.3f * g2) < 1e-4f && top_of(dim) > 0.7f && top_of(dim) < 0.8f, "a dim picture's bright end reaches the target");
    }
    {
        // Inside a shot the gain moves slowly; a new level moves it at once.
        DepthInputLift lift;
        auto a = frame(w, h, 0.30f);
        const float g0 = lift.apply(a.data(), w, h);
        auto b = frame(w, h, 0.36f);
        const float g1 = lift.apply(b.data(), w, h);
        check(g1 < g0 && g1 > g0 * 0.97f, "a small change of level moves the gain slowly");
        auto c = frame(w, h, 0.08f);
        const float g2 = lift.apply(c.data(), w, h);
        check(g2 > 7.9f, "a new scene takes its own gain at once");
        auto black = frame(w, h, 0.f);
        check(lift.apply(black.data(), w, h) == g2 && top_of(black) == 0.f, "a black frame keeps the gain and stays black");
    }
    {
        // Bars are not picture: the level is the picture's, and a few specular pixels do not set it.
        DepthInputLift lift;
        auto boxed = frame(w, h, 0.2f, 12);
        boxed[5 * w + 5] = 1.f; // one pixel inside the top bar
        const float g = lift.apply(boxed.data(), w, h, 0, 12, w, h - 24);
        check(std::fabs(g - 0.75f / (std::round(0.2f * 255.f * (0.2f + 0.8f * 0.99f)) / 255.f)) < 0.35f, "the gain follows the picture inside the bars");
        DepthInputLift whole;
        auto lit = frame(w, h, 0.2f);
        for (int i = 0; i < 20; ++i) lit[static_cast<size_t>(i) * 7 + 3] = 1.f; // 20 of 5376 pixels: below 1%
        check(whole.apply(lit.data(), w, h) > 3.f, "a few highlights do not hold the gain down");
    }
    std::printf("depth input lift checks=%d failures=%d\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
