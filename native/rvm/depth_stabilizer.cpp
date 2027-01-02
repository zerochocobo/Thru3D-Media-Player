#include "depth_stabilizer.h"

#include <algorithm>
#include <cmath>
#include <chrono>
#include <cstring>
#if defined(_M_X64) || defined(__SSE2__)
#include <emmintrin.h>
#endif

namespace quest {
namespace {
// Inputs to motion estimation are bounded grayscale. Explicit complex arithmetic
// avoids libc++'s exceptional-value complex multiply path in every FFT butterfly.
struct cf {
    float r = 0, i = 0;
    cf() = default;
    cf(float real, float imag = 0) : r(real), i(imag) {}
    cf operator+(cf b) const { return {r + b.r, i + b.i}; }
    cf operator-(cf b) const { return {r - b.r, i - b.i}; }
    cf operator*(cf b) const { return {r * b.r - i * b.i, r * b.i + i * b.r}; }
    cf operator/(float b) const { return {r / b, i / b}; }
};
constexpr float kPi = 3.14159265358979f;
using Clock = std::chrono::steady_clock;
double elapsed(Clock::time_point since) { return std::chrono::duration<double, std::milli>(Clock::now() - since).count(); }

float rate(float a, int k) {
    // Source-frame gaps are integers. The common 1..8 cases need no per-pixel powf.
    const float b = 1.f - a, b2 = b * b, b4 = b2 * b2;
    switch (k) {
        case 1: return a;
        case 2: return 1.f - b2;
        case 3: return 1.f - b2 * b;
        case 4: return 1.f - b4;
        case 5: return 1.f - b4 * b;
        case 6: return 1.f - b4 * b2;
        case 7: return 1.f - b4 * b2 * b;
        case 8: return 1.f - b4 * b4;
        default: return 1.f - std::pow(b, static_cast<float>(std::max(1, k)));
    }
}

// MSVC generates branches for scalar std::max on these rows. Inputs are
// finite, and the output row never overlaps any input row.
inline void max_row(const float* a, const float* b, const float* c, float* out, int count) {
    int x = 0;
#if defined(_M_X64) || defined(__SSE2__)
    for (; x + 4 <= count; x += 4) {
        const auto ab = _mm_max_ps(_mm_loadu_ps(a + x), _mm_loadu_ps(b + x));
        _mm_storeu_ps(out + x, _mm_max_ps(ab, _mm_loadu_ps(c + x)));
    }
#endif
    for (; x < count; ++x) out[x] = std::max(a[x], std::max(b[x], c[x]));
}

// Separable max at offsets -stride, 0, +stride. With strides 1 then 3 the
// two passes cover every pixel in a 9x9 neighbourhood. src and dst may alias.
void max3x3(const float* src, float* tmp, float* dst, int w, int h, int stride) {
    for (int y = 0; y < h; ++y) {
        const float* row = src + y * w;
        float* out = tmp + y * w;
        int x = 0;
        for (; x < std::min(stride, w); ++x)
            out[x] = std::max(row[0], std::max(row[x], row[std::min(w - 1, x + stride)]));
        if (x < w - stride) {
            max_row(row, row + x, row + 2*x, out + x, w - 2*x);
            x = w - stride;
        }
        for (; x < w; ++x)
            out[x] = std::max(row[x - stride], std::max(row[x], row[w - 1]));
    }
    for (int y = 0; y < h; ++y) {
        const float* top = tmp + std::max(y - stride, 0) * w;
        const float* row = tmp + y * w;
        const float* bottom = tmp + std::min(y + stride, h - 1) * w;
        max_row(top, row, bottom, dst + y * w, w);
    }
}

int pow2(int n) { int p = 1; while (p < n) p <<= 1; return p; }

struct FftPlan {
    int n = 0;
    std::vector<int> reverse;
    std::vector<cf> roots;
    void prepare(int size) {
        if (n == size) return;
        n = size; reverse.resize(n); roots.resize(n);
        reverse[0] = 0;
        for (int i = 1, j = 0; i < n; ++i) {
            int bit = n >> 1;
            for (; j & bit; bit >>= 1) j ^= bit;
            j ^= bit; reverse[i] = j;
        }
        for (int len = 2; len <= n; len <<= 1) {
            const float angle = -2 * kPi / len;
            const cf step(std::cos(angle), std::sin(angle));
            cf root(1.f);
            for (int k = 0; k < len / 2; ++k) { roots[len / 2 + k] = root; root = root * step; }
        }
    }
    void run(cf* data, bool inverse) const {
        for (int i = 1; i < n; ++i) if (i < reverse[i]) std::swap(data[i], data[reverse[i]]);
        for (int len = 2; len <= n; len <<= 1) {
            for (int i = 0; i < n; i += len) for (int k = 0; k < len / 2; ++k) {
                cf root = roots[len / 2 + k];
                if (inverse) root.i = -root.i;
                cf& a = data[i + k];
                cf& b = data[i + k + len / 2];
                const cf t = b * root;
                b = a - t; a = a + t;
            }
        }
    }
};

struct PhaseWorkspace {
    int w = 0, h = 0, pw = 0, ph = 0;
    FftPlan rows, columns;
    std::vector<float> window;
    std::vector<float> previous_input;
    std::vector<cf> a, b, transposed;
    void prepare(int width, int height) {
        if (w == width && h == height) return;
        w = width; h = height; pw = pow2(w); ph = pow2(h);
        previous_input.clear();
        rows.prepare(pw); columns.prepare(ph);
        a.resize(size_t(pw) * ph); b.resize(a.size()); transposed.resize(a.size());
        window.resize(size_t(w) * h);
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x)
            window[y * w + x] = (0.5f * (1 - std::cos(2 * kPi * x / float(w - 1)))) *
                                (0.5f * (1 - std::cos(2 * kPi * y / float(h - 1))));
    }
    void fft2(std::vector<cf>& data, bool inverse) {
        for (int y = 0; y < ph; ++y) rows.run(data.data() + y * pw, inverse);
        // Keep the column FFT contiguous, instead of repeatedly traversing a large stride.
        for (int by = 0; by < ph; by += 16) for (int bx = 0; bx < pw; bx += 16)
            for (int y = by; y < std::min(by + 16, ph); ++y) for (int x = bx; x < std::min(bx + 16, pw); ++x)
                transposed[x * ph + y] = data[y * pw + x];
        for (int x = 0; x < pw; ++x) columns.run(transposed.data() + x * ph, inverse);
        for (int by = 0; by < ph; by += 16) for (int bx = 0; bx < pw; bx += 16)
            for (int y = by; y < std::min(by + 16, ph); ++y) for (int x = bx; x < std::min(bx + 16, pw); ++x)
                data[y * pw + x] = transposed[x * ph + y];
    }
};

// Separable box blur, size k (odd), replicate border (cv2.blur).
void box(const std::vector<float>& src, std::vector<float>& tmp, std::vector<float>& dst, int w, int h, int k) {
    const int r = k / 2;
    for (int y = 0; y < h; ++y) {
        double acc = 0;
        for (int d = -r; d <= r; ++d) acc += src[y * w + std::clamp(d, 0, w - 1)];
        for (int x = 0; x < w; ++x) {
            tmp[y * w + x] = static_cast<float>(acc / k);
            acc += double(src[y * w + std::min(x + r + 1, w - 1)]) - src[y * w + std::max(x - r, 0)];
        }
    }
    std::vector<double> columns(w, 0.0);
    for (int d = -r; d <= r; ++d) for (int x = 0; x < w; ++x) columns[x] += tmp[std::clamp(d, 0, h - 1) * w + x];
    for (int y = 0; y < h; ++y) {
        const float* add = tmp.data() + std::min(y + r + 1, h - 1) * w;
        const float* sub = tmp.data() + std::max(y - r, 0) * w;
        for (int x = 0; x < w; ++x) {
            dst[y * w + x] = static_cast<float>(columns[x] / k);
            columns[x] += double(add[x]) - sub[x];
        }
    }
}

// dst(x, y) = src(x - dx, y - dy), bilinear, replicate border (cv2.warpAffine / translate_bilinear).
void translate(const std::vector<float>& src, std::vector<float>& dst, int w, int h, float dx, float dy) {
    // Columns are the same in every row: worked out once instead of for every pixel.
    static thread_local std::vector<int> at;
    static thread_local std::vector<float> part;
    at.resize(w); part.resize(w);
    for (int x = 0; x < w; ++x) {
        const float sx = std::clamp(x - dx, 0.f, static_cast<float>(w - 1));
        at[x] = static_cast<int>(sx); part[x] = sx - at[x];
    }
    for (int y = 0; y < h; ++y) {
        const float sy = std::clamp(y - dy, 0.f, static_cast<float>(h - 1));
        const int y0 = static_cast<int>(sy);
        const float fy = sy - y0;
        const float* a = src.data() + static_cast<size_t>(y0) * w;
        const float* b = src.data() + static_cast<size_t>(std::min(y0 + 1, h - 1)) * w;
        float* out = dst.data() + static_cast<size_t>(y) * w;
        for (int x = 0; x < w; ++x) {
            const int x0 = at[x], x1 = std::min(x0 + 1, w - 1);
            const float fx = part[x];
            const float top = a[x0] * (1 - fx) + a[x1] * fx;
            const float bot = b[x0] * (1 - fx) + b[x1] * fx;
            out[x] = top * (1 - fy) + bot * fy;
        }
    }
}

// Align-corners bilinear resample (upsample_bilinear).
void upsample(const std::vector<float>& src, int sw, int sh, std::vector<float>& dst, int w, int h) {
    static thread_local std::vector<int> at;
    static thread_local std::vector<float> part;
    at.resize(w); part.resize(w);
    for (int x = 0; x < w; ++x) {
        const float fx = w > 1 ? x * float(sw - 1) / float(w - 1) : 0.f;
        at[x] = static_cast<int>(fx); part[x] = fx - at[x];
    }
    for (int y = 0; y < h; ++y) {
        const float fy = h > 1 ? y * float(sh - 1) / float(h - 1) : 0.f;
        const int y0 = static_cast<int>(fy);
        const float ay = fy - y0;
        const float* a = src.data() + static_cast<size_t>(y0) * sw;
        const float* b = src.data() + static_cast<size_t>(std::min(y0 + 1, sh - 1)) * sw;
        float* out = dst.data() + static_cast<size_t>(y) * w;
        for (int x = 0; x < w; ++x) {
            const int x0 = at[x], x1 = std::min(x0 + 1, sw - 1);
            const float ax = part[x];
            const float top = a[x0] * (1 - ax) + a[x1] * ax;
            const float bot = b[x0] * (1 - ax) + b[x1] * ax;
            out[x] = top * (1 - ay) + bot * ay;
        }
    }
}

// Area (block mean) downsample, as cv2.resize INTER_AREA for these integral-ish ratios.
void area(const std::vector<float>& src, int w, int h, std::vector<float>& dst, int dw, int dh) {
    dst.assign(static_cast<size_t>(dw) * dh, 0.f);
    for (int y = 0; y < dh; ++y) for (int x = 0; x < dw; ++x) {
        const int x0 = x * w / dw, x1 = std::max(x0 + 1, (x + 1) * w / dw);
        const int y0 = y * h / dh, y1 = std::max(y0 + 1, (y + 1) * h / dh);
        float acc = 0;
        for (int yy = y0; yy < y1; ++yy) for (int xx = x0; xx < x1; ++xx) acc += src[yy * w + xx];
        dst[y * dw + x] = acc / float((x1 - x0) * (y1 - y0));
    }
}
} // namespace

