#include "pcvr_stereo.h"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <cstring>
#include <mutex>
extern "C" {
#include "libavutil/dovi_meta.h"
#include "libavutil/hwcontext.h"
#include "libavutil/hwcontext_d3d11va.h"
#include "libavutil/pixdesc.h"
}

namespace {
struct Library {
    decltype(&t3_api_version) version;
    decltype(&t3_open) open;
    decltype(&t3_stream) stream;
    decltype(&t3_tag) tag;
    decltype(&t3_chapter) chapter;
    decltype(&t3_read) read;
    decltype(&t3_seek) seek;
    decltype(&t3_send) send;
    decltype(&t3_receive) receive;
    decltype(&t3_release) release;
    decltype(&t3_flush) flush;
    decltype(&t3_close) close;
};

// Beside this extension: the same folder in the project and in an exported player.
const Library *library() {
    static Library table{};
    static bool ready = false;
    static std::once_flag once;
    std::call_once(once, [] {
        HMODULE self = nullptr;
        wchar_t path[MAX_PATH * 4] = {};
        if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                reinterpret_cast<LPCWSTR>(&table), &self)) return;
        const DWORD count = GetModuleFileNameW(self, path, DWORD(std::size(path)));
        if (!count || count >= std::size(path)) return;
        std::wstring file(path, count);
        file = file.substr(0, file.find_last_of(L"\\/") + 1) + L"Thru3D-Stereo.dll";
        HMODULE module = LoadLibraryExW(file.c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!module) return;
        const auto find = [module](auto &target, const char *name) {
            target = reinterpret_cast<std::remove_reference_t<decltype(target)>>(GetProcAddress(module, name));
            return target != nullptr;
        };
        ready = find(table.version, "t3_api_version") && table.version() == T3_API_VERSION &&
            find(table.open, "t3_open") && find(table.stream, "t3_stream") && find(table.tag, "t3_tag") &&
            find(table.chapter, "t3_chapter") && find(table.read, "t3_read") && find(table.seek, "t3_seek") &&
            find(table.send, "t3_send") && find(table.receive, "t3_receive") && find(table.release, "t3_release") &&
            find(table.flush, "t3_flush") && find(table.close, "t3_close");
    });
    return ready ? &table : nullptr;
}

int code(int result) {
    return result == T3_AGAIN ? AVERROR(EAGAIN) : result == T3_END ? AVERROR_EOF : result;
}

// A second layer in the parameter sets: the other eye, an alpha plane or a Dolby layer.
bool layered_hevc(const uint8_t *data, int size) {
    const auto layers = [](const uint8_t *nal, int length) { return length >= 4 && (((nal[2] & 3) << 4) | (nal[3] >> 4)); };
    if (!data || size < 23) return false;
    if (data[0] != 1) {
        for (int i = 0; i + 7 < size; ++i)
            if (!data[i] && !data[i + 1] && data[i + 2] == 1 && ((data[i + 3] >> 1) & 63) == 32) return layers(data + i + 3, size - i - 3);
        return false;
    }
    int at = 23;
    for (int array = 0; array < data[22] && at + 3 <= size; ++array) {
        const int type = data[at] & 63, count = data[at + 1] << 8 | data[at + 2];
        at += 3;
        for (int i = 0; i < count; ++i) {
            if (at + 2 > size) return false;
            const int length = data[at] << 8 | data[at + 1];
            at += 2;
            if (length > size - at) return false;
            if (type == 32 && layers(data + at, length)) return true;
            at += length;
        }
    }
    return false;
}

bool holds_mvc_header(const uint8_t *data, int size) {
    for (int i = 8; data && i + 4 <= size; ++i) if (!memcmp(data + i, "mvcC", 4)) return true;
    return false;
}

PcvrStereo *owner(AVFormatContext *context) { return static_cast<PcvrStereo *>(context->opaque); }

// FFmpeg matches the format it is handed by address, so the player needs no registration.
const AVInputFormat *demuxer() {
    static const AVInputFormat format = [] {
        AVInputFormat f{};
        f.name = "thru3d_stereo";
        f.long_name = "Thru3D two-view files";
        f.flags = AVFMT_NOFILE | AVFMT_NOBINSEARCH | AVFMT_NOGENSEARCH | AVFMT_NO_BYTE_SEEK | AVFMT_TS_DISCONT;
        f.read_header = [](AVFormatContext *c) { return owner(c)->read_header(c); };
        f.read_packet = [](AVFormatContext *c, AVPacket *p) { return owner(c)->read_packet(c, p); };
        f.read_seek = [](AVFormatContext *c, int stream, int64_t time, int flags) { return owner(c)->read_seek(stream, time, flags); };
        return f;
    }();
    return &format;
}
}

