// Thru3D: E-AC-3 tracks that also carry Dolby Atmos. The ordinary decoder plays
// their 5.1 or 7.1. The decoder that came with the headset may give the speakers
// above the listener as well. Whether it does shows only in what comes out of it,
// so it is tried on the first packets of the track while these are kept: with
// speakers above it goes on, without them the ordinary decoder carries on from
// the packet it had got to. Nothing is heard before that, so there is no gap and
// the ordinary sound is the same to the last bit.
//
// Copied into mpv's audio/decode by tools/environment/mpv-linux/create_atmos_patch.py.
// Every function runs on the thread that decodes.
#pragma once

#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include <libavcodec/avcodec.h>
#include <libavcodec/defs.h>
#include <libavutil/channel_layout.h>
#include <libavutil/common.h>
#include <libavutil/time.h>

#define QUEST_ATMOS_DECODER "eac3_mediacodec"
#define QUEST_ATMOS_KEPT 12               // 32 ms each
#define QUEST_ATMOS_WAIT INT64_C(1000000) // For the first sound, once every kept packet has gone in.

// Dolby's decoder turns every film to the same loudness, its dialogue this many dB below full scale, where
// FFmpeg leaves it as it is. Patch 0019 asks for this level, the lowest one it takes: louder ones flatten more.
#define QUEST_ATMOS_DIALOGUE 18

enum quest_atmos_state {
    QUEST_ATMOS_NONE = 0, // The ordinary decoder, and nothing left to find out.
    QUEST_ATMOS_LOOKING,  // The first packet tells whether the track has any.
    QUEST_ATMOS_TRYING,
    QUEST_ATMOS_SYSTEM,   // The headset's decoder is heard. The ordinary one stands by.
    QUEST_ATMOS_BACK,     // The ordinary decoder gets the kept packets.
};

struct quest_atmos {
    enum quest_atmos_state state;
    AVCodecContext *other; // The one of the two that is not heard.
    AVPacket *kept[QUEST_ATMOS_KEPT];
    int count, next;       // Packets kept, and the next one to give.
    AVFrame *first;        // What the ordinary decoder made of the first packets,
    int looked;            // and how many those were.
    bool ended, told;      // The track ended while it was tried. The decoder knows.
    int dialogue;          // How many dB below full scale the track says its dialogue is, 0 before the first packet.
    int64_t began, full;   // When trying began, and when every kept packet had gone in.
    const char *why;       // What to report, once: see quest_atmos_news().
};

// This headset has no such decoder, or it gives no speakers above. Not asked again until the app restarts.
static atomic_bool quest_atmos_useless;

static inline void quest_atmos_drop(struct quest_atmos *a)
{
    for (int i = 0; i < a->count; i++)
        av_packet_free(&a->kept[i]);
    av_frame_free(&a->first);
    a->count = a->next = a->looked = 0;
    a->ended = a->told = false;
    a->began = a->full = 0;
}

static inline void quest_atmos_done(struct quest_atmos *a)
{
    quest_atmos_drop(a);
    a->state = QUEST_ATMOS_NONE;
}

static inline void quest_atmos_free(struct quest_atmos *a)
{
    quest_atmos_done(a);
    avcodec_free_context(&a->other);
}

// Only for the ordinary decoder of an E-AC-3 track, before its first packet.
static inline void quest_atmos_start(struct quest_atmos *a, const AVCodecContext *avctx)
{
    if (avctx->codec_id == AV_CODEC_ID_EAC3 && !atomic_load(&quest_atmos_useless))
        a->state = QUEST_ATMOS_LOOKING;
}

static inline const char *quest_atmos_news(struct quest_atmos *a)
{
    const char *why = a->why;
    a->why = NULL;
    return why;
}

static inline bool quest_atmos_above(const AVChannelLayout *layout)
{
    for (int i = 0; i < layout->nb_channels; i++) {
        enum AVChannel id = av_channel_layout_channel_from_index(layout, i);
        if ((id >= AV_CHAN_TOP_CENTER && id <= AV_CHAN_TOP_BACK_RIGHT) ||
            id == AV_CHAN_TOP_SIDE_LEFT || id == AV_CHAN_TOP_SIDE_RIGHT)
            return true;
    }
    return false;
}

