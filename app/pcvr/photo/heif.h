#pragma once
// HEIC stills, and the two eyes of a spatial photo. The rules for what a file may contain are those of the
// headset's HeifPhotoInfo.kt: the 'ster' group names the eyes, never the order of the items. Windows only
// opens these with a codec from its store, and then only the primary picture.
#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>
#include <lcms2.h>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
}
#include "image_core.h"

namespace thru::pc {
class Heif {
    using Bytes = std::vector<uint8_t>;
    static constexpr double PI = 3.14159265358979323846;
    struct Span { const uint8_t* at = nullptr; size_t size = 0; };
    struct Box { std::string type; Span body; };
    struct Property {
        std::string type;
        Span body;
        uint32_t width = 0, height = 0; // ispe, clap
        bool centred = true;
        double x = 0, y = 0; // clap: how far its centre is from the picture's
        int turn = 0, axis = 0;
        bool has_disparity = false; double disparity = 0;
        bool camera = false; double fx = 0, fy = 0;
    };
    struct Extent { uint64_t at, size; };
    struct Item { std::string type; int method = 0; std::vector<Extent> extents; std::vector<uint32_t> tiles; std::vector<size_t> properties; };
    Span file, idat;
    std::map<uint32_t, Item> items;
    size_t spans = 0; // pieces of all items: a small file can claim hundreds of millions
    std::vector<Property> properties;
    std::map<uint32_t, std::vector<size_t>> group_properties;
    std::vector<uint32_t> eyes;
    uint32_t group = 0;

