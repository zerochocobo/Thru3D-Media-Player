// Host check of FFmpeg patch 0016: the real receive functions of mediacodecdec.c (drain_functions.inc,
// extracted by test_mediacodec_drain.sh) against a scripted decoder. EOF is queued after the packets
// run out; the script says what each later output request answers.
#include <errno.h>
#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

#define AVERROR(e) (-(e))
#define AVERROR_EOF (-0x20464f45)
#define AVERROR_EXTERNAL (-0x20545845)
#define AV_LOG_ERROR 0
#define AV_LOG_WARNING 1
#define AV_LOG_VERBOSE 2
#define AV_PIX_FMT_NONE 0
typedef struct { void *data; int size; } AVPacket;
typedef struct { int id; } AVFrame;
typedef struct { void *priv_data; } AVCodecContext;
typedef struct { int enabled; } QuestDoviContext;
typedef struct { void *codec; int draining, eos, current_input_buffer; } MediaCodecDecContext;
typedef struct {
    MediaCodecDecContext *ctx;
    AVPacket buffered_pkt;
    int delay_flush, amlogic_mpeg2_api23_workaround;
    QuestDoviContext quest_dovi;
    int quest_stalled, quest_emulate_stall, quest_output_seen, quest_fed;
} MediaCodecContext;
#define QUEST_FEED_STALL_US INT64_C(3000000)
#define QUEST_DRAIN_US INT64_C(3000000)

// Script: F the output format changed, E an empty buffer, T one second without output, P a picture,
// S the end of stream flag, X a decoder error. The last letter repeats.
static const char *script;
static int packets, pictures, requests, flushes;
static int64_t clock_us;
static void av_log(void *c, int level, const char *format, ...) { (void)c; (void)level; (void)format; }
static int64_t av_gettime_relative(void) { return clock_us += 10; }
__attribute__((unused)) static void av_usleep(unsigned us) { clock_us += us; }
static int ff_mediacodec_dec_is_flushing(AVCodecContext *a, MediaCodecDecContext *s) { (void)a; (void)s; return 0; }
static int ff_mediacodec_dec_flush(AVCodecContext *a, MediaCodecDecContext *s) { (void)a; s->draining = 0; s->eos = 0; flushes++; return 1; }
static void quest_dovi_flush(QuestDoviContext *s) { (void)s; }
static ssize_t ff_AMediaCodec_dequeueInputBuffer(void *c, int64_t t) { (void)c; (void)t; return 0; }
static int ff_AMediaCodec_infoTryAgainLater(void *c, ssize_t i) { (void)c; return i == -1; }
static int quest_dovi_frame(QuestDoviContext *s, AVCodecContext *a, AVFrame *f, int ret) { (void)s; (void)a; (void)f; return ret; }
static int quest_dovi_packet(QuestDoviContext *s, AVCodecContext *a, AVPacket *p) { (void)s; (void)a; (void)p; return 0; }
static int quest_fel_delay(QuestDoviContext *s, AVPacket *p, int ret) { (void)s; (void)p; return ret; }
static int quest_skip_packet(AVCodecContext *a, MediaCodecContext *s, AVPacket *p) { (void)a; (void)s; (void)p; return 0; }
static void av_packet_unref(AVPacket *p) { p->data = NULL; p->size = 0; }
static char byte;

static int ff_decode_get_packet(AVCodecContext *a, AVPacket *p)
{
    (void)a;
    if (!packets)
        return AVERROR_EOF;
    packets--;
    p->data = &byte;
    p->size = 1;
    return 0;
}

static int ff_mediacodec_dec_send(AVCodecContext *a, MediaCodecDecContext *s, AVPacket *p, bool wait)
{
    (void)a; (void)wait;
    if (s->draining && s->eos)
        return AVERROR_EOF;
    if (!p->size) {
        if (s->draining)
            return AVERROR(EAGAIN);
        s->draining = 1;
        s->current_input_buffer = -1;
        return 0;
    }
    s->current_input_buffer = -1;
    return p->size;
}

static int ff_mediacodec_dec_receive(AVCodecContext *a, MediaCodecDecContext *s, AVFrame *f, bool wait)
{
    (void)a; (void)wait;
    if (s->draining && s->eos)
        return AVERROR_EOF;
    if (!s->draining)
        return AVERROR(EAGAIN); // fewer pictures than the output delay: nothing before the end
    requests++;
    char step = *script;
    if (script[1])
        script++;
    switch (step) {
    case 'P': f->id = ++pictures; return 0;
    case 'S': s->eos = 1; return AVERROR_EOF;
    case 'X': return AVERROR_EXTERNAL;
    case 'T': clock_us += 1000000; return AVERROR(EAGAIN);
    default: return AVERROR(EAGAIN);
    }
}

#include "drain_functions.inc"

static int failed;

// MPV's side of it: the end of stream is sent once, so an EAGAIN after it is the hang.
static void run(const char *name, const char *steps, int want_pictures, int want_end, int max_ms)
{
    MediaCodecDecContext decoder = { .current_input_buffer = -1 };
    MediaCodecContext priv = { .ctx = &decoder };
    AVCodecContext avctx = { &priv };
    AVFrame frame;
    int ret;
    script = steps; packets = 11; pictures = 0; requests = 0; clock_us = 0;
    while ((ret = mediacodec_receive_frame(&avctx, &frame)) >= 0) {}
    int again = ret == AVERROR_EOF ? ret : mediacodec_receive_frame(&avctx, &frame);
    int ok = ret == want_end && again == want_end && pictures == want_pictures && clock_us <= max_ms * INT64_C(1000);
    printf("%s %-34s pictures=%d end=%s after %" PRId64 " ms\n", ok ? "ok  " : "FAIL", name, pictures,
           ret == AVERROR_EOF ? "eof" : ret == AVERROR(EAGAIN) ? "EAGAIN (hang)" : "error", clock_us / 1000);
    failed |= !ok;
}

// A decoder that was given nothing keeps what it learned at its start; one that was fed is flushed, once.
static void run_flush(const char *name, int fed, int want)
{
    MediaCodecDecContext decoder = { .current_input_buffer = -1 };
    MediaCodecContext priv = { .ctx = &decoder };
    AVCodecContext avctx = { &priv };
    AVFrame frame;
    script = "FPS"; packets = fed; flushes = 0;
    if (fed)
        mediacodec_receive_frame(&avctx, &frame);
    mediacodec_decode_flush(&avctx);
    mediacodec_decode_flush(&avctx);
    printf("%s %-34s flushes=%d\n", flushes == want ? "ok  " : "FAIL", name, flushes);
    failed |= flushes != want;
}

int main(void)
{
    run_flush("flush before any packet", 0, 0);
    run_flush("flush after a packet", 1, 1);
    run("format, then the pictures", "FPPPPPPPPPPPS", 11, AVERROR_EOF, 100);
    run("no format answer", "PPPPPPPPPPPS", 11, AVERROR_EOF, 100);
    run("format again and empty buffers", "FEPFEPES", 2, AVERROR_EOF, 100);
    run("slow first picture", "FTTPPS", 2, AVERROR_EOF, 2100);
    run("ends without a picture", "FS", 0, AVERROR_EOF, 100);
    run("never answers", "FT", 0, AVERROR_EXTERNAL, 3200);
    run("stops after some pictures", "FPPT", 2, AVERROR_EOF, 3200);
    run("decoder error", "FX", 0, AVERROR_EXTERNAL, 100);
    return failed;
}
