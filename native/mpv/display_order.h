/*
 * Puts back the display order of an H.264/HEVC track whose MP4 lost it.
 *
 * Pictures are stored in decoding order; "ctts" says when each is shown. Some tools copy a raw stream
 * into an MP4 without writing it. Every picture then claims its decoding time as its display time, and
 * with B-frames the times run back and forth. MPV waits out each step forward and counts each step back
 * as nothing, so a frame-interpolated 60 fps film showed about 31 pictures a second, 0.3 s behind the
 * sound. On a computer MPV falls back to decoding times; Android's MediaCodec returns none.
 *
 * The stream itself carries the order (picture order count). The k-th picture shown gets the k-th
 * decoding time, which is exact from any key picture on and needs no constant frame rate.
 *
 * Plain C without FFmpeg types: patch 0017 copies it into libavformat, tests/native runs it alone.
 */
#ifndef THRU3D_DISPLAY_ORDER_H
#define THRU3D_DISPLAY_ORDER_H

#include <stdint.h>
#include <string.h>

#define QUEST_ORDER_DEPTH 16 // the largest reordering depth either codec allows
#define QUEST_ORDER_HELD 64  // pictures held at once: a depth plus the longest run of B-frames, doubled
#define QUEST_ORDER_NO_POC INT32_MIN

typedef struct QuestOrderBits {
    const uint8_t *data;
    int size, zeros, bit;
    int byte, at;
    int bad;
} QuestOrderBits;

static inline int quest_order_bit(QuestOrderBits *b)
{
    if (!b->bit) {
        // 00 00 03: the 3 only keeps a start code from appearing.
        if (b->zeros >= 2 && b->at < b->size && b->data[b->at] == 3) {
            b->at++;
            b->zeros = 0;
        }
        if (b->at >= b->size) {
            b->bad = 1;
            return 0;
        }
        b->byte = b->data[b->at++];
        b->zeros = b->byte ? 0 : b->zeros + 1;
        b->bit = 8;
    }
    return b->byte >> --b->bit & 1;
}

static inline uint32_t quest_order_u(QuestOrderBits *b, int count)
{
    uint32_t value = 0;
    while (count-- > 0 && !b->bad)
        value = value << 1 | quest_order_bit(b);
    return value;
}

static inline uint32_t quest_order_ue(QuestOrderBits *b)
{
    int zeros = 0;
    while (!b->bad && !quest_order_bit(b))
        if (++zeros > 31)
            b->bad = 1;
    return b->bad ? 0 : (1u << zeros) - 1 + quest_order_u(b, zeros);
}

static inline int quest_order_h265_sps(const uint8_t *data, int size)
{
    QuestOrderBits b = { .data = data, .size = size };
    int layers, profile[8] = { 0 }, level[8] = { 0 }, all;
    uint32_t depth = 0;

    quest_order_u(&b, 16 + 4);
    layers = quest_order_u(&b, 3);
    quest_order_u(&b, 1);
    quest_order_u(&b, 88 + 8);
    for (int i = 0; i < layers; i++) {
        profile[i] = quest_order_bit(&b);
        level[i] = quest_order_bit(&b);
    }
    if (layers)
        quest_order_u(&b, 2 * (8 - layers));
    for (int i = 0; i < layers; i++)
        quest_order_u(&b, 88 * profile[i] + 8 * level[i]);
    quest_order_ue(&b);
    if (quest_order_ue(&b) == 3)
        quest_order_bit(&b);
    quest_order_ue(&b);
    quest_order_ue(&b);
    if (quest_order_bit(&b))
        for (int i = 0; i < 4; i++)
            quest_order_ue(&b);
    for (int i = 0; i < 3; i++) // bit depths, POC size
        quest_order_ue(&b);
    all = quest_order_bit(&b);
    for (int i = all ? 0 : layers; i <= layers; i++) {
        quest_order_ue(&b);
        depth = quest_order_ue(&b);
        quest_order_ue(&b);
    }
    return b.bad || depth > QUEST_ORDER_DEPTH ? -1 : (int)depth;
}

static inline void quest_order_h264_hrd(QuestOrderBits *b)
{
    uint32_t count = quest_order_ue(b);
    quest_order_u(b, 8);
    for (uint32_t i = 0; i <= count && i < 32 && !b->bad; i++) {
        quest_order_ue(b);
        quest_order_ue(b);
        quest_order_bit(b);
    }
    quest_order_u(b, 20);
}

