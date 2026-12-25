/* Thru3D-Stereo.dll: two coded views to one full side-by-side picture.
 *
 * The containers and the MVC decoder are the headset's own adapters
 * (native/mpv/mvc, native/mpv/spatial), compiled into a small private FFmpeg.
 * The player loads this library only for a file that already looked like one of
 * these, and returns to its ordinary route on any failure. LGPL-2.1-or-later. */
#define T3_BUILD 1
#include "stereo_api.h"
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libavcodec/avcodec.h>
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavformat/avformat.h>
#include <libavutil/avstring.h>
#include <libavutil/channel_layout.h>
#include <libavutil/dovi_meta.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libavutil/stereo3d.h>
#include "quest_spatial_video.h"
#include "fs3d_scan.h"

#ifndef T3_REVISION
#define T3_REVISION "development"
#endif
#define IO_BLOCK (64 * 1024)

/* libavformat/bd_mvc.c, compiled into this library. */
extern __thread AVIOContext *thru3d_title_io;
int avformat_thru3d_bd_titles_v2(const char *, int, int *, int *, int64_t *, int *, int *, char *, int,
                                 int (*)(void *), void *);
int avformat_thru3d_bd_reason(char *, int);
/* libavcodec/h264_mvc.c takes this at open. */
extern int thru3d_mvc_threads;

struct T3Stereo {
    T3Open io;
    AVIOContext *pb;
    AVFormatContext *format;
    AVPacket *packet, *input;
    int kind, video;
    /* decoder side */
    AVCodecContext *codec;
    AVFrame *frame;
    struct quest_spatial_pair pair;
    AVFilterGraph *graph;
    AVFilterContext *source, *sink;
    double fs_start;
    AVRational fs_rate;
    int fs_right, errors, pictures;
    int has_dolby;
    T3Dolby dolby;
};

static int from_disc(const T3Stereo *s) { return s->io.request == T3_DISC || s->io.request == T3_DISC_2D; }

static int log_level;
static void shown(void *a, int level, const char *format, va_list args)
{
    if (level <= log_level) vfprintf(stderr, format, args);
}

static void configure_log(void)
{
    const char *wanted = getenv("THRU3D_STEREO_LOG");
    if (wanted) { log_level = FFMAX(atoi(wanted), AV_LOG_WARNING); av_log_set_callback(shown); }
    else av_log_set_level(AV_LOG_QUIET);
}

static int io_read(void *opaque, uint8_t *data, int size)
{
    T3Stereo *s = opaque;
    int count = s->io.read(s->io.opaque, data, size);
    return count > 0 ? count : count == 0 ? AVERROR_EOF : AVERROR(EIO);
}

static int64_t io_seek(void *opaque, int64_t offset, int whence)
{
    T3Stereo *s = opaque;
    int64_t at = s->io.seek(s->io.opaque, offset, whence & AVSEEK_SIZE ? 65536 : whence & 3);
    return at < 0 ? AVERROR(EIO) : at;
}

static int io_cancelled(void *opaque)
{
    T3Stereo *s = opaque;
    return s->io.cancelled && s->io.cancelled(s->io.opaque);
}

static int fail(char *reason, int capacity, const char *text, int code)
{
    if (reason && capacity > 0) {
        if (code) snprintf(reason, capacity, "%s:%d", text, code);
        else snprintf(reason, capacity, "%s", text);
    }
    return code ? code : AVERROR_INVALIDDATA;
}

static T3Stereo *create(const T3Open *request)
{
    T3Stereo *s;
    uint8_t *buffer;
    if (!request || request->size != (int)sizeof(*request) || !request->read || !request->seek) return NULL;
    configure_log();
    s = av_mallocz(sizeof(*s));
    if (!s) return NULL;
    s->io = *request;
    s->video = -1;
    s->packet = av_packet_alloc(); s->input = av_packet_alloc(); s->frame = av_frame_alloc();
    buffer = av_malloc(IO_BLOCK);
    if (buffer) s->pb = avio_alloc_context(buffer, IO_BLOCK, 0, s, io_read, NULL, io_seek);
    if (!s->pb) av_free(buffer);
    if (!s->pb || !s->packet || !s->input || !s->frame) { t3_close(s); return NULL; }
    s->pb->seekable = AVIO_SEEKABLE_NORMAL;
    return s;
}

