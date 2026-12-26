"""Generate 0017-ffmpeg-mov-display-order.patch on the pinned mov.c and isom.h.

An MP4 written from a raw stream can lack "ctts", the table that tells when each picture is shown.
FFmpeg then reports decoding times as display times. native/mpv/display_order.h explains what that
does to playback and works the order out again; this patch copies it into libavformat and runs the
video packets of such a track through it. Every reader of the file gets the right times: MPV, the
thumbnails, clip saving and reverse playback.

A track takes this path only when all of these hold: H.264 or HEVC, not fragmented, no "ctts" at all,
and the stream does not rule reordering out. Any other packet is returned exactly as before.
"""
import difflib
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
DIRECTORY = ROOT/'native/mpv/patches'
PATCH = '0017-ffmpeg-mov-display-order.patch'
HEADER = 'native/mpv/display_order.h'
COPY = 'libavformat/quest_display_order.h'
SELF = 'tools/environment/mpv-linux/create_display_order_patch.py'


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError('Unexpected FFmpeg layout: ' + old.strip().splitlines()[0])
    return text.replace(old, new)


def edit_isom(text):
    return replace_once(text, '''    struct IAMFDemuxContext *iamf;
    int iamf_stream_offset;
} MOVStreamContext;
''', '''    struct IAMFDemuxContext *iamf;
    int iamf_stream_offset;

    struct MOVDisplayOrder *display_order; // Thru3D patch 0017: set when the track lost its display order
} MOVStreamContext;
''')


def edit_mov(text):
    text = replace_once(text, '''#include "libavcodec/ac3tab.h"
''', '''#include "libavcodec/ac3tab.h"
#include "libavcodec/avcodec.h"
''')
    text = replace_once(text, '''#include "mov_chan.h"
''', '''#include "mov_chan.h"
#include "quest_display_order.h"
''')
    text = replace_once(text, '''static void mov_free_stream_context(AVFormatContext *s, AVStream *st)
{
''', '''// Thru3D patch 0017: H.264/HEVC tracks without "ctts". See quest_display_order.h.
typedef struct MOVDisplayOrder {
    QuestOrder order;
    AVPacket *held[QUEST_ORDER_HELD]; // same slots as order.held
    AVCodecParserContext *parser;
    AVCodecContext *codec;
} MOVDisplayOrder;

static void mov_display_order_free(MOVDisplayOrder **order)
{
    if (!*order)
        return;
    for (int i = 0; i < QUEST_ORDER_HELD; i++)
        av_packet_free(&(*order)->held[i]);
    av_parser_close((*order)->parser);
    avcodec_free_context(&(*order)->codec);
    av_freep(order);
}

static void mov_display_order_open(AVFormatContext *s, AVStream *st)
{
    MOVContext *mov = s->priv_data;
    MOVStreamContext *sc = st->priv_data;
    const AVCodecParameters *par = st->codecpar;
    MOVDisplayOrder *order;
    int depth;

    if (!sc || sc->display_order || par->codec_type != AVMEDIA_TYPE_VIDEO || sc->ctts_count ||
        (par->codec_id != AV_CODEC_ID_H264 && par->codec_id != AV_CODEC_ID_HEVC) ||
        mov->trex_count || mov->frag_index.nb_items || st->disposition & AV_DISPOSITION_ATTACHED_PIC ||
        ffstream(st)->nb_index_entries < 2)
        return;
    depth = quest_order_declared_depth(par->codec_id == AV_CODEC_ID_HEVC, par->extradata, par->extradata_size);
    if (!depth)
        return;
    order = av_mallocz(sizeof(*order));
    if (!order)
        return;
    quest_order_init(&order->order, depth);
    order->parser = av_parser_init(par->codec_id);
    order->codec = avcodec_alloc_context3(NULL);
    if (!order->parser || !order->codec || avcodec_parameters_to_context(order->codec, par) < 0) {
        mov_display_order_free(&order);
        return;
    }
    order->parser->flags |= PARSER_FLAG_COMPLETE_FRAMES;
    sc->display_order = order;
    av_log(s, AV_LOG_INFO, "Thru3D display order: stream %d has no composition times, depth %d\\n",
           st->index, depth);
}

// A seek: the held packets belong to the old place.
static void mov_display_order_reset(AVFormatContext *s)
{
    for (unsigned i = 0; i < s->nb_streams; i++) {
        AVStream *st = s->streams[i];
        MOVStreamContext *sc = st->priv_data;
        MOVDisplayOrder *order = sc ? sc->display_order : NULL;
        if (!order)
            continue;
        quest_order_reset(&order->order);
        for (int j = 0; j < QUEST_ORDER_HELD; j++)
            if (order->held[j])
                av_packet_unref(order->held[j]);
        // The parser carries the high bits of the picture order count.
        av_parser_close(order->parser);
        order->parser = av_parser_init(st->codecpar->codec_id);
        if (order->parser)
            order->parser->flags |= PARSER_FLAG_COMPLETE_FRAMES;
    }
}

static int mov_display_order_push(MOVDisplayOrder *order, AVPacket *pkt)
{
    int slot, key = 0;
    int32_t poc = QUEST_ORDER_NO_POC;

    if (order->parser) {
        uint8_t *data;
        int size;
        order->parser->output_picture_number = QUEST_ORDER_NO_POC;
        av_parser_parse2(order->parser, order->codec, &data, &size, pkt->data, pkt->size,
                         pkt->pts, pkt->dts, pkt->pos);
        poc = order->parser->output_picture_number;
        key = order->parser->key_frame == 1;
    }
    slot = quest_order_push(&order->order, pkt->dts, pkt->duration, poc, key);
    if (slot < 0)
        return AVERROR(EAGAIN);
    if (!order->held[slot] && !(order->held[slot] = av_packet_alloc()))
        return AVERROR(ENOMEM);
    av_packet_move_ref(order->held[slot], pkt);
    return 0;
}

// A packet of any such track whose display time is known.
static int mov_display_order_pop(AVFormatContext *s, AVPacket *pkt)
{
    for (unsigned i = 0; i < s->nb_streams; i++) {
        MOVStreamContext *sc = s->streams[i]->priv_data;
        MOVDisplayOrder *order = sc ? sc->display_order : NULL;
        int64_t pts, dts;
        int slot = order ? quest_order_pop(&order->order, &pts, &dts) : -1;
        if (slot < 0)
            continue;
        av_packet_move_ref(pkt, order->held[slot]);
        pkt->pts = pts;
        pkt->dts = dts;
        return 1;
    }
    return 0;
}

static void mov_free_stream_context(AVFormatContext *s, AVStream *st)
{
''')
    text = replace_once(text, '''    av_freep(&sc->iamf);
}
''', '''    av_freep(&sc->iamf);
    mov_display_order_free(&sc->display_order);
}
''')
    text = replace_once(text, '''    for (i = 0; i < mov->frag_index.nb_items; i++)
        if (mov->frag_index.item[i].moof_offset <= mov->fragment.moof_offset)
            mov->frag_index.item[i].headers_read = 1;

    return 0;
}
''', '''    for (i = 0; i < mov->frag_index.nb_items; i++)
        if (mov->frag_index.item[i].moof_offset <= mov->fragment.moof_offset)
            mov->frag_index.item[i].headers_read = 1;

    for (i = 0; i < s->nb_streams; i++)
        mov_display_order_open(s, s->streams[i]);

    return 0;
}
''')
    text = replace_once(text, '''    sample = mov_seek_stream(s, st, sample_time, flags);
    if (sample < 0)
        return sample;

    if (mc->seek_individually) {
''', '''    sample = mov_seek_stream(s, st, sample_time, flags);
    if (sample < 0)
        return sample;
    mov_display_order_reset(s);

    if (mc->seek_individually) {
''')
    text = replace_once(text, '''#define OFFSET(x) offsetof(MOVContext, x)
''', '''static int mov_read_ordered_packet(AVFormatContext *s, AVPacket *pkt)
{
    for (;;) {
        MOVStreamContext *sc;
        int ret;

        if (mov_display_order_pop(s, pkt))
            return 0;
        ret = mov_read_packet(s, pkt);
        if (ret == AVERROR_EOF) {
            for (unsigned i = 0; i < s->nb_streams; i++) {
                sc = s->streams[i]->priv_data;
                if (sc && sc->display_order)
                    quest_order_finish(&sc->display_order->order);
            }
            return mov_display_order_pop(s, pkt) ? 0 : ret;
        }
        if (ret < 0)
            return ret;
        sc = s->streams[pkt->stream_index]->priv_data;
        if (!sc->display_order)
            return ret;
        ret = mov_display_order_push(sc->display_order, pkt);
        if (ret == AVERROR(EAGAIN)) {
            // Full: everything held has its time now. Hand the first one out and add this one behind.
            AVPacket *first = av_packet_alloc();
            if (first && mov_display_order_pop(s, first))
                ret = mov_display_order_push(sc->display_order, pkt);
            if (ret >= 0)
                av_packet_move_ref(pkt, first);
            av_packet_free(&first);
            if (ret >= 0)
                return ret;
        }
        if (ret < 0) {
            av_packet_unref(pkt);
            return ret;
        }
    }
}

#define OFFSET(x) offsetof(MOVContext, x)
''')
    return replace_once(text, '    .read_packet    = mov_read_packet,\n', '    .read_packet    = mov_read_ordered_packet,\n')