DepthStabilizer::DepthStabilizer(int width, int height) : w_(width), h_(height) {
    // Motion-comp working grid: at least /2, longest side <= 512 (PTMediaServer _MC_*).
    const int ds = std::max(2, (std::max(w_, h_) + 511) / 512);
    sw_ = std::max(8, w_ / ds);
    sh_ = std::max(8, h_ / ds);
    const size_t n = static_cast<size_t>(w_) * h_;
    near_.resize(n); base_cur_.resize(n); base_prev_.resize(n); base_warp_.resize(n); tmp_.resize(n); alpha_.resize(n);
    gray_.resize(n);
}

void DepthStabilizer::reset() {
    have_band_ = false; initialized_ = false; have_small_ = false;
    have_ref_ = false; cooldown_left_ = 0; residual_level_ = 0; previous_distance_ = 0;
    last_near_.clear(); flat_ = false; have_scale_ = false; held_.clear();
    previous_rgb_.clear();
    growth_.clear(); open_.clear();
}

bool DepthStabilizer::scene_cut(const float* rgb, int frame_step) {
    // OpenCV HSV of 8-bit RGB: H in [0, 180), S in [0, 255]; 30 x 32 bins, L1-normalized.
    const size_t n = static_cast<size_t>(w_) * h_;
    // Picture only: letterbox bars are shared by every shot and would dilute the distance.
    const int x0 = cw_ > 0 ? cx_ : 0, y0 = cw_ > 0 ? cy_ : 0, x1 = cw_ > 0 ? cx_ + cw_ : w_, y1 = cw_ > 0 ? cy_ + ch_ : h_;
    const float pixels = static_cast<float>(x1 - x0) * (y1 - y0);
    std::vector<float> hist(30 * 32, 0.f);
    for (int y = y0; y < y1; ++y) for (int x = x0; x < x1; ++x) {
        const size_t p = static_cast<size_t>(y) * w_ + x;
        const float r = rgb[p] * 255.f, g = rgb[n + p] * 255.f, b = rgb[2 * n + p] * 255.f;
        const float v = std::max({r, g, b}), mn = std::min({r, g, b}), c = v - mn;
        const float s = v > 0 ? c / v * 255.f : 0.f;
        float hue = 0;
        if (c > 0) {
            if (v == r) hue = 60.f * (g - b) / c;
            else if (v == g) hue = 120.f + 60.f * (b - r) / c;
            else hue = 240.f + 60.f * (r - g) / c;
            if (hue < 0) hue += 360.f;
        }
        const int hb = std::min(29, static_cast<int>(hue * 0.5f / 6.f));
        const int sb = std::min(31, static_cast<int>(s / 8.f));
        hist[hb * 32 + sb] += 1.f;
    }
    for (auto& v : hist) v /= pixels;
    hist_ = hist; hist_distance_ = 0;
    if (!have_ref_) { ref_hist_ = hist; have_ref_ = true; return false; }
    if (cooldown_left_ > 0) { cooldown_left_ = std::max(0, cooldown_left_ - frame_step); follow_reference(frame_step); return false; }
    float bc = 0;
    for (size_t i = 0; i < hist.size(); ++i) bc += std::sqrt(ref_hist_[i] * hist[i]);
    const float distance = std::sqrt(std::max(0.f, 1.f - bc));
    hist_distance_ = distance;
    // Only a candidate: process() confirms it and then re-seeds or follows the reference.
    return distance > kCutThreshold;
}

