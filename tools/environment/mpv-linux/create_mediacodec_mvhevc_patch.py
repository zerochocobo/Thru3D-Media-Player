"""Generate 0015-ffmpeg-mediacodec-mvhevc.patch on the frame rate (0012) patched mediacodecdec.c.

Compatible Qualcomm headsets including Quest 3 register a separate hardware
decoder for MV-HEVC, c2.qti.mvhevc.decoder, under the media type video/x-mvhevc. FFmpeg's wrapper
asks for video/hevc only, so a spatial video or a Dolby Vision Profile 20 stream gets the ordinary
decoder and its base view. The MV-HEVC decoder takes the same access units (both layers, Annex B,
parameter sets in band) and attaches the second view to the output buffer.

The player sets THRU3D_MEDIACODEC_MVHEVC on supported devices. A stream whose hvcC carries
a multi-layer VPS then asks for a video/x-mvhevc decoder and sends no csd-0, the configuration the probe measured. Nothing retries with video/hevc
when the headset has no such decoder; MPV falls back to software as for any failed hardware decoder.
A stream that also carries a Dolby Vision Profile 20 configuration asks for a video/dolby-vision
decoder with profile 0x100000 instead (both views, RPU applied), unless the variable starts with 2.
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
SELF = 'tools/environment/mpv-linux/create_mediacodec_mvhevc_patch.py'


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def edit(text):
    def rep(old, new):
        nonlocal text
        if text.count(old) != 1:
            raise ValueError('Unexpected mediacodecdec.c layout: ' + old.splitlines()[0])
        text = text.replace(old, new)
    rep('''#if CONFIG_HEVC_MEDIACODEC_DECODER
static int hevc_set_extradata(AVCodecContext *avctx, FFAMediaFormat *format)
{
''', '''#if CONFIG_HEVC_MEDIACODEC_DECODER
// Thru3D patch 0015: an hvcC whose VPS declares more than one layer (MV-HEVC; vps_max_layers_minus1
// follows the first six payload bits). Every array and NAL length is bounds-checked.
static int quest_hevc_multilayer(const uint8_t *data, int size)
{
    int offset = 23;
    if (!data || size < 23 || data[0] != 1)
        return 0;
    for (int array = 0; array < data[22]; array++) {
        int type, count;
        if (size - offset < 3)
            return 0;
        type = data[offset++] & 63;
        count = AV_RB16(data + offset);
        offset += 2;
        for (int nal = 0; nal < count; nal++) {
            int length;
            if (size - offset < 2)
                return 0;
            length = AV_RB16(data + offset);
            offset += 2;
            if (length > size - offset)
                return 0;
            if (type == 32 && length >= 4 &&
                (((data[offset + 2] & 3) << 4) | (data[offset + 3] >> 4)))
                return 1;
            offset += length;
        }
    }
    return 0;
}

static int hevc_set_extradata(AVCodecContext *avctx, FFAMediaFormat *format)
{
''')
    rep('''        codec_mime = "video/hevc";

        ret = hevc_set_extradata(avctx, format);
        if (ret < 0)
            goto done;
        break;
''', '''        codec_mime = "video/hevc";

        if (getenv("THRU3D_MEDIACODEC_MVHEVC") &&
            quest_hevc_multilayer(avctx->extradata, avctx->extradata_size)) {
            // Thru3D patch 0015, device probe: Qualcomm's MV-HEVC decoder decodes both views and
            // reads the parameter sets of both layers in band; it is given no csd-0.
            // With Dolby Vision Profile 20 the Dolby decoder runs the same hardware component when
            // asked for profile 0x100000 and applies the RPU: both views come out as BT.709 SDR.
            // It lists Dolby profiles only, so the HEVC profile must not filter the decoder list.
            const AVPacketSideData *dovi = av_packet_side_data_get(avctx->coded_side_data,
                avctx->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF);
            const char *mode = getenv("THRU3D_MEDIACODEC_MVHEVC");
            if (mode[0] != '2' && dovi && dovi->size >= sizeof(AVDOVIDecoderConfigurationRecord) &&
                ((const AVDOVIDecoderConfigurationRecord *)dovi->data)->dv_profile == 20) {
                codec_mime = "video/dolby-vision";
                ff_AMediaFormat_setInt32(format, "profile", 0x100000);
                quest_any_profile = 1;
            } else {
                codec_mime = "video/x-mvhevc";
            }
            av_log(avctx, AV_LOG_WARNING, "Multi-layer HEVC: requesting a %s decoder\\n", codec_mime);
            break;
        }

        ret = hevc_set_extradata(avctx, format);
        if (ret < 0)
            goto done;
        break;
''')
    rep('''    const char *codec_mime = NULL;
''', '''    const char *codec_mime = NULL;
    int quest_any_profile = 0, quest_profile = 0;
''')
    rep('''    if ((ret = ff_mediacodec_dec_init(avctx, s->ctx, codec_mime, format)) < 0) {
''', '''    if (quest_any_profile) {
        quest_profile = avctx->profile;
        avctx->profile = AV_PROFILE_UNKNOWN;
    }
    ret = ff_mediacodec_dec_init(avctx, s->ctx, codec_mime, format);
    if (quest_any_profile)
        avctx->profile = quest_profile;
    if (ret < 0) {
''')
    rep('''#include "libavutil/avassert.h"
''', '''#include "libavutil/avassert.h"
#include "libavutil/dovi_meta.h"
''')
    return text


def edit_common(text):
    old = '''    if (!s->codec_name) {
        av_log(avctx, AV_LOG_INFO, "Failed to getCodecNameByType(%s, %d)\\n", mime, profile);
'''
    if text.count(old) != 1:
        raise ValueError('Unexpected mediacodecdec_common.c layout')
    return text.replace(old, '''    if (!s->codec_name && !strcmp(mime, "video/x-mvhevc")) {
        // Thru3D patch 0015: PICO Space Pro (Android 16) marks the MV-HEVC decoder feature-special-codec,
        // which keeps it out of the regular codec list this lookup reads; it still opens by name.
        s->codec_name = av_strdup("c2.qti.mvhevc.decoder");
        av_log(avctx, AV_LOG_WARNING, "Multi-layer HEVC: no listed video/x-mvhevc decoder, opening %s by name\\n",
               s->codec_name ? s->codec_name : "(none)");
    }
''' + old)


def main():
    ffmpeg = Path(sys.argv[1]) # Explicit pinned FFmpeg source directory required.
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from mediacodec_mvhevc_patch import unapply_mvhevc_patch
    unapply_mvhevc_patch(ffmpeg)
    base = json.loads((DIRECTORY/'mediacodec-framerate-manifest.json').read_text())
    patch, sources, results = '', {}, {}
    for name, change in ((NAME, edit), (COMMON, edit_common)):
        source = (ffmpeg/name).read_bytes()
        if sha_bytes(source) != base['patched_files_sha256'][name]:
            raise ValueError(name + ' is not the frame rate (0012) patched base')
        before = source.decode()
        after = change(before)
        sources[name], results[name] = sha_bytes(source), sha_bytes(after.encode())
        patch += ''.join(difflib.unified_diff(before.splitlines(True), after.splitlines(True),
                                              'a/' + name, 'b/' + name, n=3))
    patch_path = DIRECTORY/'0015-ffmpeg-mediacodec-mvhevc.patch'
    patch_path.write_text(patch, newline='\n')
    subprocess.run(['git', 'apply', '--check', str(patch_path)], cwd=ffmpeg, check=True)
    record = {
        'purpose': 'Device probe (THRU3D_MEDIACODEC_MVHEVC): multi-layer HEVC asks for a video/x-mvhevc decoder',
        'framerate_patch_sha256': base['patch_sha256'],
        'base_files_sha256': sources,
        'patched_files_sha256': results,
        'patch_sha256': sha_bytes(patch_path.read_bytes()),
        'inputs_sha256': {SELF: sha_bytes((ROOT/SELF).read_bytes())},
    }
    (DIRECTORY/'mediacodec-mvhevc-manifest.json').write_text(json.dumps(record, indent=2) + '\n', newline='\n')
    print('0015 MediaCodec MV-HEVC patch generated', record['patch_sha256'])


if __name__ == '__main__':
    main()
