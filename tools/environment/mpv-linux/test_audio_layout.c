// Exercise the exact header installed by 0013 and the real mpv frame importer.
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include "audio/aframe.h"
#include "audio/quest_layout.h"
#include "mpv_talloc.h"

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "failed line %d: %s\n", __LINE__, #c); exit(1); } } while (0)

static void imported(AVFrame *frame)
{
    struct mp_aframe *af = mp_aframe_from_avframe(frame);
    CHECK(af);
    CHECK(mp_aframe_get_size(af) == frame->nb_samples);
    talloc_free(af);
}

static uint8_t *address(AVFrame *f, int i, int n)
{
    int width = av_get_bytes_per_sample(f->format);
    return av_sample_fmt_is_planar(f->format) ? f->extended_data[i] + n * width :
        f->data[0] + (n * f->ch_layout.nb_channels + i) * width;
}

// Verify by independently resolving each source speaker in the destination.
static void verify(AVFrame *before, AVFrame *after)
{
    CHECK(after->ch_layout.order == AV_CHANNEL_ORDER_NATIVE);
    CHECK(after->ch_layout.nb_channels == before->ch_layout.nb_channels);
    CHECK(after->nb_samples == before->nb_samples && after->format == before->format);
    CHECK(after->pts == before->pts && after->duration == before->duration);
    CHECK(after->sample_rate == before->sample_rate && av_frame_is_writable(after));
    for (int i = 0; i < before->ch_layout.nb_channels; i++) {
        enum AVChannel id = av_channel_layout_channel_from_index(&before->ch_layout, i);
        int dst = av_channel_layout_index_from_channel(&after->ch_layout, id);
        CHECK(dst >= 0);
        for (int n = 0; n < before->nb_samples; n++)
            CHECK(!memcmp(address(before, i, n), address(after, dst, n),
                          av_get_bytes_per_sample(before->format)));
    }
    imported(after);
}

static void synthetic(void)
{
    static const enum AVChannel ids[] = {
        AV_CHAN_FRONT_RIGHT, AV_CHAN_FRONT_LEFT, AV_CHAN_FRONT_CENTER,
        AV_CHAN_LOW_FREQUENCY, AV_CHAN_SIDE_LEFT, AV_CHAN_SIDE_RIGHT,
        AV_CHAN_BACK_LEFT, AV_CHAN_BACK_RIGHT,
    };
    struct quest_audio_layout s = {0};
    int cases = 0;
    for (int fmt = AV_SAMPLE_FMT_U8; fmt <= AV_SAMPLE_FMT_S64P; fmt++) {
        for (int ch = 1; ch <= 8; ch++) {
            for (int round = 0; round < 3; round++) {
                AVFrame *f = av_frame_alloc();
                CHECK(f && av_channel_layout_custom_init(&f->ch_layout, ch) == 0);
                for (int i = 0; i < ch; i++)
                    f->ch_layout.u.map[i].id = ids[round == 2 ? ch - 1 - i : i];
                f->nb_samples = round == 0 ? 101 : 257;
                f->format = fmt;
                f->sample_rate = 44100;
                f->pts = 321;
                f->duration = 123;
                CHECK(av_frame_get_buffer(f, 0) == 0);
                for (int i = 0; i < ch; i++)
                    for (int n = 0; n < f->nb_samples; n++)
                        memset(address(f, i, n), i * 19 + n, av_get_bytes_per_sample(fmt));
                AVFrameSideData *skip = av_frame_new_side_data(f, AV_FRAME_DATA_SKIP_SAMPLES, 10);
                CHECK(skip);
                memset(skip->data, 13, 10);
                size_t size;
                AVDownmixMatrix *m = av_downmix_matrix_alloc(AV_DOWNMIX_TYPE_LORO, ch, &size);
                CHECK(m);
                for (int r = 0; r < 2; r++)
                    for (int i = 0; i < ch; i++)
                        *av_downmix_matrix_coeff(m, r, i) = r * 100 + i;
                AVFrameSideData *matrix = av_frame_new_side_data(f, AV_FRAME_DATA_DOWNMIX_MATRIX, size);
                CHECK(matrix);
                memcpy(matrix->data, m, size);
                av_free(m);
                AVFrame *before = av_frame_clone(f);
                CHECK(before);
                quest_configure(&s, f);
                CHECK(!s.reject && quest_should_report(&s) == (round == 0 || (round == 2 && ch > 1)));
                CHECK(quest_reorder(&s, f) && !s.dropped_matrix);
                verify(before, f);
                CHECK(!memcmp(av_frame_get_side_data(f, AV_FRAME_DATA_SKIP_SAMPLES)->data,
                              av_frame_get_side_data(before, AV_FRAME_DATA_SKIP_SAMPLES)->data, 10));
                m = (AVDownmixMatrix *)av_frame_get_side_data(f, AV_FRAME_DATA_DOWNMIX_MATRIX)->data;
                for (int i = 0; i < ch; i++) {
                    int dst = av_channel_layout_index_from_channel(&f->ch_layout, before->ch_layout.u.map[i].id);
                    CHECK(*av_downmix_matrix_coeff(m, 1, dst) == 100 + i);
                }
                av_frame_free(&f);
                av_frame_free(&before);
                cases++;
            }
        }
    }

    AVFrame *bad = av_frame_alloc();
    CHECK(bad && av_channel_layout_custom_init(&bad->ch_layout, 2) == 0);
    bad->ch_layout.u.map[0].id = bad->ch_layout.u.map[1].id = AV_CHAN_FRONT_LEFT;
    quest_configure(&s, bad);
    CHECK(!strcmp(s.reject, "duplicate") && !quest_should_report(&s));
    bad->ch_layout.u.map[1].id = AV_CHAN_UNKNOWN;
    quest_configure(&s, bad);
    CHECK(!strcmp(s.reject, "unknown") && !quest_should_report(&s));
    quest_configure(&s, bad);
    CHECK(quest_should_report(&s) && !quest_should_report(&s));
    av_channel_layout_uninit(&bad->ch_layout);
    CHECK(av_channel_layout_custom_init(&bad->ch_layout, 9) == 0);
    quest_configure(&s, bad);
    CHECK(!strcmp(s.reject, "too_many"));
    av_channel_layout_uninit(&bad->ch_layout);
    bad->ch_layout = (AVChannelLayout){.order=AV_CHANNEL_ORDER_UNSPEC, .nb_channels=6};
    quest_configure(&s, bad);
    char roles[QUEST_ROLES_SIZE];
    CHECK(!s.reject && !strcmp(quest_roles(&bad->ch_layout, roles), "NONE"));
    av_frame_free(&bad);
    quest_layout_clear(&s);
    printf("synthetic: %d packed/planar cases, side data, duplicate/unknown/oversize and unspecified passed\n", cases);
}

