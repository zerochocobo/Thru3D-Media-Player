// Exercise the exact header installed by 0013 and the real mpv frame importer.
#include <inttypes.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include "audio/aframe.h"
#include "audio/chmap_avchannel.h"
#include "audio/quest_layout.h"
#include "mpv_talloc.h"

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "failed line %d: %s\n", __LINE__, #c); exit(1); } } while (0)

// The one function of common/common.c that writing a layout's name needs.
int mp_snprintf_cat(char *str, size_t size, const char *format, ...)
{
    size_t len = strnlen(str, size);
    va_list ap;
    va_start(ap, format);
    int r = vsnprintf(str + len, size - len, format, ap);
    va_end(ap);
    return len + r;
}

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
                quest_configure(&s, f, NULL);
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
    quest_configure(&s, bad, NULL);
    CHECK(!strcmp(s.reject, "duplicate") && !quest_should_report(&s));
    bad->ch_layout.u.map[1].id = AV_CHAN_UNKNOWN;
    quest_configure(&s, bad, NULL);
    CHECK(!strcmp(s.reject, "unknown") && !quest_should_report(&s));
    quest_configure(&s, bad, NULL);
    CHECK(quest_should_report(&s) && !quest_should_report(&s));
    av_channel_layout_uninit(&bad->ch_layout);
    CHECK(av_channel_layout_custom_init(&bad->ch_layout, 9) == 0);
    quest_configure(&s, bad, NULL);
    CHECK(!strcmp(s.reject, "too_many"));
    av_channel_layout_uninit(&bad->ch_layout);
    bad->ch_layout = (AVChannelLayout){.order=AV_CHANNEL_ORDER_UNSPEC, .nb_channels=6};
    quest_configure(&s, bad, NULL);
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
    quest_configure(&s, f, NULL);
    CHECK(quest_reorder(&s, f) && s.dropped_matrix);
    CHECK(!av_frame_get_side_data(f, AV_FRAME_DATA_DOWNMIX_MATRIX));
    CHECK(av_frame_get_side_data(ref, AV_FRAME_DATA_DOWNMIX_MATRIX));
    AVFrame *next = av_frame_clone(ref);
    CHECK(next);
    next->sample_rate = 96000;
    quest_configure(&s, next, NULL);
    CHECK(!s.dropped_matrix && !s.pool && quest_reorder(&s, next));
    CHECK(f->buf[0]->data != next->buf[0]->data);
    quest_layout_clear(&s);
    verify(ref, f);
    av_frame_free(&next);
    av_frame_free(&f);
    av_frame_free(&ref);
    printf("queued output survives reset, bad matrix discarded on output only\n");
}

static const int ring[8] = {30, -30, 0, 0, 150, -150, 90, -90};

// Channel i of a sound field with one source, by the textbook definition (ACN, SN3D).
static double component(int acn, double turn, double height)
{
    double c = cos(turn) * cos(height), s = sin(turn) * cos(height), z = sin(height);
    switch (acn) {
    case 0: return 1;
    case 1: return s;
    case 2: return z;
    case 3: return c;
    case 4: return sqrt(3) * c * s;
    case 5: return sqrt(3) * s * z;
    case 6: return (3 * z * z - 1) / 2;
    case 7: return sqrt(3) * c * z;
    case 8: return sqrt(3) / 2 * (c * c - s * s);
    case 9: return sqrt(5. / 8) * s * (3 * c * c - s * s);
    case 10: return sqrt(15) * c * s * z;
    case 11: return sqrt(3. / 8) * s * (5 * z * z - 1);
    case 12: return z * (5 * z * z - 3) / 2;
    case 13: return sqrt(3. / 8) * c * (5 * z * z - 1);
    case 14: return sqrt(15) / 2 * z * (c * c - s * s);
    case 15: return sqrt(5. / 8) * c * (c * c - 3 * s * s);
    }
    return 0;
}

static void put(AVFrame *f, int i, int n, double v)
{
    uint8_t *p = address(f, i, n);
    switch (av_get_packed_sample_fmt(f->format)) {
    case AV_SAMPLE_FMT_U8: *p = lrint(v * 128) + 128; break;
    case AV_SAMPLE_FMT_S16: *(int16_t *)p = lrint(v * 32768); break;
    case AV_SAMPLE_FMT_S32: *(int32_t *)p = lrint(v * 2147483648.); break;
    case AV_SAMPLE_FMT_S64: *(int64_t *)p = llrint(v * 9.2233720368547e18); break;
    case AV_SAMPLE_FMT_FLT: *(float *)p = v; break;
    case AV_SAMPLE_FMT_DBL: *(double *)p = v; break;
    default: CHECK(0);
    }
}

