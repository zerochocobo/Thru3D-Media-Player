#pragma once
// Insta360 .insv/.lrv trailer: the camera's own lens calibration and its attitude: recorded per video frame by the
// X6, for others worked out from the motion sensor (insv_motion.h).
// Layout and conventions were measured on X6, X5, ONE RS, ONE X2 and ONE X clips.
// The metadata also holds the camera's serial number,
// which must not reach a log. Plain C++ without Android or FFmpeg, so the host test builds it.
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <map>
#include <string>
#include <utility>
#include <vector>

namespace quest::insv {

struct Lens {
    bool radial = false;      // ONE X: only the radius of the image circle is known
    double radius = 0;
    double xi = 0, fx = 0, fy = 0, cx = 0, cy = 0, k[4] = {};
    double rest[9] = {};      // the other bends, as the file has them: k5, four tangential, four of a thin prism; 0: not given
    double angles[3] = {};    // yaw, pitch, roll of the mounting, degrees
    bool angular = false;     // DJI (osv_format.h): fx, fy times a polynomial k, k5 of the angle from the axis, and placed by
    double turn[9] = {};      // this instead of the angles: first lens's direction -> this lens's
};

struct Attitude { int64_t us; double q[4]; }; // xyzw, world -> camera

struct Recording {
    std::string camera, firmware;
    Lens lens[2];
    double calibrated = 0, shown = 0; // side of the calibrated square; side of its centred part the video shows
    double frame = 0;                 // width the calibration gives each lens: `calibrated`, or more on a sensor that is no square
    bool two_tracks = false;          // calibration of a camera that records a track per lens (field 111, or the X4's)
    int64_t first_us = 0;             // attitude clock at the first video frame
    std::vector<Attitude> attitude;   // empty where there is none to go by; `attitude_from` says why
    const char* attitude_from = "none"; // for the log: "recorded", "computed" or what was missing
    int still_percent = 0;            // computed: how much of the time the camera stood still
    int64_t thumbnail_at = 0, thumbnail_bytes = 0;
};

// Reads exactly `bytes` at `at`; false on a short read.
using ReadAt = std::function<bool(int64_t at, void* to, size_t bytes)>;

namespace detail {
template<class T> T value(const uint8_t* at) { T out; std::memcpy(&out, at, sizeof(T)); return out; }

struct Field { uint64_t number = 0; std::string bytes; };

// Top-level protobuf fields; the last of a repeated one wins. False on anything malformed.
inline bool fields(const std::string& data, std::map<int, Field>* out) {
    size_t at = 0;
    auto varint = [&](uint64_t* to) {
        *to = 0;
        for (int shift = 0; shift < 64 && at < data.size(); shift += 7) {
            const auto byte = static_cast<uint8_t>(data[at++]);
            *to |= static_cast<uint64_t>(byte & 127) << shift;
            if (byte < 128) return true;
        }
        return false;
    };
    while (at < data.size()) {
        uint64_t key = 0, length = 0;
        if (!varint(&key)) return false;
        Field field;
        switch (key & 7) {
            case 0: if (!varint(&field.number)) return false; break;
            case 1: length = 8; break;
            case 2: if (!varint(&length)) return false; break;
            case 5: length = 4; break;
            default: return false;
        }
        if (length > data.size() - at) return false;
        field.bytes = data.substr(at, length);
        at += length;
        (*out)[static_cast<int>(key >> 3)] = std::move(field);
    }
    return true;
}

inline std::vector<double> numbers(const std::string& text) {
    std::vector<double> out;
    const char* at = text.c_str();
    while (*at) {
        char* end = nullptr;
        const double value = std::strtod(at, &end);
        if (end == at || !std::isfinite(value)) return {};
        out.push_back(value);
        at = *end == '_' ? end + 1 : end;
        if (*end && *end != '_') return {};
    }
    return out;
}

// `order`: field 80. 1: the first block is the second track's lens. 2: the first track's. 0: the file does not say.
inline bool lenses(const std::string& text, uint64_t order, Recording* out) {
    const auto v = numbers(text);
    const size_t per = v.size() == 56 ? 27 : v.size() == 40 ? 19 : v.size() == 16 ? 6 : 0;
    if (!per || v[0] != 2) return false;
    for (int index = 0; index < 2; ++index) {
        const double* p = &v[1 + index * per];
        const double side = per == 6 ? v[14] : p[per - 2];
        // The X4 gives the lenses' places on its whole 4:3 sensors, 8000 by 6000 each; the picture is a centred square of
        // that. Every other camera's are squares side by side.
        const double half = (per == 6 ? v[13] : p[per - 3]) / 2;
        const bool oblong = half > side;
        const double frame = oblong ? half : side, left = index * frame + (frame - side) / 2;
        Lens lens;
        if (per == 6) {
            lens.radial = true; lens.radius = p[0];
            lens.cx = p[1] - left; lens.cy = p[2];
            std::copy(p + 3, p + 6, lens.angles);
        } else {
            lens.xi = p[0]; lens.fx = p[1]; lens.fy = p[2];
            lens.cx = p[3] - left; lens.cy = p[4];
            std::copy(p + 5, p + 8, lens.angles);
            std::copy(p + 11, p + (per == 27 ? 15 : 14), lens.k);
            if (per == 27) std::copy(p + 15, p + 24, lens.rest);
        }
        if (!(side >= 256 && side <= 32768 && frame <= 32768) || (index && (side != out->calibrated || frame != out->frame))) return false;
        out->calibrated = side;
        out->frame = frame;
        // A centre outside the middle of the picture or an impossible focal length is not a calibration.
        if (std::fabs(lens.cx - side / 2) > side / 8 || std::fabs(lens.cy - side / 2) > side / 8) return false;
        const double reach = lens.radial ? lens.radius : lens.fx / (1 + lens.xi);
        if (!(reach > side / 16 && reach < side)) return false;
        out->lens[index] = lens;
    }
    if (order != 2 && (per == 27 || out->frame > out->calibrated)) {
        // A camera with a track per lens (X4 and later): the first block is the second track's lens. Previews leave
        // field 80 out and are the same. On an X4 Air, X5 and X6 things at the seam then meet within 0.04 degrees along it,
        // 0.1 to 0.5 the other way round: research/insv/lens_model.py. Published for the X4, which nobody has measured.
        std::swap(out->lens[0], out->lens[1]);
        // Seen from behind: yaw and pitch change sign, the roll does not. The X5 and X6 do without them: they are
        // under 0.6 degrees, and no way of turning them fits the films clearly better than none (lens_angles.py).
        const int sign = per == 27 ? 0 : -1;
        for (auto& lens : out->lens) { lens.angles[0] *= sign; lens.angles[1] *= sign; }
    }
    return true;
}

// For the log, when a calibration is not one the player knows: which camera, which field, how many numbers of what shape.
inline std::string unknown_lenses(const Recording& file, int number, const std::string& text) {
    const auto v = numbers(text);
    auto whole = [&](size_t at) { return std::to_string(static_cast<int>(std::min(std::max(v[at], -99999.0), 99999.0))); };
    std::string out = "calibration " + file.camera.substr(0, 24) + " " + file.firmware.substr(0, 12) + " f" + std::to_string(number) + " n" + std::to_string(v.size());
    if (!v.empty()) out += " " + whole(0);
    const size_t last = v.size() == 56 ? 26 : v.size() == 40 ? 18 : 0; // the first lens's width and height
    if (last) out += " " + whole(last - 1) + "x" + whole(last);
    return out;
}
} // namespace detail

// insv_motion.h, included below.
inline const char* compute_attitude(const ReadAt& read, int64_t at, int64_t bytes, bool raw, double accel, double degrees,
                             int64_t first_stamp, double late_ms, double patience_seconds, Recording* file);

// False with a short reason (no file content in it) when this is not a recording the player can stitch.
// with_attitude false leaves the long records unread, for what needs no more than a cover.
inline bool parse(int64_t size, const ReadAt& read, Recording* out, std::string* why, bool with_attitude = true) {
    using detail::value;
    constexpr int64_t kTail = 78; // last record's 6-byte footer, padding, sizes, 32-character magic
    constexpr char kMagic[] = "8db42d694ccc418790edff439fe026bf";
    auto refuse = [&](const char* reason) { *why = reason; return false; };
    uint8_t tail[kTail];
    if (size <= kTail || !read(size - kTail, tail, kTail)) return refuse("no trailer");
    if (std::memcmp(tail + kTail - 32, kMagic, 32) != 0) return refuse("no trailer");
    const int64_t total = value<uint32_t>(tail + 38), start = size - total;
    if (total <= kTail || start < 0) return refuse("trailer size");
    struct Record { int64_t at, bytes; };
    std::map<int, Record> records;
    int64_t end = size - kTail;
    if (tail[1] == 0) {
        // X5, X6: the last record is an index of the others.
        const int64_t length = value<uint32_t>(tail + 2);
        if (length < 10 || length > 10 * 256 || end - length < start) return refuse("record index");
        std::vector<uint8_t> index(static_cast<size_t>(length));
        if (!read(end - length, index.data(), index.size())) return refuse("record index");
        for (int64_t at = 0; at + 10 <= length; at += 10) {
            const int64_t bytes = value<uint32_t>(&index[at + 2]), offset = value<uint32_t>(&index[at + 6]);
            if (bytes && offset + bytes <= total) records[index[at]] = {start + offset, bytes};
        }
    } else {
        // Older cameras: footers chain the records backwards.
        end += 6;
        for (int count = 0; end - 6 > start; ++count) {
            uint8_t footer[6];
            if (count >= 64 || !read(end - 6, footer, 6)) return refuse("record chain");
            const int64_t bytes = value<uint32_t>(footer + 2);
            if (!footer[1] || bytes > end - 6 - start) return refuse("record chain");
            end -= 6 + bytes;
            if (bytes) records[footer[1]] = {end, bytes};
        }
    }
    auto load = [&](int kind, int64_t limit, std::string* to) {
        const auto it = records.find(kind);
        if (it == records.end() || it->second.bytes > limit) return false;
        to->resize(static_cast<size_t>(it->second.bytes));
        return read(it->second.at, to->data(), to->size());
    };
    std::string metadata;
    std::map<int, detail::Field> fields, window;
    if (!load(1, 4 << 20, &metadata) || !detail::fields(metadata, &fields)) return refuse("metadata");
    out->camera = fields[2].bytes.substr(0, 48);
    out->firmware = fields[3].bytes.substr(0, 48);
    int found = 0;
    for (const int number : {111, 54, 5}) if (!found && !fields[number].bytes.empty()) found = number;
    if (!found || !detail::lenses(fields[found].bytes, fields[80].number, out)) {
        *why = detail::unknown_lenses(*out, found, fields[found].bytes);
        return false;
    }
    out->two_tracks = found == 111 || out->frame > out->calibrated;
    out->shown = out->calibrated;
    if (detail::fields(fields[27].bytes, &window) && window.count(3)) {
        // In pixels of the picture read off the sensor, which the calibration may count finer: a ONE X at 100 frames a
        // second takes 1504 of 1520, calibrated as 3040.
        const auto from = static_cast<double>(window[1].number), side = from > 0 ? out->frame * static_cast<double>(window[3].number) / from : 0;
        if (side > out->calibrated / 2 && side <= out->calibrated) out->shown = side;
    }
    if (const auto it = records.find(2); it != records.end()) { out->thumbnail_at = it->second.at; out->thumbnail_bytes = it->second.bytes; }
    // The camera's clock at the first video frame. The exposure record may begin a few frames earlier.
    const auto first_stamp = static_cast<int64_t>(fields[24].number);
    // Attitude: 25-byte head, then 60 bytes a frame. Up to a few hours of it; a damaged one only costs steadying.
    std::string turns;
    uint8_t first[8];
    const auto exposure = records.find(4);
    if (with_attitude && exposure != records.end() && exposure->second.bytes >= 16 && load(10, 64 << 20, &turns) && turns.size() >= 25 + 60 &&
        read(exposure->second.at, first, sizeof(first))) {
        out->first_us = value<int64_t>(first);
        if (first_stamp > out->first_us && first_stamp < out->first_us + 5000000) out->first_us = first_stamp;
        const auto* data = reinterpret_cast<const uint8_t*>(turns.data());
        const size_t count = (turns.size() - 25) / 60;
        out->attitude.reserve(count);
        for (size_t i = 0; i < count; ++i) {
            Attitude entry{value<int64_t>(data + 25 + i * 60), {}};
            double norm = 0;
            for (int j = 0; j < 4; ++j) { entry.q[j] = value<double>(data + 33 + i * 60 + j * 8); norm += entry.q[j] * entry.q[j]; }
            if (!(norm > 0.9 && norm < 1.1) || (i && entry.us <= out->attitude.back().us)) { out->attitude.clear(); break; }
            out->attitude.push_back(entry);
        }
        // It has to cover the start of the film on the same clock.
        if (!out->attitude.empty() && (out->attitude.front().us > out->first_us + 500000 || out->attitude.back().us < out->first_us))
            out->attitude.clear();
        if (!out->attitude.empty()) out->attitude_from = "recorded";
    }
    if (const auto motion = records.find(3); with_attitude && out->attitude.empty() && motion != records.end() && first_stamp > 0) {
        std::map<int, detail::Field> ranges;
        const bool raw = fields[62].number == 1;
        const bool known = detail::fields(fields[65].bytes, &ranges) && ranges.count(1) && ranges.count(2);
        const double late = fields[28].bytes.size() == 8 ? value<double>(reinterpret_cast<const uint8_t*>(fields[28].bytes.data())) : 0;
        // 20 kB a second of film, read once. A link that can play the film needs a second or two for half an hour.
        const char* missing = raw && !known ? "motion range" : compute_attitude(read, motion->second.at, motion->second.bytes, raw,
            static_cast<double>(ranges[1].number), static_cast<double>(ranges[2].number), first_stamp, std::fabs(late) < 100 ? late : 0, 8, out);
        out->attitude_from = missing ? missing : "computed";
    }
    return true;
}
} // namespace quest::insv

#include "insv_motion.h"