    static void need(bool valid) { if (!valid) throw std::runtime_error("PHOTO_FORMAT_UNSUPPORTED"); }
    struct Reader {
        Span s; size_t at = 0;
        uint64_t number(int bytes) {
            need(bytes >= 0 && bytes <= 8 && s.size - at >= size_t(bytes));
            uint64_t value = 0;
            for (int i = 0; i < bytes; ++i) value = value << 8 | s.at[at++];
            return value;
        }
        uint32_t u32() { return uint32_t(number(4)); }
        uint32_t id(bool wide) { const auto value = uint32_t(number(wide ? 4 : 2)); need(value > 0 && value <= INT32_MAX); return value; }
        std::string name() { need(s.size - at >= 4); std::string value(reinterpret_cast<const char*>(s.at + at), 4); at += 4; return value; }
        Span rest() const { return {s.at + at, s.size - at}; }
        bool more() const { return at < s.size; }
    };
    static std::vector<Box> boxes(Span s) {
        std::vector<Box> result;
        for (size_t at = 0; at < s.size;) {
            need(s.size - at >= 8 && result.size() < 65536);
            Reader r{s, at};
            uint64_t n = r.u32(); size_t header = 8;
            const auto type = r.name();
            if (n == 1) { n = r.number(8); header = 16; }
            if (n == 0) n = s.size - at;
            need(n >= header && n <= s.size - at);
            result.push_back({type, {s.at + at + header, size_t(n) - header}});
            at += size_t(n);
        }
        return result;
    }
    static const Box* only(const std::vector<Box>& list, const char* type) {
        const Box* found = nullptr;
        for (auto& box : list) if (box.type == type) { need(!found); found = &box; }
        return found;
    }
    static std::string hex(Span s, size_t n) {
        std::string text; char two[3];
        for (size_t i = 0; i < std::min(n, s.size); ++i) { snprintf(two, 3, "%02x", s.at[i]); text += two; }
        return text;
    }
    static void camera(Property& p, Span s) {
        // A symmetric rectilinear view or none: off-axis cameras are not matched.
        if (s.size < 16 || s.at[0]) return;
        Reader r{s};
        const uint32_t flags = r.u32() & 0xffffff;
        const bool both = flags & 1;
        if ((flags & ~0x1f1f01u) || s.size != (both ? 24u : 16u)) return;
        const double unit = double(uint64_t(1) << (flags >> 8 & 31));
        auto next = [&] { return double(int32_t(r.u32())) / unit; };
        const double fx = next(), cx = next(), cy = next(), fy = both ? next() : 0;
        if (fx <= 0 || (both && fy <= 0) || std::abs(cx - .5) > 1e-5 || std::abs(cy - .5) > 1e-5 || (both && r.u32())) return;
        p.fx = fx; p.fy = fy;
    }
    static Property property(const Box& box) {
        Property p;
        p.type = box.type; p.body = box.body;
        Reader r{box.body};
        if (box.type == "ispe") {
            need(box.body.size == 12 && !box.body.at[0]);
            r.u32(); p.width = r.u32(); p.height = r.u32();
            need(p.width >= 1 && p.width <= 32768 && p.height >= 1 && p.height <= 32768);
        } else if (box.type == "irot") { need(box.body.size == 1); p.turn = box.body.at[0] & 3; }
        else if (box.type == "imir") { need(box.body.size == 1); p.axis = box.body.at[0] & 1; }
        else if (box.type == "clap") {
            need(box.body.size == 32);
            uint32_t v[8];
            for (auto& value : v) value = r.u32();
            need(v[1] && v[3] && v[5] && v[7]);
            p.width = uint32_t((uint64_t(v[0]) + v[1] / 2) / v[1]);
            p.height = uint32_t((uint64_t(v[2]) + v[3] / 2) / v[3]);
            need(p.width >= 1 && p.width <= 32768 && p.height >= 1 && p.height <= 32768);
            p.x = double(int32_t(v[4])) / v[5]; p.y = double(int32_t(v[6])) / v[7];
            p.centred = !v[4] && !v[6];
        } else if (box.type == "cmin") { p.camera = true; camera(p, box.body); }
        else if (box.type == "uuid") {
            const auto id = hex(box.body, 16);
            if (id == "de22508536cb436587432f8705e7c78a") { // Apple's disparity, of the picture's width x 10000
                need(box.body.size == 20);
                r.at = 16;
                const auto value = int32_t(r.u32());
                need(value >= -10000 && value <= 10000);
                p.has_disparity = true; p.disparity = value / 10000.;
            } else if (id == "22cc04c7d6d94e079d904eb6ecbaf3a3") {
                p.camera = true;
                camera(p, {box.body.at + 16, box.body.size - 16});
            }
        }
        return p;
    }
    void locate(Span s) {
        Reader r{s};
        const int version = int(r.number(1)); need(version <= 2);
        r.number(3);
        const int a = int(r.number(1)), b = int(r.number(1));
        const int offset = a >> 4, length = a & 15, base = b >> 4, index = version ? b & 15 : 0;
        for (int size : {offset, length, base, index}) need(size == 0 || size == 4 || size == 8);
        const auto count = r.number(version == 2 ? 4 : 2); need(count <= 65536);
        for (uint64_t i = 0; i < count; ++i) {
            const auto id = r.id(version == 2);
            const int method = version ? int(r.number(2)) & 15 : 0;
            const auto elsewhere = r.number(2);
            const auto start = r.number(base);
            const auto extents = r.number(2); need(extents <= 4096);
            auto found = items.find(id);
            for (uint64_t e = 0; e < extents; ++e) {
                need(++spans <= 65536);
                r.number(index);
                const auto at = r.number(offset), size = r.number(length);
                need(at <= UINT64_MAX - start);
                if (found != items.end()) found->second.extents.push_back({start + at, size});
            }
            if (found != items.end()) found->second.method = elsewhere ? -1 : method;
        }
    }
    Bytes payload(const Item& item) const {
        const Span from = item.method == 0 ? file : item.method == 1 ? idat : Span{};
        Bytes data;
        need(!item.extents.empty());
        for (auto& extent : item.extents) {
            need(extent.at <= from.size);
            const uint64_t size = extent.size ? extent.size : from.size - extent.at;
            need(size <= from.size - extent.at && data.size() + size <= from.size);
            data.insert(data.end(), from.at + extent.at, from.at + extent.at + size);
        }
        return data;
    }
    const Property* find(const Item& item, const char* type) const {
        const Property* found = nullptr;
        for (auto i : item.properties) if (properties[i].type == type) { need(!found); found = &properties[i]; }
        return found;
    }
    void parse(Span meta) {
        need(meta.size >= 4 && !meta.at[0]);
        const auto children = boxes({meta.at + 4, meta.size - 4});
        auto must = [&](const char* type) { auto* box = only(children, type); need(box); return box->body; };
        Reader first{must("pitm")};
        const int version = int(first.number(1)); need(version <= 1);
        first.number(3);
        const uint32_t primary = first.id(version == 1);
        Reader list{must("iinf")};
        const int listed = int(list.number(1));
        list.number(listed ? 7 : 5);
        for (auto& box : boxes(list.rest())) {
            if (box.type != "infe") continue;
            Reader r{box.body};
            const int v = int(r.number(1)); need(v == 2 || v == 3);
            r.number(3);
            const auto id = r.id(v == 3);
            r.number(2);
            need(items.emplace(id, Item{r.name()}).second);
        }
        need(items.size() <= 65536);
        if (auto* box = only(children, "idat")) idat = box->body;
        locate(must("iloc"));
        if (auto* box = only(children, "iref")) {
            Reader r{box->body};
            const int v = int(r.number(1)); need(v <= 1);
            r.number(3);
            for (auto& link : boxes(r.rest())) {
                if (link.type != "dimg") continue;
                Reader l{link.body};
                const auto from = l.id(v == 1);
                const auto count = l.number(2);
                auto found = items.find(from);
                need(found != items.end() && found->second.tiles.empty());
                for (uint64_t i = 0; i < count; ++i) found->second.tiles.push_back(l.id(v == 1));
            }
        }
        eyes = {primary};
        for (auto& box : children) if (box.type == "grpl") for (auto& g : boxes(box.body)) {
            if (g.type != "ster") continue;
            need(!group && g.body.size == 20 && !g.body.at[0]);
            Reader r{g.body, 4};
            group = r.id(true);
            need(r.u32() == 2);
            eyes = {r.id(true), 0};
            eyes[1] = r.id(true);
            need(eyes[0] != eyes[1]);
        }
        const auto shared = boxes(must("iprp"));
        auto* container = only(shared, "ipco"); need(container);
        for (auto& box : boxes(container->body)) properties.push_back(property(box));
        std::set<uint32_t> seen;
        for (auto& box : shared) {
            if (box.type != "ipma") continue;
            Reader r{box.body};
            const int v = int(r.number(1)); need(v <= 1);
            const bool wide = r.number(3) & 1;
            const auto count = r.u32(); need(count <= 65536);
            for (uint32_t i = 0; i < count; ++i) {
                const auto id = r.id(v == 1);
                need(seen.insert(id).second);
                std::vector<size_t> chosen;
                for (auto n = r.number(1); n > 0; --n) {
                    const auto index = size_t(r.number(wide ? 2 : 1) & (wide ? 0x7fff : 0x7f));
                    need(index <= properties.size());
                    if (index) chosen.push_back(index - 1);
                }
                auto found = items.find(id);
                if (found != items.end()) found->second.properties = chosen;
                else if (id == group) group_properties[id] = chosen;
            }
            need(!r.more());
        }
    }

