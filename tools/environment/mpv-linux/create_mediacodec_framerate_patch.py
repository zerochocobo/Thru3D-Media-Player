"""Generate 0012-ffmpeg-mediacodec-frame-rate.patch on the skip (0010) patched mediacodecdec.c.

FFmpeg's MediaCodec video decoder never sets MediaFormat KEY_FRAME_RATE; patch 0007 added the
operating rate and priority only. PICO OS 6 (Space Pro) asks its system video enhancement policy
about each decoder it configures and logs the stream's rate as fps=0.00 for every Thru3D video,
although operating-rate was set (logs UY78PK7T, YAFATXKF, 2026-12): the policy reads frame-rate.
ExoPlayer sets KEY_FRAME_RATE on every video decoder. The new "frame_rate" option does the same
when given (zero leaves it unset), and a decoder refusing the configuration is retried once without
it, together with the operating rate and priority (patch 0007's retry).

The same patch keeps a VP9 stream's container transfer function. VP9 bitstreams carry the matrix but
no transfer: YouTube's HDR10/HLG formats (VP9 Profile 2) say PQ or HLG only in the container. Qualcomm's
VP9 decoder (PICO 4, 2026-12-06) reports color-transfer 3 (SDR video) in its output format, which used
to replace the container's PQ, so the player showed the PQ picture as SDR: washed out and grey. When the
container says PQ or HLG, a VP9 decoder's SDR or unspecified transfer no longer overrides it.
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
COMMON = 'libavcodec/mediacodecdec_common.c'


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def edit(text):
    def rep(old, new):
        nonlocal text
        if text.count(old) != 1:
            raise ValueError('Unexpected mediacodecdec.c layout: ' + old.splitlines()[0])
        text = text.replace(old, new)
    rep('''    int priority;
    QuestDoviContext quest_dovi;
''', '''    int priority;
    // Ref. MediaFormat KEY_FRAME_RATE (Thru3D patch 0012): 0 unspecified
    double frame_rate;
    QuestDoviContext quest_dovi;
''')
    rep('''    if (s->priority >= 0)
        ff_AMediaFormat_setInt32(format, "priority", s->priority);
''', '''    if (s->priority >= 0)
        ff_AMediaFormat_setInt32(format, "priority", s->priority);
    if (s->frame_rate > 0)
        ff_AMediaFormat_setFloat(format, "frame-rate", (float)s->frame_rate);
''')
    rep('''    if (getenv("THRU3D_MEDIACODEC_REJECT_HINTS") && (s->operating_rate > 0 || s->priority >= 0)) {
''', '''    if (getenv("THRU3D_MEDIACODEC_REJECT_HINTS") && (s->operating_rate > 0 || s->priority >= 0 || s->frame_rate > 0)) {
''')
    rep('''    if (ret < 0 && avctx->codec_type == AVMEDIA_TYPE_VIDEO && (s->operating_rate > 0 || s->priority >= 0)) {
        av_log(avctx, AV_LOG_WARNING, "MediaCodec rejected operating rate %d / priority %d; "
               "retrying without them\\n", s->operating_rate, s->priority);
        s->operating_rate = 0;
        s->priority = -1;
''', '''    if (ret < 0 && avctx->codec_type == AVMEDIA_TYPE_VIDEO && (s->operating_rate > 0 || s->priority >= 0 || s->frame_rate > 0)) {
        av_log(avctx, AV_LOG_WARNING, "MediaCodec rejected operating rate %d / priority %d / frame rate %.3f; "
               "retrying without them\\n", s->operating_rate, s->priority, s->frame_rate);
        s->operating_rate = 0;
        s->priority = -1;
        s->frame_rate = 0;
''')
    rep('''    { "priority", "Codec priority: 0 real time, 1 best effort, -1 unspecified",
            OFFSET(priority), AV_OPT_TYPE_INT, {.i64 = -1}, -1, 1, VD },
    { NULL }
''', '''    { "priority", "Codec priority: 0 real time, 1 best effort, -1 unspecified",
            OFFSET(priority), AV_OPT_TYPE_INT, {.i64 = -1}, -1, 1, VD },
    { "frame_rate", "The stream's frame rate (MediaFormat KEY_FRAME_RATE), zero for unspecified",
            OFFSET(frame_rate), AV_OPT_TYPE_DOUBLE, {.dbl = 0}, 0, 1000, VD },
    { NULL }
''')
    return text


def edit_common(text):
    old = '''    AMEDIAFORMAT_GET_INT32(color_transfer, "color-transfer", 0);
    if (color_transfer)
        avctx->color_trc = ff_AMediaFormatColorTransfer_to_AVColorTransfer(color_transfer);
'''
    new = '''    AMEDIAFORMAT_GET_INT32(color_transfer, "color-transfer", 0);
    if (color_transfer) {
        enum AVColorTransferCharacteristic trc = ff_AMediaFormatColorTransfer_to_AVColorTransfer(color_transfer);
        // Thru3D patch 0012: VP9 has no transfer in its bitstream; keep the container's PQ/HLG
        // when the decoder reports SDR or nothing (Qualcomm reports SDR for Profile 2 HDR).
        if (avctx->codec_id == AV_CODEC_ID_VP9 &&
            (avctx->color_trc == AVCOL_TRC_SMPTE2084 || avctx->color_trc == AVCOL_TRC_ARIB_STD_B67) &&
            trc != AVCOL_TRC_SMPTE2084 && trc != AVCOL_TRC_ARIB_STD_B67)
            trc = avctx->color_trc;
        avctx->color_trc = trc;
    }
'''
    if text.count(old) != 1:
        raise ValueError('Unexpected mediacodecdec_common.c layout')
    return text.replace(old, new)


def main():
    ffmpeg = Path(sys.argv[1]) # Explicit pinned FFmpeg source directory required.
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from mediacodec_framerate_patch import unapply_framerate_patch
    unapply_framerate_patch(ffmpeg)
    skip = json.loads((DIRECTORY/'mediacodec-skip-manifest.json').read_text())
    source = (ffmpeg/NAME).read_bytes()
    if sha_bytes(source) != skip['patched_files_sha256'][NAME]:
        raise ValueError('mediacodecdec.c is not the skip (0010) patched base')
    common = (ffmpeg/COMMON).read_bytes()
    before, before_common = source.decode(), common.decode()
    after, after_common = edit(before), edit_common(before_common)
    patch = ''.join(difflib.unified_diff(before.splitlines(True), after.splitlines(True),
                                         'a/' + NAME, 'b/' + NAME, n=3))
    patch += ''.join(difflib.unified_diff(before_common.splitlines(True), after_common.splitlines(True),
                                          'a/' + COMMON, 'b/' + COMMON, n=3))
    patch_path = DIRECTORY/'0012-ffmpeg-mediacodec-frame-rate.patch'
    patch_path.write_text(patch, newline='\n')
    subprocess.run(['git', 'apply', '--check', str(patch_path)], cwd=ffmpeg, check=True)
    record = {
        'purpose': 'MediaCodec KEY_FRAME_RATE option (PICO OS 6 video enhancement policy reads it); '
                   'VP9 keeps the container PQ/HLG transfer',
        'skip_patch_sha256': skip['patch_sha256'],
        'base_files_sha256': {NAME: sha_bytes(source), COMMON: sha_bytes(common)},
        'patched_files_sha256': {NAME: sha_bytes(after.encode()), COMMON: sha_bytes(after_common.encode())},
        'patch_sha256': sha_bytes(patch_path.read_bytes()),
        'inputs_sha256': {'tools/environment/mpv-linux/create_mediacodec_framerate_patch.py':
                          sha_bytes((ROOT/'tools/environment/mpv-linux/create_mediacodec_framerate_patch.py').read_bytes())},
    }
    (DIRECTORY/'mediacodec-framerate-manifest.json').write_text(json.dumps(record, indent=2) + '\n', newline='\n')
    print('0012 MediaCodec frame rate patch generated', record['patch_sha256'])


if __name__ == '__main__':
    main()