/* One frame grid for the whole file, as native/mpv/fs3d_probe.h measures it. */
static int measure_grid(T3Stereo *s, int request)
{
    AVStream *st = s->format->streams[s->video];
    AVCodecParameters *par = st->codecpar;
    const int hevc = par->codec_id == AV_CODEC_ID_HEVC;
    const int nal = thru_fs3d_nal_length(par->extradata, FFMAX(par->extradata_size, 0), hevc);
    struct { int64_t pts; ThruFs3dSei sei; } seen[40];
    int count = 0, tagged = 0, right = 0, container = 0;
    int64_t first = INT64_MAX;
    AVRational rate = {0, 1};
    const AVPacketSideData *sd = av_packet_side_data_get(par->coded_side_data, par->nb_coded_side_data, AV_PKT_DATA_STEREO3D);
    if (sd && sd->size >= sizeof(AVStereo3D)) {
        const AVStereo3D *stereo = (const AVStereo3D *)sd->data;
        container = stereo->type == AV_STEREO3D_FRAMESEQUENCE;
        right = container && (stereo->flags & AV_STEREO3D_FLAG_INVERT);
    }
    if (par->codec_id != AV_CODEC_ID_H264 && !hevc) return -1;
    if (par->width < 2 || par->width & 1 || par->width > 1920 || par->height < 2 || par->height > 1088) return -2;
    while (count < 40) {
        if (av_read_frame(s->format, s->packet) < 0) break;
        if (s->packet->stream_index == s->video && s->packet->pts != AV_NOPTS_VALUE && !(s->packet->flags & AV_PKT_FLAG_DISCARD)) {
            seen[count].pts = s->packet->pts;
            thru_fs3d_packet_sei(s->packet->data, s->packet->size, hevc, nal, &seen[count].sei);
            tagged |= seen[count].sei.present && !seen[count].sei.cancelled && seen[count].sei.type == 5;
            first = FFMIN(first, seen[count].pts);
            count++;
        }
        av_packet_unref(s->packet);
    }
    if (count < 4) return -3;
    /* Declared rate, confirmed by the spacing of the first pictures. */
    double steps[40]; int used = 0;
    for (int i = 0; i < count; i++) {
        int64_t next = INT64_MAX;
        for (int j = 0; j < count; j++) if (seen[j].pts > seen[i].pts) next = FFMIN(next, seen[j].pts);
        if (next != INT64_MAX) steps[used++] = (next - seen[i].pts) * av_q2d(st->time_base);
    }
    for (int i = 1; i < used; i++)
        for (int j = i; j > 0 && steps[j] < steps[j - 1]; j--) FFSWAP(double, steps[j], steps[j - 1]);
    double period = used ? steps[used / 2] : 0;
    AVRational offers[2] = {st->avg_frame_rate, st->r_frame_rate};
    for (int i = 0; i < 2 && !rate.num; i++)
        if (offers[i].num > 0 && offers[i].den > 0 && fabs(period * av_q2d(offers[i]) - 1) < 0.03) rate = offers[i];
    if (!rate.num || av_q2d(rate) < 10 || av_q2d(rate) > 240) return -4;
    if (request == T3_AUTO && !tagged && !container) return -5;
    s->fs_start = first * av_q2d(st->time_base);
    s->fs_rate = rate;
    if (tagged) {
        int even = 0, odd = 0, meaning = 0;
        for (int i = 0; i < count; i++) {
            const ThruFs3dSei *sei = &seen[i].sei;
            if (!sei->present || sei->cancelled || sei->type != 5) continue;
            long long index = llrint((seen[i].pts * av_q2d(st->time_base) - s->fs_start) * av_q2d(rate));
            if (((index & 1) == 0) == (sei->frame0 != 0)) even++; else odd++;
            if (sei->interpretation == 1 || sei->interpretation == 2) meaning = sei->interpretation;
        }
        right = even >= odd ? meaning == 2 : meaning != 2;
    }
    s->fs_right = request == T3_FS3D_RIGHT ? 1 : request == T3_FS3D_LEFT ? 0 : !!right;
    /* The viewer or the file name asked for pairing without naming an order: believe the file. */
    if (request == T3_FS3D_LEFT && (tagged || container)) s->fs_right = !!right;
    return av_seek_frame(s->format, s->video, first, AVSEEK_FLAG_BACKWARD) < 0 ? -6 : 0;
}

