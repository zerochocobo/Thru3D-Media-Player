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

namespace pc_capture {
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
        auto path=data_dir()/("pcvr-capture-"+key+".part");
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
        auto dest=(data_dir()/fs::u8path(filename)).native();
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
    auto rgba=frame();
    auto encoded=packet();
    require(rgba && encoded);
    rgba->format=ctx->pix_fmt;rgba->width=ctx->width;rgba->height=ctx->height;rgba->pts=0;
    frame_check(av_frame_get_buffer(rgba.get(),32));
    frame_rgba(image,rgba->data[0],rgba->linesize[0],image.width,image.height);
    frame_check(avcodec_send_frame(ctx,rgba.get()));
    frame_check(avcodec_receive_packet(ctx,encoded.get()));
    require(encoded->size>33 && memcmp(encoded->data+12,"IHDR",4)==0);
    file.write(encoded->data,33);
    file.write(reinterpret_cast<const uint8_t*>(chunk.data()),int(chunk.size()));
    file.write(encoded->data+33,encoded->size-33);
}
}

static std::string capture_export(Movie& movie,const Bytes& body,bool picture,HANDLE input,HANDLE pipe) {
    using namespace quest::capture;
    require(body.size()>=32+20+12+57);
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
    require(start>=0 && start<INT64_C(1000000000000000) && end>=0 && end<INT64_C(1000000000000000));
    require(base.size()<=230 && base.find_first_of("\\/:*?\"<>|")==std::string::npos &&
            std::none_of(base.begin(),base.end(),[](unsigned char c){return c<32;}));
    if (base.empty()) base="pcvr-capture-"+key;
    else base="pcvr-clip-"+base;
    pc_capture::Output output;
    output.open(key);
    movie.open(Bytes(body.begin()+pos,body.end()),0,false,true);
    Control control;
    capture_input=movie.take_input();
    std::string result,extension;
    if (picture) {
        auto image=source_frame("",start,"",control);
        pc_capture::png(output,*image,chunk);
        result=R"({"state":"saved","extension":"png"})";
        extension="png";
    } else {
        result=clip("",output.fd,start,end,audio,"","",mode,control);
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
