#pragma once
#include <cmath>
#include <sys/system_properties.h>

namespace quest::audio {
// The peak guard activates only inside an actual multichannel -> stereo
// conversion. Ordinary mono/stereo and a diagnostic system mix stay unchanged.
template<class SetOption>
inline void stereo_output(SetOption option) { // Once the player has a room (room_output.h), "auto" replaces the first line.
    option("audio-channels", "stereo");
    char value[PROP_VALUE_MAX]{};
    if (__system_property_get("debug.vrpp.audio.stereo_peak", value) <= 0 || value[0] != '0')
        option("thru-stereo-peak", "yes");
}

// mpv player/audio.c audio_get_gain cubes the volume slider. A temporary
// linear amplitude multiplier should be applied once, keeping that slider.
inline double ducked_volume(double base, double multiplier) {
    return multiplier == 1.0 ? base : base * std::cbrt(multiplier);
}
} // namespace quest::audio
