// native/mpv/quest_atmos.h with FFmpeg's own E-AC-3 decoder and a made-up one in the headset's place.
// What is heard without speakers above has to be the ordinary sound to the last bit.
//
//     test_atmos FILE.eac3 [atmos]      atmos: the file is one, its own mark counts
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/opt.h>
#include <stdio.h>
#include <stdlib.h>

static int fake_send(AVCodecContext *c, const AVPacket *p);
static int fake_receive(AVCodecContext *c, AVFrame *f);
static void fake_flush(AVCodecContext *c);
static void fake_free(AVCodecContext **c);
#define avcodec_send_packet fake_send
#define avcodec_receive_frame fake_receive
#define avcodec_flush_buffers fake_flush
#define avcodec_free_context fake_free
#include "quest_atmos.h"
#undef avcodec_send_packet
#undef avcodec_receive_frame
#undef avcodec_flush_buffers
#undef avcodec_free_context

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "failed line %d (%s): %s\n", __LINE__, doing, #c); exit(1); } } while (0)
static const char *doing = "";
enum { MISSING, HEIGHTS, PLAIN, NEVER };
static int kind, delay, slots = 4, breaks = -1, forced = 1, opened, alive;
static AVPacket **packets;
static int total;
static double turned; // What the headset's decoder makes of a full sample, for the dialogue level of the file.

// The headset's decoder: takes `slots` packets at a time and is `delay` packets behind.
static struct { AVCodecContext *id, *real; AVPacket *in[64]; int count, given; bool eof; } sys;

static AVCodecContext *ordinary(void)
{
    const AVCodec *codec = avcodec_find_decoder_by_name("eac3");
    AVCodecContext *c = avcodec_alloc_context3(codec);
    c->pkt_timebase = (AVRational){1, 48000};
    CHECK(avcodec_open2(c, codec, NULL) >= 0);
    CHECK(av_opt_set_double(c, "drc_scale", 0, AV_OPT_SEARCH_CHILDREN) >= 0); // as mpv does
    return c;
}
static AVCodecContext *make(void *ctx, const AVCodecContext *from)
{
    CHECK(ctx == &sys && from->profile == AV_PROFILE_EAC3_DDP_ATMOS);
    opened++;
    if (kind == MISSING)
        return NULL;
    CHECK(!sys.id);
    sys.id = avcodec_alloc_context3(NULL);
    sys.real = ordinary();
    sys.given = 0;
    alive++;
    return sys.id;
}
static void empty(void)
{
    for (int i = 0; i < sys.count; i++)
        av_packet_free(&sys.in[i]);
    sys.count = 0;
    sys.eof = false;
}
static void fake_free(AVCodecContext **c)
{
    if (*c && *c == sys.id) {
        empty();
        avcodec_free_context(&sys.real);
        sys.id = NULL;
        alive--;
    }
    avcodec_free_context(c);
}
static void fake_flush(AVCodecContext *c)
{
    if (c == sys.id) {
        empty();
        c = sys.real;
    }
    avcodec_flush_buffers(c);
}
static int fake_send(AVCodecContext *c, const AVPacket *p)
{
    if (c != sys.id)
        return avcodec_send_packet(c, p);
    if (sys.eof)
        return AVERROR_EOF;
    if (!p) {
        sys.eof = true;
        return 0;
    }
    if (sys.count == slots)
        return AVERROR(EAGAIN);
    sys.in[sys.count++] = av_packet_clone(p);
    return 0;
}
static int fake_receive(AVCodecContext *c, AVFrame *f)
{
    if (c != sys.id) {
        int ret = avcodec_receive_frame(c, f);
        if (ret >= 0 && forced)
            c->profile = AV_PROFILE_EAC3_DDP_ATMOS;
        return ret;
    }
    if (sys.given == breaks)
        return AVERROR_EXTERNAL;
    if (kind == NEVER || (sys.count <= FFMIN(delay, slots - 1) && !(sys.eof && sys.count)))
        return sys.eof && !sys.count ? AVERROR_EOF : AVERROR(EAGAIN);
    AVPacket *p = sys.in[0];
    memmove(sys.in, sys.in + 1, --sys.count * sizeof(*sys.in));
    AVFrame *bed = av_frame_alloc();
    CHECK(avcodec_send_packet(sys.real, p) >= 0 && avcodec_receive_frame(sys.real, bed) >= 0);
    int extra = kind == HEIGHTS ? 4 : 0, wide = bed->ch_layout.nb_channels + extra;
    f->format = AV_SAMPLE_FMT_S16;
    f->nb_samples = bed->nb_samples;
    f->sample_rate = bed->sample_rate;
    f->pts = p->pts;
    av_channel_layout_from_mask(&f->ch_layout, bed->ch_layout.u.mask |
        (extra ? AV_CH_TOP_FRONT_LEFT | AV_CH_TOP_FRONT_RIGHT | AV_CH_TOP_BACK_LEFT | AV_CH_TOP_BACK_RIGHT : 0));
    CHECK(f->ch_layout.nb_channels == wide && av_frame_get_buffer(f, 0) >= 0);
    for (int n = 0; n < f->nb_samples; n++)
        for (int i = 0; i < wide; i++)
            ((int16_t *)f->data[0])[n * wide + i] = i < wide - extra ? av_clip_int16(lrint(((float *)bed->extended_data[i])[n] * turned)) : 77;
    av_frame_free(&bed);
    av_packet_free(&p);
    sys.given++;
    return 0;
}

