"""Generate 0010-ffmpeg-mediacodec-skip-nonref.patch on the stall (0009) patched mediacodecdec.c.

MPV asks a decoder to skip non-reference pictures (AVCodecContext.skip_frame = AVDISCARD_NONREF)
when video falls behind audio with --framedrop=decoder, and before the target of an exact seek.
FFmpeg's software decoders honour it; the MediaCodec wrapper ignores it and feeds every packet. A
decoder slower than the source (QIYU A091 and Quest 2: Snapdragon 865 class, about 48 fps at 8K,
given 8K 59.94 fps) then falls further behind for good: A/V drift grew past 20 s in a user log, MPV
dropped almost every decoded frame at the VO and about 4 frames a second reached the screen.

Now, while skip_frame asks for it, a packet whose pictures are all non-reference is not sent to
MediaCodec: HEVC sub-layer non-reference VCL types (TRAIL_N, TSA_N, STSA_N, RADL_N, RASL_N and the
reserved even types up to 14) in the highest temporal sub-layer of the stream's SPS, base layer only;
H.264 slices with nal_ref_idc 0. Nothing references these pictures, so the rest decode unchanged.
About a third of the pictures in typical 8K HEVC files are such, which brings 59.94 fps under 48.

AV1 (2026-12: a PICO Space Pro decodes 8K 59.94 AV1 at about 57 fps and showed 9): a packet, one
temporal unit, whose only frame is shown and has refresh_frame_flags 0. A unit that also carries hidden
frames, a sequence header, a key frame or scalability layers is always sent, as is every unit of a
stream with decoder model info (its header fields are not parsed). In a DeoVR 8K sample that is 16%.

Kept conservative: nothing is skipped until an SPS gave the sub-layer count, nor for packets with a
reference picture, enhancement layers (MV-HEVC), MVC or no VCL NAL at all.

THRU3D_MEDIACODEC_SKIP_NONREF (Debug device probes only, set by the player) skips such packets
always, so the effect can be checked on a decoder that keeps up anyway.
"""
import difflib
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
DIRECTORY = ROOT/'native/mpv/patches'
NAME = 'libavcodec/mediacodecdec.c'


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def edit(text):
    def rep(old, new):
        nonlocal text
        if text.count(old) != 1:
            raise ValueError('Unexpected mediacodecdec.c layout: ' + old.splitlines()[0])
        text = text.replace(old, new)
    rep('''    int quest_stalled;
    int quest_emulate_stall;
} MediaCodecContext;
''', '''    int quest_stalled;
    int quest_emulate_stall;
    // Thru3D patch 0010: non-reference pictures MPV asked to skip are not sent to MediaCodec.
    int quest_max_tid; // the SPS's highest temporal sub-layer, -1 until an SPS was seen
    int quest_av1_order_bits; // AV1 sequence header: -1 until a supported one was seen
    int quest_av1_id_bits, quest_av1_screen, quest_av1_integer_mv; // the latter two: 2 = per frame
    int quest_force_skip;
    int64_t quest_skipped;
} MediaCodecContext;
''')
    rep('''#define QUEST_FEED_STALL_US INT64_C(3000000)
''', '''#define QUEST_FEED_STALL_US INT64_C(3000000)

// Thru3D patch 0010, AV1: header bits, most significant first; reads past the end are zero and leave
// bit > end.
typedef struct QuestBits {
    const uint8_t *data;
    int bit, end;
} QuestBits;

static unsigned quest_bits(QuestBits *b, int count)
{
    unsigned value = 0;
    for (; count > 0; count--, b->bit++)
        value = value << 1 | (b->bit < b->end ? b->data[b->bit >> 3] >> (7 - (b->bit & 7)) & 1 : 0);
    return value;
}

// Thru3D patch 0010: the AV1 sequence header fields a frame header needs up to refresh_frame_flags.
static void quest_av1_sequence(MediaCodecContext *s, const uint8_t *data, int size)
{
    QuestBits b = { data, 0, FFMIN(size, 256) * 8 };
    int i, count, delay, width, height, order, id = 0, screen, integer_mv = 2;
    s->quest_av1_order_bits = -1;
    quest_bits(&b, 4); // seq_profile, still_picture
    if (quest_bits(&b, 1)) // reduced_still_picture_header
        return;
    if (quest_bits(&b, 1)) { // timing_info
        quest_bits(&b, 32);
        quest_bits(&b, 32);
        if (quest_bits(&b, 1)) { // equal_picture_interval: num_ticks_per_picture_minus_1, uvlc
            for (i = 0; i < 32 && !quest_bits(&b, 1); i++);
            if (i < 32)
                quest_bits(&b, i);
        }
        if (quest_bits(&b, 1)) // decoder_model_info: adds frame header fields
            return;
    }
    delay = quest_bits(&b, 1); // initial_display_delay_present_flag
    count = quest_bits(&b, 5) + 1;
    for (i = 0; i < count; i++) {
        if (quest_bits(&b, 12)) // operating_point_idc: scalable
            return;
        if (quest_bits(&b, 5) > 7) // seq_level_idx, seq_tier
            quest_bits(&b, 1);
        if (delay && quest_bits(&b, 1))
            quest_bits(&b, 4);
    }
    width = quest_bits(&b, 4) + 1;
    height = quest_bits(&b, 4) + 1;
    quest_bits(&b, width);
    quest_bits(&b, height);
    if (quest_bits(&b, 1)) { // frame_id_numbers_present_flag
        id = quest_bits(&b, 4) + 2;
        id += quest_bits(&b, 3) + 1;
    }
    quest_bits(&b, 7); // superblock size up to enable_dual_filter
    order = quest_bits(&b, 1);
    if (order)
        quest_bits(&b, 2);
    screen = quest_bits(&b, 1) ? 2 : quest_bits(&b, 1);
    if (screen)
        integer_mv = quest_bits(&b, 1) ? 2 : quest_bits(&b, 1);
    if (order)
        order = quest_bits(&b, 3) + 1;
    if (b.bit > b.end)
        return;
    s->quest_av1_order_bits = order;
    s->quest_av1_id_bits = id;
    s->quest_av1_screen = screen;
    s->quest_av1_integer_mv = integer_mv;
}

// Thru3D patch 0010: an inter or intra-only AV1 frame that is shown and stored in no reference slot.
static int quest_av1_nonref_frame(MediaCodecContext *s, const uint8_t *data, int size)
{
    QuestBits b = { data, 0, FFMIN(size, 64) * 8 };
    int type, resilient;
    if (s->quest_av1_order_bits < 0 || quest_bits(&b, 1)) // show_existing_frame
        return 0;
    type = quest_bits(&b, 2);
    if ((type != 1 && type != 2) || !quest_bits(&b, 1)) // key or switch frame; show_frame
        return 0;
    resilient = quest_bits(&b, 1);
    quest_bits(&b, 1); // disable_cdf_update
    if ((s->quest_av1_screen == 2 ? quest_bits(&b, 1) : s->quest_av1_screen) && s->quest_av1_integer_mv == 2)
        quest_bits(&b, 1);
    quest_bits(&b, s->quest_av1_id_bits);
    quest_bits(&b, 1); // frame_size_override_flag
    quest_bits(&b, s->quest_av1_order_bits);
    if (type == 1 && !resilient)
        quest_bits(&b, 3); // primary_ref_frame
    return !quest_bits(&b, 8) && b.bit <= b.end;
}

// Thru3D patch 0010: whether the AV1 temporal unit holds exactly one frame and nothing references it.
// Reads its sequence header either way.
static int quest_av1_nonref_unit(MediaCodecContext *s, const uint8_t *p, int size)
{
    int frames = 0, keep = 0;
    while (size > 0) {
        int type = p[0] >> 3 & 15, head = p[0] & 4 ? 2 : 1, i;
        uint64_t length = 0;
        if (p[0] & 0x80 || head > size)
            return 0;
        if (p[0] & 2) { // obu_has_size_field
            for (i = 0; i < 8; i++) {
                if (head >= size)
                    return 0;
                length |= (uint64_t)(p[head] & 0x7f) << (7 * i);
                if (!(p[head++] & 0x80))
                    break;
            }
            if (i == 8 || length > size - head)
                return 0;
        } else {
            length = size - head;
        }
        if (p[0] & 4) // temporal or spatial layers
            keep = 1;
        if (type == 1) {
            quest_av1_sequence(s, p + head, length);
            keep = 1;
        } else if (type == 3 || type == 6) { // frame header, frame
            frames++;
            if (!quest_av1_nonref_frame(s, p + head, length))
                keep = 1;
        } else if (type == 8) { // tile list
            keep = 1;
        }
        p += head + length;
        size -= head + length;
    }
    return frames == 1 && !keep;
}

// Thru3D patch 0010: the packet (one access unit, Annex B after the bitstream filter) holds only
// pictures nothing references, so it can be skipped when MPV asks for it. HEVC: sub-layer
// non-reference VCL types in the highest temporal sub-layer, base layer only. H.264: nal_ref_idc 0.
// A parameter set before the first slice updates the sub-layer count either way.
static int quest_nonref_packet(AVCodecContext *avctx, MediaCodecContext *s, const AVPacket *pkt, int scan_all)
{
    const uint8_t *p = pkt->data, *end = pkt->data + pkt->size;
    int hevc = avctx->codec_id == AV_CODEC_ID_HEVC, vcl = 0;
    if (p && avctx->codec_id == AV_CODEC_ID_AV1)
        return quest_av1_nonref_unit(s, p, pkt->size);
    if (!p || (!hevc && avctx->codec_id != AV_CODEC_ID_H264))
        return 0;
    while (end - p >= 4) {
        if (p[0] || p[1] || p[2] != 1) {
            p++;
            continue;
        }
        p += 3;
        if (hevc) {
            int type, layer, tid;
            if (end - p < 2)
                break;
            type = (p[0] >> 1) & 0x3f;
            layer = ((p[0] & 1) << 5) | (p[1] >> 3);
            tid = (p[1] & 7) - 1;
            if (layer)
                return 0;
            if (type == 33 && end - p >= 3)
                s->quest_max_tid = (p[2] >> 1) & 7;
            if (type < 32) {
                if (type > 14 || (type & 1) || s->quest_max_tid < 0 || tid != s->quest_max_tid)
                    return 0;
                vcl++;
                if (!scan_all)
                    return 1;
            }
        } else {
            int type = p[0] & 0x1f;
            if (type == 14 || type == 15 || type == 20)
                return 0;
            if (type >= 1 && type <= 5) {
                if (type == 5 || (p[0] & 0x60))
                    return 0;
                vcl++;
                if (!scan_all)
                    return 1;
            }
        }
    }
    return vcl > 0;
}

// Thru3D patch 0010: whether to drop this packet instead of sending it. Key frames are only read for
// their parameter sets; everything else is read only while skipping is asked for.
static int quest_skip_packet(AVCodecContext *avctx, MediaCodecContext *s, const AVPacket *pkt)
{
    if (avctx->codec_type != AVMEDIA_TYPE_VIDEO)
        return 0;
    if ((avctx->codec_id == AV_CODEC_ID_HEVC || avctx->codec_id == AV_CODEC_ID_AV1) && (pkt->flags & AV_PKT_FLAG_KEY)) {
        quest_nonref_packet(avctx, s, pkt, 0);
        return 0;
    }
    if (!s->quest_force_skip && avctx->skip_frame < AVDISCARD_NONREF)
        return 0;
    if (!quest_nonref_packet(avctx, s, pkt, 1))
        return 0;
    if (++s->quest_skipped == 1 || s->quest_skipped % 600 == 0)
        av_log(avctx, AV_LOG_INFO, "Thru3D skipped %" PRId64 " non-reference pictures\\n", s->quest_skipped);
    return 1;
}
''')
    rep('''    s->quest_emulate_stall = getenv("THRU3D_MEDIACODEC_EMULATE_STALL") != NULL;
''', '''    s->quest_emulate_stall = getenv("THRU3D_MEDIACODEC_EMULATE_STALL") != NULL;
    // Device probes only (Debug builds set it): skip non-reference pictures even when keeping up.
    s->quest_force_skip = getenv("THRU3D_MEDIACODEC_SKIP_NONREF") != NULL;
    s->quest_max_tid = -1;
    s->quest_av1_order_bits = -1;
    // av1C: four bytes, then the sequence header, which a file need not repeat in its packets.
    if (avctx->codec_id == AV_CODEC_ID_AV1 && avctx->extradata_size > 4 && avctx->extradata[0] == 0x81)
        quest_av1_nonref_unit(s, avctx->extradata + 4, avctx->extradata_size - 4);
    s->quest_skipped = 0;
''')
    rep('''        /* fetch new packet or eof */
        ret = ff_decode_get_packet(avctx, &s->buffered_pkt);
        if (ret >= 0) {
''', '''        /* fetch new packet or eof */
        ret = ff_decode_get_packet(avctx, &s->buffered_pkt);
        if (ret >= 0 && s->quest_dovi.enabled != 3 && quest_skip_packet(avctx, s, &s->buffered_pkt)) {
            /* Thru3D patch 0010: a picture nothing references, skipped as MPV asked */
            av_packet_unref(&s->buffered_pkt);
            continue;
        }
        if (ret >= 0) {
''')
    return text