EDITS = {'libavformat/isom.h': edit_isom, 'libavformat/mov.c': edit_mov}


def main():
    ffmpeg = Path(sys.argv[1]) # Explicit pinned FFmpeg source directory required.
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from display_order_patch import unapply_display_order_patch
    unapply_display_order_patch(ffmpeg)
    if (ffmpeg/COPY).exists():
        raise ValueError(COPY + ' already exists without its patch record')
    header = (ROOT/HEADER).read_bytes()
    base, patched, patch = {}, {}, ''
    for name, edit in EDITS.items():
        before = (ffmpeg/name).read_bytes()
        after = edit(before.decode())
        base[name], patched[name] = sha_bytes(before), sha_bytes(after.encode())
        patch += ''.join(difflib.unified_diff(before.decode().splitlines(True), after.splitlines(True),
                                              'a/' + name, 'b/' + name, n=3))
    patched[COPY] = sha_bytes(header)
    patch += ''.join(difflib.unified_diff([], header.decode().splitlines(True), '/dev/null', 'b/' + COPY))
    patch_path = DIRECTORY/PATCH
    patch_path.write_text(patch, newline='\n')
    subprocess.run(['git', 'apply', '--check', str(patch_path)], cwd=ffmpeg, check=True)
    record = {
        'purpose': 'Work out the display order of H.264/HEVC tracks whose MP4 has no composition times',
        'base_files_sha256': base,
        'patched_files_sha256': patched,
        'patch_sha256': sha_bytes(patch_path.read_bytes()),
        'inputs_sha256': {name: sha_bytes((ROOT/name).read_bytes()) for name in (HEADER, SELF)},
    }
    (DIRECTORY/'display-order-manifest.json').write_text(json.dumps(record, indent=2) + '\n', newline='\n')
    print('0017 display order patch generated', record['patch_sha256'])


if __name__ == '__main__':
    main()
