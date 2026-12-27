#pragma once
// Directions are x right, y down, z out of the first lens; matrices are row-major. The same steps in Python,
// checked against far scenery across the seam: research/insv/stitch.py.
#include "insv_format.h"

namespace quest::insv {

struct Matrix { double m[9] = {1, 0, 0, 0, 1, 0, 0, 0, 1}; };

inline Matrix operator*(const Matrix& a, const Matrix& b) {
    Matrix out;
    for (int r = 0; r < 3; ++r) for (int c = 0; c < 3; ++c)
        out.m[r * 3 + c] = a.m[r * 3] * b.m[c] + a.m[r * 3 + 1] * b.m[3 + c] + a.m[r * 3 + 2] * b.m[6 + c];
    return out;
}
inline Matrix transpose(const Matrix& a) {
    return {{a.m[0], a.m[3], a.m[6], a.m[1], a.m[4], a.m[7], a.m[2], a.m[5], a.m[8]}};
}

// Camera direction -> direction of lens `index`, its small mounting angles included. The yaw and pitch axes turn
// with the roll's nearest quarter turn; the picture itself does not. The second lens looks backwards.
inline Matrix lens_turn(const Lens& lens, int index) {
    if (lens.angular) { Matrix out; std::copy_n(lens.turn, 9, out.m); return out; }
    const double quarter = std::nearbyint(lens.angles[2] / 90);
    static constexpr int kCos[4] = {1, 0, -1, 0}, kSin[4] = {0, 1, 0, -1};
    const int turn = ((1 - static_cast<int>(quarter)) % 4 + 4) % 4;
    const double x = -lens.angles[1], y = -lens.angles[0], rad = M_PI / 180;
    const double w[3] = {(kCos[turn] * x - kSin[turn] * y) * rad, (kSin[turn] * x + kCos[turn] * y) * rad,
                         (lens.angles[2] - 90 * quarter) * rad};
    Matrix out;
    const double angle = std::sqrt(w[0] * w[0] + w[1] * w[1] + w[2] * w[2]);
    if (angle > 1e-9) {
        const double a = w[0] / angle, b = w[1] / angle, d = w[2] / angle, s = std::sin(angle), c = 1 - std::cos(angle);
        const Matrix cross{{0, -d, b, d, 0, -a, -b, a, 0}}, square = cross * cross;
        for (int i = 0; i < 9; ++i) out.m[i] += s * cross.m[i] + c * square.m[i];
        out = transpose(out);
    }
    if (index) for (int r = 0; r < 3; ++r) { out.m[r * 3] = -out.m[r * 3]; out.m[r * 3 + 2] = -out.m[r * 3 + 2]; }
    return out;
}

// What the shader gets for one lens, in fractions of the shown picture's side.
// by_angle: the focal length goes with the angle from the axis, not with the place on UCM's plane.
struct LensNumbers { float turn[9], focal[2], centre[2], k[4], fifth, bent[4], prism[4], xi, by_angle; };

inline LensNumbers lens_numbers(const Recording& file, int index) {
    const Lens& lens = file.lens[index];
    const double edge = (file.calibrated - file.shown) / 2, to = 1 / file.shown;
    LensNumbers out{};
    const Matrix turn = lens_turn(lens, index);
    for (int i = 0; i < 9; ++i) out.turn[i] = static_cast<float>(turn.m[i]);
    out.focal[0] = static_cast<float>(lens.fx * to); out.focal[1] = static_cast<float>(lens.fy * to);
    out.centre[0] = static_cast<float>((lens.cx - edge) * to); out.centre[1] = static_cast<float>((lens.cy - edge) * to);
    for (int i = 0; i < 4; ++i) {
        out.k[i] = static_cast<float>(lens.k[i]);
        out.bent[i] = static_cast<float>(lens.rest[1 + i]); out.prism[i] = static_cast<float>(lens.rest[5 + i]);
    }
    out.fifth = static_cast<float>(lens.rest[0]);
    out.xi = static_cast<float>(lens.xi);
    out.by_angle = lens.radial || lens.angular ? 1 : 0;
    // ONE X: equidistant, the radius standing for 97 degrees (measured: the seam ring matches best there).
    if (lens.radial) out.focal[0] = out.focal[1] = static_cast<float>(lens.radius * to / (97 * M_PI / 180));
    return out;
}

// The shader's projection, for the host test: camera direction -> fraction of the shown picture.
inline void lens_project(const LensNumbers& n, const double v[3], double* u, double* w) {
    double d[3];
    for (int r = 0; r < 3; ++r) d[r] = n.turn[r * 3] * v[0] + n.turn[r * 3 + 1] * v[1] + n.turn[r * 3 + 2] * v[2];
    const double across = std::hypot(d[0], d[1]);
    const double to = n.by_angle > 0 ? std::atan2(across, d[2]) / std::max(across, 1e-9) : 1 / (d[2] + n.xi);
    double x = d[0] * to, y = d[1] * to, r2 = x * x + y * y;
    double scale = 1 + r2 * (n.k[0] + r2 * (n.k[1] + r2 * (n.k[2] + r2 * (n.k[3] + r2 * n.fifth))));
    if (n.by_angle > 0) { x *= scale; y *= scale; r2 = x * x + y * y; scale = 1; } // DJI bends what is already there
    const double a = n.bent[0] + n.bent[2] * r2, b = n.bent[1] + n.bent[3] * r2;
    *u = n.centre[0] + n.focal[0] * (scale * x + (r2 + 2 * x * x) * a + 2 * x * y * b + r2 * (n.prism[0] + n.prism[2] * r2));
    *w = n.centre[1] + n.focal[1] * (scale * y + (r2 + 2 * y * y) * b + 2 * x * y * a + r2 * (n.prism[1] + n.prism[3] * r2));
}

// Picture direction -> camera direction at `pts_us`, holding the world still: upright by the camera's gravity
// reference, the first frame's heading in the middle. Identity without attitude.
inline Matrix steady_view(const Recording& file, int64_t pts_us) {
    const auto& list = file.attitude;
    if (list.empty()) return {};
    // Attitude axes -> picture axes: picture x is attitude y, picture y is -z (z points up), picture z is -x.
    static const Matrix axes{{0, 1, 0, 0, 0, -1, -1, 0, 0}};
    auto at = [&](int64_t us) {
        const auto next = std::lower_bound(list.begin(), list.end(), us, [](const Attitude& a, int64_t t) { return a.us < t; });
        double q[4];
        if (next == list.begin() || next == list.end()) std::copy_n((next == list.end() ? list.back() : *next).q, 4, q);
        else {
            // Neighbours are a frame apart at most: a normalised blend is exact enough. Unless what lies between has not
            // been read yet (osv_format.h): then the nearer one.
            const Attitude &b = *next, &a = *(next - 1);
            double part = static_cast<double>(us - a.us) / static_cast<double>(b.us - a.us);
            if (b.us - a.us > 500000) part = part < 0.5 ? 0 : 1;
            double dot = 0;
            for (int i = 0; i < 4; ++i) dot += a.q[i] * b.q[i];
            for (int i = 0; i < 4; ++i) q[i] = a.q[i] * (1 - part) + b.q[i] * (dot < 0 ? -part : part);
        }
        const double norm = std::sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
        const double x = q[0] / norm, y = q[1] / norm, z = q[2] / norm, w = q[3] / norm;
        const Matrix turn{{1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w),
                           2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w),
                           2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)}};
        return axes * turn * transpose(axes);
    };
    const Matrix start = at(file.first_us);
    const double heading = std::atan2(start.m[6], start.m[8]), c = std::cos(heading), s = std::sin(heading);
    return at(file.first_us + pts_us) * Matrix{{c, 0, s, 0, 1, 0, -s, 0, c}};
}
} // namespace quest::insv
