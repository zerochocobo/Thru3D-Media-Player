/*
 * Thru3D: frame-sequential stereo (eyes alternate frame by frame) to full
 * side-by-side, left eye first, at half the frame rate.
 *
 * A frame's eye comes from its place on the source's frame grid, never from the
 * order frames arrive in: a seek can land on either eye, and a decoder that is
 * behind skips pictures. The caller measures the grid (first presentation time
 * and frame rate) once per file; a first-eye frame waits for the frame that
 * directly follows it, and any frame without its partner is dropped.
 */
#include <math.h>

#include "libavutil/imgutils.h"
#include "libavutil/opt.h"
#include "libavutil/pixdesc.h"
#include "avfilter.h"
#include "filters.h"
#include "video.h"

typedef struct Thru3DFS3DContext {
    const AVClass *class;
    double start;          /* seconds: presentation time of the file's first frame */
    AVRational fps;        /* source frame rate, both eyes together */
    int first;             /* 0: even grid positions are the left eye, 1: the right eye */
    AVFrame *held;         /* first frame of a pair, waiting for its partner */
    int64_t held_index;
    int planes;
    int plane_bytes[4], plane_rows[4];
    uint64_t pairs, unpaired;
} Thru3DFS3DContext;

#define OFFSET(x) offsetof(Thru3DFS3DContext, x)
#define FLAGS AV_OPT_FLAG_VIDEO_PARAM | AV_OPT_FLAG_FILTERING_PARAM
static const AVOption thru3d_fs3d_options[] = {
    { "start", "presentation time of the first source frame, seconds", OFFSET(start), AV_OPT_TYPE_DOUBLE, {.dbl = 0}, -1e9, 1e9, FLAGS },
    { "fps", "source frame rate (0: the input link's)", OFFSET(fps), AV_OPT_TYPE_RATIONAL, {.dbl = 0}, 0, 1000, FLAGS },
    { "first", "eye of the first source frame", OFFSET(first), AV_OPT_TYPE_INT, {.i64 = 0}, 0, 1, FLAGS, .unit = "first" },
    { "left", NULL, 0, AV_OPT_TYPE_CONST, {.i64 = 0}, 0, 0, FLAGS, .unit = "first" },
    { "right", NULL, 0, AV_OPT_TYPE_CONST, {.i64 = 1}, 0, 0, FLAGS, .unit = "first" },
    { NULL }
};
AVFILTER_DEFINE_CLASS(thru3d_fs3d);

/* Whole-byte samples only, so an eye is a byte range of every row. */
static const enum AVPixelFormat thru3d_fs3d_formats[] = {
    AV_PIX_FMT_YUV420P, AV_PIX_FMT_YUVJ420P, AV_PIX_FMT_NV12, AV_PIX_FMT_NV21,
    AV_PIX_FMT_YUV420P10, AV_PIX_FMT_P010, AV_PIX_FMT_YUV422P, AV_PIX_FMT_YUV422P10,
    AV_PIX_FMT_YUV444P, AV_PIX_FMT_YUV444P10, AV_PIX_FMT_GRAY8,
    AV_PIX_FMT_NONE
};

static int thru3d_fs3d_config(AVFilterLink *outlink)
{
    AVFilterContext *ctx = outlink->src;
    AVFilterLink *inlink = ctx->inputs[0];
    Thru3DFS3DContext *s = ctx->priv;
    FilterLink *in = ff_filter_link(inlink), *out = ff_filter_link(outlink);
    const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get(inlink->format);

    if (s->fps.num <= 0 || s->fps.den <= 0) s->fps = in->frame_rate;
    if (s->fps.num <= 0 || s->fps.den <= 0) {
        av_log(ctx, AV_LOG_ERROR, "Frame-sequential pairing needs the source frame rate\n");
        return AVERROR(EINVAL);
    }
    if (!desc || inlink->w < 2 || (inlink->w & 1) || inlink->w > 8192) {
        av_log(ctx, AV_LOG_ERROR, "Unsupported eye width %d\n", inlink->w);
        return AVERROR(EINVAL);
    }
    s->planes = av_pix_fmt_count_planes(inlink->format);
    for (int p = 0; p < s->planes; p++) {
        int chroma = p == 1 || p == 2;
        s->plane_bytes[p] = av_image_get_linesize(inlink->format, inlink->w, p);
        s->plane_rows[p] = chroma ? AV_CEIL_RSHIFT(inlink->h, desc->log2_chroma_h) : inlink->h;
        if (s->plane_bytes[p] <= 0) return AVERROR(EINVAL);
    }
    outlink->w = inlink->w * 2;
    outlink->h = inlink->h;
    outlink->time_base = inlink->time_base;
    outlink->sample_aspect_ratio = inlink->sample_aspect_ratio;
    out->frame_rate = av_mul_q(s->fps, (AVRational){1, 2});
    return 0;
}

