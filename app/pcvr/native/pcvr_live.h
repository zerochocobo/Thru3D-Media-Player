#pragma once
#include <godot_cpp/classes/video_stream.hpp>
#include <godot_cpp/classes/video_stream_playback.hpp>
#include <godot_cpp/classes/image_texture.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <memory>
#include <cstring>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libswscale/swscale.h>
#include <libswresample/swresample.h>
}

using namespace godot;

// Shared by PiP and the full player. Only the main thread touches presentation.
struct PcvrPresented {
    Ref<ImageTexture> texture;
    PackedFloat32Array audio;
    int offset = 0;
    int rate = 44100;
    int64_t ms = 0;
};

class PcvrLivePlayback : public VideoStreamPlayback {
    GDCLASS(PcvrLivePlayback,VideoStreamPlayback);
    bool paused = false, playing = false;
protected:
    static void _bind_methods() {}
public:
    std::shared_ptr<PcvrPresented> image;
    bool _is_paused() const override { return paused; }
    bool _is_playing() const override { return playing; }
    void _set_paused(bool state) override { paused = state; }
    void _play() override { playing = true; }
    void _stop() override { playing = false; }
    void _seek(double) override {}
    double _get_length() const override { return 0; }
    Ref<Texture2D> _get_texture() const override { return image->texture; }
    double _get_playback_position() const override { return double(image->ms)/1000.0; }
    int _get_mix_rate() const override { return image->rate; }
    int _get_channels() const override { return 2; }
    void _update(double) override {
        if (!playing || paused) return;
        int count = int(image->audio.size()/2) - image->offset;
        if (count<=0) return;
        int used = mix_audio(count,image->audio,image->offset*2);
        if (used>0) image->offset += used;
    }
};

class PcvrLiveStream : public VideoStream {
    GDCLASS(PcvrLiveStream,VideoStream);
    std::shared_ptr<PcvrPresented> display = std::make_shared<PcvrPresented>();
    AVCodecContext *video = nullptr, *audio = nullptr;
    AVFrame *frame = av_frame_alloc();
    SwsContext *scale = nullptr;
    SwrContext *resample = nullptr;
    PackedByteArray audio_config;
    int format = -1;

    bool remote = false;
    bool dimensions(int w,int h) const {
        return w>=16 && h>=16 && w<=(remote?4096:1920) && h<=(remote?2160:1920);
    }
    AVCodecContext *create(AVCodecID id, const PackedByteArray &config) {
        const AVCodec *codec = avcodec_find_decoder(id);
        if (!codec) return nullptr;
        auto ctx = avcodec_alloc_context3(codec);
        if (!ctx) return nullptr;
        ctx->thread_count = remote?4:1;
        ctx->thread_type = FF_THREAD_SLICE;
        ctx->max_pixels = remote?4096*2176:1920*1920;
        if (config.size()) {
            ctx->extradata = (uint8_t*)av_mallocz(config.size()+AV_INPUT_BUFFER_PADDING_SIZE);
            if (!ctx->extradata) { avcodec_free_context(&ctx); return nullptr; }
            ctx->extradata_size = int(config.size());
            memcpy(ctx->extradata,config.ptr(),config.size());
        }
        if (avcodec_open2(ctx,codec,nullptr)<0) avcodec_free_context(&ctx);
        return ctx;
    }
    bool picture(Dictionary &out) {
        int w=frame->width, h=frame->height;
        if (!dimensions(w,h)) return false;
        scale = sws_getCachedContext(scale,w,h,(AVPixelFormat)frame->format,w,h,AV_PIX_FMT_RGBA,
                                     SWS_BILINEAR,nullptr,nullptr,nullptr);
        if (!scale) return false;
        int space = frame->colorspace==AVCOL_SPC_BT709 ? SWS_CS_ITU709 : SWS_CS_DEFAULT;
        const int *matrix = sws_getCoefficients(space);
        sws_setColorspaceDetails(scale,matrix,frame->color_range==AVCOL_RANGE_JPEG,matrix,1,0,65536,65536);
        PackedByteArray data;
        data.resize(w*h*4+64);
        uint8_t *dst[] = {data.ptrw(),nullptr,nullptr,nullptr};
        int stride[] = {w*4,0,0,0};
        if (sws_scale(scale,frame->data,frame->linesize,0,h,dst,stride)!=h) return false;
        data.resize(w*h*4);
        out["width"]=w; out["height"]=h; out["rgba"]=data;
        out["ms"]=frame->pts;
        return true;
    }
    bool sound(Dictionary &out) {
        if (frame->sample_rate!=44100 || frame->ch_layout.nb_channels!=2 ||
            frame->nb_samples<=0 || frame->nb_samples>4096) return false;
        if (format!=frame->format || !resample) {
            swr_free(&resample);
            AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO;
            if (swr_alloc_set_opts2(&resample,&stereo,AV_SAMPLE_FMT_FLT,44100,&frame->ch_layout,
                    (AVSampleFormat)frame->format,44100,0,nullptr)<0 || swr_init(resample)<0) {
                swr_free(&resample);
                return false;
            }
            format=frame->format;
        }
        PackedFloat32Array pcm;
        pcm.resize(frame->nb_samples*2);
        uint8_t *dst = (uint8_t*)pcm.ptrw();
        int n = swr_convert(resample,&dst,frame->nb_samples,(const uint8_t**)frame->extended_data,frame->nb_samples);
        if (n<=0) return false;
        pcm.resize(n*2);
        out["pcm"] = pcm;
        return true;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("decode_unit","codec","ms","config","bytes"),&PcvrLiveStream::decode_unit);
        ClassDB::bind_method(D_METHOD("present","result","pcm"),&PcvrLiveStream::present);
        ClassDB::bind_method(D_METHOD("use_desktop"),&PcvrLiveStream::use_desktop);
        ClassDB::bind_method(D_METHOD("silence"),&PcvrLiveStream::silence);
    }