// The gain of each speaker for a source, measured through the real conversion.
static void field_gains(AVChannelLayout layout, const AVChannelLayout *declared, const int *acns, int format,
                        double turn, double height, double *gains)
{
    struct quest_audio_layout s = {0};
    AVFrame *f = av_frame_alloc();
    CHECK(f && av_channel_layout_copy(&f->ch_layout, &layout) == 0);
    f->nb_samples = 960;
    f->format = format;
    f->sample_rate = 48000;
    f->pts = 77;
    CHECK(av_frame_get_buffer(f, 0) == 0);
    for (int n = 0; n < f->nb_samples; n++) {
        double v = 0.4 * sin(n * 0.09);
        for (int i = 0; i < layout.nb_channels; i++)
            put(f, i, n, acns[i] < 0 ? 0 : v * component(acns[i], turn, height));
    }
    quest_configure(&s, f, declared);
    CHECK(!s.reject && s.field && quest_should_report(&s) && !quest_should_report(&s));
    CHECK(quest_field_convert(&s, f));
    CHECK(f->nb_samples == 960 && f->pts == 77 && f->sample_rate == 48000 && f->format == AV_SAMPLE_FMT_FLTP);
    const AVChannelLayout want = AV_CHANNEL_LAYOUT_7POINT1;
    CHECK(!av_channel_layout_compare(&f->ch_layout, &want));
    imported(f);
    for (int out = 0; out < 8; out++) {
        double dot = 0, power = 0;
        for (int n = 0; n < f->nb_samples; n++) {
            double v = 0.4 * sin(n * 0.09), got = ((float *)f->extended_data[out])[n];
            dot += v * got;
            power += v * v;
        }
        gains[out] = dot / power;
    }
    quest_layout_clear(&s);
    av_frame_free(&f);
}

