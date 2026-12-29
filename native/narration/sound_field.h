#pragma once
#include <vector>
extern "C" {
#include <libavutil/channel_layout.h>
#include <libavutil/frame.h>
#include <libswresample/swresample.h>
}
namespace quest {
// 360 degree films may hold the sound around the camera (Ambisonics): directions, not speakers, which FFmpeg's
// converter refuses. Speech needs none of them. The first component is everything that was heard, from wherever
// it came; a stereo pair beside the field stays with the head and joins it, for a narrator often speaks there.
// The weight of every channel in one voice. Empty for ordinary speakers.
inline std::vector<double> field_voice(const AVChannelLayout& layout) {
    if((layout.order!=AV_CHANNEL_ORDER_AMBISONIC&&layout.order!=AV_CHANNEL_ORDER_CUSTOM)||!av_channel_layout_check(&layout))return {};
    std::vector<double> weights;bool field=false;
    for(int i=0;i<layout.nb_channels;++i){
        const auto id=av_channel_layout_channel_from_index(&layout,unsigned(i));
        const bool component=id>=AV_CHAN_AMBISONIC_BASE&&id<=AV_CHAN_AMBISONIC_END;
        field|=component;weights.push_back(component?id==AV_CHAN_AMBISONIC_BASE:.5);
    }
    return field?weights:std::vector<double>{};
}
// Ready for swr_init(). AAC has no way to say that its four channels are a field, the MP4 header does: `declared`
// is field_voice() of the track's own layout, taken before anything probes the track and replaces it.
inline bool open_voice_mix(SwrContext** swr,const AVChannelLayout& output,int rate,const AVFrame& frame,
                           const std::vector<double>& declared,bool* field=nullptr) {
    auto weights=field_voice(frame.ch_layout);
    if(weights.empty()&&int(declared.size())==frame.ch_layout.nb_channels)weights=declared;
    if(field)*field=!weights.empty();
    if(swr_alloc_set_opts2(swr,&output,AV_SAMPLE_FMT_FLT,rate,&frame.ch_layout,AVSampleFormat(frame.format),frame.sample_rate,0,nullptr)<0)return false;
    if(weights.empty())return true;
    const auto one=weights;
    for(int ear=1;ear<output.nb_channels;++ear)weights.insert(weights.end(),one.begin(),one.end());
    return swr_set_matrix(*swr,weights.data(),int(one.size()))>=0;
}
}
