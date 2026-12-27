#pragma once
// DJI .osv (Osmo 360, Osmo 360 II): an MP4 with a track per lens, as the newer Insta360 cameras write, and a "djmd" data
// track with one protobuf message a frame. The first message has the calibration, each has the attitude of its frame.
// Fills the same Recording, so everything behind it is the .insv path.
// Field numbers and conventions were measured on one clip of either camera.
// The messages hold the camera's serial number, which must not reach a
// log. Plain C++ without Android or FFmpeg, so the host test builds it.
#include "insv_lens.h"
#include <mutex>

namespace quest::insv {
// What turns an attitude of the file into one of Recording's.
struct OsvMotion {
    int generation = 0;       // 1: Osmo 360, 2: Osmo 360 II; the two number their fields differently
    int late = 7;             // entries of a frame's batch, 1000 a second, before the one its picture was taken at
    Matrix mount;             // sensor -> first lens
};

namespace detail {
struct Bytes { const uint8_t* at = nullptr; size_t size = 0; };
struct Piece { int number = 0, wire = 0; uint64_t whole = 0; Bytes bytes; };

// The next field of a message; false at its end or where it is damaged.
inline bool next(Bytes* rest, Piece* out) {
    const uint8_t *at = rest->at, *end = rest->at + rest->size;
    auto varint = [&](uint64_t* to) {
        *to = 0;
        for (int shift = 0; shift < 64 && at < end; shift += 7) {
            const uint8_t byte = *at++;
            *to |= static_cast<uint64_t>(byte & 127) << shift;
            if (byte < 128) return true;
        }
        return false;
    };
    uint64_t key = 0, length = 0;
    *out = {};
    if (!rest->size || !varint(&key) || !(key >> 3) || key >> 3 > 536870911) { *rest = {}; return false; }
    out->number = static_cast<int>(key >> 3);
    out->wire = static_cast<int>(key & 7);
    const bool known = out->wire == 0 ? varint(&out->whole) : out->wire == 2 ? varint(&length) : out->wire == 1 || out->wire == 5;
    if (out->wire == 1) length = 8;
    if (out->wire == 5) length = 4;
    if (!known || length > static_cast<uint64_t>(end - at)) { *rest = {}; return false; }
    out->bytes = {at, static_cast<size_t>(length)};
    at += length;
    *rest = {at, static_cast<size_t>(end - at)};
    return true;
}
// The last field of that number and kind.
inline bool find(Bytes message, int number, int wire, Piece* out) {
    bool found = false;
    for (Piece piece; next(&message, &piece);) if (piece.number == number && piece.wire == wire) { *out = piece; found = true; }
    return found;
}
inline Bytes inside(Bytes message, std::initializer_list<int> path) {
    for (const int number : path) {
        Piece piece;
        if (!find(message, number, 2, &piece)) return {};
        message = piece.bytes;
    }
    return message;
}
// A number the camera leaves out is zero.
inline double real(Bytes message, int number) {
    Piece piece;
    return find(message, number, 5, &piece) ? value<float>(piece.bytes.at) : 0.0;
}
inline uint64_t whole(Bytes message, int number) {
    Piece piece;
    return find(message, number, 0, &piece) ? piece.whole : 0;
}
inline std::string words(Bytes message, std::initializer_list<int> path, size_t most) {
    const Bytes found = inside(message, path);
    return {reinterpret_cast<const char*>(found.at), std::min(found.size, most)};
}
// Stored w, x, y, z.
inline bool rotation(Bytes message, Matrix* out) {
    double w = real(message, 1), x = real(message, 2), y = real(message, 3), z = real(message, 4);
    const double norm = std::sqrt(w * w + x * x + y * y + z * z);
    if (!(norm > 0.9 && norm < 1.1)) return false;
    w /= norm; x /= norm; y /= norm; z /= norm;
    *out = {{1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w),
             2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w),
             2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)}};
    return true;
}
// x, y, z, w of a rotation, by whichever of the four is large.
inline void quaternion(const Matrix& a, double out[4]) {
    const double *m = a.m, trace = m[0] + m[4] + m[8];
    if (trace > 0) {
        const double s = std::sqrt(trace + 1) * 2;
        out[0] = (m[7] - m[5]) / s; out[1] = (m[2] - m[6]) / s; out[2] = (m[3] - m[1]) / s; out[3] = s / 4;
        return;
    }
    const int i = m[0] > m[4] && m[0] > m[8] ? 0 : m[4] > m[8] ? 1 : 2, j = (i + 1) % 3, k = (i + 2) % 3;
    const double s = std::sqrt(std::max(1 + m[i * 4] - m[j * 4] - m[k * 4], 1e-12)) * 2;
    out[i] = s / 4; out[j] = (m[j * 3 + i] + m[i * 3 + j]) / s; out[k] = (m[k * 3 + i] + m[i * 3 + k]) / s;
    out[3] = (m[k * 3 + j] - m[j * 3 + k]) / s;
}
// r = f * (t + k1 t^3 + ... + k5 t^11), t the angle from the axis; a direction of the body -> one of the lens.
inline bool osv_lens(Bytes slot, bool bent, Lens* lens, Matrix* place, double* side) {
    lens->angular = true;
    lens->fx = real(slot, 1); lens->fy = real(slot, 2); lens->cx = real(slot, 3); lens->cy = real(slot, 4);
    for (int i = 0; i < 4; ++i) lens->k[i] = real(slot, 5 + i);
    lens->rest[0] = real(slot, 15);
    const Bytes across = inside(slot, {20});
    if (bent && across.size == 8) for (int i = 0; i < 2; ++i) lens->rest[1 + i] = value<float>(across.at + i * 4);
    *side = real(slot, 10);
    if (!(*side >= 256 && *side <= 32768) || real(slot, 11) != *side) return false;
    if (!(lens->fx > *side / 8 && lens->fx < *side / 2 && lens->fy > *side / 8 && lens->fy < *side / 2)) return false;
    if (!(std::fabs(lens->cx - *side / 2) < *side / 8 && std::fabs(lens->cy - *side / 2) < *side / 8)) return false;
    for (const double v : lens->k) if (!(std::fabs(v) < 10)) return false;
    for (const double v : lens->rest) if (!(std::fabs(v) < 10)) return false;
    return rotation(inside(slot, {28}), place);
}
} // namespace detail

