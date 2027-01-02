// Host test of the 2D->3D near-map stabilizer (native/rvm/depth_stabilizer.cpp).
// Build (Windows): tools/Test-DepthStabilizer.ps1
#include "../../native/rvm/depth_stabilizer.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <random>
#include <vector>

using quest::DepthStabilizer;
static int failures = 0, checks = 0;
static void check(bool ok, const char* what) {
    ++checks;
    if (!ok) { ++failures; std::printf("FAIL: %s\n", what); }
}

static std::vector<float> texture(int w, int h, unsigned seed, int ox = 0, int oy = 0) {
    // Smooth random texture sampled at an offset, so shifted copies are exact translations.
    std::mt19937 rng(seed);
    std::uniform_real_distribution<float> u(0.f, 1.f);
    const int W = w + 64, H = h + 64;
    std::vector<float> noise(static_cast<size_t>(W) * H);
    for (auto& v : noise) v = u(rng);
    std::vector<float> out(static_cast<size_t>(w) * h);
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
        float acc = 0;
        for (int dy = 0; dy < 4; ++dy) for (int dx = 0; dx < 4; ++dx) acc += noise[(y + 32 - oy + dy) * W + (x + 32 - ox + dx)];
        out[y * w + x] = acc / 16.f;
    }
    return out;
}

