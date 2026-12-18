/* Bounded MPEG-TS scan for two-PID H.264 MVC (AVCHD 3D camcorders, tsMuxeR 3D).
 * Owned code, LGPL-2.1-or-later. Plain C: no FFmpeg types, no allocation, and it
 * never reads outside the caller's buffer. Shared by the player's preflight and
 * the pairing demuxer so both always reach the same verdict on the same bytes. */
#ifndef THRU3D_TS_MVC_SCAN_H
#define THRU3D_TS_MVC_SCAN_H
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define THRU_TS_MVC_SCAN_LIMIT (8 * 1024 * 1024)
#define THRU_TS_MVC_MAP_LIMIT (1024 * 1024)   /* a single-program map must appear within this */
#define THRU_TS_MVC_NOT_MVC 0   /* decided: ordinary transport stream, or not one */
#define THRU_TS_MVC_FOUND 1     /* base + dependent view located and described */
#define THRU_TS_MVC_MORE (-1)   /* undecided: scan again with more leading bytes */

typedef struct ThruTsMvc {
    int packet_size;                /* 188, or 192 with the BDAV/AVCHD timecode prefix */
    int base_pid, dependent_pid;
    int width, height;              /* one eye, after cropping */
    int progressive;                /* frame_mbs_only_flag */
    int profile, level, chroma, depth;
    int rate_num, rate_den;         /* frames per second from VUI timing; 0/0 when absent */
    int dependent_view;             /* a subset SPS or MVC slice was seen on dependent_pid */
} ThruTsMvc;

typedef struct ThruTsMvcBits {
    const uint8_t *data;
    size_t bits, at;
    int error;
} ThruTsMvcBits;

static inline unsigned thru_ts_mvc_u(ThruTsMvcBits *b, int count)
{
    unsigned value = 0;
    while (count-- > 0) {
        if (b->at >= b->bits) { b->error = 1; return 0; }
        value = value << 1 | (b->data[b->at >> 3] >> (7 - (b->at & 7)) & 1);
        b->at++;
    }
    return value;
}

static inline unsigned thru_ts_mvc_ue(ThruTsMvcBits *b)
{
    int zeros = 0;
    while (!thru_ts_mvc_u(b, 1)) {
        if (b->error || ++zeros > 31) { b->error = 1; return 0; }
    }
    return zeros ? ((1u << zeros) - 1) + thru_ts_mvc_u(b, zeros) : 0;
}

static inline int thru_ts_mvc_se(ThruTsMvcBits *b)
{
    unsigned value = thru_ts_mvc_ue(b);
    return value & 1 ? (int)((value + 1) / 2) : -(int)(value / 2);
}

