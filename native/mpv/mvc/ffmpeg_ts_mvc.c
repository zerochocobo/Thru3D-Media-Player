/* Two-PID H.264 MVC in a plain MPEG transport stream (AVCHD 3D camcorder .MTS,
 * tsMuxeR 3D .m2ts/.ts). Owned adapter, LGPL-2.1-or-later.
 *
 * This format has no probe function and no extensions: FFmpeg and mpv can never
 * pick it on their own. The player names it explicitly, and only after its
 * bounded preflight found both views and decoded a first stereo pair. Every other
 * transport stream keeps the stock mpegts demuxer and its decoders, untouched.
 *
 * The stock demuxer does the transport work here too, as a private inner context
 * on the caller's IO. This file only joins each base-view access unit with the
 * dependent-view access unit of the same presentation time into one packet for
 * the paired-frame decoder, and finds random-access points for seeking. */
#include "libavutil/dict.h"
#include "libavutil/mem.h"
#include "libavutil/opt.h"
#include "libavutil/stereo3d.h"
#include "libavcodec/packet.h"
#include "avformat.h"
#include "demux.h"
#include "internal.h"
#include "url.h"
#include "ts_mvc_scan.h"

#define TS_MVC_PES_LIMIT (16 * 1024 * 1024)
#define TS_MVC_QUEUE_LIMIT (128 * 1024 * 1024)
/* Blu-ray and AVCHD limit a GOP to about one second. */
#define TS_MVC_SEEK_PREROLL (90000 * 12 / 10)
#define TS_MVC_SEEK_SCAN_LIMIT (96 * 1024 * 1024)

typedef struct TsMvcNode {
    AVPacket *packet;
    struct TsMvcNode *next;
} TsMvcNode;

typedef struct TsMvc {
    const AVClass *class;
    AVFormatContext *inner;
    ThruTsMvc layout;
    int video_stream;       /* outer index of the paired stereo stream */
    int base_inner;         /* inner index of the base view, for seeking */
    TsMvcNode *views[2];    /* unmatched access units: base, dependent */
    int64_t queued_bytes;
    int need_entry;         /* withhold until a base random-access point */
    int warned_dts;
    uint64_t paired, dropped;
} TsMvc;

static void ts_mvc_clear(TsMvc *s)
{
    for (int eye = 0; eye < 2; eye++) {
        while (s->views[eye]) {
            TsMvcNode *node = s->views[eye];
            s->views[eye] = node->next;
            av_packet_free(&node->packet);
            av_free(node);
        }
    }
    s->queued_bytes = 0;
}

/* Each view is in decoding order, so an access unit older than the pair just
 * formed can never find its other eye. Drop it instead of holding it forever. */
static void ts_mvc_prune(TsMvc *s, int64_t dts)
{
    if (dts == AV_NOPTS_VALUE) return;
    for (int eye = 0; eye < 2; eye++) {
        TsMvcNode **node = &s->views[eye];
        while (*node) {
            AVPacket *p = (*node)->packet;
            int64_t time = p->dts != AV_NOPTS_VALUE ? p->dts : p->pts;
            if (time < dts) {
                TsMvcNode *old = *node;
                *node = old->next; s->queued_bytes -= p->size; s->dropped++;
                av_packet_free(&old->packet); av_free(old);
            } else node = &(*node)->next;
        }
    }
}

static int ts_mvc_close(AVFormatContext *context)
{
    TsMvc *s = context->priv_data;
    ts_mvc_clear(s);
    /* The inner context borrows the caller's IO (AVFMT_FLAG_CUSTOM_IO): not closed here. */
    avformat_close_input(&s->inner);
    return 0;
}

/* Bit 0: a picture; bit 1: only stream terminators; bit 2: a usable
 * restart candidate. Annex B has no out-of-band parameter sets here.
 * Some discs insert extra IDRs between headers. A fresh decoder cannot
 * use those after a seek, although the running decoder plays them fine.
 * The decoder still verifies an IDR or a real recovery point. */
static int ts_mvc_classify(const AVPacket *packet)
{
    int sps = 0, pps = 0, terminator = 0;
    for (int at = 0; at + 3 < packet->size; at++) {
        if (packet->data[at] || packet->data[at + 1] || packet->data[at + 2] != 1) continue;
        int type = packet->data[at + 3] & 31;
        terminator |= type == 10 || type == 11;
        if ((type >= 1 && type <= 5) || type == 20) return 1 | ((sps && pps) << 2);
        sps |= type == 7;
        pps |= type == 8;
        at += 3;
    }
    return terminator << 1;
}

