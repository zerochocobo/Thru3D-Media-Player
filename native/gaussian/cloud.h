// Static Gaussian data, independent of the engine and OpenXR. The import worker owns a
// Cloud until seal(). Copies of a prop share that cloud and serialize their selections.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace thru::gs {
struct Bytes {
    const uint8_t* data;
    size_t size;
};
struct Vec3 {
    float x, y, z;
    Vec3 operator+(Vec3 v) const { return {x+v.x, y+v.y, z+v.z}; }
    Vec3 operator-(Vec3 v) const { return {x-v.x, y-v.y, z-v.z}; }
    Vec3 operator*(float k) const { return {x*k, y*k, z*k}; }
    float dot(Vec3 v) const { return x*v.x + y*v.y + z*v.z; }
    float length() const { return std::sqrt(dot(*this)); }
    bool finite() const { return std::isfinite(x) && std::isfinite(y) && std::isfinite(z); }
    Vec3 abs() const { return {std::abs(x),std::abs(y),std::abs(z)}; }
    float max_axis() const { return std::max(x,std::max(y,z)); }
};
struct Bounds {
    Vec3 lo{1e20f,1e20f,1e20f}, hi{-1e20f,-1e20f,-1e20f};
    bool contains(Vec3 p) const {
        return p.x>=lo.x && p.y>=lo.y && p.z>=lo.z && p.x<=hi.x && p.y<=hi.y && p.z<=hi.z;
    }
    void add(Vec3 p) {
        lo = {std::min(lo.x,p.x),std::min(lo.y,p.y),std::min(lo.z,p.z)};
        hi = {std::max(hi.x,p.x),std::max(hi.y,p.y),std::max(hi.z,p.z)};
    }
};
struct Rotation { float w,x,y,z; };
struct Point { Vec3 p; float radius; };
struct Color { uint8_t r,g,b,a; };
struct Shape { uint16_t h[12]; };
static_assert(sizeof(Vec3)==12 && sizeof(Shape)==24 && sizeof(Color)==4);
// Two adjacent RGBA32F texels. Keep all input bits of the triangular
// factor and palette, with the vertex shader's reconstructed centre.
struct ViewerPair {
    Vec3 centre;
    uint32_t alpha, ab, ed, gf, rgb;
};
static_assert(sizeof(ViewerPair)==32);
bool viewer_pair(const Shape& shape,Color color,ViewerPair& out);
constexpr int MaxSource = 8000000;
constexpr int MaxResident = 1 << 21;
// Encode the index and a continuous footprint in a finite, normal RF texel.
constexpr uint32_t OrderBase = 0x3f800000u;
constexpr int Row = 512;
constexpr int Block = 128;
constexpr int OrderRow = 1024;
constexpr int Buckets = 65536;

// Use one spatial prefix for both import and view LOD. Decimating twice with
// unrelated patterns leaves holes in regular image grids even at high budgets.
inline int camera_rank(int x, int y, int layer) {
    const int u=x^(layer*5), v=y^(layer*2);
    int rank=0;
    for (int i=0; i<3; i++)
        rank=rank*4+((((u^v)>>i)&1)*2)+((v>>i)&1);
    return (rank<<1) | (layer^(((x>>3)^(y>>3))&1));
}

struct View {
    // Rows of local -> head space (+z forward), in metres. Union of both eyes'
    // angular extents, plus head-motion guard. The GPU still projects per eye.
    Vec3 x,y,z;
    Vec3 offset;
    float tan_x, tan_y, eye, focal;
    int budget;
    float quality;
    bool focus=false; // Spend the viewer's budget near the shared head direction.
    bool full_detail=false; // Standalone inspection keeps even subpixel samples.
    bool distance_lod=false; // Optional viewer policy, independent of the frame budget.
    bool balanced=false; // Retain at least three quarters of each eligible far leaf.
    bool valid() const;
};
struct Stats {
    int groups=0, visible=0, candidates=0, selected=0;
    float pixels=0;
};
struct Tile {
    Vec3 centre, half;
    float radius, area, detail;
    int first, count;
    bool surface=false;
    float priority=1.f;
    bool smooth_grid=false;
};
struct Active {
    int tile;
    float weight;
    int max_count;
    int visible;
    uint64_t mask[2];
};

class Cloud {
public:
    // Whole-file allocation limits are separate from the per-pose draw target.
    bool begin(int total, int limit, float sharp_x, float sharp_y, bool viewer=true);
    bool ply(Bytes data, int stride, const int32_t* offsets, size_t fields);
    bool packed_ply(Bytes data, int stride, const int32_t* offsets, size_t fields,
                    Bytes chunks, int chunk_stride);
    bool splat(Bytes data);
    bool spz(int version, int bits, Bytes xyz, Bytes opacity, Bytes rgb, Bytes sizes, Bytes rotations);
    bool sog(int version, const float* info, size_t length, Bytes lo, Bytes hi, Bytes sizes, Bytes quats, Bytes rgba);
    bool generated(Bytes data);
    bool seal();
    bool select(const View& view);
    int size() const { return int(points.size()); }
    int source_count() const { return source; }
    bool ready() const { return sealed; }
    bool sharp() const { return side != 0; }
    float sharp_area() const { return angular_area; }
    float grid_overlap() const { return size() ? float(overlap/size()) : 0.f; }
    bool ranked_grid() const { return !focus_order.empty(); }
    const Bounds& bounds() const { return box; }
    const Stats& stats() const { return counters; }
    const std::vector<float>& order() const { return distant.empty() ? sorted : distant; }
    const std::vector<Point>& centres() const { return points; }
    const std::vector<Tile>& tiles() const { return groups; }
    std::vector<Shape> shapes;
    std::vector<Color> colors;
private:
    bool started=false, sealed=false;
    int source=0, capacity=0, cursor=0, side=0, next=0, taken=0;
    float angular_area=0, span_x=0, span_y=0;
    double overlap=0;
    Bounds box;
    std::vector<Point> points;
    std::vector<uint32_t> keys;
    std::vector<uint8_t> focus_order;
    std::vector<Tile> groups, parents;
    std::vector<Active> active;
    Vec3 previous_z{};
    bool previous_full=false;
    std::vector<float> depths, ids, sorted;
    std::vector<uint32_t> bins;
    std::vector<uint8_t> distance_codes;
    std::vector<float> distant;
    void filter_distant(const View& view);
    Stats counters;
    bool accept();
    bool chunk(Bytes data, int stride);
    void add(Vec3 pos, Vec3 scale, Rotation rotation, float opacity, Vec3 rgb, bool keep);
    void store(Vec3 pos, const double cov[6], float opacity, Vec3 rgb, bool keep);
    void arrange();
    void sort(bool consecutive=false);
};
} // namespace thru::gs
