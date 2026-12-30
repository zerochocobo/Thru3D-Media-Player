#pragma once

// How fast each surface grows or shrinks in the picture (2D->3D near maps, depth_stabilizer.cpp). A person who comes
// twice as near is twice as tall; a depth estimate that wanders by itself leaves the outline where it was. Only the
// picture is measured here, the depth map just says which cells belong together.
//
// On the half-size gray grid: brightness constancy with a shift and a zoom in width and in height per surface
// (Ix u + Iy v + It = 0, u = tx + ex X, v = ty + ey Y; who turns gets narrower only, who comes nearer grows both ways),
// the normal equations summed in cells of picture position x depth, blurred, and kept for some frames.
// Against points tracked in stereo films the sign is right nearly always and the size within about a fifth
// of the measured growth.

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <utility>
#include <vector>
#if defined(_M_X64) || defined(__SSE2__)
#include <emmintrin.h>
#endif

namespace quest::growth {
struct Field {
    static constexpr int kCell = 12, kBins = 12, kN = 16;
    static constexpr float kKeep = .82f, kUnit = 16.f; // per frame; grid pixels per unit of X
    static constexpr float kSeen = .001f, kLow = .002f, kHigh = .0045f, kSure = 7.f; // zoom per frame; standard errors
    static constexpr float kStay = 25.f, kLeast = 60.f, kLed = .993f, kFull = 1.f, kTie = 40.f, kSame = .2f, kLast = .1f, kFrom = .55f, kTo = .85f; // share of the last third of a second that has to agree
    static constexpr float kPrecise = .0012f; // zoom per frame: standard error of a cell that may vote on the picture's own zoom
    int w = 0, h = 0, gx = 0, gy = 0, qw = 0, qh = 0; bool any = false, follow_on = false; float whole = 0; // the zoom the whole picture shares: a camera moving in is not someone walking up
    // led: moved by this test within the last seconds, so no longer where the network has it.
    // rate, sure, open, speed and stay are kept for each 2 x 2 block of the grid (qw x qh).
    std::vector<float> sum, part, tmp, last, cur, rate, sure, open, speed, stay, step_, dx, dy, dt, line, row, box, both, held, lasting, led; std::vector<std::pair<float,float>> votes; std::vector<unsigned char> busy, near_busy;
    void clear() { std::fill(sum.begin(), sum.end(), 0.f); last.clear(); std::fill(open.begin(), open.end(), 0.f); std::fill(speed.begin(), speed.end(), 0.f); std::fill(lasting.begin(), lasting.end(), 0.f); std::fill(led.begin(), led.end(), 0.f); follow_on = false; std::fill(stay.begin(), stay.end(), 0.f); }
    // Was the surface at this point of the small grid moved within the last seconds? 0..1
    float led_at(int x, int y) const { return follow_on ? led[size_t(std::min(y/2, qh-1))*qw + std::min(x/2, qw-1)] : 0.f; }
    // d += a * s over one cell
    static void add(float* d, const float* s, float a, int n) {
#if defined(_M_X64) || defined(__SSE2__)
        const __m128 f = _mm_set1_ps(a); for (int k = 0; k < n; k += 4) _mm_storeu_ps(d+k, _mm_add_ps(_mm_loadu_ps(d+k), _mm_mul_ps(f, _mm_loadu_ps(s+k))));
#else
        for (int k = 0; k < n; ++k) d[k] += a*s[k];
#endif
    }
    static void smooth(const float* s, float* d, float* t, int w, int h) {
        for (int y = 0; y < h; ++y) {
            const float* a = s + size_t(y)*w; float* o = t + size_t(y)*w;
            o[0] = .75f*a[0] + .25f*a[1]; o[w-1] = .75f*a[w-1] + .25f*a[w-2];
            for (int x = 1; x < w-1; ++x) o[x] = .25f*a[x-1] + .5f*a[x] + .25f*a[x+1];
        }
        for (int y = 0; y < h; ++y) {
            const float *a = t + size_t(std::max(0,y-1))*w, *b = t + size_t(y)*w, *c = t + size_t(std::min(h-1,y+1))*w; float* o = d + size_t(y)*w;
            for (int x = 0; x < w; ++x) o[x] = .25f*a[x] + .5f*b[x] + .25f*c[x];
        }
    }
    float* at(std::vector<float>& v, int x, int y, int b) { return v.data() + size_t(kN)*((size_t(y)*gx + x)*kBins + b); }
    // Signed, 0..1: well above the noise and, while the camera itself moves in or out, clearly more than the picture's own zoom.
    float believe(float absolute, float s) const {
        const float e = absolute - whole, size = std::fabs(e); if (size <= kSeen || s <= .5f*kSure) return 0.f;
        const float b = std::min(1.f,(s-.5f*kSure)/(.5f*kSure))*std::min(1.f,(size-kSeen)/(kLow-kSeen))*std::clamp((size-std::fabs(whole))/(.5f*std::fabs(whole)+.0005f),0.f,1.f);
        return e < 0 ? -b : b;
    }
    void blur(std::vector<float>& v, int axis) { // 1 2 1
        const size_t hop = size_t(kN)*(axis == 0 ? kBins : axis == 1 ? kBins*gx : 1), len = axis == 0 ? gx : axis == 1 ? gy : kBins, all = v.size();
        tmp = v; const float* t = tmp.data(); float* d = v.data();
        // A run of `hop` floats at a time: the first and the last along the axis have one neighbour.
        for (size_t base = 0; base < all; base += hop*len) for (size_t p = 0; p < len; ++p) {
            const float* o = t + base + p*hop; float* q = d + base + p*hop;
            if (p > 0 && p+1 < len) for (size_t k = 0; k < hop; ++k) q[k] = o[k] + .5f*(o[k-hop] + o[k+hop]);
            else if (len > 1) { const float* e = p ? o - hop : o + hop; for (size_t k = 0; k < hop; ++k) q[k] = o[k] + .5f*e[k]; }
        }
    }
    // gray 0..255 and depth 0..1 on the half-size grid; the picture is x0..x1, y0..y1.
    void update(const std::vector<float>& gray, const std::vector<float>& z, int width, int height, int x0, int y0, int x1, int y1, int step) {
        const size_t n = size_t(width)*height;
        if (w != width || h != height) { w = width; h = height; gx = (w+kCell-1)/kCell; gy = (h+kCell-1)/kCell; sum.assign(size_t(kN)*gx*gy*kBins, 0.f); lasting.assign(size_t(gx)*gy*kBins, 0.f); qw = w/2; qh = h/2; const size_t m = size_t(qw)*qh; for (auto* v : {&rate,&sure,&both,&held,&led,&open,&step_,&speed,&stay,&row,&box}) v->assign(m,0.f); last.clear(); }
        cur.resize(n); line.resize(n); smooth(gray.data(), cur.data(), line.data(), w, h);
        const float keep = std::pow(kKeep, float(step));
        for (float& v : sum) v *= keep;
        dx.assign(n,0.f); dy.assign(n,0.f); dt.assign(n,0.f);
        if (last.size() == n) {
            const float cx = .5f*w, cy = .5f*h;
            const float per = 1.f/step; const int xa = std::max(1,x0+1), xb = std::min(w-1,x1-1);
            for (int y = std::max(1,y0+1); y < std::min(h-1,y1-1); ++y) {
                const float *c = cur.data()+size_t(y)*w, *l = last.data()+size_t(y)*w; float *gx1 = dx.data()+size_t(y)*w, *gy1 = dy.data()+size_t(y)*w, *gt = dt.data()+size_t(y)*w;
                for (int x = xa; x < xb; ++x) gx1[x] = .25f*(c[x+1]-c[x-1]+l[x+1]-l[x-1]);
                for (int x = xa; x < xb; ++x) gy1[x] = .25f*(c[x+w]-c[x-w]+l[x+w]-l[x-w]);
                for (int x = xa; x < xb; ++x) gt[x] = (c[x]-l[x])*per;
                const float Y = (y-cy)/kUnit; float* cells = at(sum,0,y/kCell,0);
                for (int x = xa; x < xb; ++x) {
                const float ix = gx1[x], iy = gy1[x], it = gt[x], q = ix*ix + iy*iy;
                if (q < .5f && it*it < 1.f) continue;
                // More than about one and a half pixels between two frames is outside this linear model.
                const float weight = 1.f/((1.f + it*it*(1.f/144))*(1.f + q*(1.f/400)));
                const float X = (x-cx)/kUnit, ia = ix*X, ib = iy*Y;
                const float v[kN] = {ix*ix, ix*iy, iy*iy, ix*ia, iy*ia, ix*ib, iy*ib, ia*ia, ia*ib, ib*ib, 1.f, it*it, -ix*it, -iy*it, -ia*it, -ib*it};
                const float b = std::clamp(z[size_t(y)*w+x],0.f,1.f)*(kBins-1); const int b0 = std::min(int(b),kBins-2); const float f = b-b0;
                float* p = cells + size_t(kN)*(size_t(x/kCell)*kBins + b0);
                add(p, v, weight*(1-f), kN); add(p+kN, v, weight*f, kN);
                }
            }
        }
        last.swap(cur); // both hold this frame's size; cur is overwritten next time
        part = sum; blur(part,0); blur(part,1); blur(part,0); blur(part,1); blur(part,2);
        // Zoom of each cell, then its sureness; stored over the first two slots.
        votes.clear();
        for (size_t c = 0; c < part.size(); c += kN) {
            float* p = part.data()+c; float e = 0, s = 0, tx = 0, ty = 0, se = 1.f, same = 0;
            if (p[10] > kLeast) {
                // Take the shift out first, then solve for the two zooms.
                const float l = .02f*p[10], a = p[0]+l, d = p[2]+l, b = p[1], det = 1.f/(a*d-b*b);
                const float ax_ = (d*p[3]-b*p[4])*det, ay_ = (a*p[4]-b*p[3])*det, bx_ = (d*p[5]-b*p[6])*det, by_ = (a*p[6]-b*p[5])*det;
                const float aa = p[7]-ax_*p[3]-ay_*p[4], ab = p[8]-ax_*p[5]-ay_*p[6], bb = p[9]-bx_*p[5]-by_*p[6], na = p[14]-ax_*p[12]-ay_*p[13], nb = p[15]-bx_*p[12]-by_*p[13];
                const float S = aa+2*ab+bb, num = na+nb;
                if (S > 1e-3f) {
                    const float zoom = num/S; tx = (d*p[12]-b*p[13])*det; ty = (a*p[13]-b*p[12])*det;
                    const float noise = (std::max(0.f, p[11]-tx*p[12]-ty*p[13]-zoom*num)/p[10]+.35f)*2.f;
                    e = num/(S + .15f*p[10])/kUnit; tx -= (ax_+bx_)*e*kUnit; ty -= (ay_+by_)*e*kUnit; s = std::fabs(num)/std::sqrt(S*noise); se = std::sqrt(noise/S)/kUnit;
                    // Where only one of the two can be measured, the other is taken to equal it (tied by kTie).
                    const float t = noise*kTie, pa = std::max(aa,0.f)+t, pb = std::max(bb,0.f)+t, pc = ab-t, q = pa*pb-pc*pc;
                    const float ex = (pb*na-pc*nb)/q, ey = (pa*nb-pc*na)/q, even = ex*ey > 0 && ex*zoom > 0 ? std::min(std::fabs(ex),std::fabs(ey))/std::max(std::fabs(ex),std::fabs(ey)) : 0.f;
                    same = std::clamp((even-kSame)/.3f,0.f,1.f);
                }
            }
            if (s > 0 && se < kPrecise) votes.emplace_back(e, p[10]);
            p[0] = e*s; p[1] = s; p[2] = s > 0 ? 1.f : 0.f; p[3] = tx*s; p[4] = ty*s; p[5] = same*s;
        }
        whole = 0;
        if (!votes.empty()) {
            std::sort(votes.begin(), votes.end()); float total = 0, run = 0; for (const auto& v : votes) total += v.second;
            for (const auto& v : votes) { run += v.second; if (run >= .5f*total) { whole = v.first; break; } }
        }
        // Somebody who comes nearer keeps coming; a misreading comes and goes, or changes sign. Kept with the surface
        // (position and depth), so that ground a growing body has only just covered does not start from nothing.
        const float learn = 1.f - std::pow(1.f-kLast, float(step));
        for (size_t c = 0; c < lasting.size(); ++c) {
            float* p = part.data()+c*kN; const float s = p[1], e = s > 0 ? p[0]/s : 0.f, same = s > 0 ? p[5]/s : 0.f;
            lasting[c] += (same*believe(e, s) - lasting[c])*learn; p[6] = lasting[c]*s;
        }
        const float fade = std::pow(.86f, float(step));
        // Only next to cells that might be growing is a closer look worth its time. Each cell answers for the
        // eight whose corner it is, as the look up below blends eight.
        busy.assign(part.size()/kN, 0); near_busy.assign(busy.size(), 0); bool some = false;
        for (size_t c = 0; c < busy.size(); ++c) { const float* p = part.data()+c*kN; busy[c] = p[1] > .25f*kSure && std::fabs(p[0]-whole*p[1]) > .5f*kLow*p[1]; some |= busy[c] != 0; }
        if (some) for (int y = 0; y+1 < gy; ++y) for (int x = 0; x+1 < gx; ++x) for (int b = 0; b+1 < kBins; ++b) {
            const unsigned char* c = busy.data() + (size_t(y)*gx + x)*kBins + b; const size_t r = kBins, d = size_t(gx)*kBins;
            near_busy[(size_t(y)*gx + x)*kBins + b] = c[0]|c[1]|c[r]|c[r+1]|c[d]|c[d+1]|c[d+r]|c[d+r+1];
        }
        const size_t m = size_t(qw)*qh; line.resize(m); any = false; follow_on = false; const float remember = std::pow(kLed, float(step));
        for (int y = 0; y < qh; ++y) for (int x = 0; x < qw; ++x) {
            const size_t i = size_t(y)*qw + x, i0 = size_t(2*y)*w + 2*x; const size_t four[4] = {i0, i0+1, i0+w, i0+w+1};
            const float zz = .25f*(z[four[0]]+z[four[1]]+z[four[2]]+z[four[3]]);
            const float fx = std::clamp((2*x+1.f)/kCell-.5f,0.f,gx-1.f), fy = std::clamp((2*y+1.f)/kCell-.5f,0.f,gy-1.f), fb = std::clamp(zz,0.f,1.f)*(kBins-1);
            const int ax = std::min(int(fx),gx-2), ay = std::min(int(fy),gy-2), ab = std::min(int(fb),kBins-2);
            if (!near_busy[(size_t(ay)*gx + ax)*kBins + ab]) { rate[i] = whole; sure[i] = 0; held[i] = 0; line[i] = 0; continue; }
            const float lx = fx-ax, ly = fy-ay, lb = fb-ab, wx[2] = {1-lx,lx}, wy[2] = {1-ly,ly}, wb[2] = {1-lb,lb};
            float got[8] = {};
            for (int k = 0; k < 8; ++k) {
                add(got, at(part, ax+(k&1), ay+((k>>1)&1), ab+(k>>2)), wx[k&1]*wy[(k>>1)&1]*wb[k>>2], 8);
            }
            const float s = got[1], per = s > 1e-6f ? 1.f/s : 0.f, e = got[0]*per, u = got[3]*per, v = got[4]*per;
            rate[i] = e; sure[i] = got[2] > 1e-6f ? s/got[2] : 0.f; both[i] = got[5]*per; held[i] = got[6]*per;
            // Does this very spot follow its surface, or does it stand still? Squared misfit of no motion minus
            // that of the surface's motion: far below zero, a pattern is seen here and it stayed.
            const float mx = u + e*(2*x+.5f-.5f*w), my = v + e*(2*y+.5f-.5f*h); float sum4 = 0;
            for (size_t f : four) { const float move = dx[f]*mx + dy[f]*my; sum4 += std::clamp(-move*(2.f*dt[f] + move), -30.f, 30.f); }
            line[i] = sum4;
        }
        // Box the evidence over 5 x 5 blocks (10 x 10 of the grid, scaled to the 9 x 9 it was tuned with) and over time.
        const int r = 2;
        for (int y = 0; y < qh; ++y) { const float* a = line.data()+size_t(y)*qw; float t5 = 0; for (int x = -r; x <= r; ++x) t5 += a[std::clamp(x,0,qw-1)]; for (int x = 0; x < qw; ++x) { row[size_t(y)*qw+x] = t5; t5 += a[std::min(qw-1,x+r+1)] - a[std::max(0,x-r)]; } }
        for (int y = 0; y < qh; ++y) { float* o = box.data()+size_t(y)*qw; std::fill(o,o+qw,0.f); for (int k = -r; k <= r; ++k) { const float* a = row.data()+size_t(std::clamp(y+k,0,qh-1))*qw; for (int x = 0; x < qw; ++x) o[x] += a[x]; } }
        for (size_t i = 0; i < m; ++i) {
            stay[i] = stay[i]*keep + .81f*box[i];
            const float e = rate[i] - whole, sign = both[i]*std::clamp(1.f + stay[i]/kStay, 0.f, 1.f)*believe(rate[i], sure[i]); float o = 0;
            if (sign*held[i] > 0) o = sign*std::clamp((std::fabs(held[i])-kFrom)/(kTo-kFrom),0.f,1.f)*std::clamp((std::fabs(e)-kLow)/(kHigh-kLow),0.f,1.f);
            const float was = open[i]*fade; const bool fresh = std::fabs(o) >= std::fabs(was);
            open[i] = fresh ? o : was; speed[i] = fresh ? std::fabs(e) : speed[i]*fade;
            if (std::fabs(open[i]) < 1e-3f) open[i] = 0; else any = true;
            led[i] = std::max(std::min(1.f,2.f*std::fabs(open[i])), led[i]*remember); if (led[i] > .02f) follow_on = true; else led[i] = 0;
            step_[i] = std::clamp(kFull*open[i],-1.f,1.f)*speed[i]; // signed growth per frame, already weighed by how much it is believed
        }
    }
};
} // namespace quest::growth