static inline int quest_order_h264_sps(const uint8_t *data, int size)
{
    static const uint8_t extended[] = { 100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135 };
    QuestOrderBits b = { .data = data, .size = size };
    int profile, constraints, chroma = 1, hrd;
    uint32_t poc_type, depth;

    quest_order_u(&b, 8);
    profile = quest_order_u(&b, 8);
    constraints = quest_order_u(&b, 16) >> 8; // and the level
    if (profile == 66)
        return b.bad ? -1 : 0; // Baseline has no B-frames
    quest_order_ue(&b);
    if (memchr(extended, profile, sizeof(extended))) {
        chroma = quest_order_ue(&b);
        if (chroma == 3)
            quest_order_bit(&b);
        quest_order_ue(&b);
        quest_order_ue(&b);
        quest_order_bit(&b);
        if (quest_order_bit(&b)) {
            for (int i = 0; i < (chroma == 3 ? 12 : 8); i++) {
                int last = 8, next = 8;
                if (!quest_order_bit(&b))
                    continue;
                for (int j = 0; j < (i < 6 ? 16 : 64) && !b.bad; j++) {
                    if (next) {
                        uint32_t code = quest_order_ue(&b);
                        next = (last + (int)(code & 1 ? (code + 1) / 2 : -(int64_t)(code / 2)) + 256) & 255;
                    }
                    last = next ? next : last;
                }
            }
        }
    }
    quest_order_ue(&b);
    poc_type = quest_order_ue(&b);
    if (poc_type == 2)
        return b.bad ? -1 : 0; // shown in decoding order by definition
    if (poc_type == 0) {
        quest_order_ue(&b);
    } else {
        uint32_t cycle;
        quest_order_bit(&b);
        quest_order_ue(&b);
        quest_order_ue(&b);
        cycle = quest_order_ue(&b);
        for (uint32_t i = 0; i < cycle && !b.bad; i++)
            quest_order_ue(&b);
    }
    quest_order_ue(&b);
    quest_order_bit(&b);
    quest_order_ue(&b);
    quest_order_ue(&b);
    if (!quest_order_bit(&b))
        quest_order_bit(&b);
    quest_order_bit(&b);
    if (quest_order_bit(&b))
        for (int i = 0; i < 4; i++)
            quest_order_ue(&b);
    if (quest_order_bit(&b)) {
        if (quest_order_bit(&b) && quest_order_u(&b, 8) == 255)
            quest_order_u(&b, 32);
        if (quest_order_bit(&b))
            quest_order_bit(&b);
        if (quest_order_bit(&b)) {
            quest_order_u(&b, 4);
            if (quest_order_bit(&b))
                quest_order_u(&b, 24);
        }
        if (quest_order_bit(&b)) {
            quest_order_ue(&b);
            quest_order_ue(&b);
        }
        if (quest_order_bit(&b)) {
            quest_order_u(&b, 32);
            quest_order_u(&b, 32);
            quest_order_bit(&b);
        }
        hrd = quest_order_bit(&b);
        if (hrd)
            quest_order_h264_hrd(&b);
        if (quest_order_bit(&b)) {
            quest_order_h264_hrd(&b);
            hrd = 1;
        }
        if (hrd)
            quest_order_bit(&b);
        quest_order_bit(&b);
        if (quest_order_bit(&b)) {
            quest_order_bit(&b);
            for (int i = 0; i < 4; i++)
                quest_order_ue(&b);
            depth = quest_order_ue(&b);
            return b.bad || depth > QUEST_ORDER_DEPTH ? -1 : (int)depth;
        }
    }
    // Intra-only profiles, marked by constraint_set3, never reorder.
    if (!b.bad && (constraints & 0x10) &&
        (profile == 44 || profile == 86 || profile == 100 || profile == 110 || profile == 122 || profile == 244))
        return 0;
    return -1;
}

/* How many pictures the stream says may be decoded before one that is shown earlier; -1 when it does
 * not say. extradata is the track's avcC or hvcC box. */
static inline int quest_order_declared_depth(int hevc, const uint8_t *data, int size)
{
    if (!data || size < 8 || data[0] != 1)
        return -1;
    if (!hevc) {
        int length = data[6] << 8 | data[7];
        return !(data[5] & 31) || length > size - 8 ? -1 : quest_order_h264_sps(data + 8, length);
    }
    if (size < 23)
        return -1;
    for (int at = 23, arrays = data[22]; arrays > 0 && at + 3 <= size; arrays--) {
        int type = data[at] & 63, units = data[at + 1] << 8 | data[at + 2];
        at += 3;
        for (; units > 0 && at + 2 <= size; units--) {
            int length = data[at] << 8 | data[at + 1];
            at += 2;
            if (length > size - at)
                return -1;
            // A second layer's SPS (stereo, scalable) follows other rules.
            if (type == 33 && length > 2 && !(data[at] & 1) && !(data[at + 1] >> 3))
                return quest_order_h265_sps(data + at, length);
            at += length;
        }
    }
    return -1;
}

typedef struct QuestOrderPicture {
    int64_t pts, duration;
    int32_t poc;
    int shown; // its display time is known
} QuestOrderPicture;