static int ts_mvc_scan_input(AVFormatContext *context, ThruTsMvc *layout)
{
    static const int steps[] = {256 * 1024, 1024 * 1024, 4 * 1024 * 1024, THRU_TS_MVC_SCAN_LIMIT};
    uint8_t *data = av_malloc(THRU_TS_MVC_SCAN_LIMIT);
    int have = 0, verdict = THRU_TS_MVC_MORE;
    if (!data) return AVERROR(ENOMEM);
    for (int step = 0; step < 4 && verdict == THRU_TS_MVC_MORE; step++) {
        while (have < steps[step]) {
            int count = avio_read(context->pb, data + have, steps[step] - have);
            if (count <= 0) break;
            have += count;
        }
        verdict = thru_ts_mvc_scan(data, have, layout);
        if (have < steps[step]) break;
    }
    av_free(data);
    if (avio_seek(context->pb, 0, SEEK_SET) < 0) return AVERROR(EIO);
    if (verdict != THRU_TS_MVC_FOUND) return AVERROR_INVALIDDATA;
    return thru_ts_mvc_supported(layout) ? 0 : AVERROR_PATCHWELCOME;
}

static int ts_mvc_header(AVFormatContext *context)
{
    TsMvc *s = context->priv_data;
    AVDictionary *options = NULL;
    int ret;
    s->video_stream = s->base_inner = -1;
    if (!context->pb || !(context->pb->seekable & AVIO_SEEKABLE_NORMAL)) return AVERROR(ENOSYS);
    if ((ret = ts_mvc_scan_input(context, &s->layout)) < 0) return ret;
    s->inner = avformat_alloc_context();
    if (!s->inner) return AVERROR(ENOMEM);
    s->inner->pb = context->pb;
    s->inner->flags |= AVFMT_FLAG_CUSTOM_IO;
    s->inner->interrupt_callback = context->interrupt_callback;
    /* Opening costs what the stock demuxer costs under the same player options. */
    s->inner->probesize = context->probesize;
    s->inner->max_analyze_duration = context->max_analyze_duration;
    /* One whole access unit per packet: the default splits large PES packets. */
    av_dict_set(&options, "max_packet_size", "16777216", 0);
    ret = avformat_open_input(&s->inner, NULL, av_find_input_format("mpegts"), &options);
    av_dict_free(&options);
    if (ret < 0) return ret;
    /* Both views stay whole, unparsed PES payloads, and the inner stream analysis
     * must neither wait for an H.264 decoder it will never be given nor try to
     * identify an unknown codec from the payload. Audio and subtitles keep the
     * stock demuxer's own parsing and timing. */
    for (unsigned i = 0; i < s->inner->nb_streams; i++) {
        AVStream *in = s->inner->streams[i];
        if (in->id != s->layout.base_pid && in->id != s->layout.dependent_pid) continue;
        in->codecpar->codec_type = AVMEDIA_TYPE_DATA;
        in->codecpar->codec_id = AV_CODEC_ID_BIN_DATA;
        ffstream(in)->need_parsing = AVSTREAM_PARSE_NONE;
        ffstream(in)->request_probe = 0;
        ffstream(in)->need_context_update = 1;
        if (in->id == s->layout.base_pid) s->base_inner = i;
    }
    if (s->base_inner < 0) return AVERROR_INVALIDDATA;
    if ((ret = avformat_find_stream_info(s->inner, NULL)) < 0) return ret;
    avformat_flush(s->inner);
    if (avio_seek(context->pb, 0, SEEK_SET) < 0) return AVERROR(EIO);

    for (unsigned i = 0; i < s->inner->nb_streams; i++) {
        AVStream *in = s->inner->streams[i], *out;
        int base = in->id == s->layout.base_pid;
        if (in->id == s->layout.dependent_pid) continue;
        if (!base && (in->codecpar->codec_id == AV_CODEC_ID_NONE ||
                      (in->codecpar->codec_type != AVMEDIA_TYPE_AUDIO &&
                       in->codecpar->codec_type != AVMEDIA_TYPE_SUBTITLE))) continue;
        out = avformat_new_stream(context, NULL);
        if (!out) return AVERROR(ENOMEM);
        out->id = in->id;
        /* The inner demuxer already unwrapped its 33-bit clock. */
        avpriv_set_pts_info(out, 64, 1, 90000);
        out->start_time = in->start_time;
        out->duration = in->duration;
        out->disposition = in->disposition;
        if ((ret = av_dict_copy(&out->metadata, in->metadata, 0)) < 0) return ret;
        if (!base) {
            if ((ret = avcodec_parameters_copy(out->codecpar, in->codecpar)) < 0) return ret;
            continue;
        }
        AVCodecParameters *par = out->codecpar;
        AVPacketSideData *sd;
        s->video_stream = out->index;
        par->codec_type = AVMEDIA_TYPE_VIDEO;
        par->codec_id = AV_CODEC_ID_H264_MVC;
        par->codec_tag = 0;
        par->width = s->layout.width * 2;
        par->height = s->layout.height;
        par->format = AV_PIX_FMT_YUV420P;
        par->color_space = AVCOL_SPC_BT709;
        par->color_range = AVCOL_RANGE_MPEG;
        par->sample_aspect_ratio = out->sample_aspect_ratio = (AVRational){1, 1};
        /* The decoder's Annex B contract: one byte, set when the base view is the right eye.
         * AVCHD 3D records the left eye as the base view. */
        par->extradata = av_mallocz(1 + AV_INPUT_BUFFER_PADDING_SIZE);
        if (!par->extradata) return AVERROR(ENOMEM);
        par->extradata_size = 1;
        if (s->layout.rate_num)
            out->avg_frame_rate = out->r_frame_rate = (AVRational){s->layout.rate_num, s->layout.rate_den};
        sd = av_packet_side_data_new(&par->coded_side_data, &par->nb_coded_side_data,
                                     AV_PKT_DATA_STEREO3D, sizeof(AVStereo3D), 0);
        if (!sd) return AVERROR(ENOMEM);
        *(AVStereo3D *)sd->data = (AVStereo3D){.type = AV_STEREO3D_SIDEBYSIDE, .view = AV_STEREO3D_VIEW_PACKED};
        av_dict_set(&out->metadata, "stereo_mode", "left_right", 0);
        av_dict_set(&out->metadata, "thru3d_mvc_ts", "1", 0);
        out->disposition |= AV_DISPOSITION_DEFAULT;
    }
    if (s->video_stream < 0) return AVERROR_INVALIDDATA;
    context->start_time = s->inner->start_time;
    context->duration = s->inner->duration;
    s->need_entry = 1;
    av_log(context, AV_LOG_INFO, "Thru3D MVC TS: %dx%d per eye, base PID 0x%x, dependent PID 0x%x, %d-byte packets\n",
           s->layout.width, s->layout.height, s->layout.base_pid, s->layout.dependent_pid, s->layout.packet_size);
    return 0;
}

