#pragma once
#include <io.h>
#include <fcntl.h>
#include <cstring>

// One shot per helper. Feed only the checked AVIO context, never a URL or
// second path to a demuxer. Movie retains the handle and the AVIO buffer.
static AVFormatContext* capture_input;
static AVFormatContext* take_capture_input() {
    auto input=capture_input;
    capture_input=nullptr;
    return input;
}
#include "pc_original_frame.h"
#include "pc_look.h"

namespace pc_capture {
// Pictures and clips have a folder of their own beside the settings, made with the first of them.
static fs::path folder() {
    auto path=data_dir()/"Captures";
    fs::create_directory(path);
    return path;
}
struct Output {
    HANDLE handle = INVALID_HANDLE_VALUE;
    int fd = -1;
    ~Output() {
        if (fd>=0) _close(fd);
        else if (handle!=INVALID_HANDLE_VALUE) CloseHandle(handle);
    }
    void pending(bool enabled) {
        FILE_DISPOSITION_INFO info{};
        info.DeleteFile=enabled;
        require(SetFileInformationByHandle(handle,FileDispositionInfo,&info,sizeof(info))!=0);
    }
    void open(const std::string &key) {
        require(key.size()==32 && key.find_first_not_of("0123456789abcdef")==std::string::npos);
        auto path=folder()/("pcvr-capture-"+key+".part");
        handle=CreateFileW(path.c_str(),GENERIC_READ|GENERIC_WRITE|DELETE,0,nullptr,CREATE_NEW,
                           FILE_ATTRIBUTE_NORMAL,nullptr);
        require(handle!=INVALID_HANDLE_VALUE);
        pending(true); // killed or failed workers leave no partial files
        fd=_open_osfhandle(intptr_t(handle),_O_BINARY|_O_RDWR);
        require(fd>=0);
    }
    void write(const uint8_t* data,int count) {
        require(count>0 && _write(fd,data,count)==count);
    }
    void publish(const std::string& filename) {
        auto dest=(folder()/fs::u8path(filename)).native();
        const DWORD bytes=DWORD(dest.size()*sizeof(wchar_t));
        std::vector<uint8_t> buffer(sizeof(FILE_RENAME_INFO)+bytes);
        auto info=reinterpret_cast<FILE_RENAME_INFO*>(buffer.data());
        info->FileNameLength=bytes;
        memcpy(info->FileName,dest.data(),bytes);
        require(_commit(fd)==0);
        pending(false);
        if (!SetFileInformationByHandle(handle,FileRenameInfo,info,DWORD(buffer.size()))) {
            pending(true);
            throw std::runtime_error("Capture save failed");
        }
    }
};

// What is kept of the picture: all of it, one eye, or the view ahead as an ordinary flat picture.
struct Kept {
    quest::capture::EyeCut cut;
    int geometry=0,fov=0,width=0,height=0; // the film's lens, and the size of the view ahead: 0 without one
    float look[quest::pipshot::Look::count]{};
    bool whole() const { return !cut && !width; }
};

static quest::capture::Frame canvas(int width,int height) {
    auto image=quest::capture::frame();
    require(image!=nullptr && width>0 && height>0);
    image->format=AV_PIX_FMT_RGBA;image->width=width;image->height=height;image->pts=0;
    quest::capture::frame_check(av_frame_get_buffer(image.get(),32));
    return image;
}

static quest::capture::Frame keep(const AVFrame& image,const Kept& kept) {
    using namespace quest::capture;
    require(image.format==AV_PIX_FMT_RGBA);
    const auto eye=kept.cut?eye_rect(kept.cut,image.width,image.height):EyeRect{0,0,image.width,image.height};
    require(eye.width>=2 && eye.height>=2);
    if (kept.width) {
        auto out=canvas(kept.width,kept.height);
        quest::pipshot::project({image.data[0],image.width,image.height,image.linesize[0]},
            {kept.geometry,bool(kept.cut),kept.cut.top_bottom,kept.cut.half,false,double(kept.fov)},
            {eye.left,eye.top,eye.width,eye.height},quest::pipshot::Look(kept.look),
            kept.width,kept.height,out->data[0],size_t(out->linesize[0]),[]{return false;});
        return out;
    }
    // A squeezed eye gets its own shape back.
    const bool half=kept.cut && kept.cut.half;
    auto out=canvas(eye.width*(half && !kept.cut.top_bottom?2:1),eye.height*(half && kept.cut.top_bottom?2:1));
    const std::unique_ptr<SwsContext,decltype(&sws_freeContext)> scale(sws_getContext(eye.width,eye.height,AV_PIX_FMT_RGBA,
        out->width,out->height,AV_PIX_FMT_RGBA,SWS_BILINEAR,nullptr,nullptr,nullptr),sws_freeContext);
    require(scale!=nullptr);
    const uint8_t* from[4]={image.data[0]+size_t(eye.top)*image.linesize[0]+size_t(eye.left)*4};
    const int pitch[4]={image.linesize[0]};
    require(sws_scale(scale.get(),from,pitch,0,eye.height,out->data,out->linesize)==out->height);
    return out;
}

static void png(Output& file, const AVFrame& image,const std::string& chunk) {
    using namespace quest::capture;
    frame_size(image.width,image.height);
    require(chunk.size()>=24 && chunk.compare(4,16,"tEXtthru3d_mode\0",16)==0);
    auto codec=avcodec_find_encoder(AV_CODEC_ID_PNG);
    require(codec!=nullptr);
    FrameDecoder encoder;
    auto ctx=encoder.ctx=avcodec_alloc_context3(codec);
    require(ctx!=nullptr);
    ctx->width=image.width;ctx->height=image.height;
    ctx->pix_fmt=AV_PIX_FMT_RGBA;ctx->time_base={1,1};ctx->compression_level=2;
    frame_check(avcodec_open2(ctx,codec,nullptr));
    auto encoded=packet();
    require(encoded && image.format==ctx->pix_fmt);
    frame_check(avcodec_send_frame(ctx,&image));
    frame_check(avcodec_receive_packet(ctx,encoded.get()));
    require(encoded->size>33 && memcmp(encoded->data+12,"IHDR",4)==0);
    file.write(encoded->data,33);
    file.write(reinterpret_cast<const uint8_t*>(chunk.data()),int(chunk.size()));
    file.write(encoded->data+33,encoded->size-33);
}
}

