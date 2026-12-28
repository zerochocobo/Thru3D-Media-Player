#pragma once
// Attitude of a recording whose camera left none, from its gyroscope and accelerometer (record 3). The whole
// recording is there, so nothing lags: the gyroscope alone gives the turning, and gravity, averaged over many
// seconds before and after, says which way is up. The rate read while the camera stands still is the gyroscope's
// own error; without taking it off, a ONE RS on a tripod turned 19 degrees in 42 s (0.03 with it).
// Mounting angles were measured by rotating panoramas from each camera.
#include "insv_format.h"
#include <array>

namespace quest::insv {

// Picture axis (x right, y down, z out of the first lens) <- sensor axis 1..3, negative when reversed.
using Mount = std::array<int, 3>;

// Null for a camera nobody has measured: a wrong guess would turn a level film over. The roll of the first lens
// tells one module of a camera from another.
inline const Mount* sensor_mount(const Recording& file) {
    struct Known { const char* camera; int quarter; Mount mount; };
    static const Known known[] = {
        {"Insta360 X6", 1, {3, 1, 2}}, {"Insta360 X5", 1, {3, 1, 2}},
        {"Insta360 OneRS", 2, {-3, -1, 2}}, {"Insta360 One2", 0, {-1, 3, 2}}, // One2: the ONE X
        {"Insta360 ONE X2", 2, {-1, -3, -2}},
        // Two clips on a tripod: the lean agrees with that of the cover the camera made itself.
        {"Insta360 X4 Air", 1, {3, 1, 2}},
        // Not measured here: published measurements of other people's clips.
        {"Insta360 X4", 1, {3, 1, 2}},
    };
    const int quarter = (static_cast<int>(std::nearbyint(file.lens[0].angles[2] / 90)) % 4 + 4) % 4;
    for (const auto& one : known) if (file.camera == one.camera && quarter == one.quarter) return &one.mount;
    return nullptr;
}

// Which way the stick goes, degrees round the seam from the first picture's right by way of its bottom. It leaves the
// camera along the sensor's first axis on every one measured (X6, X5, ONE RS, ONE X). Without a known mounting, as
// the measured cameras with the same turn of the picture have it.
inline double stick_direction(const Recording& file) {
    if (file.lens[0].angular) return 90; // DJI: the picture stands upright on the camera's foot
    if (const Mount* mount = sensor_mount(file)) {
        if (std::abs((*mount)[0]) == 1) return (*mount)[0] > 0 ? 0 : 180;
        if (std::abs((*mount)[1]) == 1) return (*mount)[1] > 0 ? 90 : 270;
    }
    const int quarter = (static_cast<int>(std::nearbyint(file.lens[0].angles[2] / 90)) % 4 + 4) % 4;
    return quarter == 1 ? 90 : quarter == 2 ? 270 : quarter == 3 ? 270 : 180;
}

class Motion {
    static constexpr double kRadian = M_PI / 180;
    static constexpr int64_t kStepUs = 10000, kWindowUs = 500000;
    static constexpr double kGravitySeconds = 15;      // each way
    static constexpr double kStillNoise = 0.35, kStillRate = 1.5; // degrees a second
    struct Step { int64_t us; float turn[3], pull[3], seconds; };
    struct Turn { double x = 0, y = 0, z = 0, w = 1; };
    using V = std::array<double, 3>;

    static Turn times(const Turn& a, const Turn& b) {
        return {a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y, a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w, a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z};
    }
    static Turn unit(Turn a) {
        const double n = 1 / std::sqrt(a.x * a.x + a.y * a.y + a.z * a.z + a.w * a.w);
        return {a.x * n, a.y * n, a.z * n, a.w * n};
    }
    static V apply(const Turn& q, const V& v) {
        const V c{2 * (q.y * v[2] - q.z * v[1]), 2 * (q.z * v[0] - q.x * v[2]), 2 * (q.x * v[1] - q.y * v[0])};
        return {v[0] + q.w * c[0] + q.y * c[2] - q.z * c[1], v[1] + q.w * c[1] + q.z * c[0] - q.x * c[2], v[2] + q.w * c[2] + q.x * c[1] - q.y * c[0]};
    }
    static double size(const V& v) { return std::sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]); }

    const Mount mount;
    const bool raw;                    // 20 bytes: microseconds, six biased 16-bit numbers; else 56: six doubles
    const double accel, rate;          // full scale of the raw numbers, g and radians a second
    int64_t tick = 0, last = 0, begun = 0, window = 0;
    std::vector<Step> steps;
    std::vector<std::array<float, 3>> stills; // the rate in each half second the camera stood still
    double turn[3] = {}, pull[3] = {}, seconds = 0, sum[3] = {}, squares[3] = {};
    int count = 0, windows = 0, inside = 0;

    void close_window(int64_t us) {
        if (inside >= 20) {
            bool still = true;
            std::array<float, 3> mean{};
            double norm = 0;
            for (int i = 0; i < 3; ++i) {
                const double m = sum[i] / inside;
                still = still && squares[i] / inside - m * m < kStillNoise * kRadian * kStillNoise * kRadian;
                norm += m * m; mean[i] = static_cast<float>(m);
            }
            if (still && norm < kStillRate * kRadian * kStillRate * kRadian) stills.push_back(mean);
            ++windows;
        }
        std::fill_n(sum, 3, 0.0); std::fill_n(squares, 3, 0.0); inside = 0; window = us;
    }