static int ts_mvc_packet(AVFormatContext *context, AVPacket *output)
{
    TsMvc *s = context->priv_data;
    for (;;) {
        AVPacket *packet = av_packet_alloc();
        int ret, pid, eye, kind;
        TsMvcNode **other, *found, *node, **tail;
        if (!packet) return AVERROR(ENOMEM);
        if ((ret = av_read_frame(s->inner, packet)) < 0) {
            av_packet_free(&packet);
            if (ret == AVERROR_EOF && (s->views[0] || s->views[1]))
                av_log(context, AV_LOG_VERBOSE, "MVC TS ended with an unmatched view; dropping it\n");
            return ret;
        }
        AVStream *in = s->inner->streams[packet->stream_index];
        pid = in->id;
        if (pid != s->layout.base_pid && pid != s->layout.dependent_pid) {
            int mapped = -1;
            for (unsigned j = 0; j < context->nb_streams; j++)
                if (context->streams[j]->id == pid && (int)j != s->video_stream &&
                    context->streams[j]->codecpar->codec_type == in->codecpar->codec_type) mapped = j;
            if (mapped < 0) { av_packet_free(&packet); continue; }
            packet->stream_index = mapped;
            av_packet_move_ref(output, packet);
            av_packet_free(&packet);
            return 0;
        }
        /* A program map repeated with a new version restores stock parsing; undo it. */
        ffstream(in)->need_parsing = AVSTREAM_PARSE_NONE;
        eye = pid == s->layout.dependent_pid;
        kind = ts_mvc_classify(packet);
        if (!(kind & 1) || packet->pts == AV_NOPTS_VALUE || packet->size <= 0 || packet->size > TS_MVC_PES_LIMIT) {
            if (kind & 1) s->dropped++;
            av_packet_free(&packet); continue;
        }
        if (!eye && s->need_entry) {
            if (!(kind & 4)) { s->dropped++; av_packet_free(&packet); continue; }
            /* Dependent access units read ahead of this point belong to pictures before it. */
            s->need_entry = 0;
            ts_mvc_prune(s, packet->dts != AV_NOPTS_VALUE ? packet->dts : packet->pts);
        }
        other = &s->views[!eye];
        while (*other && (*other)->packet->pts != packet->pts) other = &(*other)->next;
        found = *other;
        if (found) {
            AVPacket *base = eye ? found->packet : packet;
            AVPacket *dependent = eye ? packet : found->packet;
            int64_t total = (int64_t)base->size + dependent->size;
            if (total > TS_MVC_PES_LIMIT) { av_packet_free(&packet); return AVERROR_INVALIDDATA; }
            if (base->dts != dependent->dts && !s->warned_dts) {
                av_log(context, AV_LOG_WARNING, "MVC TS views share PTS %"PRId64" but not DTS (%"PRId64" / %"PRId64")\n",
                       base->pts, base->dts, dependent->dts);
                s->warned_dts = 1;
            }
            if ((ret = av_new_packet(output, (int)total)) < 0) { av_packet_free(&packet); return ret; }
            memcpy(output->data, base->data, base->size);
            memcpy(output->data + base->size, dependent->data, dependent->size);
            output->pts = base->pts;
            output->dts = base->dts;
            output->duration = base->duration;
            output->flags = base->flags & ~AV_PKT_FLAG_KEY;
            if (ts_mvc_classify(base) & 4) output->flags |= AV_PKT_FLAG_KEY;
            output->stream_index = s->video_stream;
            output->pos = base->pos;
            *other = found->next;
            s->queued_bytes -= found->packet->size;
            av_packet_free(&found->packet); av_free(found);
            av_packet_free(&packet);
            s->paired++;
            ts_mvc_prune(s, output->dts != AV_NOPTS_VALUE ? output->dts : output->pts);
            return 0;
        }
        node = av_mallocz(sizeof(*node));
        if (!node) { av_packet_free(&packet); return AVERROR(ENOMEM); }
        node->packet = packet;
        tail = &s->views[eye];
        while (*tail) tail = &(*tail)->next;
        *tail = node;
        s->queued_bytes += packet->size;
        if (s->queued_bytes > TS_MVC_QUEUE_LIMIT) {
            av_log(context, AV_LOG_ERROR, "MVC TS view pairing exceeded bounded read-ahead\n");
            return AVERROR_INVALIDDATA;
        }
    }
}

