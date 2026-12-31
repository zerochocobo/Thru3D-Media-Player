"""Writes 0019-ffmpeg-system-atmos.patch and 0020-mpv-system-atmos.patch with their manifests.

    create_atmos_patch.py DEPS

An E-AC-3 film with Dolby Atmos holds an ordinary 5.1 or 7.1 that FFmpeg decodes, and what it takes to
place sounds above the listener, which only a Dolby decoder reads. The app must not ship one. Android's
MediaCodec may offer the one a headset came with ("audio/eac3-joc").

0019 gives FFmpeg a decoder "eac3_mediacodec" for it. It is listed after FFmpeg's own, so nothing picks it
by itself. It lies over mvc_patch.py, which writes libavcodec/allcodecs.c too.
0020 makes mpv try it, only with --ad-lavc-atmos-system and only on a track that says it has Atmos:
native/mpv/quest_atmos.h. Run this again when that file changes, then rebuild and export the library.

DEPS holds the ffmpeg and mpv trees as prepare_sources.py leaves them, with or without these two layers."""
import difflib
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from atmos_patch import DIRECTORY, MANIFEST, PATCH, ROOT, unapply_atmos_patch
from prepare_sources import audio_patch
import hashlib


def sha(text): return hashlib.sha256(text.encode()).hexdigest()


class Edit:
    def __init__(self, tree, name, new=None):
        self.name, self.before = name, None if new is not None else (tree/name).read_bytes().decode()
        self.after = new if new is not None else self.before

    def rep(self, old, new):
        if self.after.count(old) != 1:
            raise SystemExit(f'{self.name}: {self.after.count(old)} times: {old.strip().splitlines()[0]}')
        self.after = self.after.replace(old, new)

    def diff(self):
        return ''.join(difflib.unified_diff((self.before or '').splitlines(True), self.after.splitlines(True),
                                            '/dev/null' if self.before is None else 'a/' + self.name, 'b/' + self.name, n=3))


def write(tree, edits, patch, manifest, purpose):
    text = ''.join(edit.diff() for edit in edits)
    (DIRECTORY/patch).write_bytes(text.encode())
    subprocess.run(['git', 'apply', '--check', str(DIRECTORY/patch)], cwd=tree, check=True)
    record = {'purpose': purpose,
              'base_files_sha256': {e.name: sha(e.before) for e in edits if e.before is not None},
              'patched_files_sha256': {e.name: sha(e.after) for e in edits}, 'patch_sha256': sha(text)}
    (DIRECTORY/manifest).write_text(json.dumps(record, indent=2) + '\n', newline='\n')
    print(patch, text.count('\n'), record['patch_sha256'])


