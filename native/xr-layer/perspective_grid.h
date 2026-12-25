// VR180 perspective correction. Positions in the translated equirect layer, UV in the
// original picture. Each eye uses the same local transform, including at the seam.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace perspective_grid {
constexpr int cells = 128;
constexpr int side = cells + 1;
constexpr int per_eye = side * side;
constexpr double pi = 3.14159265358979323846;
struct Vertex { float x, y, u, v; };

inline Vertex point(double x, double y, double zoom) {
    const double lon = pi * (x - 0.5), lat = pi * (y - 0.5);
    const double dx = std::sin(lon) * std::cos(lat), dy = std::sin(lat);
    const double dz = std::cos(lon) * std::cos(lat), r = std::hypot(dx, dy);
    const double a = std::atan2(r, dz);
    Vertex p{float(x), float(y), float(x), float(y)};
    if (zoom <= 0 || r < 1e-10 || a >= 85 * pi / 180) return p;
    // The displayed tangent is r/(dz+zoom). Undo just the ideal perspective
    // shrink, then blend back to identity outside 60 degrees on the layer.
    const double t = std::clamp((a * 180 / pi - 60) / 25, 0.0, 1.0);
    const double b = a + (std::atan2((1 + zoom) * r, dz + zoom) - a) * (1 - t*t*(3-2*t));
    const double scale = std::sin(b) / r;
    p.u = float(0.5 + std::atan2(dx * scale, std::cos(b)) / pi);
    p.v = float(0.5 + std::asin(std::clamp(dy * scale, -1.0, 1.0)) / pi);
    return p;
}

inline std::vector<Vertex> vertices(float zoom) {
    std::vector<Vertex> result(2 * per_eye);
    for (int row = 0; row <= cells; ++row) for (int col = 0; col <= cells; ++col) {
        const Vertex p = point(double(col) / cells, double(row) / cells, zoom);
        for (int eye = 0; eye < 2; ++eye)
            result[eye * per_eye + row * side + col] = {(p.x + eye) * .5f, p.y, (p.u + eye) * .5f, p.v};
    }
    return result;
}

inline std::vector<uint16_t> indices() {
    static_assert(2 * per_eye < 65536);
    std::vector<uint16_t> out;
    out.reserve(12 * cells * cells);
    for (int eye = 0; eye < 2; ++eye) for (int row = 0; row < cells; ++row) for (int col = 0; col < cells; ++col) {
        const int i = eye * per_eye + row * side + col;
        for (int v : {i, i+1, i+side+1, i, i+side+1, i+side}) out.push_back(uint16_t(v));
    }
    return out;
}
} // namespace perspective_grid