/* nal points at the NAL header byte of a sequence parameter set (type 7). */
static inline int thru_ts_mvc_sps(const uint8_t *nal, size_t size, ThruTsMvc *out)
{
    uint8_t rbsp[512];
    size_t used = 0;
    int zeros = 0;
    if (size < 4 || (nal[0] & 31) != 7) return -1;
    for (size_t i = 1; i < size && used < sizeof(rbsp); i++) {
        if (zeros >= 2 && nal[i] == 3) { zeros = 0; continue; }
        zeros = nal[i] ? 0 : zeros + 1;
        rbsp[used++] = nal[i];
    }
    ThruTsMvcBits b = {rbsp, used * 8, 0, 0};
    int profile = thru_ts_mvc_u(&b, 8);
    thru_ts_mvc_u(&b, 8);
    int level = thru_ts_mvc_u(&b, 8);
    thru_ts_mvc_ue(&b);
    int chroma = 1, depth = 8;
    if (profile == 100 || profile == 110 || profile == 122 || profile == 244 || profile == 44 ||
        profile == 83 || profile == 86 || profile == 118 || profile == 128 || profile == 138 ||
        profile == 139 || profile == 134 || profile == 135) {
        chroma = thru_ts_mvc_ue(&b);
        if (chroma > 3) return -1;
        if (chroma == 3) thru_ts_mvc_u(&b, 1);
        unsigned luma = thru_ts_mvc_ue(&b), chroma_depth = thru_ts_mvc_ue(&b);
        if (luma > 6 || chroma_depth > 6) return -1;
        depth = 8 + (luma > chroma_depth ? luma : chroma_depth);
        thru_ts_mvc_u(&b, 1);
        if (thru_ts_mvc_u(&b, 1)) {
            for (int list = 0; list < (chroma != 3 ? 8 : 12); list++) {
                if (!thru_ts_mvc_u(&b, 1)) continue;
                int last = 8, next = 8;
                for (int j = 0; j < (list < 6 ? 16 : 64); j++) {
                    if (next) next = (last + thru_ts_mvc_se(&b) + 256) & 255;
                    last = next ? next : last;
                }
            }
        }
    }
    thru_ts_mvc_ue(&b);
    unsigned order = thru_ts_mvc_ue(&b);
    if (order == 0) thru_ts_mvc_ue(&b);
    else if (order == 1) {
        thru_ts_mvc_u(&b, 1); thru_ts_mvc_se(&b); thru_ts_mvc_se(&b);
        unsigned cycle = thru_ts_mvc_ue(&b);
        if (cycle > 255) return -1;
        while (cycle--) thru_ts_mvc_se(&b);
    } else if (order != 2) return -1;
    thru_ts_mvc_ue(&b);
    thru_ts_mvc_u(&b, 1);
    unsigned width_mbs = thru_ts_mvc_ue(&b) + 1, height_units = thru_ts_mvc_ue(&b) + 1;
    int progressive = thru_ts_mvc_u(&b, 1);
    if (!progressive) thru_ts_mvc_u(&b, 1);
    thru_ts_mvc_u(&b, 1);
    unsigned left = 0, right = 0, top = 0, bottom = 0;
    if (thru_ts_mvc_u(&b, 1)) {
        left = thru_ts_mvc_ue(&b); right = thru_ts_mvc_ue(&b);
        top = thru_ts_mvc_ue(&b); bottom = thru_ts_mvc_ue(&b);
    }
    if (b.error || width_mbs > 1024 || height_units > 1024) return -1;
    int unit_x = chroma == 1 || chroma == 2 ? 2 : 1;
    int unit_y = (chroma == 1 ? 2 : 1) * (2 - progressive);
    int64_t width = (int64_t)width_mbs * 16 - (int64_t)unit_x * ((int64_t)left + right);
    int64_t height = (int64_t)height_units * 16 * (2 - progressive) - (int64_t)unit_y * ((int64_t)top + bottom);
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384) return -1;
    int rate_num = 0, rate_den = 0;
    if (thru_ts_mvc_u(&b, 1)) { /* VUI: only its timing is used; absent or cut short leaves the rate unset. */
        if (thru_ts_mvc_u(&b, 1) && thru_ts_mvc_u(&b, 8) == 255) thru_ts_mvc_u(&b, 32);
        if (thru_ts_mvc_u(&b, 1)) thru_ts_mvc_u(&b, 1);
        if (thru_ts_mvc_u(&b, 1)) {
            thru_ts_mvc_u(&b, 4);
            if (thru_ts_mvc_u(&b, 1)) thru_ts_mvc_u(&b, 24);
        }
        if (thru_ts_mvc_u(&b, 1)) { thru_ts_mvc_ue(&b); thru_ts_mvc_ue(&b); }
        if (thru_ts_mvc_u(&b, 1)) {
            unsigned tick = thru_ts_mvc_u(&b, 32), scale = thru_ts_mvc_u(&b, 32);
            /* One tick is a field: two per frame. Keep only rates a display could show. */
            if (!b.error && tick && tick <= INT32_MAX / 2 && scale && scale <= INT32_MAX &&
                (uint64_t)scale >= (uint64_t)tick * 2 && (uint64_t)scale <= (uint64_t)tick * 2 * 240) {
                rate_num = (int)scale; rate_den = (int)tick * 2;
            }
        }
    }
    out->width = (int)width; out->height = (int)height; out->progressive = progressive;
    out->profile = profile; out->level = level; out->chroma = chroma; out->depth = depth;
    out->rate_num = rate_num; out->rate_den = rate_den;
    return 0;
}