struct sound { AVFrame *frame[4096]; int count, ends; };
static void silence(struct sound *s)
{
    for (int i = 0; i < s->count; i++)
        av_frame_free(&s->frame[i]);
    s->count = s->ends = 0;
}
struct track { struct quest_atmos atmos; AVCodecContext *avctx; const char *news; int64_t longest; };
static void begin(struct track *t)
{
    memset(t, 0, sizeof(*t));
    t->avctx = ordinary();
    quest_atmos_start(&t->atmos, t->avctx);
}
static void finish(struct track *t)
{
    quest_atmos_free(&t->atmos);
    fake_free(&t->avctx);
    CHECK(!alive);
}
// As mpv's lavc_process() and ad_lavc do it. Stops after `limit` sounds, or at the end of the track.
static void play(struct track *t, struct sound *s, int from, int to, int limit)
{
    AVFrame *f = av_frame_alloc();
    for (int at = from, turns = 0;; turns++) {
        CHECK(turns < 20000);
        int64_t since = av_gettime_relative();
        int ret = quest_atmos_receive(&t->atmos, &t->avctx, f, make, &sys);
        t->longest = FFMAX(t->longest, av_gettime_relative() - since);
        const char *news = quest_atmos_news(&t->atmos);
        if (news)
            t->news = news;
        if (ret >= 0) {
            CHECK(f->buf[0]);
            CHECK(s->count < 4096);
            s->frame[s->count++] = f;
            f = av_frame_alloc();
            if (s->count == limit)
                break;
        } else if (ret == AVERROR_EOF) {
            CHECK(at == to + 1);
            s->ends++;
            fake_flush(t->avctx);
            break;
        } else {
            CHECK(ret == AVERROR(EAGAIN));
            CHECK(at <= to); // Not one more packet after the end: it would wait for ever.
            CHECK(quest_atmos_send(&t->atmos, &t->avctx, at < to ? packets[at] : NULL) >= 0);
            at++;
        }
    }
    av_frame_free(&f);
}
static void seek(struct track *t)
{
    fake_flush(t->avctx);
    quest_atmos_reset(&t->atmos);
}
static void plain(struct sound *s, int from, int to)
{
    AVCodecContext *c = ordinary();
    for (int i = from; i < to; i++) {
        AVFrame *f = av_frame_alloc();
        CHECK(avcodec_send_packet(c, packets[i]) >= 0 && avcodec_receive_frame(c, f) >= 0);
        s->frame[s->count++] = f;
    }
    avcodec_free_context(&c);
}
static bool same(const struct sound *a, const struct sound *b)
{
    if (a->count != b->count)
        return false;
    for (int i = 0; i < a->count; i++) {
        const AVFrame *x = a->frame[i], *y = b->frame[i];
        if (x->pts != y->pts || x->nb_samples != y->nb_samples || av_channel_layout_compare(&x->ch_layout, &y->ch_layout))
            return false;
        for (int c = 0; c < x->ch_layout.nb_channels; c++)
            if (memcmp(x->extended_data[c], y->extended_data[c], x->nb_samples * 4))
                return false;
    }
    return true;
}
static bool above(const AVFrame *f) { return f->format == AV_SAMPLE_FMT_S16; }
// The ordinary channels of both are as loud, but for the rounding to 16 bits and what was cut off at full scale.
static void level(const struct sound *system, const struct sound *ordinary)
{
    for (int k = 0; k < system->count; k++) {
        const AVFrame *x = system->frame[k], *y = ordinary->frame[k];
        int wide = x->ch_layout.nb_channels, bed = y->ch_layout.nb_channels;
        for (int n = 0; n < x->nb_samples; n++)
            for (int i = 0; i < bed; i++) {
                double want = ((float *)y->extended_data[i])[n] * 32767, whole = want * turned / 32767;
                if (fabs(whole) < 32700)
                    CHECK(fabs(((int16_t *)x->data[0])[n * wide + i] - want) < 1 + .6 * 32767 / turned);
            }
    }
}
// FFmpeg's decoder fills gaps with noise that goes on from where it was before a seek: only the sums are alike.
static void loudness(const struct sound *system, const struct sound *ordinary)
{
    for (int i = 0; i < ordinary->frame[0]->ch_layout.nb_channels; i++) {
        double a = 0, b = 0;
        for (int k = 0; k < system->count; k++)
            for (int n = 0, wide = system->frame[k]->ch_layout.nb_channels; n < system->frame[k]->nb_samples; n++) {
                double want = ((float *)ordinary->frame[k]->extended_data[i])[n];
                if (fabs(want) * turned > 32000) // The headset's decoder ran into full scale here.
                    continue;
                a += pow(((int16_t *)system->frame[k]->data[0])[n * wide + i], 2);
                b += pow(want * 32767, 2);
            }
        a = sqrt(a / system->count / 1536);
        b = sqrt(b / system->count / 1536);
        if (fabs(a - b) >= .03 * b + 2)
            fprintf(stderr, "channel %d: %.1f instead of %.1f\n", i, a, b);
        CHECK(fabs(a - b) < .03 * b + 2);
    }
}

