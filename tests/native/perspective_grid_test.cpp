#include "../../native/xr-layer/perspective_grid.h"
#include <cassert>
#include <iostream>

int main() {
    using namespace perspective_grid;
    const auto tris = indices();
    assert(tris.size() == 12 * cells * cells);
    for (float zoom : {0.f, .10f, .25f, .5f, 1.f, 2.f, 3.f}) {
        const auto grid = vertices(zoom);
        assert(grid.size() == 2 * per_eye);
        for (int i = 0; i < per_eye; ++i) {
            const auto &p = grid[i], &q = grid[per_eye + i];
            assert(p.u >= 0 && p.u <= .5 && q.u >= .5 && q.u <= 1 && p.v >= 0 && p.v <= 1);
            assert(std::abs(q.u - p.u - .5) < 1e-7 && q.v == p.v);
            if (zoom == 0 || i % side == 0 || i % side == cells || i / side == 0 || i / side == cells)
                assert(p.u == p.x && p.v == p.y);
            const double l = (p.x*2-.5)*pi, a = (p.y-.5)*pi;
            const double z = std::cos(a)*std::cos(l);
            if (z < .5) continue;
            // The sampled ray's perspective coordinates, divided by 1+zoom,
            // must project onto the current translated layer at this vertex.
            const double tx = std::sin(l)*std::cos(a)/(z+zoom), ty = std::sin(a)/(z+zoom);
            const double u = (p.u*2-.5)*pi, v = (p.v-.5)*pi;
            assert(std::abs(tx - std::tan(u)/(1+zoom)) < 1e-6);
            assert(std::abs(ty - std::tan(v)/std::cos(u)/(1+zoom)) < 1e-6);
        }
        for (size_t i = 0; i < tris.size(); i += 3) {
            const auto &a=grid.at(tris[i]), &b=grid.at(tris[i+1]), &c=grid.at(tris[i+2]);
            assert((b.u-a.u)*(c.v-a.v) > (b.v-a.v)*(c.u-a.u));
        }
    }
    std::cout << "VR180 reprojection: 7 zooms passed, both eyes, no folds\n";
}