static inline bool quest_atmos_keep(struct quest_atmos *a, const AVPacket *pkt)
{
    if (a->count == QUEST_ATMOS_KEPT || !(a->kept[a->count] = av_packet_clone(pkt)))
        return false;
    a->count++;
    return true;
}

// Back to the ordinary decoder with the packets it has not been heard with.
static inline void quest_atmos_refuse(struct quest_atmos *a, const char *why, bool useless)
{
    // One that failed after holding the film up would do so for every film.
    if (useless || av_gettime_relative() - a->began > QUEST_ATMOS_WAIT)
        atomic_store(&quest_atmos_useless, true);
    a->why = why;
    avcodec_free_context(&a->other);
    a->next = a->looked;
    a->told = false;
    a->state = QUEST_ATMOS_BACK;
}

// The headset's decoder broke down in the middle of a film: 5.1 from the next packet on.
static inline void quest_atmos_leave(struct quest_atmos *a, AVCodecContext **avctx)
{
    avcodec_free_context(avctx);
    *avctx = a->other;
    a->other = NULL;
    a->state = QUEST_ATMOS_NONE;
    a->why = "stopped working";
}

// After a seek.
static inline void quest_atmos_reset(struct quest_atmos *a)
{
    if (a->other)
        avcodec_flush_buffers(a->other);
    if (a->state == QUEST_ATMOS_BACK)
        quest_atmos_done(a);
    else
        quest_atmos_drop(a);
}

// dialnorm of the packet's first frame.
static inline void quest_atmos_level(struct quest_atmos *a, const AVPacket *pkt)
{
    if (pkt->size < 7 || pkt->data[0] != 0x0b || pkt->data[1] != 0x77)
        return;
    int level = (pkt->data[5] & 7) << 2 | pkt->data[6] >> 6;
    a->dialogue = level ? level : 31; // 0 is reserved, and stands for 31
}

// The dialogue as loud as the ordinary decoder has it. The timestamps are right as they come.
static inline void quest_atmos_match(const struct quest_atmos *a, AVFrame *frame)
{
    if (frame->format != AV_SAMPLE_FMT_S16 || !a->dialogue || a->dialogue == QUEST_ATMOS_DIALOGUE ||
        av_frame_make_writable(frame) < 0)
        return;
    int gain = lrint(65536 * pow(10, (QUEST_ATMOS_DIALOGUE - a->dialogue) / 20.0));
    int16_t *data = (int16_t *)frame->data[0];
    for (int i = 0, n = frame->nb_samples * frame->ch_layout.nb_channels; i < n; i++)
        data[i] = av_clip_int16((data[i] * (int64_t)gain + 32768) >> 16);
}

static inline int quest_atmos_send(struct quest_atmos *a, AVCodecContext **avctx, const AVPacket *pkt)
{
    if (pkt && a->state != QUEST_ATMOS_NONE)
        quest_atmos_level(a, pkt);
    if (a->state == QUEST_ATMOS_TRYING) {
        // quest_atmos_receive() asks for no more than can be kept.
        if (!pkt)
            a->ended = true;
        else if (!quest_atmos_keep(a, pkt))
            return AVERROR(EAGAIN);
        return 0;
    }
    if (a->state == QUEST_ATMOS_LOOKING && (!pkt || !quest_atmos_keep(a, pkt)))
        quest_atmos_done(a);
    int ret = avcodec_send_packet(*avctx, pkt);
    if (a->state == QUEST_ATMOS_SYSTEM && ret < 0 && ret != AVERROR(EAGAIN) && ret != AVERROR_EOF) {
        quest_atmos_leave(a, avctx);
        ret = avcodec_send_packet(*avctx, pkt);
    }
    return ret;
}

