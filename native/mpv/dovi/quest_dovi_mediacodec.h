/* Profile 5, and Profile 20 on the MV-HEVC decoder: retain small RPU metadata alongside hardware decoding.
 * Match by presentation timestamp, never packet order (HEVC B frames reorder).
 * No pixel decode, CPU image readback or changes to non-Profile-5 packets. */
#include "dovi_rpu.h"
#include "h2645_parse.h"

#include <stdlib.h>
#include <string.h>
#include "libavutil/mathematics.h"
#include "libavutil/thread.h"

#define QUEST_DOVI_QUEUE_SIZE 128

/* Profile 20 (MV-HEVC) on the MV-HEVC decoder: both views are IPT-PQ like Profile 5, but the player
 * draws the two decoder views itself, outside MPV's renderer. The frames stay unmarked; the parsed
 * reshaping and colour matrices wait here, keyed by presentation time, for av_quest_dovi_view().
 * Layout shared with native/mpv/mvhevc_views.h (plain floats, no pointers). */
typedef struct AVQuestDoviView {
    float pivots[3][7];      /* interior pivots, 1e9 past the last piece */
    float range[3][2];       /* first and last pivot */
    float coeffs[3][8][4];   /* polynomial x^0..x^2, w = 0; MMR: constant, first row, 0, order */
    float mmr[3][48][4];     /* two rows per MMR order */
    float nonlinear[9], offset[3], linear[9];
    float source_max_pq, source_min_pq;
} AVQuestDoviView;
#define QUEST_DOVI_VIEWS 64
static AVMutex quest_dovi_view_mutex = AV_MUTEX_INITIALIZER;
static struct { int used; int64_t pts_us; AVQuestDoviView view; } quest_dovi_views[QUEST_DOVI_VIEWS];
static int quest_dovi_view_next;

/* The entry nearest to pts_us; 0 when none is stored or size is not this layout. */
int av_quest_dovi_view(int64_t pts_us, void *out, int size);
int av_quest_dovi_view(int64_t pts_us, void *out, int size)
{
    int best = -1;
    int64_t distance = INT64_MAX;
    if (!out || size != sizeof(AVQuestDoviView))
        return 0;
    ff_mutex_lock(&quest_dovi_view_mutex);
    for (int n = 0; n < QUEST_DOVI_VIEWS; n++) {
        int64_t d;
        if (!quest_dovi_views[n].used)
            continue;
        d = FFABS(quest_dovi_views[n].pts_us - pts_us);
        if (d < distance) {
            distance = d;
            best = n;
        }
    }
    if (best >= 0)
        memcpy(out, &quest_dovi_views[best].view, sizeof(AVQuestDoviView));
    ff_mutex_unlock(&quest_dovi_view_mutex);
    return best >= 0;
}