    struct FreeFrame { void operator()(AVFrame* f) const { av_frame_free(&f); } };
    struct FreeCodec { void operator()(AVCodecContext* c) const { avcodec_free_context(&c); } };
    struct FreePacket { void operator()(AVPacket* p) const { av_packet_free(&p); } };
    using Picture = std::unique_ptr<AVFrame, FreeFrame>;
    static void ok(int code) { if (code == AVERROR(ENOMEM)) throw std::bad_alloc(); need(code >= 0); }

    /** The tiles' pictures, in the order asked for. Every one starts a sequence, so none is held back. */
    template<class Use> void decode(const std::vector<uint32_t>& ids, Use use) const {
        std::unique_ptr<AVCodecContext, FreeCodec> codec;
        std::unique_ptr<AVPacket, FreePacket> packet(av_packet_alloc());
        Picture frame(av_frame_alloc());
        need(packet && frame);
        const Property* active = nullptr;
        size_t given = 0;
        auto receive = [&](bool last) {
            for (;;) {
                const int code = avcodec_receive_frame(codec.get(), frame.get());
                if (code == AVERROR(EAGAIN) && !last) return;
                if (code == AVERROR_EOF) return;
                ok(code);
                need(given < ids.size());
                use(given++, *frame);
                av_frame_unref(frame.get());
            }
        };
        auto finish = [&] { if (codec) { ok(avcodec_send_packet(codec.get(), nullptr)); receive(true); codec.reset(); } };
        size_t sent = 0;
        for (auto id : ids) {
            auto found = items.find(id);
            need(found != items.end() && (found->second.type == "hvc1" || found->second.type == "hev1"));
            auto* setup = find(found->second, "hvcC"); need(setup && setup->body.size >= 23);
            if (!codec || !active || setup->body.size != active->body.size || std::memcmp(setup->body.at, active->body.at, setup->body.size)) {
                finish();
                need(given == sent);
                const auto* decoder = avcodec_find_decoder(AV_CODEC_ID_HEVC); need(decoder);
                codec.reset(avcodec_alloc_context3(decoder)); need(bool(codec));
                codec->extradata = static_cast<uint8_t*>(av_mallocz(setup->body.size + AV_INPUT_BUFFER_PADDING_SIZE));
                need(codec->extradata != nullptr);
                std::memcpy(codec->extradata, setup->body.at, setup->body.size);
                codec->extradata_size = int(setup->body.size);
                codec->thread_count = 4;
                codec->err_recognition = AV_EF_EXPLODE;
                codec->max_pixels = 8192ll * 8192;
                ok(avcodec_open2(codec.get(), decoder, nullptr));
                active = setup;
            }
            const auto data = payload(found->second);
            need(!data.empty() && data.size() < INT32_MAX / 2);
            ok(av_new_packet(packet.get(), int(data.size())));
            std::memcpy(packet->data, data.data(), data.size());
            packet->flags |= AV_PKT_FLAG_KEY;
            const int code = avcodec_send_packet(codec.get(), packet.get());
            av_packet_unref(packet.get());
            ok(code);
            ++sent;
            receive(false);
        }
        finish();
        need(given == ids.size());
    }