def main():
    ffmpeg = Path(sys.argv[1]) # Explicit pinned FFmpeg source directory required.
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from mediacodec_framerate_patch import unapply_framerate_patch
    from mediacodec_skip_patch import unapply_skip_patch
    # 0012 edits the file this patch leaves: regenerate it (create_mediacodec_framerate_patch.py) next.
    unapply_framerate_patch(ffmpeg)
    unapply_skip_patch(ffmpeg)
    stall = json.loads((DIRECTORY/'mediacodec-stall-manifest.json').read_text())
    source = (ffmpeg/NAME).read_bytes()
    if sha_bytes(source) != stall['patched_files_sha256'][NAME]:
        raise ValueError('mediacodecdec.c is not the stall (0009) patched base')
    before = source.decode()
    after = edit(before)
    patch = ''.join(difflib.unified_diff(before.splitlines(True), after.splitlines(True),
                                         'a/' + NAME, 'b/' + NAME, n=3))
    patch_path = DIRECTORY/'0010-ffmpeg-mediacodec-skip-nonref.patch'
    patch_path.write_text(patch, newline='\n')
    subprocess.run(['git', 'apply', '--check', str(patch_path)], cwd=ffmpeg, check=True)
    record = {
        'purpose': 'Skip non-reference pictures before MediaCodec when MPV asks (falling behind, exact-seek pre-roll)',
        'stall_patch_sha256': stall['patch_sha256'],
        'base_files_sha256': {NAME: sha_bytes(source)},
        'patched_files_sha256': {NAME: sha_bytes(after.encode())},
        'patch_sha256': sha_bytes(patch_path.read_bytes()),
        'inputs_sha256': {'tools/environment/mpv-linux/create_mediacodec_skip_patch.py':
                          sha_bytes((ROOT/'tools/environment/mpv-linux/create_mediacodec_skip_patch.py').read_bytes())},
    }
    (DIRECTORY/'mediacodec-skip-manifest.json').write_text(json.dumps(record, indent=2) + '\n', newline='\n')
    print('0010 MediaCodec non-reference skip patch generated', record['patch_sha256'])


if __name__ == '__main__':
    main()
