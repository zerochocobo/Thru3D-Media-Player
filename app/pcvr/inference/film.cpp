// Offline transcriber and single-frame thumbnail helper. The main inference process never handles movie
// paths. One verified disk handle, or one address the player found, and one selected stream per job. No AVFormat URLs,
// secondary opens, playlists, temporary PCM or progress logs.
#define PCVR_FILM
#include "../pdf/source.h" // before the names the worker shares with Windows headers
#include "worker.cpp"
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>
}
#include "insv/insv_format.h"
#include "sound_field.h"
#include "../native/pcvr_identity.h"

static void put(Bytes& out,uint32_t data) {
    for (unsigned i=0;i<4;i++) out.push_back(uint8_t(data>>(8*i)));
}

class Movie {
    HANDLE file = INVALID_HANDLE_VALUE;
    std::unique_ptr<Web> web; // a drive or a media server
    int64_t place = 0;
    AVIOContext *io = nullptr;
    AVFormatContext *fmt = nullptr;
    AVCodecContext *codec = nullptr;
    SwrContext *resample = nullptr;
    AVPacket *packet = nullptr;
    AVFrame *frame = nullptr;
    int stream = -1;
    bool finished = false;
    bool flush = false;
    double duration = 0, offset = 0, origin = 0, decoded = 0;
    AVChannelLayout layout{};
    std::vector<double> declared; // what the file says of a sound field, see field_voice()
    int rate = 0, format = -1;
    uint64_t samples = 0;
    bool first = true;

    int previewBytes = -1;
    const Bytes *music = nullptr;
    ULONGLONG deadline = 0;
    size_t cursor = 0;