static int spatial(const AVCodecParameters *par)
{
    const AVPacketSideData *sd;
    if (quest_spatial_candidate(par)) return 1;
    /* A Dolby Vision record on its own says nothing about the views: profile 7 carries an
       enhancement layer, profiles 8 and 20 may still be a stereo pair. */
    sd = av_packet_side_data_get(par->coded_side_data, par->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF);
    if (!sd || par->codec_id != AV_CODEC_ID_HEVC || !quest_spatial_multilayer(par->extradata, par->extradata_size)) return 0;
    const AVDOVIDecoderConfigurationRecord *dovi = (const AVDOVIDecoderConfigurationRecord *)sd->data;
    return !dovi->el_present_flag && (dovi->dv_profile == 20 || dovi->dv_profile == 8);
}

static int open_decoder(T3Stereo *s)
{
    AVStream *st = s->format->streams[s->video];
    const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
    AVDictionary *options = NULL;
    int ret;
    if (!codec) return AVERROR_DECODER_NOT_FOUND;
    s->codec = avcodec_alloc_context3(codec);
    if (!s->codec) return AVERROR(ENOMEM);
    if ((ret = avcodec_parameters_to_context(s->codec, st->codecpar)) < 0) return ret;
    s->codec->pkt_timebase = st->time_base;
    s->codec->thread_count = s->io.threads > 0 ? s->io.threads : 0;
    thru3d_mvc_threads = s->io.threads > 0 ? s->io.threads : av_clip(av_cpu_count(), 4, 8);
    if (s->kind == T3_KIND_MVHEVC) av_dict_set(&options, "view_ids", "-1", 0);
    ret = avcodec_open2(s->codec, codec, &options);
    av_dict_free(&options);
    return ret;
}

static int probe_format(T3Stereo *s, const AVInputFormat **format, const char **name)
{
    AVProbeData probe = {.filename = ""};
    int have = 0;
    *format = NULL;
    if (from_disc(s)) { *name = "bd_mvc"; *format = av_find_input_format("bd_mvc"); return *format ? 0 : -1; }
    probe.buf = av_mallocz(IO_BLOCK + AVPROBE_PADDING_SIZE);
    if (!probe.buf) return AVERROR(ENOMEM);
    while (have < IO_BLOCK) {
        int count = avio_read(s->pb, probe.buf + have, IO_BLOCK - have);
        if (count <= 0) break;
        have += count;
    }
    probe.buf_size = have;
    const AVInputFormat *found = av_probe_input_format(&probe, 1);
    av_free(probe.buf);
    if (avio_seek(s->pb, 0, SEEK_SET) < 0) return AVERROR(EIO);
    if (!found) return AVERROR_INVALIDDATA;
    if (av_match_name("mpegts", found->name)) {
        /* Pairing two PIDs needs its own demuxer; anything else in a stream stays stock. */
        *name = "mpegts";
        *format = s->io.request == T3_AUTO ? av_find_input_format("thru3d_ts_mvc") : found;
    } else if (av_match_name("matroska", found->name)) { *name = "matroska"; *format = found; }
    else if (av_match_name("mov", found->name)) { *name = "mov"; *format = found; }
    return *format ? 0 : AVERROR_INVALIDDATA;
}

int t3_api_version(void) { return T3_API_VERSION; }
const char *t3_build(void) { return T3_REVISION; }

