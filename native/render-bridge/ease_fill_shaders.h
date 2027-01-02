// Layered 2D->3D fill ("eased band", research/photo_edge_halo/fill_ease.py) for the GPU, 2026-11-30.
// Shared by render_bridge.cpp (video fill) and tools/fill_bench/bench.cpp (timing off the app).
// Not a source map per frame: per near map, one small pass writes the "lifted near" N' of each eye at
// a fraction of the eye size (the near map with real steps one column wide, and the far side beside a
// step raised so that it follows the near side into the hole it opens); per video frame, one pass
// finds each output texel's source by a short search over N', nearest surface first.
//   ease_window_body      model size, RGBA8: snap window low/high, highest near in reach, flatness of the picture
//   ease_lift_fragment    eye size / scale, RGBA8: N' left eye, N' right eye, highest near in reach
//   ease_down_fragment, ease_across_fragment  same size: the far side's shift made continuous down the image
//   ease_frame_body       pair size: the picture
// After warp_frame_2d / warp_frame_oes (the source sampler).
// A turned screen (GitHub issue 18): the caller turns the near map and the content rectangle (clockwise
// quarter turns, render_bridge.cpp ease_pair) and the whole fill runs on the turned picture's rows; only the
// picture is read through `turns` (unturn) and the pair texel is placed back in the source's orientation.
static const char* ease_window_body = R"GLSL(
uniform highp sampler2D near_map; // R8 pair mask; the left half is read
uniform vec2 uv_scale;
uniform ivec2 model;
uniform vec4 content;  // model = content.xy + eye_uv * content.zw
uniform int win;       // snap window, model columns
uniform int reach;     // parallax reach, model columns
uniform float eps;     // luma contrast across a model column at which a column counts half flat
uniform int turns;     // clockwise quarter turns of the picture the fill runs on
uniform vec2 source_size;
uniform vec4 trim;
out vec4 result;
vec2 unturn(vec2 p) { return turns == 1 ? vec2(p.y, 1.0 - p.x) : turns == 2 ? vec2(1.0) - p : turns == 3 ? vec2(1.0 - p.y, p.x) : p; }
float tap(int x, int y) { return texelFetch(near_map, ivec2(x, y), 0).r; }
float luma(vec2 uv) {
    vec2 edge = vec2(0.5) / source_size;
    vec2 p = clamp(unturn(uv), trim.xy + edge, vec2(1.0) - trim.zw - edge);
    return dot(texture(source, p * uv_scale).rgb, vec3(0.299, 0.587, 0.114));
}
void main() {
    ivec2 a = ivec2(gl_FragCoord.xy);
    ivec2 lo = ivec2(ceil(content.xy * vec2(model) - 0.5));
    ivec2 hi = max(lo, ivec2(floor((content.xy + content.zw) * vec2(model) - 0.5)));
    int ay = clamp(a.y, lo.y, hi.y);
    float l = 2.0, h = -1.0, f = -1.0;
    for (int d = -win; d <= win; ++d) {
        float u = tap(clamp(a.x + d, lo.x, hi.x), ay);
        l = min(l, u); h = max(h, u);
    }
    // The reach high only says whether a step may be within a band's width of here (the lift pass skips
    // the texels where none is): every second column is enough, a near thing is wider than one column.
    f = h;
    for (int d = win + 1; d <= win + reach; d += 2)
        f = max(f, max(tap(clamp(a.x + d, lo.x, hi.x), ay), tap(clamp(a.x - d, lo.x, hi.x), ay)));
    // Flatness: the picture's horizontal contrast at the model's scale over three rows, so rows agree.
    vec2 uv = ((vec2(a) + 0.5) / vec2(model) - content.xy) / content.zw;
    vec2 d = vec2(0.5, 1.0) / (vec2(model) * content.zw);
    float e = 0.0;
    for (int j = -1; j <= 1; ++j)
        e += abs(luma(uv + vec2(d.x, float(j) * d.y)) - luma(uv + vec2(-d.x, float(j) * d.y)));
    result = vec4(l, h, f, eps / (e / 3.0 + eps));
}
)GLSL";