static int thru3d_fs3d_frame(AVFilterLink *inlink, AVFrame *frame)
{
    AVFilterContext *ctx = inlink->dst;
    AVFilterLink *outlink = ctx->outputs[0];
    Thru3DFS3DContext *s = ctx->priv;
    const AVFrame *left, *right;
    AVFrame *out;
    int64_t index;
    int ret;

    if (frame->pts == AV_NOPTS_VALUE || frame->width != inlink->w || frame->height != inlink->h) {
        av_frame_free(&frame);
        s->unpaired++;
        return 0;
    }
    index = llrint((frame->pts * av_q2d(inlink->time_base) - s->start) * av_q2d(s->fps));
    if (!(index & 1)) {
        if (s->held) s->unpaired++;
        av_frame_free(&s->held);
        s->held = frame;
        s->held_index = index;
        return 0;
    }
    if (!s->held || s->held_index != index - 1) {
        if (s->held) s->unpaired++;
        av_frame_free(&s->held);
        av_frame_free(&frame);
        s->unpaired++;
        return 0;
    }
    out = ff_get_video_buffer(outlink, outlink->w, outlink->h);
    if (!out) {
        av_frame_free(&frame);
        return AVERROR(ENOMEM);
    }
    /* The pair is shown from the first frame's time for both frames' duration. */
    ret = av_frame_copy_props(out, s->held);
    if (ret < 0) {
        av_frame_free(&out);
        av_frame_free(&frame);
        return ret;
    }
    out->duration = frame->pts > s->held->pts ? 2 * (frame->pts - s->held->pts) : 0;
    av_frame_remove_side_data(out, AV_FRAME_DATA_STEREO3D);
    left = s->first ? frame : s->held;
    right = s->first ? s->held : frame;
    for (int p = 0; p < s->planes; p++) {
        av_image_copy_plane(out->data[p], out->linesize[p], left->data[p], left->linesize[p],
                            s->plane_bytes[p], s->plane_rows[p]);
        av_image_copy_plane(out->data[p] + s->plane_bytes[p], out->linesize[p], right->data[p], right->linesize[p],
                            s->plane_bytes[p], s->plane_rows[p]);
    }
    av_frame_free(&s->held);
    av_frame_free(&frame);
    s->pairs++;
    return ff_filter_frame(outlink, out);
}

static av_cold void thru3d_fs3d_uninit(AVFilterContext *ctx)
{
    Thru3DFS3DContext *s = ctx->priv;
    av_frame_free(&s->held);
    if (s->pairs || s->unpaired)
        av_log(ctx, AV_LOG_VERBOSE, "frame-sequential pairs %"PRIu64", unpaired frames %"PRIu64"\n", s->pairs, s->unpaired);
}

static const AVFilterPad thru3d_fs3d_inputs[] = {
    { .name = "default", .type = AVMEDIA_TYPE_VIDEO, .filter_frame = thru3d_fs3d_frame },
};
static const AVFilterPad thru3d_fs3d_outputs[] = {
    { .name = "default", .type = AVMEDIA_TYPE_VIDEO, .config_props = thru3d_fs3d_config },
};

const FFFilter ff_vf_thru3d_fs3d = {
    .p.name        = "thru3d_fs3d",
    .p.description = NULL_IF_CONFIG_SMALL("Pair frame-sequential stereo frames into full side-by-side."),
    .p.priv_class  = &thru3d_fs3d_class,
    .priv_size     = sizeof(Thru3DFS3DContext),
    .uninit        = thru3d_fs3d_uninit,
    FILTER_INPUTS(thru3d_fs3d_inputs),
    FILTER_OUTPUTS(thru3d_fs3d_outputs),
    FILTER_PIXFMTS_ARRAY(thru3d_fs3d_formats),
};