static void fields(void)
{
    int cases = 0;
    for (int order = 1; order <= 5; order++) {
        double loudest = -99, quietest = 99;
        int count = (order + 1) * (order + 1), acns[64];
        AVChannelLayout layout = {.order = AV_CHANNEL_ORDER_AMBISONIC, .nb_channels = count};
        for (int i = 0; i < count; i++)
            acns[i] = i < 16 ? i : -1;
        for (int turn = -180; turn < 180; turn += 15) {
            double g[8], sum = 0, power = 0, x = 0, y = 0;
            field_gains(layout, NULL, acns, AV_SAMPLE_FMT_FLTP, turn * M_PI / 180, 0, g);
            CHECK(fabs(g[2]) < 1e-6 && fabs(g[3]) < 1e-6);
            for (int i = 0; i < 8; i++) {
                sum += g[i];
                power += g[i] * g[i];
                x += g[i] * cos(ring[i] * M_PI / 180);
                y += g[i] * sin(ring[i] * M_PI / 180);
            }
            // The speakers together point where the source is.
            double off = remainder(atan2(y, x) * 180 / M_PI - turn, 360);
            CHECK(fabs(off) < 0.1 && fabs(sum - 2) < 1e-3);
            loudest = fmax(loudest, 10 * log10(power));
            quietest = fmin(quietest, 10 * log10(power));
            double left = g[0] + M_SQRT1_2 * (g[4] + g[6]), right = g[1] + M_SQRT1_2 * (g[5] + g[7]);
            if (turn == 0)
                CHECK(fabs(left - right) < 1e-4 && left > 0.9 && left < 1.1);
            if (turn == 90)
                CHECK(left > 1.4 && fabs(right) < left * 0.178); // 15 dB
            if (turn == -90)
                CHECK(right > 1.4 && fabs(left) < right * 0.178);
            cases++;
        }
        // The third degree is too fine for six speakers and depends a little on where they stand.
        printf("order %d: a source is %.2f to %.2f dB around the ring\n", order, quietest, loudest);
        CHECK(loudest - quietest < (order < 3 ? 0.01 : 2));
        double g[8];
        field_gains(layout, NULL, acns, AV_SAMPLE_FMT_FLTP, 0, M_PI / 2, g);
        for (int i = 0; i < 8; i++)
            CHECK(fabs(g[i] - (ring[i] ? 1. / 3 : 0)) < 1e-4);
    }

    // The same source through every sample format, component order and way of declaring the field.
    const AVChannelLayout first = AV_CHANNEL_LAYOUT_AMBISONIC_FIRST_ORDER, four = AV_CHANNEL_LAYOUT_4POINT0;
    const AVChannelLayout quad = AV_CHANNEL_LAYOUT_QUAD;
    static const int acn[] = {0, 1, 2, 3}, wxyz[] = {0, 3, 1, 2};
    double want[8], got[8];
    field_gains(first, NULL, acn, AV_SAMPLE_FMT_DBLP, 0.7, 0.2, want);
    AVChannelLayout custom = {0};
    CHECK(av_channel_layout_custom_init(&custom, 4) == 0);
    for (int i = 0; i < 4; i++)
        custom.u.map[i].id = AV_CHAN_AMBISONIC_BASE + wxyz[i];
    for (int fmt = AV_SAMPLE_FMT_U8; fmt <= AV_SAMPLE_FMT_S64P; fmt++) {
        double within = av_get_packed_sample_fmt(fmt) == AV_SAMPLE_FMT_U8 ? 5e-3 : 1e-4;
        for (int way = 0; way < 4; way++) {
            field_gains(way == 0 ? first : way == 1 ? custom : way == 2 ? four : quad, way > 1 ? &first : NULL,
                        way == 1 ? wxyz : acn, fmt, 0.7, 0.2, got);
            for (int i = 0; i < 8; i++)
                CHECK(fabs(got[i] - want[i]) < within);
            cases++;
        }
    }
    av_channel_layout_uninit(&custom);

    // A declaration for another number of channels is not about this track. Without one, four speakers stay speakers.
    struct quest_audio_layout s = {0};
    AVFrame *f = av_frame_alloc();
    f->ch_layout = (AVChannelLayout)AV_CHANNEL_LAYOUT_5POINT1;
    f->format = AV_SAMPLE_FMT_FLTP;
    f->sample_rate = 48000;
    quest_configure(&s, f, &first);
    CHECK(!s.field && !s.reject);
    f->ch_layout = four;
    quest_configure(&s, f, NULL);
    CHECK(!s.field && !s.reject);
    quest_configure(&s, f, &four);
    CHECK(!s.field && !s.reject);
    // More components than can be converted, or a stray speaker among them, are refused as before.
    f->ch_layout = (AVChannelLayout){.order = AV_CHANNEL_ORDER_AMBISONIC, .nb_channels = 81};
    quest_configure(&s, f, NULL);
    CHECK(!s.field && !strcmp(s.reject, "ambisonic") && !quest_field_convert(&s, f));
    f->ch_layout = (AVChannelLayout){.order = AV_CHANNEL_ORDER_AMBISONIC, .nb_channels = 5,
                                     .u = {AV_CH_LOW_FREQUENCY}};
    quest_configure(&s, f, NULL);
    CHECK(!s.field && !strcmp(s.reject, "ambisonic"));
    quest_layout_clear(&s);
    av_frame_free(&f);
    printf("sound fields: %d directions, formats and declarations passed\n", cases);
}