/* Finds the first NAL of a wanted type. With whole set, its end must be inside the buffer too. */
static inline const uint8_t *thru_ts_mvc_nal(const uint8_t *es, size_t size, unsigned types, int whole, size_t *length)
{
    for (size_t at = 0; at + 4 <= size; at++) {
        if (es[at] || es[at + 1] || es[at + 2] != 1) continue;
        size_t begin = at + 3, end = begin;
        if (es[begin] & 0x80 || !(types >> (es[begin] & 31) & 1)) { at += 2; continue; }
        while (end + 3 <= size && (es[end] || es[end + 1] || es[end + 2] > 1)) end++;
        if (end + 3 > size) {
            if (whole) return NULL;
            end = size;
        }
        *length = end - begin;
        return es + begin;
    }
    return NULL;
}

typedef struct ThruTsMvcSection {
    uint8_t data[1024 + 3];
    size_t used;
    int open;
} ThruTsMvcSection;

/* Returns 1 when the section starting in this (or an earlier) packet is complete. */
static inline int thru_ts_mvc_section(ThruTsMvcSection *s, const uint8_t *payload, size_t size, int start)
{
    if (start) {
        if (!size || (size_t)payload[0] + 1 > size) { s->open = 0; return 0; }
        size_t pointer = (size_t)payload[0] + 1; /* pointer_field, then the section */
        payload += pointer; size -= pointer;
        s->used = 0; s->open = 1;
    } else if (!s->open) return 0;
    if (size > sizeof(s->data) - s->used) size = sizeof(s->data) - s->used;
    memcpy(s->data + s->used, payload, size);
    s->used += size;
    if (s->used < 3) return 0;
    size_t length = 3 + (((size_t)s->data[1] & 15) << 8 | s->data[2]);
    if (length > sizeof(s->data) || length < 3 + 5 + 4) { s->open = 0; return 0; }
    if (s->used < length) return 0;
    s->used = length; s->open = 0;
    return 1;
}

typedef struct ThruTsMvcStream {
    uint8_t data[4096];
    size_t used;
    int open, done;
} ThruTsMvcStream;

/* Collects the first bytes of each PES of one PID, without its PES header. */
static inline void thru_ts_mvc_collect(ThruTsMvcStream *s, const uint8_t *payload, size_t size, int start)
{
    if (s->done) return;
    if (start) {
        s->used = 0; s->open = 0;
        if (size < 9 || payload[0] || payload[1] || payload[2] != 1) return;
        size_t header = 9 + (size_t)payload[8];
        if (header > size) return;
        payload += header; size -= header; s->open = 1;
    } else if (!s->open) return;
    if (size > sizeof(s->data) - s->used) size = sizeof(s->data) - s->used;
    memcpy(s->data + s->used, payload, size);
    s->used += size;
}

/* Scans the leading bytes of a file. THRU_TS_MVC_MORE asks for a longer prefix,
 * up to THRU_TS_MVC_SCAN_LIMIT; the caller treats "still undecided" as not MVC.
 * An ordinary stream is decided as soon as its program map has been read. */
