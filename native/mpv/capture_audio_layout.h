#pragma once
#include <cstdint>
#include <cstdlib>
#include <sstream>
#include <string>
#include <string_view>
extern "C" {
#include <libavutil/channel_layout.h>
}

namespace quest::capture {
// The tag belongs to the first embedded PCM track muxed by live_capture_core
// (also copied by pip_clip_core). It is not an instruction for external dubs.
inline bool recorded_audio_track(bool external, int64_t index, std::string_view name,
                                 std::string_view codec, std::string_view order) {
    return !external && index == 1 && name == "Live audio" && codec.substr(0, 4) == "pcm_" &&
           // mpv's Matroska reader has no lav_codecpar and supplies no order.
           (order.empty() || order == "native" || order == "unspec");
}
// Native PCM in Matroska has a channel count but no standard speaker mask.
// Our own recording tag restores speaker roles without mixing/reordering samples.
inline std::string audio_layout_filter(const std::string& text,int channels) {
    if(text.empty()||text.size()>10||channels<3||channels>8)return {};
    uint64_t mask=0;
    for(char c:text){if(c<'0'||c>'9')return {};mask=mask*10+unsigned(c-'0');}
    if(!mask||mask>0x3ffff)return {};
    int count=0;for(auto value=mask;value;value>>=1)count+=int(value&1);
    if(count!=channels)return {};
    std::ostringstream graph;
    graph<<"@thru_capture_layout:lavfi=[channelmap=map=";
    for(int i=0;i<channels;++i){if(i)graph<<'|';graph<<i;}
    graph<<":channel_layout=0x"<<std::hex<<mask<<']';
    return graph.str();
}
// Only called with a mask already accepted by audio_layout_filter.
inline std::string recorded_layout_name(const std::string& text) {
    AVChannelLayout layout{};
    char description[64]{};
    if (av_channel_layout_from_mask(&layout, std::strtoull(text.c_str(), nullptr, 10)) < 0)
        return {};
    const int length = av_channel_layout_describe(&layout, description, sizeof(description));
    av_channel_layout_uninit(&layout);
    return length > 0 && length < int(sizeof(description)) ? description : "";
}
}
