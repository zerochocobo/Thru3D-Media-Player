"""Generate 0016-ffmpeg-mediacodec-drain.patch on the MV-HEVC (0015) patched mediacodecdec.c.

A decoder opened with fewer pictures left than its output delay returns nothing until it is told the
stream ended. Its first answer is then the output format, not a picture, and FFmpeg's wrapper reports
that as AVERROR(EAGAIN), "send more data". MPV has already sent its only end of stream, so neither
side moves: a new session on the last frames of a file, or a clip of a few frames, never shows a
picture. A slow drain (no buffer within the wrapper's one second) ends the same way.

While draining, the wrapper now keeps asking until a picture, the end of stream or an error, at most
QUEST_DRAIN_US. Past that limit a decoder that never returned a picture is given up like the stall of
patch 0009 (MPV moves to the next decoder, finally software); one that did has reached its end.

The same file also skips the flush of a decoder that was given nothing yet. MPV resets every decoder it
opens. Codec2 answers the parameter sets given at the start with the number of output buffers the stream
needs; a flush at that moment throws the answer away and the component never repeats it. The decoder then
runs with too few buffers: an H.264 film with 16 reference frames showed one picture on Quest 3's
compositor layer and was given up 3.5 seconds later (2026-12-26). MPV's own
first-packet probe of H.264, another such flush, is skipped for MediaCodec by patch 0001.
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
SELF = 'tools/environment/mpv-linux/create_mediacodec_drain_patch.py'


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def edit(text):
    def rep(old, new):
        nonlocal text
        if text.count(old) != 1:
            raise ValueError('Unexpected mediacodecdec.c layout: ' + old.splitlines()[0])
        text = text.replace(old, new)
    rep('''    int quest_emulate_stall;
''', '''    int quest_emulate_stall;
    // Thru3D patch 0016: this decoder has returned a picture at least once.
    int quest_output_seen;
    // Thru3D patch 0016: packets, or the end of stream, went in since the last flush.
    int quest_fed;
''')
    rep('''#define QUEST_FEED_STALL_US INT64_C(3000000)
''', '''#define QUEST_FEED_STALL_US INT64_C(3000000)

// Thru3D patch 0016: how long a drain may go without a picture or the end of stream.
#define QUEST_DRAIN_US INT64_C(3000000)
''')
    rep('''    int ret = ff_mediacodec_dec_receive(avctx, s->ctx, frame, wait);
    return quest_dovi_frame(&s->quest_dovi, avctx, frame, ret);
}
''', '''    int ret = ff_mediacodec_dec_receive(avctx, s->ctx, frame, wait);
    if (ret >= 0)
        s->quest_output_seen = 1;
    return quest_dovi_frame(&s->quest_dovi, avctx, frame, ret);
}

// Thru3D patch 0016: after the end of stream is queued there is no more input to send, so EAGAIN
// (the output format, an empty buffer, one second without output) must not reach the caller: it
// would wait for a packet that never comes.
static int quest_mediacodec_drain(AVCodecContext *avctx, MediaCodecContext *s, AVFrame *frame)
{
    const int64_t start = av_gettime_relative();
    int ret;

    do {
        if (s->quest_emulate_stall) {
            av_usleep(10000);
            ret = AVERROR(EAGAIN);
        } else {
            ret = quest_mediacodec_receive(avctx, s, frame, true);
        }
        if (ret != AVERROR(EAGAIN))
            return ret;
    } while (av_gettime_relative() - start < QUEST_DRAIN_US);

    if (!s->quest_output_seen) {
        av_log(avctx, AV_LOG_ERROR, "MediaCodec returned no frame for %" PRId64 " ms after the end "
               "of stream; giving up on this decoder\\n", (av_gettime_relative() - start) / 1000);
        s->quest_stalled = 1;
        return AVERROR_EXTERNAL;
    }
    av_log(avctx, AV_LOG_WARNING, "MediaCodec did not finish draining within %" PRId64 " ms; "
           "ending the stream here\\n", (av_gettime_relative() - start) / 1000);
    return AVERROR_EOF;
}
''')
    rep('''    /* poll for new frame */
    ret = s->quest_emulate_stall''', '''    if (s->ctx->draining)
        return quest_mediacodec_drain(avctx, s, frame);

    /* poll for new frame */
    ret = s->quest_emulate_stall''')
    rep('''            ret = ff_mediacodec_dec_send(avctx, s->ctx, &null_pkt, true);
            if (ret < 0)
                return ret;
            return quest_mediacodec_receive(avctx, s, frame, true);
''', '''            ret = ff_mediacodec_dec_send(avctx, s->ctx, &null_pkt, true);
            if (ret < 0)
                return ret;
            return quest_mediacodec_drain(avctx, s, frame);
''')
    # Every successful ff_mediacodec_dec_send: the buffered packet, the end of stream.
    rep('''            ret = ff_mediacodec_dec_send(avctx, s->ctx, &s->buffered_pkt, false);
            if (ret >= 0) {
''', '''            ret = ff_mediacodec_dec_send(avctx, s->ctx, &s->buffered_pkt, false);
            if (ret >= 0) {
                s->quest_fed = 1;
''')
    rep('''            ret = ff_mediacodec_dec_send(avctx, s->ctx, &null_pkt, true);
            if (ret < 0)
                return ret;
''', '''            ret = ff_mediacodec_dec_send(avctx, s->ctx, &null_pkt, true);
            if (ret < 0)
                return ret;
            s->quest_fed = 1;
''')
    rep('''    quest_dovi_flush(&s->quest_dovi);
    ff_mediacodec_dec_flush(avctx, s->ctx);
}
''', '''    quest_dovi_flush(&s->quest_dovi);
    // Thru3D patch 0016: nothing to throw away, except what the decoder has just learned about the stream.
    if (!s->quest_fed) {
        av_log(avctx, AV_LOG_VERBOSE, "MediaCodec has no input yet: not flushed\\n");
        return;
    }
    s->quest_fed = 0;
    ff_mediacodec_dec_flush(avctx, s->ctx);
}
''')
    return text


def main():
    ffmpeg = Path(sys.argv[1]) # Explicit pinned FFmpeg source directory required.
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from mediacodec_drain_patch import unapply_drain_patch
    unapply_drain_patch(ffmpeg)
    base = json.loads((DIRECTORY/'mediacodec-mvhevc-manifest.json').read_text())
    source = (ffmpeg/NAME).read_bytes()
    if sha_bytes(source) != base['patched_files_sha256'][NAME]:
        raise ValueError(NAME + ' is not the MV-HEVC (0015) patched base')
    before = source.decode()
    after = edit(before)
    patch = ''.join(difflib.unified_diff(before.splitlines(True), after.splitlines(True),
                                         'a/' + NAME, 'b/' + NAME, n=3))
    patch_path = DIRECTORY/'0016-ffmpeg-mediacodec-drain.patch'
    patch_path.write_text(patch, newline='\n')
    subprocess.run(['git', 'apply', '--check', str(patch_path)], cwd=ffmpeg, check=True)
    record = {
        'purpose': 'Keep polling a draining MediaCodec decoder until a picture or the end of stream; do not flush one without input',
        'mvhevc_patch_sha256': base['patch_sha256'],
        'base_files_sha256': {NAME: sha_bytes(source)},
        'patched_files_sha256': {NAME: sha_bytes(after.encode())},
        'patch_sha256': sha_bytes(patch_path.read_bytes()),
        'inputs_sha256': {SELF: sha_bytes((ROOT/SELF).read_bytes())},
    }
    (DIRECTORY/'mediacodec-drain-manifest.json').write_text(json.dumps(record, indent=2) + '\n', newline='\n')
    print('0016 MediaCodec drain patch generated', record['patch_sha256'])


if __name__ == '__main__':
    main()
