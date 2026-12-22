/* Included by the pinned mpv demux_lavf.c. Keep the demuxer's normal BL
 * track, audio, subtitles, seeking and cache. Only a DOVI stream group can
 * enroll a second track. Never infer the EL from dimensions or track order. */
#include <libavcodec/bsf.h>
#include <libavutil/intreadwrite.h>
#include "options/m_config_core.h"
#include "options/options.h"

#define QUEST_FEL_QUEUE 48
#define QUEST_FEL_BYTES (32 * 1024 * 1024)
struct quest_fel_group {
    AVStream *bl, *el;
    AVBSFContext *annexb;
    int length_size;
    AVPacket *base[QUEST_FEL_QUEUE], *extra[QUEST_FEL_QUEUE];
    int nb, ne;
    size_t bytes;
    bool eof, bluray;
};

static void quest_fel_group_reset(struct quest_fel_group *g)
{
    if (!g) return;
    while (g->nb) av_packet_free(&g->base[--g->nb]);
    while (g->ne) av_packet_free(&g->extra[--g->ne]);
    g->bytes = 0;
    g->eof = false;
    if (g->annexb) av_bsf_flush(g->annexb);
}

static void quest_fel_group_free(void *opaque)
{
    struct quest_fel_group *g = opaque;
    quest_fel_group_reset(g);
    av_bsf_free(&g->annexb);
}

static struct quest_fel_group *quest_fel_group_open(struct demuxer *d, AVFormatContext *av)
{
    if (!av->nb_stream_groups) return NULL;
    struct m_config_cache *cache = m_config_cache_alloc(NULL, d->global, &mp_opt_root);
    bool enabled = ((struct MPOpts *)cache->opts)->quest_fel;
    talloc_free(cache);
    if (!enabled) return NULL;
    for (unsigned i = 0; i < av->nb_stream_groups; ++i) {
        AVStreamGroup *group = av->stream_groups[i];
        if (group->type != AV_STREAM_GROUP_PARAMS_DOLBY_VISION || group->nb_streams != 2 ||
            !group->params.layered_video || group->params.layered_video->el_index > 1) continue;
        int idx = group->params.layered_video->el_index;
        AVStream *bl = group->streams[1 - idx], *el = group->streams[idx];
        AVCodecParameters *b = bl->codecpar, *e = el->codecpar;
        if (b->codec_id != AV_CODEC_ID_HEVC || e->codec_id != AV_CODEC_ID_HEVC) continue;
        const AVPacketSideData *bs = av_packet_side_data_get(b->coded_side_data, b->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF);
        const AVPacketSideData *es = av_packet_side_data_get(e->coded_side_data, e->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF);
        const AVPacketSideData *sd = es ? es : bs;
        bool bluray = bl->id == 0x1011 && el->id == 0x1015 && av->iformat &&
            (!strcmp(av->iformat->name, "bd_mvc") || !strcmp(av->iformat->name, "mpegts"));
        AVDOVIDecoderConfigurationRecord cfg = {0};
        if (sd && sd->size >= sizeof(cfg)) {
            memcpy(&cfg, sd->data, sizeof(cfg));
        } else if (!sd && bluray) {
            // HDMV signals this pair via the PMT, without a DOVI descriptor.
            // Only the RPU parser can decide whether a frame has FEL residuals.
            cfg.dv_version_major = 1;
            cfg.dv_profile = 7;
            cfg.rpu_present_flag = cfg.el_present_flag = 1;
            cfg.dv_bl_signal_compatibility_id = 6;
        } else {
            continue;
        }
        if (cfg.dv_profile != 7 || !cfg.rpu_present_flag || !cfg.el_present_flag) continue;
        const AVBitStreamFilter *filter = av_bsf_get_by_name("hevc_mp4toannexb");
        if (!filter) return NULL;
        struct quest_fel_group *g = talloc_zero(d, struct quest_fel_group);
        talloc_set_destructor(g, quest_fel_group_free);
        g->bl = bl;
        g->el = el;
        g->bluray = bluray;
        if (b->extradata_size >= 23 && b->extradata[0] == 1)
            g->length_size = 1 + (b->extradata[21] & 3);
        if (av_bsf_alloc(filter, &g->annexb) < 0 ||
            avcodec_parameters_copy(g->annexb->par_in, e) < 0) {
            talloc_free(g);
            return NULL;
        }
        g->annexb->time_base_in = el->time_base;
        if (av_bsf_init(g->annexb) < 0) {
            talloc_free(g);
            return NULL;
        }
        if (!bs)
            bs = av_packet_side_data_new(&b->coded_side_data, &b->nb_coded_side_data,
                                        AV_PKT_DATA_DOVI_CONF, sizeof(cfg), 0);
        if (!bs || bs->size < sizeof(cfg)) {
            talloc_free(g);
            return NULL;
        }
        cfg.bl_present_flag = 1;
        memcpy(bs->data, &cfg, sizeof(cfg));
        MP_INFO(d, "Thru3D Profile 7 HEVC track pair BL=%d EL=%d\n", bl->index, el->index);
        return g;
    }
    return NULL;
}