// Every component of the clips carries its own tone, so that a swapped channel shows.
static void read_field(const char *path)
{
    enum { TONES = 9, SKIP = 4800, WINDOW = 48000 };
    AVFormatContext *fmt = NULL;
    CHECK(avformat_open_input(&fmt, path, NULL, NULL) >= 0);
    // As demux_lavf does: keep what the header declares.
    AVChannelLayout declared = {0};
    if (fmt->nb_streams && quest_is_field(&fmt->streams[0]->codecpar->ch_layout))
        CHECK(av_channel_layout_copy(&declared, &fmt->streams[0]->codecpar->ch_layout) == 0);
    CHECK(avformat_find_stream_info(fmt, NULL) >= 0 && fmt->nb_streams == 1);
    AVStream *st = fmt->streams[0];
    if (!declared.nb_channels)
        CHECK(av_channel_layout_copy(&declared, &st->codecpar->ch_layout) == 0);
    AVCodecContext *ctx = avcodec_alloc_context3(avcodec_find_decoder(st->codecpar->codec_id));
    CHECK(ctx && avcodec_parameters_to_context(ctx, st->codecpar) == 0 && avcodec_open2(ctx, ctx->codec, NULL) == 0);
    AVPacket *pkt = av_packet_alloc();
    AVFrame *frame = av_frame_alloc();
    struct quest_audio_layout s = {0};
    double re[8][TONES] = {0}, im[8][TONES] = {0};
    int at = 0, count = 0, frames = 0;
    char decoded[64] = "";
    while (av_read_frame(fmt, pkt) >= 0) {
        CHECK(avcodec_send_packet(ctx, pkt) == 0);
        av_packet_unref(pkt);
        while (avcodec_receive_frame(ctx, frame) == 0) {
            if (!frames++)
                av_channel_layout_describe(&frame->ch_layout, decoded, sizeof(decoded));
            count = frame->ch_layout.nb_channels;
            quest_configure(&s, frame, &declared);
            CHECK(s.field && !s.reject && quest_field_convert(&s, frame));
            imported(frame);
            for (int n = 0; n < frame->nb_samples; n++, at++)
                for (int out = 0; at >= SKIP && at < SKIP + WINDOW && out < 8; out++)
                    for (int k = 0; k < TONES; k++) {
                        double v = ((float *)frame->extended_data[out])[n], w = 2 * M_PI * (200 + 100 * k) / 48000 * at;
                        re[out][k] += v * cos(w) * 2 / WINDOW;
                        im[out][k] += v * sin(w) * 2 / WINDOW;
                    }
            av_frame_unref(frame);
        }
    }
    CHECK(at >= SKIP + WINDOW);
    int components = count == 6 ? 4 : count;
    for (int k = 0; k < count; k++) {
        double loud[8], front = hypot(re[0][k], im[0][k]);
        // Against the phase of the front left speaker.
        for (int out = 0; out < 8; out++)
            loud[out] = front < 1e-3 ? hypot(re[out][k], im[out][k]) :
                (re[out][k] * re[0][k] + im[out][k] * im[0][k]) / front / front;
        if (k >= components) { // stays with the head
            int own = k - components;
            for (int out = 0; out < 8; out++)
                CHECK(fabs(hypot(re[out][k], im[out][k]) - (out == own ? 0.1 : 0)) < 0.01);
            continue;
        }
        int degree = sqrt(k), index = k - degree * degree - degree;
        for (int out = 0; out < 8; out++) {
            double turn = ring[out] * M_PI / 180 * degree;
            double want = !ring[out] || abs(index) != degree ? 0 : index < 0 ? sin(turn) : cos(turn);
            double at_front = index < 0 ? sin(degree * M_PI / 6) : cos(degree * M_PI / 6);
            CHECK(fabs(loud[out] - (abs(index) != degree ? 0 : want / at_front)) < 0.06);
        }
    }
    printf("%-16s decoded as %-20s every component in its place, %d frames\n", path, decoded, frames);
    quest_layout_clear(&s);
    av_channel_layout_uninit(&declared);
    av_frame_free(&frame);
    av_packet_free(&pkt);
    avcodec_free_context(&ctx);
    avformat_close_input(&fmt);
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
                quest_configure(&s, frame, &st->codecpar->ch_layout);
                if (quest_should_report(&s)) {
                    char roles[QUEST_ROLES_SIZE];
                    reports++;
                    printf("target=%d order=%s roles=%s reason=%s ", second,
                           quest_order_name(s.order), quest_roles(&frame->ch_layout, roles),
                           s.reject ? s.reject : "none");
                    if (s.reject) CHECK(frames == 2);
                }
                if (expected == AV_CHANNEL_ORDER_CUSTOM) {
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
    CHECK(accepted == frames);
    printf("accepted=%d/%d samples=%d\n", accepted, frames, samples);
    quest_layout_clear(&s);
    av_frame_free(&frame);
    av_packet_free(&pkt);
    avcodec_free_context(&ctx);
    avformat_close_input(&fmt);
}

// Speakers above the listener, as a headset's own decoder gives them: every sample stays with its speaker, and
// the names are the ones native/mpv/room_stage.h knows. FFmpeg's TSL and TSR lie behind all the others.
static void above(void)
{
#ifdef QUEST_MAX_NAMED
    const struct { uint64_t mask; const char *name, *roles; } all[] = {
        {AV_CH_LAYOUT_5POINT1_BACK | AV_CH_TOP_FRONT_LEFT | AV_CH_TOP_FRONT_RIGHT, "7.1(top)", "FL+FR+FC+LFE+BL+BR+TFL+TFR"},
        {AV_CH_LAYOUT_5POINT1 | AV_CH_TOP_SIDE_LEFT | AV_CH_TOP_SIDE_RIGHT, "fl-fr-fc-lfe-sl-sr-tsl-tsr", "FL+FR+FC+LFE+SL+SR+TSL+TSR"},
        {AV_CH_LAYOUT_5POINT1_BACK | AV_CH_TOP_FRONT_LEFT | AV_CH_TOP_FRONT_RIGHT | AV_CH_TOP_BACK_LEFT | AV_CH_TOP_BACK_RIGHT,
            "fl-fr-fc-lfe-bl-br-tfl-tfr-tbl-tbr", "FL+FR+FC+LFE+BL+BR+TFL+TFR+TBL+TBR"},
        {AV_CH_LAYOUT_7POINT1 | AV_CH_TOP_FRONT_LEFT | AV_CH_TOP_FRONT_RIGHT | AV_CH_TOP_BACK_LEFT | AV_CH_TOP_BACK_RIGHT,
            "fl-fr-fc-lfe-bl-br-sl-sr-tfl-tfr-tbl-tbr", "FL+FR+FC+LFE+BL+BR+SL+SR+TFL+TFR+TBL+TBR"},
    };
    for (int each = 0; each < FF_ARRAY_ELEMS(all); each++) {
        AVFrame *f = av_frame_alloc();
        CHECK(f && av_channel_layout_from_mask(&f->ch_layout, all[each].mask) == 0);
        f->format = AV_SAMPLE_FMT_S16;
        f->sample_rate = 48000;
        f->nb_samples = 256;
        CHECK(av_frame_get_buffer(f, 0) == 0);
        const int count = f->ch_layout.nb_channels;
        for (int n = 0; n < 256 * count; n++)
            ((int16_t *)f->data[0])[n] = n % count * 100 + 1;
        struct quest_audio_layout s = {0};
        quest_configure(&s, f, NULL);
        char roles[QUEST_ROLES_SIZE];
        CHECK(!s.reject && !strcmp(quest_roles(&f->ch_layout, roles), all[each].roles));
        struct mp_aframe *af = mp_aframe_from_avframe(f);
        struct mp_chmap map;
        CHECK(af && mp_aframe_get_chmap(af, &map) && map.num == count);
        CHECK(!strcmp(mp_chmap_to_str(&map), all[each].name));
        AVChannelLayout back = {0};
        mp_chmap_to_av_layout(&back, &map);
        CHECK(!av_channel_layout_compare(&back, &f->ch_layout));
        uint8_t **data = mp_aframe_get_data_ro(af);
        for (int n = 0; n < 256 * count; n++)
            CHECK(((int16_t *)data[0])[n] == n % count * 100 + 1);
        av_channel_layout_uninit(&back);
        talloc_free(af);
        quest_layout_clear(&s);
        av_frame_free(&f);
    }
    printf("above: %d layouts passed\n", (int)FF_ARRAY_ELEMS(all));
#endif
}

int main(int argc, char **argv)
{
    av_log_set_level(AV_LOG_ERROR);
    synthetic();
    queued_output();
    fields();
    above();
    read_clip("native71.wav", 0, AV_CHANNEL_ORDER_NATIVE);
    read_clip("custom71.mov", 0, AV_CHANNEL_ORDER_CUSTOM);
    read_clip("quad.opus", 0, AV_CHANNEL_ORDER_NATIVE);
    static const char *const clips[] = {"field.webm", "field_plus2.opus", "field2.opus", "field_aac.mp4",
                                        "field_quad.mp4", "field_pcm.mov", "field_pcm16.mov"};
    for (int i = 0; i < FF_ARRAY_ELEMS(clips); i++)
        read_field(clips[i]);
    read_clip("stress.wav", 0, AV_CHANNEL_ORDER_NATIVE);
    if (argc > 1) {
        read_clip(argv[1], 60, AV_CHANNEL_ORDER_CUSTOM);
        read_clip(argv[1], 1200, AV_CHANNEL_ORDER_CUSTOM);
        read_clip(argv[1], 2400, AV_CHANNEL_ORDER_CUSTOM);
    }
    return 0;
}