/* Reads forward from the inner demuxer's position for base-view random-access
 * points around the target. Positions are restart offsets early enough for both
 * eyes of that picture. */
static int ts_mvc_find_entry(AVFormatContext *context, int64_t timestamp, int forward,
                             int64_t *chosen, int64_t *fallback, int64_t *begin)
{
    TsMvc *s = context->priv_data;
    struct { int64_t pts, pos; } recent[32];
    AVPacket *packet = av_packet_alloc();
    int used = 0;
    *chosen = *fallback = *begin = -1;
    if (!packet) return AVERROR(ENOMEM);
    memset(recent, 0, sizeof(recent));
    while (av_read_frame(s->inner, packet) >= 0) {
        int pid = s->inner->streams[packet->stream_index]->id;
        int64_t pos = packet->pos, time = packet->dts != AV_NOPTS_VALUE ? packet->dts : packet->pts;
        if (*begin < 0 && pos >= 0) *begin = pos;
        if (pid == s->layout.dependent_pid && pos >= 0 && packet->pts != AV_NOPTS_VALUE) {
            recent[used % 32].pts = packet->pts; recent[used % 32].pos = pos; used++;
        } else if (pid == s->layout.base_pid && pos >= 0 && packet->pts != AV_NOPTS_VALUE) {
            if (ts_mvc_classify(packet) & 4) {
                /* Its other eye may already have been read: start early enough for both. */
                for (int i = 0; i < FFMIN(used, 32); i++)
                    if (recent[i].pts == packet->pts && recent[i].pos < pos) pos = recent[i].pos;
                if (packet->pts <= timestamp) *chosen = pos;
                if (packet->pts >= timestamp && *fallback < 0) *fallback = pos;
            }
            /* Decoding order: no later base picture can be presented at or before the target. */
            if (time > timestamp && (*fallback >= 0 || (*chosen >= 0 && !forward))) { av_packet_unref(packet); break; }
        }
        av_packet_unref(packet);
        if (*begin >= 0 && pos - *begin > TS_MVC_SEEK_SCAN_LIMIT) break;
        if (ff_check_interrupt(&context->interrupt_callback)) { av_packet_free(&packet); return AVERROR_EXIT; }
    }
    av_packet_free(&packet);
    return 0;
}

