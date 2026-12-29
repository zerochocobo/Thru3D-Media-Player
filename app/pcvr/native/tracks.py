"""PC playback only. Stream ids are one-based AVStream indices, zero is off."""


from pathlib import Path
import shutil


def apply(src, patch):
    shutil.copyfile(Path(__file__).with_name("pcvr_bitmap.cpp"), src / "pcvr_bitmap.cpp")
    # The headset's choice among a film's attached pictures, without the reader around it.
    shared = Path(__file__).with_name("embedded_cover_core.h").read_text(encoding="utf-8")
    first, last = shared.index("struct CoverView"), shared.index("// Container headers only")
    (src / "pcvr_cover.h").write_text("#pragma once\n#include <algorithm>\n#include <cctype>\n#include <cstring>\n#include <string>\n"
        "namespace quest::capture {\n" + shared[first:last] + "}\n", encoding="utf-8", newline="\n")
    (src / "pcvr_compose.inc").write_text(COMPOSE, encoding="utf8")
    # Use the very same premultiplied compositor as the player. Only the two
    # POD structs are needed, not mpv's client API or its shared library.
    root = Path(__file__).parent
    api = (root / "quest_subtitle.h").read_text(encoding="utf8")
    structs = api[api.index("typedef struct quest_mpv_pgs_part"):api.index("typedef void (*quest_mpv_pgs_callback")]
    bitmap = (root / "pgs_bitmap.h").read_text(encoding="utf8")
    (src / "pgs_bitmap.h").write_text(bitmap.replace("#include <mpv/quest_subtitle.h>", "#include <stdint.h>\n"+structs),encoding="utf8")
    (src / "pgs_tint.cpp").write_bytes((root / "pgs_tint.cpp").read_bytes())
    patch(src, "video_stream_ffmpeg.h", [
        ("load(Ref<FileAccess> p_file_access);", "load(Ref<FileAccess> p_file_access, int audio);"),
        ("pb->load(fa)", 'pb->load(fa, int(get_meta("pcvr_audio", -1)))'),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        ("::load(Ref<FileAccess> p_file_access) {", "::load(Ref<FileAccess> p_file_access, int audio) {"),
        ("VideoDecoder(p_file_access)", "VideoDecoder(p_file_access, audio)"),
        ("texture = ImageTexture::create_from_image(Image::create(size.x, size.y, false, Image::FORMAT_RGBA8));",
         """texture = ImageTexture::create_from_image(Image::create(size.x, size.y, false, Image::FORMAT_RGBA8));
    texture->set_meta("pcvr_fps", decoder->source_fps());
    texture->set_meta("pcvr_layout", decoder->capture_layout);
    if (!decoder->cover.is_empty()) texture->set_meta("pcvr_cover", decoder->cover);
    texture->set_meta("pcvr_tracks", decoder->tracks);
    texture->set_meta("pcvr_audio", decoder->selected_audio);"""),
        ("if (!just_seeked) playback_position", """decoder->publish_cues(texture);
    decoder->publish_bitmap(texture,playback_position);
    if (!just_seeked) playback_position"""),
    ])
    patch(src, "video_decoder.h", [
        ("#include <thread>", "#include <thread>\n#include <mutex>\n#include <deque>\n#include <string>\n#include <memory>\n#include <map>\n#include \"pgs_bitmap.h\"\n#include \"pcvr_cover.h\""),
        ("VideoDecoder(Ref<FileAccess> p_file);", """VideoDecoder(Ref<FileAccess> p_file, int audio);
    Array tracks;
    String capture_layout;
    PackedByteArray cover; // the picture packed with the film
    double source_fps() const {
        if (!video_stream) return 0;
        AVRational rate = video_stream->avg_frame_rate;
        if (rate.num <= 0 || rate.den <= 0) rate = video_stream->r_frame_rate;
        return rate.num > 0 && rate.den > 0 ? double(rate.num) / rate.den : 0.0;
    }
    int selected_audio = 0;
    Callable choose_sound; // track_choice.gd
    void publish_bitmap(const Ref<ImageTexture>& output,double time);
    void publish_cues(const Ref<ImageTexture> &output);
private:
    struct Cue { int track; int64_t start, end; std::string text; };
    struct Bitmap {
        int id; int64_t begin, end; uint64_t version;
        std::shared_ptr<quest::PgsImage> image;
    };
    std::deque<Bitmap> bitmaps;
    std::map<int,std::shared_ptr<AVCodecContext>> graphics;
    uint64_t bitmap_version=0, published_bitmap=0;
    int last_tint=-1, last_opacity=-1;
    void receive_bitmap(AVPacket* packet);
    std::mutex cue_lock;
    std::deque<Cue> cues;
    bool cues_dirty = false;
    int preferred_audio;
    void receive_cue(AVPacket *packet);"""),
    ])
    patch(src, "video_decoder.cpp", [
        ("VideoDecoder::VideoDecoder(Ref<FileAccess> p_file) {",
         "VideoDecoder::VideoDecoder(Ref<FileAccess> p_file, int audio) : preferred_audio(audio) {"),
        ("if (audio_stream_index >= 0) {", TRACKS),
        ("has_audio = true;", "has_audio = true;\n        selected_audio = audio_stream->index + 1;"),
        ("bool unref_packet = true;", """bool unref_packet = true;
        receive_cue(p_packet);"""),
        ("active_seek_id = id;", """active_seek_id = id;
    {
        std::lock_guard<std::mutex> lock(cue_lock);
        cues.clear(); bitmaps.clear();
        for(auto& entry:graphics) avcodec_flush_buffers(entry.second.get());
        cues_dirty = true;
    }"""),
        ("void VideoDecoder::_decode_next_frame(", CUES + "\nvoid VideoDecoder::_decode_next_frame("),
        ("decoded_audio_frames.push_back(audio_frame);",
         """// Malformed files can interleave unbounded audio before the next video.
            if (decoded_audio_frames.size() < 512) decoded_audio_frames.push_back(audio_frame);"""),
    ])