    /** Planes of the whole picture, put together before any colour is made so tiles leave no seam. */
    Picture planes(const Item& item, uint32_t id) const {
        auto* size = find(item, "ispe"); need(size);
        int rows = 1, columns = 1;
        std::vector<uint32_t> tiles{id};
        if (item.type == "grid") {
            const auto data = payload(item);
            Reader r{{data.data(), data.size()}};
            need(r.number(1) == 0);
            const bool wide = r.number(1) & 1;
            rows = int(r.number(1)) + 1; columns = int(r.number(1)) + 1;
            need(r.number(wide ? 4 : 2) == size->width && r.number(wide ? 4 : 2) == size->height);
            tiles = item.tiles;
            need(tiles.size() == size_t(rows) * columns);
        }
        Picture whole;
        int tw = 0, th = 0;
        decode(tiles, [&](size_t i, const AVFrame& tile) {
            const auto format = AVPixelFormat(tile.format);
            const auto* kind = av_pix_fmt_desc_get(format);
            need(kind && !(kind->flags & (AV_PIX_FMT_FLAG_HWACCEL | AV_PIX_FMT_FLAG_BITSTREAM | AV_PIX_FMT_FLAG_PAL)));
            if (!whole) {
                tw = tile.width; th = tile.height;
                need(int64_t(tw) * columns <= 32768 && int64_t(th) * rows <= 32768 && int64_t(tw) * columns * th * rows <= 2ll * 8192 * 8192);
                need(uint32_t(tw) * columns >= size->width && uint32_t(th) * rows >= size->height);
                need(columns == 1 || !(tw & ((1 << kind->log2_chroma_w) - 1)));
                need(rows == 1 || !(th & ((1 << kind->log2_chroma_h) - 1)));
                whole.reset(av_frame_alloc()); need(bool(whole));
                whole->format = format; whole->width = tw * columns; whole->height = th * rows;
                ok(av_frame_get_buffer(whole.get(), 0));
                whole->colorspace = tile.colorspace; whole->color_range = tile.color_range;
            }
            need(tile.width == tw && tile.height == th && tile.format == whole->format);
            int step[4], first[4];
            av_image_fill_max_pixsteps(step, first, kind);
            for (int p = 0; p < 4 && tile.data[p]; ++p) {
                const bool chroma = p == 1 || p == 2;
                const int w = chroma ? AV_CEIL_RSHIFT(tw, kind->log2_chroma_w) : tw, h = chroma ? AV_CEIL_RSHIFT(th, kind->log2_chroma_h) : th;
                av_image_copy_plane(whole->data[p] + ptrdiff_t(h) * int(i / columns) * whole->linesize[p] + ptrdiff_t(w) * int(i % columns) * step[p],
                                    whole->linesize[p], tile.data[p], tile.linesize[p], w * step[p], h);
            }
        });
        need(bool(whole));
        return whole;
    }

