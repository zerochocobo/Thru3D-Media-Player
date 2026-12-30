#include "scene_light.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#ifdef SCENE_LIGHT_TIMES
#include <chrono>
#endif
#include <filesystem>
#include <fstream>
#include <limits>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

namespace {

constexpr uint32_t MAGIC = 0x4C533354, VERSION = 1;
constexpr float PI = 3.14159265f, FAR = 1e30f;
// More than any headset is given to draw; a file that says otherwise is broken.
constexpr uint32_t MAX_TRIANGLES = 8000000;
constexpr int PASSES = 2;

struct Vec {
    float x = 0, y = 0, z = 0;
    float operator[](int axis) const { return axis == 0 ? x : axis == 1 ? y : z; }
    float& operator[](int axis) { return axis == 0 ? x : axis == 1 ? y : z; }
};
inline Vec operator+(Vec a, Vec b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec operator-(Vec a, Vec b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec operator*(Vec a, Vec b) { return {a.x * b.x, a.y * b.y, a.z * b.z}; }
inline Vec operator*(Vec a, float s) { return {a.x * s, a.y * s, a.z * s}; }
inline Vec& operator+=(Vec& a, Vec b) { a = a + b; return a; }
inline float dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline Vec cross(Vec a, Vec b) { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
inline float length(Vec a) { return std::sqrt(dot(a, a)); }
inline Vec normalized(Vec a) { float l = length(a); return l > 1e-20f ? a * (1.0f / l) : Vec{0, 1, 0}; }
inline Vec lowest(Vec a, Vec b) { return {std::min(a.x, b.x), std::min(a.y, b.y), std::min(a.z, b.z)}; }
inline Vec highest(Vec a, Vec b) { return {std::max(a.x, b.x), std::max(a.y, b.y), std::max(a.z, b.z)}; }
inline Vec mix(Vec a, Vec b, float t) { return a * (1.0f - t) + b * t; }
inline float light_of(Vec c) { return c.x * 0.2126f + c.y * 0.7152f + c.z * 0.0722f; }
inline float clamp01(float v) { return std::min(std::max(v, 0.0f), 1.0f); }
inline bool finite(Vec a) { return std::isfinite(a.x) && std::isfinite(a.y) && std::isfinite(a.z); }
inline float to_linear(float c) { return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f); }

struct Box {
    Vec low{FAR, FAR, FAR}, high{-FAR, -FAR, -FAR};
    void add(Vec p) { low = lowest(low, p); high = highest(high, p); }
    void add(const Box& b) { low = lowest(low, b.low); high = highest(high, b.high); }
    Vec size() const { return high - low; }
    float half_area() const { Vec s = size(); return s.x < 0 ? 0 : s.x * s.y + s.y * s.z + s.z * s.x; }
};

// ------------------------------------------------------------------------------ the scene as it was written

struct Picture { int width = 0, height = 0; std::vector<uint8_t> pixels; };
enum Mode : uint32_t { SOLID = 0, BLENDED = 1, CUT_OUT = 2, CLEAR = 3 };
struct Material {
    Vec paint{1, 1, 1}, glow{0, 0, 0};
    float alpha = 1, cutoff = 0.5f;
    uint32_t mode = SOLID;
    bool both = false; // Drawn from behind as well.
    int picture = -1, glow_picture = -1;
    float move[6] = {1, 0, 0, 1, 0, 0};
};
struct Surface {
    uint32_t material = 0;
    std::vector<Vec> points;
    std::vector<float> uvs, colours;
    std::vector<uint32_t> corners;
};
struct Lamp { uint32_t kind = 0; Vec at, along, colour; float reach = 0, cone = -1; };

struct Scene {
    Vec eye, ahead;
    uint32_t direction = 0;
    Box core;
    uint32_t most_probes = 0, rays = 0, sun_size = 0, mirror_size = 0;
    std::vector<Picture> pictures;
    std::vector<Material> materials;
    std::vector<Surface> surfaces;
    std::vector<Lamp> lamps;
};

class Reader {
public:
    explicit Reader(const std::string& path) : file_(std::filesystem::u8path(path), std::ios::binary) {
        if (!file_) throw std::runtime_error("scene description unavailable");
        file_.seekg(0, std::ios::end);
        left_ = uint64_t(file_.tellg());
        file_.seekg(0);
    }
    template <class T> T one() { T value; bytes(&value, sizeof value); return value; }
    template <class T> std::vector<T> many(uint64_t count) {
        if (count > left_ / sizeof(T)) throw std::runtime_error("scene description ends early");
        std::vector<T> values(static_cast<size_t>(count));
        if (count) bytes(values.data(), count * sizeof(T));
        return values;
    }
private:
    void bytes(void* out, uint64_t count) {
        if (count > left_ || !file_.read(static_cast<char*>(out), std::streamsize(count))) throw std::runtime_error("scene description ends early");
        left_ -= count;
    }
    std::ifstream file_;
    uint64_t left_ = 0;
};

Scene read_scene(const std::string& path) {
    Reader in(path);
    if (in.one<uint32_t>() != MAGIC) throw std::runtime_error("not a scene description");
    const auto version = in.one<uint32_t>();
    if (version != VERSION && version != 2) throw std::runtime_error("unknown light description");
    Scene scene;
    if (version == 2) {
        scene.direction = in.one<uint32_t>();
        if (scene.direction > 4) throw std::runtime_error("unknown light direction");
    }
    scene.eye = in.one<Vec>();
    scene.ahead = in.one<Vec>();
    scene.core.low = in.one<Vec>();
    scene.core.high = in.one<Vec>();
    if (!finite(scene.eye) || !finite(scene.ahead) || !finite(scene.core.low) || !finite(scene.core.high)) throw std::runtime_error("scene has no size");
    scene.most_probes = std::min(in.one<uint32_t>(), 1u << 20);
    scene.rays = std::min(std::max(in.one<uint32_t>(), 16u), 512u);
    scene.sun_size = std::min(in.one<uint32_t>(), 4096u);
    scene.mirror_size = std::min(in.one<uint32_t>(), 256u);
    scene.pictures.resize(std::min(in.one<uint32_t>(), 65536u));
    for (Picture& picture : scene.pictures) {
        picture.width = in.one<int32_t>();
        picture.height = in.one<int32_t>();
        if (picture.width < 1 || picture.height < 1 || picture.width > 4096 || picture.height > 4096) throw std::runtime_error("bad picture");
        picture.pixels = in.many<uint8_t>(uint64_t(picture.width) * uint64_t(picture.height) * 4);
    }
    scene.materials.resize(std::min(in.one<uint32_t>(), 1u << 20));
    for (Material& material : scene.materials) {
        Vec paint = in.one<Vec>();
        material.paint = {to_linear(clamp01(paint.x)), to_linear(clamp01(paint.y)), to_linear(clamp01(paint.z))};
        material.alpha = in.one<float>();
        material.glow = in.one<Vec>();
        material.mode = in.one<uint32_t>();
        material.both = material.mode & 8;
        material.mode &= 7;
        material.cutoff = in.one<float>();
        material.picture = in.one<int32_t>();
        material.glow_picture = in.one<int32_t>();
        for (float& value : material.move) value = in.one<float>();
        if (material.picture >= int(scene.pictures.size()) || material.glow_picture >= int(scene.pictures.size())) throw std::runtime_error("bad material");
    }
    uint32_t surfaces = in.one<uint32_t>();
    uint64_t triangles = 0;
    for (uint32_t index = 0; index < surfaces; ++index) {
        Surface surface;
        surface.material = in.one<uint32_t>();
        uint32_t points = in.one<uint32_t>(), corners = in.one<uint32_t>(), has = in.one<uint32_t>();
        if (surface.material >= scene.materials.size()) throw std::runtime_error("bad surface");
        surface.points = in.many<Vec>(points);
        if (has & 1) surface.uvs = in.many<float>(uint64_t(points) * 2);
        if (has & 2) surface.colours = in.many<float>(uint64_t(points) * 4);
        surface.corners = in.many<uint32_t>(corners);
        for (uint32_t corner : surface.corners) if (corner >= points) throw std::runtime_error("bad surface");
        triangles += (corners ? corners : points) / 3;
        if (triangles > MAX_TRIANGLES) throw std::runtime_error("scene is too detailed");
        scene.surfaces.push_back(std::move(surface));
    }
    scene.lamps.resize(std::min(in.one<uint32_t>(), 4096u));
    for (Lamp& lamp : scene.lamps) {
        lamp.kind = in.one<uint32_t>();
        lamp.at = in.one<Vec>();
        lamp.along = in.one<Vec>();
        lamp.colour = in.one<Vec>();
        lamp.reach = in.one<float>();
        lamp.cone = in.one<float>();
    }
    return scene;
}

// --------------------------------------------------------------------------------- finding what a line meets

// Work handed out in small pieces to however many threads there are.
template <class Work> void share(int threads, int count, int piece, const Work& work) {
    std::atomic<int> next{0};
    auto run = [&] {
        for (int from = next.fetch_add(piece); from < count; from = next.fetch_add(piece)) work(from, std::min(from + piece, count));
    };
    std::vector<std::thread> helpers;
    for (int index = 1; index < threads && index * piece < count; ++index) helpers.emplace_back(run);
    run();
    for (std::thread& helper : helpers) helper.join();
}

struct Hit { float t = FAR; int triangle = -1; float u = 0, v = 0; };
struct Seen { Vec at, normal, paint, glow; bool back = false; };

class Tracer {
public:
    Tracer(const Scene& scene, int threads) : scene_(scene) {
        size_t count = 0;
        for (const Surface& surface : scene.surfaces) if (stops(surface)) count += (surface.corners.empty() ? surface.points.size() : surface.corners.size()) / 3;
        shapes_.reserve(count);
        for (uint32_t index = 0; index < scene.surfaces.size(); ++index) {
            const Surface& surface = scene.surfaces[index];
            if (!stops(surface)) continue;
            const Material& material = scene.materials[surface.material];
            const bool holes = material.mode != SOLID && (material.picture >= 0 || !surface.colours.empty());
            size_t corners = surface.corners.empty() ? surface.points.size() : surface.corners.size();
            for (uint32_t corner = 0; corner + 2 < corners; corner += 3) {
                Vec a = point(surface, corner), b = point(surface, corner + 1), c = point(surface, corner + 2);
                if (!finite(a) || !finite(b) || !finite(c) || length(cross(b - a, c - a)) < 1e-12f) continue;
                shapes_.push_back({a, b - a, c - a, index, corner | (holes ? HOLES : 0u)});
                bounds_.add(a); bounds_.add(b); bounds_.add(c);
            }
        }
        if (shapes_.empty()) throw std::runtime_error("nothing solid in the scene");
        build(threads);
    }

    const Box& bounds() const { return bounds_; }

    template <class Take> void each(const Take& take) const {
        for (uint32_t index = 0; index < shapes_.size(); ++index) take(shapes_[index].a, shapes_[index].a + shapes_[index].b, shapes_[index].a + shapes_[index].c, index);
    }
    // Whether there is anything at a spot of a triangle whose picture has holes.
    bool there(uint32_t index, float u, float v) const {
        const Shape& shape = shapes_[index];
        if (!(shape.corner & HOLES)) return true;
        const Surface& surface = scene_.surfaces[shape.surface];
        const Material& material = scene_.materials[surface.material];
        float colour[4];
        paint(surface, material, shape.corner & ~HOLES, u, v, colour);
        return colour[3] >= (material.mode == CUT_OUT ? material.cutoff : 0.5f);
    }

    Hit trace(Vec from, Vec way, float limit = FAR) const {
        Hit hit;
        hit.t = limit;
        Vec over{1.0f / guard(way.x), 1.0f / guard(way.y), 1.0f / guard(way.z)};
        uint32_t stack[96];
        int depth = 0;
        uint32_t at = 0;
        if (enters(nodes_[0], from, over, hit.t) == FAR) return hit;
        for (;;) {
            const Node& node = nodes_[at];
            if (node.count) {
                for (uint32_t index = node.first; index < node.first + node.count; ++index) meet(index, from, way, hit);
                if (depth == 0) return hit;
                at = stack[--depth];
                continue;
            }
            uint32_t near = node.first, far = node.first + 1;
            float near_t = enters(nodes_[near], from, over, hit.t), far_t = enters(nodes_[far], from, over, hit.t);
            if (far_t < near_t) { std::swap(near, far); std::swap(near_t, far_t); }
            if (near_t == FAR) {
                if (depth == 0) return hit;
                at = stack[--depth];
            } else {
                at = near;
                if (far_t != FAR && depth < 96) stack[depth++] = far;
            }
        }
    }

    // The surface a line met, facing the way the line came from.
    Seen look(Vec from, Vec way, const Hit& hit) const {
        const Shape& shape = shapes_[size_t(hit.triangle)];
        const Surface& surface = scene_.surfaces[shape.surface];
        const Material& material = scene_.materials[surface.material];
        Seen seen;
        seen.at = from + way * hit.t;
        seen.normal = normalized(cross(shape.b, shape.c));
        // Corners run clockwise around a front.
        seen.back = !material.both && dot(seen.normal, way) < 0;
        if (dot(seen.normal, way) > 0) seen.normal = seen.normal * -1.0f;
        float colour[4];
        paint(surface, material, shape.corner & ~HOLES, hit.u, hit.v, colour);
        seen.paint = {colour[0], colour[1], colour[2]};
        seen.glow = material.glow;
        if (material.glow_picture >= 0 && !surface.uvs.empty() && light_of(material.glow) > 0) {
            float glow[4];
            sample(scene_.pictures[size_t(material.glow_picture)], material, surface, shape.corner & ~HOLES, hit.u, hit.v, glow);
            seen.glow = seen.glow * Vec{glow[0], glow[1], glow[2]};
        }
        return seen;
    }

private:
    static constexpr uint32_t HOLES = 1u << 31;
    struct Shape { Vec a, b, c; uint32_t surface, corner; };
    struct Node { Vec low; uint32_t first; Vec high; uint32_t count; };

    // Glass lets light through; so does what is only a tint.
    bool stops(const Surface& surface) const {
        const Material& material = scene_.materials[surface.material];
        return material.mode != CLEAR && (material.mode != BLENDED || material.alpha > 0.6f);
    }
    static float guard(float v) { return std::fabs(v) > 1e-12f ? v : (v < 0 ? -1e-12f : 1e-12f); }
    static uint32_t place(const Surface& surface, uint32_t corner) { return surface.corners.empty() ? corner : surface.corners[corner]; }
    static Vec point(const Surface& surface, uint32_t corner) { return surface.points[place(surface, corner)]; }

    static float enters(const Node& node, Vec from, Vec over, float limit) {
        float x1 = (node.low.x - from.x) * over.x, x2 = (node.high.x - from.x) * over.x;
        float y1 = (node.low.y - from.y) * over.y, y2 = (node.high.y - from.y) * over.y;
        float z1 = (node.low.z - from.z) * over.z, z2 = (node.high.z - from.z) * over.z;
        float in = std::max(std::max(std::min(x1, x2), std::min(y1, y2)), std::max(std::min(z1, z2), 0.0f));
        float out = std::min(std::min(std::max(x1, x2), std::max(y1, y2)), std::max(z1, z2));
        return in <= out * 1.0000004f && in < limit ? in : FAR;
    }

    void meet(uint32_t index, Vec from, Vec way, Hit& hit) const {
        const Shape& shape = shapes_[index];
        Vec p = cross(way, shape.c);
        float det = dot(shape.b, p);
        if (std::fabs(det) < 1e-20f) return;
        float over = 1.0f / det;
        Vec s = from - shape.a;
        float u = dot(s, p) * over;
        if (u < -1e-6f || u > 1.000001f) return;
        Vec q = cross(s, shape.b);
        float v = dot(way, q) * over;
        if (v < -1e-6f || u + v > 1.000001f) return;
        float t = dot(shape.c, q) * over;
        if (t <= 1e-5f || t >= hit.t) return;
        if (!there(index, u, v)) return;
        hit = {t, int(index), u, v};
    }

    void paint(const Surface& surface, const Material& material, uint32_t corner, float u, float v, float* out) const {
        out[0] = material.paint.x; out[1] = material.paint.y; out[2] = material.paint.z; out[3] = material.alpha;
        if (!surface.colours.empty()) {
            const float* a = &surface.colours[size_t(place(surface, corner)) * 4];
            const float* b = &surface.colours[size_t(place(surface, corner + 1)) * 4];
            const float* c = &surface.colours[size_t(place(surface, corner + 2)) * 4];
            for (int channel = 0; channel < 4; ++channel) {
                float value = clamp01(a[channel] * (1 - u - v) + b[channel] * u + c[channel] * v);
                out[channel] *= channel < 3 ? to_linear(value) : value;
            }
        }
        if (material.picture >= 0 && !surface.uvs.empty()) {
            float texel[4];
            sample(scene_.pictures[size_t(material.picture)], material, surface, corner, u, v, texel);
            for (int channel = 0; channel < 4; ++channel) out[channel] *= texel[channel];
        }
    }

    static void sample(const Picture& picture, const Material& material, const Surface& surface, uint32_t corner, float u, float v, float* out) {
        const float* a = &surface.uvs[size_t(place(surface, corner)) * 2];
        const float* b = &surface.uvs[size_t(place(surface, corner + 1)) * 2];
        const float* c = &surface.uvs[size_t(place(surface, corner + 2)) * 2];
        float x = a[0] * (1 - u - v) + b[0] * u + c[0] * v, y = a[1] * (1 - u - v) + b[1] * u + c[1] * v;
        const float* m = material.move;
        float px = m[0] * x + m[1] * y + m[4], py = m[2] * x + m[3] * y + m[5];
        px -= std::floor(px);
        py -= std::floor(py);
        // A file can have anything for a coordinate.
        if (!(px >= 0 && px <= 1)) px = 0;
        if (!(py >= 0 && py <= 1)) py = 0;
        int column = std::min(int(px * float(picture.width)), picture.width - 1), row = std::min(int(py * float(picture.height)), picture.height - 1);
        const uint8_t* texel = &picture.pixels[(size_t(row) * size_t(picture.width) + size_t(column)) * 4];
        static const std::vector<float> curve = [] {
            std::vector<float> values(256);
            for (int index = 0; index < 256; ++index) values[size_t(index)] = to_linear(float(index) / 255.0f);
            return values;
        }();
        for (int channel = 0; channel < 3; ++channel) out[channel] = curve[texel[channel]];
        out[3] = float(texel[3]) / 255.0f;
    }

    struct Part { uint32_t node, from, to; };

    void build(int threads) {
        const uint32_t count = uint32_t(shapes_.size());
        std::vector<Box> boxes(count);
        std::vector<Vec> middles(count);
        std::vector<uint32_t> order(count);
        for (uint32_t index = 0; index < count; ++index) {
            const Shape& shape = shapes_[index];
            boxes[index].add(shape.a); boxes[index].add(shape.a + shape.b); boxes[index].add(shape.a + shape.c);
            middles[index] = (boxes[index].low + boxes[index].high) * 0.5f;
            order[index] = index;
        }
        nodes_.resize(size_t(count) * 2);
        std::atomic<uint32_t> used{1};
        // The top is split here until there are parts enough to share out.
        std::vector<Part> parts{{0, 0, count}};
        std::vector<Part> ready;
        while (!parts.empty()) {
            Part part = parts.back();
            parts.pop_back();
            if (threads > 1 && part.to - part.from <= std::max(count / uint32_t(threads * 6), 1024u)) { ready.push_back(part); continue; }
            split(part, order, boxes, middles, used, parts);
        }
        share(threads, int(ready.size()), 1, [&](int from, int to) {
            for (int index = from; index < to; ++index) {
                std::vector<Part> own{ready[size_t(index)]};
                while (!own.empty()) {
                    Part part = own.back();
                    own.pop_back();
                    split(part, order, boxes, middles, used, own);
                }
            }
        });
        nodes_.resize(used);
        std::vector<Shape> sorted(count);
        for (uint32_t index = 0; index < count; ++index) sorted[index] = shapes_[order[index]];
        shapes_ = std::move(sorted);
    }

    void split(Part part, std::vector<uint32_t>& order, const std::vector<Box>& boxes, const std::vector<Vec>& middles, std::atomic<uint32_t>& used, std::vector<Part>& more) {
        constexpr int BINS = 12;
        Box box, centres;
        for (uint32_t index = part.from; index < part.to; ++index) { box.add(boxes[order[index]]); centres.add(middles[order[index]]); }
        Node& node = nodes_[part.node];
        node.low = box.low;
        node.high = box.high;
        const uint32_t count = part.to - part.from;
        int best_axis = -1, best_bin = 0;
        float best = float(count) * box.half_area();
        if (count > 2) {
            for (int axis = 0; axis < 3; ++axis) {
                float low = centres.low[axis], span = centres.high[axis] - low;
                if (!(span > 1e-9f)) continue;
                Box bins[BINS];
                uint32_t counts[BINS] = {};
                for (uint32_t index = part.from; index < part.to; ++index) {
                    int bin = std::min(int((middles[order[index]][axis] - low) / span * BINS), BINS - 1);
                    bins[bin].add(boxes[order[index]]);
                    ++counts[bin];
                }
                float right_cost[BINS];
                Box right;
                uint32_t beyond = 0;
                for (int bin = BINS - 1; bin > 0; --bin) { right.add(bins[bin]); beyond += counts[bin]; right_cost[bin] = beyond ? float(beyond) * right.half_area() : FAR; }
                Box left;
                uint32_t before = 0;
                for (int bin = 0; bin < BINS - 1; ++bin) {
                    left.add(bins[bin]);
                    before += counts[bin];
                    if (!before || right_cost[bin + 1] == FAR) continue;
                    float cost = float(before) * left.half_area() + right_cost[bin + 1] + box.half_area();
                    if (cost < best) { best = cost; best_axis = axis; best_bin = bin; }
                }
            }
        }
        uint32_t middle = part.from;
        if (best_axis >= 0) {
            float low = centres.low[best_axis], span = centres.high[best_axis] - low;
            middle = uint32_t(std::partition(order.begin() + part.from, order.begin() + part.to, [&](uint32_t index) {
                return std::min(int((middles[index][best_axis] - low) / span * BINS), BINS - 1) <= best_bin;
            }) - order.begin());
        } else if (count > 16) middle = part.from + count / 2;
        if (middle == part.from || middle == part.to) { node.first = part.from; node.count = count; return; }
        uint32_t child = used.fetch_add(2);
        node.first = child;
        node.count = 0;
        more.push_back({child, part.from, middle});
        more.push_back({child + 1, middle, part.to});
    }

    const Scene& scene_;
    std::vector<Shape> shapes_;
    std::vector<Node> nodes_;
    Box bounds_;
};

// ---------------------------------------------------------------------------------------------- the light

// Directions spread evenly all round.
std::vector<Vec> evenly(uint32_t count, float turn = 0.0f) {
    std::vector<Vec> ways(count);
    for (uint32_t index = 0; index < count; ++index) {
        float height = 1.0f - (2.0f * float(index) + 1.0f) / float(count), round = std::sqrt(std::max(0.0f, 1.0f - height * height));
        float angle = float(index) * 2.39996323f + turn;
        ways[index] = {std::cos(angle) * round, height, std::sin(angle) * round};
    }
    return ways;
}

// A clear day: brighter and whiter towards the horizon, with bright ground below it.
Vec sky(Vec way) {
    if (way.y < 0) return mix({0.62f, 0.62f, 0.62f}, {0.40f, 0.39f, 0.38f}, clamp01(-way.y * 3.0f));
    float up = std::sqrt(clamp01(way.y));
    return mix({1.10f, 1.10f, 1.10f}, {0.72f, 0.84f, 1.05f}, up);
}

// First-order light at a place: its average over all directions, and which way it leans. Each colour apart.
struct Soft {
    Vec mean, lean[3];
    void add(Vec light, Vec way, float weight) {
        mean += light * weight;
        for (int channel = 0; channel < 3; ++channel) lean[channel] += way * (light[channel] * weight);
    }
    // What a white surface facing `normal` gives back.
    Vec on(Vec normal) const {
        Vec out;
        for (int channel = 0; channel < 3; ++channel) out[channel] = std::max(mean[channel] + 2.0f * dot(lean[channel], normal), mean[channel] * 0.12f);
        return out;
    }
};
inline Soft operator*(const Soft& a, float s) { return {a.mean * s, {a.lean[0] * s, a.lean[1] * s, a.lean[2] * s}}; }
inline void operator+=(Soft& a, const Soft& b) { a.mean += b.mean; for (int channel = 0; channel < 3; ++channel) a.lean[channel] += b.lean[channel]; }

struct Cells {
    Vec origin; // The middle of the first cell.
    float cell = 1;
    int size[3] = {1, 1, 1};
    std::vector<Soft> light;
    std::vector<uint8_t> open;
    std::vector<uint8_t> joined; // One bit for each axis along which nothing stands between a cell and the next.
    int count() const { return size[0] * size[1] * size[2]; }
    int index(int x, int y, int z) const { return (z * size[1] + y) * size[0] + x; }
    Vec place(int index) const { return origin + Vec{float(index % size[0]), float(index / size[0] % size[1]), float(index / size[0] / size[1])} * cell; }
    Soft at(Vec point) const {
        Vec p = (point - origin) * (1.0f / cell);
        int low[3];
        float part[3];
        for (int axis = 0; axis < 3; ++axis) {
            float value = std::min(std::max(p[axis], 0.0f), float(size[axis] - 1));
            low[axis] = std::min(int(value), std::max(size[axis] - 2, 0));
            part[axis] = value - float(low[axis]);
        }
        Soft sum;
        for (int corner = 0; corner < 8; ++corner) {
            float weight = 1;
            int spot[3];
            for (int axis = 0; axis < 3; ++axis) {
                int step = corner >> axis & 1;
                weight *= step ? part[axis] : 1 - part[axis];
                spot[axis] = std::min(low[axis] + step, size[axis] - 1);
            }
            if (weight > 0) sum += light[size_t(index(spot[0], spot[1], spot[2]))] * weight;
        }
        return sum;
    }
};
// Where the light of a surface is read: so far in front of it that none of the cells around lies behind it.
Vec before(Vec normal, float cell) { return normal * ((std::fabs(normal.x) + std::fabs(normal.y) + std::fabs(normal.z)) * cell); }

struct Sun {
    Vec to, right, up; // Unit vectors; `to` points at the sun.
    Vec colour;
    Vec corner;        // Where the picture begins, as far towards the sun as anything stands.
    float width = 1, height = 1, depth = 1;
    int size = 0;
    std::vector<float> reach; // How far the light gets along each line, 0 to 1 over `depth`.
    float lit(Vec point) const {
        if (size == 0) return 1;
        Vec p = point - corner;
        float x = dot(p, right) / width * float(size) - 0.5f, y = dot(p, up) / height * float(size) - 0.5f, z = -dot(p, to) / depth;
        if (x < 0 || y < 0 || x >= float(size - 1) || y >= float(size - 1)) return 1;
        int column = int(x), row = int(y);
        float fx = x - float(column), fy = y - float(row), slack = 0.03f / depth;
        auto open = [&](int c, int r) { return reach[size_t(r) * size_t(size) + size_t(c)] + slack >= z ? 1.0f : 0.0f; };
        return (open(column, row) * (1 - fx) + open(column + 1, row) * fx) * (1 - fy) + (open(column, row + 1) * (1 - fx) + open(column + 1, row + 1) * fx) * fy;
    }
};

struct Bake {
    Cells cells;
    Sun sun;
    Box room;
    Vec eye;
    float exposure = 1, sun_seen = 0, sky_seen = 0;
    Vec balance{1, 1, 1};
    int mirror_size = 0, mirror_levels = 0;
    std::vector<Vec> mirror; // Six faces, each with its levels.
};

// Something the viewer sees from the entry: where the light has to look right.
struct View { Seen seen; Vec way; float t; };

std::vector<View> views(const Tracer& tracer, Vec eye) {
    std::vector<View> found;
    for (Vec way : evenly(1536)) {
        Hit hit = tracer.trace(eye, way);
        if (hit.triangle >= 0) found.push_back({tracer.look(eye, way, hit), way, hit.t});
    }
    return found;
}

// The sun stands where it comes in through the windows and lights part of what is seen, from the side
// rather than from behind or ahead, neither at noon nor at dusk.
Vec place_sun(const Tracer& tracer, const std::vector<View>& seen, Vec ahead, uint32_t direction, int threads, float& share_lit) {
    struct Choice { Vec to; float value = -FAR, lit = 0; };
    std::vector<Choice> choices;
    Vec forward = normalized({ahead.x, 0, ahead.z});
    // Fixed bearings refer to the original entry, never to the current headset.
    // Score the one candidate as usual, even when no window admits any direct sun.
    if (direction) {
        Vec right = cross(forward, {0, 1, 0});
        Vec bearing = direction == 1 ? forward : direction == 2 ? forward * -1.0f : direction == 3 ? right * -1.0f : right;
        float e = 38.0f * PI / 180;
        choices.push_back({bearing * std::cos(e) + Vec{0, std::sin(e), 0}});
    } else for (float height : {28.0f, 38.0f, 50.0f, 62.0f}) for (int turn = 0; turn < 16; ++turn) {
        float e = height * PI / 180, a = float(turn) * PI / 8 + 0.2f;
        choices.push_back({{std::cos(e) * std::cos(a), std::sin(e), std::cos(e) * std::sin(a)}});
    }
    share(threads, int(choices.size()), 1, [&](int from, int to) {
        for (int index = from; index < to; ++index) {
            Choice& choice = choices[size_t(index)];
            float lit = 0, all = 0;
            for (size_t spot = 0; spot < seen.size(); spot += 2) {
                const View& view = seen[spot];
                // By how much of the view it fills, and more for what is near than for a far hill.
                float weight = 1.0f / (1.0f + view.t * 0.05f);
                all += weight;
                if (dot(view.seen.normal, choice.to) > 0.05f && tracer.trace(view.seen.at + view.seen.normal * 0.01f, choice.to).triangle < 0) lit += weight;
            }
            choice.lit = all > 0 ? lit / all : 0;
            Vec level = normalized({choice.to.x, 0, choice.to.z});
            float side = 1.0f - std::fabs(dot(level, forward) + 0.2f);
            choice.value = -std::fabs(std::min(choice.lit, 0.45f) - 0.22f) * 6.0f + side * 0.35f - std::fabs(choice.to.y - 0.62f) * 0.5f;
        }
    });
    const Choice& best = *std::max_element(choices.begin(), choices.end(), [](const Choice& a, const Choice& b) { return a.value < b.value; });
    share_lit = best.lit;
    return best.to;
}

Sun cast_sun(const Tracer& tracer, Vec to, const Box& region, int size, int threads) {
    Sun sun;
    sun.to = to;
    sun.right = normalized(cross({0, 1, 0}, to));
    sun.up = cross(to, sun.right);
    sun.size = size;
    auto span = [](const Box& box, Vec axis, float& low, float& high) {
        low = FAR; high = -FAR;
        for (int corner = 0; corner < 8; ++corner) {
            float value = dot({corner & 1 ? box.high.x : box.low.x, corner & 2 ? box.high.y : box.low.y, corner & 4 ? box.high.z : box.low.z}, axis);
            low = std::min(low, value);
            high = std::max(high, value);
        }
    };
    float x0, x1, y0, y1, z0, z1, top, bottom;
    span(region, sun.right, x0, x1);
    span(region, sun.up, y0, y1);
    span(region, to, z0, z1);
    span(tracer.bounds(), to, bottom, top);
    top = std::max(top, z1) + 0.1f;
    sun.corner = sun.right * x0 + sun.up * y0 + to * top;
    sun.width = x1 - x0;
    sun.height = y1 - y0;
    sun.depth = top - z0 + 0.1f;
    sun.reach.resize(size_t(size) * size_t(size));
    std::fill(sun.reach.begin(), sun.reach.end(), 1.0f);
    // Drawn as a picture from where the sun stands, each thread its own rows.
    share(threads, size, 32, [&](int from, int until) {
        tracer.each([&](Vec a, Vec b, Vec c, uint32_t shape) {
            const float over_x = float(size) / sun.width, over_y = float(size) / sun.height, over_z = 1 / sun.depth;
            Vec p[3] = {a - sun.corner, b - sun.corner, c - sun.corner};
            float x[3], y[3], z[3];
            for (int corner = 0; corner < 3; ++corner) {
                x[corner] = dot(p[corner], sun.right) * over_x - 0.5f;
                y[corner] = dot(p[corner], sun.up) * over_y - 0.5f;
                z[corner] = -dot(p[corner], to) * over_z;
            }
            int top_row = std::max(int(std::ceil(std::min({y[0], y[1], y[2]}))), from), last_row = std::min(int(std::floor(std::max({y[0], y[1], y[2]}))), until - 1);
            if (top_row > last_row || std::max({x[0], x[1], x[2]}) < 0 || std::min({x[0], x[1], x[2]}) > float(size - 1)) return;
            float area = (x[1] - x[0]) * (y[2] - y[0]) - (x[2] - x[0]) * (y[1] - y[0]);
            if (std::fabs(area) < 1e-9f) return; // Seen edge-on: it has no shadow to speak of.
            for (int row = top_row; row <= last_row; ++row) {
                // Where the row enters and leaves the triangle.
                float low = FAR, high = -FAR;
                for (int side = 0; side < 3; ++side) {
                    int one = side, two = (side + 1) % 3;
                    if ((y[one] > float(row)) == (y[two] > float(row))) continue;
                    float at = x[one] + (float(row) - y[one]) / (y[two] - y[one]) * (x[two] - x[one]);
                    low = std::min(low, at);
                    high = std::max(high, at);
                }
                int first = std::max(int(std::ceil(std::max(low, -1.0f))), 0), last = std::min(int(std::floor(std::min(high, float(size)))), size - 1);
                for (int column = first; column <= last; ++column) {
                    float u = ((float(column) - x[0]) * (y[2] - y[0]) - (x[2] - x[0]) * (float(row) - y[0])) / area;
                    float v = ((x[1] - x[0]) * (float(row) - y[0]) - (float(column) - x[0]) * (y[1] - y[0])) / area;
                    float depth = z[0] + u * (z[1] - z[0]) + v * (z[2] - z[0]);
                    float& reach = sun.reach[size_t(row) * size_t(size) + size_t(column)];
                    if (depth < reach && depth >= 0 && tracer.there(shape, u, v)) reach = depth;
                }
            }
        });
    });
    return sun;
}

// The cells light is ever read from: those before and behind every surface. The rest hang in the air.
std::vector<int> reading(const Scene& scene, const Cells& cells) {
    std::vector<uint8_t> marked(size_t(cells.count()));
    const float over = 1 / cells.cell;
    auto mark = [&](Vec point) {
        Vec p = (point - cells.origin) * over;
        int low[3], high[3];
        for (int axis = 0; axis < 3; ++axis) {
            // Nothing beyond the block is read, except along its rim.
            if (!(p[axis] > -1.5f && p[axis] < float(cells.size[axis]) + 0.5f)) return;
            low[axis] = std::min(std::max(int(std::floor(p[axis])), 0), cells.size[axis] - 1);
            high[axis] = std::min(std::max(int(std::floor(p[axis])) + 1, 0), cells.size[axis] - 1);
        }
        for (int z = low[2]; z <= high[2]; ++z) for (int y = low[1]; y <= high[1]; ++y) for (int x = low[0]; x <= high[0]; ++x) marked[size_t(cells.index(x, y, z))] = 1;
    };
    for (const Surface& surface : scene.surfaces) {
        const size_t corners = surface.corners.empty() ? surface.points.size() : surface.corners.size();
        for (size_t corner = 0; corner + 2 < corners; corner += 3) {
            Vec p[3];
            Box box;
            for (size_t index = 0; index < 3; ++index) { p[index] = surface.points[surface.corners.empty() ? corner + index : surface.corners[corner + index]]; box.add(p[index]); }
            bool near = finite(box.low) && finite(box.high);
            for (int axis = 0; axis < 3; ++axis) near = near && box.high[axis] > cells.origin[axis] - cells.cell * 2 && box.low[axis] < cells.origin[axis] + float(cells.size[axis] + 1) * cells.cell;
            if (!near) continue;
            Vec b = p[1] - p[0], c = p[2] - p[0], off = before(normalized(cross(b, c)), cells.cell);
            int across = std::min(int(std::ceil(length(b) * over * 1.5f)), 4096), along = std::min(int(std::ceil(length(c) * over * 1.5f)), 4096);
            across = std::max(across, 1);
            along = std::max(along, 1);
            for (int i = 0; i <= across; ++i) for (int j = 0; float(j) / float(along) + float(i) / float(across) <= 1.0001f; ++j) {
                Vec at = p[0] + b * (float(i) / float(across)) + c * (float(j) / float(along));
                mark(at + off);
                mark(at - off);
            }
        }
    }
    std::vector<int> list;
    for (int index = 0; index < cells.count(); ++index) if (marked[size_t(index)]) list.push_back(index);
    return list;
}

// The block covers all there is to walk through, or as much of it around the viewer as cells of a useful size
// reach. How fine they are is settled by how many of them are read.
Cells lay_cells(const Scene& scene, const Box& bounds, std::vector<int>& list) {
    constexpr float FINEST = 0.10f, COARSEST = 0.55f;
    constexpr float MOST = 700000;
    Box box;
    constexpr float AROUND = 30;
    box.low = highest(lowest(scene.core.low, scene.eye - Vec{AROUND, AROUND, AROUND}), bounds.low);
    box.high = lowest(highest(scene.core.high, scene.eye + Vec{AROUND, AROUND, AROUND}), bounds.high);
    for (int axis = 0; axis < 3; ++axis) if (box.high[axis] - box.low[axis] < 0.5f) { box.low[axis] = scene.eye[axis] - 2; box.high[axis] = scene.eye[axis] + 2; }
    const float wanted = float(std::max(scene.most_probes, 256u));
    Vec size = box.size();
    float cell = std::cbrt(size.x * size.y * size.z / (wanted * 3));
    Cells cells;
    for (int round = 0; round < 6; ++round) {
        size = box.size();
        cell = std::max({cell, FINEST, std::cbrt(size.x * size.y * size.z / MOST), std::max({size.x, size.y, size.z}) / 255.0f});
        cells.cell = cell;
        for (int axis = 0; axis < 3; ++axis) {
            cells.size[axis] = std::min(std::max(int(std::ceil(size[axis] / cell)), 2), 256);
            cells.origin[axis] = (box.low[axis] + box.high[axis]) * 0.5f - float(cells.size[axis] - 1) * 0.5f * cell;
        }
        list = reading(scene, cells);
        const float share = float(list.size()) / wanted;
        if (share <= 1.1f && (share > 0.7f || cell <= FINEST * 1.01f)) break;
        const float next = cell * std::sqrt(std::max(share, 0.05f));
        if (next > COARSEST && cell > COARSEST * 0.9f) {
            // Cut around the entry to the sides; what is further off is lit as if in the open.
            const float fewer = std::sqrt(1 / share);
            for (int axis : {0, 2}) {
                float half = std::max(size[axis] * 0.5f * fewer, 4.0f), middle = std::min(std::max(scene.eye[axis], box.low[axis] + half), std::max(box.high[axis] - half, box.low[axis] + half));
                box.low[axis] = std::max(box.low[axis], middle - half);
                box.high[axis] = std::min(box.high[axis], middle + half);
            }
            cell = COARSEST;
        } else cell = std::min(next, COARSEST);
    }
    return cells;
}

// What a line from a cell met, packed: kept so that light can go round several times for one search.
struct Met { uint16_t t; uint8_t paint[3], normal[2], state; };
constexpr uint8_t SKY = 255;

inline uint16_t to_half(float value) {
    uint32_t bits;
    value = std::min(std::max(value, 0.0f), 65000.0f);
    std::memcpy(&bits, &value, 4);
    if (bits < 0x38800000u) return uint16_t(value * 16777216.0f);
    return uint16_t((bits - 0x38000000u + 0x1000u) >> 13);
}
inline float from_half(uint16_t half) {
    if (half < 0x400) return float(half) / 16777216.0f;
    uint32_t bits = (uint32_t(half) << 13) + 0x38000000u;
    float value;
    std::memcpy(&value, &bits, 4);
    return value;
}
inline uint8_t to_byte(float v) { return uint8_t(clamp01(v) * 255.0f + 0.5f); }
void fold(Vec n, uint8_t* out) {
    float sum = std::fabs(n.x) + std::fabs(n.y) + std::fabs(n.z), x = n.x / sum, y = n.y / sum;
    if (n.z < 0) { float a = (1 - std::fabs(y)) * (x < 0 ? -1.0f : 1.0f), b = (1 - std::fabs(x)) * (y < 0 ? -1.0f : 1.0f); x = a; y = b; }
    out[0] = to_byte(x * 0.5f + 0.5f);
    out[1] = to_byte(y * 0.5f + 0.5f);
}
Vec unfold(const uint8_t* in) {
    float x = float(in[0]) / 127.5f - 1, y = float(in[1]) / 127.5f - 1, z = 1 - std::fabs(x) - std::fabs(y);
    if (z < 0) { float a = (1 - std::fabs(y)) * (x < 0 ? -1.0f : 1.0f), b = (1 - std::fabs(x)) * (y < 0 ? -1.0f : 1.0f); x = a; y = b; }
    return normalized({x, y, z});
}

#ifdef SCENE_LIGHT_TIMES
struct Clock {
    std::chrono::steady_clock::time_point last = std::chrono::steady_clock::now();
    void mark(const char* what) {
        auto now = std::chrono::steady_clock::now();
        std::printf("%s %.0f ms\n", what, std::chrono::duration<double, std::milli>(now - last).count());
        last = now;
    }
};
#else
struct Clock { void mark(const char*) {} };
#endif

class Lighter {
public:
    Lighter(const Scene& scene, const Tracer& tracer, int threads) : scene_(scene), tracer_(tracer), threads_(threads) {}

    Bake run() {
        Bake bake;
        bake.eye = scene_.eye;
        std::vector<View> seen = views(tracer_, scene_.eye);
        Clock clock;
        Vec to = place_sun(tracer_, seen, scene_.ahead, scene_.direction, threads_, bake.sun_seen);
        clock.mark("sun place");
        bake.cells = lay_cells(scene_, tracer_.bounds(), list_);
        clock.mark("cells");
        Cells& cells = bake.cells;
        Box region;
        region.low = cells.origin - Vec{1, 1, 1} * (cells.cell * 0.5f);
        region.high = region.low + Vec{float(cells.size[0]), float(cells.size[1]), float(cells.size[2])} * cells.cell;
        bake.sun = cast_sun(tracer_, to, region, int(scene_.sun_size), threads_);
        bake.sun.colour = {2.9f, 2.62f, 2.2f};
        clock.mark("sun picture");
        // Files whose faces point every which way say nothing by them.
        int turned = 0;
        for (const View& view : seen) turned += view.seen.back;
        faces_tell_ = turned * 5 < int(seen.size());
        search(cells, bake.sun);
        clock.mark("search");
        settle(cells, bake.sun);
        clock.mark("settle");
        spread(cells);
        expose(bake, seen);
        find_room(bake);
        clock.mark("rest");
        mirror(bake);
        clock.mark("mirror");
        return bake;
    }

private:
    // Which way every line from every cell goes, and what it meets.
    void search(Cells& cells, const Sun& sun) {
        // A small room has cells to spare, and takes more lines from each instead.
        rays_ = std::min(uint32_t(uint64_t(scene_.rays) * scene_.most_probes / std::max(list_.size(), size_t(1))), scene_.rays * 4);
        rays_ = std::max(rays_, scene_.rays);
        const size_t rays = rays_;
        // Neighbours look in different directions and are then averaged, as good as many more lines from each.
        // With the same few everywhere, every window would be thrown onto the walls as a cloud of its own shape.
        const std::vector<Vec> even = evenly(uint32_t(rays));
        for (int set = 0; set < SETS; ++set) {
            // Turned every way alike, by steps that never repeat.
            const float a = std::fmod(float(set) * 0.8191725f, 1.0f), b = std::fmod(float(set) * 0.6710436f, 1.0f) * 2 * PI, c = std::fmod(float(set) * 0.5497005f, 1.0f) * 2 * PI;
            const float p = std::sqrt(1 - a), q = std::sqrt(a), i = p * std::sin(b), j = p * std::cos(b), k = q * std::sin(c), w = q * std::cos(c);
            const Vec x{1 - 2 * (j * j + k * k), 2 * (i * j + k * w), 2 * (i * k - j * w)}, y{2 * (i * j - k * w), 1 - 2 * (i * i + k * k), 2 * (j * k + i * w)}, z{2 * (i * k + j * w), 2 * (j * k - i * w), 1 - 2 * (i * i + j * j)};
            for (Vec way : even) ways_.push_back(x * way.x + y * way.y + z * way.z);
        }
        met_.resize(list_.size() * rays);
        cells.open.assign(size_t(cells.count()), 0);
        cells.joined.assign(size_t(cells.count()), 0);
        moved_.assign(size_t(cells.count()), Vec{});
        glow_.assign(size_t(cells.count()), Soft{});
        outside_.assign(size_t(cells.count()), 0.0f);
        share(threads_, int(list_.size()), 64, [&](int from, int to) {
            for (int entry = from; entry < to; ++entry) {
                const int index = list_[size_t(entry)];
                Vec place = cells.place(index);
                // A cell whose middle is all but on a wall sees only that wall: it steps off it.
                float nearest = FAR;
                Vec off;
                for (Vec way : {Vec{1, 0, 0}, Vec{-1, 0, 0}, Vec{0, 1, 0}, Vec{0, -1, 0}, Vec{0, 0, 1}, Vec{0, 0, -1}}) {
                    float t = tracer_.trace(place, way, cells.cell * 0.3f).t;
                    if (t < cells.cell * 0.3f && t < nearest) { nearest = t; off = way * (t - cells.cell * 0.3f); }
                }
                if (nearest < FAR && tracer_.trace(place, normalized(off), length(off) + cells.cell * 0.1f).triangle < 0) place += off;
                moved_[size_t(index)] = place;
                for (int axis = 0; axis < 3; ++axis) {
                    Vec way;
                    way[axis] = 1;
                    if (tracer_.trace(cells.place(index), way, cells.cell).triangle < 0) cells.joined[size_t(index)] |= uint8_t(1 << axis);
                }
                int close = 0, behind = 0, far = 0;
                const Vec* ways = looking(cells, index);
                for (size_t ray = 0; ray < rays; ++ray) {
                    Met& met = met_[size_t(entry) * rays + ray];
                    Hit hit = tracer_.trace(place, ways[ray]);
                    if (hit.triangle < 0) { met.state = SKY; ++far; continue; }
                    if (hit.t < cells.cell * 0.5f) ++close;
                    if (hit.t > 1.0f) ++far;
                    Seen seen = tracer_.look(place, ways[ray], hit);
                    if (seen.back) ++behind;
                    // Files have walls of pure white, which would pass on light for ever.
                    seen.paint = lowest(seen.paint, {0.8f, 0.8f, 0.8f});
                    met.t = to_half(hit.t);
                    met.paint[0] = to_byte(std::sqrt(seen.paint.x)); met.paint[1] = to_byte(std::sqrt(seen.paint.y)); met.paint[2] = to_byte(std::sqrt(seen.paint.z));
                    fold(seen.normal, met.normal);
                    float facing = dot(seen.normal, sun.to);
                    met.state = facing > 0 ? uint8_t(sun.lit(seen.at + seen.normal * 0.02f) * 200.0f) : 0;
                    if (light_of(seen.glow) > 0) glow_[size_t(index)].add(seen.glow, ways[ray], 1.0f / float(rays));
                }
                // Inside a wall or a closed thing such as a lamp, under the ground, or behind a wall that has only the one side.
                cells.open[size_t(index)] = close <= int(rays) * 3 / 4 && far * 40 > int(rays) && !(faces_tell_ && behind > int(rays) * 3 / 10);
                int sky = 0;
                for (size_t ray = 0; ray < rays; ++ray) sky += met_[size_t(entry) * rays + ray].state == SKY;
                outside_[size_t(index)] = float(sky) / float(rays);
            }
        });
        find_far(cells);
    }

    // How many cells it is through the air from the entry. Where the two sides of a wall want the same cell,
    // the side that is nearer has it.
    void find_far(const Cells& cells) {
        far_.assign(size_t(cells.count()), std::numeric_limits<int>::max());
        std::vector<uint8_t> near_something(size_t(cells.count()));
        for (int index : list_) near_something[size_t(index)] = 1;
        const int step[3] = {1, cells.size[0], cells.size[0] * cells.size[1]};
        int start = 0;
        for (int axis = 0; axis < 3; ++axis) start += step[axis] * std::min(std::max(int(std::lround((scene_.eye[axis] - cells.origin[axis]) / cells.cell)), 0), cells.size[axis] - 1);
        std::vector<int> next{start};
        far_[size_t(start)] = 0;
        for (size_t head = 0; head < next.size(); ++head) for (int axis = 0; axis < 3; ++axis) for (int side : {-1, 1}) {
            const int index = next[head], at = index / step[axis] % cells.size[axis] + side, beside = index + side * step[axis];
            if (at < 0 || at >= cells.size[axis] || far_[size_t(beside)] != std::numeric_limits<int>::max()) continue;
            const int first = side < 0 ? beside : index;
            if (near_something[size_t(first)] && !(cells.joined[size_t(first)] >> axis & 1)) continue;
            far_[size_t(beside)] = far_[size_t(index)] + 1;
            next.push_back(beside);
        }
    }

    // The light goes round: first the sky, the sun and what glows, then what each surface passes on.
    void settle(Cells& cells, const Sun& sun) {
        const size_t rays = rays_;
        const float part = 1.0f / float(rays);
        cells.light.assign(size_t(cells.count()), Soft{});
        // Rooms without a window still have lamps somewhere that the file says nothing of: every surface gives
        // off a little by itself, less where something stands close in front of it.
        const float own = 0.22f;
        for (int pass = 0; pass <= PASSES; ++pass) {
            std::vector<Soft> next(size_t(cells.count()));
            share(threads_, int(list_.size()), 64, [&](int from, int to) {
                for (int entry = from; entry < to; ++entry) {
                    const int index = list_[size_t(entry)];
                    Soft sum = glow_[size_t(index)];
                    const Vec* ways = looking(cells, index);
                    for (size_t ray = 0; ray < rays; ++ray) {
                        const Met& met = met_[size_t(entry) * rays + ray];
                        Vec way = ways[ray];
                        if (met.state == SKY) { sum.add(sky(way), way, part); continue; }
                        float t = from_half(met.t);
                        Vec normal = unfold(met.normal);
                        Vec paint{float(met.paint[0]) / 255.0f, float(met.paint[1]) / 255.0f, float(met.paint[2]) / 255.0f};
                        paint = paint * paint;
                        Vec light = Vec{1, 1, 1} * (own * std::min(0.25f + t * 0.6f, 1.0f));
                        if (met.state) light += sun.colour * (float(met.state) / 200.0f * std::max(dot(normal, sun.to), 0.0f));
                        if (pass > 0) light += cells.at(moved_[size_t(index)] + way * t + before(normal, cells.cell)).on(normal);
                        sum.add(paint * light, way, part);
                    }
                    next[size_t(index)] = sum;
                }
            });
            cells.light = std::move(next);
            even_out(cells);
            std::vector<uint8_t> open = cells.open;
            fill_buried(cells);
            keep_out(cells);
            if (pass < PASSES) cells.open = std::move(open);
        }
    }

    const Vec* looking(const Cells& cells, int index) const {
        int x = index % cells.size[0], y = index / cells.size[0] % cells.size[1], z = index / cells.size[0] / cells.size[1];
        return &ways_[size_t((x & 3) | (y & 3) << 2 | (z & 3) << 4) * rays_];
    }

    // Each cell takes from those beside it along every axis in turn, unless a wall stands between them.
    void even_out(Cells& cells) const {
        const int step[3] = {1, cells.size[0], cells.size[0] * cells.size[1]};
        const int rounds = cells.cell < 0.15f ? 4 : cells.cell < 0.25f ? 3 : 2;
        std::vector<Soft> next(list_.size());
        for (int turn = 0; turn < rounds * 3; ++turn) {
            const int axis = turn % 3;
            share(threads_, int(list_.size()), 1024, [&](int from, int to) {
                for (int entry = from; entry < to; ++entry) {
                    const int index = list_[size_t(entry)], at = index / step[axis] % cells.size[axis];
                    if (!cells.open[size_t(index)]) { next[size_t(entry)] = cells.light[size_t(index)]; continue; }
                    Soft sum = cells.light[size_t(index)] * 2.0f;
                    float weight = 2;
                    if (at > 0 && cells.open[size_t(index - step[axis])] && cells.joined[size_t(index - step[axis])] >> axis & 1) { sum += cells.light[size_t(index - step[axis])]; weight += 1; }
                    if (at + 1 < cells.size[axis] && cells.open[size_t(index + step[axis])] && cells.joined[size_t(index)] >> axis & 1) { sum += cells.light[size_t(index + step[axis])]; weight += 1; }
                    next[size_t(entry)] = sum * (1.0f / weight);
                }
            });
            share(threads_, int(list_.size()), 4096, [&](int from, int to) { for (int entry = from; entry < to; ++entry) cells.light[size_t(list_[size_t(entry)])] = next[size_t(entry)]; });
        }
    }

    // Cells inside walls have no light of their own to give and would darken what is in front of the wall.
    void fill_buried(Cells& cells) const {
        const int step[3] = {1, cells.size[0], cells.size[0] * cells.size[1]};
        for (int round = 0; round < 3; ++round) {
            std::vector<uint8_t> open = cells.open;
            share(threads_, int(list_.size()), 1024, [&](int from, int to) {
                for (int entry = from; entry < to; ++entry) {
                    const int index = list_[size_t(entry)];
                    if (cells.open[size_t(index)]) continue;
                    int found[6], count = 0, nearest = std::numeric_limits<int>::max();
                    for (int axis = 0; axis < 3; ++axis) for (int side : {-1, 1}) {
                        const int at = index / step[axis] % cells.size[axis] + side, beside = index + side * step[axis];
                        if (at < 0 || at >= cells.size[axis] || !cells.open[size_t(beside)]) continue;
                        found[count++] = beside;
                        nearest = std::min(nearest, far_[size_t(beside)]);
                    }
                    Soft sum;
                    float weight = 0;
                    for (int one = 0; one < count; ++one) if (far_[size_t(found[one])] - 3 <= nearest) { sum += cells.light[size_t(found[one])]; weight += 1; }
                    if (weight > 0) { cells.light[size_t(index)] = sum * (1.0f / weight); open[size_t(index)] = 1; }
                }
            });
            cells.open = std::move(open);
        }
    }

    // Whatever is still without light takes that of the nearest cell that has some: a scene can reach beyond
    // the block, and what is there reads its rim.
    void spread(Cells& cells) const {
        const int step[3] = {1, cells.size[0], cells.size[0] * cells.size[1]};
        std::vector<int> next;
        for (int index = 0; index < cells.count(); ++index) if (cells.open[size_t(index)]) next.push_back(index);
        for (size_t head = 0; head < next.size(); ++head) for (int axis = 0; axis < 3; ++axis) for (int side : {-1, 1}) {
            const int at = next[head] / step[axis] % cells.size[axis] + side, beside = next[head] + side * step[axis];
            if (at < 0 || at >= cells.size[axis] || cells.open[size_t(beside)]) continue;
            cells.open[size_t(beside)] = 1;
            cells.light[size_t(beside)] = cells.light[size_t(next[head])];
            next.push_back(beside);
        }
    }

    // In a corner the light is read from between cells of which some lie beyond the wall. Where those stand in
    // the open a bright line would run along every edge of the room, so the room's own light goes on
    // through its walls for a cell or two.
    void keep_out(Cells& cells) const {
        const int step[3] = {1, cells.size[0], cells.size[0] * cells.size[1]};
        std::vector<float> outside = outside_;
        for (int round = 0; round < 3; ++round) {
            std::vector<Soft> light = cells.light;
            std::vector<float> after = outside;
            share(threads_, int(list_.size()), 1024, [&](int from, int to) {
                for (int entry = from; entry < to; ++entry) {
                    const int index = list_[size_t(entry)];
                    if (outside[size_t(index)] < 0.2f || !cells.open[size_t(index)]) continue;
                    Soft sum;
                    float weight = 0, open = 1;
                    for (int axis = 0; axis < 3; ++axis) for (int side : {-1, 1}) {
                        int at = index / step[axis] % cells.size[axis] + side, beside = index + side * step[axis];
                        if (at < 0 || at >= cells.size[axis] || !cells.open[size_t(beside)]) continue;
                        // The later rounds only go round corners, from cells that were given a room's light already.
                        bool wall = !(cells.joined[size_t(side < 0 ? beside : index)] >> axis & 1);
                        if (!(wall || outside[size_t(beside)] < 0) || std::fabs(outside[size_t(beside)]) > outside[size_t(index)] * 0.6f) continue;
                        if (outside[size_t(beside)] >= 0 && far_[size_t(beside)] > far_[size_t(index)]) continue;
                        if (light_of(cells.light[size_t(beside)].mean) > light_of(cells.light[size_t(index)].mean)) continue;
                        sum += cells.light[size_t(beside)];
                        open = std::min(open, std::fabs(outside[size_t(beside)]));
                        weight += 1;
                    }
                    if (weight == 0) continue;
                    light[size_t(index)] = sum * (1.0f / weight);
                    after[size_t(index)] = -std::max(open, 1e-6f);
                }
            });
            cells.light = std::move(light);
            outside = std::move(after);
        }
    }

    Vec falling(const Bake& bake, const Seen& seen) const {
        Vec light = bake.cells.at(seen.at + before(seen.normal, bake.cells.cell)).on(seen.normal);
        float facing = dot(seen.normal, bake.sun.to);
        if (facing > 0) light += bake.sun.colour * (facing * bake.sun.lit(seen.at + seen.normal * 0.02f));
        return light;
    }

    // As eyes get used to a room: what is seen from the entry comes out at about the same brightness
    // whether the place has a glass front or a single lamp.
    void expose(Bake& bake, const std::vector<View>& seen) {
        double sum = 0, all = 0, paint = 0;
        Vec colour;
        std::vector<float> falls;
        for (const View& view : seen) {
            float weight = 1.0f / (1.0f + view.t * 0.1f);
            Vec light = bake.cells.at(view.seen.at + before(view.seen.normal, bake.cells.cell)).on(view.seen.normal);
            sum += double(std::log(std::max(light_of(light), 0.002f)) * weight);
            falls.push_back(std::max(light_of(light * view.seen.paint) / 0.72f, light_of(light) / 2.0f));
            paint += double(std::log(std::max(light_of(view.seen.paint), 0.02f)) * weight);
            all += double(weight);
            colour += light * (weight / std::max(light_of(light), 0.002f));
        }
        float usual = all > 0 ? float(std::exp(sum / all)) : 1.0f;
        // A dark room gets more light, though not so much that it stops looking dark.
        float painted = all > 0 ? float(std::exp(paint / all)) : 0.5f;
        bake.exposure = std::min(std::max(0.72f / usual * std::min(std::max(std::pow(painted / 0.45f, -0.4f), 0.85f), 2.2f), 0.35f), 60.0f);
        // White walls in the open must not all come out as one white.
        if (!falls.empty()) {
            auto most = falls.begin() + std::ptrdiff_t(falls.size() * 4 / 5);
            std::nth_element(falls.begin(), most, falls.end());
            bake.exposure = std::min(bake.exposure, 1.0f / std::max(*most, 0.001f));
        }
        bake.sky_seen = 1.0f - float(seen.size()) / 1536.0f;
        // Nor does white look yellow for long in a room with a wooden floor: most of the cast is taken out.
        for (int channel = 0; channel < 3; ++channel) bake.balance[channel] = all > 0 ? std::min(std::max(1.0f / std::pow(std::max(colour[channel] / float(all), 0.05f), 0.6f), 0.6f), 1.6f) : 1.0f;
        for (Soft& soft : bake.cells.light) {
            soft.mean = soft.mean * bake.balance;
            for (int channel = 0; channel < 3; ++channel) soft.lean[channel] = soft.lean[channel] * bake.balance[channel];
        }
        // The sun outshines a room many times over. On a screen that is only white, so it is held back.
        float strongest = 1.7f / bake.exposure;
        bake.sun.colour = bake.sun.colour * std::min(strongest / bake.sun.colour.x, 1.0f);
    }

    // The walls around the entry, for reflections to stay where they belong as the viewer walks.
    void find_room(Bake& bake) {
        std::vector<Vec> ways = evenly(1024, 0.7f);
        std::vector<float> reach[6];
        for (Vec way : ways) {
            Hit hit = tracer_.trace(bake.eye, way);
            for (int axis = 0; axis < 3; ++axis) {
                if (std::fabs(way[axis]) < 0.55f) continue;
                float along = hit.triangle < 0 ? 40.0f : std::min(hit.t * std::fabs(way[axis]), 40.0f);
                reach[axis * 2 + (way[axis] > 0 ? 1 : 0)].push_back(along);
            }
        }
        for (int axis = 0; axis < 3; ++axis) for (int side = 0; side < 2; ++side) {
            std::vector<float>& found = reach[axis * 2 + side];
            float along = 5;
            if (!found.empty()) {
                // Most of the furniture is nearer than the wall.
                std::nth_element(found.begin(), found.begin() + std::ptrdiff_t(found.size() * 7 / 10), found.end());
                along = std::max(found[found.size() * 7 / 10], 0.5f);
            }
            (side ? bake.room.high : bake.room.low)[axis] = bake.eye[axis] + (side ? along : -along);
        }
    }

    static Vec face_way(int face, float u, float v) {
        // OpenGL's cube faces, rows from the top.
        switch (face) {
            case 0: return normalized({1, -v, -u});
            case 1: return normalized({-1, -v, u});
            case 2: return normalized({u, 1, v});
            case 3: return normalized({u, -1, -v});
            case 4: return normalized({u, -v, 1});
            default: return normalized({-u, -v, -1});
        }
    }

    // The room as it looks from the entry, then ever blurrier for ever rougher surfaces.
    void mirror(Bake& bake) {
        int size = int(scene_.mirror_size);
        if (size < 8) return;
        while (size & (size - 1)) size &= size - 1;
        bake.mirror_size = size;
        std::vector<std::vector<Vec>> levels;
        levels.emplace_back(size_t(size) * size_t(size) * 6);
        share(threads_, size * 6, 4, [&](int from, int to) {
            for (int line = from; line < to; ++line) for (int column = 0; column < size; ++column) {
                Vec sum;
                for (int part = 0; part < 4; ++part) {
                    float u = (float(column) + (part & 1 ? 0.75f : 0.25f)) / float(size) * 2 - 1, v = (float(line % size) + (part & 2 ? 0.75f : 0.25f)) / float(size) * 2 - 1;
                    sum += shine(bake, face_way(line / size, u, v));
                }
                levels[0][size_t(line) * size_t(size) + size_t(column)] = sum * (0.25f * bake.exposure);
            }
        });
        // Halved pictures to read the rougher levels from, so that few samples do.
        std::vector<std::vector<Vec>> halves{levels[0]};
        for (int edge = size / 2; edge >= 4; edge /= 2) {
            const std::vector<Vec>& above = halves.back();
            std::vector<Vec> half(size_t(edge) * size_t(edge) * 6);
            for (int face = 0; face < 6; ++face) for (int y = 0; y < edge; ++y) for (int x = 0; x < edge; ++x) {
                size_t base = (size_t(face) * size_t(edge) * 2 + size_t(y) * 2) * size_t(edge) * 2 + size_t(x) * 2;
                half[(size_t(face) * size_t(edge) + size_t(y)) * size_t(edge) + size_t(x)] = (above[base] + above[base + 1] + above[base + size_t(edge) * 2] + above[base + size_t(edge) * 2 + 1]) * 0.25f;
            }
            halves.push_back(std::move(half));
        }
        auto read = [&](Vec way, float level) {
            size_t which = std::min(size_t(std::max(level, 0.0f)), halves.size() - 1);
            int edge = size >> which, face;
            Vec a{std::fabs(way.x), std::fabs(way.y), std::fabs(way.z)};
            float u, v;
            if (a.x >= a.y && a.x >= a.z) { face = way.x > 0 ? 0 : 1; u = (way.x > 0 ? -way.z : way.z) / a.x; v = -way.y / a.x; }
            else if (a.y >= a.z) { face = way.y > 0 ? 2 : 3; u = way.x / a.y; v = (way.y > 0 ? way.z : -way.z) / a.y; }
            else { face = way.z > 0 ? 4 : 5; u = (way.z > 0 ? way.x : -way.x) / a.z; v = -way.y / a.z; }
            int x = std::min(std::max(int((u * 0.5f + 0.5f) * float(edge)), 0), edge - 1), y = std::min(std::max(int((v * 0.5f + 0.5f) * float(edge)), 0), edge - 1);
            return halves[which][(size_t(face) * size_t(edge) + size_t(y)) * size_t(edge) + size_t(x)];
        };
        int count = 1;
        while (size >> count) ++count;
        for (int level = 1; level < count; ++level) {
            const int edge = size >> level;
            const float rough = float(level) / float(count - 1), alpha = rough * rough;
            constexpr int SAMPLES = 48;
            std::vector<Vec> made(size_t(edge) * size_t(edge) * 6);
            share(threads_, edge * 6, 2, [&](int from, int to) {
                for (int line = from; line < to; ++line) for (int column = 0; column < edge; ++column) {
                    Vec n = face_way(line / edge, (float(column) + 0.5f) / float(edge) * 2 - 1, (float(line % edge) + 0.5f) / float(edge) * 2 - 1);
                    Vec side = normalized(cross(std::fabs(n.y) < 0.9f ? Vec{0, 1, 0} : Vec{1, 0, 0}, n)), over = cross(n, side), sum;
                    float all = 0;
                    for (int sample = 0; sample < SAMPLES; ++sample) {
                        float a = (float(sample) + 0.5f) / float(SAMPLES), b = float(sample) * 2.39996323f;
                        float c = std::sqrt((1 - a) / (1 + (alpha * alpha - 1) * a)), s = std::sqrt(std::max(1 - c * c, 0.0f));
                        Vec h = side * (std::cos(b) * s) + over * (std::sin(b) * s) + n * c;
                        Vec l = h * (2 * dot(n, h)) - n;
                        float weight = dot(n, l);
                        if (weight <= 0) continue;
                        float d = c * c * (alpha * alpha - 1) + 1, spread = alpha * alpha / (PI * d * d) * 0.25f;
                        float wide = 1.0f / (float(SAMPLES) * std::max(spread, 1e-5f)), texel = 4 * PI / (6.0f * float(size) * float(size));
                        sum += read(normalized(l), 0.5f * std::log2(wide / texel) + 0.5f) * weight;
                        all += weight;
                    }
                    made[size_t(line) * size_t(edge) + size_t(column)] = all > 0 ? sum * (1 / all) : read(n, 9);
                }
            });
            levels.push_back(std::move(made));
        }
        bake.mirror_levels = count;
        for (int face = 0; face < 6; ++face) for (int level = 0; level < count; ++level) {
            size_t part = size_t(size >> level) * size_t(size >> level);
            const std::vector<Vec>& from = levels[size_t(level)];
            bake.mirror.insert(bake.mirror.end(), from.begin() + std::ptrdiff_t(part * size_t(face)), from.begin() + std::ptrdiff_t(part * size_t(face + 1)));
        }
    }

    Vec shine(const Bake& bake, Vec way) const {
        Hit hit = tracer_.trace(bake.eye, way);
        // Outside is many times brighter than any wall: windows are what a polished floor shows.
        if (hit.triangle < 0) return sky(way) * (3.2f / bake.exposure);
        Seen seen = tracer_.look(bake.eye, way, hit);
        return seen.paint * falling(bake, seen) + seen.glow;
    }

    const Scene& scene_;
    const Tracer& tracer_;
    int threads_;
    std::vector<int> list_; // The cells there is light in.
    static constexpr int SETS = 64; // One for each cell of a block of four by four by four.
    uint32_t rays_ = 0;
    std::vector<Vec> ways_, moved_;
    std::vector<Met> met_;
    std::vector<Soft> glow_;
    std::vector<float> outside_; // The share of sky around a cell.
    std::vector<int> far_;
    bool faces_tell_ = true;
};

// --------------------------------------------------------------------------------------- handing it over

class Writer {
public:
    explicit Writer(const std::string& path) : file_(std::filesystem::u8path(path), std::ios::binary | std::ios::trunc) {
        if (!file_) throw std::runtime_error("light could not be saved");
    }
    template <class T> void one(const T& value) { file_.write(reinterpret_cast<const char*>(&value), sizeof value); }
    template <class T> void many(const std::vector<T>& values) { file_.write(reinterpret_cast<const char*>(values.data()), std::streamsize(values.size() * sizeof(T))); }
    void close() { file_.close(); if (!file_) throw std::runtime_error("light could not be saved"); }
private:
    std::ofstream file_;
};

void write_bake(const std::string& path, const Bake& bake) {
    const Cells& cells = bake.cells;
    // Two pictures of every cell: which way its light leans and how much there is of it (as a square root,
    // for the dark end), then its colour.
    float peak = 0.01f;
    std::vector<Vec> lean(cells.light.size());
    std::vector<float> amount(cells.light.size());
    std::vector<uint8_t> leaning(cells.light.size() * 4), colour(cells.light.size() * 4);
    for (size_t index = 0; index < cells.light.size(); ++index) {
        const Soft& soft = cells.light[index];
        amount[index] = light_of(soft.mean) * bake.exposure;
        for (int axis = 0; axis < 3; ++axis) lean[index][axis] = light_of({soft.lean[0][axis], soft.lean[1][axis], soft.lean[2][axis]}) / std::max(light_of(soft.mean), 1e-6f);
        peak = std::max(peak, std::min(amount[index], 4.0f));
        float most = std::max(std::max(soft.mean.x, soft.mean.y), std::max(soft.mean.z, 1e-6f));
        colour[index * 4] = to_byte(soft.mean.x / most);
        colour[index * 4 + 1] = to_byte(soft.mean.y / most);
        colour[index * 4 + 2] = to_byte(soft.mean.z / most);
        // What the colour takes away from the amount is put back.
        colour[index * 4 + 3] = to_byte(light_of(soft.mean) / most);
    }
    for (size_t index = 0; index < cells.light.size(); ++index) {
        for (int axis = 0; axis < 3; ++axis) leaning[index * 4 + size_t(axis)] = to_byte(lean[index][axis] * 0.5f + 0.5f);
        leaning[index * 4 + 3] = to_byte(std::sqrt(std::min(amount[index] / peak, 1.0f)));
    }
    Writer out(path);
    out.one(MAGIC);
    out.one(VERSION);
    for (int size : cells.size) out.one(int32_t(size));
    out.one(int32_t(bake.sun.size));
    out.one(int32_t(bake.mirror_size));
    out.one(int32_t(bake.mirror_levels));
    out.one(cells.origin - Vec{1, 1, 1} * (cells.cell * 0.5f));
    out.one(cells.cell);
    out.one(peak);
    out.one(bake.sun.to);
    out.one(bake.sun.colour * bake.exposure);
    out.one(bake.sun.corner);
    out.one(bake.sun.right * (1 / bake.sun.width));
    out.one(bake.sun.up * (1 / bake.sun.height));
    out.one(bake.sun.depth);
    out.one(bake.eye);
    out.one(bake.room.low);
    out.one(bake.room.high);
    out.one(bake.sun_seen);
    out.one(bake.sky_seen);
    out.one(bake.exposure);
    out.many(leaning);
    out.many(colour);
    std::vector<uint16_t> halves(bake.sun.reach.size());
    for (size_t index = 0; index < halves.size(); ++index) halves[index] = uint16_t(clamp01(bake.sun.reach[index]) * 65535.0f + 0.5f);
    out.many(halves);
    halves.resize(bake.mirror.size() * 3);
    for (size_t index = 0; index < bake.mirror.size(); ++index) for (int channel = 0; channel < 3; ++channel) halves[index * 3 + size_t(channel)] = to_half(std::min(bake.mirror[index][channel], 16.0f));
    out.many(halves);
    out.close();
}

} // namespace

int thru3d_scene_light(const char* input, const char* output, int threads, char* error, size_t error_size) {
    try {
        Clock clock;
        Scene scene = read_scene(input);
        clock.mark("read");
        threads = std::min(std::max(threads, 1), 16);
        Tracer tracer(scene, threads);
        clock.mark("tree");
        write_bake(output, Lighter(scene, tracer, threads).run());
        return 0;
    } catch (const std::exception& problem) {
        if (error && error_size) std::snprintf(error, error_size, "%s", problem.what());
    } catch (...) {
        if (error && error_size) std::snprintf(error, error_size, "light could not be worked out");
    }
    return 1;
}
