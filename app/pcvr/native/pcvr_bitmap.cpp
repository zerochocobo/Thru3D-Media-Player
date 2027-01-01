// Demux an explicitly selected local PGS or VobSub file on the caption worker.
// Restrict FFmpeg to the selected demuxer and local file protocol. The optional
// companion is always the .sub next to the .idx, never a URL from its contents.
#include "pcvr_io.h"
#include "pgs_bitmap.h"
#include <algorithm>
#include <vector>
#include <memory>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
}
using namespace godot;
namespace {
struct Input {
    AVFormatContext *format=nullptr;
    AVCodecContext *codec=nullptr;
    AVPacket *packet=av_packet_alloc();
    AVDictionary *options=nullptr;
    ~Input() {
        av_packet_free(&packet);
        avcodec_free_context(&codec);
        avformat_close_input(&format);
        av_dict_free(&options);
    }
};
#include "pcvr_compose.inc"
}

// An IDX can hold several languages. [number] is the one to read, as the file counts them; -1 is the first.
Array PcvrStorage::bitmap_file(String path,int number) {
    String ext=path.get_extension().to_lower();
    if((ext!="sup" && ext!="idx") || path.length()<7 || path.length()>4096 ||
       path.substr(1,2)!=":/" || path.substr(2).contains(":") || path.contains("\\") ||
       path.contains("/../") || path.contains("/./") || path.contains("\n"))return {};
    auto type=av_find_input_format(ext=="idx"?"vobsub":"sup");
    if(!type)return {};
    Input in;
    av_dict_set(&in.options,"protocol_whitelist","file",0);
    if(ext=="idx")av_dict_set(&in.options,"sub_name",(path.get_basename()+".sub").utf8().get_data(),0);
    if(!in.packet || avformat_open_input(&in.format,path.utf8().get_data(),type,&in.options)<0)return {};
    AVStream *stream=nullptr;
    for(unsigned i=0;i<in.format->nb_streams;++i){
        auto s=in.format->streams[i];
        if(s->codecpar->codec_id==(ext=="idx"?AV_CODEC_ID_DVD_SUBTITLE:AV_CODEC_ID_HDMV_PGS_SUBTITLE) && (number<0 || ext=="sup" || s->id==number)){
            stream=s;break;
        }
    }
    if(!stream)return {};
    auto codec=avcodec_find_decoder(stream->codecpar->codec_id);
    if(!codec || !(in.codec=avcodec_alloc_context3(codec)) ||
        avcodec_parameters_to_context(in.codec,stream->codecpar)<0)return {};
    in.codec->pkt_timebase=stream->time_base;
    if(avcodec_open2(in.codec,codec,nullptr)<0)return {};
    Array cues;
    int64_t budget=96*1024*1024;
    int packets=0;
    for(;;) {
        av_packet_unref(in.packet);
        int status=av_read_frame(in.format,in.packet);
        if(status==AVERROR_EOF)break;
        if(status<0 || ++packets>400000 || in.packet->size>32*1024*1024)return {};
        if(in.packet->stream_index!=stream->index)continue;
        struct Holder { AVSubtitle sub{}; ~Holder(){avsubtitle_free(&sub);} } holder;
        auto& sub=holder.sub;
        int got=0;
        if(avcodec_decode_subtitle2(in.codec,&sub,&got,in.packet)<0 || !got || sub.num_rects>64)continue;
        if(sub.pts==AV_NOPTS_VALUE && in.packet->pts==AV_NOPTS_VALUE)continue;
        int64_t begin=sub.pts==AV_NOPTS_VALUE ? av_rescale_q(in.packet->pts,stream->time_base,AVRational{1,1000}) : sub.pts/1000;
        if(begin<0 || begin>86400000)continue;
        int64_t start=begin+sub.start_display_time;
        if(!cues.is_empty()){
            Dictionary prev=cues[cues.size()-1];
            if(start<int64_t(prev["start"]))return {};
            prev["end"]=std::min(start,int64_t(prev["end"]));
        }
        if(!sub.num_rects)continue;
        auto p=pcvr_compose(sub,in.codec,1,1920,1080);
        if(!p || p->rgba.empty())continue;
        PackedByteArray bytes;
        if(bytes.resize(p->rgba.size())!=OK)return {};
        memcpy(bytes.ptrw(),p->rgba.data(),p->rgba.size());
        PackedByteArray packed=bytes.compress(0);
        budget-=packed.size();
        if(packed.is_empty() || budget<0 || cues.size()>=40000)return {};
        Dictionary cue;
        cue["start"]=start;
        cue["end"]=begin+((sub.end_display_time>0 && sub.end_display_time<86400000)?sub.end_display_time:86400000);
        cue["packed"]=packed;
        cue["x"]=p->x;cue["y"]=p->y;cue["width"]=p->width;cue["height"]=p->height;
        cue["canvas_width"]=p->canvas_width;cue["canvas_height"]=p->canvas_height;
        cues.push_back(cue);
    }
    return cues;
}

PackedByteArray PcvrStorage::style_bitmap(PackedByteArray packed,int bytes,int color,int opacity){
    if(bytes<4 || bytes%4 || bytes>16777216 || packed.is_empty())return {};
    auto decoded=packed.decompress(bytes,0);
    if(decoded.size()!=bytes)return {};
    std::vector<uint8_t> rgba(decoded.ptr(),decoded.ptr()+bytes);
    quest::tint_pgs_rgba(rgba,color);
    quest::fade_pgs_rgba(rgba,std::clamp(opacity,0,100)/100.f);
    memcpy(decoded.ptrw(),rgba.data(),bytes);
    return decoded;
}