    static int read(void *opaque,uint8_t *dst,int size) {
        DWORD n = 0;
        auto owner = static_cast<Movie*>(opaque);
        if (owner->music) {
            if (size<=0 || owner->cursor>=owner->music->size()) return AVERROR_EOF;
            size_t count=std::min(size_t(size),owner->music->size()-owner->cursor);
            memcpy(dst,owner->music->data()+owner->cursor,count);
            owner->cursor+=count;
            return int(count);
        }
        if (owner->web) {
            auto &from=*owner->web;
            const int64_t left=from.size-owner->place;
            if (left<=0) return AVERROR_EOF;
            const auto count=uint32_t(std::min<int64_t>(size,left));
            // The reader gives up after three quick tries. A film takes long enough for a server to come back.
            for (DWORD pause=1000;!from.read(owner->place,dst,count);pause*=2) {
                if (pause>8000) return AVERROR(EIO);
                Sleep(pause);
                from.failed=false;
            }
            owner->place+=count;
            return int(count);
        }
        if (owner->previewBytes==0) return AVERROR_EOF;
        if (owner->previewBytes>0) size=std::min(size,owner->previewBytes);
        if (!ReadFile(owner->file,dst,DWORD(size),&n,nullptr)) return AVERROR(EIO);
        if (owner->previewBytes>0) owner->previewBytes-=int(n);
        return n ? int(n) : AVERROR_EOF;
    }
    static int64_t seek(void *opaque,int64_t delta,int origin) {
        auto owner=static_cast<Movie*>(opaque);
        if (owner->music) {
            int64_t length=int64_t(owner->music->size());
            if (origin & AVSEEK_SIZE) return length;
            origin &= ~AVSEEK_FORCE;
            if (origin<0 || origin>2) return -1;
            int64_t base=origin==SEEK_SET?0:(origin==SEEK_CUR?int64_t(owner->cursor):length);
            if (delta < -base || delta > length-base) return -1;
            owner->cursor=size_t(base+delta);
            return int64_t(owner->cursor);
        }
        if (owner->web) {
            const int64_t length=owner->web->size;
            if (origin & AVSEEK_SIZE) return length;
            origin &= ~AVSEEK_FORCE;
            const int64_t base=origin==SEEK_SET?0:origin==SEEK_CUR?owner->place:origin==SEEK_END?length:-1;
            if (base<0 || delta < -base || delta > length-base) return -1;
            return owner->place=base+delta;
        }
        HANDLE input=owner->file;
        LARGE_INTEGER pos{},result{};
        pos.QuadPart=delta;
        if (origin & AVSEEK_SIZE) return GetFileSizeEx(input,&result) ? result.QuadPart : -1;
        origin &= ~AVSEEK_FORCE;
        if (origin < 0 || origin > 2 || !SetFilePointerEx(input,pos,&result,origin)) return -1;
        return result.QuadPart;
    }
    static int refuse(AVFormatContext*,AVIOContext**,const char*,int,AVDictionary**) {
        return AVERROR(EACCES);
    }
    bool get_frame() {
        for (;;) {
            if (music) require(GetTickCount64()<=deadline);
            int rc = avcodec_receive_frame(codec,frame);
            if (rc==0) return true;
            if (rc==AVERROR_EOF) return false;
            require(rc==AVERROR(EAGAIN) && !flush);
            do {
                av_packet_unref(packet);
                rc=av_read_frame(fmt,packet);
            } while (rc>=0 && packet->stream_index!=stream);
            if (rc<0) {
                require(rc==AVERROR_EOF);
                flush=true;
            }
            rc=avcodec_send_packet(codec,flush?nullptr:packet);
            require(rc>=0 || rc==AVERROR_EOF);
        }
    }
public:
    // "address\0headers\0proxy", as the player would open it.
    void open_web(const Bytes& data, int track) {
        std::wstring part[3];
        const char *at=reinterpret_cast<const char*>(data.data()), *end=at+data.size();
        for (auto &text:part) {
            const char *stop=std::find(at,end,'\0');
            const int length=int(stop-at), wide=length?MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,at,length,nullptr,0):0;
            require(!length || wide>0);
            text.resize(size_t(wide));
            if (wide) MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,at,length,text.data(),wide);
            at=stop==end?end:stop+1;
        }
        require(!part[0].empty() && at==end);
        try { web=std::make_unique<Web>(part[0],part[1],part[2]); }
        catch (const Failure&) { require(false); }
        decode_open(track,false,false);
        // An indexed file is then read where its sound is, and nowhere else.
        for (unsigned i=0;i<fmt->nb_streams;++i) if (int(i)!=stream) fmt->streams[i]->discard=AVDISCARD_ALL;
    }

    void open(const Bytes& data, int track, bool preview=false, bool remux=false, bool share=false) {
        if (preview) previewBytes=8*1024*1024;
        require(data.size()>56 && data.size()<=32768);
        std::string expected(data.begin(),data.begin()+56);
        std::string raw(data.begin()+56,data.end());
        require(raw.find('\0')==std::string::npos);
        auto path=fs::u8path(raw);
        auto s=path.native();
        if (share) {
            // Only a thumbnail or a subtitle job for a file of a listed share may
            // read a UNC path. Clips and pictures are taken from this PC's files.
            require(!remux && s.rfind(L"//",0)==0 && s.find_first_of(L"\\:*?\"<>|")==std::wstring::npos);
            size_t start=2, parts=0;
            while (start<s.size()) {
                size_t end=s.find(L'/',start);
                auto part=s.substr(start,end-start);
                require(!part.empty() && part.size()<=255 && part.back()!=L'.' && part.back()!=L' ');
                if (!parts++) require(part.find_first_of(L"@%# ")==std::wstring::npos);
                if (end==std::wstring::npos) break;
                start=end+1;
            }
            require(parts>=3 && s.back()!=L'/');
            std::replace(s.begin(),s.end(),L'/',L'\\');
        } else {
            require(s.size()>=4 && iswalpha(s[0]) && s[1]==L':' && (s[2]==L'/' || s[2]==L'\\') &&
                    s.find(L':',2)==std::wstring::npos && path.is_absolute());
            require(GetDriveTypeW(path.root_path().c_str())!=DRIVE_REMOTE);
        }
        file=CreateFileW(s.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,
                         FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_SEQUENTIAL_SCAN,nullptr);
        BY_HANDLE_FILE_INFORMATION info{};
        require(file!=INVALID_HANDLE_VALUE && GetFileType(file)==FILE_TYPE_DISK &&
                GetFileInformationByHandle(file,&info) && !(info.dwFileAttributes &
                (FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_OFFLINE|FILE_ATTRIBUTE_SYSTEM)));
        // Match PcvrStorage::file_stamp on the actual handle after the model check.
        char stamp[80];
        snprintf(stamp,sizeof(stamp),"%08lx%08lx%08lx%08lx%08lx%08lx%08lx",info.dwVolumeSerialNumber,
                 info.nFileIndexHigh,info.nFileIndexLow,info.ftLastWriteTime.dwHighDateTime,
                 info.ftLastWriteTime.dwLowDateTime,info.nFileSizeHigh,info.nFileSizeLow);
        if (!share) {
            // A folder mounted as a drive has no path to compare. See PcvrStorage::read_identity.
            const auto known=pcvr_readable(file);
            if (known.mounted) {
                require(expected==known.stamp);
                decode_open(track,preview,remux);
                return;
            }
        }
        require(info.nNumberOfLinks==1 && expected==stamp);
        wchar_t full[32768];
        auto used=GetFinalPathNameByHandleW(file,full,std::size(full),FILE_NAME_NORMALIZED);
        require(used>7 && used<std::size(full));
        if (share) {
            auto canonical=std::wstring(L"\\\\?\\UNC\\")+s.substr(2);
            require(CompareStringOrdinal(full,used,canonical.c_str(),-1,TRUE)==CSTR_EQUAL);
        } else require(full[5]==L':' && GetDriveTypeW(std::wstring(full+4,3).c_str())!=DRIVE_REMOTE);
        decode_open(track,preview,remux);
    }