typedef struct QuestOrder {
    int declared; // from the stream, -1 when it does not say
    int depth;    // how many pictures wait: declared, or what was met when the stream does not say
    int met;      // the deepest reordering met so far; 0 leaves every time as it was
    QuestOrderPicture held[QUEST_ORDER_HELD]; // in decoding order, from head on
    int head, count;
    int64_t times[QUEST_ORDER_HELD]; // decoding times no picture has been given yet, oldest first
    int first_time, waiting;
    int64_t past[2 * QUEST_ORDER_HELD]; // the last decoding times, to keep dts at or below pts
    unsigned decoded;
    int32_t history[QUEST_ORDER_DEPTH]; // order counts since the last restart, newest at recent - 1
    unsigned recent;
} QuestOrder;

static inline void quest_order_init(QuestOrder *o, int declared)
{
    memset(o, 0, sizeof(*o));
    o->declared = declared;
    o->depth = declared > 0 ? declared : 0;
}

/* After a seek: everything held is dropped, the reordering met so far is kept. */
static inline void quest_order_reset(QuestOrder *o)
{
    int depth = o->depth, met = o->met;
    quest_order_init(o, o->declared);
    o->depth = depth;
    o->met = met;
}

/* Give the earliest waiting picture the earliest free time, until no more than `keep` are waiting. */
static inline void quest_order_show(QuestOrder *o, int keep)
{
    while (o->waiting > keep) {
        QuestOrderPicture *first = NULL;
        for (int i = 0; i < o->count; i++) {
            QuestOrderPicture *p = &o->held[(o->head + i) % QUEST_ORDER_HELD];
            if (!p->shown && (!first || p->poc < first->poc))
                first = p;
        }
        first->pts = o->times[o->first_time];
        first->shown = 1;
        o->first_time = (o->first_time + 1) % QUEST_ORDER_HELD;
        o->waiting--;
    }
}

/* Add the next picture in decoding order. poc is QUEST_ORDER_NO_POC when it could not be read; `key`
 * is a picture decoding can start at. Returns the slot, or -1 when quest_order_pop() must run first. */
static inline int quest_order_push(QuestOrder *o, int64_t dts, int64_t duration, int32_t poc, int key)
{
    int slot, later = 0, known, readable = poc != QUEST_ORDER_NO_POC;
    QuestOrderPicture *p;

    if (o->count == QUEST_ORDER_HELD) {
        quest_order_show(o, 0);
        return -1;
    }
    known = o->recent < QUEST_ORDER_DEPTH ? (int)o->recent : QUEST_ORDER_DEPTH;
    for (int i = 0; i < known; i++)
        later += o->history[i] > poc;
    // The count starts over at an instantaneous refresh. Other restarts (a spliced file, a picture
    // that could not be read) show as more reordering than the stream allows.
    if (!readable || (key && !poc) || later > (o->declared >= 0 ? o->declared : QUEST_ORDER_DEPTH - 1)) {
        quest_order_show(o, 0);
        o->recent = 0;
        later = 0;
    }
    if (later > o->depth)
        o->depth = later;
    if (later > o->met)
        o->met = later;

    slot = (o->head + o->count) % QUEST_ORDER_HELD;
    p = &o->held[slot];
    p->poc = poc;
    p->shown = 0;
    p->pts = dts;
    p->duration = duration;
    o->past[o->decoded++ % (2 * QUEST_ORDER_HELD)] = dts;
    o->times[(o->first_time + o->waiting) % QUEST_ORDER_HELD] = dts;
    o->count++;
    o->waiting++;
    if (readable)
        o->history[o->recent++ % QUEST_ORDER_DEPTH] = poc;
    quest_order_show(o, readable ? o->depth : 0);
    return slot;
}

/* The end of the track: nothing earlier can follow any more. */
static inline void quest_order_finish(QuestOrder *o)
{
    quest_order_show(o, 0);
}

/* Take the oldest picture in decoding order once its display time is known; -1 when it is not. */
static inline int quest_order_pop(QuestOrder *o, int64_t *pts, int64_t *dts)
{
    int slot = o->head;
    unsigned number = o->decoded - o->count;
    if (!o->count || !o->held[slot].shown)
        return -1;
    *pts = o->held[slot].pts;
    // The usual shift: a picture is decoded as many pictures early as the stream reorders.
    if (number >= (unsigned)o->met)
        *dts = o->past[(number - o->met) % (2 * QUEST_ORDER_HELD)];
    else
        *dts = o->past[0] - (o->met - (int)number) * o->held[slot].duration;
    if (*dts > *pts)
        *dts = *pts;
    o->head = (o->head + 1) % QUEST_ORDER_HELD;
    o->count--;
    return slot;
}

#endif