void DepthStabilizer::follow_reference(int frame_step) {
    const float keep = std::pow(kCutRefEma, static_cast<float>(std::max(1, frame_step)));
    for (size_t i = 0; i < hist_.size(); ++i) ref_hist_[i] = ref_hist_[i] * keep + hist_[i] * (1 - keep);
}

void DepthStabilizer::band(const float* inv, int frame_step) {
    // Letterbox bars are not picture: they must not take part of the near band.
    const int x0 = cw_ > 0 ? cx_ : 0, y0 = cw_ > 0 ? cy_ : 0, x1 = cw_ > 0 ? cx_ + cw_ : w_, y1 = cw_ > 0 ? cy_ + ch_ : h_;
    std::vector<float> sorted;
    sorted.reserve(static_cast<size_t>(x1 - x0) * (y1 - y0));
    for (int y = y0; y < y1; ++y) for (int x = x0; x < x1; ++x) {
        const float v = inv[static_cast<size_t>(y) * w_ + x];
        if (std::isfinite(v)) sorted.push_back(v);
    }
    flat_ = false;
    if (sorted.size() < 16) { flat_ = have_band_; if (!flat_) have_band_ = false; return; }
    auto at = [&](float q) {
        auto nth = sorted.begin() + static_cast<long>(q * (sorted.size() - 1));
        std::nth_element(sorted.begin(), nth, sorted.end());
        return *nth;
    };
    const float plo = at(0.05f), phi = at(0.95f);
    if (!have_band_) { if (phi > plo) { lo_ = plo; hi_ = phi; have_band_ = true; } return; }
    const float span = std::max(hi_ - lo_, 1e-6f);
    // No depth in this frame: keep the shot's band (process() repeats the previous map).
    if (!(phi - plo > kFlatBand * span)) { flat_ = true; return; }
    const float jump = std::max(std::fabs(plo - lo_), std::fabs(phi - hi_)) / span;
    if (jump >= kNormReset && !ruler_) {
        // Relative model outputs can change scale/bias without a change of shot. Rebase the
        // normalization immediately, but keep the already normalized temporal/motion history.
        // Actual RGB scene cuts reset it in process(); a model range jump is not a scene cut.
        lo_ = plo; hi_ = phi;
        return;
    }
    const float a = ruler_ ? rate(kRulerDrift, frame_step) : rate(std::min(1.f, kNormAlpha * speed_), frame_step);
    float low = a, high = a;
    if (ruler_) { // wider soon, narrower slowly: what comes nearer than the shot has shown must not be cut flat
        if (plo < lo_ - kRulerMargin * span) low = rate(kRulerWiden, frame_step);
        if (phi > hi_ + kRulerMargin * span) high = rate(kRulerWiden, frame_step);
    }
    lo_ = (1 - low) * lo_ + low * plo;
    hi_ = (1 - high) * hi_ + high * phi;
}

// The scene is the unit of depth: its first frame sets the scale, and every later frame of the
// model is brought to the scene's map (scale and offset, fitted where the picture has not changed)
// instead of being stretched to its own 5/95 band. A relative model re-scales its answer from frame
// to frame; fitted to the scene, what moves is measured with the same ruler as what stays.
bool DepthStabilizer::anchor(const float* inv, int frame_step) {
    const size_t n = static_cast<size_t>(w_) * h_;
    anchored_ = false;
    if (ruler_ || !(still_hold_ > 0) || !initialized_ || held_.size() != n || !have_small_ || resid_small_.size() != small_cur_.size()) return false;
    const float span = range();
    if (!(span > 1e-12f)) return false;
    const float s0 = 1.f / span, b0 = -lo_ * s0;
    const float dx = mc_valid_ ? std::clamp(mc_dx_ * (float(w_) / float(sw_)), -kMcMaxShift, kMcMaxShift) : 0.f;
    const float dy = mc_valid_ ? std::clamp(mc_dy_ * (float(h_) / float(sh_)), -kMcMaxShift, kMcMaxShift) : 0.f;
    const bool shifted = std::fabs(dx) >= 0.5f || std::fabs(dy) >= 0.5f;
    const bool ref = !shifted && ref_small_.size() == small_cur_.size();
    const int x0 = cw_ > 0 ? cx_ : 0, y0 = cw_ > 0 ? cy_ : 0, x1 = cw_ > 0 ? cx_ + cw_ : w_, y1 = cw_ > 0 ? cy_ + ch_ : h_;
    double sw = 0, si = 0, sr = 0, sii = 0, srr = 0, sir = 0, seen = 0;
    for (int ys = 0; ys < sh_; ++ys) {
        const int y = std::min(h_ - 1, (2 * ys + 1) * h_ / (2 * sh_));
        if (y < y0 || y >= y1) continue;
        for (int xs = 0; xs < sw_; ++xs) {
            const int x = std::min(w_ - 1, (2 * xs + 1) * w_ / (2 * sw_));
            if (x < x0 || x >= x1) continue;
            seen += 1;
            const size_t i = static_cast<size_t>(ys) * sw_ + xs;
            float resid = resid_small_[i];
            if (ref) resid = std::max(resid, std::fabs(small_cur_[i] - ref_small_[i]));
            // What was moved by its growth is no longer where the model has it, and does not vote for some seconds.
            const float still = (1.f - std::clamp(resid / kEvidLo, 0.f, 1.f)) * (1.f - growth_.led_at(xs, ys));
            if (still <= 0) continue;
            const int px = static_cast<int>(std::lround(x - dx)), py = static_cast<int>(std::lround(y - dy));
            if (px < 0 || px >= w_ || py < 0 || py >= h_) continue; // newly revealed by the pan
            const float r = held_[static_cast<size_t>(py) * w_ + px], v = inv[static_cast<size_t>(y) * w_ + x];
            if (!(r > 0.02f && r < 0.98f) || !std::isfinite(v)) continue;
            sw += still; si += still * v; sr += still * r; sii += still * double(v) * v; srr += still * double(r) * r; sir += still * double(v) * r;
        }
    }
    bool fitted = false;
    float s = scale_s_, b = scale_b_;
    if (seen > 0 && sw >= 0.05 * seen) {
        const double mi = si / sw, mr = sr / sw;
        const double vi = sii / sw - mi * mi, vr = srr / sw - mr * mr, cov = sir / sw - mi * mr;
        if (vi > 1e-12 && vr > 1e-5 && cov > 0 && cov >= kAnchorCorrelation * std::sqrt(vi * vr)) {
            const float fit = static_cast<float>(std::sqrt(vr / vi));
            if (fit > s0 / kAnchorScaleRange && fit < s0 * kAnchorScaleRange) { s = fit; b = static_cast<float>(mr - fit * mi); fitted = true; }
        }
    }
    if (!fitted && !have_scale_) return false;
    // The scene's scale may not wander off the band for good: a slow pull keeps the range in use.
    const float rc = rate(kAnchorRecentre, frame_step);
    s += (s0 - s) * rc; b += (b0 - b) * rc;
    scale_s_ = s; scale_b_ = b; have_scale_ = true; anchored_ = true;
    if (fitted) ++anchor_fits_;
    for (size_t p = 0; p < n; ++p) near_[p] = std::isfinite(inv[p]) ? std::clamp(inv[p] * s + b, 0.f, 1.f) : 0.f;
    return true;
}