TRACKS = r"""
    const auto *layout=av_dict_get(format_context->metadata,"thru3d_mode",nullptr,0);
    if (layout && layout->value && strlen(layout->value)<2048) capture_layout=String::utf8(layout->value);
    for (unsigned i = 0; i < format_context->nb_streams; ++i) {
        AVStream *s = format_context->streams[i];
        const auto *params = s->codecpar;
        const bool audio = params->codec_type == AVMEDIA_TYPE_AUDIO;
        if (cover.is_empty() && i == 0) {
            const auto picture = quest::capture::find_embedded_cover(*format_context, 8 * 1024 * 1024);
            if (picture.data) {
                cover.resize(picture.size);
                memcpy(cover.ptrw(), picture.data, picture.size);
            }
        }
        if (audio) {
            if (!avcodec_find_decoder(params->codec_id)) continue;
            if (preferred_audio == int(i + 1)) audio_stream_index = i;
        } else if (params->codec_type != AVMEDIA_TYPE_SUBTITLE ||
                (params->codec_id != AV_CODEC_ID_HDMV_PGS_SUBTITLE &&
                 params->codec_id != AV_CODEC_ID_DVD_SUBTITLE && params->codec_id != AV_CODEC_ID_DVB_SUBTITLE &&
                 params->codec_id != AV_CODEC_ID_SUBRIP && params->codec_id != AV_CODEC_ID_ASS &&
                 params->codec_id != AV_CODEC_ID_WEBVTT && params->codec_id != AV_CODEC_ID_MOV_TEXT)) continue;
        if(params->codec_id==AV_CODEC_ID_HDMV_PGS_SUBTITLE || params->codec_id==AV_CODEC_ID_DVD_SUBTITLE || params->codec_id==AV_CODEC_ID_DVB_SUBTITLE){
            if(!avcodec_find_decoder(params->codec_id))continue;
        }
        Dictionary track;
        track["id"] = int(i + 1);
        track["stream_index"] = int(i);
        track["source_id"] = int(s->id); // its name inside a transport or program stream
        track["type"] = audio ? "audio" : "sub";
        track["codec"] = avcodec_get_name(params->codec_id);
        for (const char *field : {"title", "language"}) {
            auto *entry = av_dict_get(s->metadata, field, nullptr, 0);
            track[field] = entry ? String::utf8(entry->value).left(128) : String();
        }
        track["lang"] = track["language"];
        track["default"] = bool(s->disposition & AV_DISPOSITION_DEFAULT);
        track["forced"] = bool(s->disposition & AV_DISPOSITION_FORCED);
        track["original"] = bool(s->disposition & AV_DISPOSITION_ORIGINAL);
        track["commentary"] = bool(s->disposition & AV_DISPOSITION_COMMENT);
        track["visual_impaired"] = bool(s->disposition & AV_DISPOSITION_VISUAL_IMPAIRED);
        if (audio) track["channels"] = params->ch_layout.nb_channels;
        tracks.push_back(track);
    }
    // Nothing was asked for: the scripts know the sound kept for this film and the languages preferred.
    // Before any is opened, on the worker that read the headers.
    if (preferred_audio == -1 && choose_sound.is_valid() && web_audio.is_empty() && sound_file.is_empty()) {
        const int wanted = int(choose_sound.callv(Array::make(tracks)));
        for (int i = 0; i < tracks.size(); ++i) {
            const Dictionary track = tracks[i];
            if (int(track["id"]) == wanted && String(track["type"]) == "audio") audio_stream_index = wanted - 1;
        }
    }
    if (audio_stream_index >= 0) {"""