T3Stereo *t3_open(const T3Open *request, T3Info *info, char *reason, int capacity)
{
    const AVInputFormat *format;
    const char *name = "";
    AVDictionary *options = NULL;
    int ret, videos = 0;
    T3Stereo *s = create(request);
    if (reason && capacity) reason[0] = 0;
    if (!s) { fail(reason, capacity, "request", 0); return NULL; }
    if ((ret = probe_format(s, &format, &name)) < 0) { fail(reason, capacity, "container", ret); goto refuse; }
    s->format = avformat_alloc_context();
    if (!s->format) goto refuse;
    s->format->pb = s->pb;
    s->format->flags |= AVFMT_FLAG_CUSTOM_IO;
    s->format->interrupt_callback = (AVIOInterruptCB){io_cancelled, s};
    /* The pairing demuxers straighten the clock themselves and are not read from the start here: opened
       at a remembered place, everything a minute before it would be taken for a wrapped clock. */
    const int paired = from_disc(s) || !strcmp(format->name, "thru3d_ts_mvc");
    if (paired) s->format->correct_ts_overflow = 0;
    if (from_disc(s)) {
        av_dict_set_int(&options, "playlist", s->io.playlist < 0 ? -1 : s->io.playlist, 0);
        av_dict_set_int(&options, "flat", s->io.request == T3_DISC_2D, 0);
        /* Dolby Vision's second layer. The player joins the two (pcvr_fel.h). */
        av_dict_set_int(&options, "export_fel", s->io.request == T3_DISC_2D, 0);
    }
    ret = avformat_open_input(&s->format, NULL, format, &options);
    av_dict_free(&options);
    if (ret < 0) {
        char why[64] = "";
        if (from_disc(s)) avformat_thru3d_bd_reason(why, sizeof(why));
        fail(reason, capacity, why[0] ? why : "open", ret);
        goto refuse;
    }
    if (!paired && (ret = avformat_find_stream_info(s->format, NULL)) < 0) { fail(reason, capacity, "streams", ret); goto refuse; }
    for (unsigned i = 0; i < s->format->nb_streams; i++) {
        AVStream *st = s->format->streams[i];
        if (st->codecpar->codec_type != AVMEDIA_TYPE_VIDEO || st->disposition & AV_DISPOSITION_ATTACHED_PIC) continue;
        if (from_disc(s) && st->id == 0x1015) continue; /* the second layer */
        if (s->video < 0) s->video = i;
        videos++;
    }
    if (s->video < 0 || videos != 1) { fail(reason, capacity, "video_tracks", 0); goto refuse; }
    AVStream *st = s->format->streams[s->video];
    AVCodecParameters *par = st->codecpar;
    int width = par->width;
    AVRational rate = st->avg_frame_rate.num ? st->avg_frame_rate : st->r_frame_rate;
    if (par->codec_id == AV_CODEC_ID_H264_MVC) s->kind = T3_KIND_MVC;
    else if (s->io.request == T3_AUTO && spatial(par)) {
        s->kind = T3_KIND_MVHEVC;
        width *= 2;
    } else if (!from_disc(s)) {
        if ((ret = measure_grid(s, s->io.request)) < 0) { fail(reason, capacity, "not_stereo", ret); goto refuse; }
        s->kind = T3_KIND_FS3D;
        width *= 2;
        rate = av_mul_q(s->fs_rate, (AVRational){1, 2});
    } else {
        s->kind = T3_KIND_TITLE;
        if (!rate.num) rate = par->framerate;
    }
    if (s->kind != T3_KIND_TITLE && (ret = open_decoder(s)) < 0) { fail(reason, capacity, "decoder", ret); goto refuse; }
    if (info) {
        memset(info, 0, sizeof(*info));
        info->kind = s->kind; info->streams = s->format->nb_streams; info->video = s->video;
        info->width = width; info->height = par->height;
        info->fps_num = rate.num; info->fps_den = rate.den;
        info->start = s->format->start_time == AV_NOPTS_VALUE ? 0 : s->format->start_time;
        info->duration = s->format->duration == AV_NOPTS_VALUE ? 0 : s->format->duration;
        info->seekable = 1;
        const AVPacketSideData *sd = av_packet_side_data_get(par->coded_side_data, par->nb_coded_side_data, AV_PKT_DATA_STEREO3D);
        if (s->kind == T3_KIND_MVHEVC && sd && sd->size >= sizeof(AVStereo3D)) {
            const AVStereo3D *stereo = (const AVStereo3D *)sd->data;
            const AVRational fov = stereo->horizontal_field_of_view, shift = stereo->horizontal_disparity_adjustment;
            info->baseline_um = FFMIN(stereo->baseline, INT_MAX);
            if (fov.den > 0 && fov.num > 0 && av_q2d(fov) < 180) info->fov_millidegrees = lrint(av_q2d(fov) * 1000);
            info->has_disparity = shift.den > 0 && fabs(av_q2d(shift)) <= 1;
            if (info->has_disparity) info->disparity_ppm = lrint(av_q2d(shift) * 1e6);
        }
        snprintf(info->container, sizeof(info->container), "%s", name);
    }
    return s;
refuse:
    t3_close(s);
    return NULL;
}