/* A transport stream carries no index. Let the stock demuxer's timestamp search
 * land a GOP before the target, then read forward for the last base-view
 * random-access point at or before it (the first at or after it for a forward
 * seek) and restart exactly there. */
static int ts_mvc_seek(AVFormatContext *context, int stream, int64_t timestamp, int flags)
{
    static const int64_t prerolls[3] = {TS_MVC_SEEK_PREROLL, 6 * 90000, INT64_MAX};
    TsMvc *s = context->priv_data;
    AVStream *base = s->inner->streams[s->base_inner];
    int64_t first = base->start_time != AV_NOPTS_VALUE ? base->start_time : 0;
    int64_t chosen = -1, fallback = -1, begin = -1;
    int forward = !(flags & AVSEEK_FLAG_BACKWARD);
    if (flags & AVSEEK_FLAG_BYTE) return AVERROR(ENOSYS);
    if (stream < 0 || (unsigned)stream >= context->nb_streams) return AVERROR(EINVAL);
    /* Every outer stream and the inner base view share the 90 kHz clock. */
    if (s->inner->duration > 0)
        timestamp = FFMIN(timestamp, first + av_rescale(s->inner->duration, 90000, AV_TIME_BASE));
    timestamp = FFMAX(timestamp, first);
    ts_mvc_clear(s);
    s->need_entry = 1;
    for (int attempt = 0; attempt < 3; attempt++) {
        int64_t from = prerolls[attempt] == INT64_MAX ? first : timestamp - prerolls[attempt];
        int ret;
        /* The timestamp search cannot bracket the first pictures (and may land past
         * the last random-access point near the end): read those from the start. */
        if (from <= first || av_seek_frame(s->inner, s->base_inner, from, AVSEEK_FLAG_BACKWARD) < 0) {
            avformat_flush(s->inner);
            if (avio_seek(context->pb, 0, SEEK_SET) < 0) return AVERROR(EIO);
            attempt = 2;
        }
        if ((ret = ts_mvc_find_entry(context, timestamp, forward, &chosen, &fallback, &begin)) < 0) return ret;
        if (chosen >= 0 || fallback >= 0) break;
    }
    if (chosen < 0 || (forward && fallback >= 0)) chosen = fallback;
    /* No random-access point at all: resume where the last search began and wait for one. */
    if (chosen < 0) chosen = FFMAX(begin, 0);
    avformat_flush(s->inner);
    if (avio_seek(context->pb, chosen, SEEK_SET) < 0) return AVERROR(EIO);
    av_log(context, AV_LOG_VERBOSE, "MVC TS seek %.3f -> byte %"PRId64"\n", timestamp / 90000., chosen);
    return 0;
}

static const AVClass ts_mvc_class = {
    .class_name = "Thru3D MVC transport stream",
    .item_name = av_default_item_name,
    .version = LIBAVUTIL_VERSION_INT,
};

const FFInputFormat ff_ts_mvc_demuxer = {
    .p.name = "thru3d_ts_mvc",
    .p.long_name = NULL_IF_CONFIG_SMALL("MPEG-TS with two-PID H.264 MVC (selected by name only)"),
    .p.flags = AVFMT_TS_DISCONT | AVFMT_NO_BYTE_SEEK,
    .p.priv_class = &ts_mvc_class,
    .priv_data_size = sizeof(TsMvc),
    .flags_internal = FF_INFMT_FLAG_INIT_CLEANUP,
    .read_header = ts_mvc_header,
    .read_packet = ts_mvc_packet,
    .read_seek = ts_mvc_seek,
    .read_close = ts_mvc_close,
};
