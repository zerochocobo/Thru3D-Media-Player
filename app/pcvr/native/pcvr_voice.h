#pragma once
// The room protocol is 20 ms mono Opus, with mono float PCM at 48 kHz
// on the avatar side. One storage instance owns one encoder or one peer.
#include <audioclient.h>
extern "C" {
#include <libavcodec/avcodec.h>
}

struct PcvrStorage::Voice {
    Apartment apartment;
    ComPtr<IAudioClient> audio;
    ComPtr<IAudioCaptureClient> capture;
    AVCodecContext *codec=nullptr;
    AVFrame *frame=av_frame_alloc();
    AVPacket *packet=av_packet_alloc();
    bool encoding=false;

    ~Voice(){
        if(audio)audio->Stop();
        avcodec_free_context(&codec);
        av_frame_free(&frame);
        av_packet_free(&packet);
    }

    bool init(bool encode) {
        if(codec)return encoding==encode;
        if(!frame||!packet)return false;
        auto type=encode?avcodec_find_encoder_by_name("libopus"):avcodec_find_decoder_by_name("libopus");
        if(!type)return false;
        codec=avcodec_alloc_context3(type);
        if(!codec)return false;
        encoding=encode;
        av_channel_layout_default(&codec->ch_layout,1);
        codec->sample_rate=encode?16000:48000;
        codec->time_base={1,codec->sample_rate};
        if(encode){
            codec->bit_rate=24000;
            codec->sample_fmt=AV_SAMPLE_FMT_S16;
        }else codec->request_sample_fmt=AV_SAMPLE_FMT_FLT;
        if(avcodec_open2(codec,type,nullptr)<0 || (encode && codec->frame_size!=320)){
            avcodec_free_context(&codec);
            return false;
        }
        return true;
    }

    bool open() {
        if(capture)return true;
        if(!apartment.ready() || !init(true))return false;
        ComPtr<IMMDeviceEnumerator> devices;
        ComPtr<IMMDevice> device;
        WAVEFORMATEX format={WAVE_FORMAT_PCM,1,16000,32000,2,16,0};
        return SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&devices))) &&
            SUCCEEDED(devices->GetDefaultAudioEndpoint(eCapture,eCommunications,&device)) &&
            SUCCEEDED(device->Activate(__uuidof(IAudioClient),CLSCTX_INPROC_SERVER,nullptr,reinterpret_cast<void**>(audio.GetAddressOf()))) &&
            SUCCEEDED(audio->Initialize(AUDCLNT_SHAREMODE_SHARED,AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM|AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                                      2000000,0,&format,nullptr)) &&
            SUCCEEDED(audio->GetService(IID_PPV_ARGS(&capture))) && SUCCEEDED(audio->Start());
    }
};

bool PcvrStorage::voice_open() {
    auto state=std::make_shared<Voice>();
    if(!state->open())return false;
    voice=state;
    return true;
}

PackedByteArray PcvrStorage::voice_read() {
    PackedByteArray result;
    if(!voice || !voice->capture)return result;
    for(unsigned count=0;count<16;count++){
        UINT32 n=0;
        if(FAILED(voice->capture->GetNextPacketSize(&n))){voice.reset();result.resize(1);return result;}
        if(!n)break;
        BYTE* input=nullptr;
        DWORD flags=0;
        if(FAILED(voice->capture->GetBuffer(&input,&n,&flags,nullptr,nullptr))){voice.reset();result.resize(1);return result;}
        size_t previous=result.size();
        if(n<=3200 && previous+2*n<=6400 && result.resize(previous+2*n)==OK){
            if((flags&AUDCLNT_BUFFERFLAGS_SILENT)||!input)memset(result.ptrw()+previous,0,2*n);
            else memcpy(result.ptrw()+previous,input,2*n);
        }
        voice->capture->ReleaseBuffer(n);
    }
    return result;
}

PackedByteArray PcvrStorage::voice_opus(PackedByteArray input,bool encode) {
    PackedByteArray output;
    if(encode ? input.size()!=640 : (input.size()<1 || input.size()>1500))return output;
    if(!voice)voice=std::make_shared<Voice>();
    Voice& state=*voice;
    if(!state.init(encode))return output;
    AVFrame* f=state.frame;
    AVPacket* packet=state.packet;
    av_frame_unref(f);
    av_packet_unref(packet);
    if(encode) {
        av_channel_layout_default(&f->ch_layout,1);
        f->nb_samples=320;
        f->sample_rate=16000;
        f->format=AV_SAMPLE_FMT_S16;
        if(av_frame_get_buffer(f,0)<0)return {};
        memcpy(f->data[0],input.ptr(),640);
        if(avcodec_send_frame(state.codec,f)<0 || avcodec_receive_packet(state.codec,packet)<0 ||
           packet->size<=0 || packet->size>1500 || output.resize(packet->size)!=OK)return {};
        memcpy(output.ptrw(),packet->data,packet->size);
    }else{
        if(av_new_packet(packet,int(input.size()))<0)return {};
        memcpy(packet->data,input.ptr(),input.size());
        if(avcodec_send_packet(state.codec,packet)<0 || avcodec_receive_frame(state.codec,f)<0 ||
           f->ch_layout.nb_channels!=1 || f->sample_rate!=48000 || f->nb_samples<1 || f->nb_samples>5760 ||
           output.resize(f->nb_samples*4)!=OK)return {};
        if(f->format==AV_SAMPLE_FMT_FLT || f->format==AV_SAMPLE_FMT_FLTP)memcpy(output.ptrw(),f->data[0],output.size());
        else if(f->format==AV_SAMPLE_FMT_S16 || f->format==AV_SAMPLE_FMT_S16P) {
            auto dst=reinterpret_cast<float*>(output.ptrw());
            auto src=reinterpret_cast<int16_t*>(f->data[0]);
            for(int i=0;i<f->nb_samples;i++)dst[i]=src[i]/32768.f;
        }else return {};
    }
    return output;
}