int t3_stream(T3Stereo *s, int index, T3Stream *out)
{
    if (!s || index < 0 || (unsigned)index >= s->format->nb_streams) return -1;
    AVStream *st = s->format->streams[index];
    AVCodecParameters *par = st->codecpar;
    AVRational rate = st->avg_frame_rate.num ? st->avg_frame_rate : st->r_frame_rate;
    memset(out, 0, sizeof(*out));
    out->type = par->codec_type == AVMEDIA_TYPE_VIDEO ? T3_VIDEO : par->codec_type == AVMEDIA_TYPE_AUDIO ? T3_AUDIO :
                par->codec_type == AVMEDIA_TYPE_SUBTITLE ? T3_SUBTITLE : T3_OTHER;
    out->id = st->id; out->disposition = st->disposition;
    snprintf(out->codec, sizeof(out->codec), "%s", avcodec_get_name(par->codec_id));
    const char *format = out->type == T3_AUDIO ? av_get_sample_fmt_name(par->format) :
                         out->type == T3_VIDEO ? av_get_pix_fmt_name(par->format) : NULL;
    snprintf(out->format, sizeof(out->format), "%s", format ? format : "");
    out->tb_num = st->time_base.num; out->tb_den = st->time_base.den;
    out->start = st->start_time; out->duration = st->duration; out->frames = st->nb_frames;
    out->bit_rate = par->bit_rate; out->tag = par->codec_tag;
    out->extra = par->extradata; out->extra_size = par->extradata_size;
    out->profile = par->profile; out->level = par->level;
    out->coded_bits = par->bits_per_coded_sample; out->raw_bits = par->bits_per_raw_sample;
    out->width = par->width; out->height = par->height;
    out->sar_num = par->sample_aspect_ratio.num; out->sar_den = par->sample_aspect_ratio.den;
    out->fps_num = rate.num; out->fps_den = rate.den;
    out->range = par->color_range; out->primaries = par->color_primaries; out->transfer = par->color_trc;
    out->matrix = par->color_space; out->chroma = par->chroma_location;
    out->rate = par->sample_rate; out->channels = par->ch_layout.nb_channels; out->block_align = par->block_align;
    out->frame_size = par->frame_size; out->initial_padding = par->initial_padding;
    out->trailing_padding = par->trailing_padding; out->seek_preroll = par->seek_preroll;
    if (out->channels > 0 && av_channel_layout_describe(&par->ch_layout, out->layout, sizeof(out->layout)) < 0) out->layout[0] = 0;
    return 0;
}

int t3_tag(T3Stereo *s, int stream, int i, const char **key, const char **value)
{
    if (!s || i < 0 || stream >= (int)s->format->nb_streams) return -1;
    const AVDictionary *tags = stream < 0 ? s->format->metadata : s->format->streams[stream]->metadata;
    const AVDictionaryEntry *entry = NULL;
    while ((entry = av_dict_iterate(tags, entry)) && i--) {}
    if (!entry) return -1;
    *key = entry->key; *value = entry->value;
    return 0;
}

int t3_chapter(T3Stereo *s, int i, int64_t *start, int64_t *end, const char **title)
{
    if (!s || i < 0 || (unsigned)i >= s->format->nb_chapters) return -1;
    AVChapter *chapter = s->format->chapters[i];
    const AVDictionaryEntry *entry = av_dict_get(chapter->metadata, "title", NULL, 0);
    *start = av_rescale_q(chapter->start, chapter->time_base, AV_TIME_BASE_Q);
    *end = av_rescale_q(chapter->end, chapter->time_base, AV_TIME_BASE_Q);
    *title = entry ? entry->value : "";
    return 0;
}

/* A source that failed for a moment leaves its mark on every context above it. */
static void forget_errors(T3Stereo *s)
{
    AVIOContext *each[] = {s->pb, s->format->pb};
    for (int i = 0; i < 2; i++) if (each[i]) each[i]->error = each[i]->eof_reached = 0;
}