int main() {
    const int w = 252, h = 140;
    // Actual video profiles, a portrait grid, then the original grid again: the
    // thread-local FFT cache must survive resize and interleaved callers.
    for (auto size : {std::pair<int, int>{256, 144}, {192, 112}, {70, 126}, {256, 144}}) {
        const int sw = size.first, sh = size.second;
        auto a = texture(sw, sh, 2), b = texture(sw, sh, 2, 3, -2), c = texture(sw, sh, 2, 5, 1);
        float dx = 0, dy = 0, response = 0;
        DepthStabilizer::phase_correlate(a, b, sw, sh, &dx, &dy, &response);
        check(std::fabs(dx - 3) < .6f && std::fabs(dy + 2) < .6f && response > .05f, "profile grid finds translation");
        DepthStabilizer::phase_correlate(b, c, sw, sh, &dx, &dy, &response);
        check(std::fabs(dx - 2) < .6f && std::fabs(dy - 3) < .6f && response > .05f, "cached consecutive pair finds translation");
        auto unrelated = texture(sw, sh, 91);
        DepthStabilizer::phase_correlate(unrelated, c, sw, sh, &dx, &dy, &response);
        DepthStabilizer::phase_correlate(a, b, sw, sh, &dx, &dy, &response);
        check(std::fabs(dx - 3) < .6f && std::fabs(dy + 2) < .6f, "interleaved caller cannot reuse another image's spectrum");
    }
    // Phase correlation recovers a translation (b(x) = a(x - d)).
    {
        const int sw = 126, sh = 70;
        auto a = texture(sw, sh, 1, 0, 0), b = texture(sw, sh, 1, 3, -2);
        float dx = 0, dy = 0, r = 0;
        DepthStabilizer::phase_correlate(a, b, sw, sh, &dx, &dy, &r);
        std::printf("phase correlate: dx=%.2f dy=%.2f response=%.3f\n", dx, dy, r);
        check(std::fabs(dx - 3.f) < 0.6f && std::fabs(dy + 2.f) < 0.6f, "phase correlation finds (3, -2)");
        check(r > 0.05f, "phase correlation response above the gate");
        auto c = texture(sw, sh, 99);
        DepthStabilizer::phase_correlate(a, c, sw, sh, &dx, &dy, &r);
        check(r < 0.05f + 0.15f, "unrelated images give a weak response");
    }
    const size_t n = static_cast<size_t>(w) * h;
    std::vector<float> rgb(3 * n), inv(n), near(n);
    auto scene = [&](float shade, unsigned seed) {
        auto t = texture(w, h, seed);
        for (size_t p = 0; p < n; ++p) { rgb[p] = 0.2f + 0.6f * t[p] * shade; rgb[n + p] = 0.3f * t[p]; rgb[2 * n + p] = 0.5f * shade; }
    };
    // A person-like near blob over a far background.
    auto depth = [&](float noise_amp, unsigned seed) {
        std::mt19937 rng(seed);
        std::normal_distribution<float> g(0.f, 1.f);
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            const float dxn = (x - 126) / 40.f, dyn = (y - 80) / 50.f;
            const float blob = dxn * dxn + dyn * dyn < 1 ? 1.f : 0.f;
            inv[y * w + x] = 1.f + 4.f * blob + 0.5f * y / h + noise_amp * g(rng);
        }
    };
    // First frame: normalized, foreground near 1, background near 0.
    {
        DepthStabilizer s(w, h);
        scene(1.f, 7); depth(0.f, 1);
        s.process(inv.data(), rgb.data(), 1, near.data());
        check(near[80 * w + 126] > 0.95f && near[5 * w + 5] < 0.1f, "first frame: foreground near, background far");
    }
    // Static scene whose wall drifts in level frame to frame (the depth "swimming" the VVPS base
    // stabilizer targets) while the rest of the depth distribution stays: the wall is steadier.
    {
        DepthStabilizer stable(w, h);
        scene(1.f, 7);
        std::vector<float> ns, nr;
        for (int f = 0; f < 60; ++f) {
            const float wob = 0.25f * std::sin(f * 1.7f);
            for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x)
                inv[y * w + x] = x < w / 2 ? 2.f + wob : 1.f + 2.f * y / h;
            stable.process(inv.data(), rgb.data(), 1, near.data());
            const float s_val = near[70 * w + 60];
            DepthStabilizer fresh(w, h);
            fresh.process(inv.data(), rgb.data(), 1, near.data());
            if (f >= 20) { ns.push_back(s_val); nr.push_back(near[70 * w + 60]); }
        }
        double mean_s = 0, mean_r = 0, var_s = 0, var_r = 0;
        for (float v : ns) mean_s += v;
        for (float v : nr) mean_r += v;
        mean_s /= ns.size(); mean_r /= nr.size();
        for (float v : ns) var_s += (v - mean_s) * (v - mean_s);
        for (float v : nr) var_r += (v - mean_r) * (v - mean_r);
        std::printf("wall level flicker: stabilized var %.5f, per-frame var %.5f\n", var_s, var_r);
        check(var_s < 0.5 * var_r, "VVPS halves the wall's level flicker");
    }
    // The scene is the unit of depth: a relative model re-scales and re-offsets its answer from frame
    // to frame while the picture does not change. The frame-to-frame filter follows part of it; the
    // scene lock (the default) keeps the shot's map, and a cut starts the next shot from its own.
    {
        auto travel = [&](float hold, bool lock_default) {
            DepthStabilizer s(w, h);
            if (!lock_default) s.set_still_hold(hold);
            scene(1.f, 7);
            float lo = 1.f, hi = 0.f, wall_lo = 1.f, wall_hi = 0.f;
            for (int f = 0; f < 120; ++f) {
                depth(0.f, 1);
                // The model keeps the layout and changes its ruler: gain 0.6-1.4, offset +-0.5.
                const float gain = 1.f + 0.4f * std::sin(f * 2.f * 3.14159265f / 36.f), shift = 0.5f * std::sin(f * 2.f * 3.14159265f / 50.f);
                for (size_t p = 0; p < n; ++p) inv[p] = inv[p] * gain + shift;
                // Half-way up the frame the far background stands at 0.5 * 80 / h of the band.
                s.process(inv.data(), rgb.data(), 1, near.data());
                if (f >= 24) {
                    lo = std::min(lo, near[150 * w + 30]); hi = std::max(hi, near[150 * w + 30]);
                    wall_lo = std::min(wall_lo, near[80 * w + 126]); wall_hi = std::max(wall_hi, near[80 * w + 126]);
                }
            }
            return std::max(hi - lo, wall_hi - wall_lo);
        };
        const float locked = travel(0.f, true), filtered = travel(0.f, false);
        std::printf("model re-scaling a still shot: scene lock travels %.4f, frame-to-frame filter %.4f\n", locked, filtered);
        check(locked < 0.01f, "scene lock: a still shot keeps its map while the model re-scales its answer");
        // A cut ends the scene: the next shot is not held to the old one's map or scale.
        DepthStabilizer s(w, h);
        scene(1.f, 7);
        for (int f = 0; f < 30; ++f) { depth(0.f, 1); s.process(inv.data(), rgb.data(), 1, near.data()); }
        scene(0.4f, 99);
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) inv[y * w + x] = 10.f + 30.f * x / w; // another layout, another scale
        s.process(inv.data(), rgb.data(), 1, near.data());
        check(s.last_cut(), "another shot is a cut");
        check(near[80 * w + 8] < 0.1f && near[80 * w + w - 8] > 0.9f, "scene lock: the next shot takes its own map and scale at once");
    }
    // A near-black shot: its hue and saturation are noise and change wholesale from frame to frame,
    // its picture does not. That is not the end of a scene.
    {
        DepthStabilizer s(w, h);
        auto t = texture(w, h, 7);
        int cut_count = 0;
        for (int f = 0; f < 40; ++f) {
            // 4-5 of 255, the tint turning from red to blue every other frame.
            for (size_t p = 0; p < n; ++p) {
                const float v = 0.016f + 0.004f * t[p];
                rgb[p] = f % 2 ? v : v * 0.3f; rgb[n + p] = v * 0.5f; rgb[2 * n + p] = f % 2 ? v * 0.3f : v;
            }
            depth(0.f, 1);
            s.process(inv.data(), rgb.data(), 1, near.data());
            if (s.last_cut()) ++cut_count;
        }
        check(cut_count == 0, "a near-black shot whose tint flickers is not cut");
    }
    // A slow wall wobble (a period of 2 s at 24 fps) passes the default hold; the still hold steadies it
    // further, and lets go when the picture fades to another level without a cut.
    {
        auto wall_range = [&](float hold) {
            DepthStabilizer s(w, h);
            s.set_still_hold(hold);
            scene(1.f, 7);
            float lo = 1.f, hi = 0.f;
            for (int f = 0; f < 144; ++f) {
                const float wob = 0.25f * std::sin(f * 2.f * 3.14159265f / 48.f);
                for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x)
                    inv[y * w + x] = x < w / 2 ? 2.f + wob : 1.f + 2.f * y / h;
                s.process(inv.data(), rgb.data(), 1, near.data());
                if (f >= 48) { lo = std::min(lo, near[70 * w + 60]); hi = std::max(hi, near[70 * w + 60]); }
            }
            return hi - lo;
        };
        const float plain = wall_range(0.f), held = wall_range(0.03f);
        std::printf("slow wall wobble: default range %.4f, still hold %.4f\n", plain, held);
        check(held < 0.6f * plain, "still hold steadies a slow wobble the default passes");
        // Fade: the picture dims by 1/255 a frame (below the per-frame gate) while the wall's depth
        // steps; the held base must follow once the picture has left the one it was computed from.
        DepthStabilizer s(w, h);
        s.set_still_hold(0.03f);
        auto t = texture(w, h, 7);
        float after = 0;
        for (int f = 0; f < 80; ++f) {
            const float shade = 1.f - std::min(f, 60) / 255.f * 1.6f;
            for (size_t p = 0; p < n; ++p) { rgb[p] = (0.2f + 0.6f * t[p]) * shade; rgb[n + p] = 0.3f * t[p] * shade; rgb[2 * n + p] = 0.5f * shade; }
            for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x)
                inv[y * w + x] = x < w / 2 ? (f < 20 ? 2.f : 2.6f) : 1.f + 2.f * y / h;
            s.process(inv.data(), rgb.data(), 1, near.data());
            if (f == 19) after = near[70 * w + 60];
        }
        check(!s.last_cut() && s.cuts() == 0, "a slow fade is not a cut");
        check(near[70 * w + 60] > after + 0.12f, "still hold lets go when the picture fades away from the held one");
    }
    // A frame with no depth in it (the model answers a black frame with one value) repeats the
    // previous map and keeps the shot's history; a real map after it continues as if it had not been.
    {
        DepthStabilizer s(w, h), control(w, h);
        scene(1.f, 7);
        std::vector<float> before(n), flat(n, 0.f), expected(n);
        for (int f = 0; f < 12; ++f) {
            depth(0.02f, 40 + f);
            if (f == 8) {
                s.process(flat.data(), rgb.data(), 1, near.data());
                double same = 0;
                for (size_t p = 0; p < n; ++p) same = std::max(same, double(std::fabs(near[p] - before[p])));
                check(same == 0, "a flat model output repeats the previous map");
                check(s.flat_frames() == 1 && !s.last_cut(), "a flat model output is counted and is not a cut");
                continue; // the control never sees this frame
            }
            s.process(inv.data(), rgb.data(), f == 9 ? 2 : 1, near.data());
            before = near;
            control.process(inv.data(), rgb.data(), f == 9 ? 2 : 1, expected.data());
        }
        double error = 0;
        for (size_t p = 0; p < n; ++p) error = std::max(error, double(std::fabs(near[p] - expected[p])));
        check(error < 1e-5, "the shot's history survives a flat frame");
        // The first frame of a shot has nothing to repeat: flat stays flat.
        DepthStabilizer first(w, h);
        first.process(flat.data(), rgb.data(), 1, near.data());
        double top = 0;
        for (size_t p = 0; p < n; ++p) top = std::max(top, double(near[p]));
        check(top == 0 && first.flat_frames() == 0, "a flat first frame is an empty map");
    }
    // Scene cut: a different shot resets (and is reported).
    {
        DepthStabilizer s(w, h);
        depth(0.f, 1);
        scene(1.f, 7);
        for (int f = 0; f < 5; ++f) s.process(inv.data(), rgb.data(), 1, near.data());
        check(!s.last_cut(), "same shot: no cut");
        for (size_t p = 0; p < n; ++p) { rgb[p] = 0.05f; rgb[n + p] = 0.6f; rgb[2 * n + p] = 0.9f; }
        s.process(inv.data(), rgb.data(), 1, near.data());
        check(s.last_cut(), "different colours: cut");
    }
    // Camera pan: the global shift is measured on the model input.
    {
        DepthStabilizer s(w, h);
        depth(0.f, 1);
        auto put = [&](int ox) {
            auto t = texture(w, h, 3, ox, 0);
            for (size_t p = 0; p < n; ++p) { rgb[p] = t[p]; rgb[n + p] = t[p]; rgb[2 * n + p] = t[p]; }
        };
        put(0); s.process(inv.data(), rgb.data(), 1, near.data());
        put(6); s.process(inv.data(), rgb.data(), 1, near.data());
        std::printf("pan: dx=%.2f dy=%.2f response=%.3f\n", s.last_dx(), s.last_dy(), s.last_response());
        check(std::fabs(s.last_dx() - 6.f) < 1.5f && std::fabs(s.last_dy()) < 1.f, "pan of 6 px measured");
    }
    // A slow pan over textured content: a near object moving with the picture keeps its depth on it
    // (the history is carried with the global shift), not where it was when the shot began.
    {
        DepthStabilizer s(w, h);
        s.set_dilation(0);
        for (int f = 0; f < 40; ++f) {
            const int ox = 2 * f;
            auto t = texture(w, h, 3, ox, 0);
            for (size_t p = 0; p < n; ++p) { rgb[p] = t[p]; rgb[n + p] = t[p]; rgb[2 * n + p] = t[p]; }
            for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
                const float dxn = (x - 70 - ox) / 25.f, dyn = (y - 70) / 35.f;
                inv[y * w + x] = 1.f + 0.5f * y / h + (dxn * dxn + dyn * dyn < 1 ? 3.f : 0.f);
            }
            s.process(inv.data(), rgb.data(), 1, near.data());
        }
        const float on = near[70 * w + 70 + 78], left = near[70 * w + 70];
        std::printf("textured pan: near on the moved object %.3f, where it started %.3f\n", on, left);
        check(on > 0.8f && left < 0.3f, "a textured pan carries the object's depth with it");
    }
    // The same pan seen only in the top of the picture, the rest an even dark gray: there the picture
    // cannot show any movement, and the model keeps one layout fixed on the screen (near left, far right).
    // The history must not be carried across it (a dark coat drifting backwards over 2 s).
    {
        const float row = 0.8f * h;
        auto even_pan = [&](float carry, float* near_side, float* far_side) {
            DepthStabilizer s(w, h);
            s.set_dilation(0);
            s.set_carry_full(carry);
            for (int f = 0; f < 60; ++f) {
                auto t = texture(w, h, 3, (3 * f) / 2, 0);
                for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
                    const size_t p = static_cast<size_t>(y) * w + x;
                    const float v = y < h / 3 ? t[p] : 0.12f;
                    rgb[p] = v; rgb[n + p] = v; rgb[2 * n + p] = v;
                    inv[p] = y < h / 3 ? 1.f + 0.5f * t[p] : (x < w / 2 ? 2.5f : 1.2f);
                }
                s.process(inv.data(), rgb.data(), 1, near.data());
            }
            *near_side = near[static_cast<int>(row) * w + w / 2 - 30];
            *far_side = near[static_cast<int>(row) * w + w / 2 + 30];
        };
        float near_side = 0, far_side = 0, old_near = 0, old_far = 0;
        even_pan(DepthStabilizer::kCarryFull, &near_side, &far_side);
        even_pan(0.f, &old_near, &old_far);
        std::printf("pan over an even area: near side %.3f, far side %.3f (carried everywhere: %.3f, %.3f)\n",
                    near_side, far_side, old_near, old_far);
        DepthStabilizer fresh(w, h);
        fresh.set_dilation(0);
        std::vector<float> own(n);
        fresh.process(inv.data(), rgb.data(), 1, own.data());
        const float own_far = own[static_cast<int>(row) * w + w / 2 + 30];
        check(far_side < own_far + 0.15f && near_side > far_side + 0.3f, "a pan does not carry depth across an area that shows no movement");
        check(old_far > far_side + 0.3f, "carry 0 carries the history everywhere, as before");
    }
    // Letterbox: bars the model reads as near must not take the content's near band.
    {
        const int top = 20, rows = h - 2 * top;
        scene(1.f, 7); depth(0.f, 1);
        std::vector<float> plain(n);
        { DepthStabilizer s(w, h); s.set_content(0, top, w, rows); s.process(inv.data(), rgb.data(), 1, plain.data()); }
        for (int y = 0; y < h; ++y) if (y < top || y >= top + rows) for (int x = 0; x < w; ++x) inv[y * w + x] = 50.f;
        std::vector<float> boxed(n), unboxed(n);
        { DepthStabilizer s(w, h); s.set_content(0, top, w, rows); s.process(inv.data(), rgb.data(), 1, boxed.data()); }
        { DepthStabilizer s(w, h); s.process(inv.data(), rgb.data(), 1, unboxed.data()); }
        double same = 0, squeezed = 0;
        for (int y = top + 2; y < top + rows - 2; ++y) for (int x = 0; x < w; ++x) {
            same = std::max(same, double(std::fabs(boxed[y * w + x] - plain[y * w + x])));
            squeezed = std::max(squeezed, double(std::fabs(unboxed[y * w + x] - plain[y * w + x])));
        }
        check(same < 1e-5, "content rect: near bars leave the picture's near map unchanged");
        check(squeezed > 0.1, "without a content rect the bars change the picture's near map");
    }
    // Relative inverse-depth scale/bias can change while the RGB shot stays identical.
    // Such a reband must not erase the low-frequency temporal history and snap the wall.
    for(auto options : {std::pair<float,int>{1.f,1}, {1.5f,1}, {1.5f,3}}) {
        DepthStabilizer control(w,h), rescaled(w,h);
        control.set_speed(options.first);rescaled.set_speed(options.first);
        control.set_dilation(0);rescaled.set_dilation(0);
        scene(1.f,7);
        for(int y=0;y<h;++y)for(int x=0;x<w;++x)inv[y*w+x]=float(x)/(w-1)+.05f*y/h;
        std::vector<float> a(n),b(n),shifted(n);
        for(int f=0;f<8;++f) {
            if(f==6)for(int y=35;y<65;++y)for(int x=80;x<130;++x)inv[y*w+x]+=.1f;
            control.process(inv.data(),rgb.data(),options.second,a.data());
            rescaled.process(inv.data(),rgb.data(),options.second,b.data());
        }
        for(size_t p=0;p<n;++p)shifted[p]=inv[p]*1.7f+30.f;
        control.process(inv.data(),rgb.data(),options.second,a.data());
        rescaled.process(shifted.data(),rgb.data(),options.second,b.data());
        double error=0;for(size_t p=0;p<n;++p)error=std::max(error,double(std::fabs(a[p]-b[p])));
        std::printf("same-shot reband speed %.1f step %d max error %.6f\n",options.first,options.second,error);
        check(error<1e-4,"same-shot affine reband preserves temporal history");
        check(!rescaled.last_cut()&&rescaled.cuts()==control.cuts(),"a model range jump is not reported as a scene cut");
    }
    // Compare to the unmodified map at each frame. The final hold must not feed
    // back into normalization, base motion, or the shot's anchor.
    for (int radius : {0, 1, 2}) {
        DepthStabilizer plain(w, h), video(w, h);
        plain.set_dilation(radius);
        video.set_dilation(radius);
        video.set_detail_hold(true);
        std::vector<float> current(n), expected(n), previous;
        scene(1.f, 7);
        float error = 0, effect = 0;
        for (int f = 0; f < 8; ++f) {
            const int step = f == 4 ? 3 : 1;
            // Isolated changes, including corners and the blue channel alone.
            if (f == 2) rgb[2*n + n - 1] += .25f;
            if (f == 3) rgb[0] += .05f;
            if (f == 4) rgb[n + n/2 + w/2] += .2f;
            if (f == 5) { plain.reset(); video.reset(); }
            if (f == 6) {
                plain.set_content(0, 8, w, h-16);
                video.set_content(0, 8, w, h-16);
            }
            if (f == 7) scene(0.1f, 20);
            depth(.08f, f);
            plain.process(inv.data(), rgb.data(), step, current.data());
            video.process(inv.data(), rgb.data(), step, near.data());
            check(video.last_cut() == plain.last_cut(), "detail filter preserves cut decisions");
            if (f == 7) check(video.last_cut(), "test sequence ends with a cut");
            if (f == 0 || f == 5 || f == 6 || video.last_cut()) {
                expected = current;
            } else {
                for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
                    float motion = 0;
                    for (int yy = std::max(0, y-4); yy <= std::min(h-1, y+4); ++yy)
                        for (int xx = std::max(0, x-4); xx <= std::min(w-1, x+4); ++xx)
                            for (size_t c = 0; c < 3; ++c) {
                                const size_t q = c*n + yy*w + xx;
                                motion = std::max(motion, std::fabs(rgb[q] - previous[q]));
                            }
                    const size_t p = y*w + x;
                    const float keep = std::pow(.65f, float(step)) * std::max(0.f, 1.f - motion * 255 / 24);
                    expected[p] = current[p] + keep * (expected[p] - current[p]);
                    effect = std::max(effect, std::fabs(current[p] - expected[p]));
                }
            }
            for (size_t p = 0; p < n; ++p) error = std::max(error, std::fabs(near[p] - expected[p]));
            previous = rgb;
        }
        check(effect > .005f && error < 1e-6f, "detail hold matches 9x9 RGB reference across skips, reset, crop and cut");
        std::vector<float> flat(n, 0.f);
        video.process(flat.data(), rgb.data(), 1, near.data());
        check(near == current, "flat depth in the same shot repeats the last valid map");
    }
    {
        DepthStabilizer video(w, h);
        video.set_detail_hold(true);
        scene(1.f, 7);
        depth(0.f, 1);
        for (int f = 0; f < 5; ++f) video.process(inv.data(), rgb.data(), 1, near.data());
        for (size_t p = 0; p < n; ++p) { rgb[p] = .05f; rgb[n+p] = .6f; rgb[2*n+p] = .9f; }
        std::vector<float> flat(n, 0.f);
        video.process(flat.data(), rgb.data(), 1, near.data());
        check(video.last_cut() && near == flat, "flat depth on a cut cannot carry the previous shot");
        video.process(inv.data(), rgb.data(), 1, near.data());
        DepthStabilizer fresh(w, h);
        fresh.process(inv.data(), rgb.data(), 1, flat.data());
        check(near == flat, "first valid depth after a flat cut starts fresh");
    }
    // Rippling water: the motion residual stays far above kCutResidual for the whole shot. It must not
    // re-cut every kCutResidualHold frames (each cut drops the temporal history and the map jumps),
    // while a real cut out of it (another shot, same grade) is still found.
    {
        DepthStabilizer s(w, h);
        auto bank = texture(w, h, 21), other = texture(w, h, 22);
        int inside = 0, at_cut = 0;
        for (int f = 0; f < 60; ++f) {
            const bool after = f >= 45;
            auto ripple = texture(w, h, 100 + f);
            const float glint = 1.f + 0.8f * std::sin(1.3f * f);
            for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
                const size_t p = static_cast<size_t>(y) * w + x;
                const bool solid = after || y < h / 3;
                const float r = solid ? (after ? other[p] : bank[p]) : ripple[p];
                // Glints are white, so they also move the saturation histogram.
                const float v = solid ? 0.15f + 2.5f * (r - 0.3f) : 0.4f + 0.8f * (r - 0.5f);
                const float white = solid ? 0.f : std::fmax(0.f, r - 0.52f) * 3.f * glint;
                rgb[p] = std::clamp(v + white, 0.f, 1.f); rgb[n + p] = std::clamp(0.7f * v + white, 0.f, 1.f);
                rgb[2 * n + p] = std::clamp(0.4f * v + white, 0.f, 1.f);
                inv[p] = 1.f + 2.f * y / h;
            }
            s.process(inv.data(), rgb.data(), 1, near.data());
            if (s.last_cut() && f >= 2 && f < 45) ++inside;
            if (s.last_cut() && f >= 45 && f <= 46) ++at_cut;
        }
        check(inside == 0, "rippling water inside one shot is not cut");
        check(at_cut == 1, "a cut out of rippling water is found");
    }
    // set_grow: a person in front of a room comes nearer (their picture grows by 1 % a frame) while the model goes on
    // answering with the depth they had at first. A half-size copy of the player's own input is enough.
    {
        const int W = 384, H = 224, kFrames = 45;
        const size_t N = static_cast<size_t>(W) * H;
        const auto room = texture(W, H, 31), coat = texture(W, H, 32);
        // The middle of the person after kFrames; zoom: growth per frame of the person, push: of the whole picture, slide: px per frame.
        const auto person = [&](bool grow, float zoom, float push, float slide) {
            DepthStabilizer s(W, H);
            s.set_speed(1.5f); s.set_detail_hold(true); s.set_grow(grow);
            std::vector<float> a(N), c(3 * N), out(N);
            const auto at = [&](const std::vector<float>& from, float x, float y) {
                x = std::clamp(x, 0.f, W - 1.01f); y = std::clamp(y, 0.f, H - 1.01f);
                const int x0 = static_cast<int>(x), y0 = static_cast<int>(y);
                const float ax = x - x0, ay = y - y0;
                const float* q = from.data() + static_cast<size_t>(y0) * W + x0;
                return (q[0] * (1 - ax) + q[1] * ax) * (1 - ay) + (q[W] * (1 - ax) + q[W + 1] * ax) * ay;
            };
            float first = 0, last = 0;
            for (int f = 0; f <= kFrames; ++f) {
                const float g = std::pow(1.f + zoom, static_cast<float>(f)), all = std::pow(1.f + push, static_cast<float>(f));
                for (int y = 0; y < H; ++y) for (int x = 0; x < W; ++x) {
                    const float X = (x - W * .5f) / all, Y = (y - H * .5f) / all;
                    const float px = (X - slide * f) / g, py = Y / g;
                    const bool body = std::fabs(px) < 45 && std::fabs(py) < 62;
                    const float v = body ? .15f + 1.1f * at(coat, px + W * .5f, py + H * .5f) : .1f + .9f * at(room, X + W * .5f, Y + H * .5f);
                    const size_t p = static_cast<size_t>(y) * W + x;
                    c[p] = std::clamp(v, 0.f, 1.f); c[N + p] = std::clamp(.9f * v, 0.f, 1.f); c[2 * N + p] = std::clamp(.8f * v, 0.f, 1.f);
                    // The lower edge of the picture is the nearest thing: the person has room to come forward.
                    a[p] = y > H - 14 ? 3.f : body ? 1.6f : .4f + .2f * y / H;
                }
                s.process(a.data(), c.data(), 1, out.data());
                const int mx = W / 2 + static_cast<int>(slide * f * all);
                float mean = 0; for (int y = -10; y < 10; ++y) for (int x = -10; x < 10; ++x) mean += out[static_cast<size_t>(H / 2 + y) * W + mx + x] / 400.f;
                if (f == 3) first = mean;
                last = mean;
            }
            return last - first;
        };
        const float before = person(false, .01f, 0, 0), nearer = person(true, .01f, 0, 0), farther = person(true, -.01f, 0, 0);
        const float aside = person(true, 0, 0, 1.f), pushed = person(true, 0, .01f, 0), still = person(true, 0, 0, 0);
        std::printf("growth: before %.3f nearer %.3f farther %.3f aside %.3f pushed %.3f still %.3f\n", before, nearer, farther, aside, pushed, still);
        check(std::fabs(before) < .03f, "without set_grow a person's depth follows the model alone");
        check(nearer > .12f && nearer < .6f, "set_grow: who grows in the picture comes nearer");
        check(farther < -.06f, "set_grow: who shrinks goes farther away");
        check(std::fabs(aside) < .03f && std::fabs(still) < .02f, "set_grow: moving aside or standing still is not coming nearer");
        check(std::fabs(pushed) < .4f * nearer, "set_grow: a push of the camera moves nobody by themselves");
    }
    // Changing it starts the scene again: what comes next is what a new stabilizer gives.
    {
        DepthStabilizer s(w, h), fresh(w, h);
        std::vector<float> other(n), out(n);
        const auto a = texture(w, h, 41), b = texture(w, h, 42);
        for (size_t p = 0; p < n; ++p) { rgb[p] = a[p]; rgb[n + p] = a[p]; rgb[2 * n + p] = a[p]; inv[p] = 1.f + a[p]; other[p] = 1.f + b[p]; }
        s.set_detail_hold(true); fresh.set_detail_hold(true); fresh.set_grow(true);
        for (int f = 0; f < 8; ++f) s.process(other.data(), rgb.data(), 1, near.data());
        s.set_grow(true);
        s.process(inv.data(), rgb.data(), 1, near.data());
        fresh.process(inv.data(), rgb.data(), 1, out.data());
        check(near == out, "set_grow while playing starts the scene again");
    }
    // set_floor: a scene whose model output spans less than it keeps that share of the near range; a deeper one is as before.
    {
        const auto a = texture(w, h, 51);
        for (size_t p = 0; p < n; ++p) rgb[p] = rgb[n + p] = rgb[2 * n + p] = a[p];
        const auto run = [&](float depth, float floor, bool grow) {
            DepthStabilizer s(w, h); s.set_dilation(0); s.set_detail_hold(true); s.set_grow(grow);
            if (floor >= 0) s.set_floor(floor);
            std::vector<float> out(n);
            for (int f = 0; f < 6; ++f) {
                for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) inv[y * w + x] = 2.f + depth * (float(x) / (w - 1) + .002f * f);
                s.process(inv.data(), rgb.data(), 1, out.data());
            }
            return out;
        };
        const auto spread = [&](const std::vector<float>& v) { const auto r = std::minmax_element(v.begin(), v.end()); return *r.second - *r.first; };
        for (bool grow : {false, true}) {
            check(run(.4f, 0, grow) == run(.4f, -1, grow) && run(1.2f, .8f, grow) == run(1.2f, -1, grow), "set_floor: off, or under a deep scene, nothing changes");
            const float whole = spread(run(.4f, -1, grow)), share = spread(run(.4f, .8f, grow));
            std::printf("floor: a scene half as deep spans %.3f of the near range, %.3f before\n", share, whole);
            check(whole > .97f && std::fabs(share - .475f) < .03f, "set_floor: a scene half as deep gets half of the near range");
        }
    }
    // set_far_ease: what is far loses parallax, what is near keeps its place; a shallow shot loses more. It changes the output alone.
    {
        const auto a = texture(w, h, 52), b = texture(w, h, 53);
        const auto run = [&](float depth, float floor, bool ease, bool grow, bool black) {
            DepthStabilizer s(w, h); s.set_dilation(0); s.set_detail_hold(true); s.set_grow(grow); s.set_floor(floor); s.set_far_ease(ease, false);
            std::vector<std::vector<float>> all;
            for (int f = 0; f < 12; ++f) {
                const auto& picture = f < 8 ? a : b;
                for (size_t p = 0; p < n; ++p) rgb[p] = rgb[n + p] = rgb[2 * n + p] = picture[p];
                for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) inv[y * w + x] = black && f == 5 ? 1.f : 2.f + depth * (float(x) / (w - 1) + .002f * (f % 3));
                std::vector<float> out(n);
                s.process(inv.data(), rgb.data(), 1, out.data());
                all.push_back(out);
            }
            return all;
        };
        for (bool grow : {false, true}) {
            check(run(1.2f, 0, true, grow, false) == run(1.2f, 0, false, grow, false), "set_far_ease: without a floor nothing changes");
            const auto plain = run(1.2f, .8f, false, grow, true), eased = run(1.2f, .8f, true, grow, true), shallow = run(.4f, .8f, false, grow, true), low = run(.4f, .8f, true, grow, true);
            bool kept = true, pressed = true, order = true, gain = true;
            for (size_t f = 0; f < plain.size(); ++f) for (size_t p = 0; p < n; ++p) {
                const float v = plain[f][p], e = eased[f][p];
                if (v >= .6f) kept &= e == v; else pressed &= std::fabs(e - v * (.4f + v)) < 1e-5f;
                if (p % w) order &= (e >= eased[f][p - 1]) == (v >= plain[f][p - 1]) || std::fabs(v - plain[f][p - 1]) < 1e-5f;
                const float u = shallow[f][p], g = u * (u < .6f ? .4f + u : 1.f);
                if (g > .02f) gain &= low[f][p] / g > .42f && low[f][p] / g < .5f;
            }
            check(kept, "set_far_ease: what is near keeps its place, to the bit");
            check(pressed && order, "set_far_ease: what is far is pressed together, in the same order, also in a repeated frame");
            check(gain, "set_far_ease: a shot half as deep keeps half of its parallax, and the same half all along");
        }
    }
    // Wide shots: little of the picture is near, so what is far is pressed less. The first map decides for the whole shot.
    {
        const auto a = texture(w, h, 54), b = texture(w, h, 55);
        // near: how much of the picture's width stands at the front; the rest rises to a third of the range. It changes at frame 4, the shot at 8.
        const auto run = [&](int mode, float near, float later, float last, bool bars) {
            DepthStabilizer s(w, h); s.set_dilation(0); s.set_floor(.8f); s.set_far_ease(mode > 0, mode > 1);
            const int top = bars ? h / 4 : 0;
            if (bars) s.set_content(0, top, w, h - 2 * top);
            std::vector<std::vector<float>> all;
            for (int f = 0; f < 12; ++f) {
                const auto& picture = f < 8 ? a : b;
                const float front = f < 4 ? near : f < 8 ? later : last;
                for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
                    const size_t p = y * w + x; const bool bar = y < top || y >= h - top;
                    rgb[p] = rgb[n + p] = rgb[2 * n + p] = bar ? 0.f : picture[p];
                    inv[p] = bar ? 2.f : x >= w * (1 - front) ? 3.2f : 2.f + .4f * x / (w - 1);
                }
                std::vector<float> out(n);
                s.set_cut(f == 8); s.process(inv.data(), rgb.data(), 1, out.data());
                all.push_back(out);
            }
            return all;
        };
        // the press every frame was given, from what it did to the far part; -1 where it was not one press, -2 where something near moved
        const auto presses = [&](const std::vector<std::vector<float>>& plain, const std::vector<std::vector<float>>& eased) {
            std::vector<float> all;
            for (size_t f = 0; f < plain.size(); ++f) {
                float low = 9, high = -9; bool kept = true;
                for (size_t p = 0; p < n; ++p) {
                    const float v = plain[f][p];
                    if (v >= .6f) kept &= eased[f][p] == v;
                    else if (v > .1f && v < .5f) { const float press = (1 - eased[f][p] / v) / (1 - v / .6f); low = std::min(low, press); high = std::max(high, press); }
                }
                all.push_back(!kept ? -2.f : high - low < .01f ? high : -1.f);
            }
            return all;
        };
        const auto all_near = [](const std::vector<float>& v, int from, int to, float value) { bool same = true; for (int f = from; f < to; ++f) same &= std::fabs(v[f] - value) < .01f; return same; };
        for (bool bars : {false, true}) {
            const auto wide = presses(run(0, .1f, .5f, .5f, bars), run(2, .1f, .5f, .5f, bars));
            check(all_near(wide, 0, 4, .15f), "wide shot: a quarter of the press is left, and what is near keeps its place to the bit");
            check(all_near(wide, 4, 8, .15f), "wide shot: somebody who walks up changes nothing until the cut");
            check(all_near(wide, 8, 12, .6f), "wide shot: the next shot, a close one, has the whole press");
            const auto close = presses(run(0, .5f, .1f, .1f, bars), run(2, .5f, .1f, .1f, bars));
            check(all_near(close, 0, 8, .6f) && all_near(close, 8, 12, .15f), "close shot: the whole press until the cut, a wide one after it");
            check(run(1, .1f, .5f, .5f, bars) != run(2, .1f, .5f, .5f, bars) && all_near(presses(run(0, .1f, .5f, .5f, bars), run(1, .1f, .5f, .5f, bars)), 0, 12, .6f), "wide shot: switched off, every shot has the whole press");
        }
    }
    // set_ruler (a model with a memory): one scale for the shot, and a cut only where the caller says so.
    {
        const auto a = texture(w, h, 61), b = texture(w, h, 62);
        const auto fill = [&](const std::vector<float>& t, float gain) { for (size_t p = 0; p < n; ++p) rgb[p] = rgb[n + p] = rgb[2 * n + p] = std::clamp(t[p] * gain, 0.f, 1.f); };
        const auto jump = [&](bool ruler) { // the model finds the scene much deeper, the picture stays
            DepthStabilizer s(w, h); s.set_dilation(0); s.set_grow(true); s.set_ruler(ruler);
            if (!ruler) s.set_still_hold(0); // the lock of a still scene would hide it
            std::vector<float> out(n), before(n);
            fill(a, 1);
            for (int f = 0; f < 12; ++f) {
                for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) inv[y * w + x] = 2.f + (f < 11 ? 1.f : 2.5f) * float(x) / (w - 1);
                if (ruler) s.set_cut(0);
                before = out; s.process(inv.data(), rgb.data(), 1, out.data());
            }
            return std::pair<float, float>{s.band_low(), s.band_high()};
        };
        const auto kept = jump(true), free = jump(false);
        std::printf("ruler: band after a jump of the model %.3f..%.3f, without %.3f..%.3f\n", kept.first, kept.second, free.first, free.second);
        check(kept.second < 3.02f && free.second > 3.4f, "set_ruler: one frame does not move the scale of a shot");
        DepthStabilizer s(w, h); s.set_ruler(true);
        std::vector<float> out(n);
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) inv[y * w + x] = 2.f + float(x) / (w - 1);
        fill(a, 1); s.set_cut(0); s.process(inv.data(), rgb.data(), 1, out.data());
        fill(b, .5f); s.set_cut(0); s.process(inv.data(), rgb.data(), 1, out.data());
        check(!s.last_cut(), "set_cut(0): another picture is no cut when the caller knows better");
        s.set_cut(1); s.process(inv.data(), rgb.data(), 1, out.data());
        check(s.last_cut(), "set_cut(1): a cut");
        s.process(inv.data(), rgb.data(), 1, out.data());
        check(!s.last_cut(), "set_cut holds for one frame");
    }
    // DepthCuts: what looks like a cut is one only if the picture is not found again, or its depth has another layout.
    {
        const auto soft = [&](unsigned seed, int ox, int oy) { // shapes of some 14 pixels, as in a film; noise is not found again once resampled
            std::mt19937 rng(seed); std::uniform_real_distribution<float> u(0.f, 1.f);
            constexpr int G = 40; std::vector<float> grid(G * G); for (auto& v : grid) v = u(rng);
            std::vector<float> out(n);
            for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
                const float fx = (x + 56 - ox) / 14.f, fy = (y + 56 - oy) / 14.f; const int x0 = int(fx), y0 = int(fy); const float ax = fx - x0, ay = fy - y0;
                out[y * w + x] = (grid[y0 * G + x0] * (1 - ax) + grid[y0 * G + x0 + 1] * ax) * (1 - ay) + (grid[(y0 + 1) * G + x0] * (1 - ax) + grid[(y0 + 1) * G + x0 + 1] * ax) * ay;
            }
            return out;
        };
        const auto a = soft(71, 0, 0), moved = soft(71, 9, -5), b = soft(72, 0, 0);
        std::vector<float> left(n), right(n), none(n, 1.f);
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) { left[y * w + x] = 2.f - float(x) / (w - 1); right[y * w + x] = 1.f + float(y) / (h - 1); }
        const auto fill = [&](const std::vector<float>& t, float red, float blue) { for (size_t p = 0; p < n; ++p) { rgb[p] = std::clamp(t[p] * red, 0.f, 1.f); rgb[n + p] = t[p]; rgb[2 * n + p] = std::clamp(t[p] * blue, 0.f, 1.f); } };
        const auto start = [&](quest::DepthCuts& c) { for (int f = 0; f < 12; ++f) { fill(a, 1, 1); check(!c.suspect(rgb.data(), 1), "DepthCuts: a still picture"); c.settle(false, left.data()); } };
        {
            quest::DepthCuts c(w, h); start(c);
            fill(moved, 1.6f, .3f); // a coloured flash while the camera moves
            check(c.suspect(rgb.data(), 1), "DepthCuts: a flash looks like a cut");
            std::printf("cuts: found again %.2f\n", c.found_again());
            check(!c.confirm(left.data()), "DepthCuts: the same picture with the same depth goes on");
            c.settle(false, left.data());
            fill(moved, 1.6f, .3f); check(!c.suspect(rgb.data(), 1), "DepthCuts: a denied cut is not asked about again");
            c.settle(false, left.data());
            fill(b, 1, 1); check(c.suspect(rgb.data(), 1) && c.confirm(right.data()), "DepthCuts: another picture right after is a cut");
        }
        {
            quest::DepthCuts c(w, h); start(c);
            fill(b, .3f, 1.6f); check(c.suspect(rgb.data(), 1) && c.confirm(right.data()), "DepthCuts: another scene");
            c.settle(true, right.data());
            fill(b, .3f, 1.6f); check(!c.suspect(rgb.data(), 1), "DepthCuts: once");
        }
        {
            quest::DepthCuts c(w, h); start(c);
            std::fill(rgb.begin(), rgb.end(), 0.f); // a black frame
            if (c.suspect(rgb.data(), 1)) check(!c.confirm(none.data()), "DepthCuts: a black frame is no scene");
            c.settle(false, none.data());
            fill(b, .3f, 1.6f); check(c.suspect(rgb.data(), 1) && c.confirm(right.data()), "DepthCuts: the scene after it is");
        }
    }
    std::printf("depth stabilizer checks=%d failures=%d\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