def ffmpeg_edits(tree):
    configure = Edit(tree, 'configure')
    configure.rep('mp3_mediacodec_decoder_deps="mediacodec"\n',
                  'eac3_mediacodec_decoder_deps="mediacodec"\nmp3_mediacodec_decoder_deps="mediacodec"\n')
    codecs = Edit(tree, 'libavcodec/allcodecs.c')
    codecs.rep('extern const FFCodec ff_h263_v4l2m2m_encoder;\n',
               'extern const FFCodec ff_eac3_mediacodec_decoder;\nextern const FFCodec ff_h263_v4l2m2m_encoder;\n')
    decoder = Edit(tree, 'libavcodec/mediacodecdec.c')
    decoder.rep('''#if CONFIG_MP3_MEDIACODEC_DECODER
    case AV_CODEC_ID_MP3:
''', '''#if CONFIG_EAC3_MEDIACODEC_DECODER
    case AV_CODEC_ID_EAC3:
        // Thru3D patch 0019: only a decoder that reads the Atmos part is of use, FFmpeg has its own for
        // the rest. Android 12L and later mix down to stereo unless every channel is asked for.
        codec_mime = "audio/eac3-joc";
        ff_AMediaFormat_setInt32(format, "max-output-channel-count", 99);
        // Dolby's own: how loud the dialogue of every film gets. quest_atmos.h turns it back.
        ff_AMediaFormat_setInt32(format, "vendor.dolby.output-level.value", -18);
        break;
#endif
#if CONFIG_MP3_MEDIACODEC_DECODER
    case AV_CODEC_ID_MP3:
''')
    decoder.rep('''#if CONFIG_MP3_MEDIACODEC_DECODER
DECLARE_MEDIACODEC_ADEC(mp3,''', '''#if CONFIG_EAC3_MEDIACODEC_DECODER
DECLARE_MEDIACODEC_ADEC(eac3, "E-AC-3 with Dolby Atmos", AV_CODEC_ID_EAC3, NULL)
#endif

#if CONFIG_MP3_MEDIACODEC_DECODER
DECLARE_MEDIACODEC_ADEC(mp3,''')
    common = Edit(tree, 'libavcodec/mediacodecdec_common.c')
    common.rep('''    return channel_layout;
}

enum {
    COLOR_FormatYUV420Planar ''', '''    return channel_layout;
}

// Thru3D patch 0019: which speakers a decoded Atmos track is for. The speakers above are what the decoder
// is asked for, and a wrong name would put them somewhere else.
static int quest_atmos_layout(AVCodecContext *avctx, int count, unsigned mask)
{
    uint64_t speakers;

    // A MediaFormat has the masks of AudioFormat. Those of the native side, which a decoder may hand on
    // as they are, are the same shifted by two.
    if (mask & 3)
        mask <<= 2;
    speakers = mcdec_map_channel_mask(avctx, mask);
    if (mask & 0x100000)
        speakers |= AV_CH_TOP_SIDE_LEFT;
    if (mask & 0x200000)
        speakers |= AV_CH_TOP_SIDE_RIGHT;
    // Without a mask that fits: what Android takes this many channels for.
    if (av_popcount64(speakers) != count)
        speakers = count == 12 ? AV_CH_LAYOUT_7POINT1POINT4_BACK :
                   count == 10 ? AV_CH_LAYOUT_5POINT1POINT4_BACK : 0;
    av_channel_layout_uninit(&avctx->ch_layout);
    if (speakers)
        return av_channel_layout_from_mask(&avctx->ch_layout, speakers);
    av_channel_layout_default(&avctx->ch_layout, count);
    return 0;
}

enum {
    COLOR_FormatYUV420Planar ''')
    common.rep('''    if (channel_mask)
        av_channel_layout_from_mask(''', '''    if (avctx->codec_id == AV_CODEC_ID_EAC3)
        ret = quest_atmos_layout(avctx, channel_count, channel_mask);
    else if (channel_mask)
        av_channel_layout_from_mask(''')
    return [configure, codecs, decoder, common]