private:
    void decode_open(int track,bool preview,bool remux) {
        auto buf=static_cast<uint8_t*>(av_malloc(65536));
        require(buf!=nullptr);
        io=avio_alloc_context(buf,65536,0,this,read,nullptr,seek);
        fmt=avformat_alloc_context();
        require(io && fmt);
        fmt->pb=io;
        fmt->flags|=AVFMT_FLAG_CUSTOM_IO;
        fmt->io_open=refuse;
        AVDictionary *options=nullptr;
        av_dict_set(&options,"format_whitelist",music ?
            "matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,ogg,flac,dts,dtshd,ac3,eac3" :
            preview ? "matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,mpegts,mpeg,avi,flv,asf,ogg,wav,mp3,flac,rm,jpeg_pipe,png_pipe,webp_pipe,bmp_pipe,tiff_pipe,gif" :
            "matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,mpegts,mpeg,avi,flv,asf,ogg,wav,mp3,flac,rm",0);
        int status=avformat_open_input(&fmt,nullptr,nullptr,&options);
        av_dict_free(&options);
        require(status>=0);
        // Probing makes AAC forget that the file calls its channels directions around the camera.
        std::vector<std::vector<double>> fields;
        for (unsigned i=0;i<fmt->nb_streams;i++) fields.push_back(quest::field_voice(fmt->streams[i]->codecpar->ch_layout));
        require(avformat_find_stream_info(fmt,nullptr)>=0);
        int video=av_find_best_stream(fmt,AVMEDIA_TYPE_VIDEO,-1,-1,nullptr,0);
        require(music || video>=0);
        const auto *picture=video>=0?fmt->streams[video]:nullptr;
        if (music) {
            for (unsigned i=0;i<fmt->nb_streams;++i)
                require(fmt->streams[i]->codecpar->codec_type!=AVMEDIA_TYPE_VIDEO ||
                        fmt->streams[i]->disposition & AV_DISPOSITION_ATTACHED_PIC);
        }
        if (picture && picture->start_time!=AV_NOPTS_VALUE) origin=picture->start_time*av_q2d(picture->time_base);
        if (remux) return;
        stream=av_find_best_stream(fmt,AVMEDIA_TYPE_AUDIO,track>0?track-1:-1,-1,nullptr,0);
        if (preview) {
            stream=video;
            auto params=picture->codecpar;
            require(params->width>0 && params->height>0 && int64_t(params->width)*params->height<=40000000);
        }
        require(stream>=0 && (track<=0 || stream==track-1));
        if (size_t(stream)<fields.size()) declared=fields[stream];
        auto params=fmt->streams[stream]->codecpar;
        auto decoder=avcodec_find_decoder(params->codec_id);
        require(decoder!=nullptr);
        codec=avcodec_alloc_context3(decoder);
        require(codec && avcodec_parameters_to_context(codec,params)>=0);
        if (preview) codec->max_pixels=40000000;
        codec->thread_count=1;
        codec->pkt_timebase=fmt->streams[stream]->time_base;
        require(avcodec_open2(codec,decoder,nullptr)>=0);
        frame=av_frame_alloc();
        packet=av_packet_alloc();
        require(frame && packet);
        duration=fmt->duration>0 ? fmt->duration/1000000. : 0;
    }

    void convert_to(const AVChannelLayout& target,AVSampleFormat output,int hz) {
        if (!resample) {
            require(frame->sample_rate>=8000 && frame->sample_rate<=384000 && frame->ch_layout.nb_channels>0);
            auto channels=target;
            require(swr_alloc_set_opts2(&resample,&channels,output,hz,&frame->ch_layout,
                    AVSampleFormat(frame->format),frame->sample_rate,0,nullptr)>=0);
            auto voice=quest::field_voice(frame->ch_layout);
            if (voice.empty() && int(declared.size())==frame->ch_layout.nb_channels) voice=declared;
            if (!voice.empty()) {
                const int from=int(voice.size());
                for (int i=from;i<from*target.nb_channels;i++) voice.push_back(voice[i-from]);
                require(swr_set_matrix(resample,voice.data(),from)>=0);
            }
            require(swr_init(resample)>=0);
            require(av_channel_layout_copy(&layout,&frame->ch_layout)>=0);
            rate=frame->sample_rate;
            format=frame->format;
        }
        require(frame->sample_rate==rate && frame->format==format &&
                av_channel_layout_compare(&layout,&frame->ch_layout)==0);
    }