static const char* ease_lift_fragment = R"GLSL(#version 300 es
precision highp float; precision highp int;
uniform highp sampler2D near_map; // R8 pair mask (linear sampler); the left half is read
uniform sampler2D window;         // ease_window_fragment (linear sampler)
uniform ivec2 model;
uniform vec4 content;
uniform vec2 out_size;  // this pass's target
uniform float eye_w;    // eye width in px
uniform float half_px;  // half the maximum parallax in eye px
uniform float rho;      // band width over (hole + rim)
uniform float rim;      // far columns beside the contour that are dropped, px
uniform float tau;      // window range at which a step starts to count
uniform float bias;     // snap threshold inside the window: below 0.5 the near side grows
uniform float step0;    // near difference between neighbouring model columns that is a step
uniform float grow;     // px the near side grows
uniform float rise;     // px the near side grows up and down the rows only
out vec4 result;
// The near map with real steps one column wide; w: the window texel (low, high, reach high, flatness).
float crisp(vec2 uv, out vec4 w) {
    vec2 m = vec2(model);
    vec2 q = clamp(content.xy + uv * content.zw, vec2(0.5) / m, vec2(1.0) - vec2(0.5) / m);
    float n = texture(near_map, vec2(q.x * 0.5, q.y)).r;
    w = texture(window, q);
    float l = min(w.r, n), h = max(w.g, n);
    float g = clamp((h - l - tau) / tau, 0.0, 1.0);
    return n + (((n - l) >= bias * (h - l) ? h : l) - n) * g * g * (3.0 - 2.0 * g);
}
// How much nearer this far texel is drawn (near units) so that it follows the near side that begins
// within reach in direction dir. The hole of w px is taken up over a band of rho (w + rim) px, more
// where the picture is flat, fading to nothing at the band's far end.
float lift(vec2 uv, float nc, float flat0, float wmax, float dir) {
    float texel = 1.0 / (content.z * float(model.x)); // one model column in eye uv
    float tp = texel * eye_w;                          // and in eye px
    int steps = int(ceil((rim + rho * (wmax + rim)) / tp)) + 1;
    float prev = nc, top = nc, base = nc, a = 0.5 * flat0, b = 0.0, more = 0.0, flat1 = flat0, peak = nc; int k = 0, last = 0; bool found = false; vec4 w;
    for (int i = 1; i <= 48; ++i) {
        if (i > steps) break;
        float c = crisp(uv + vec2(dir * float(i) * texel, 0.0), w);
        // A step concerns this texel only while nothing from here to it (this texel included) is already
        // as near as halfway up it: the scan also passes steps of things beyond a gap this texel is in front of.
        if (found && i == last + 1 && c > prev + step0) { top = c; last = i; } // a soft edge still rising: one step, not two
        else if (c > prev + step0 && peak < prev + 0.5 * (c - prev)) {
            if (!found) { top = c; base = prev; k = i; found = true; last = i; }
            else {
                // A further step behind the first one (a person behind a fence picket): its hole is taken
                // up here too, by the plain eased profile, so what stands between follows as a piece.
                // Not through anything already as near as halfway up that step: the band ends there.
                float h2 = half_px * (c - prev), n2 = h2 + rim, b2 = rho * n2, s2 = ((float(i) - 0.5) * tp - rim) / b2;
                if (s2 < 1.0) more += n2 * (1.0 - s2) * (1.0 - s2);
            }
        }
        if (!found) { a += w.a; b += float(i) * w.a; flat1 = w.a; }
        peak = max(peak, c); prev = c;
    }
    more /= half_px;
    prev = base;
    if (!found) return more;
    float lo = float(k - 1), hi = float(k), mid = 0.5 * (prev + top);
    for (int i = 0; i < 3; ++i) {
        float t = 0.5 * (lo + hi);
        if (crisp(uv + vec2(dir * t * texel, 0.0), w) > mid) hi = t; else lo = t;
    }
    float u = 0.5 * (lo + hi) * tp;            // px from the contour
    float hole = half_px * (top - prev);
    float need = hole + rim, band = rho * need, far = rim + band;
    if (u >= far) return more;
    // never past the near side itself: a texel part way up a soft edge already stands nearer than the far level
    float room = max(top - nc, 0.0);
    if (u <= rim) return min((u + hole) / half_px, room) + more; // dropped columns fold onto the contour
    // weight (1 - s) * flatness, s = (v - rim) / band, integrated from the contour to here and on to the
    // band's end. Samples stand a model column apart; the ends are taken by their fraction of a column,
    // or the lift would step each time the texel crosses a column (stripes down the band).
    float cut = u / tp - (float(k) - 0.5);       // what the last sample before the contour covers beyond its own column
    a += cut * flat1; b += cut * float(k - 1) * flat1;
    float here = a * (1.0 - (u - rim) / band) + b * tp / band;
    float rest = 0.5 * (1.0 - (u - rim) / band) * flat0;
    for (int i = 1; i <= 48; ++i) {
        float v = u + float(i) * tp, part = clamp((far - v) / tp + 0.5, 0.0, 1.0);
        if (part <= 0.0) break;
        vec2 m = vec2(model);
        vec2 q = clamp(content.xy + (uv - vec2(dir * float(i) * texel, 0.0)) * content.zw, vec2(0.5) / m, vec2(1.0) - vec2(0.5) / m);
        rest += part * clamp(1.0 - (v - rim) / band, 0.0, 1.0) * texture(window, q).a;
    }
    return min(need * rest / max(here + rest, 1e-4) / half_px, room) + more;
}
void main() {
    vec2 uv = gl_FragCoord.xy / out_size;
    vec4 w, e; float nc = crisp(uv, w);
    float wmax = half_px * (w.b - nc), l = 0.0, r = 0.0;
    // The near side grown by `grow` px (iw3's edge dilation): the cut falls on the far side's picture, and
    // the teeth a snapped contour has from one model row to the next are closed.
    vec2 g = vec2(grow / eye_w, grow / eye_w * out_size.x / out_size.y);
    float grown = nc;
    if (grow > 0.0) grown = max(max(crisp(uv + vec2(g.x, 0.0), e), crisp(uv - vec2(g.x, 0.0), e)), max(crisp(uv + vec2(0.0, g.y), e), crisp(uv - vec2(0.0, g.y), e)));
    // Up and down only: the model's contour along the rows (the top of a head) lies a row or two inside the
    // thing and falls over as many rows, and a row has no hole to show where it is. The rows of the thing
    // left outside would move with what is behind it: the top of the head cut off and drawn beside it.
    // Grown over them, the thing is whole and a strip of what is behind moves with it instead.
    if (rise > 0.0) {
        float gy = rise / eye_w * out_size.x / out_size.y;
        for (int i = 1; i <= 3; ++i) grown = max(grown, max(crisp(uv + vec2(0.0, gy * float(i) / 3.0), e), crisp(uv - vec2(0.0, gy * float(i) / 3.0), e)));
    }
    if (wmax >= max(1.0, half_px * step0)) { l = lift(uv, nc, w.a, wmax, 1.0); r = lift(uv, nc, w.a, wmax, -1.0); }
    // the lift belongs to the texel's own near; a texel the near side has grown over stands at the near side's
    result = vec4(min(max(grown, nc + l), 1.0), min(max(grown, nc + r), 1.0), max(w.b, max(nc, grown)), max(nc, grown));
}
)GLSL";

