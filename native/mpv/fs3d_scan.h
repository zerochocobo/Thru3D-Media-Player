/* Frame packing arrangement SEI (H.264 Annex D.2.26, HEVC D.2.16) in one coded
 * picture: the explicit bitstream signal for frame-sequential stereo
 * (arrangement type 5) and, per picture, which eye it carries. Pure C, no
 * allocation; shared by the playback preflight and its host tests. */
#ifndef THRU3D_FS3D_SCAN_H
#define THRU3D_FS3D_SCAN_H

#include <stddef.h>
#include <stdint.h>

typedef struct ThruFs3dSei {
    int present;          /* a frame packing message was read */
    int cancelled;        /* it cancels an earlier arrangement */
    int type;             /* 3 side by side, 4 top-bottom, 5 temporal interleaving */
    int interpretation;   /* 1: frame 0 is the left view, 2: the right view, 0: unstated */
    int frame0;           /* type 5: this picture is frame 0 of its pair */
} ThruFs3dSei;

typedef struct ThruFs3dBits { const uint8_t *data; size_t size, bit; } ThruFs3dBits;

static inline int thru_fs3d_bit(ThruFs3dBits *b)
{
    if (b->bit >= b->size * 8) return -1;
    int value = (b->data[b->bit >> 3] >> (7 - (b->bit & 7))) & 1;
    b->bit++;
    return value;
}

static inline int thru_fs3d_bits(ThruFs3dBits *b, int count)
{
    int value = 0;
    while (count-- > 0) {
        int bit = thru_fs3d_bit(b);
        if (bit < 0) return -1;
        value = (value << 1) | bit;
    }
    return value;
}

static inline int thru_fs3d_ue(ThruFs3dBits *b)
{
    int zeros = 0, bit;
    while ((bit = thru_fs3d_bit(b)) == 0) if (++zeros > 20) return -1;
    if (bit < 0) return -1;
    int rest = zeros ? thru_fs3d_bits(b, zeros) : 0;
    return rest < 0 ? -1 : (1 << zeros) - 1 + rest;
}

/* One SEI NAL unit body (after the NAL header). */
static inline void thru_fs3d_sei_messages(const uint8_t *nal, size_t size, ThruFs3dSei *out)
{
    uint8_t rbsp[2048];
    size_t length = 0, zeros = 0;
    for (size_t i = 0; i < size && length < sizeof(rbsp); i++) {
        if (zeros >= 2 && nal[i] == 3) { zeros = 0; continue; } /* emulation prevention */
        zeros = nal[i] ? 0 : zeros + 1;
        rbsp[length++] = nal[i];
    }
    size_t at = 0;
    while (at + 2 <= length) {
        unsigned type = 0, payload = 0;
        while (at < length && rbsp[at] == 0xff) { type += 255; at++; }
        if (at >= length) return;
        type += rbsp[at++];
        while (at < length && rbsp[at] == 0xff) { payload += 255; at++; }
        if (at >= length) return;
        payload += rbsp[at++];
        if (payload > length - at) return;
        if (type == 45) {
            ThruFs3dBits bits = { rbsp + at, payload, 0 };
            int cancel;
            if (thru_fs3d_ue(&bits) < 0 || (cancel = thru_fs3d_bit(&bits)) < 0) return;
            out->present = 1;
            out->cancelled = cancel;
            if (!cancel) {
                int type7 = thru_fs3d_bits(&bits, 7);
                int quincunx = thru_fs3d_bit(&bits);
                int interpretation = thru_fs3d_bits(&bits, 6);
                int flags = thru_fs3d_bits(&bits, 4); /* spatial flipping, frame0 flipped, field views, current is frame 0 */
                if (type7 < 0 || quincunx < 0 || interpretation < 0 || flags < 0) { out->present = 0; return; }
                out->type = type7;
                out->interpretation = interpretation;
                out->frame0 = flags & 1;
            }
            return;
        }
        at += payload;
    }
}

/* data: one access unit. nal_length: 1..4 length-prefixed NAL units (MP4, MKV), 0 Annex B start codes. */
static inline void thru_fs3d_packet_sei(const uint8_t *data, size_t size, int hevc, int nal_length, ThruFs3dSei *out)
{
    out->present = out->cancelled = out->type = out->interpretation = out->frame0 = 0;
    size_t at = 0;
    while (!out->present) {
        size_t begin, end;
        if (nal_length > 0) {
            if (size - at < (size_t)nal_length || at > size) return;
            size_t length = 0;
            for (int i = 0; i < nal_length; i++) length = (length << 8) | data[at + i];
            begin = at + nal_length;
            if (length > size - begin) return;
            end = begin + length;
            at = end;
        } else {
            while (at + 3 <= size && !(data[at] == 0 && data[at + 1] == 0 && data[at + 2] == 1)) at++;
            if (at + 3 > size) return;
            begin = at + 3;
            end = begin;
            while (end + 3 <= size && !(data[end] == 0 && data[end + 1] == 0 && data[end + 2] == 1)) end++;
            if (end + 3 > size) end = size;
            at = end;
        }
        if (hevc) {
            if (end - begin > 2 && ((data[begin] >> 1) & 0x3f) == 39) thru_fs3d_sei_messages(data + begin + 2, end - begin - 2, out);
            else if (end - begin > 2 && ((data[begin] >> 1) & 0x3f) < 32) return; /* slice data: SEI precedes it */
        } else {
            int type = end > begin ? data[begin] & 0x1f : 0;
            if (type == 6 && end - begin > 1) thru_fs3d_sei_messages(data + begin + 1, end - begin - 1, out);
            else if (type == 1 || type == 5) return;
        }
    }
}

/* Length-prefix size of the stream's packets from its decoder configuration, 0 for Annex B. */
static inline int thru_fs3d_nal_length(const uint8_t *extradata, size_t size, int hevc)
{
    if (!extradata) return 0;
    if (!hevc) return size >= 7 && extradata[0] == 1 ? (extradata[4] & 3) + 1 : 0;
    return size >= 23 && (extradata[0] || extradata[1] || extradata[2] > 1) ? (extradata[21] & 3) + 1 : 0;
}

#endif