void DepthStabilizer::phase_correlate(const std::vector<float>& a, const std::vector<float>& b, int w, int h,
                                      float* dx, float* dy, float* response) {
    thread_local PhaseWorkspace workspace;
    workspace.prepare(w, h);
    const int pw = workspace.pw, ph = workspace.ph;
    auto& fa = workspace.a; auto& fb = workspace.b;
    // Consecutive pairs share one image. Reuse its exact spectrum; compare values,
    // not addresses, because callers may swap buffers or interleave sessions.
    const bool cached = workspace.previous_input == a;
    if (cached) fa = fb; else std::fill(fa.begin(), fa.end(), cf());
    std::fill(fb.begin(), fb.end(), cf());
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
        // cv2.createHanningWindow: 0.5 * (1 - cos(2 pi i / (n - 1))) per axis.
        const float win = workspace.window[y * w + x];
        if (!cached) fa[y * pw + x] = a[y * w + x] * win;
        fb[y * pw + x] = b[y * w + x] * win;
    }
    if (!cached) workspace.fft2(fa, false);
    workspace.fft2(fb, false);
    workspace.previous_input = b;
    for (size_t i = 0; i < fa.size(); ++i) {
        const cf c = fb[i] * cf(fa[i].r, -fa[i].i);
        const float mag = std::sqrt(c.r * c.r + c.i * c.i);
        fa[i] = mag > 1e-12f ? c / mag : cf(0.f, 0.f);
    }
    workspace.fft2(fa, true);
    const float scale = 1.f / (static_cast<float>(pw) * ph);
    int px = 0, py = 0; float best = -1e30f;
    for (int y = 0; y < ph; ++y) for (int x = 0; x < pw; ++x) {
        const float v = fa[y * pw + x].r * scale;
        if (v > best) { best = v; px = x; py = y; }
    }
    // 5 x 5 weighted centroid around the peak (cv2.phaseCorrelate), wrapping.
    float sum = 0, sx = 0, sy = 0;
    for (int oy = -2; oy <= 2; ++oy) for (int ox = -2; ox <= 2; ++ox) {
        const int x = (px + ox + pw) % pw, y = (py + oy + ph) % ph;
        const float v = fa[y * pw + x].r * scale;
        sum += v; sx += v * (px + ox); sy += v * (py + oy);
    }
    float cx = sum != 0 ? sx / sum : static_cast<float>(px);
    float cy = sum != 0 ? sy / sum : static_cast<float>(py);
    if (cx > pw / 2.f) cx -= pw;
    if (cy > ph / 2.f) cy -= ph;
    *dx = cx; *dy = cy; *response = sum;
}

void DepthStabilizer::motion(const float* rgb) {
    const size_t n = static_cast<size_t>(w_) * h_;
    // Gray of the model input, then the motion-comp grid.
    std::vector<float> gray(n);
    size_t p = 0;
#if defined(_M_X64) || defined(__SSE2__)
    for (; p + 4 <= n; p += 4) {
        const auto red = _mm_mul_ps(_mm_set1_ps(0.299f), _mm_loadu_ps(rgb + p));
        const auto green = _mm_mul_ps(_mm_set1_ps(0.587f), _mm_loadu_ps(rgb + n + p));
        const auto blue = _mm_mul_ps(_mm_set1_ps(0.114f), _mm_loadu_ps(rgb + 2 * n + p));
        const auto v = _mm_mul_ps(_mm_add_ps(_mm_add_ps(red, green), blue), _mm_set1_ps(255.f));
        const auto kept = _mm_min_ps(_mm_max_ps(v, _mm_setzero_ps()), _mm_set1_ps(255.f));
        // Never negative, so cutting the fraction off is the floor below.
        _mm_storeu_ps(gray.data() + p, _mm_cvtepi32_ps(_mm_cvttps_epi32(_mm_add_ps(kept, _mm_set1_ps(0.5f)))));
    }
#endif
    for (; p < n; ++p) {
        const float v = (0.299f * rgb[p] + 0.587f * rgb[n + p] + 0.114f * rgb[2 * n + p]) * 255.f;
        gray[p] = std::floor(std::clamp(v, 0.f, 255.f) + 0.5f);
    }
    area(gray, w_, h_, small_cur_, sw_, sh_);
    mc_valid_ = false; mc_residual_ = 0;
    last_dx_ = last_dy_ = 0; last_response_ = 0;
    if (!have_small_) return;
    // Global shift prev -> cur; the residual against the shifted previous gray.
    float dxs = 0, dys = 0, response = 0;
    const auto started = Clock::now();
    phase_correlate(small_prev_, small_cur_, sw_, sh_, &dxs, &dys, &response);
    timing_.motion_ms = elapsed(started);
    last_response_ = response;
    mc_valid_ = std::isfinite(response) && std::isfinite(dxs) && std::isfinite(dys) && response >= kMcMinResponse;
    std::vector<float> aligned = small_prev_;
    if (mc_valid_ && (std::fabs(dxs) >= 0.5f || std::fabs(dys) >= 0.5f)) translate(small_prev_, aligned, sw_, sh_, dxs, dys);
    resid_small_.resize(small_cur_.size());
    for (size_t i = 0; i < small_cur_.size(); ++i) resid_small_[i] = std::fabs(small_cur_[i] - aligned[i]);
    // The cut test averages the picture only (content rectangle on the small grid).
    const int x0 = cw_ > 0 ? cx_ * sw_ / w_ : 0, y0 = cw_ > 0 ? cy_ * sh_ / h_ : 0;
    const int x1 = cw_ > 0 ? std::max(x0 + 1, (cx_ + cw_) * sw_ / w_) : sw_, y1 = cw_ > 0 ? std::max(y0 + 1, (cy_ + ch_) * sh_ / h_) : sh_;
    double total = 0;
    for (int y = y0; y < y1; ++y) for (int x = x0; x < x1; ++x) total += resid_small_[static_cast<size_t>(y) * sw_ + x];
    mc_residual_ = static_cast<float>(total / (static_cast<double>(x1 - x0) * (y1 - y0)));
    mc_dx_ = dxs; mc_dy_ = dys;
}