// Where a contour runs along the rows (the top of a head) one row has no hole and the next shifts its far
// side by the hole's whole width: a line of sheared picture. Down: the lift fades over the rows beyond
// the contour's end, 3 px of shift per row, onto the same or a farther surface only and not onto a line
// of the picture (a pole standing on that head stays straight). Across: what was added returns to
// nothing along the row at half the picture's scale, so the far side there is squeezed, not torn.
static const char* ease_down_fragment = R"GLSL(#version 300 es
precision highp float; precision highp int;
uniform sampler2D lifted;   // ease_lift_fragment: N' left, N' right, reach high, crisp near
uniform sampler2D window;
uniform vec4 content;
uniform vec2 out_size;
uniform float eye_h;
uniform float half_px;
uniform float pin;          // flatness under which a texel is a line of the picture
out vec4 result;
void main() {
    ivec2 o = ivec2(gl_FragCoord.xy);
    vec4 c = texelFetch(lifted, o, 0);
    vec2 best = c.rg - c.a;
    float wmax = half_px * (c.b - c.a), row = eye_h / out_size.y;
    bool line = texture(window, content.xy + gl_FragCoord.xy / out_size * content.zw).a < pin;
    if (wmax >= 1.0 && !line) {
        float g = 3.0 * row / half_px;
        int reach = min(12, int(ceil(wmax / (3.0 * row))));
        for (int i = 1; i <= reach; ++i) {
            vec4 a = texelFetch(lifted, ivec2(o.x, max(o.y - i, 0)), 0), b = texelFetch(lifted, ivec2(o.x, min(o.y + i, int(out_size.y) - 1)), 0);
            if (c.a <= a.a + 0.03) best = max(best, a.rg - a.a - float(i) * g);
            if (c.a <= b.a + 0.03) best = max(best, b.rg - b.a - float(i) * g);
        }
    }
    // rg: the texel's own lift (bands) and what came down the rows, apart: ba = own lifts; the near and
    // the line mark go in a second target-free way, the near in seven bits and the mark in the lowest.
    result = vec4(min(vec2(c.a) + best, vec2(c.b)), c.b, (floor(c.a * 127.0 + 0.5) * 2.0 + (line ? 1.0 : 0.0)) / 255.0);
}
)GLSL";
static const char* ease_across_fragment = R"GLSL(#version 300 es
precision highp float; precision highp int;
uniform sampler2D lifted;   // ease_down_fragment
uniform sampler2D bands;    // ease_lift_fragment
uniform vec2 out_size;
uniform float eye_w;
uniform float half_px;
out vec4 result;
void main() {
    ivec2 o = ivec2(gl_FragCoord.xy);
    vec4 c = texelFetch(lifted, o, 0);
    vec4 own = texelFetch(bands, o, 0);            // before the fade down the rows
    float code = floor(c.a * 255.0 + 0.5), nc = floor(code * 0.5) / 127.0;
    bool line = mod(code, 2.0) > 0.5;
    vec2 best = c.rg - nc, band = max(own.rg - own.a, vec2(0.0));
    float wmax = half_px * (c.b - nc), column = eye_w / out_size.x;
    if (wmax >= 1.0 && !line) {
        float h = 0.5 * column / half_px, hs = 4.0 * column / half_px; // squeeze to half, stretch to five times
        int reach = min(32, int(ceil(wmax / (0.5 * column))));
        float dl = 1e3, dr = 1e3;                    // columns to the nearest line of the picture, left and right
        for (int i = 1; i <= reach; ++i) {
            vec4 a = texelFetch(lifted, ivec2(max(o.x - i, 0), o.y), 0), b = texelFetch(lifted, ivec2(min(o.x + i, int(out_size.x) - 1), o.y), 0);
            float ca = floor(a.a * 255.0 + 0.5), cb = floor(b.a * 255.0 + 0.5), na = floor(ca * 0.5) / 127.0, nb = floor(cb * 0.5) / 127.0;
            if (mod(ca, 2.0) > 0.5) dl = min(dl, float(i));
            if (mod(cb, 2.0) > 0.5) dr = min(dr, float(i));
            if (abs(nc - na) <= 0.06) best.x = max(best.x, a.r - na - float(i) * h); // left eye: the far side moves right
            if (abs(nc - nb) <= 0.06) best.y = max(best.y, b.g - nb - float(i) * h);
        }
        // Beside a line the fade rises from nothing: squeezed toward the line it moves at, stretched from the
        // one it leaves, both bounded, so a line keeps its place and its width. A band's own lift is kept.
        best.x = max(band.x, min(best.x, min(h * dr, hs * dl)));
        best.y = max(band.y, min(best.y, min(h * dl, hs * dr)));
    } else if (line) best = band;
    // b: how far the near differs from the texels above and below (times four): the frame pass chooses
    // between two map rows only where they differ. A contour across the rows is its own matter there.
    float low = nc, top = nc;
    for (int dy = -1; dy <= 1; dy += 2) {
        float v = floor(floor(texelFetch(lifted, ivec2(o.x, clamp(o.y + dy, 0, int(out_size.y) - 1)), 0).a * 255.0 + 0.5) * 0.5) / 127.0;
        low = min(low, v); top = max(top, v);
    }
    result = vec4(min(vec2(nc) + best, vec2(c.b)), min((top - low) * 4.0, 1.0), nc);
}
)GLSL";

