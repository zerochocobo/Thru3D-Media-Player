#!/usr/bin/env python3
"""One eye kept by the stream's own cropping: production clip and recording cores against an ffmpeg crop of the
same film. Build the hosts first (Test-LiveCaptureHost.sh, Test-PipClipHost.sh). Synthetic films only; what a
headset or phone decoder does with the cropped files is not tested here."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/output/eye-cut'
CLIP = ROOT / 'build/output/original-capture/clip-host'
LIVE = ROOT / 'build/output/live-capture/live-host'
PIP = ROOT / 'build/output/pip-clip/pip-clip-host'


def run(args, check=True):
    return subprocess.run([str(a) for a in args], check=check, capture_output=True)


def ffmpeg(*args):
    return run(['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', *args]).stdout


def linux(path):
    path = str(Path(path).resolve()).replace('\\', '/')
    return '/mnt/' + path[0].lower() + path[2:] if os.name == 'nt' else path


def host(script):
    result = run(['wsl.exe', '-e', 'bash', '-c', script] if os.name == 'nt' else ['bash', '-c', script], check=False)
    return result.returncode, result.stdout.decode(), result.stderr.decode()


def frames(path, crop=''):
    """Every shown picture's hash; the pixel format stays the film's own."""
    lines = ffmpeg('-i', path, '-map', '0:v', *(['-vf', crop] if crop else []), '-fps_mode', 'passthrough', '-f', 'framemd5', '-').decode()
    return [line.split(',')[-1].strip() for line in lines.splitlines() if not line.startswith('#')]


def stream(path):
    return json.loads(run(['ffprobe', '-v', 'error', '-select_streams', 'v', '-show_streams', '-of', 'json', path]).stdout)['streams'][0]


X264 = ['-c:v', 'libx264', '-preset', 'ultrafast', '-g', '15']
X265 = ['-c:v', 'libx265', '-preset', 'ultrafast', '-x265-params', 'log-level=error:keyint=15', '-pix_fmt', 'yuv420p10le']
# name: size, encoder, one above the other, squeezed. 1080 lines are coded as 1088: the film has a margin of its own.
FILMS = {'avc-sbs': ('960x540', X264, 0, 0), 'avc-tb': ('480x540', X264, 1, 0), 'avc-half': ('960x540', X264, 0, 1),
         'hevc-sbs': ('960x540', X265, 0, 0), 'hevc-tb-half': ('480x540', X265, 1, 1)}


def make(name):
    size, codec, _, _ = FILMS[name]
    path = OUT / f'{name}.mp4'
    ffmpeg('-f', 'lavfi', '-i', f'testsrc2=size={size}:rate=30:duration=6', '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000:duration=6',
           *codec, '-c:a', 'aac', path)
    return path


def check(name, packed, live):
    size, _, stacked, half = FILMS[name]
    width, height = map(int, size.split('x'))
    w, h = (width, height // 2 & ~1) if stacked else (width // 2 & ~1, height)
    x, y = (0, packed * (height - h)) if stacked else (packed * (width - w), 0)
    label = f'{name}-{"live" if live else "clip"}-{packed}'
    folder = OUT / label
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir()
    if live:
        source, target = folder / 'live-input.mp4', folder / 'out.mkv'
        shutil.copy(OUT / f'{name}.mp4', source)  # the host removes its input
        whole = folder / 'whole.mkv'
        cut = f"'{linux(LIVE)}' '{linux(source)}' '{linux(folder / 'staged')}' '{linux(target)}' x {packed} {stacked} {half}"
        code, out, err = host(cut)
        assert code == 0, (label, out, err)
        shutil.copy(OUT / f'{name}.mp4', source)
        code, out, err = host(f"'{linux(LIVE)}' '{linux(source)}' '{linux(folder / 'staged')}' '{linux(whole)}' x")
    else:
        target, whole = folder / 'out.mp4', folder / 'whole.mp4'
        film = linux(OUT / f'{name}.mp4')
        code, out, err = host(f"'{linux(CLIP)}' '{film}' 3 1200000 4000000 1 '' {packed} {stacked} {half} 3<>'{linux(target)}'"
                              f" && '{linux(CLIP)}' '{film}' 3 1200000 4000000 1 3<>'{linux(whole)}'")
    assert code == 0, (label, out, err)
    info = stream(target)
    assert (info['width'], info['height']) == (w, h), (label, info['width'], info['height'])
    aspect = {(0, 0): '1:1', (1, 0): '1:1', (0, 1): '2:1', (1, 1): '1:2'}[stacked, half]
    assert info.get('sample_aspect_ratio', '1:1') == aspect, (label, info.get('sample_aspect_ratio'))
    kept, expected = frames(target), frames(whole, f'crop={w}:{h}:{x}:{y}:exact=1')
    assert len(kept) > 30 and kept == expected, (label, len(kept), len(expected))
    audio = [ffmpeg('-i', p, '-map', '0:a', '-c', 'copy', '-f', 'md5', '-') for p in (target, whole)]
    assert audio[0] == audio[1], (label, 'sound')
    return f'{label}: {len(kept)} pictures identical, {w}x{h}, shape {aspect}'


def refused(name, args):
    """No cropping to change, or a turned picture: said so, and nothing written."""
    path, target = OUT / f'{name}.mp4', OUT / f'{name}-out.mp4'
    ffmpeg(*args, path)
    target.write_bytes(b'')
    code, out, _ = host(f"'{linux(CLIP)}' '{linux(path)}' 3 0 1500000 -1 '' 0 0 0 3<>'{linux(target)}'")
    assert code == 1 and json.loads(out)['error'] == 'This film cannot be cut to one eye', (name, out)
    assert target.stat().st_size == 0, name
    return f'{name}: refused before writing'


def silent():
    """One eye decoded alone, as AV1 films need, and a clip without sound."""
    film, raw, clip = OUT / 'silent.mp4', OUT / 'silent.rgba', OUT / 'silent-out.mkv'
    ffmpeg('-f', 'lavfi', '-i', 'testsrc2=size=320x160:rate=30:duration=1', *X264, '-colorspace', 'bt709', '-color_range', 'tv', film)
    code, out, err = host(f"'{linux(PIP)}' eye '{linux(film)}' '{linux(raw)}' '{linux(clip)}'")
    assert code == 0, (out, err)
    data = raw.read_bytes()
    expected = ffmpeg('-i', film, '-vf', 'crop=160:160:160:0,scale=in_color_matrix=bt709:in_range=tv', '-pix_fmt', 'rgba', '-f', 'rawvideo', '-')
    assert len(data) == len(expected) == 30 * 160 * 160 * 4, (len(data), len(expected))
    error = sum(abs(a - b) for a, b in zip(data[::97], expected[::97])) / len(data[::97])
    assert error < 2, error
    info = stream(clip)
    assert (info['width'], info['height'], info['sample_aspect_ratio']) == (160, 160, '2:1'), info
    assert frames(clip) == frames(film, 'crop=160:160:160:0')
    return f'one eye decoded alone: mean error {error:.2f}; clip without sound kept'


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(make, FILMS))
        jobs = [pool.submit(check, name, packed, live) for name in FILMS for packed in (0, 1) for live in (False, True)]
        pattern = ['-f', 'lavfi', '-i', 'testsrc2=size=640x320:rate=30:duration=2']
        jobs.append(pool.submit(refused, 'vp9', [*pattern, '-c:v', 'libvpx-vp9', '-deadline', 'realtime', '-cpu-used', '8']))
        jobs.append(pool.submit(silent))
        for job in jobs:
            print(job.result())
        ffmpeg(*pattern, *X264, OUT / 'upright.mp4')
        print(refused('turned', ['-display_rotation', '90', '-i', OUT / 'upright.mp4', '-c', 'copy']))
    print('Eye cut passed')


if __name__ == '__main__':
    main()