// Keep a preceding output alive while a seek/format change retires its pool.
static void queued_output(void)
{
    struct quest_audio_layout s = {0};
    AVFrame *f = av_frame_alloc();
    CHECK(f && av_channel_layout_custom_init(&f->ch_layout, 2) == 0);
    f->ch_layout.u.map[0].id = AV_CHAN_FRONT_RIGHT;
    f->ch_layout.u.map[1].id = AV_CHAN_FRONT_LEFT;
    f->nb_samples = 37;
    f->sample_rate = 192000;
    f->format = AV_SAMPLE_FMT_S16P;
    CHECK(av_frame_get_buffer(f, 0) == 0);
    memset(f->data[0], 0x3A, 74);
    memset(f->data[1], 0xC2, 74);
    CHECK(av_frame_new_side_data(f, AV_FRAME_DATA_DOWNMIX_MATRIX, 1));
    AVFrame *ref = av_frame_clone(f);
    CHECK(ref);
    quest_configure(&s, f);
    CHECK(quest_reorder(&s, f) && s.dropped_matrix);
    CHECK(!av_frame_get_side_data(f, AV_FRAME_DATA_DOWNMIX_MATRIX));
    CHECK(av_frame_get_side_data(ref, AV_FRAME_DATA_DOWNMIX_MATRIX));
    AVFrame *next = av_frame_clone(ref);
    CHECK(next);
    next->sample_rate = 96000;
    quest_configure(&s, next);
    CHECK(!s.dropped_matrix && !s.pool && quest_reorder(&s, next));
    CHECK(f->buf[0]->data != next->buf[0]->data);
    quest_layout_clear(&s);
    verify(ref, f);
    av_frame_free(&next);
    av_frame_free(&f);
    av_frame_free(&ref);
    printf("queued output survives reset, bad matrix discarded on output only\n");
}

