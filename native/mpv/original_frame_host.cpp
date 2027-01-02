#include "video_thumbnail_core.h"
#include "embedded_cover_core.h"
#include "insv/insv_cover.h"
#include <cstdio>
#include <fstream>
#include <iostream>
#include <thread>

int main(int argc,char** argv) {
    // thumbnail|prefix <bytes> [cancel | wait:<ms a read>:<Mbit/s>] [320x180 RGBA to write]
    if(argc<4 || argc>6)return 2;
    try {
        const std::string mode(argv[2]);
        if (mode == "thumbnail" || mode == "prefix") {
            const bool seekable = mode == "thumbnail";
            std::ifstream media(argv[1], std::ios::binary | std::ios::ate);
            const int64_t size = media.tellg();
            media.seekg(0);
            int64_t read = 0;
            const std::string option(argc >= 5 ? argv[4] : "");
            double wait = 0, rate = 0; // a server across Wi-Fi
            if (option.rfind("wait:", 0) == 0) std::sscanf(option.c_str(), "wait:%lf:%lf", &wait, &rate);
            const auto began = std::chrono::steady_clock::now();
            quest::capture::ThumbnailInput input{
                seekable ? size : -1, std::stoll(argv[3]),
                [&](int64_t offset, uint8_t* buffer, int count) {
                    if (!seekable && offset != read) return -1;
                    media.clear();
                    media.seekg(offset);
                    media.read(reinterpret_cast<char*>(buffer), count);
                    read += media.gcount();
                    if (rate > 0) std::this_thread::sleep_for(std::chrono::duration<double, std::milli>(wait + double(media.gcount()) * 8 / rate / 1000));
                    return int(media.gcount());
                },
                [=] { return option == "cancel"; },
                40LL * 1024 * 1024, seekable
            };
            if (!input.open()) {
                std::cout << "{\"decoded\":false,\"bytes\":" << read << ",\"reads\":" << input.reads << "}\n";
                return 0;
            }
            const auto cover = quest::capture::find_embedded_cover(*input.format, 512 * 1024);
            const bool panorama = !cover.data && quest::insv::cover_candidate(input);
            auto picture = panorama ? quest::insv::cover_frame(input) : quest::capture::Frame(nullptr, nullptr);
            const bool stitched = bool(picture);
            if (!cover.data && !picture) picture = quest::capture::thumbnail_frame(input);
            std::vector<uint8_t> rgba(320 * 180 * 4);
            if (picture) quest::capture::frame_rgba(*picture, rgba.data(), 320 * 4, 320, 180);
            const bool visible = std::any_of(rgba.begin(), rgba.end(), [](uint8_t value) { return value > 0 && value < 255; });
            double at = -1;
            for (unsigned index = 0; picture && index < input.format->nb_streams; ++index) {
                const auto* stream = input.format->streams[index];
                if (stream->codecpar->codec_type != AVMEDIA_TYPE_VIDEO || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
                if (picture->pts != AV_NOPTS_VALUE) at = double(picture->pts) * av_q2d(stream->time_base);
                break;
            }
            if (argc == 6) std::ofstream(argv[5], std::ios::binary).write(reinterpret_cast<const char*>(rgba.data()), std::streamsize(rgba.size()));
            std::cout << "{\"at\":" << at << ",\"detail\":" << (picture ? quest::capture::picture_detail(*picture) : 0)
                      << ",\"edge\":" << (picture ? std::max(picture->width, picture->height) : 0)
                      << ",\"ms\":" << std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count()
                      << ",\"decoded\":" << (visible ? "true" : "false") << ",\"insta360_cover\":" << (stitched ? "true" : "false")
                      << ",\"cover_bytes\":" << cover.size << ",\"bytes\":" << read
                      << ",\"reads\":" << input.reads << "}\n";
            return 0;
        }
        quest::capture::Control control;
        control.deadline=std::chrono::steady_clock::now()+std::chrono::seconds(60);
        const bool keyframe=argc==5&&std::string(argv[4])=="keyframe";
        if(argc==5&&!keyframe)control.cancelled.store(true);
        auto frame=quest::capture::source_frame(argv[1],std::stoll(argv[2]),"",control,{},keyframe);
        std::vector<uint8_t> rgba(size_t(frame->width)*frame->height*4);
        quest::capture::frame_rgba(*frame,rgba.data(),frame->width*4);
        std::ofstream output(argv[3],std::ios::binary);
        output.write(reinterpret_cast<const char*>(rgba.data()),std::streamsize(rgba.size()));
        if(!output)throw std::runtime_error("Output failed");
        std::cout<<"{\"width\":"<<frame->width<<",\"height\":"<<frame->height<<",\"pts_us\":"<<frame->pts<<"}\n";
    }catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
}