static void quest_dovi_view_store(AVCodecContext *avctx, int64_t pts, const AVDOVIMetadata *metadata, int announce)
{
    const AVDOVIRpuDataHeader *header = av_dovi_get_header(metadata);
    const AVDOVIDataMapping *mapping = av_dovi_get_mapping(metadata);
    const AVDOVIColorMetadata *color = av_dovi_get_color(metadata);
    const float pivot_scale = 1.0f / ((1 << header->bl_bit_depth) - 1);
    const float scale = 1.0f / (float)(1ULL << header->coef_log2_denom);
    AVQuestDoviView view = {0};
    int64_t pts_us = avctx->pkt_timebase.den ? av_rescale_q(pts, avctx->pkt_timebase, AV_TIME_BASE_Q) : pts;
    for (int c = 0; c < 3; c++) {
        const AVDOVIReshapingCurve *curve = &mapping->curves[c];
        int pieces = curve->num_pivots >= 2 && curve->num_pivots <= 9 ? curve->num_pivots - 1 : 0, row = 0;
        for (int i = 0; i < 7; i++)
            view.pivots[c][i] = i + 1 < pieces ? pivot_scale * curve->pivots[i + 1] : 1e9f;
        view.range[c][0] = pieces ? pivot_scale * curve->pivots[0] : 0.0f;
        view.range[c][1] = pieces ? pivot_scale * curve->pivots[pieces] : 1.0f;
        if (!pieces)
            view.coeffs[c][0][1] = 1.0f; /* identity */
        for (int i = 0; i < pieces; i++) {
            if (curve->mapping_idc[i] == AV_DOVI_MAPPING_MMR) {
                int order = FFMIN(curve->mmr_order[i], 3);
                view.coeffs[c][i][0] = scale * curve->mmr_constant[i];
                view.coeffs[c][i][1] = (float)row;
                view.coeffs[c][i][3] = (float)order;
                for (int j = 0; j < order; j++, row += 2) {
                    for (int k = 0; k < 3; k++)
                        view.mmr[c][row][k] = scale * curve->mmr_coef[i][j][k];
                    for (int k = 0; k < 4; k++)
                        view.mmr[c][row + 1][k] = scale * curve->mmr_coef[i][j][3 + k];
                }
            } else {
                for (int k = 0; k < 3; k++)
                    view.coeffs[c][i][k] = k <= curve->poly_order[i] ? scale * curve->poly_coef[i][k] : 0.0f;
            }
        }
        if (announce)
            av_log(avctx, AV_LOG_WARNING, "Thru3D Profile 20 curve %d: %d pieces, first method %d order %d\n", c, pieces,
                   pieces ? (int)curve->mapping_idc[0] : -1,
                   pieces ? (int)(curve->mapping_idc[0] == AV_DOVI_MAPPING_MMR ? curve->mmr_order[0] : curve->poly_order[0]) : 0);
    }
    for (int i = 0; i < 9; i++) {
        view.nonlinear[i] = av_q2d(color->ycc_to_rgb_matrix[i]);
        view.linear[i] = av_q2d(color->rgb_to_lms_matrix[i]);
    }
    for (int i = 0; i < 3; i++)
        view.offset[i] = av_q2d(color->ycc_to_rgb_offset[i]);
    view.source_max_pq = color->source_max_pq / 4095.0f;
    view.source_min_pq = color->source_min_pq / 4095.0f;
    ff_mutex_lock(&quest_dovi_view_mutex);
    quest_dovi_views[quest_dovi_view_next].used = 1;
    quest_dovi_views[quest_dovi_view_next].pts_us = pts_us;
    quest_dovi_views[quest_dovi_view_next].view = view;
    quest_dovi_view_next = (quest_dovi_view_next + 1) % QUEST_DOVI_VIEWS;
    ff_mutex_unlock(&quest_dovi_view_mutex);
}
typedef struct QuestDoviFrame {
    int64_t pts;
    AVBufferRef *metadata;
} QuestDoviFrame;
typedef struct QuestDoviContext {
    int enabled; /* 1: Profile 5, metadata on the frame; 2: Profile 20 views, metadata in the view store */
    int announced;
    DOVIContext parser;
    H2645Packet packet;
    QuestDoviFrame frames[QUEST_DOVI_QUEUE_SIZE];
} QuestDoviContext;

static void quest_dovi_flush(QuestDoviContext *s)
{
    for (int n = 0; n < QUEST_DOVI_QUEUE_SIZE; n++)
        av_buffer_unref(&s->frames[n].metadata);
    ff_dovi_ctx_flush(&s->parser);
}

static void quest_dovi_close(QuestDoviContext *s)
{
    quest_dovi_flush(s);
    ff_dovi_ctx_unref(&s->parser);
    ff_h2645_packet_uninit(&s->packet);
}

static void quest_dovi_init(QuestDoviContext *s, AVCodecContext *avctx)
{
    if (avctx->codec_id != AV_CODEC_ID_HEVC)
        return;
    const AVPacketSideData *sd = av_packet_side_data_get(avctx->coded_side_data,
        avctx->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF);
    if (!sd || sd->size < sizeof(AVDOVIDecoderConfigurationRecord))
        return;
    const AVDOVIDecoderConfigurationRecord *cfg = (const void *)sd->data;
    if (!cfg->rpu_present_flag || cfg->el_present_flag)
        return;
    if (cfg->dv_profile == 20) {
        /* Only when the MV-HEVC decoder takes the stream (THRU3D_MEDIACODEC_MVHEVC=2: the headset's
         * Dolby decoder does not list Profile 20); the Dolby decoder's pictures are SDR already. */
        const char *mode = getenv("THRU3D_MEDIACODEC_MVHEVC");
        if (!mode || mode[0] != '2')
            return;
        s->enabled = 2;
        s->parser.logctx = avctx;
        s->parser.cfg = *cfg;
        ff_mutex_lock(&quest_dovi_view_mutex);
        memset(quest_dovi_views, 0, sizeof(quest_dovi_views));
        ff_mutex_unlock(&quest_dovi_view_mutex);
        av_log(avctx, AV_LOG_WARNING, "Thru3D Profile 20 RPU enabled; the player converts both views\n");
        return;
    }
    if (cfg->dv_profile != 5)
        return;
    s->enabled = 1;
    s->parser.logctx = avctx;
    s->parser.cfg = *cfg;
    av_log(avctx, AV_LOG_INFO, "Thru3D Profile 5 RPU enabled; MediaCodec pixels retained\n");
}