// From the attitude track's message of one frame. `late` as above.
inline bool osv_attitude(const OsvMotion& motion, const uint8_t* data, size_t size, int64_t us, Attitude* out) {
    using namespace detail;
    if (!motion.generation) return false;
    const Bytes frame = inside({data, size}, {3});
    Bytes rest = inside(frame, {3, 2, 1}), chosen;
    int count = 0;
    for (Piece piece; next(&rest, &piece);) if (piece.number == 3 && piece.wire == 2 && count++ <= motion.late) chosen = piece.bytes;
    if (!count) chosen = inside(frame, {2, motion.generation == 1 ? 9 : 22});
    Matrix turn;
    if (!rotation(chosen, &turn)) return false;
    // Camera -> world, z pointing down there. Recording wants world -> camera, z up, on its own axes: insv_lens.h.
    static const Matrix axes{{0, 1, 0, 0, 0, -1, -1, 0, 0}}, world{{1, 0, 0, 0, 0, -1, 0, 1, 0}};
    out->us = us;
    quaternion(transpose(axes) * motion.mount * transpose(turn) * world * axes, out->q);
    return true;
}

// `first`: the attitude track's first message. `width`: of a lens's picture. False as in parse().
inline bool parse_osv(const uint8_t* data, size_t size, int width, Recording* out, OsvMotion* motion, std::string* why) {
    using namespace detail;
    const Bytes message{data, size}, about = inside(message, {1});
    out->camera = words(about, {1, 10}, 48);
    out->firmware = words(about, {1, 3}, 48);
    const std::string schema = words(about, {1, 1}, 32);
    *motion = {};
    Matrix place[2];
    for (const int home : {6, 5}) {
        const Bytes block = inside(message, {2, home});
        // The camera keeps a pair for each of its lens covers and distances. The one that makes the pictures meet was
        // found on far scenery: 17 on the first camera; on the second 11, the only one whose tangential terms count.
        const bool bent = home == 5 && whole(inside(block, {11}), 30) == 1;
        for (const int slot : {17, 3, 1, 11}) {
            const int from = bent ? 11 : slot;
            double side[2] = {};
            if (!osv_lens(inside(block, {from}), bent, &out->lens[0], &place[0], &side[0]) ||
                !osv_lens(inside(block, {from + 1}), bent, &out->lens[1], &place[1], &side[1]) || side[0] != side[1]) continue;
            out->calibrated = out->frame = side[0];
            motion->generation = home == 6 ? 1 : 2;
            break;
        }
        if (motion->generation) break;
    }
    const Matrix between = place[1] * transpose(place[0]);
    if (!motion->generation || between.m[8] > -0.9) {
        *motion = {};
        *why = "calibration " + out->camera.substr(0, 24) + " " + out->firmware.substr(0, 12) + " " + schema;
        return false;
    }
    std::copy_n(Matrix{}.m, 9, out->lens[0].turn);
    std::copy_n(between.m, 9, out->lens[1].turn);
    out->two_tracks = true;
    // At full size the picture is the calibrated square. Below it the camera leaves some of the edge out (6K: 32 pixels
    // a side, as published), told by the focal length it gives for the picture itself.
    out->shown = out->calibrated;
    const double focal = motion->generation == 1 ? real(inside(about, {8}), 1) : 0;
    if (width > 0 && width < out->calibrated && focal > 0) {
        const double shown = width * out->lens[0].fx / focal;
        if (shown > out->calibrated * 0.9 && shown < out->calibrated) out->shown = shown;
    }
    const Matrix body = motion->generation == 1 ? Matrix{{0, 1, 0, 1, 0, 0, 0, 0, -1}} : Matrix{{0, -1, 0, 0, 0, 1, -1, 0, 0}};
    motion->mount = place[0] * body;
    // The heading of this one faces ahead. The others come along with the film: read beforehand, a long one over a
    // network would take thousands of requests.
    out->first_us = 0;
    Attitude start;
    if (osv_attitude(*motion, data, size, 0, &start)) { out->attitude.push_back(start); out->attitude_from = "recorded"; }
    else motion->generation = 0;
    return true;
}

// Keeps what comes along with the film in order, whichever way it was sought through.
class LiveAttitude {
    std::mutex mutex;
public:
    OsvMotion motion;
    bool follows() const { return motion.generation != 0; }
    void add(Recording* file, int64_t us, const uint8_t* data, size_t size) {
        Attitude entry;
        if (!osv_attitude(motion, data, size, us, &entry)) return;
        std::lock_guard<std::mutex> lock(mutex);
        auto& list = file->attitude;
        const auto at = std::lower_bound(list.begin(), list.end(), us, [](const Attitude& a, int64_t t) { return a.us < t; });
        if (at == list.end() || at->us != us) list.insert(at, entry);
    }
    Matrix view(const Recording& file, int64_t us) {
        if (!follows()) return steady_view(file, us);
        std::lock_guard<std::mutex> lock(mutex);
        return steady_view(file, us);
    }
};
} // namespace quest::insv