# Keep packet bytes on the worker. Only the main thread creates Godot variants.
COMPOSE = r"""
static std::shared_ptr<quest::PgsImage> pcvr_compose(const AVSubtitle& sub,const AVCodecContext* ctx,
        int id,int fallback_w,int fallback_h) {
    std::vector<quest_mpv_pgs_part> parts;
    std::vector<std::vector<uint8_t>> pixels;
    size_t total=0;
    for(unsigned i=0;i<sub.num_rects;i++){
        auto r=sub.rects[i];
        if(!r || r->type!=SUBTITLE_BITMAP || !r->data[0] || !r->data[1] || r->nb_colors<1 ||
           r->nb_colors>256 || r->w<=0 || r->h<=0 || r->w>4096 || r->h>4096 || r->linesize[0]<r->w)return {};
        total+=size_t(r->w)*r->h;
        if(total>4194304)return {};
        pixels.emplace_back(size_t(r->w)*r->h*4);
        auto& bgra=pixels.back();
        for(int y=0;y<r->h;y++)for(int x=0;x<r->w;x++){
            auto v=r->data[0][size_t(y)*r->linesize[0]+x];
            if(v>=r->nb_colors)continue;
            auto c=r->data[1]+4*v;
            auto d=bgra.data()+(y*r->w+x)*4;
            d[3]=c[3];
            for(int j=0;j<3;j++)d[j]=uint8_t((c[j]*c[3]+127)/255);
        }
        parts.push_back({bgra.data(),r->w*4,r->w,r->h,r->x,r->y,r->w,r->h});
    }
    const int w=ctx->width>0?ctx->width:fallback_w;
    const int h=ctx->height>0?ctx->height:fallback_h;
    std::shared_ptr<quest::PgsImage> image;
    if(!parts.empty()){
        try {image=std::make_shared<quest::PgsImage>(quest::compose_pgs({w,h,id,1,int(parts.size()),parts.data()}));}
        catch(const std::exception&){return {};}
    }
    return image;
}
"""