public:
    // The existing Godot library owns fades, seeking, import and the music queue.
    // Input bytes are provided by the trusted loader. A playlist cannot open a URL.
    void stereo(const Bytes& src,HANDLE pipe) {
        require(!src.empty() && src.size()<=512u*1024*1024);
        music=&src;
        deadline=GetTickCount64()+180000;
        decode_open(0,false,false);
        Bytes pcm;
        uint64_t total=0;
        auto emit=[&](){
            total+=pcm.size();
            require(total<=uint64_t(6)*3600*48000*4);
            uint32_t reply[]={uint32_t(pcm.size()),1};
            require(transfer(pipe,reply,8,true) && (pcm.empty() || transfer(pipe,pcm.data(),reply[0],true)));
            pcm.clear();
        };
        const AVChannelLayout target=AV_CHANNEL_LAYOUT_STEREO;
        while (true) {
            bool next=get_frame();
            if (next) {
                require(frame->ch_layout.nb_channels<=16 && frame->nb_samples>0);
                convert_to(target,AV_SAMPLE_FMT_S16,48000);
            } else if (!resample) break;
            int count=next?frame->nb_samples:0;
            int cap=swr_get_out_samples(resample,count);
            size_t start=pcm.size();
            require(cap>=0 && cap<=1048576 && start+4*size_t(cap)<=8388608);
            pcm.resize(start+4*size_t(cap));
            uint8_t *ptr=pcm.data()+start;
            int n=swr_convert(resample,&ptr,cap,next?const_cast<const uint8_t**>(frame->extended_data):nullptr,count);
            require(n>=0);
            pcm.resize(start+4*size_t(n));
            if(pcm.size()>=1048576)emit();
            if (!next && !n) break;
            av_frame_unref(frame);
        }
        if(!pcm.empty())emit();
        require(total>0);
        emit();
    }

    // Insta360 originals: the panorama the camera stitched for its own gallery, kept behind the film. The first
    // frame of such a film is one lens's circle, or both side by side. See native/mpv/insv/insv_cover.h.
    bool recording_cover() {
        const auto *film=fmt->streams[stream]->codecpar;
        if (!strstr(fmt->iformat->name,"mp4") || film->height<320 || (film->width!=film->height && film->width!=2*film->height) ||
            (film->codec_id!=AV_CODEC_ID_HEVC && film->codec_id!=AV_CODEC_ID_H264)) return false;
        const int64_t size=avio_size(io), place=avio_tell(io);
        const int left=previewBytes;
        previewBytes=std::max(left,131072);
        auto at=[this,size](int64_t from,void *to,size_t bytes) {
            return from>=0 && int64_t(bytes)<=size-from && avio_seek(io,from,SEEK_SET)==from && avio_read(io,static_cast<uint8_t*>(to),int(bytes))==int(bytes);
        };
        quest::insv::Recording camera;
        std::string why;
        auto none=[this,place,left] { previewBytes=left; avio_seek(io,place,SEEK_SET); av_frame_unref(frame); return false; };
        char mark[32]{};
        if (size<=78 || !at(size-32,mark,32) || memcmp(mark,"8db42d694ccc418790edff439fe026bf",32)) return none();
        // Looking for the streams of two large tracks has used most of a preview's reading by now.
        previewBytes=8*1024*1024;
        if (size<=0 || !quest::insv::parse(size,at,&camera,&why,false)) return none();
        const int64_t bytes=camera.thumbnail_bytes;
        if (bytes<64 || bytes>3<<20) return none();
        Bytes data(size_t(bytes)+AV_INPUT_BUFFER_PADDING_SIZE);
        if (!at(camera.thumbnail_at,data.data(),size_t(bytes))) return none();
        auto number=[&data](size_t from) { uint32_t n; memcpy(&n,&data[from],4); return n; };
        if (number(0)==1) { // X5, X6: a 40-byte head, then NV12
            const int64_t w=number(16), h=number(20);
            if (w<64 || h<32 || w>4096 || h>2048 || w%2 || h%2 || 40+w*h*3/2>bytes) return none();
            frame->format=AV_PIX_FMT_NV12; frame->width=int(w); frame->height=int(h);
            if (av_frame_get_buffer(frame,0)<0) return none();
            for (int plane=0;plane<2;++plane) for (int row=0;row<h>>plane;++row)
                memcpy(frame->data[plane]+row*frame->linesize[plane],&data[size_t(40+(plane*h+row)*w)],size_t(w));
            return true;
        }
        // ONE X, ONE RS: one H.264 picture.
        const auto *h264=avcodec_find_decoder(AV_CODEC_ID_H264);
        auto *one=h264?avcodec_alloc_context3(h264):nullptr;
        if (!one) return none();
        one->thread_count=1;
        one->max_pixels=4096*2048;
        packet->data=data.data(); packet->size=int(bytes);
        const bool got=avcodec_open2(one,h264,nullptr)>=0 && avcodec_send_packet(one,packet)>=0 &&
            avcodec_send_packet(one,nullptr)>=0 && avcodec_receive_frame(one,frame)>=0;
        packet->data=nullptr; packet->size=0;
        avcodec_free_context(&one);
        return got || none();
    }

    // DJI's: a track per lens and the camera's own picture attached. See osv_file in native/mpv/insv/insv_cover.h.
    bool attached_cover() {
        const AVCodecParameters *lenses[2]={};
        const AVPacket *cover=nullptr;
        int count=0;
        bool notes=false;
        for (unsigned i=0;i<fmt->nb_streams;++i) {
            const auto *track=fmt->streams[i];
            notes|=track->codecpar->codec_tag==MKTAG('d','j','m','d');
            if (track->codecpar->codec_type!=AVMEDIA_TYPE_VIDEO) continue;
            if (track->disposition & AV_DISPOSITION_ATTACHED_PIC) { cover=&track->attached_pic; continue; }
            if (count<2) lenses[count]=track->codecpar;
            ++count;
        }
        if (!notes || count!=2 || !cover || cover->size<64 || cover->size>3<<20 || lenses[0]->width!=lenses[0]->height ||
            lenses[1]->width!=lenses[0]->width || lenses[1]->height!=lenses[0]->height) return false;
        const auto *jpeg=avcodec_find_decoder(AV_CODEC_ID_MJPEG);
        auto *one=jpeg?avcodec_alloc_context3(jpeg):nullptr;
        if (!one) return false;
        one->thread_count=1;
        one->max_pixels=4096*2048;
        const bool got=avcodec_open2(one,jpeg,nullptr)>=0 && avcodec_send_packet(one,cover)>=0 &&
            avcodec_send_packet(one,nullptr)>=0 && avcodec_receive_frame(one,frame)>=0;
        avcodec_free_context(&one);
        if (!got) av_frame_unref(frame);
        return got;
    }

    AVFormatContext* take_input() { auto input=fmt; fmt=nullptr; return input; }
    Bytes preview() {
        // Decode one keyframe. The shared Godot thumbnail cache owns aspect,
        // backdrop, file naming, persistence and invalidation.
        AVStream *video=fmt->streams[stream];
        const bool recording=attached_cover() || recording_cover();
        const bool timed=!recording && duration>4 && video->time_base.num>0 && video->time_base.den>0 && std::abs(origin)<1e8;
        auto go=[&](double seconds) {
            if (av_seek_frame(fmt,stream,int64_t((origin+seconds)/av_q2d(video->time_base)),AVSEEK_FLAG_BACKWARD)<0) return false;
            avcodec_flush_buffers(codec);
            return true;
        };
        if (timed) go(std::min(duration*0.1,30.0));
        require(recording || get_frame());
        Bytes best=shown(video,recording);
        // A black fade or a studio's name on a plain ground: a third of the way and the middle are looked at too,
        // and the fullest stays. 0.25 as in video_thumbnail_core.h.
        double most=timed?fullness(best):1;
        for (double part:{0.35,0.5}) {
            if (most>=0.25) break;
            try {
                av_packet_unref(packet);
                flush=false;
                if (!go(duration*part) || !get_frame()) break;
                Bytes other=shown(video,false);
                const double found=fullness(other);
                if (found>most) { best=std::move(other); most=found; }
            } catch (const std::exception&) { break; }
        }
        return best;
    }
    // How much of a picture stands out from its commonest brightness: nothing of a black one.
    static double fullness(const Bytes &picture) {
        int counts[256]={}, all=0, together=0, commonest=0;
        for (size_t at=16;at+3<picture.size();at+=4*7,++all) ++counts[(54*picture[at]+183*picture[at+1]+19*picture[at+2])>>8];
        for (int v=0;v<256+12;++v) {
            if (v<256) together+=counts[v];
            if (v>24) together-=counts[v-25];
            commonest=std::max(commonest,together);
        }
        return all?1.0-double(commonest)/all:0;
    }
    Bytes shown(const AVStream *video,bool recording) {
        require(frame->width>0 && frame->height>0);
        double scale=std::min(1.0,510.0/std::max(frame->width,frame->height));
        int w=std::max(1,int(frame->width*scale+0.5)), h=std::max(1,int(frame->height*scale+0.5));
        Bytes result;
        // A list names the panorama's size, not one lens's or the cover's.
        const auto *film=video->codecpar;
        put(result,!recording?frame->width:film->width==film->height?2*film->width:film->width);
        put(result,recording?film->height:frame->height); put(result,w); put(result,h);
        result.resize(16+4*w*h+AV_INPUT_BUFFER_PADDING_SIZE);
        auto scaler=sws_getContext(frame->width,frame->height,AVPixelFormat(frame->format),w,h,
                                   AV_PIX_FMT_RGBA,SWS_BILINEAR,nullptr,nullptr,nullptr);
        require(scaler!=nullptr);
        uint8_t *dst[]={result.data()+16,nullptr,nullptr,nullptr};
        int strides[]={4*w,0,0,0};
        int rows=sws_scale(scaler,frame->data,frame->linesize,0,frame->height,dst,strides);
        sws_freeContext(scaler);
        require(rows==h);
        result.resize(16+4*w*h);
        return result;
    }

    Bytes step(Engine& asr) {
        require(!finished);
        Floats mono;
        while (mono.size()<32000) {
            if (!get_frame()) {
                finished=true;
                if (resample) {
                    float tail[512];
                    uint8_t *ptr=reinterpret_cast<uint8_t*>(tail);
                    int n=swr_convert(resample,&ptr,512,nullptr,0);
                    require(n>=0);
                    mono.insert(mono.end(),tail,tail+n);
                }
                break;
            }
            const AVChannelLayout target=AV_CHANNEL_LAYOUT_MONO;
            convert_to(target,AV_SAMPLE_FMT_FLT,16000);
            if (frame->best_effort_timestamp!=AV_NOPTS_VALUE) {
                double t=frame->best_effort_timestamp*av_q2d(fmt->streams[stream]->time_base)-origin;
                if (decoded==0) offset=t;
                require(std::abs(t-offset-decoded)<0.125);
            }
            decoded+=double(frame->nb_samples)/rate;
            int cap=swr_get_out_samples(resample,frame->nb_samples);
            require(cap>=0 && cap<=160000);
            size_t base=mono.size();
            mono.resize(base+cap);
            uint8_t *ptr=reinterpret_cast<uint8_t*>(mono.data()+base);
            int n=swr_convert(resample,&ptr,cap,const_cast<const uint8_t**>(frame->extended_data),frame->nb_samples);
            require(n>=0);
            mono.resize(base+n);
            av_frame_unref(frame);
        }
        Bytes audio(mono.size()*sizeof(float));
        if (!audio.empty()) memcpy(audio.data(),mono.data(),audio.size());
        samples+=mono.size();
        require(samples<=uint64_t(24)*3600*16000);
        asr.cues.clear();
        asr.run((16000<<8)|(first?1:0)|(finished?2:0),audio);
        first=false;
        Bytes out;
        put(out,finished?100u:duration<=0?0u:uint32_t(std::clamp((samples/16000.+offset)*100./duration,0.,99.)));
        for (const auto& cue:asr.cues) {
            auto ms=[this](double t){return uint32_t(std::clamp((t+offset)*1000.,0.,86400000.));};
            if (ms(cue.end)<=ms(cue.start)) continue;
            put(out,ms(cue.start)); put(out,ms(cue.end)); put(out,uint32_t(cue.text.size()));
            out.insert(out.end(),cue.text.begin(),cue.text.end());
        }
        require(out.size()<1024*1024);
        return out;
    }

    ~Movie() {
        av_packet_free(&packet); av_frame_free(&frame);
        av_channel_layout_uninit(&layout);
        swr_free(&resample); avcodec_free_context(&codec);
        avformat_close_input(&fmt);
        if (io) av_freep(&io->buffer);
        avio_context_free(&io);
        if (file!=INVALID_HANDLE_VALUE) CloseHandle(file);
    }
};