    static cmsHPROFILE named(int primaries) {
        cmsCIExyY white{0.3127, 0.3290, 1};
        cmsCIExyYTRIPLE rgb;
        if (primaries == 12) rgb = {{0.680, 0.320, 1}, {0.265, 0.690, 1}, {0.150, 0.060, 1}};
        else if (primaries == 9) rgb = {{0.708, 0.292, 1}, {0.170, 0.797, 1}, {0.131, 0.046, 1}};
        else return nullptr;
        const double srgb[] = {2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045};
        cmsToneCurve* curve = cmsBuildParametricToneCurve(nullptr, 4, srgb);
        cmsToneCurve* all[] = {curve, curve, curve};
        auto profile = cmsCreateRGBProfile(&white, &rgb, all);
        cmsFreeToneCurve(curve);
        return profile;
    }

    struct Colour { Span icc; int primaries = 0, matrix = 0, full = -1; };
    Colour colour(const Item& item) const {
        Colour c;
        std::vector<size_t> list = item.properties;
        if (!item.tiles.empty()) if (auto tile = items.find(item.tiles[0]); tile != items.end())
            list.insert(list.end(), tile->second.properties.begin(), tile->second.properties.end());
        for (auto i : list) {
            auto& p = properties[i];
            if (p.type != "colr" || p.body.size < 4) continue;
            const std::string kind(reinterpret_cast<const char*>(p.body.at), 4);
            if ((kind == "prof" || kind == "rICC") && !c.icc.size && p.body.size <= 4 * 1024 * 1024) c.icc = {p.body.at + 4, p.body.size - 4};
            else if (kind == "nclx" && p.body.size >= 11 && c.full < 0) {
                Reader r{p.body, 4};
                c.primaries = int(r.number(2)); r.number(2); c.matrix = int(r.number(2)); c.full = p.body.at[10] >> 7;
            }
        }
        return c;
    }