static inline int thru_ts_mvc_scan(const uint8_t *data, size_t size, ThruTsMvc *out)
{
    static const int sizes[2] = {188, 192};
    size_t first = 0;
    int packet = 0;
    memset(out, 0, sizeof(*out));
    for (int k = 0; k < 2 && !packet; k++) {
        for (size_t offset = 0; offset < (size_t)sizes[k] && !packet; offset++) {
            int ok = 1;
            if (offset + (size_t)sizes[k] * 7 + 1 > size) break;
            for (int n = 0; n < 8 && ok; n++) ok = data[offset + (size_t)sizes[k] * n] == 0x47;
            if (ok) { packet = sizes[k]; first = offset; }
        }
    }
    if (!packet) return size >= 4096 ? THRU_TS_MVC_NOT_MVC : THRU_TS_MVC_MORE;
    out->packet_size = packet;
    ThruTsMvcSection pat = {{0}, 0, 0}, pmt = {{0}, 0, 0};
    ThruTsMvcStream base = {{0}, 0, 0, 0}, dependent = {{0}, 0, 0, 0};
    int pmt_pid = -1, mapped = 0, described = 0;
    for (size_t at = first; at + 188 <= size; at += (size_t)packet) {
        const uint8_t *p = data + at;
        if (p[0] != 0x47) return THRU_TS_MVC_NOT_MVC; /* lost sync: leave it to the ordinary demuxer */
        /* These streams repeat their program map every tenth of a second. */
        if (!mapped && at - first >= THRU_TS_MVC_MAP_LIMIT) return THRU_TS_MVC_NOT_MVC;
        int pid = (p[1] & 31) << 8 | p[2], start = p[1] >> 6 & 1, field = p[3] >> 4 & 3;
        if (p[1] & 0x80 || !(field & 1)) continue;
        size_t skip = 4;
        if (field & 2) skip += (size_t)p[4] + 1;
        if (skip >= 188) continue;
        const uint8_t *payload = p + skip;
        size_t bytes = 188 - skip;
        if (pid == 0 && pmt_pid < 0) {
            if (!thru_ts_mvc_section(&pat, payload, bytes, start) || pat.data[0] != 0) continue;
            int programs = 0;
            for (size_t i = 8; i + 4 <= pat.used - 4; i += 4) {
                int program = pat.data[i] << 8 | pat.data[i + 1];
                if (program) { pmt_pid = (pat.data[i + 2] & 31) << 8 | pat.data[i + 3]; programs++; }
            }
            /* Camcorder and disc-layout streams carry one program. A broadcast multiplex
             * is ordinary at once, without waiting for a map that may have been filtered out. */
            if (programs != 1) return THRU_TS_MVC_NOT_MVC;
        } else if (pid == pmt_pid && !mapped) {
            if (!thru_ts_mvc_section(&pmt, payload, bytes, start) || pmt.data[0] != 2) continue;
            size_t end = pmt.used - 4, i = 12 + (((size_t)pmt.data[10] & 15) << 8 | pmt.data[11]);
            int avc = 0, mvc = 0, other = 0;
            for (; i + 5 <= end; i += 5 + (((size_t)pmt.data[i + 3] & 15) << 8 | pmt.data[i + 4])) {
                int type = pmt.data[i], stream = (pmt.data[i + 1] & 31) << 8 | pmt.data[i + 2];
                if (type == 0x1b) { avc++; out->base_pid = stream; }
                else if (type == 0x20) { mvc++; out->dependent_pid = stream; }
                else if (type == 0x01 || type == 0x02 || type == 0x10 || type == 0x24 || type == 0x33 ||
                         type == 0xea || type == 0xd1 || type == 0x42) other++;
            }
            /* Exactly one AVC base view and one MVC dependent view, and no other picture. */
            if (avc != 1 || mvc != 1 || other || out->base_pid == out->dependent_pid) return THRU_TS_MVC_NOT_MVC;
            mapped = 1;
        } else if (mapped && pid == out->base_pid) {
            if (start && base.open && !described) {
                size_t length;
                const uint8_t *nal = thru_ts_mvc_nal(base.data, base.used, 1u << 7, 1, &length);
                if (nal && thru_ts_mvc_sps(nal, length, out) == 0) described = base.done = 1;
            }
            thru_ts_mvc_collect(&base, payload, bytes, start);
            if (!described && base.used == sizeof(base.data)) {
                size_t length;
                const uint8_t *nal = thru_ts_mvc_nal(base.data, base.used, 1u << 7, 1, &length);
                if (nal && thru_ts_mvc_sps(nal, length, out) == 0) described = base.done = 1;
                else base.open = 0;
            }
        } else if (mapped && pid == out->dependent_pid) {
            thru_ts_mvc_collect(&dependent, payload, bytes, start);
            if (!out->dependent_view && dependent.used >= 8) {
                size_t length;
                if (thru_ts_mvc_nal(dependent.data, dependent.used, 1u << 15 | 1u << 20, 0, &length))
                    out->dependent_view = dependent.done = 1;
                else if (dependent.used == sizeof(dependent.data)) dependent.open = 0;
            }
        }
        if (described && out->dependent_view) return THRU_TS_MVC_FOUND;
    }
    if (!mapped && size >= THRU_TS_MVC_MAP_LIMIT) return THRU_TS_MVC_NOT_MVC;
    return THRU_TS_MVC_MORE;
}

/* The decoder's validated range: 8-bit 4:2:0 progressive High, up to 1920x1088 per eye
 * (some discs are coded as 1088 whole macroblock rows, without a crop to 1080). */
static inline int thru_ts_mvc_supported(const ThruTsMvc *s)
{
    return s->progressive && s->profile == 100 && s->chroma == 1 && s->depth == 8 &&
           s->width >= 16 && s->width <= 1920 && s->height >= 16 && s->height <= 1088 &&
           !(s->width & 1) && !(s->height & 1);
}
#endif
