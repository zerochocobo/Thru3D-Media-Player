"""Independent pixel/PTS oracle for the production full-size screenshot fallback.

Run prepare on Windows, tools/Test-OriginalFrameHost.sh and execute in WSL,
then verify on Windows. All fixtures and outputs are disposable, synthetic media.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/output/screenshot-20261024/host'
CASES = [('avc-before', 'avc', 1015000, 30), ('avc-after', 'avc', 1023000, 31),
         ('offset', 'offset', 1023000, 31), ('hevc10', 'hevc10', 1023000, 31),
         ('first', 'avc', 0, 0), ('last', 'avc', 1980000, 59)]
# The nearest key picture alone: the one behind, the one ahead, and the only one there is.
KEY_CASES = [('key-behind', 'keys', 600000, 15), ('key-ahead', 'keys', 900000, 30),
             ('key-hevc10', 'hevc10', 1023000, 0), ('key-last', 'keys', 1980000, 45)]
VIDEO_FIXTURES = [('video.mov', 'copy', 'mov'), ('video.m4v', 'copy', 'mp4'),
                  ('stereo.mk3d', 'copy', 'matroska'), ('video.webm', 'libvpx-vp9', 'webm'),
                  ('video.ts', 'copy', 'mpegts'), ('video.m2ts', 'copy', 'mpegts'),
                  ('video.mpg', 'mpeg2video', 'mpeg'), ('video.vob', 'mpeg2video', 'vob'),
                  ('video.avi', 'mpeg4', 'avi'), ('video.wmv', 'wmv2', 'asf'), ('video.flv', 'flv', 'flv')]

# List pictures: a minute of film whose opening is black and then a logo. [file, source, what is asked of ffmpeg,
# the seconds the picture may come from]. 'again' is black at 20 %; 'logo' is a small logo from end to end.
FILMS = {'film': "between(t,0,9)", 'again': "between(t,0,9)+between(t,10,15)"}
PLACES = [('film.mp4', 'film', [], (11, 13)), ('film-front.mp4', 'film', ['-movflags', '+faststart'], (11, 13)),
          ('film.mkv', 'film', [], (11, 13)), ('film.ts', 'film', [], (10, 20)),
          ('film.m2ts', 'film', ['-mpegts_m2ts_mode', '1', '-f', 'mpegts'], (10, 20)),
          ('film.avi', 'film', [], (-1, 13)), ('film.mov', 'film', [], (11, 13)),
          ('again.mp4', 'again', [], (20, 22)), ('again.mkv', 'again', [], (20, 22)), ('again.ts', 'again', [], (15, 30))]


def run(args):
    return subprocess.run([str(x) for x in args], capture_output=True, check=True)


def prepare():
    OUT.mkdir(parents=True, exist_ok=True)
    for name, codec, pix, extra in [('avc', 'libx264', 'yuv420p', []),
                                  ('hevc10', 'libx265', 'yuv420p10le', ['-x265-params', 'pools=2:frame-threads=2'])]:
        run(['ffmpeg', '-y', '-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=640x320:rate=30',
             '-t', '2', '-an', '-c:v', codec, '-threads', '2', '-pix_fmt', pix, '-g', '60', '-bf', '3',
             '-colorspace', 'bt709', '-color_range', 'tv', *extra, OUT / (name + '.mp4')])
    run(['ffmpeg', '-y', '-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=640x320:rate=30', '-t', '2', '-an', '-c:v', 'libx264',
         '-threads', '2', '-pix_fmt', 'yuv420p', '-g', '15', '-keyint_min', '15', '-sc_threshold', '0', '-bf', '3',
         '-colorspace', 'bt709', '-color_range', 'tv', OUT / 'keys.mp4'])
    run(['ffmpeg', '-y', '-v', 'error', '-i', OUT / 'avc.mp4', '-c', 'copy', '-output_ts_offset', '5', OUT / 'offset.mp4'])
    run(['ffmpeg', '-y', '-v', 'error', '-i', OUT / 'avc.mp4', '-c', 'copy', OUT / 'no-cover-avc.mkv'])
    run(['ffmpeg', '-y', '-v', 'error', '-i', OUT / 'hevc10.mp4', '-c', 'copy', OUT / 'no-cover-hevc.mkv'])
    run(['ffmpeg', '-y', '-v', 'error', '-i', OUT / 'avc.mp4', '-vf', 'scale=320:160',
         '-frames:v', '1', OUT / 'cover.jpg'])
    run(['ffmpeg', '-y', '-v', 'error', '-i', OUT / 'avc.mp4', '-c', 'copy', '-attach', OUT / 'cover.jpg',
         '-metadata:s:t', 'mimetype=image/jpeg', '-metadata:s:t', 'filename=cover.jpg', OUT / 'embedded-cover.mkv'])
    for filename, codec, container in VIDEO_FIXTURES:
        m2ts = ['-mpegts_m2ts_mode', '1'] if filename.endswith('.m2ts') else []
        run(['ffmpeg', '-y', '-v', 'error', '-i', OUT / 'avc.mp4', '-an', '-c:v', codec,
             '-threads', '2', '-f', container, *m2ts, OUT / filename])
    run(['ffmpeg', '-y', '-v', 'error', '-f', 'lavfi', '-i', 'color=0x608ed3:size=7680x3840:rate=1',
         '-frames:v', '1', '-c:v', 'libx265', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p10le',
         '-x265-params', 'pools=2:frame-threads=1', OUT / 'video-8k.mkv'])
    (OUT / 'invalid.mp4').write_bytes(b'not a video')
    for name, black in FILMS.items():
        run(['ffmpeg', '-y', '-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=24', '-f', 'lavfi', '-i', 'sine=r=48000',
             '-t', '60', '-vf', f"drawbox=c=black:t=fill:enable='{black}'", '-c:v', 'libx264', '-preset', 'veryfast', '-b:v', '2M',
             '-pix_fmt', 'yuv420p', '-g', '24', '-c:a', 'aac', OUT / (name + '-source.mp4')])
    for file, source, extra, _ in PLACES:
        run(['ffmpeg', '-y', '-v', 'error', '-i', OUT / (source + '-source.mp4'), '-c', 'copy', *extra, OUT / file])
    # A Matroska file that lost its index: the name of the index and the pointer to it are overwritten.
    (OUT / 'film-lost.mkv').write_bytes((OUT / 'film.mkv').read_bytes().replace(b'\x1c\x53\xbb\x6b', b'\x1c\x53\xbb\x6c'))
    run(['ffmpeg', '-y', '-v', 'error', '-f', 'lavfi', '-i', 'color=black:size=640x360:rate=24', '-t', '60',
         '-vf', "drawbox=x=280:y=150:w=80:h=60:c=white:t=fill:enable='gt(t,25)'", '-c:v', 'libx264', '-preset', 'veryfast',
         '-pix_fmt', 'yuv420p', '-g', '24', OUT / 'logo.mp4'])
    run(['ffmpeg', '-y', '-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=720x576:rate=25', '-t', '60', '-c:v', 'mpeg2video',
         '-b:v', '5M', '-flags', '+ildct+ilme', '-g', '12', '-f', 'vob', OUT / 'interlaced.vob'])
    run(['ffmpeg', '-y', '-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=720x576:rate=25', '-t', '60', '-c:v', 'libx264',
         '-preset', 'veryfast', '-flags', '+ildct+ilme', '-x264-params', 'open-gop=1', '-g', '50', '-f', 'mpegts', OUT / 'interlaced.ts'])
    for name, fixture, _, frame in CASES + KEY_CASES:
        run(['ffmpeg', '-y', '-v', 'error', '-i', OUT / (fixture + '.mp4'),
             '-vf', f'select=eq(n\\,{frame}),scale=iw:ih:flags=bilinear:in_color_matrix=bt709:in_range=tv:out_range=pc,format=rgba',
             '-frames:v', '1', '-pix_fmt', 'rgba', '-f', 'rawvideo', OUT / (name + '.expected.rgba')])
    print('Prepared B-frame AVC, nonzero timeline origin, 10-bit HEVC and independent RGBA references')


def stills():
    reports = []
    for name, fixture, position, frame in CASES + KEY_CASES:
        only = ['keyframe'] if (name, fixture, position, frame) in KEY_CASES else []
        result = json.loads(run([OUT / 'frame-host', OUT / (fixture + '.mp4'), position, OUT / (name + '.rgba'), *only]).stdout)
        result.update(name=name, requested_us=position, expected_frame=frame)
        reports.append(result)
    for name, fixture, position, extra in [('cancelled', 'avc', 1000000, ['cancel']),
                                         ('invalid', 'invalid', 1000000, []), ('past-eof', 'avc', 4000000, [])]:
        target = OUT / (name + '.rgba')
        target.unlink(missing_ok=True)
        result = subprocess.run([str(OUT / 'frame-host'), str(OUT / (fixture + '.mp4')), str(position), str(target), *extra], capture_output=True)
        assert result.returncode != 0 and not target.exists(), name
        reports.append({'name': name, 'rejected': True})
    (OUT / 'reports.json').write_text(json.dumps(reports, indent=2))
    print(f'Decoded {len(CASES + KEY_CASES)} full-size stills; rejected cancellation, invalid input and out-of-range time')


def thumbnails():
    for fixture, budget, extra, decoded in [
        ('no-cover-avc.mkv', 4 * 1024**2, [], True),
        ('no-cover-hevc.mkv', 4 * 1024**2, [], True),
        ('avc.mp4', 4 * 1024**2, [], True),
        ('video-8k.mkv', 4 * 1024**2, [], True),
        *[(fixture, 4 * 1024**2, [], True) for fixture, _, _ in VIDEO_FIXTURES],
        ('no-cover-avc.mkv', 1024, [], False),
        ('no-cover-avc.mkv', 4 * 1024**2, ['cancel'], False),
        ('invalid.mp4', 4 * 1024**2, [], False),
    ]:
        result = json.loads(run([OUT / 'frame-host', OUT / fixture, 'thumbnail', budget, *extra]).stdout)
        assert result['decoded'] == decoded and result['bytes'] <= budget, (fixture, budget, extra, result)
        if extra:
            assert result['bytes'] == 0, result
        print(f'Thumbnail {fixture}, limit {budget}, {extra}: {result}')
    for fixture in ['video.ts', 'video.m2ts', 'no-cover-avc.mkv']:
        result = json.loads(run([OUT / 'frame-host', OUT / fixture, 'prefix', 4 * 1024**2]).stdout)
        assert result['decoded'] and result['bytes'] <= 4 * 1024**2, (fixture, result)
        print(f'Non-seekable thumbnail {fixture}: {result}')


def openings():
    for fixture, (first, last) in [(file, span) for file, _, _, span in PLACES] + [
            ('film-lost.mkv', (0, 60)), ('logo.mp4', (29, 31)), ('interlaced.vob', (0, 60)), ('interlaced.ts', (0, 60))]:
        result = json.loads(run([OUT / 'frame-host', OUT / fixture, 'thumbnail', 12 * 1024**2]).stdout)
        assert result['decoded'] and (result['detail'] > (0.01 if fixture == 'logo.mp4' else 0.5) or fixture == 'film-lost.mkv'), (fixture, result)
        assert result['bytes'] <= 12 * 1024**2 and first <= result['at'] <= last, (fixture, result)
        if fixture.endswith('ts'): assert result['bytes'] < 2 * 1024**2, (fixture, result) # not the sound beside it
        print(f'Past the opening, {fixture}: {result}')
    # Too little to look further: the first picture is still there. A server without ranges only has that one.
    for mode, budget in [('thumbnail', 192 * 1024), ('prefix', 8 * 1024**2)]:
        result = json.loads(run([OUT / 'frame-host', OUT / 'film.ts', mode, budget]).stdout)
        assert 0 <= result['at'] < 3 and result['edge'] == 640 and result['bytes'] <= budget, (mode, budget, result)
        print(f'The first picture, {mode} {budget}: {result}')
    embedded = json.loads(run([OUT / 'frame-host', OUT / 'embedded-cover.mkv', 'thumbnail', 4 * 1024**2]).stdout)
    assert not embedded['decoded'] and embedded['cover_bytes'] == (OUT / 'cover.jpg').stat().st_size, embedded
    print(f'Embedded image selected without video decoding: {embedded}')


def execute():
    # Three groups that share nothing but the fixtures.
    with ThreadPoolExecutor(3) as pool:
        for group in [pool.submit(stills), pool.submit(thumbnails), pool.submit(openings)]: group.result()


def verify():
    import numpy as np
    reports = json.loads((OUT / 'reports.json').read_text())
    for result in reports:
        if result.get('rejected'): continue
        assert (result['width'], result['height']) == (640, 320), result
        assert abs(result['pts_us'] - round(result['expected_frame'] * 1000000 / 30)) <= 1, result
        actual = np.fromfile(OUT / (result['name'] + '.rgba'), dtype=np.uint8).astype(np.int16)
        expected = np.fromfile(OUT / (result['name'] + '.expected.rgba'), dtype=np.uint8).astype(np.int16)
        assert actual.shape == expected.shape == (640 * 320 * 4,), result
        difference = np.abs(actual - expected)
        result.update(max_pixel_error=int(difference.max()), mean_pixel_error=float(difference.mean()))
        assert difference.max() <= 3, result
    (OUT / 'verification.json').write_text(json.dumps({'state': 'passed', 'cases': reports}, indent=2))
    print(json.dumps({'state': 'passed', 'cases': reports}, indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('phase', choices=('prepare', 'execute', 'verify'))
    args = parser.parse_args()
    globals()[args.phase]()
