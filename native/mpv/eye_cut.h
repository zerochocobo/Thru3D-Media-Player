#pragma once
// One eye of a film that packs two into each picture. H.264 and H.265 streams state which part of the
// coded picture is shown; narrowing that statement keeps one eye without decoding a single frame. The
// other eye's data stays in the file, so its size and the decoder it needs remain the film's own.
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavutil/opt.h>
}
#include <cstring>
#include <memory>
#include <stdexcept>
#include <string>

namespace quest::capture {
inline constexpr const char* cannot_cut = "This film cannot be cut to one eye";
struct EyeCut {
    int packed = -1; // 0 the first picture (left, or above), 1 the second
    bool top_bottom = false, half = false;
    explicit operator bool() const { return packed >= 0; }
};
struct EyeRect { int left, top, width, height; };
// Two pixels share their colour, so a cut falls between pairs.
inline EyeRect eye_rect(const EyeCut& cut, int width, int height) {
    const int w = cut.top_bottom ? width : (width / 2) & ~1, h = cut.top_bottom ? (height / 2) & ~1 : height;
    return {cut.packed == 1 && !cut.top_bottom ? width - w : 0, cut.packed == 1 && cut.top_bottom ? height - h : 0, w, h};
}
class EyeFilter {
    AVBSFContext* bsf = nullptr;
    EyeRect rect{};
    AVRational aspect{0, 1};
    static bool turned(const AVCodecParameters& source) {
        const auto* side = av_packet_side_data_get(source.coded_side_data, source.nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
        if (!side || side->size < 9 * sizeof(int32_t)) return false;
        int32_t matrix[9]; std::memcpy(matrix, side->data, sizeof(matrix));
        return matrix[0] <= 0 || matrix[4] <= 0;
    }
    void open(const EyeCut& cut, const AVStream& source, const AVPacket& key) {
        const auto& par = *source.codecpar;
        const char* name = par.codec_id == AV_CODEC_ID_H264 ? "h264_metadata" : par.codec_id == AV_CODEC_ID_HEVC ? "hevc_metadata" : nullptr;
        const auto* kind = name ? av_bsf_get_by_name(name) : nullptr;
        if (!kind || turned(par)) throw std::runtime_error(cannot_cut);
        // The coded picture is a little larger than the shown one (1088 lines for 1080). The film's own
        // margin lies at the right and below, where every encoder puts it.
        std::unique_ptr<AVCodecParserContext, void(*)(AVCodecParserContext*)> parser(av_parser_init(par.codec_id), av_parser_close);
        std::unique_ptr<AVCodecContext, void(*)(AVCodecContext*)> codec(avcodec_alloc_context3(nullptr), [](AVCodecContext* c) { avcodec_free_context(&c); });
        if (!parser || !codec || avcodec_parameters_to_context(codec.get(), &par) < 0) throw std::runtime_error(cannot_cut);
        parser->flags |= PARSER_FLAG_COMPLETE_FRAMES;
        uint8_t* data = nullptr; int size = 0;
        av_parser_parse2(parser.get(), codec.get(), &data, &size, key.data, key.size, key.pts, key.dts, 0);
        if (parser->width <= 0 || parser->height <= 0 || parser->coded_width < parser->width || parser->coded_height < parser->height)
            throw std::runtime_error(cannot_cut);
        rect = eye_rect(cut, parser->width, parser->height);
        if (rect.width < 16 || rect.height < 16 || av_bsf_alloc(kind, &bsf) < 0) throw std::runtime_error(cannot_cut);
        const auto set = [&](const char* option, int value) {
            if (av_opt_set_int(bsf->priv_data, option, value, 0) < 0) throw std::runtime_error(cannot_cut);
        };
        if (cut.top_bottom) { set("crop_top", rect.top); set("crop_bottom", parser->coded_height - rect.top - rect.height); }
        else { set("crop_left", rect.left); set("crop_right", parser->coded_width - rect.left - rect.width); }
        aspect = source.sample_aspect_ratio.num > 0 ? source.sample_aspect_ratio : par.sample_aspect_ratio;
        if (aspect.num <= 0 || aspect.den <= 0) aspect = {1, 1};
        if (cut.half) {
            aspect = av_mul_q(aspect, cut.top_bottom ? AVRational{1, 2} : AVRational{2, 1});
            if (av_opt_set_q(bsf->priv_data, "sample_aspect_ratio", aspect, 0) < 0) throw std::runtime_error(cannot_cut);
        }
        bsf->time_base_in = source.time_base;
        if (avcodec_parameters_copy(bsf->par_in, &par) < 0 || av_bsf_init(bsf) < 0) throw std::runtime_error(cannot_cut);
    }
public:
    EyeFilter(const EyeCut& cut, const AVStream& source, const AVPacket& key) {
        try { open(cut, source, key); } catch (...) { av_bsf_free(&bsf); throw; }
    }
    EyeFilter(const EyeFilter&) = delete;
    EyeFilter& operator=(const EyeFilter&) = delete;
    ~EyeFilter() { av_bsf_free(&bsf); }
    // The container states the size and shape too, and must not go on calling one eye a stereo picture.
    void describe(AVStream& target) const {
        auto* par = target.codecpar;
        if (avcodec_parameters_copy(par, bsf->par_out) < 0) throw std::bad_alloc();
        par->codec_tag = 0; par->width = rect.width; par->height = rect.height;
        par->sample_aspect_ratio = target.sample_aspect_ratio = aspect;
        av_packet_side_data_remove(par->coded_side_data, &par->nb_coded_side_data, AV_PKT_DATA_STEREO3D);
    }
    void apply(AVPacket* packet) {
        if (av_bsf_send_packet(bsf, packet) < 0 || av_bsf_receive_packet(bsf, packet) < 0) throw std::runtime_error(cannot_cut);
    }
};
}