int t3_read(T3Stereo *s, T3Packet *out)
{
    size_t size = 0;
    av_packet_unref(s->packet);
    int ret = av_read_frame(s->format, s->packet);
    if (ret == AVERROR_EOF) return T3_END;
    if (ret == AVERROR(EAGAIN)) return T3_AGAIN;
    if (ret < 0) {
        forget_errors(s);
        return ret == T3_AGAIN || ret == T3_END ? AVERROR(EIO) : ret;
    }
    AVPacket *p = s->packet;
    memset(out, 0, sizeof(*out));
    out->stream = p->stream_index; out->size = p->size; out->data = p->data;
    out->flags = (p->flags & AV_PKT_FLAG_KEY ? T3_PACKET_KEY : 0) | (p->flags & AV_PKT_FLAG_CORRUPT ? T3_PACKET_CORRUPT : 0);
    out->pts = p->pts; out->dts = p->dts; out->duration = p->duration; out->position = p->pos;
    out->note = av_packet_get_side_data(p, AV_PKT_DATA_STRINGS_METADATA, &size); out->note_size = (int)size;
    size = 0;
    out->skip = av_packet_get_side_data(p, AV_PKT_DATA_SKIP_SAMPLES, &size); out->skip_size = (int)size;
    return 0;
}

int t3_seek(T3Stereo *s, int stream, int64_t time, int backward)
{
    forget_errors(s);
    int ret = av_seek_frame(s->format, stream, time, backward ? AVSEEK_FLAG_BACKWARD : 0);
    return ret < 0 ? ret : 0;
}

int t3_send(T3Stereo *s, const T3Packet *packet)
{
    int ret;
    if (!packet) ret = avcodec_send_packet(s->codec, NULL);
    else {
        av_packet_unref(s->input);
        if ((ret = av_new_packet(s->input, packet->size)) < 0) return ret;
        memcpy(s->input->data, packet->data, packet->size);
        s->input->pts = packet->pts; s->input->dts = packet->dts; s->input->duration = packet->duration;
        s->input->flags = packet->flags & T3_PACKET_KEY ? AV_PKT_FLAG_KEY : 0;
        if (packet->note_size > 0) {
            uint8_t *note = av_packet_new_side_data(s->input, AV_PKT_DATA_STRINGS_METADATA, packet->note_size);
            if (!note) return AVERROR(ENOMEM);
            memcpy(note, packet->note, packet->note_size);
        }
        ret = avcodec_send_packet(s->codec, s->input);
    }
    if (ret == AVERROR(EAGAIN)) return T3_AGAIN;
    /* One damaged picture: the views resume at the next random access point. */
    return ret == AVERROR_EOF ? T3_END : ret == AVERROR_INVALIDDATA ? 0 : ret < 0 ? ret : 0;
}

static int build_graph(T3Stereo *s, const AVFrame *frame)
{
    char text[256];
    int ret;
    AVBufferSrcParameters *par;
    avfilter_graph_free(&s->graph);
    s->graph = avfilter_graph_alloc();
    if (!s->graph) return AVERROR(ENOMEM);
    s->graph->nb_threads = 1;
    s->source = avfilter_graph_alloc_filter(s->graph, avfilter_get_by_name("buffer"), "in");
    if (!s->source || !(par = av_buffersrc_parameters_alloc())) return AVERROR(ENOMEM);
    par->format = frame->format; par->width = frame->width; par->height = frame->height;
    par->time_base = s->format->streams[s->video]->time_base; par->frame_rate = s->fs_rate;
    par->sample_aspect_ratio = frame->sample_aspect_ratio;
    par->color_space = frame->colorspace; par->color_range = frame->color_range;
    ret = av_buffersrc_parameters_set(s->source, par);
    av_free(par);
    if (ret < 0 || (ret = avfilter_init_str(s->source, NULL)) < 0) return ret;
    AVFilterContext *pair;
    snprintf(text, sizeof(text), "start=%.6f:fps=%d/%d:first=%s", s->fs_start, s->fs_rate.num, s->fs_rate.den,
             s->fs_right ? "right" : "left");
    if ((ret = avfilter_graph_create_filter(&pair, avfilter_get_by_name("thru3d_fs3d"), "pair", text, NULL, s->graph)) < 0 ||
        (ret = avfilter_graph_create_filter(&s->sink, avfilter_get_by_name("buffersink"), "out", NULL, NULL, s->graph)) < 0 ||
        (ret = avfilter_link(s->source, 0, pair, 0)) < 0 || (ret = avfilter_link(pair, 0, s->sink, 0)) < 0) return ret;
    return avfilter_graph_config(s->graph, NULL);
}