    image::Frame upright(uint32_t id) const {
        const auto& item = items.at(id);
        auto* size = find(item, "ispe"); need(size);
        const auto c = colour(item);
        image::Frame out;
        {
            auto whole = planes(item, id);
            out.width = int(size->width); out.height = int(size->height);
            out.rgba.resize(size_t(out.width) * out.height * 4);
            std::unique_ptr<SwsContext, decltype(&sws_freeContext)> scaler(sws_getContext(out.width, out.height, AVPixelFormat(whole->format),
                out.width, out.height, AV_PIX_FMT_RGBA, SWS_BICUBIC | SWS_FULL_CHR_H_INT | SWS_FULL_CHR_H_INP | SWS_ACCURATE_RND, nullptr, nullptr, nullptr), sws_freeContext);
            need(bool(scaler));
            // The file's own description comes before the stream's; HEIF without either is full-range BT.601.
            const int matrix = c.matrix && c.matrix != 2 ? c.matrix : whole->colorspace != AVCOL_SPC_UNSPECIFIED ? int(whole->colorspace) : int(AVCOL_SPC_SMPTE170M);
            const int full = c.full >= 0 ? c.full : whole->color_range == AVCOL_RANGE_MPEG ? 0 : 1;
            const int* table = sws_getCoefficients(matrix);
            sws_setColorspaceDetails(scaler.get(), table, full, sws_getCoefficients(SWS_CS_DEFAULT), 1, 0, 1 << 16, 1 << 16);
            uint8_t* to[] = {out.rgba.data(), nullptr, nullptr, nullptr};
            const int stride[] = {out.width * 4, 0, 0, 0};
            need(sws_scale(scaler.get(), whole->data, whole->linesize, 0, out.height, to, stride) == out.height);
        }
        cmsHPROFILE from = c.icc.size ? cmsOpenProfileFromMem(c.icc.at, cmsUInt32Number(c.icc.size)) : named(c.primaries);
        if (from) {
            cmsHPROFILE to = cmsCreate_sRGBProfile();
            cmsHTRANSFORM change = to && cmsGetColorSpace(from) == cmsSigRgbData
                ? cmsCreateTransform(from, TYPE_RGBA_8, to, TYPE_RGBA_8, INTENT_RELATIVE_COLORIMETRIC, cmsFLAGS_COPY_ALPHA) : nullptr;
            if (change) {
                for (int y = 0; y < out.height; ++y) {
                    auto* row = out.rgba.data() + size_t(y) * out.width * 4;
                    cmsDoTransform(change, row, row, cmsUInt32Number(out.width));
                }
                cmsDeleteTransform(change);
            }
            if (to) cmsCloseProfile(to);
            cmsCloseProfile(from);
        }
        for (auto i : item.properties) {
            auto& p = properties[i];
            if (p.type == "clap") {
                need(p.width <= uint32_t(out.width) && p.height <= uint32_t(out.height));
                const int x = std::clamp(int(std::floor((out.width - double(p.width)) / 2 + p.x + .5)), 0, out.width - int(p.width));
                const int y = std::clamp(int(std::floor((out.height - double(p.height)) / 2 + p.y + .5)), 0, out.height - int(p.height));
                arrange(out, int(p.width), int(p.height), [=](int u, int v) { return std::pair{u + x, v + y}; });
            } else if (p.type == "imir") {
                const int w = out.width, h = out.height;
                if (p.axis) arrange(out, w, h, [=](int u, int v) { return std::pair{w - 1 - u, v}; });
                else arrange(out, w, h, [=](int u, int v) { return std::pair{u, h - 1 - v}; });
            } else if (p.type == "irot" && p.turn) { // anticlockwise
                const int w = out.width, h = out.height;
                if (p.turn == 1) arrange(out, h, w, [=](int u, int v) { return std::pair{w - 1 - v, u}; });
                else if (p.turn == 2) arrange(out, w, h, [=](int u, int v) { return std::pair{w - 1 - u, h - 1 - v}; });
                else arrange(out, h, w, [=](int u, int v) { return std::pair{v, h - 1 - u}; });
            }
        }
        return out;
    }
    template<class From> static void arrange(image::Frame& f, int w, int h, From from) {
        std::vector<uint8_t> next(size_t(w) * h * 4);
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            const auto [u, v] = from(x, y);
            std::memcpy(next.data() + (size_t(y) * w + x) * 4, f.rgba.data() + (size_t(v) * f.width + u) * 4, 4);
        }
        f.rgba.swap(next); f.width = w; f.height = h;
    }
    static void shrink(image::Frame& f, int w, int h) {
        if (w == f.width && h == f.height) return;
        std::vector<uint8_t> next(size_t(w) * h * 4);
        std::unique_ptr<SwsContext, decltype(&sws_freeContext)> scaler(sws_getContext(f.width, f.height, AV_PIX_FMT_RGBA, w, h, AV_PIX_FMT_RGBA,
            SWS_AREA | SWS_ACCURATE_RND, nullptr, nullptr, nullptr), sws_freeContext);
        need(bool(scaler));
        const uint8_t* source[] = {f.rgba.data(), nullptr, nullptr, nullptr}; const int pitch[] = {f.width * 4, 0, 0, 0};
        uint8_t* target[] = {next.data(), nullptr, nullptr, nullptr}; const int stride[] = {w * 4, 0, 0, 0};
        need(sws_scale(scaler.get(), source, pitch, 0, f.height, target, stride) == h);
        f.rgba.swap(next); f.width = w; f.height = h;
    }