int main(int argc, char **argv)
{
    CHECK(argc > 1);
    AVFormatContext *in = NULL;
    CHECK(avformat_open_input(&in, argv[1], NULL, NULL) >= 0 && avformat_find_stream_info(in, NULL) >= 0);
    packets = calloc(400, sizeof(*packets));
    AVPacket *next = av_packet_alloc();
    for (; total < 400 && av_read_frame(in, next) >= 0; next = av_packet_alloc()) {
        next->pts = next->dts = total * INT64_C(1536);
        packets[total++] = next;
    }
    av_packet_free(&next);
    avformat_close_input(&in);
    CHECK(total >= 60);
    int dialogue = (packets[0]->data[5] & 7) << 2 | packets[0]->data[6] >> 6;
    turned = 32767 * pow(10, ((dialogue ? dialogue : 31) - QUEST_ATMOS_DIALOGUE) / 20.);
    printf("dialogue at -%d\n", dialogue);
    static struct sound want, got;
    struct track t;
    int cases = 0;
    const int lengths[] = {1, 2, 3, 5, 11, 12, 13, 14, 40};

    doing = "a track without Atmos";
    forced = 0;
    if (argc < 3) {
        begin(&t); play(&t, &got, 0, 40, 0); plain(&want, 0, 40);
        CHECK(same(&got, &want) && !opened && !t.news && got.ends == 1 && t.atmos.state == QUEST_ATMOS_NONE);
        finish(&t); silence(&got); silence(&want); cases++;
        forced = 1;
    }

    doing = "no such decoder";
    kind = MISSING;
    for (int i = 0; i < 9; i++, cases++) {
        atomic_store(&quest_atmos_useless, false); opened = 0;
        begin(&t); play(&t, &got, 0, lengths[i], 0); plain(&want, 0, lengths[i]);
        CHECK(same(&got, &want) && opened == 1 && got.ends == 1 && !strcmp(t.news, "none on this headset"));
        finish(&t); silence(&got);
        begin(&t); play(&t, &got, 0, lengths[i], 0); // The next film does not ask again.
        CHECK(same(&got, &want) && opened == 1 && !t.news);
        finish(&t); silence(&got); silence(&want);
    }

    for (kind = HEIGHTS; kind <= PLAIN; kind++)
        for (slots = 1; slots <= 16; slots *= 4)
            for (delay = 0; delay <= 8; delay += 2)
                for (int i = 0; i < 9; i++, cases++) {
                    doing = kind == HEIGHTS ? "speakers above" : "no speakers above";
                    atomic_store(&quest_atmos_useless, false); opened = 0;
                    begin(&t); play(&t, &got, 0, lengths[i], 0); plain(&want, 0, lengths[i]);
                    CHECK(opened == 1 && got.ends == 1 && t.longest < 900000);
                    if (kind == PLAIN) {
                        CHECK(same(&got, &want) && !strcmp(t.news, "no speakers above") && atomic_load(&quest_atmos_useless));
                    } else {
                        CHECK(!strcmp(t.news, "chosen") && got.count == lengths[i] && t.avctx->profile == AV_PROFILE_EAC3_DDP_ATMOS);
                        for (int k = 0; k < got.count; k++)
                            CHECK(above(got.frame[k]) && got.frame[k]->pts == k * 1536);
                        level(&got, &want);
                        // Played again after its end, with the decoder that was chosen.
                        silence(&got); play(&t, &got, 0, lengths[i], 0);
                        CHECK(got.count == lengths[i] && above(got.frame[0]) && opened == 1);
                    }
                    finish(&t); silence(&got); silence(&want);
                }

    slots = 4; delay = 2;
    doing = "a decoder that never answers";
    kind = NEVER;
    atomic_store(&quest_atmos_useless, false);
    begin(&t); play(&t, &got, 0, 60, 0); plain(&want, 0, 60);
    CHECK(same(&got, &want) && !strcmp(t.news, "too slow") && atomic_load(&quest_atmos_useless));
    printf("never answers: given up after %.2f s\n", t.longest / 1e6);
    CHECK(t.longest < 1500000);
    finish(&t); silence(&got); silence(&want); cases++;

    doing = "breaks down";
    kind = HEIGHTS;
    for (breaks = 0; breaks <= 20; breaks += 5, cases++) {
        atomic_store(&quest_atmos_useless, false);
        begin(&t); play(&t, &got, 0, 60, 0); plain(&want, 0, 60);
        CHECK(got.ends == 1 && t.atmos.state == QUEST_ATMOS_NONE && !atomic_load(&quest_atmos_useless));
        if (!breaks) {
            CHECK(same(&got, &want) && !strcmp(t.news, "failed"));
        } else {
            CHECK(!strcmp(t.news, "stopped working"));
            for (int k = 1; k < got.count; k++)
                CHECK(got.frame[k]->pts > got.frame[k - 1]->pts && above(got.frame[k]) == (k < breaks));
            // No more is lost than what it had been given and kept to itself.
            CHECK(got.count >= 60 - slots - 1 && got.frame[got.count - 1]->pts == 59 * 1536);
        }
        finish(&t); silence(&got); silence(&want);
    }
    breaks = -1;

    doing = "a seek at any moment";
    for (kind = HEIGHTS; kind <= PLAIN; kind++)
        for (int heard = 0; heard <= 16; heard++, cases++) {
            atomic_store(&quest_atmos_useless, false);
            begin(&t);
            if (heard) {
                play(&t, &got, 0, 60, heard);
            } else { // While it is being tried.
                AVFrame *f = av_frame_alloc();
                CHECK(quest_atmos_send(&t.atmos, &t.avctx, packets[0]) >= 0);
                CHECK(quest_atmos_receive(&t.atmos, &t.avctx, f, make, &sys) == AVERROR(EAGAIN));
                CHECK(quest_atmos_send(&t.atmos, &t.avctx, packets[1]) >= 0);
                av_frame_free(&f);
            }
            silence(&got);
            seek(&t); play(&t, &got, 30, 60, 0); plain(&want, 30, 60);
            CHECK(got.count == 30 && got.ends == 1 && got.frame[0]->pts == 30 * 1536);
            if (kind == PLAIN) CHECK(same(&got, &want));
            else for (int k = 0; k < 30; k++) CHECK(above(got.frame[k]) && got.frame[k]->pts == (30 + k) * 1536);
            if (kind == HEIGHTS)
                loudness(&got, &want);
            finish(&t); silence(&got); silence(&want);
        }

    for (int i = 0; i < total; i++)
        av_packet_free(&packets[i]);
    free(packets);
    printf("Atmos choice: %d cases passed%s\n", cases, argc < 3 ? "" : " with the file's own mark");
    return 0;
}