static void keep_dolby(T3Stereo *s, const AVFrame *frame)
{
    const AVFrameSideData *sd = av_frame_get_side_data(frame, AV_FRAME_DATA_DOVI_METADATA);
    const AVFrameSideData *view = av_frame_get_side_data(frame, AV_FRAME_DATA_VIEW_ID);
    T3Dolby *out = &s->dolby;
    /* One set per access unit: the first view's, which the second repeats when it has any. */
    if (!view || !*(const int *)view->data) s->has_dolby = 0;
    if (!sd || s->has_dolby) return;
    const AVDOVIMetadata *data = (const AVDOVIMetadata *)sd->data;
    const AVDOVIRpuDataHeader *header = av_dovi_get_header(data);
    const AVDOVIDataMapping *mapping = av_dovi_get_mapping(data);
    const AVDOVIColorMetadata *color = av_dovi_get_color(data);
    memset(out, 0, sizeof(*out));
    out->profile = header->vdr_rpu_profile; out->full_range = header->bl_video_full_range_flag;
    out->depth = header->bl_bit_depth; out->denominator = header->coef_log2_denom;
    for (int c = 0; c < 3; c++) {
        const AVDOVIReshapingCurve *in = &mapping->curves[c];
        out->curve[c].pivots = in->num_pivots;
        for (int i = 0; i < 9; i++) out->curve[c].pivot[i] = in->pivots[i];
        for (int i = 0; i < 8; i++) {
            const int mixed = in->mapping_idc[i] == AV_DOVI_MAPPING_MMR;
            out->curve[c].mixed[i] = mixed;
            out->curve[c].order[i] = mixed ? in->mmr_order[i] : in->poly_order[i];
            out->curve[c].constant[i] = in->mmr_constant[i];
            if (mixed) memcpy(out->curve[c].factor[i], in->mmr_coef[i], sizeof(in->mmr_coef[i]));
            else memcpy(out->curve[c].factor[i][0], in->poly_coef[i], sizeof(in->poly_coef[i]));
        }
    }
    for (int i = 0; i < 9; i++) {
        out->matrix[i][0] = color->ycc_to_rgb_matrix[i].num; out->matrix[i][1] = color->ycc_to_rgb_matrix[i].den;
        out->lms[i][0] = color->rgb_to_lms_matrix[i].num; out->lms[i][1] = color->rgb_to_lms_matrix[i].den;
        if (i < 3) { out->offset[i][0] = color->ycc_to_rgb_offset[i].num; out->offset[i][1] = color->ycc_to_rgb_offset[i].den; }
    }
    s->has_dolby = 1;
}

/* The pair of one access unit. Positions come from the 3D reference display SEI; a
 * stream without it follows the MV-HEVC convention, base layer first and left. */
static int join_views(T3Stereo *s, AVFrame *frame)
{
    keep_dolby(s, frame);
    AVFrameSideData *sd = av_frame_get_side_data(frame, AV_FRAME_DATA_STEREO3D);
    AVStereo3D *stereo = sd && sd->size >= sizeof(AVStereo3D) ? (AVStereo3D *)sd->data : NULL;
    if (!stereo || (stereo->view != AV_STEREO3D_VIEW_LEFT && stereo->view != AV_STEREO3D_VIEW_RIGHT)) {
        AVFrameSideData *view = av_frame_get_side_data(frame, AV_FRAME_DATA_VIEW_ID);
        if (!view) return AVERROR_INVALIDDATA;
        if (!stereo && !(stereo = av_stereo3d_create_side_data(frame))) return AVERROR(ENOMEM);
        stereo->view = *(int *)view->data ? AV_STEREO3D_VIEW_RIGHT : AV_STEREO3D_VIEW_LEFT;
    }
    /* Pairing copies whole coded pictures; apply the decoder's crop to each eye first. */
    if ((frame->crop_left | frame->crop_right | frame->crop_top | frame->crop_bottom) &&
        av_frame_apply_cropping(frame, AV_FRAME_CROP_UNALIGNED) < 0) return AVERROR_INVALIDDATA;
    return quest_spatial_join(&s->pair, frame);
}