// [shown]: the picture on show follows instead of a film to read, as RGBA. A film from a network has no file here, and
// one with its eyes in two streams shows both of them.
static std::string capture_export(Movie& movie,const Bytes& body,bool picture,bool shown,HANDLE input,HANDLE pipe) {
    using namespace quest::capture;
    require(body.size()>=32+20+12+61);
    size_t pos=0;
    auto text=[&](size_t n){
        require(n<=body.size()-pos);
        std::string value(body.begin()+pos,body.begin()+pos+n);
        pos+=n;
        return value;
    };
    auto number=[&](auto& value){
        require(sizeof(value)<=body.size()-pos);
        memcpy(&value,&body[pos],sizeof(value));
        pos+=sizeof(value);
    };
    auto str=[&](){uint32_t n;number(n);return text(n);};
    auto key=text(32);
    int64_t start,end;
    int32_t audio;
    number(start);number(end);number(audio);
    auto mode=str(),chunk=str(),base=str();
    pc_capture::Kept kept;
    int32_t part[10]; // cut: which picture or -1, one above the other, squeezed; the film's lens; the view's size; the picture's; marked
    for (auto& value:part) number(value);
    for (auto& value:kept.look) number(value);
    require(part[0]>=-1 && part[0]<=1 && part[5]>=0 && part[5]<=4096 && part[6]>=0 && part[6]<=4096 && !part[5]==!part[6]);
    kept.cut={part[0],part[1]!=0,part[2]!=0};
    kept.geometry=part[3];kept.fov=part[4];kept.width=part[5];kept.height=part[6];
    require(start>=0 && start<INT64_C(1000000000000000) && end>=0 && end<INT64_C(1000000000000000));
    require(!base.empty() && base.size()<=240 && base.find_first_of("\\/:*?\"<>|")==std::string::npos &&
            std::none_of(base.begin(),base.end(),[](unsigned char c){return c<32;}));
    pc_capture::Output output;
    output.open(key);
    Control control;
    if (!shown) {
        movie.open(Bytes(body.begin()+pos,body.end()),0,false,true);
        capture_input=movie.take_input();
    }
    std::string result,extension;
    if (picture) {
        Frame image=frame();
        if (shown) {
            require(part[7]>=2 && part[8]>=2 && part[7]<=16384 && part[8]<=16384 && body.size()-pos==size_t(part[7])*part[8]*4);
            image=pc_capture::canvas(part[7],part[8]);
            for (int y=0;y<part[8];++y) memcpy(image->data[0]+size_t(y)*image->linesize[0],&body[pos+size_t(y)*part[7]*4],size_t(part[7])*4);
        } else {
            auto film=source_frame("",start,"",control);
            image=pc_capture::canvas(film->width,film->height);
            frame_rgba(*film,image->data[0],image->linesize[0]);
        }
        if (!kept.whole()) image=pc_capture::keep(*image,kept);
        pc_capture::png(output,*image,chunk);
        result=R"({"state":"saved","extension":"png"})";
        extension="png";
    } else {
        // Marked: the picture in the file is laid out as the mode says, and other players are told.
        result=clip("",output.fd,start,end,audio,"","",mode,control,{},{},kept.cut,part[9]?marks(mode):Marks{});
        if (result.find("\"state\":\"saved\"")==std::string::npos) return result;
        extension=result.find("\"extension\":\"mp4\"")!=std::string::npos?"mp4":"mkv";
    }
    const auto name=base+"."+extension;
    // The owner checks identity and cancellation one last time. A closed
    // pipe leaves the file pending deletion. Only this reply permits rename.
    uint32_t ready[]={0,3},ack[2]={};
    require(transfer(pipe,ready,sizeof(ready),true));
    require(transfer(input,ack,sizeof(ack),false) && ack[0]==0 && ack[1]==0x50434f4b);
    output.publish(name);
    result.pop_back();
    return result+",\"name\":"+quest::json_quote(name)+"}";
}