// Where the frame pass starts: per eye, the highest lifted near among the columns that eye can read from
// here. A texel shown at x reads x - side (near - convergence) k: the left eye from (1 - convergence) of
// the parallax to its left to convergence of it to its right, the right eye mirrored. It has to bound the
// lifted map itself, which rises above the near map for the width of a band.
static const char* ease_reach_fragment = R"GLSL(#version 300 es
precision highp float; precision highp int;
uniform sampler2D lifted;   // ease_across_fragment (or ease_lift_fragment)
uniform vec2 out_size;
uniform ivec2 reach;        // this map's columns toward the near end, toward the far end (left eye: left, right)
out vec4 result;
void main() {
    ivec2 o = ivec2(gl_FragCoord.xy);
    vec4 c = texelFetch(lifted, o, 0);
    vec2 high = c.rg;
    int top = int(out_size.x) - 1;
    for (int i = 1; i <= reach.x; ++i) {
        high.x = max(high.x, texelFetch(lifted, ivec2(max(o.x - i, 0), o.y), 0).r);
        high.y = max(high.y, texelFetch(lifted, ivec2(min(o.x + i, top), o.y), 0).g);
    }
    for (int i = 1; i <= reach.y; ++i) {
        high.x = max(high.x, texelFetch(lifted, ivec2(min(o.x + i, top), o.y), 0).r);
        high.y = max(high.y, texelFetch(lifted, ivec2(max(o.x - i, 0), o.y), 0).g);
    }
    result = vec4(high, 0.0, 1.0);
}
)GLSL";

