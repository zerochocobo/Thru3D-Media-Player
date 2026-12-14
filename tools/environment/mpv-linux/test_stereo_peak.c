// Build against the patched mpv source tree. Keep asserts enabled.
#include "filters/quest_stereo_peak.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static void convert(struct quest_peak *p, const float *src, float *dst,
                    int n, int chunk, bool finish_last)
{
    float *buf = malloc(sizeof(float[2]) * (chunk + p->block * QP_DELAY));
    assert(buf);
    int used = 0, sent = 0;
    while (used < n) {
        int take = n - used < chunk ? n - used : chunk;
        memcpy(buf, src + 2 * used, sizeof(float[2]) * take);
        used += take;
        int got = quest_peak_process(p, buf, take, finish_last && used == n);
        assert(got >= 0 && sent + got + p->queued == used);
        assert(p->queued <= p->block * QP_DELAY);
        memcpy(dst + 2 * sent, buf, sizeof(float[2]) * got);
        sent += got;
    }
    int rest = quest_peak_process(p, buf, 0, true);
    assert(rest + sent == n && p->queued == 0);
    memcpy(dst + 2 * sent, buf, sizeof(float[2]) * rest);
    assert(!quest_peak_process(p, buf, 0, true));
    free(buf);
}

static void test(int rate)
{
    const int n = rate / 4 + 47;
    struct quest_peak *p = malloc(quest_peak_size(rate));
    float *input = malloc(n * sizeof(float[2]));
    float *a = malloc(n * sizeof(float[2]));
    float *b = malloc(n * sizeof(float[2]));
    assert(p && input && a && b);
    for (int i = 0; i < n; i++) {
        input[i * 2] = 0.16f * sinf(i * 0.152f);
        input[i * 2 + 1] = 0.17f * cosf(i * 0.215f);
    }
    for (int count = 1; count < 2 * quest_peak_block(rate) * QP_DELAY; count += 11) {
        quest_peak_reset(p, rate);
        convert(p, input, a, count, 13, count & 1);
        assert(!memcmp(input, a, count * sizeof(float[2])));
    }
    quest_peak_reset(p, rate);
    convert(p, input, a, n, 1024, false);
    assert(!memcmp(input, a, n * sizeof(float[2])));
    for (int i = 0; i < n; i++) {
        float x = (i == 0 || i == n - 1 || i == n / 2) ? 4.0f :
                  i < n / 4 ? 2.03f * sinf(i * 0.223f) : 0.12f;
        input[i * 2] = x;
        input[i * 2 + 1] = -0.5f * x;
    }
    quest_peak_reset(p, rate);
    convert(p, input, a, n, 1, false);
    quest_peak_reset(p, rate);
    convert(p, input, b, n, 1733, true);
    assert(!memcmp(a, b, sizeof(float[2]) * n));
    for (int i = 0; i < n; i++) {
        assert(fabsf(a[2 * i]) <= QP_CEILING + 0.0001f);
        assert(a[2 * i + 1] == -0.5f * a[2 * i]);
    }
    assert(fabsf(a[0]) > 0.80f && fabsf(a[2 * n - 2]) > 0.80f);
    // A seek during the attack must discard all samples, history and ducking.
    quest_peak_reset(p, rate);
    quest_peak_process(p, input, n / 5, false);
    quest_peak_reset(p, rate);
    memset(input, 0, n * sizeof(float[2]));
    input[0] = 0.1f;
    input[1] = NAN;
    input[3] = -INFINITY;
    convert(p, input, b, n, 47, false);
    assert(b[0] == input[0]);
    for (int i = 1; i < n * 2; i++)
        assert(b[i] == 0);
    free(a);
    free(b);
    free(input);
    free(p);
}

int main(void)
{
    int rates[] = {8000, 12000, 32000, 44100, 48000, 88200, 96000, 192000};
    for (int i = 0; i < 8; i++)
        test(rates[i]);
    struct quest_peak *p = malloc(quest_peak_size(48000));
    assert(p);
    for (int loud = 0; loud <= 1; loud++) {
        float block[480][2];
        quest_peak_reset(p, 48000);
        clock_t begin = clock();
        double checksum = 0;
        for (int k = 0; k < 1000; k++) {
            for (int i = 0; i < 480; i++) {
                block[i][0] = loud ? 1.25f : 0.2f;
                block[i][1] = -block[i][0];
            }
            int n = quest_peak_process(p, &block[0][0], 480, false);
            checksum += block[n - 1][0];
        }
        printf("48 kHz %s, 10 s audio: %.3f ms CPU (checksum %.3f)\n",
               loud ? "loud" : "quiet", (clock() - begin) * 1000.0 / CLOCKS_PER_SEC, checksum);
    }
    free(p);
    puts("Stereo peak tests passed");
}