// base_warp_ holds base_prev_ moved by the global shift; keep that only where the gray of this frame is
// closer to the shifted previous one (resid_small_) than to the unshifted one, by up to kCarryFull.
void DepthStabilizer::carry_where_moved() {
    const size_t cells = small_cur_.size();
    if (small_prev_.size() != cells || resid_small_.size() != cells) return;
    moved_small_.resize(cells); moved_box_.resize(cells); moved_.resize(static_cast<size_t>(w_) * h_);
    for (size_t i = 0; i < cells; ++i)
        moved_small_[i] = std::clamp((std::fabs(small_cur_[i] - small_prev_[i]) - resid_small_[i]) / carry_full_, 0.f, 1.f);
    for (int y = 0; y < sh_; ++y) for (int x = 0; x < sw_; ++x) {
        float sum = 0; int count = 0;
        for (int v = std::max(0, y - 1); v <= std::min(sh_ - 1, y + 1); ++v)
            for (int u = std::max(0, x - 1); u <= std::min(sw_ - 1, x + 1); ++u) { sum += moved_small_[static_cast<size_t>(v) * sw_ + u]; ++count; }
        moved_box_[static_cast<size_t>(y) * sw_ + x] = sum / count;
    }
    upsample(moved_box_, sw_, sh_, moved_, w_, h_);
    for (size_t p = 0; p < moved_.size(); ++p) base_warp_[p] = base_prev_[p] + (base_warp_[p] - base_prev_[p]) * moved_[p];
}

