"""Host FS3D checks with caller-supplied synthetic/licensed clips.
Run inside the matching FFmpeg host build environment; give clips, --binary-dir and --output explicitly.
Generated clips and real camera/video samples are not distributed.
"""
import argparse, json, os, subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('clips', type=Path)
parser.add_argument('--binary-dir', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
args.output.mkdir(parents=True, exist_ok=True)
env = dict(os.environ, LD_LIBRARY_PATH=':'.join(str(args.binary_dir/lib) for lib in
    ('libavcodec','libavformat','libavutil','libswresample','libswscale','libavfilter','libavdevice')))
results = []
W, H = 3840, 1080
FRAME = W*H*3//2


def run(label, command, timeout=300):
    value = subprocess.run(list(map(str, command)), env=env, capture_output=True, timeout=timeout)
    (args.output/(label+'.stderr.log')).write_bytes(value.stderr)
    if value.returncode:
        raise RuntimeError(label+' failed; see '+str(args.output/(label+'.stderr.log')))
    return value


include = [args.binary_dir/'src', args.binary_dir]
link = [f'-L{args.binary_dir/lib}' for lib in ('libavformat','libavcodec','libavutil')]
run('compile-preflight', ['c++','-O2','-Wall','-Wextra','-Werror','-std=c++17',root/'benchmarks/native_mvc/fs3d_preflight_probe.cpp',
    *[f'-I{p}' for p in include],*link,'-lavformat','-lavcodec','-lavutil','-lm','-o',args.output/'preflight'])


def preflight(label, source, tag_only=False, **expected):
    value = json.loads(run(label, [args.output/'preflight', source] + (['--tag-only'] if tag_only else [])).stdout)
    for key, wanted in expected.items():
        assert value[key] == wanted, (label, key, value)
    results.append(dict(case=label, **value))
    return value


def eye(frame, x0):
    """Mean V of the label box: the red L is high, the cyan R low."""
    v = W*H + W*H//4
    total = count = 0
    for row in range(30, 190):
        at = v + row*(W//2) + (x0+40)//2
        total += sum(frame[at:at+145]); count += 145
    mean = total/count
    return 'L' if mean > 132 else 'R' if mean < 124 else '?'


def halves_differ(frame):
    """Mean absolute luma difference between the halves, in two areas clear of the labels and the square."""
    worst = 0.0
    for rows, x0 in ((range(40, 330, 4), 700), (range(700, 820, 2), 1000)):
        total = count = 0
        for row in rows:
            left = frame[row*W+x0:row*W+1900:3]; right = frame[row*W+1920+x0:row*W+3820:3]
            total += sum(abs(a-b) for a, b in zip(left, right)); count += len(left)
        worst = max(worst, total/count)
    return worst


def paired(label, source, spec, expect='LR', seek=None, frames=12, matched=True):
    target = args.output/(label+'.yuv')
    command = [args.binary_dir/'ffmpeg','-hide_banner','-loglevel','error','-y']
    if seek is not None: command += ['-copyts','-ss',seek]   # source timestamps, as the player's decoder delivers them
    command += ['-i',source,'-an','-vf',f'thru3d_fs3d={spec},format=yuv420p','-fps_mode','passthrough','-frames:v',frames,'-f','rawvideo',target]
    run(label, command)
    data = target.read_bytes(); target.unlink()
    count = len(data)//FRAME
    assert count == frames, (label, 'frames', count)
    worst = 0.0
    for index in range(count):
        frame = memoryview(data)[index*FRAME:(index+1)*FRAME]
        order = eye(frame, 0)+eye(frame, 1920)
        assert order == expect, (label, index, order)
        worst = max(worst, halves_differ(frame))
    # Encoded halves of one pair differ by coding noise only; a pair made of two different moments differs by the motion.
    assert (worst < 3.5) == matched, (label, 'pair difference', worst)
    results.append(dict(case=label, frames=count, order=expect, pair_difference=round(worst, 2)))


def spec(info):
    return 'start=%.6f:fps=%d/%d:first=%s' % (info['start_us']/1e6, info['fps_num'], info['fps_den'], info['first'])


clip = lambda name: next(args.clips.glob(name+'*'))
tagged = clip('FS3D_h264_tagged_L-first'); plain = clip('FS3D_h264_untagged_L-first'); reverse = clip('FS3D_h264_untagged_R-first')
mkv_left = clip('FS3D_hevc_mkvtag_L-first'); mkv_right = clip('FS3D_hevc_mkvtag_R-first'); hevc = clip('FS3D_hevc_untagged_L-first')
control = clip('Control_2D')

# What the file says about itself, and its frame grid.
a = preflight('probe-tagged', tagged, usable=True, tagged=True, tag='sei', first='left', width=1920, height=1080, fps_num=48000, fps_den=1001, start_us=0)
b = preflight('probe-plain', plain, usable=True, tagged=False, first='left', fps_num=48000, fps_den=1001)
c = preflight('probe-reverse', reverse, usable=True, tagged=False, first='left')
d = preflight('probe-mkv-left', mkv_left, usable=True, tagged=True, tag='container', first='left')
e = preflight('probe-mkv-right', mkv_right, usable=True, tagged=True, tag='container', first='right')
f = preflight('probe-hevc', hevc, usable=True, tagged=False, first='left')
preflight('probe-control', control, usable=True, tagged=False)
# Noticing a tagged file costs a few packets; an untagged one is given up after eight pictures.
for label, source, wanted in (('tag-tagged', tagged, True), ('tag-plain', plain, False), ('tag-mkv', mkv_right, True), ('tag-control', control, False)):
    value = preflight(label, source, tag_only=True, tagged=wanted)
    assert value['read_bytes'] < 4*1024*1024, (label, value)

# Pairing from the start of each file.
paired('pair-tagged', tagged, spec(a))
paired('pair-plain', plain, spec(b))
paired('pair-reverse-as-stated', reverse, spec(c), expect='RL')            # untagged: the viewer swaps eyes
paired('pair-reverse-swapped', reverse, spec(c).replace('first=left', 'first=right'))
paired('pair-mkv-left', mkv_left, spec(d))
paired('pair-mkv-right', mkv_right, spec(e))                                # its tag puts the right eye first
paired('pair-hevc', hevc, spec(f))
# A grid shifted by one frame joins the right eye of one pair to the left eye of the next: the check must see it.
paired('pair-shifted-control', plain, 'start=0.020854:fps=48000/1001', expect='RL', matched=False)
# Seeks land on either eye; the eye must follow the grid, not the arrival order.
for index, position in enumerate(('3.003', '10.010', '10.0309', '17.3', '25.5464', '29.2')):
    paired(f'seek-h264-{index}', plain, spec(b), seek=position)
for index, position in enumerate(('10.031', '21.7', '28.9')):
    paired(f'seek-mkv-{index}', mkv_right, spec(e), seek=position)
for index, position in enumerate(('7.77', '19.04')):
    paired(f'seek-hevc-{index}', hevc, spec(f), seek=position)

(args.output/'summary.json').write_text(json.dumps(results, indent=2)+'\n')
print(f'FS3D host checks passed: {len(results)} cases')