def mpv_edits(tree):
    decoder = Edit(tree, 'audio/decode/ad_lavc.c')
    decoder.rep('#include "audio/quest_layout.h"\n', '#include "audio/quest_layout.h"\n#include "audio/decode/quest_atmos.h"\n')
    decoder.rep('    struct quest_audio_layout layout;\n', '    struct quest_audio_layout layout;\n    struct quest_atmos atmos;\n')
    decoder.rep('    char **avopts;\n};\n', '    char **avopts;\n    bool atmos_system;\n};\n')
    decoder.rep('        {"o", OPT_KEYVALUELIST(avopts)},\n',
                '        {"o", OPT_KEYVALUELIST(avopts)},\n        {"atmos-system", OPT_BOOL(atmos_system)},\n')
    decoder.rep('''static bool init(struct mp_filter *da, struct mp_codec_params *codec,
''', '''// The headset's own decoder for the track that from plays without what is above.
static AVCodecContext *open_atmos(void *opaque, const AVCodecContext *from)
{
    struct mp_filter *da = opaque;
    struct priv *ctx = da->priv;
    const AVCodec *lavc_codec = avcodec_find_decoder_by_name(QUEST_ATMOS_DECODER);
    AVCodecContext *avctx = lavc_codec ? avcodec_alloc_context3(lavc_codec) : NULL;
    if (!avctx)
        return NULL;
    avctx->codec_type = AVMEDIA_TYPE_AUDIO;
    avctx->codec_id = lavc_codec->id;
    avctx->pkt_timebase = ctx->codec_timebase;
    av_opt_set(avctx, "flags2", "+skip_manual", AV_OPT_SEARCH_CHILDREN);
    if (mp_set_avctx_codec_headers(avctx, ctx->codec) >= 0 &&
        av_channel_layout_copy(&avctx->ch_layout, &from->ch_layout) >= 0)
    {
        avctx->sample_rate = from->sample_rate;
        if (avcodec_open2(avctx, lavc_codec, NULL) >= 0)
            return avctx;
    }
    avcodec_free_context(&avctx);
    return NULL;
}

static bool init(struct mp_filter *da, struct mp_codec_params *codec,
''')
    decoder.rep('''    ctx->next_pts = MP_NOPTS_VALUE;

    return true;
''', '''    ctx->next_pts = MP_NOPTS_VALUE;
    if (opts->atmos_system && !ctx->force_channel_map.num)
        quest_atmos_start(&ctx->atmos, ctx->avctx);

    return true;
''')
    decoder.rep('''    quest_layout_clear(&ctx->layout);
    avcodec_free_context(&ctx->avctx);
''', '''    quest_layout_clear(&ctx->layout);
    quest_atmos_free(&ctx->atmos);
    avcodec_free_context(&ctx->avctx);
''')
    decoder.rep('''    avcodec_flush_buffers(ctx->avctx);
    quest_layout_clear(''', '''    avcodec_flush_buffers(ctx->avctx);
    quest_atmos_reset(&ctx->atmos);
    quest_layout_clear(''')
    decoder.rep('''    struct priv *priv = da->priv;
    AVCodecContext *avctx = priv->avctx;

    // If the decoder discards''', '''    struct priv *priv = da->priv;

    // If the decoder discards''')
    decoder.rep('''    int ret = avcodec_send_packet(avctx, mpkt ? priv->avpkt : NULL);
''', '''    int ret = quest_atmos_send(&priv->atmos, &priv->avctx, mpkt ? priv->avpkt : NULL);
''')
    decoder.rep('''    struct priv *priv = da->priv;
    AVCodecContext *avctx = priv->avctx;

    int ret = avcodec_receive_frame(avctx, priv->avframe);
''', '''    struct priv *priv = da->priv;

    int ret = quest_atmos_receive(&priv->atmos, &priv->avctx, priv->avframe, open_atmos, da);
    AVCodecContext *avctx = priv->avctx; // may be another one now
    const char *news = quest_atmos_news(&priv->atmos);
    if (news)
        MP_INFO(da, "THRU3D_ATMOS track=%d system=%s\\n", priv->public.quest_track_id, news);
''')
    layout = Edit(tree, 'audio/quest_layout.h')
    layout.rep('#define QUEST_ROLES_SIZE 64\n', '#define QUEST_MAX_NAMED 16 // speakers in a report\n#define QUEST_ROLES_SIZE 96\n')
    layout.rep('''    if (!src || src->nb_channels < 1 || src->nb_channels > QUEST_MAX_ROLES ||
        (src->order''', '''    if (!src || src->nb_channels < 1 || src->nb_channels > QUEST_MAX_NAMED ||
        (src->order''')
    header = Edit(tree, 'audio/decode/quest_atmos.h',
                  (ROOT/'native/mpv/quest_atmos.h').read_bytes().decode().replace('\r\n', '\n'))
    return [decoder, layout, header]


def main():
    deps = Path(sys.argv[1])
    ffmpeg, mpv = deps/'ffmpeg', deps/'mpv'
    unapply_atmos_patch(ffmpeg)
    audio_patch(mpv, '0020', 'system-atmos', reverse=True)
    write(ffmpeg, ffmpeg_edits(ffmpeg), PATCH, MANIFEST,
          "Offer the headset's own E-AC-3 Atmos decoder as eac3_mediacodec, with the names of the speakers above")
    write(mpv, mpv_edits(mpv), '0020-mpv-system-atmos.patch', 'system-atmos-manifest.json',
          'Try that decoder on a track with Atmos and keep it only if speakers above come out of it')


if __name__ == '__main__':
    main()