void DepthStabilizer::stabilize(int frame_step) {
    const size_t n = static_cast<size_t>(w_) * h_;
    int k = static_cast<int>(std::lround(std::min(w_, h_) / 16.0));
    if (k < 3) k = 3;
    if (k % 2 == 0) ++k;
    auto started = Clock::now();
    box(near_, tmp_, base_cur_, w_, h_, k);
    timing_.box_ms = elapsed(started);
    if (!initialized_) {
        base_prev_ = base_cur_; ref_small_ = small_cur_; small_prev_.swap(small_cur_); have_small_ = true; initialized_ = true;
        if (still_hold_ > 0) held_ = near_;
        return; // first frame is identity: base + detail == near
    }
    // Motion-compensated previous base, per-tile evidence alpha.
    const std::vector<float>* prev = &base_prev_;
    bool alpha_map = false;
    if (have_small_) {
        // Without a usable global shift the frame-to-frame rate moved everything; with grow_ the evidence decides there too.
        const bool unmoved = grow_ && !mc_valid_ && still_hold_ > 0 && resid_small_.size() == small_cur_.size();
        const float dxs = unmoved ? 0.f : mc_dx_, dys = unmoved ? 0.f : mc_dy_;
        if (mc_valid_ || unmoved) {
            // Evidence gate on the small grid: residual between cur and the shifted previous gray.
            std::vector<float> resid = resid_small_;
            std::vector<float> ref_moved;
            const bool hold = still_hold_ > 0 && ref_small_.size() == resid.size();
            if (hold) {
                // The held base was computed from an older picture: a fade changes little per frame.
                ref_moved = ref_small_;
                if (std::fabs(dxs) >= 0.5f || std::fabs(dys) >= 0.5f) translate(ref_small_, ref_moved, sw_, sh_, dxs, dys);
                for (size_t i = 0; i < resid.size(); ++i) resid[i] = std::max(resid[i], std::fabs(small_cur_[i] - ref_moved[i]));
            }
            const auto& small = small_cur_;
            const int tile = 16 / 2; // _EVID_TILE // _MC_DOWNSAMPLE
            const int tw = std::max(1, sw_ / tile), th = std::max(1, sh_ / tile);
            std::vector<float> coarse, back(small.size());
            area(resid, sw_, sh_, coarse, tw, th);
            // cv2.resize INTER_LINEAR (half-pixel centers) back to the small grid.
            std::vector<int> at(sw_);
            std::vector<float> part(sw_);
            for (int x = 0; x < sw_; ++x) {
                const float fx = std::clamp((x + 0.5f) * tw / float(sw_) - 0.5f, 0.f, float(tw - 1));
                at[x] = static_cast<int>(fx); part[x] = fx - at[x];
            }
            for (int y = 0; y < sh_; ++y) {
                const float fy = std::clamp((y + 0.5f) * th / float(sh_) - 0.5f, 0.f, float(th - 1));
                const int y0 = static_cast<int>(fy);
                const float ay = fy - y0;
                const float* a = coarse.data() + y0 * tw;
                const float* b = coarse.data() + std::min(y0 + 1, th - 1) * tw;
                for (int x = 0; x < sw_; ++x) {
                    const int x0 = at[x], x1 = std::min(x0 + 1, tw - 1);
                    const float ax = part[x];
                    back[y * sw_ + x] = (a[x0] * (1 - ax) + a[x1] * ax) * (1 - ay) + (b[x0] * (1 - ax) + b[x1] * ax) * ay;
                }
            }
            const float lock = still_hold_ > 0 ? still_hold_ : std::min(1.f, kDepthAlpha * speed_) * kEvidenceLock;
            std::vector<float> alpha_small(small.size());
            for (size_t i = 0; i < small.size(); ++i) {
                const float t = std::clamp((back[i] - kEvidLo) / std::max(1e-3f, kEvidHi - kEvidLo), 0.f, 1.f);
                // Where the picture does not change at all the base follows slower still.
                const float quiet = grow_ && hold ? std::clamp(1.f - back[i] / kEvidLo, 0.f, 1.f) : 0.f;
                const float least = lock * (1.f - kQuietLock * quiet);
                alpha_small[i] = least + (1 - least) * t;
            }
            if (grow_ && hold) measure_growth(frame_step);
            if (hold) for (size_t i = 0; i < small.size(); ++i)
                ref_small_[i] = ref_moved[i] + (small[i] - ref_moved[i]) * rate(alpha_small[i], frame_step);
            upsample(alpha_small, sw_, sh_, alpha_, w_, h_);
            alpha_map = true;
            const float dx = std::clamp(dxs * (float(w_) / float(sw_)), -kMcMaxShift, kMcMaxShift);
            const float dy = std::clamp(dys * (float(h_) / float(sh_)), -kMcMaxShift, kMcMaxShift);
            last_dx_ = dx; last_dy_ = dy;
            if (std::fabs(dx) >= 0.5f || std::fabs(dy) >= 0.5f) {
                translate(base_prev_, base_warp_, w_, h_, dx, dy);
                if (carry_full_ > 0) carry_where_moved();
                prev = &base_warp_;
            }
        }
    }
    // Bounded affine match of the current base to the previous one (moments, as the GPU path).
    started = Clock::now();
    double count = 0, sc = 0, sp = 0, sc2 = 0, sp2 = 0;
    for (size_t p = 0; p < n; ++p) {
        const float c = base_cur_[p], q = (*prev)[p];
        if (c > 0.02f && c < 0.98f && q > 0.02f && q < 0.98f) { count += 1; sc += c; sp += q; sc2 += c * c; sp2 += q * q; }
    }
    float scale = 1, bias = 0;
    if (!ruler_ && !anchored_ && count >= std::max(128.0, n * 0.05)) { // the anchor already fitted this frame to the scene
        const double mc = sc / count, mp = sp / count;
        const double vc = std::max(sc2 / count - mc * mc, 0.0), vp = std::max(sp2 / count - mp * mp, 0.0);
        if (vc > 1e-6 && vp > 1e-6) {
            scale = std::clamp(static_cast<float>(std::sqrt(vp / vc)), 1 - kAffineMaxScale, 1 + kAffineMaxScale);
            bias = std::clamp(static_cast<float>(mp - scale * mc), -kAffineMaxBias, kAffineMaxBias);
        }
    }
    if (!alpha_map) ref_small_ = small_cur_; // every pixel follows at the fixed rate
    const float fixed = rate(std::min(1.f, kDepthAlpha * speed_), frame_step);
    const bool history = grow_ && alpha_map && held_.size() == n && still_hold_ > 0; // detail of the last frame, where nothing changed
    const bool growing = grow_ && alpha_map && open_.size() == n;
    const float fade = 1.f - rate(kDetailLeave, frame_step), follow = rate(kGrowthFollow, frame_step);
    const float front = grow_ ? kFront : 1.f;
    std::vector<float> next(n);
    for (size_t p = 0; p < n; ++p) {
        const float before = (*prev)[p];
        const float aligned = std::clamp(base_cur_[p] * scale + bias, 0.f, 1.f);
        float a = alpha_map ? rate(alpha_[p], frame_step) : fixed;
        if (growing && open_[p] != 0.f) {
            // The growth seen in the picture is the movement: 1 % larger is 1 % nearer, whether or not the model noticed.
            const float by = frame_step * open_[p] * (before + kNearOffset), gap = aligned - before;
            // Where the model agrees it may go further, up to kGrowthLimit times that.
            if (gap * by > 0.f) a = std::max(a, std::min(follow, kGrowthLimit * std::fabs(by) / std::max(1e-4f, std::fabs(gap))));
            const float went = before * (1 - a) + aligned * a - before;
            float move = by > 0 ? std::max(by, went) : std::min(by, went);
            if (by * went < 0.f) {
                // Ground that a passing outline has just uncovered goes back at once: there the picture changed and the
                // model is far off. Only a little off, it is the same surface and the model has not noticed.
                const float bare = std::min(1.f, 2.5f * a) * std::clamp((std::fabs(gap) - .05f) / .06f, 0.f, 1.f);
                move = bare * went + (1 - bare) * by;
            }
            next[p] = std::clamp(before + move, 0.f, front);
        } else {
            next[p] = std::clamp(before * (1 - a) + aligned * a, 0.f, front);
        }
        const float stable = next[p];
        float detail = near_[p] - base_cur_[p];
        if (history) {
            const float old = held_[p] - base_prev_[p];
            const float change = std::fabs(old - detail), moved = std::fabs(before - base_prev_[p]);
            const float gate = std::max(change * 15.f, std::max(moved * 32.f, (alpha_[p] - .01f) * 6.f));
            detail += fade * std::clamp(1.12f - gate, 0.f, 1.f) * (old - detail);
        }
        near_[p] = std::clamp(stable + detail, 0.f, 1.f);
        // Past the front limit the output stays at the limit, but the way back starts from where the surface really is.
        if (history) held_[p] = std::clamp(stable + detail, 0.f, front);
    }
    base_prev_.swap(next);
    small_prev_.swap(small_cur_);
    have_small_ = true;
    if (still_hold_ > 0 && !history) held_ = near_;
    timing_.blend_ms = elapsed(started);
}

// open_: growth per source frame of the surface at each pixel, already weighed by how much it is believed (depth_growth.h).
void DepthStabilizer::measure_growth(int frame_step) {
    const auto started = Clock::now();
    surface_.resize(small_cur_.size());
    for (int ys = 0; ys < sh_; ++ys) for (int xs = 0; xs < sw_; ++xs) {
        const int x = std::min(w_ - 2, xs * w_ / sw_), y = std::min(h_ - 2, ys * h_ / sh_);
        const float* q = near_.data() + static_cast<size_t>(y) * w_ + x;
        surface_[static_cast<size_t>(ys) * sw_ + xs] = .25f * (q[0] + q[1] + q[w_] + q[w_ + 1]);
    }
    const bool bars = cw_ > 0;
    growth_.update(small_cur_, surface_, sw_, sh_, bars ? cx_ * sw_ / w_ : 0, bars ? cy_ * sh_ / h_ : 0,
                   bars ? (cx_ + cw_) * sw_ / w_ : sw_, bars ? (cy_ + ch_) * sh_ / h_ : sh_, frame_step);
    if (growth_.any) {
        open_.resize(static_cast<size_t>(w_) * h_);
        upsample(growth_.step_, growth_.qw, growth_.qh, open_, w_, h_);
    } else open_.clear();
    timing_.growth_ms = elapsed(started);
}