// Convert each EL NAL to the single-track representation expected by the
// MediaCodec listener. Keep RPU (62) at top level; wrap HEVC slices in 63.
static int quest_fel_nals(const uint8_t *data, int len, int prefix, uint8_t *out)
{
    int total = 0, start = -1;
    bool picture = false;
    if (len <= 0 || len > QUEST_FEL_BYTES) return 0;
    for (int pos = 0; pos <= len; ++pos) {
        if (pos < len && (pos > len - 3 || data[pos] || data[pos + 1] || data[pos + 2] != 1))
            continue;
        if (start >= 0) {
            int end = pos;
            while (end > start && !data[end - 1]) --end;
            if (end - start < 2) return 0;
            int kind = data[start] >> 1;
            if (kind >= 63) return 0;
            bool rpu = kind == 62;
            picture |= kind < 32;
            unsigned size = end - start + (rpu ? 0 : 2);
            int bytes = prefix ? prefix : 4;
            if (size >= (UINT64_C(1) << (8 * bytes)) ||
                total + bytes + size > QUEST_FEL_BYTES) return 0;
            if (out) {
                unsigned code = prefix ? size : 1;
                for (int j = bytes - 1; j >= 0; --j)
                    *out++ = code >> (8 * j);
                if (!rpu) { *out++ = 126; *out++ = 1; }
                memcpy(out, data + start, end - start);
                out += end - start;
            }
            total += bytes + size;
        }
        start = pos + 3;
        pos += 2;
    }
    return picture ? total : 0;
}

static AVPacket *quest_fel_take(struct quest_fel_group *g, AVPacket **q, int *n, int idx)
{
    AVPacket *p = q[idx];
    memmove(q + idx, q + idx + 1, (--*n - idx) * sizeof(*q));
    g->bytes -= p->size;
    return p;
}

static int quest_fel_read(struct quest_fel_group *g, AVFormatContext *av, AVPacket *out)
{
    if (!g) return av_read_frame(av, out);
    for (;;) {
        int match = -1;
        if (g->nb) {
            AVPacket *bl = g->base[0];
            for (int i = 0; i < g->ne; ++i) {
                AVPacket *el = g->extra[i];
                // HDMV can carry a low-delay BL with reordered EL pictures.
                // Keep the EL in coded order. Sorting it by PTS here would
                // submit B pictures before their references to MediaCodec.
                bool dts = g->bluray && bl->dts != AV_NOPTS_VALUE && el->dts != AV_NOPTS_VALUE;
                int64_t a = dts ? bl->dts : bl->pts, b = dts ? el->dts : el->pts;
                if (a != AV_NOPTS_VALUE && b != AV_NOPTS_VALUE &&
                    !av_compare_ts(a, g->bl->time_base, b, g->el->time_base)) {
                    match = i;
                    break;
                }
            }
            // Bounded read-ahead. Never stall audio or discard a BL picture
            // waiting for damaged, missing, or differently timestamped EL.
            if (match >= 0 || g->eof || g->nb == QUEST_FEL_QUEUE || g->bytes >= QUEST_FEL_BYTES) {
                bl = quest_fel_take(g, g->base, &g->nb, 0);
                av_packet_move_ref(out, bl);
                av_packet_free(&bl);
                if (match >= 0) {
                    AVPacket *el = quest_fel_take(g, g->extra, &g->ne, match);
                    if (av_bsf_send_packet(g->annexb, el) >= 0 &&
                        av_bsf_receive_packet(g->annexb, el) >= 0) {
                        int added = quest_fel_nals(el->data, el->size, g->length_size, NULL);
                        int old = out->size;
                        if (added && old <= QUEST_FEL_BYTES - added && av_grow_packet(out, added) >= 0)
                            quest_fel_nals(el->data, el->size, g->length_size, out->data + old);
                    }
                    av_packet_free(&el);
                }
                return 0;
            }
        }
        if (g->eof) return AVERROR_EOF;
        if (g->ne && (g->ne == QUEST_FEL_QUEUE || g->bytes >= QUEST_FEL_BYTES)) {
            AVPacket *stale = quest_fel_take(g, g->extra, &g->ne, 0);
            av_packet_free(&stale);
        }
        int r = av_read_frame(av, out);
        if (r == AVERROR_EOF) { g->eof = true; continue; }
        if (r < 0 || (out->stream_index != g->bl->index && out->stream_index != g->el->index))
            return r;
        AVPacket *p = av_packet_alloc();
        if (!p) return AVERROR(ENOMEM);
        av_packet_move_ref(p, out);
        if (p->stream_index == g->bl->index) g->base[g->nb++] = p;
        else g->extra[g->ne++] = p;
        g->bytes += p->size;
    }
}