public:
    Motion(const Mount& how, bool raw_numbers, double accel_range, double degrees_range)
        : mount(how), raw(raw_numbers), accel(accel_range), rate(degrees_range * kRadian) {}
    size_t sample_bytes() const { return raw ? 20 : 56; }
    int still_percent() const { return windows ? static_cast<int>(stills.size() * 100 / windows) : 0; }
    // The unit of the camera's clock in microseconds, known after the first call of add: some count milliseconds.
    int64_t clock() const { return tick; }

    // Samples in the order of the file. False when they are not what this layout says.
    bool add(const uint8_t* data, size_t samples) {
        using detail::value;
        const size_t bytes = sample_bytes();
        if (!tick) {
            const size_t few = std::min<size_t>(samples, 64);
            if (few < 2) return false;
            const int64_t span = value<int64_t>(data + (few - 1) * bytes) - value<int64_t>(data);
            if (span <= 0) return false;
            tick = span / static_cast<int64_t>(few - 1) > 50 ? 1 : 1000;
        }
        for (size_t n = 0; n < samples; ++n, data += bytes) {
            const int64_t stamp = value<int64_t>(data);
            if (stamp < 0 || stamp > INT64_MAX / 1000) return false;
            const int64_t us = stamp * tick;
            double read[6];
            for (int i = 0; i < 6; ++i) {
                read[i] = raw ? (value<uint16_t>(data + 8 + i * 2) - 32768) / 32768.0 * (i < 3 ? accel : rate) : value<double>(data + 8 + i * 8);
                if (!(std::fabs(read[i]) < 1000)) return false;
            }
            if (!last) { begun = window = us; }
            else if (us <= last) continue;
            const double dt = last ? static_cast<double>(std::min<int64_t>(us - last, 50000)) / 1e6 : 0;
            last = us;
            for (int i = 0; i < 3; ++i) {
                const int from = std::abs(mount[i]) - 1;
                const double sign = mount[i] < 0 ? -1 : 1, w = sign * read[3 + from];
                turn[i] += w * dt; pull[i] += sign * read[from];
                sum[i] += w; squares[i] += w * w;
            }
            seconds += dt; ++count; ++inside;
            if (us - begun >= kStepUs) {
                Step step{us, {}, {}, static_cast<float>(seconds)};
                for (int i = 0; i < 3; ++i) { step.turn[i] = static_cast<float>(turn[i]); step.pull[i] = static_cast<float>(pull[i] / count); turn[i] = pull[i] = 0; }
                steps.push_back(step);
                seconds = 0; count = 0; begun = us;
            }
            if (us - window >= kWindowUs) close_window(us);
        }
        return true;
    }

    // In record 10's own form, from a second before `from_us`. Empty when gravity does not come out as gravity.
    std::vector<Attitude> solve(int64_t from_us, int64_t late_us) {
        if (steps.size() < 10) return {};
        double error[3] = {};
        if (stills.size() >= 2) for (int i = 0; i < 3; ++i) {
            const auto middle = stills.begin() + static_cast<std::ptrdiff_t>(stills.size() / 2);
            std::nth_element(stills.begin(), middle, stills.end(), [i](const auto& a, const auto& b) { return a[i] < b[i]; });
            error[i] = (*middle)[i];
        }
        // Camera -> a frame that only the gyroscope holds, and the pull measured there.
        std::vector<Turn> turns(steps.size());
        std::vector<V> gravity(steps.size());
        Turn now;
        for (size_t n = 0; n < steps.size(); ++n) {
            const auto& step = steps[n];
            double w[3], angle = 0;
            for (int i = 0; i < 3; ++i) { w[i] = step.turn[i] - error[i] * step.seconds; angle += w[i] * w[i]; }
            angle = std::sqrt(angle);
            const double s = angle > 1e-9 ? std::sin(angle / 2) / angle : 0.5;
            now = unit(times(now, {w[0] * s, w[1] * s, w[2] * s, std::cos(angle / 2)}));
            turns[n] = now;
            gravity[n] = apply(now, {step.pull[0], step.pull[1], step.pull[2]});
        }
        // Averaged both ways: what the gyroscope drifts one way before, it drifts the other way after.
        std::vector<V> smooth(steps.size());
        std::vector<double> weight(steps.size());
        for (const bool back : {false, true}) {
            V held{}; double kept = 0;
            for (size_t k = 0; k < steps.size(); ++k) {
                const size_t n = back ? steps.size() - 1 - k : k;
                if (k) {
                    const double fade = std::exp(-static_cast<double>(std::llabs(steps[n].us - steps[back ? n + 1 : n - 1].us)) / 1e6 / kGravitySeconds);
                    for (double& v : held) v *= fade;
                    kept *= fade;
                }
                for (int i = 0; i < 3; ++i) { held[i] += gravity[n][i]; smooth[n][i] += held[i] - (back ? gravity[n][i] : 0); }
                kept += 1; weight[n] += kept - (back ? 1 : 0);
            }
        }
        size_t plausible = 0;
        for (size_t n = 0; n < steps.size(); ++n) { const double g = size(smooth[n]) / weight[n]; plausible += g > 0.7 && g < 1.3; }
        if (plausible * 10 < steps.size() * 9) return {};
        // Turn that frame upright, a little further at each step, so that it never turns about the vertical.
        std::vector<Attitude> out;
        Turn upright;
        for (size_t n = 0; n < steps.size(); ++n) {
            const V up = apply(upright, smooth[n]);
            const double length = size(up), rise = -up[1] / length; // up is -y
            // Half the way from `up` to -y, as a quaternion: cross product and 1 + cosine.
            upright = rise > -0.999999 ? unit(times(unit({up[2] / length, 0, -up[0] / length, 1 + rise}), upright)) : unit(times({1, 0, 0, 0}, upright));
            if (n + 1 < steps.size() && steps[n + 1].us < from_us + late_us - 1000000) continue;
            const Turn q = times(upright, turns[n]); // camera -> world, picture axes
            // World -> camera, in the axes of record 10: x is picture -z, y is picture x, z is picture -y.
            out.push_back({steps[n].us - late_us, {q.z, -q.x, q.y, q.w}});
        }
        return out;
    }
};