void DepthStabilizer::hold_detail(const float* rgb, int frame_step, float* near) {
    const size_t n = static_cast<size_t>(w_) * h_;
    if (previous_rgb_.size() == 3 * n && last_near_.size() == n && !last_cut_) {
        // One changed channel is sufficient, even across an isoluminant edge.
        // Reuse the base filter's scratch space after foreground growth.
        size_t p = 0;
#if defined(_M_X64) || defined(__SSE2__)
        const auto difference = [&](size_t i) {
            const auto d = _mm_sub_ps(_mm_loadu_ps(rgb + i), _mm_loadu_ps(previous_rgb_.data() + i));
            return _mm_andnot_ps(_mm_set1_ps(-0.f), d);
        };
        for (; p + 4 <= n; p += 4) {
            const auto dg_db = _mm_max_ps(difference(n + p), difference(2*n + p));
            _mm_storeu_ps(alpha_.data() + p, _mm_max_ps(difference(p), dg_db));
        }
#endif
        for (; p < n; ++p) {
            const float dr = std::fabs(rgb[p] - previous_rgb_[p]);
            const float dg = std::fabs(rgb[n + p] - previous_rgb_[n + p]);
            const float db = std::fabs(rgb[2*n + p] - previous_rgb_[2*n + p]);
            alpha_[p] = std::max(dr, std::max(dg, db));
        }
        max3x3(alpha_.data(), tmp_.data(), alpha_.data(), w_, h_, 1);
        max3x3(alpha_.data(), tmp_.data(), alpha_.data(), w_, h_, 3);
        // Release both sides of a moving contour. Decay by elapsed source
        // frames when inference cannot keep up, without waiting for future frames.
        const float keep = 1.f - rate(0.35f, frame_step);
        p = 0;
#if defined(_M_X64) || defined(__SSE2__)
        for (; p + 4 <= n; p += 4) {
            const auto motion = _mm_mul_ps(_mm_loadu_ps(alpha_.data() + p), _mm_set1_ps(255.f / 24.f));
            const auto still = _mm_max_ps(_mm_setzero_ps(), _mm_sub_ps(_mm_set1_ps(1.f), motion));
            const auto now = _mm_loadu_ps(near + p);
            const auto diff = _mm_sub_ps(_mm_loadu_ps(last_near_.data() + p), now);
            _mm_storeu_ps(near + p, _mm_add_ps(now, _mm_mul_ps(diff, _mm_mul_ps(_mm_set1_ps(keep), still))));
        }
#endif
        for (; p < n; ++p) {
            const float still = std::max(0.f, 1.f - alpha_[p] * (255.f / 24.f));
            near[p] += (last_near_[p] - near[p]) * (keep * still);
        }
    }
    previous_rgb_.assign(rgb, rgb + 3*n);
}

bool DepthCuts::suspect(const float* rgb, int frame_step) {
    step_ = std::max(1, frame_step);
    eye_.look(rgb, step_);
    return eye_.last_cut_;
}

std::vector<float> DepthCuts::small(const float* inv, float* spread) const {
    std::vector<float> whole(inv, inv + static_cast<size_t>(eye_.w_) * eye_.h_), out;
    for (auto& v : whole) if (!std::isfinite(v)) v = 0.f;
    area(whole, eye_.w_, eye_.h_, out, kLayoutW, kLayoutH);
    auto sorted = out;
    const auto at = [&](float q) { const auto nth = sorted.begin() + static_cast<long>(q * (sorted.size() - 1)); std::nth_element(sorted.begin(), nth, sorted.end()); return *nth; };
    const float low = at(0.05f);
    *spread = at(0.95f) - low;
    return out;
}

float DepthCuts::found_again() const {
    constexpr int W = 96, H = 56, B = 8, R = 14; // blocks of 8 pixels, looked for up to 14 away
    if (!eye_.have_small_ || eye_.small_prev_.size() != eye_.small_cur_.size()) return 0.f;
    std::vector<float> was, now;
    area(eye_.small_prev_, eye_.sw_, eye_.sh_, was, W, H);
    area(eye_.small_cur_, eye_.sw_, eye_.sh_, now, W, H);
    int blocks = 0, found = 0;
    for (int by = 0; by + B <= H; by += B) for (int bx = 0; bx + B <= W; bx += B) {
        float mean = 0, square = 0;
        for (int y = 0; y < B; ++y) for (int x = 0; x < B; ++x) { const float v = was[(by + y) * W + bx + x]; mean += v; square += v * v; }
        mean /= B * B;
        const float dev = square - mean * mean * B * B;
        if (dev < 9.f * B * B) continue; // no texture: it would be found anywhere
        ++blocks;
        bool hit = false;
        for (int r = 0; r <= R && !hit; ++r) for (int dy = -r; dy <= r && !hit; ++dy)
            for (int dx = -r; dx <= r; dx += dy == -r || dy == r || r == 0 ? 1 : 2 * r) { // the ring at distance r
                const int y0 = by + dy, x0 = bx + dx;
                if (y0 < 0 || x0 < 0 || y0 + B > H || x0 + B > W) continue;
                float a = 0, aa = 0, ab = 0;
                for (int y = 0; y < B; ++y) for (int x = 0; x < B; ++x) {
                    const float u = now[(y0 + y) * W + x0 + x], v = was[(by + y) * W + bx + x];
                    a += u; aa += u * u; ab += u * v;
                }
                const float other = aa - a * a / (B * B), both = ab - a * mean;
                if (other > 0 && both > 0 && both * both > 0.64f * other * dev) { hit = true; break; } // correlation above 0.8
            }
        found += hit;
    }
    return blocks > 5 ? static_cast<float>(found) / blocks : 0.f;
}

bool DepthCuts::confirm(const float* alone) const {
    if (layout_.empty()) return true;
    float spread = 0;
    const auto now = small(alone, &spread);
    // A black or white frame has no depth and no scene of its own: the one before waits for what comes after it.
    if (!(spread > DepthStabilizer::kFlatBand * spread_)) return false;
    if (found_again() < kFoundAgain) return true;
    double a = 0, b = 0, aa = 0, bb = 0, ab = 0;
    for (size_t i = 0; i < now.size(); ++i) { const double u = now[i], v = layout_[i]; a += u; b += v; aa += u * u; bb += v * v; ab += u * v; }
    const double n = static_cast<double>(now.size()), va = aa - a * a / n, vb = bb - b * b / n;
    return !(va > 0 && vb > 0 && ab - a * b / n > kSameLayout * std::sqrt(va * vb));
}

void DepthCuts::settle(bool cut, const float* inv) {
    const bool suspected = eye_.last_cut_;
    eye_.last_cut_ = cut;
    eye_.settle(step_, suspected && !cut);
    float spread = 0;
    auto now = small(inv, &spread);
    if (!cut && !layout_.empty() && !(spread > DepthStabilizer::kFlatBand * spread_)) return; // see confirm()
    layout_.swap(now); spread_ = spread;
    eye_.small_prev_ = eye_.small_cur_; eye_.have_small_ = true;
}

void DepthStabilizer::ease_far(float* near) const {
    if (!far_ease_ || !(floor_ > 0)) return;
    const float gain = std::clamp(depth_ / floor_, 0.f, 1.f);
    const size_t n = static_cast<size_t>(w_) * h_;
    for (size_t p = 0; p < n; ++p) near[p] *= gain * (1.f - press_ * std::max(1.f - near[p] / kFarKnee, 0.f));
}