public:
    void use_desktop() {
        if (!video && !audio && display.use_count()==1) { remote=true; display->rate=48000; }
    }
    ~PcvrLiveStream() {
        avcodec_free_context(&video); avcodec_free_context(&audio);
        av_frame_free(&frame);
        swr_free(&resample); sws_freeContext(scale);
    }

    // Owned by a single decoder worker. Never touch scene objects or a texture here.
    Dictionary decode_unit(int codec,int64_t ms,PackedByteArray config,PackedByteArray bytes) {
        Dictionary out;
        if (!frame || bytes.is_empty() || bytes.size()>(remote?4194304:2097152) || config.size()>131080) return out;
        if (codec==0) {
            if (bytes.size()>65536 || bytes.size()%4) return out;
            PackedFloat32Array pcm;
            pcm.resize(bytes.size()/2);
            auto dst=pcm.ptrw();
            for (int i=0;i<pcm.size();++i) dst[i]=int16_t(bytes.decode_u16(i*2))/32768.f;
            out["pcm"]=pcm;
            return out;
        }
        const bool is_video = codec==264 || (remote && codec==265);
        if (is_video) {
            const auto id=codec==265 ? AV_CODEC_ID_HEVC:AV_CODEC_ID_H264;
            if (video && video->codec_id!=id) avcodec_free_context(&video);
            if (!video) video=create(id,PackedByteArray());
            if (config.size()) { config.append_array(bytes); bytes=config; }
        } else if (!remote && (codec==4 || codec==8) && (config.size()==2 || config.size()==4)) {
            if (!audio || audio_config!=config) {
                avcodec_free_context(&audio);
                swr_free(&resample);
                audio_config=config;
                audio=create(AV_CODEC_ID_AAC,config);
            }
        } else return out;
        auto ctx=is_video ? video : audio;
        if (!ctx) return out;
        AVPacket *pkt=av_packet_alloc();
        if (!pkt) return out;
        if (av_new_packet(pkt,int(bytes.size()))<0) { av_packet_free(&pkt); return out; }
        memcpy(pkt->data,bytes.ptr(),bytes.size());
        pkt->pts=ms;
        int result=avcodec_send_packet(ctx,pkt);
        av_packet_free(&pkt);
        if (result<0) return out;
        out["accepted"]=true;
        while (avcodec_receive_frame(ctx,frame)==0) {
            if (is_video) picture(out); else sound(out);
            av_frame_unref(frame);
        }
        return out;
    }
    void silence() { display->audio.clear(); display->offset=0; }
    Ref<ImageTexture> present(Dictionary result,PackedFloat32Array pcm) {
        if (result.has("rgba")) {
            int w=result["width"], h=result["height"];
            PackedByteArray data=result["rgba"];
            if (!dimensions(w,h) || data.size()!=w*h*4) return {};
            auto image=Image::create_from_data(w,h,false,Image::FORMAT_RGBA8,data);
            if (display->texture.is_null()) display->texture=ImageTexture::create_from_image(image);
            else if (w!=display->texture->get_width() || h!=display->texture->get_height()) {
                display->texture->set_image(image);
                display->texture->remove_meta("pcvr_gl");
            } else display->texture->update(image);
            display->ms=result["ms"];
            display->texture->set_meta("pcvr_pts_ms",display->ms);
            display->texture->set_meta("pcvr_seek_id",0);
            display->texture->set_meta("pcvr_audio",1);
        }
        if (pcm.size() && !(pcm.size()%2)) {
            if (display->offset) display->audio=display->audio.slice(display->offset*2);
            display->offset=0;
            display->audio.append_array(pcm);
            const int limit=display->rate*2/5;
            if (display->audio.size()>limit) display->audio=display->audio.slice(display->audio.size()-limit);
        }
        return display->texture;
    }
    Ref<VideoStreamPlayback> _instantiate_playback() override {
        Ref<PcvrLivePlayback> player;
        player.instantiate();
        player->image=display;
        return player;
    }
};
