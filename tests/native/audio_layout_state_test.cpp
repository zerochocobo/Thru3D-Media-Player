#include "../../native/mpv/audio_layout_state.h"
#include <cassert>
#include <iostream>

int main() {
    using namespace quest::audio;
    constexpr auto bad = "THRU3D_AUDIO_LAYOUT track=5 status=rejected order=ambisonic roles=NONE "
                         "channels=4 rate=48000 format=fltp reason=ambisonic\n";
    constexpr auto reordered = "THRU3D_AUDIO_LAYOUT track=2 status=reordered order=custom "
                               "roles=FL+FR+FC+LFE+SL+SR+BL+BR channels=8 rate=48000 format=s32 reason=none\r\n";
    constexpr auto fixed = "THRU3D_AUDIO_LAYOUT track=5 status=native order=native roles=FL+FR+BL+BR "
                           "channels=4 rate=48000 format=fltp reason=none\n";
    LayoutState state;
    assert(!state.observe("ffmpeg", bad));
    assert(!state.observe("ad", "Converting libavcodec frame to mpv frame failed.\n"));
    assert(!state.observe("ad", std::string(bad) + "another field"));
    assert(!state.observe("ad", "THRU3D_AUDIO_LAYOUT track=1 status=rejected order=native roles=FL+FR "
                          "channels=2 rate=48000 format=flt reason=ambisonic"));
    assert(!state.observe("ad", "THRU3D_AUDIO_LAYOUT track=1 status=rejected order=custom roles=NONE "
                          "channels=2 rate=48000 format=flt reason=network"));
    assert(!state.observe("ad", "THRU3D_AUDIO_LAYOUT track=1 status=rejected order=custom roles=user/path "
                          "channels=2 rate=48000 format=flt reason=unknown"));
    assert(Layout::number("auto") == 0 && Layout::number("4x") == 0);
    assert(Layout::number("-1") == 0 && Layout::number("99999999999") == 0);
    assert(state.failure(0) == nullptr);
    assert(state.observe("ad", bad));
    assert(state.failure_json(0) == R"({"track_id":5,"serial":1,"reason":"ambisonic"})");
    assert(state.failure(5) && state.failure(5)->rejected());
    assert(input_layout(state.track(5), "quad", "native", "quad").empty());
    {
        LayoutState tall; // Twelve speakers, four of them above.
        assert(tall.observe("ad", "THRU3D_AUDIO_LAYOUT track=3 status=native order=native roles=FL+FR+FC+LFE+BL+BR+SL+SR+TFL+TFR+TBL+TBR "
                            "channels=12 rate=48000 format=s16 reason=none\n"));
        assert(tall.track(3) && !tall.track(3)->rejected() && input_layout(tall.track(3), "fl-fr-fc-lfe-bl-br-sl-sr-tfl-tfr-tbl-tbr", "", "5.1(side)") == "fl-fr-fc-lfe-bl-br-sl-sr-tfl-tfr-tbl-tbr");
    }
    state.select(2);
    assert(state.failure(0) == nullptr);
    assert(state.observe("ad", bad)); // late event from the previous selection
    assert(!state.failure(2) && !state.failure(0));
    assert(state.observe("ad", reordered));
    const auto* music = state.track(2);
    assert(music && music->channels == 8 && music->format == "s32" && music->rate == 48000);
    assert(music->roles == "FL+FR+FC+LFE+SL+SR+BL+BR");
    assert(input_layout(music, "7.1", "unspec", "") == "7.1");
    assert(input_layout(nullptr, "", "unspec", "7.1").empty());
    assert(input_layout(nullptr, "", "native", "6.0") == "6.0");
    state.select(0);
    assert(state.observe("ad", bad) && !state.failure(0));
    state.select(-1);
    assert(state.observe("ad", bad) && !state.failure(2) && !state.failure(0));
    state.select(5);
    assert(state.observe("ad", bad));
    assert(state.failure_json(5) == R"({"track_id":5,"serial":3,"reason":"ambisonic"})");
    assert(state.observe("ad", fixed));
    assert(!state.failure(5) && !state.track(5)->rejected());
    assert(state.observe("ad", "THRU3D_AUDIO_LAYOUT track=5 status=unspecified order=unspec roles=NONE "
                         "channels=4 rate=44100 format=fltp reason=none"));
    assert(input_layout(state.track(5), "quad", "unspec", "").empty());
    assert(state.observe("ad", "THRU3D_AUDIO_LAYOUT track=5 status=rejected order=unspec roles=NONE "
                         "channels=99 rate=44100 format=fltp reason=too_many"));
    assert(state.failure(5));
    // A sound field that plays: no failure, and the ring it was mixed to is not the track's own layout.
    constexpr auto field = "THRU3D_AUDIO_LAYOUT track=5 status=field order=ambisonic roles=NONE "
                           "channels=4 rate=48000 format=fltp reason=none\n";
    assert(state.observe("ad", field) && !state.failure(5));
    const auto* around = state.track(5);
    assert(around->field() && !around->rejected() && !around->speakers() && around->channels == 4);
    assert(input_layout(around, "7.1", "ambisonic", "").empty());
    // MP4 declares the field, its AAC decoder still names four speakers.
    assert(state.observe("ad", "THRU3D_AUDIO_LAYOUT track=5 status=field order=ambisonic roles=FL+FR+FC+BC "
                         "channels=4 rate=48000 format=fltp reason=none"));
    assert(!state.observe("ad", "THRU3D_AUDIO_LAYOUT track=5 status=field order=native roles=FL+FR+FC+BC "
                          "channels=4 rate=48000 format=fltp reason=none"));
    assert(!state.observe("ad", "THRU3D_AUDIO_LAYOUT track=5 status=field order=ambisonic roles=NONE "
                          "channels=4 rate=48000 format=fltp reason=ambisonic"));
    assert(!state.observe("ad", "THRU3D_AUDIO_LAYOUT track=5 status=native order=ambisonic roles=NONE "
                          "channels=4 rate=48000 format=fltp reason=none"));
    std::cout << "Audio layout events passed\n";
}