static void read_clip(const char *path, int second, enum AVChannelOrder expected)
{
    AVFormatContext *fmt = NULL;
    CHECK(avformat_open_input(&fmt, path, NULL, NULL) >= 0);
    CHECK(avformat_find_stream_info(fmt, NULL) >= 0);
    int track = av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    CHECK(track >= 0);
    AVStream *st = fmt->streams[track];
    const AVCodec *dec = avcodec_find_decoder(st->codecpar->codec_id);
    CHECK(dec);
    AVCodecContext *ctx = avcodec_alloc_context3(dec);
    AVPacket *pkt = av_packet_alloc();
    AVFrame *frame = av_frame_alloc();
    CHECK(ctx && pkt && frame);
    CHECK(avcodec_parameters_to_context(ctx, st->codecpar) == 0);
    ctx->pkt_timebase = st->time_base;
    ctx->flags2 |= AV_CODEC_FLAG2_SKIP_MANUAL;
    CHECK(avcodec_open2(ctx, dec, NULL) == 0);
    if (second)
        CHECK(av_seek_frame(fmt, track, av_rescale_q(second, (AVRational){1, 1},
                                                     st->time_base), AVSEEK_FLAG_BACKWARD) >= 0);

    int reports = 0, accepted = 0, frames = 0, samples = 0;
    struct quest_audio_layout s = {0};
    while (samples < 480000 && av_read_frame(fmt, pkt) >= 0) {
        if (pkt->stream_index == track) {
            CHECK(avcodec_send_packet(ctx, pkt) == 0);
            while (avcodec_receive_frame(ctx, frame) == 0) {
                CHECK(frame->ch_layout.order == expected);
                frames++;
                samples += frame->nb_samples;
                quest_configure(&s, frame);
                if (quest_should_report(&s)) {
                    char roles[QUEST_ROLES_SIZE];
                    reports++;
                    printf("target=%d order=%s roles=%s reason=%s ", second,
                           quest_order_name(s.order), quest_roles(&frame->ch_layout, roles),
                           s.reject ? s.reject : "none");
                    if (s.reject) CHECK(frames == 2);
                }
                if (expected == AV_CHANNEL_ORDER_AMBISONIC) {
                    CHECK(s.reject && !strcmp(s.reject, "ambisonic"));
                } else if (expected == AV_CHANNEL_ORDER_CUSTOM) {
                    AVFrame *ref = av_frame_clone(frame);
                    struct mp_chmap map;
                    CHECK(ref && quest_stream_map(&map, &ref->ch_layout));
                    CHECK(!s.reject && quest_reorder(&s, frame));
                    CHECK(mp_chmap_to_lavc(&map) == AV_CH_LAYOUT_7POINT1);
                    verify(ref, frame);
                    av_frame_free(&ref);
                    accepted++;
                } else {
                    CHECK(!s.reject && !s.pool && !s.scratch);
                    imported(frame);
                    accepted++;
                }
                av_frame_unref(frame);
            }
        }
        av_packet_unref(pkt);
    }
    CHECK(reports == 1 && samples >= (second ? 480000 : 48000));
    CHECK(accepted == (expected == AV_CHANNEL_ORDER_AMBISONIC ? 0 : frames));
    printf("accepted=%d/%d samples=%d\n", accepted, frames, samples);
    quest_layout_clear(&s);
    av_frame_free(&frame);
    av_packet_free(&pkt);
    avcodec_free_context(&ctx);
    avformat_close_input(&fmt);
}

int main(int argc, char **argv)
{
    av_log_set_level(AV_LOG_ERROR);
    synthetic();
    queued_output();
    read_clip("native71.wav", 0, AV_CHANNEL_ORDER_NATIVE);
    read_clip("custom71.mov", 0, AV_CHANNEL_ORDER_CUSTOM);
    read_clip("quad.opus", 0, AV_CHANNEL_ORDER_NATIVE);
    read_clip("ambi.opus", 0, AV_CHANNEL_ORDER_AMBISONIC);
    read_clip("ambi_plus2.opus", 0, AV_CHANNEL_ORDER_AMBISONIC);
    read_clip("stress.wav", 0, AV_CHANNEL_ORDER_NATIVE);
    if (argc > 1) {
        read_clip(argv[1], 60, AV_CHANNEL_ORDER_CUSTOM);
        read_clip(argv[1], 1200, AV_CHANNEL_ORDER_CUSTOM);
        read_clip(argv[1], 2400, AV_CHANNEL_ORDER_CUSTOM);
    }
    return 0;
}