bool PcvrStereo::candidate(const AVFormatContext *context) {
    const bool transport = context->iformat && !strcmp(context->iformat->name, "mpegts");
    int whole = 0, dependent = 0;
    for (unsigned i = 0; i < context->nb_streams; ++i) {
        const AVStream *s = context->streams[i];
        const AVCodecParameters *par = s->codecpar;
        if (par->codec_type != AVMEDIA_TYPE_VIDEO || (s->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
        if (transport) {
            // The other eye travels on a second PID. Alone it never states a picture size.
            if (par->codec_id == AV_CODEC_ID_H264) ++(par->width > 0 ? whole : dependent);
            continue;
        }
        if (par->codec_id == AV_CODEC_ID_HEVC && layered_hevc(par->extradata, par->extradata_size)) return true;
        if (par->codec_id == AV_CODEC_ID_H264 && holds_mvc_header(par->extradata, par->extradata_size)) return true;
        size_t size = 0;
        const uint8_t *data = av_stream_get_side_data(s, AV_PKT_DATA_STEREO3D, &size);
        if (data && size >= sizeof(AVStereo3D) && reinterpret_cast<const AVStereo3D *>(data)->type == AV_STEREO3D_FRAMESEQUENCE)
            return true;
    }
    return whole && dependent;
}

std::unique_ptr<PcvrStereo> PcvrStereo::open(const Source &source, int request, int playlist, std::string &reason) {
    const Library *api = library();
    if (!api) { reason = "library"; return nullptr; }
    std::unique_ptr<PcvrStereo> found(new PcvrStereo);
    found->source = source;
    T3Open open{};
    open.size = sizeof(open);
    open.request = request == LEFT ? T3_FS3D_LEFT : request == RIGHT ? T3_FS3D_RIGHT : request == DISC ? T3_DISC :
        request == TITLE ? T3_DISC_2D : T3_AUTO;
    open.playlist = playlist;
    open.opaque = found.get();
    open.read = [](void *p, uint8_t *data, int size) {
        const Source &s = static_cast<PcvrStereo *>(p)->source;
        const int count = s.read(s.opaque, data, size);
        return count == AVERROR_EOF ? 0 : count == 0 ? AVERROR(EIO) : count;
    };
    open.seek = [](void *p, int64_t offset, int whence) {
        const Source &s = static_cast<PcvrStereo *>(p)->source;
        return s.seek(s.opaque, offset, whence);
    };
    open.cancelled = [](void *p) {
        const Source &s = static_cast<PcvrStereo *>(p)->source;
        return s.stopping(s.opaque);
    };
    char why[96] = {};
    found->session = api->open(&open, &found->info, why, sizeof(why));
    reason = why;
    if (!found->session) return nullptr;
    if ((!found->single() && (found->info.width <= 0 || found->info.height <= 0)) || found->info.width > 16384 || found->info.height > 16384) {
        reason = "size";
        return nullptr;
    }
    return found;
}

PcvrStereo::~PcvrStereo() {
    if (session) library()->close(session);
    av_frame_free(&staged);
    sws_freeContext(packer);
    av_buffer_unref(&frames);
    av_buffer_unref(&device);
}

const char *PcvrStereo::kind() const {
    return info.kind == T3_KIND_MVC ? "mvc" : info.kind == T3_KIND_MVHEVC ? "mvhevc" :
        single() ? "title" : "fs3d";
}

AVFormatContext *PcvrStereo::context() {
    AVFormatContext *result = avformat_alloc_context();
    if (!result) return nullptr;
    result->opaque = this;
    // Every stamp and parameter comes finished from the library.
    result->flags |= AVFMT_FLAG_NOFILLIN | AVFMT_FLAG_NOPARSE;
    result->correct_ts_overflow = 0;
    result->avoid_negative_ts = 0;
    // A failed open frees the context itself.
    return avformat_open_input(&result, "stereo", demuxer(), nullptr) < 0 ? nullptr : result;
}

int PcvrStereo::read_header(AVFormatContext *context) {
    const Library *api = library();
    const char *key, *value;
    for (int i = 0; !api->tag(session, -1, i, &key, &value); ++i) av_dict_set(&context->metadata, key, value, 0);
    for (int index = 0; index < info.streams; ++index) {
        T3Stream in;
        AVStream *out = avformat_new_stream(context, nullptr);
        if (!out) return AVERROR(ENOMEM);
        if (api->stream(session, index, &in)) return AVERROR_INVALIDDATA;
        AVCodecParameters *par = out->codecpar;
        const AVCodecDescriptor *codec = avcodec_descriptor_get_by_name(in.codec);
        par->codec_type = in.type == T3_VIDEO ? AVMEDIA_TYPE_VIDEO : in.type == T3_AUDIO ? AVMEDIA_TYPE_AUDIO :
            in.type == T3_SUBTITLE ? AVMEDIA_TYPE_SUBTITLE : AVMEDIA_TYPE_DATA;
        // The paired AVC codec has no number here. Nothing on this side decodes it.
        par->codec_id = codec ? codec->id : index == info.video ? AV_CODEC_ID_H264 : AV_CODEC_ID_NONE;
        par->codec_tag = in.tag;
        out->id = in.id;
        out->disposition = in.disposition;
        out->time_base = {in.tb_num, in.tb_den};
        out->pts_wrap_bits = 64;
        out->start_time = in.start;
        out->duration = in.duration;
        out->nb_frames = in.frames;
        par->bit_rate = in.bit_rate;
        par->profile = in.profile;
        par->level = in.level;
        par->bits_per_coded_sample = in.coded_bits;
        par->bits_per_raw_sample = in.raw_bits;
        if (in.extra_size > 0) {
            par->extradata = static_cast<uint8_t *>(av_mallocz(in.extra_size + AV_INPUT_BUFFER_PADDING_SIZE));
            if (!par->extradata) return AVERROR(ENOMEM);
            memcpy(par->extradata, in.extra, in.extra_size);
            par->extradata_size = in.extra_size;
        }
        if (in.type == T3_VIDEO) {
            par->format = av_get_pix_fmt(in.format);
            par->width = index == info.video ? info.width : in.width;
            par->height = index == info.video ? info.height : in.height;
            out->sample_aspect_ratio = par->sample_aspect_ratio = {in.sar_num, in.sar_den ? in.sar_den : 1};
            par->color_range = AVColorRange(in.range);
            par->color_primaries = AVColorPrimaries(in.primaries);
            par->color_trc = AVColorTransferCharacteristic(in.transfer);
            par->color_space = AVColorSpace(in.matrix);
            par->chroma_location = AVChromaLocation(in.chroma);
            const AVRational rate = index == info.video ? AVRational{info.fps_num, info.fps_den} : AVRational{in.fps_num, in.fps_den};
            if (rate.num > 0 && rate.den > 0) out->avg_frame_rate = out->r_frame_rate = rate;
        } else if (in.type == T3_AUDIO) {
            par->format = av_get_sample_fmt(in.format);
            par->sample_rate = in.rate;
            par->block_align = in.block_align;
            par->frame_size = in.frame_size;
            par->initial_padding = in.initial_padding;
            par->trailing_padding = in.trailing_padding;
            par->seek_preroll = in.seek_preroll;
            if (!in.layout[0] || av_channel_layout_from_string(&par->ch_layout, in.layout) < 0 || par->ch_layout.nb_channels != in.channels) {
                av_channel_layout_uninit(&par->ch_layout);
                av_channel_layout_default(&par->ch_layout, in.channels);
            }
        }
        for (int i = 0; !api->tag(session, index, i, &key, &value); ++i) av_dict_set(&out->metadata, key, value, 0);
    }
    if (info.video < 0 || info.video >= int(context->nb_streams)) return AVERROR_INVALIDDATA;
    context->start_time = info.start;
    if (info.duration > 0) context->duration = info.duration;
    return 0;
}

int PcvrStereo::read_packet(AVFormatContext *context, AVPacket *packet) {
    T3Packet in;
    do {
        const int result = library()->read(session, &in);
        if (result < 0) return code(result);
    } while (in.stream < 0 || in.stream >= int(context->nb_streams) || context->streams[in.stream]->discard >= AVDISCARD_ALL);
    int result = av_new_packet(packet, in.size);
    if (result < 0) return result;
    memcpy(packet->data, in.data, in.size);
    packet->stream_index = in.stream;
    packet->pts = in.pts;
    packet->dts = in.dts;
    packet->duration = in.duration;
    packet->pos = in.position;
    packet->flags = (in.flags & T3_PACKET_KEY ? AV_PKT_FLAG_KEY : 0) | (in.flags & T3_PACKET_CORRUPT ? AV_PKT_FLAG_CORRUPT : 0);
    const auto attach = [packet](AVPacketSideDataType type, const uint8_t *data, int size) {
        if (size <= 0) return true;
        uint8_t *target = av_packet_new_side_data(packet, type, size);
        if (target) memcpy(target, data, size);
        return target != nullptr;
    };
    if (attach(AV_PKT_DATA_STRINGS_METADATA, in.note, in.note_size) && attach(AV_PKT_DATA_SKIP_SAMPLES, in.skip, in.skip_size)) return 0;
    av_packet_unref(packet);
    return AVERROR(ENOMEM);
}

int PcvrStereo::read_seek(int stream, int64_t time, int flags) {
    return library()->seek(session, stream, time, flags & AVSEEK_FLAG_BACKWARD);
}

AVCodecContext *PcvrStereo::placeholder(const AVStream *stream) const {
    AVCodecContext *context = avcodec_alloc_context3(nullptr);
    if (!context) return nullptr;
    context->pkt_timebase = stream->time_base;
    context->width = info.width;
    context->height = info.height;
    context->color_range = stream->codecpar->color_range;
    context->color_primaries = stream->codecpar->color_primaries;
    context->color_trc = stream->codecpar->color_trc;
    context->colorspace = stream->codecpar->color_space;
    return context;
}

int PcvrStereo::send(const AVPacket *packet) {
    if (!packet) return code(library()->send(session, nullptr));
    T3Packet out{};
    size_t size = 0;
    out.stream = packet->stream_index;
    out.size = packet->size;
    out.data = packet->data;
    out.flags = (packet->flags & AV_PKT_FLAG_KEY ? T3_PACKET_KEY : 0) | (packet->flags & AV_PKT_FLAG_CORRUPT ? T3_PACKET_CORRUPT : 0);
    out.pts = packet->pts;
    out.dts = packet->dts;
    out.duration = packet->duration;
    out.position = packet->pos;
    out.note = av_packet_get_side_data(packet, AV_PKT_DATA_STRINGS_METADATA, &size);
    out.note_size = int(size);
    return code(library()->send(session, &out));
}

// The values in this FFmpeg's own form, for the drawing that already knows what to do with them.
bool PcvrStereo::attach(AVFrame *frame, const T3Dolby &in) {
    size_t size = 0;
    AVDOVIMetadata *data = av_dovi_metadata_alloc(&size);
    AVBufferRef *owner = data ? av_buffer_create(reinterpret_cast<uint8_t *>(data), size, nullptr, nullptr, 0) : nullptr;
    if (!owner) av_free(data);
    if (!owner || !av_frame_new_side_data_from_buf(frame, AV_FRAME_DATA_DOVI_METADATA, owner)) {
        av_buffer_unref(&owner);
        return false;
    }
    AVDOVIRpuDataHeader *header = av_dovi_get_header(data);
    header->vdr_rpu_profile = uint8_t(in.profile);
    header->bl_video_full_range_flag = uint8_t(in.full_range);
    header->bl_bit_depth = uint8_t(in.depth);
    header->coef_log2_denom = uint8_t(in.denominator);
    AVDOVIDataMapping *mapping = av_dovi_get_mapping(data);
    for (int c = 0; c < 3; ++c) {
        AVDOVIReshapingCurve &out = mapping->curves[c];
        const auto &curve = in.curve[c];
        out.num_pivots = uint8_t(curve.pivots);
        for (int i = 0; i < 9; ++i) out.pivots[i] = uint16_t(curve.pivot[i]);
        for (int i = 0; i < 8; ++i) {
            out.mapping_idc[i] = curve.mixed[i] ? AV_DOVI_MAPPING_MMR : AV_DOVI_MAPPING_POLYNOMIAL;
            out.poly_order[i] = out.mmr_order[i] = uint8_t(curve.order[i]);
            out.mmr_constant[i] = curve.constant[i];
            for (int j = 0; j < 3; ++j) out.poly_coef[i][j] = curve.factor[i][0][j];
            memcpy(out.mmr_coef[i], curve.factor[i], sizeof(out.mmr_coef[i]));
        }
    }
    AVDOVIColorMetadata *color = av_dovi_get_color(data);
    for (int i = 0; i < 9; ++i) {
        color->ycc_to_rgb_matrix[i] = {in.matrix[i][0], in.matrix[i][1]};
        color->rgb_to_lms_matrix[i] = {in.lms[i][0], in.lms[i][1]};
        if (i < 3) color->ycc_to_rgb_offset[i] = {in.offset[i][0], in.offset[i][1]};
    }
    return true;
}

int PcvrStereo::receive(AVFrame *frame) {
    T3Picture in{};
    const int result = library()->receive(session, &in);
    if (result < 0) return code(result);
    av_frame_unref(frame);
    // One reference keeps every plane: the library counts its own underneath.
    frame->buf[0] = av_buffer_create(in.data[0], 1, [](void *handle, uint8_t *) { library()->release(handle); }, in.handle, AV_BUFFER_FLAG_READONLY);
    if (!frame->buf[0]) {
        library()->release(in.handle);
        return AVERROR(ENOMEM);
    }
    for (int i = 0; i < 4; ++i) {
        frame->data[i] = in.data[i];
        frame->linesize[i] = in.stride[i];
    }
    frame->format = av_get_pix_fmt(in.format);
    frame->width = in.width;
    frame->height = in.height;
    frame->pts = frame->best_effort_timestamp = in.pts;
    frame->pkt_dts = in.dts;
    frame->duration = in.duration;
    if (in.key) frame->flags |= AV_FRAME_FLAG_KEY;
    frame->color_range = AVColorRange(in.range);
    frame->color_primaries = AVColorPrimaries(in.primaries);
    frame->color_trc = AVColorTransferCharacteristic(in.transfer);
    frame->colorspace = AVColorSpace(in.matrix);
    frame->chroma_location = AVChromaLocation(in.chroma);
    if (in.dolby && in.dolby->depth >= 8 && in.dolby->depth <= 16 && in.dolby->denominator < 63) attach(frame, *in.dolby);
    return frame->format == AV_PIX_FMT_NONE ? AVERROR_INVALIDDATA : 0;
}

void PcvrStereo::flush() { library()->flush(session); }

bool PcvrStereo::surfaces(int width, int height, AVPixelFormat format) {
    if (frames) {
        const auto *have = reinterpret_cast<const AVHWFramesContext *>(frames->data);
        if (have->width == width && have->height == height && have->sw_format == format) return true;
        av_buffer_unref(&frames);
    }
    if (!device && av_hwdevice_ctx_create(&device, AV_HWDEVICE_TYPE_D3D11VA, nullptr, nullptr, 0) < 0) return false;
    frames = av_hwframe_ctx_alloc(device);
    if (!frames) return false;
    auto *want = reinterpret_cast<AVHWFramesContext *>(frames->data);
    want->format = AV_PIX_FMT_D3D11;
    want->sw_format = format;
    want->width = width;
    want->height = height;
    // The video processor that turns decoded surfaces into RGBA reads these the same way.
    static_cast<AVD3D11VAFramesContext *>(want->hwctx)->BindFlags = D3D11_BIND_DECODER;
    if (av_hwframe_ctx_init(frames) >= 0) return true;
    av_buffer_unref(&frames);
    return false;
}

void PcvrStereo::upload(AVFrame *frame) {
    const auto format = AVPixelFormat(frame->format);
    const AVPixelFormat packed = format == AV_PIX_FMT_YUV420P || format == AV_PIX_FMT_YUVJ420P ? AV_PIX_FMT_NV12 :
        format == AV_PIX_FMT_YUV420P10 ? AV_PIX_FMT_P010 : AV_PIX_FMT_NONE;
    if (refused || packed == AV_PIX_FMT_NONE || (frame->width & 1) || (frame->height & 1)) return;
    AVFrame *surface = nullptr;
    const auto give_up = [&] { refused = true; av_frame_free(&surface); };
    if (!surfaces(frame->width, frame->height, packed)) return give_up();
    if (!staged || staged->width != frame->width || staged->height != frame->height || staged->format != packed) {
        av_frame_free(&staged);
        staged = av_frame_alloc();
        if (!staged) return give_up();
        staged->format = packed;
        staged->width = frame->width;
        staged->height = frame->height;
        if (av_frame_get_buffer(staged, 0) < 0) return give_up();
    }
    // Same samples, chroma interleaved. No scaling, matrix or range is involved.
    const AVPixelFormat from = format == AV_PIX_FMT_YUVJ420P ? AV_PIX_FMT_YUV420P : format;
    packer = sws_getCachedContext(packer, frame->width, frame->height, from, frame->width, frame->height, packed,
        SWS_POINT, nullptr, nullptr, nullptr);
    if (!packer || sws_scale(packer, frame->data, frame->linesize, 0, frame->height, staged->data, staged->linesize) != frame->height)
        return give_up();
    surface = av_frame_alloc();
    if (!surface || av_hwframe_get_buffer(frames, surface, 0) < 0 || av_hwframe_transfer_data(surface, staged, 0) < 0) return give_up();
    if (av_frame_copy_props(surface, frame) < 0) return give_up();
    surface->crop_left = surface->crop_top = surface->crop_right = surface->crop_bottom = 0;
    av_frame_unref(frame);
    av_frame_move_ref(frame, surface);
    av_frame_free(&surface);
}