// After warp_frame_2d / warp_frame_oes (the source sampler).
static const char* ease_frame_body = R"GLSL(
uniform sampler2D lifted;   // ease_across_fragment: N' left, N' right, near range around, the near itself (linear sampler)
uniform sampler2D highs;    // ease_reach_fragment: reach high left, reach high right (linear sampler)
uniform highp sampler2D near_map; // R8 pair mask (linear sampler); the left half is read
uniform sampler2D window;   // ease_window_fragment (linear sampler)
uniform ivec2 model;
uniform vec4 content;
uniform float tau;
uniform float bias;
uniform vec2 lifted_size;
uniform vec2 uv_scale;
uniform ivec2 size;         // eye width/height of the pair
uniform float shift;        // eye-width fraction between nearest and farthest
uniform vec2 eyes;          // each eye's share of half of it (quest::EyeShares): 0 shows the picture as it is
uniform float convergence;
uniform vec2 source_size;
uniform vec4 trim;
uniform int turns;          // clockwise quarter turns: size is the turned eye, the pair stays in the source's orientation
vec2 unturn(vec2 p) { return turns == 1 ? vec2(p.y, 1.0 - p.x) : turns == 2 ? vec2(1.0) - p : turns == 3 ? vec2(1.0 - p.y, p.x) : p; }
out vec4 result;
vec2 rows;                  // the map row this texel lies in, and the next one toward the texel
float line;                 // the texel's own row
// The near map with real steps one column wide, as ease_lift_fragment: where the contour really is.
float crisp(float x) {
    vec2 m = vec2(model);
    vec2 q = clamp(content.xy + vec2(x, line) * content.zw, vec2(0.5) / m, vec2(1.0) - vec2(0.5) / m);
    float n = textureLod(near_map, vec2(q.x * 0.5, q.y), 0.0).r;
    vec4 w = textureLod(window, q, 0.0);
    float l = min(w.r, n), h = max(w.g, n);
    float g = clamp((h - l - tau) / tau, 0.0, 1.0);
    return n + (((n - l) >= bias * (h - l) ? h : l) - n) * g * g * (3.0 - 2.0 * g);
}
// The lifted map at x, on one map row. Rows are not blended: between two rows on either side of a contour
// the blend is a sheet of mixed picture lying down.
float map_row;
vec4 tap(float x) { return textureLod(lifted, vec2(x, map_row), 0.0); }
vec3 colour(float x) {
    vec2 edge = vec2(0.5) / source_size;
    return texture(source, clamp(unturn(vec2(x, line)), trim.xy + edge, vec2(1.0) - trim.zw - edge) * uv_scale).rgb;
}
float px, tx, other, share, found_near, found_flag, found_fold;
// Where the texel shown at `shown` is read from, searching the map row map_row.
float find(vec2 shown, int view, float side, float k) {
    vec2 high = textureLod(highs, vec2(shown.x, map_row), 0.0).rg;
    float pa = shown.x - side * ((view == 0 ? high.r : high.g) - convergence) * k;
    vec2 p = vec2(pa, shown.y);
    found_near = -1.0; found_flag = 0.0; found_fold = 0.0;
    vec4 t = tap(pa); float n = view == 0 ? t.r : t.g;
    float q = shown.x - side * (n - convergence) * k;
    other = 0.0; share = 0.0;
    if (abs(q - pa) <= 3.0 * px && n - t.a < 0.008) {
        t = tap(q); n = view == 0 ? t.r : t.g;
        p.x = shown.x - side * (n - convergence) * k; found_near = t.a; found_flag = t.b;
    } else {
        float far = shown.x + side * convergence * k;
        float lo = pa, glo = (pa - q) * side, mlo = t.a, nlo = n, best = far, front = -1.0, flag = 0.0, blo = t.b;
        // pa itself may already be on a surface (a lifted one, which the short way above leaves to the walk)
        if (glo > -0.5 * px) {
            // only if a step from there stays there: pa may lie in the blend between two columns of a fold
            vec4 u = tap(q); float n2 = view == 0 ? u.r : u.g, q2 = shown.x - side * (n2 - convergence) * k;
            if (abs(q2 - q) <= px) { front = u.a; best = q2; flag = u.b; }
        }
        float j = side > 0.0 ? floor(pa / tx - 0.5) + 1.0 : ceil(pa / tx - 0.5) - 1.0;
        for (int i = 0; i < 96; ++i) { // the whole parallax of one eye at 300 %, 3840 wide: 68 columns
            p.x = (j + side * float(i) + 0.5) * tx;
            bool last = (p.x - far) * side >= 0.0;
            if (last) p.x = far;
            if (convergence + (shown.x - p.x) * side / k <= front - 0.004) break;
            t = tap(p.x); n = view == 0 ? t.r : t.g;
            float g = (p.x + side * (n - convergence) * k - shown.x) * side;
            if ((nlo - n) * k > 1.5 * tx && mlo - t.a > 0.03) { // the near itself falls: a lift that ends between two columns is no fold
                // A fold: from one column to the next the map falls from a near thing to what is behind it.
                // Read as a slope, that column pair is a sheet of mixed picture pulled across the whole
                // parallax between them (streaks beside every slanted contour). It is a cut, and the cut
                // is where the near map itself falls between the two columns (halved three times), not
                // the middle of the pair, which would draw every contour in map-column stairs. Each side
                // holds its own lifted near up to the cut, and a crossing counts only on its own side.
                float a = lo, b = p.x, half_way = 0.5 * (mlo + t.a);
#ifdef PRECISE
                for (int s = 0; s < 3; ++s) { float c = 0.5 * (a + b); if (crisp(c) > half_way) a = c; else b = c; }
#endif
                float cut = 0.5 * (a + b);
                float pn = shown.x - side * (nlo - convergence) * k, pf = shown.x - side * (n - convergence) * k;
                // One texel across the cut the two pictures share the texel: half each at the cut itself.
                float in_near = (cut - pn) * side / px, in_far = (pf - cut) * side / px;
                if ((pn - lo) * side >= 0.0 && in_near >= 0.0 && mlo > front) {
                    front = mlo; best = pn; flag = blo; found_fold = 1.0; other = max(pf, cut); share = 0.5 * clamp(1.0 - in_near, 0.0, 1.0);
                } else if (in_far >= 0.0 && (p.x - pf) * side >= 0.0 && t.a > front) {
                    front = t.a; best = pf; flag = t.b; found_fold = 1.0; other = cut - side * 0.5 * px; share = 0.5 * clamp(1.0 + in_near, 0.0, 1.0) * step((pn - lo) * side, 1e9);
                }
            } else if (g >= 0.0 && glo < 0.0) {
                float f = clamp(-glo / max(g - glo, 1e-7), 0.0, 1.0), m = mix(mlo, t.a, f);
                if (m > front) { front = m; best = lo + (p.x - lo) * f; share = 0.0; flag = max(blo, t.b); found_fold = 0.0; }
            }
            lo = p.x; glo = g; mlo = t.a; nlo = n; blo = t.b;
            if (last) break;
        }
        p.x = best; found_near = front; found_flag = flag;
    }
    return p.x;
}
void main() {
    ivec2 o = ivec2(gl_FragCoord.xy);
    if (turns != 0) { // this texel of the source-oriented pair, in the turned eye (as stretch_frame_body)
        int original_width = turns % 2 == 1 ? size.y : size.x;
        int eye = o.x / original_width;
        ivec2 p = ivec2(o.x - eye * original_width, o.y);
        if (turns == 1) p = ivec2(size.x - 1 - p.y, p.x);
        else if (turns == 2) p = size - ivec2(1) - p;
        else p = ivec2(p.y, size.y - 1 - p.x);
        o = p + ivec2(eye * size.x, 0);
    }
    int view = o.x >= size.x ? 1 : 0;
    vec2 shown = vec2((float(o.x - view * size.x) + 0.5) / float(size.x), (float(o.y) + 0.5) / float(size.y));
    float side = view == 0 ? 1.0 : -1.0, own = view == 0 ? eyes.x : eyes.y, k = shift * 0.5 * own;
    // What is shown is the crossing whose own near (not its lifted near) is highest: a far texel lifted to
    // follow one near thing into its hole still stands behind any other near thing it meets there.
    // pa: where a surface as near as the highest lifted near in reach would be read; nothing is read from
    // beyond it. If what is there is nearly that near and not lifted, one fixed-point step settles it (a
    // move this small passes over nothing in front). Otherwise the map is walked from pa toward the far
    // end one map column at a time: between two columns the map is linear, so no crossing can be stepped
    // over, and inside a column pair the crossing is where the line meets it. The walk ends once the
    // line has dropped to the near of the best crossing found: nothing further along can be in front.
    px = 1.0 / float(size.x); tx = 1.0 / lifted_size.x;
    float row = shown.y * lifted_size.y - 0.5, base = floor(row + 0.5);
    rows = (vec2(base, base + (row > base ? 1.0 : -1.0)) + 0.5) / lifted_size.y;
    line = shown.y;
    map_row = rows.x;
    found_near = found_flag = found_fold = other = share = 0.0;
    float x = own > 0.0 ? find(shown, view, side, k) : shown.x;
#ifdef PRECISE
    // The second pass, drawn only on the texels the first marked (depth test): beside a fold, or beside
    // a contour along the rows. There the fold's cut is placed by the near map itself (in find), the
    // two pictures share the texel at the cut, and of the two map rows the one is taken whose near
    // agrees with the near map at the texel's own place, so no contour is drawn in map stairs.
    for (int turn = found_flag > 0.3 ? 1 : 0; turn > 0; --turn) { // the other row only beside a contour along the rows
        float c = crisp(x), near_a = found_near, share_a = share, other_a = other;
        map_row = rows.y;
        float xb = find(shown, view, side, k);
        if (abs(found_near - crisp(xb)) + 0.02 < abs(near_a - c)) x = xb; else { share = share_a; other = other_a; }
    }
    vec3 rgb = mix(colour(x), colour(other), share);
#else
    // The first pass, every texel: the map as it is (a fold cut at the middle of its column pair), and in
    // the depth buffer which texels the second pass must draw again. Doing the closer look here behind an
    // if costs every texel its price on this driver (measured: the pass twice as long, whatever the
    // condition); a depth test is a branch the hardware takes before the shader runs.
    gl_FragDepth = found_flag > 0.3 || found_fold > 0.5 ? 1.0 : 0.0;
    vec3 rgb = colour(x);
#endif
    result = vec4(rgb, 1.0);
})GLSL";