// Fills in `file->attitude` from the motion record at `at`. The reason when it stays empty.
inline const char* compute_attitude(const ReadAt& read, int64_t at, int64_t bytes, bool raw, double accel, double degrees,
                                    int64_t first_stamp, double late_ms, double patience_seconds, Recording* file) {
    const Mount* mount = sensor_mount(*file);
    if (!mount) return "unknown mounting";
    Motion motion(*mount, raw, accel, degrees);
    const auto one = static_cast<int64_t>(motion.sample_bytes());
    if (bytes < one * 64 || bytes % one || bytes > (256LL << 20)) return "motion record";
    const auto until = std::chrono::steady_clock::now() + std::chrono::duration<double>(patience_seconds);
    std::vector<uint8_t> block(static_cast<size_t>((1 << 20) / one * one));
    for (int64_t done = 0; done < bytes;) {
        const auto take = std::min<int64_t>(bytes - done, static_cast<int64_t>(block.size()));
        if (std::chrono::steady_clock::now() > until) return "slow source";
        if (!read(at + done, block.data(), static_cast<size_t>(take))) return "motion unread";
        if (!motion.add(block.data(), static_cast<size_t>(take / one))) return "motion samples";
        done += take;
    }
    file->first_us = first_stamp * motion.clock();
    file->attitude = motion.solve(file->first_us, static_cast<int64_t>(late_ms * 1000));
    file->still_percent = motion.still_percent();
    if (!file->attitude.empty() && (file->attitude.front().us > file->first_us + 500000 || file->attitude.back().us < file->first_us)) file->attitude.clear();
    return file->attitude.empty() ? "no gravity" : nullptr;
}
} // namespace quest::insv