#include "capture.h"

int wmain(int argc,wchar_t **argv) {
    HANDLE input=GetStdHandle(STD_INPUT_HANDLE), pipe=nullptr;
    if (!DuplicateHandle(GetCurrentProcess(),GetStdHandle(STD_OUTPUT_HANDLE),GetCurrentProcess(),
                         &pipe,0,FALSE,DUPLICATE_SAME_ACCESS)) return 1;
    FILE *sink=nullptr;
    freopen_s(&sink,"NUL","w",stdout);
    freopen_s(&sink,"NUL","w",stderr);
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32|LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
    av_log_set_level(AV_LOG_QUIET);
    try {
        wchar_t exe[32768];
        auto n=GetModuleFileNameW(nullptr,exe,std::size(exe));
        require(n && n<std::size(exe) && argc>=2);
        home=fs::path(exe).parent_path();
        std::wstring mode(argv[1]);
        const Spoken spoken(mode);
        bool preview=mode==L"thumbnail";
        bool shown=mode==L"shown";
        bool capture=mode==L"clip" || mode==L"picture" || shown;
        bool song=mode==L"music";
        require(song || capture || preview || spoken);
        std::unique_ptr<Engine> asr;
        Movie movie;
        for (;;) {
            uint32_t header[2];
            if (!transfer(input,header,8,false)) break;
            require(header[0]<=(song || shown ? 512u*1024*1024 : 32768u));
            Bytes body(header[0]);
            if (!transfer(input,body.data(),header[0],false)) break;
            if (song) {
                movie.stereo(body,pipe);
                break;
            }
            if (capture) {
                auto data=capture_export(movie,body,mode!=L"clip",shown,input,pipe);
                uint32_t reply[]={uint32_t(data.size()),1};
                require(transfer(pipe,reply,8,true) && transfer(pipe,data.data(),reply[0],true));
                break;
            }
            if (preview) {
                movie.open(body,0,true,false,(header[1]&2)!=0);
                auto pixels=movie.preview();
                uint32_t reply[]={uint32_t(pixels.size()),1};
                require(transfer(pipe,reply,8,true) && transfer(pipe,pixels.data(),reply[0],true));
                break;
            }
            if (!asr) {
                if (header[1]&4) movie.open_web(body,header[1]>>8);
                else movie.open(body,header[1]>>8,false,false,(header[1]&2)!=0);
                asr=spoken.listen();
            } else require(body.empty());
            auto data=movie.step(*asr);
            uint32_t reply[]={uint32_t(data.size()),1};
            if (!transfer(pipe,reply,8,true)||!transfer(pipe,data.data(),reply[0],true)) break;
            if (data[0]==100) break;
        }
        return 0;
    } catch (...) {
        uint32_t error[2]={};
        transfer(pipe,error,8,true);
        return 3;
    }
}
