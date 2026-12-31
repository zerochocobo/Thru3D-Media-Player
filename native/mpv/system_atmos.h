#pragma once
#include <sys/system_properties.h>
#include <mpv/client.h>

namespace quest::audio {

// Some headsets decode Dolby Atmos in E-AC-3 themselves and then also give the speakers above the listener. mpv asks
// for that only on a track with the Atmos mark, once the ordinary decoder has found it, and stays with the ordinary
// one unless the headset really does (quest_atmos.h). Films without the mark never get there.
// Not yet heard on a headset: off in Release until it has been. debug.vrpp.audio.atmos says otherwise, 1 or 0.
inline bool system_atmos_allowed() {
    char value[PROP_VALUE_MAX] = {};
    if (__system_property_get("debug.vrpp.audio.atmos", value) > 0) return value[0] == '1';
#ifdef NDEBUG
    return false;
#else
    return true;
#endif
}
// Whether this mpv knows the option. On a track that plays, its sound starts again with the other decoder.
inline bool system_atmos(mpv_handle* core, bool on) {
    return mpv_set_property_string(core, "ad-lavc-atmos-system", on ? "yes" : "no") >= 0;
}
} // namespace quest::audio