void DepthStabilizer::open_far(const float* near) {
    press_ = kFarPress;
    if (!far_ease_ || !far_wide_ || !(floor_ > 0)) return;
    // The near map is smooth: every fourth row and column of the picture (no bars) place its upper quartile well enough.
    const int x0 = cw_ > 0 ? cx_ : 0, y0 = cw_ > 0 ? cy_ : 0, x1 = cw_ > 0 ? cx_ + cw_ : w_, y1 = cw_ > 0 ? cy_ + ch_ : h_;
    std::vector<float> seen;
    seen.reserve(static_cast<size_t>((x1 - x0) / 4 + 1) * ((y1 - y0) / 4 + 1));
    for (int y = y0; y < y1; y += 4) for (int x = x0; x < x1; x += 4) seen.push_back(near[y * w_ + x]);
    if (seen.empty()) return;
    const auto quartile = seen.begin() + seen.size() * 3 / 4;
    std::nth_element(seen.begin(), quartile, seen.end());
    // Measured as it would be shown with the whole press.
    const float shown = *quartile * std::clamp(depth_ / floor_, 0.f, 1.f) * (1.f - kFarPress * std::max(1.f - *quartile / kFarKnee, 0.f));
    press_ *= 1.f - kFarSpare * std::clamp((kFarClose - shown) / (kFarClose - kFarWide), 0.f, 1.f);
}

void DepthStabilizer::look(const float* rgb, int frame_step) {
    const auto started = Clock::now();
    const bool candidate = scene_cut(rgb, frame_step);
    compared_ = have_ref_ && hist_distance_ > 0;
    timing_.scene_ms = elapsed(started);
    motion(rgb);
    since_cut_ = std::min(since_cut_ + frame_step, 1 << 20);
    const float jump = hist_distance_ - previous_distance_;
    // Colour: a cut changes the colours at once and the picture with them; slow drift (fire,
    // a lamp coming on) crosses the threshold against the trailing reference with little change.
    last_cut_ = candidate && (jump >= kCutJump || mc_residual_ > kCutResidual);
    // Picture: a residual well above the shot's level, or a smaller rise with a colour jump.
    const bool rise = residual_level_ <= 0 || mc_residual_ > kCutResidualRise * residual_level_ ||
                      (mc_residual_ > kCutResidualRiseWithJump * residual_level_ && jump >= kCutResidualJump);
    if (!last_cut_ && since_cut_ > kCutResidualHold && mc_residual_ > kCutResidual && rise && hist_distance_ > kCutResidualDistance)
        last_cut_ = true;
    // A scene whose picture has not changed has not ended: in a near-black shot hue and saturation are
    // noise, and the colour distance jumped with a gray change below 1 of 255.
    if (last_cut_ && have_small_ && mc_residual_ < kCutMinResidual) last_cut_ = false;
}

void DepthStabilizer::settle(int frame_step, bool denied) {
    if (denied) { // the picture jumped, but the scene goes on: compare with how it looks now
        last_cut_ = false; ref_hist_ = hist_; cooldown_left_ = 0; since_cut_ = 0; residual_level_ = mc_residual_;
        previous_distance_ = 0.f;
        return;
    }
    // A cut re-seeds the reference; PTMediaServer then resets the detector (and its cooldown) and
    // steps it again on the same frame, so no cooldown follows a cut.
    if (last_cut_) { ref_hist_ = hist_; cooldown_left_ = 0; }
    else if (compared_) follow_reference(frame_step);
    previous_distance_ = last_cut_ ? 0.f : hist_distance_;
    if (last_cut_) residual_level_ = 0;
    else if (mc_residual_ > 0) {
        const float r = rate(kCutResidualLevelRate, frame_step);
        residual_level_ = residual_level_ > 0 ? residual_level_ * (1 - r) + mc_residual_ * r : mc_residual_;
    }
    if (last_cut_) since_cut_ = 0;
}

void DepthStabilizer::process(const float* inv, const float* rgb, int frame_step, float* near) {
    const size_t n = static_cast<size_t>(w_) * h_;
    frame_step = std::max(1, frame_step);
    timing_ = {};
    const int known = known_cut_;
    known_cut_ = -1;
    if (known < 0) {
        look(rgb, frame_step);
        settle(frame_step);
    } else {
        motion(rgb);
        last_cut_ = known > 0;
    }
    if (last_cut_) { growth_.clear(); open_.clear(); }
    if (last_cut_) { have_band_ = false; initialized_ = false; have_small_ = false; have_scale_ = false; ++cuts_; }
    // A flat first estimate after a cut has no valid detail to repeat.
    if (last_cut_ && detail_hold_) { previous_rgb_.clear(); last_near_.clear(); }
    auto started = Clock::now();
    band(inv, frame_step);
    timing_.band_ms = elapsed(started);
    if (flat_ && last_near_.size() == n) {
        // The previous frames' picture stays the motion reference; the gap counts as elapsed frames.
        ++flat_frames_;
        std::copy(last_near_.begin(), last_near_.end(), near);
        ease_far(near);
        return;
    }
    if (!have_band_ || flat_) { std::fill(near, near + n, 0.f); have_band_ = false; initialized_ = false; last_near_.clear(); return; }
    const bool opening = !initialized_;
    depth_ = initialized_ ? depth_ + (hi_ - lo_ - depth_) * rate(kFarFollow, frame_step) : hi_ - lo_;
    if (!initialized_) have_scale_ = false;
    if (!anchor(inv, frame_step)) {
        const float s = range() > 1e-12f ? 1.f / range() : 0.f;
        for (size_t p = 0; p < n; ++p)
            near_[p] = std::isfinite(inv[p]) ? std::clamp((inv[p] - lo_) * s, 0.f, 1.f) : 0.f;
    }
    started = Clock::now();
    stabilize(frame_step);
    timing_.stabilize_ms = elapsed(started);
    // soft_shift: grow the foreground by round(w / 512) (at least 1) so the gap is bounded by background.
    const int r = dilation_ >= 0 ? dilation_ : std::max(1, static_cast<int>(std::lround(w_ / 512.0)));
    started = Clock::now();
    if (r == 0) {
        std::copy(near_.begin(), near_.end(), near);
    } else if (r == 1) {
        max3x3(near_.data(), tmp_.data(), near, w_, h_, 1);
    } else {
        for (int y = 0; y < h_; ++y) for (int x = 0; x < w_; ++x) {
            float m = 0;
            for (int dy = -r; dy <= r; ++dy) for (int dx = -r; dx <= r; ++dx)
                m = std::max(m, near_[std::clamp(y + dy, 0, h_ - 1) * w_ + std::clamp(x + dx, 0, w_ - 1)]);
            near[y * w_ + x] = m;
        }
    }
    timing_.dilation_ms = elapsed(started);
    if (detail_hold_) {
        started = Clock::now();
        hold_detail(rgb, frame_step, near);
        timing_.detail_ms = elapsed(started);
    }
    last_near_.assign(near, near + n);
    if (opening) open_far(near);
    ease_far(near);
}

} // namespace quest