    std::pair<int,int> extent(uint32_t id) const {
        auto found = items.find(id);
        need(found != items.end() && (found->second.type == "grid" || found->second.type == "hvc1" || found->second.type == "hev1"));
        auto* size = find(found->second, "ispe"); need(size);
        std::pair<int,int> e{size->width, size->height};
        for (auto i : found->second.properties) {
            if (properties[i].type == "clap") e = {properties[i].width, properties[i].height};
            else if (properties[i].type == "irot" && properties[i].turn & 1) std::swap(e.first, e.second);
        }
        return e;
    }
    double fov(uint32_t id) const {
        const auto& item = items.at(id);
        std::vector<size_t> list = item.properties;
        if (auto shared = group_properties.find(group); shared != group_properties.end()) list.insert(list.end(), shared->second.begin(), shared->second.end());
        const Property* lens = nullptr;
        bool turned = false;
        auto* size = find(item, "ispe");
        std::pair<uint32_t,uint32_t> crop{size->width, size->height};
        for (auto i : list) {
            auto& p = properties[i];
            if (p.camera) {
                if (!p.fx || (lens && (lens->fx != p.fx || lens->fy != p.fy))) return 0;
                lens = &p;
            } else if (p.type == "clap") { if (!p.centred) return 0; crop = {p.width, p.height}; }
            else if (p.type == "irot" && p.turn & 1) turned = true;
        }
        if (!lens) return 0;
        const double focal = turned ? (lens->fy ? lens->fy * size->height : lens->fx * size->width) : lens->fx * size->width;
        const double angle = 2 * std::atan((turned ? crop.second : crop.first) / (2 * focal)) * 180 / PI;
        return std::isfinite(angle) && angle > 0 && angle < 180 ? angle : 0;
    }

public:
    bool stereo = false;
    double disparity = 0, view = 0; // horizontal degrees, 0 when unknown

    Heif(const uint8_t* data, size_t size) : file{data, size} {
        const Box* meta = nullptr;
        const auto all = boxes(file);
        need(!all.empty() && all[0].type == "ftyp");
        meta = only(all, "meta");
        need(meta && meta->body.size <= 4 * 1024 * 1024);
        parse(meta->body);
        stereo = eyes.size() == 2;
        const auto first = extent(eyes[0]);
        for (auto eye : eyes) need(extent(eye) == first);
        if (stereo) {
            std::vector<size_t> list;
            if (auto shared = group_properties.find(group); shared != group_properties.end()) list = shared->second;
            const auto& own = items.at(eyes[0]).properties;
            list.insert(list.end(), own.begin(), own.end());
            for (auto i : list) if (properties[i].has_disparity) { disparity = properties[i].disparity; break; }
            const double left = fov(eyes[0]), right = fov(eyes[1]);
            if (left && right && std::abs(left - right) < .01) view = left;
        }
    }
    std::pair<int, int> eye() const { return extent(eyes[0]); }
    /** Both eyes side by side, or the left one alone, within an edge and an area. */
    image::Frame picture(bool both, uint32_t edge, uint32_t area) const {
        need(edge >= 64 && edge <= 16384 && area >= 4096 && area <= 8192u * 8192u);
        const auto [w, h] = extent(eyes[0]);
        const int count = both && stereo ? 2 : 1;
        need(int64_t(w) * h <= 2ll * 8192 * 8192);
        const double ratio = std::min({1., double(edge) / (int64_t(w) * count), double(edge) / h, std::sqrt(double(area) / count / w / h)});
        const int width = std::max(1, int(w * ratio)), height = std::max(1, int(h * ratio));
        image::Frame out;
        for (int eye = 0; eye < count; ++eye) {
            auto one = upright(eyes[eye]);
            need(one.width == w && one.height == h);
            shrink(one, width, height);
            if (count == 1) return one;
            if (!eye) { out.width = width * 2; out.height = height; out.rgba.resize(size_t(width) * 2 * height * 4); }
            for (int y = 0; y < height; ++y)
                std::memcpy(out.rgba.data() + (size_t(y) * 2 + eye) * width * 4, one.rgba.data() + size_t(y) * width * 4, size_t(width) * 4);
        }
        return out;
    }
};
}