static void publish(T3Stereo *s, AVFrame *frame, T3Picture *out)
{
    memset(out, 0, sizeof(*out));
    for (int i = 0; i < 4; i++) { out->data[i] = frame->data[i]; out->stride[i] = frame->linesize[i]; }
    const char *format = av_get_pix_fmt_name(frame->format);
    snprintf(out->format, sizeof(out->format), "%s", format ? format : "");
    out->width = frame->width; out->height = frame->height;
    out->key = !!(frame->flags & AV_FRAME_FLAG_KEY);
    out->pts = frame->pts != AV_NOPTS_VALUE ? frame->pts : frame->best_effort_timestamp;
    out->dts = frame->pkt_dts; out->duration = frame->duration;
    out->range = frame->color_range; out->primaries = frame->color_primaries; out->transfer = frame->color_trc;
    out->matrix = frame->colorspace; out->chroma = frame->chroma_location;
    out->dolby = s->kind == T3_KIND_MVHEVC && s->has_dolby ? &s->dolby : NULL;
    s->pictures++; s->errors = 0;
}

int t3_receive(T3Stereo *s, T3Picture *out)
{
    for (;;) {
        int ret;
        AVFrame *f = s->frame;
        av_frame_unref(f);
        if (s->sink && (ret = av_buffersink_get_frame(s->sink, f)) != AVERROR(EAGAIN)) {
            if (ret < 0) return ret == AVERROR_EOF ? T3_END : ret;
        } else {
            ret = avcodec_receive_frame(s->codec, f);
            if (ret == AVERROR(EAGAIN)) return T3_AGAIN;
            if (ret == AVERROR_EOF) return T3_END;
            if (ret >= 0 && s->kind == T3_KIND_FS3D) {
                if (f->pts == AV_NOPTS_VALUE) f->pts = f->best_effort_timestamp;
                if (!s->sink && (ret = build_graph(s, f)) < 0) return ret;
                ret = av_buffersrc_add_frame_flags(s->source, f, AV_BUFFERSRC_FLAG_NO_CHECK_FORMAT);
                if (ret >= 0) continue;
                return ret;
            }
            if (ret >= 0 && s->kind == T3_KIND_MVHEVC && !(ret = join_views(s, f))) continue;
            if (ret < 0) {
                /* Resume at the next random access point; a stream that never yields a
                   pair is handed back to the ordinary route by the caller. */
                if (++s->errors > 120) return ret == T3_AGAIN || ret == T3_END ? AVERROR_EXTERNAL : ret;
                if (s->kind == T3_KIND_MVC) { avcodec_flush_buffers(s->codec); return T3_AGAIN; }
                continue;
            }
        }
        AVFrame *kept = av_frame_alloc();
        if (!kept) return AVERROR(ENOMEM);
        av_frame_move_ref(kept, f);
        publish(s, kept, out);
        out->handle = kept;
        return 0;
    }
}

void t3_release(void *handle)
{
    AVFrame *frame = handle;
    av_frame_free(&frame);
}

void t3_flush(T3Stereo *s)
{
    if (!s || !s->codec) return;
    avcodec_flush_buffers(s->codec);
    quest_spatial_clear(&s->pair);
    /* The half-pair held by the filter belongs to the old position. */
    avfilter_graph_free(&s->graph);
    s->source = s->sink = NULL;
    s->errors = 0;
}

void t3_close(T3Stereo *s)
{
    if (!s) return;
    avfilter_graph_free(&s->graph);
    quest_spatial_clear(&s->pair);
    avcodec_free_context(&s->codec);
    av_frame_free(&s->frame);
    av_packet_free(&s->packet); av_packet_free(&s->input);
    avformat_close_input(&s->format);
    if (s->pb) { av_freep(&s->pb->buffer); avio_context_free(&s->pb); }
    av_free(s);
}

int t3_disc(const T3Open *request, char *json, int capacity)
{
    int width, height, mvc, selected = -1, ret;
    int64_t duration;
    T3Stereo *s = create(request);
    if (!s || !json || capacity < 64) { t3_close(s); return AVERROR(EINVAL); }
    json[0] = 0;
    thru3d_title_io = s->pb;
    ret = avformat_thru3d_bd_titles_v2("", -1, &width, &height, &duration, &mvc, &selected, json, capacity, io_cancelled, s);
    thru3d_title_io = NULL;
    t3_close(s);
    return ret < 0 ? ret : (int)strlen(json);
}