static int quest_dovi_packet(QuestDoviContext *s, AVCodecContext *avctx,
                             const AVPacket *pkt)
{
    if (!s->enabled)
        return 0;
    if (pkt->pts == AV_NOPTS_VALUE)
        return s->enabled == 2 ? 0 : AVERROR_INVALIDDATA;
    int ret = ff_h2645_packet_split(&s->packet, pkt->data, pkt->size, avctx, 0,
                                   AV_CODEC_ID_HEVC, H2645_FLAG_SMALL_PADDING);
    if (ret < 0)
        return s->enabled == 2 ? 0 : ret;
    int has_rpu = 0, has_vcl = 0;
    for (int n = 0; n < s->packet.nb_nals; n++) {
        const H2645NAL *nal = &s->packet.nals[n];
        has_vcl |= nal->type < 32;
        if (nal->type != 62)
            continue;
        if (s->enabled == 2 && (has_rpu || nal->size <= 2))
            continue;
        if (has_rpu++ || nal->size <= 2)
            return AVERROR_INVALIDDATA;
        ret = ff_dovi_rpu_parse(&s->parser, nal->data + 2, nal->size - 2,
                               avctx->err_recognition);
        if (ret < 0) {
            if (s->enabled == 2) {
                has_rpu = 0;
                break;
            }
            return ret;
        }
    }
    if (!has_vcl)
        return 0;
    if (s->enabled == 2) {
        /* A packet without usable metadata keeps the stored neighbours: the caller takes the nearest. */
        AVDOVIMetadata *view = NULL;
        if (has_rpu && ff_dovi_get_metadata(&s->parser, &view) > 0 && view) {
            quest_dovi_view_store(avctx, pkt->pts, view, !s->announced);
            s->announced = 1;
        }
        av_free(view);
        return 0;
    }
    if (!has_rpu) {
        av_log(avctx, AV_LOG_ERROR, "Profile 5 frame has no RPU\n");
        return AVERROR_INVALIDDATA;
    }
    AVDOVIMetadata *metadata = NULL;
    ret = ff_dovi_get_metadata(&s->parser, &metadata);
    if (ret <= 0)
        return ret < 0 ? ret : AVERROR_INVALIDDATA;
    AVBufferRef *buffer = av_buffer_create((uint8_t *)metadata, ret,
                                         av_buffer_default_free, NULL, 0);
    if (!buffer) {
        av_free(metadata);
        return AVERROR(ENOMEM);
    }
    for (int n = 0; n < QUEST_DOVI_QUEUE_SIZE; n++) {
        if (s->frames[n].metadata)
            continue;
        s->frames[n] = (QuestDoviFrame){.pts = pkt->pts, .metadata = buffer};
        return 0;
    }
    av_buffer_unref(&buffer);
    av_log(avctx, AV_LOG_ERROR, "Profile 5 RPU queue overflow\n");
    return AVERROR_INVALIDDATA;
}

static int quest_dovi_frame(QuestDoviContext *s, AVCodecContext *avctx,
                            AVFrame *frame, int ret)
{
    if (s->enabled != 1 || ret < 0)
        return ret;
    for (int n = 0; n < QUEST_DOVI_QUEUE_SIZE; n++) {
        QuestDoviFrame *f = &s->frames[n];
        if (!f->metadata || f->pts != frame->pts)
            continue;
        AVBufferRef *buffer = f->metadata;
        f->metadata = NULL;
        av_frame_remove_side_data(frame, AV_FRAME_DATA_DOVI_METADATA);
        if (!av_frame_new_side_data_from_buf(frame, AV_FRAME_DATA_DOVI_METADATA, buffer)) {
            av_buffer_unref(&buffer);
            return AVERROR(ENOMEM);
        }
        frame->color_range = AVCOL_RANGE_JPEG;
        frame->color_primaries = AVCOL_PRI_BT2020;
        frame->color_trc = AVCOL_TRC_SMPTE2084;
        frame->colorspace = AVCOL_SPC_IPT_C2;
        return 0;
    }
    av_log(avctx, AV_LOG_ERROR, "Profile 5 output has no matching RPU for PTS %"PRId64"\n",
           frame->pts);
    av_frame_unref(frame);
    return AVERROR_INVALIDDATA;
}