static inline int quest_atmos_next(struct quest_atmos *a, AVCodecContext **avctx, AVFrame *frame,
                                   AVCodecContext *(*make)(void *ctx, const AVCodecContext *from), void *ctx)
{
    int ret;
    if (a->state == QUEST_ATMOS_LOOKING) {
        ret = avcodec_receive_frame(*avctx, frame);
        if (ret < 0)
            return ret;
        if ((*avctx)->profile != AV_PROFILE_EAC3_DDP_ATMOS) {
            quest_atmos_done(a);
            return ret;
        }
        AVFrame *first = av_frame_alloc();
        a->other = first ? make(ctx, *avctx) : NULL;
        if (!a->other) {
            av_frame_free(&first);
            atomic_store(&quest_atmos_useless, true);
            a->why = "none on this headset";
            quest_atmos_done(a);
            return ret;
        }
        av_frame_move_ref(first, frame);
        a->first = first;
        a->looked = a->count;
        a->state = QUEST_ATMOS_TRYING;
    }
    if (a->state == QUEST_ATMOS_TRYING && !a->began)
        a->began = av_gettime_relative();
    while (a->state == QUEST_ATMOS_TRYING) {
        ret = avcodec_receive_frame(a->other, frame);
        if (ret >= 0) {
            if (quest_atmos_above(&frame->ch_layout)) {
                AVCodecContext *ordinary = *avctx;
                *avctx = a->other;
                (*avctx)->profile = AV_PROFILE_EAC3_DDP_ATMOS;
                a->other = ordinary;
                avcodec_flush_buffers(ordinary);
                // What was kept and not given yet still has to go in, see below.
                a->state = QUEST_ATMOS_SYSTEM;
                a->why = "chosen";
                return ret;
            }
            av_frame_unref(frame);
            quest_atmos_refuse(a, "no speakers above", true);
            break;
        }
        if (ret != AVERROR(EAGAIN)) {
            quest_atmos_refuse(a, "failed", false);
            break;
        }
        if (a->next < a->count) {
            ret = avcodec_send_packet(a->other, a->kept[a->next]);
            if (ret >= 0) {
                a->next++;
                continue;
            }
        } else if (a->ended && !a->told) {
            ret = avcodec_send_packet(a->other, NULL);
            if (ret >= 0) {
                a->told = true;
                continue;
            }
        } else if (!a->ended && a->count < QUEST_ATMOS_KEPT) {
            return AVERROR(EAGAIN);
        }
        if (ret != AVERROR(EAGAIN)) {
            quest_atmos_refuse(a, "failed", false);
            break;
        }
        int64_t now = av_gettime_relative();
        if (!a->full)
            a->full = now;
        if (now - a->full > QUEST_ATMOS_WAIT) {
            quest_atmos_refuse(a, "too slow", true);
            break;
        }
        av_usleep(5000);
    }
    if (a->state == QUEST_ATMOS_BACK && a->first) {
        av_frame_move_ref(frame, a->first);
        av_frame_free(&a->first);
        return 0;
    }
    // Packets that were kept go in before new ones are asked for, to whichever of the two was chosen.
    while (a->count) {
        ret = avcodec_receive_frame(*avctx, frame);
        if (ret == AVERROR(EAGAIN)) {
            if (a->next < a->count) {
                ret = avcodec_send_packet(*avctx, a->kept[a->next]);
                if (ret != AVERROR(EAGAIN))
                    a->next++; // One that cannot be decoded is passed over, as ever.
                if (ret == AVERROR(EAGAIN) || ret >= 0 || a->state == QUEST_ATMOS_BACK)
                    continue;
            } else {
                if (a->ended && !a->told)
                    avcodec_send_packet(*avctx, NULL);
                quest_atmos_drop(a);
                break;
            }
        }
        if (a->state == QUEST_ATMOS_SYSTEM && ret < 0 && ret != AVERROR_EOF) {
            quest_atmos_drop(a);
            quest_atmos_leave(a, avctx);
            return AVERROR(EAGAIN);
        }
        return ret;
    }
    if (a->state == QUEST_ATMOS_BACK)
        a->state = QUEST_ATMOS_NONE;
    ret = avcodec_receive_frame(*avctx, frame);
    if (a->state == QUEST_ATMOS_SYSTEM && ret < 0 && ret != AVERROR(EAGAIN) && ret != AVERROR_EOF) {
        quest_atmos_leave(a, avctx);
        return AVERROR(EAGAIN);
    }
    return ret;
}

// make() returns the headset's decoder for the same track, or NULL.
static inline int quest_atmos_receive(struct quest_atmos *a, AVCodecContext **avctx, AVFrame *frame,
                                      AVCodecContext *(*make)(void *ctx, const AVCodecContext *from), void *ctx)
{
    int ret = quest_atmos_next(a, avctx, frame, make, ctx);
    if (ret >= 0 && a->state == QUEST_ATMOS_SYSTEM)
        quest_atmos_match(a, frame);
    return ret;
}
