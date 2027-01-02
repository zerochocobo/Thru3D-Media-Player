#pragma once

#include <chiaki/orientation.h>
#include "ps5_motion.h"

// The motion sensors inside a gamepad. Which way it lies comes from the core's own filter, and the new
// middle a game asks for is taken as in chiaki-ng: the pull felt right then counts as lying level.
class PadSensors {
    ChiakiOrientationTracker tracker{};
    ChiakiAccelNewZero zero{};
    bool running = false;
    int asked = 0;

public:
    void stop() { running = false; }

    // Turning x y z in rad/s, then pull x y z in g. [us] is the sensor's own clock. [requests] counts how
    // often games have asked for a new middle.
    void put(const float* numbers, uint32_t us, int requests, PadMotion& out) {
        for (int i = 0; i < 6; ++i) if (!std::isfinite(numbers[i])) return;
        const float *turn = numbers, *pull = numbers + 3;
        if (!running) {
            chiaki_orientation_tracker_init(&tracker);
            chiaki_accel_new_zero_set_inactive(&zero, false);
            running = true;
        } else if (requests != asked) {
            chiaki_accel_new_zero_set_active(&zero, pull[0], pull[1], pull[2], false);
            chiaki_orientation_tracker_init(&tracker);
        }
        asked = requests;
        chiaki_orientation_tracker_update(&tracker, turn[0], turn[1], turn[2], pull[0], pull[1], pull[2], &zero, false, us);
        ChiakiControllerState pad{};
        chiaki_orientation_tracker_apply_to_controller_state(&tracker, &pad);
        const float all[] = {pad.gyro_x, pad.gyro_y, pad.gyro_z, pad.accel_x, pad.accel_y, pad.accel_z,
                             pad.orient_x, pad.orient_y, pad.orient_z, pad.orient_w};
        out.set(all, 10);
    }
};