CUES = r"""
#include "pcvr_compose.inc"

void VideoDecoder::receive_bitmap(AVPacket *packet) {
    if(!packet->data || packet->size<=0 || packet->size>8388608)return;
    const int index=packet->stream_index;
    auto s=format_context->streams[index];
    if(!graphics.count(index)){
        if(graphics.size()>=16)return;
        auto codec=avcodec_find_decoder(s->codecpar->codec_id);
        if(!codec)return;
        auto ctx=std::shared_ptr<AVCodecContext>(avcodec_alloc_context3(codec),
                [](AVCodecContext* c){avcodec_free_context(&c);});
        if(!ctx || avcodec_parameters_to_context(ctx.get(),s->codecpar)<0)return;
        ctx->pkt_timebase=s->time_base;
        if(avcodec_open2(ctx.get(),codec,nullptr)<0)return;
        graphics[index]=ctx;
    }
    auto ctx=graphics[index].get();
    struct Subtitle { AVSubtitle sub{}; ~Subtitle(){avsubtitle_free(&sub);} } holder;
    auto& sub=holder.sub;
    int got=0;
    if(avcodec_decode_subtitle2(ctx,&sub,&got,packet)<0 || !got || sub.num_rects>64)return;
    const AVRational ms{1,1000};
    int64_t origin=video_stream->start_time==AV_NOPTS_VALUE?0:av_rescale_q(video_stream->start_time,video_stream->time_base,ms);
    if(sub.pts==AV_NOPTS_VALUE && packet->pts==AV_NOPTS_VALUE)return;
    int64_t begin=(sub.pts==AV_NOPTS_VALUE?av_rescale_q(packet->pts,s->time_base,ms):sub.pts/1000)-origin;
    int64_t span=sub.end_display_time>0 && sub.end_display_time<86400000?sub.end_display_time:
            (packet->duration>0?av_rescale_q(packet->duration,s->time_base,ms):86400000);
    auto image=pcvr_compose(sub,ctx,index+1,video_stream->codecpar->width,video_stream->codecpar->height);
    std::lock_guard<std::mutex> lock(cue_lock);
    for(auto it=bitmaps.rbegin();it!=bitmaps.rend();++it)if(it->id==index+1){
        it->end=std::min(it->end,begin+sub.start_display_time); break;
    }
    if(!image || image->rgba.empty())return;
    size_t bytes=image->rgba.size();
    for(auto& item:bitmaps)bytes+=item.image->rgba.size();
    while(!bitmaps.empty() && (bytes>134217728 || bitmaps.size()>=256)){
        bytes-=bitmaps.front().image->rgba.size();bitmaps.pop_front();
    }
    bitmaps.push_back({index+1,begin+sub.start_display_time,begin+span,++bitmap_version,image});
}

void VideoDecoder::publish_bitmap(const Ref<ImageTexture>& output,double time){
    int id=int(output->get_meta("pcvr_sub",0));
    if(id<=0 && !published_bitmap)return;
    int tint=int(output->get_meta("pcvr_tint",0xffffff));
    int opacity=int(output->get_meta("pcvr_opacity",100));
    time-=double(output->get_meta("pcvr_sub_delay",0.0));
    Bitmap current{};
    {
        std::lock_guard<std::mutex> lock(cue_lock);
        for(auto it=bitmaps.rbegin();it!=bitmaps.rend();++it)if(it->id==id && it->begin<=time && it->end>time){
            current=*it;break;
        }
    }
    if(published_bitmap==current.version && last_tint==tint && last_opacity==opacity)return;
    published_bitmap=current.version;last_tint=tint;last_opacity=opacity;
    Dictionary data;
    if(current.image){
        auto& p=*current.image;
        auto rgba=p.rgba;
        quest::tint_pgs_rgba(rgba,tint);quest::fade_pgs_rgba(rgba,opacity/100.f);
        PackedByteArray pixels;pixels.resize(rgba.size());memcpy(pixels.ptrw(),rgba.data(),rgba.size());
        data["pixels"]=pixels;data["version"]=int64_t(current.version);data["tint"]=tint;data["opacity"]=opacity;data["id"]=id;
        data["x"]=p.x;data["y"]=p.y;data["width"]=p.width;data["height"]=p.height;
        data["canvas_width"]=p.canvas_width;data["canvas_height"]=p.canvas_height;
    }
    output->set_meta("pcvr_bitmap",data);
}

void VideoDecoder::receive_cue(AVPacket *packet) {
    const auto *stream = format_context->streams[packet->stream_index];
    if (stream->codecpar->codec_id==AV_CODEC_ID_HDMV_PGS_SUBTITLE ||
        stream->codecpar->codec_id==AV_CODEC_ID_DVD_SUBTITLE || stream->codecpar->codec_id==AV_CODEC_ID_DVB_SUBTITLE) {
        receive_bitmap(packet);
        return;
    }
    if (stream->codecpar->codec_type != AVMEDIA_TYPE_SUBTITLE || packet->pts == AV_NOPTS_VALUE ||
            packet->size <= 0 || packet->size > 16384 || !packet->data) return;
    std::string text(reinterpret_cast<char *>(packet->data), packet->size);
    switch (stream->codecpar->codec_id) {
        case AV_CODEC_ID_ASS:
            // Matroska stores ReadOrder,Layer,Style,Name,MarginL,R,V,Effect,Text.
            for (int i = 0; i < 8; ++i) {
                size_t comma = text.find(',');
                if (comma == std::string::npos) return;
                text.erase(0, comma + 1);
            }
            break;
        case AV_CODEC_ID_MOV_TEXT: {
            if (packet->size < 2) return;
            unsigned len = packet->data[0] * 256u + packet->data[1];
            if (len == 0 || len > packet->size - 2u) return;
            text = text.substr(2, len);
            break;
        }
        case AV_CODEC_ID_SUBRIP:
        case AV_CODEC_ID_WEBVTT: break;
        default: return;
    }
    const AVRational millis = {1, 1000};
    int64_t origin = video_stream->start_time == AV_NOPTS_VALUE ? 0 :
        av_rescale_q(video_stream->start_time, video_stream->time_base, millis);
    int64_t start = av_rescale_q(packet->pts, stream->time_base, millis) - origin;
    int64_t span = packet->duration > 0 ? av_rescale_q(packet->duration, stream->time_base, millis) : 4000;
    std::lock_guard<std::mutex> lock(cue_lock);
    if (cues.size() >= 256) cues.pop_front();
    cues.push_back({packet->stream_index + 1, start, start + span, std::move(text)});
    cues_dirty = true;
}

void VideoDecoder::publish_cues(const Ref<ImageTexture> &output) {
    std::deque<Cue> snapshot;
    {
        std::lock_guard<std::mutex> lock(cue_lock);
        if (!cues_dirty) return;
        snapshot = cues;
        cues_dirty = false;
    }
    Array list;
    for (const auto &c : snapshot)
        list.push_back(Array::make(c.track, c.start, c.end, String::utf8(c.text.data(), c.text.size())));
    output->set_meta("pcvr_cues", list);
}
"""
