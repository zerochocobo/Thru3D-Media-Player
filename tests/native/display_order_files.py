"""Patch 0017 on real files: compares ffprobe built from the pinned FFmpeg with and without it.

usage: python3 display_order_files.py --old ffprobe-old --new ffprobe-new --clips DIRECTORY [file ...]

DIRECTORY holds pairs good_<name>.mp4 / bad_<name>.mp4: the same pictures with their composition
times and with every pts set to its dts (ffmpeg -c copy -bsf:v setts=pts=DTS). A bad file must come
out with the good one's times, from the start and after seeks. Extra files are ordinary films whose
packets must not change at all, or, after a "+", films without composition times to be repaired.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess
import sys

FIELDS = 'packet=pts,dts,duration,size,pos,flags'


def packets(probe, path, *extra, stream='v:0'):
    text = subprocess.run([probe, '-v', 'error', '-select_streams', stream, *extra, '-show_entries', FIELDS,
                           '-of', 'csv=p=0', str(path)], capture_output=True, text=True, timeout=110).stdout
    rows = [line.split(',') for line in text.splitlines() if line]
    # ffprobe prints the fields in its own order: pts, dts, duration, size, pos, flags
    return [(int(r[0]), int(r[1]) if r[1] != 'N/A' else None, r[2], int(r[3]), int(r[4]), r[5]) for r in rows]


def shown(probe, path, *extra):
    text = subprocess.run([probe, '-v', 'error', '-select_streams', 'v:0', *extra, '-show_entries', 'frame=pts', '-of',
                           'csv=p=0', str(path)], capture_output=True, text=True, timeout=110).stdout
    return [int(line.strip(',')) for line in text.splitlines() if line.strip(',').lstrip('-').isdigit()]


def backwards(times):
    return sum(b <= a for a, b in zip(times, times[1:]))


def pair(args, name):
    """Returns (problems, note)."""
    good, bad = args.clips/f'good_{name}.mp4', args.clips/f'bad_{name}.mp4'
    want, before, after = packets(args.new, good), packets(args.old, bad), packets(args.new, bad)
    problems = []
    if want != packets(args.old, good): problems.append('the good file changed')
    if [p[3:] for p in after] != [p[3:] for p in before]: problems.append('packets lost, added or moved')
    offset = after[0][0] - want[0][0]
    wrong = [i for i, (a, w) in enumerate(zip(after, want)) if a[0] - offset != w[0]]
    # A stream that does not state its depth is learned: its first reordered run may be wrong.
    learned = name in args.learned
    if wrong and not (learned and wrong[-1] < 30): problems.append(f'{len(wrong)} wrong times, first at {wrong[0]}')
    if any(p[1] is not None and p[1] > p[0] for p in after): problems.append('dts after pts')
    frames = shown(args.new, bad)
    if backwards(frames) > (4 if learned else 0): problems.append(f'{backwards(frames)} steps back when shown')
    if len(frames) != len(shown(args.old, bad)): problems.append('pictures lost')
    # Seeks: every packet must carry the time it has when the file is read from the start.
    times = {p[4]: p[0] for p in after}
    step = (want[-1][0] - want[0][0])/len(want)
    seeks = 0
    for at in (0.4, 1.0, 1.7, 2.5, 3.3, 4.6, 6.1, 7.4):
        part = packets(args.new, bad, '-read_intervals', f'{at}%+0.8')
        seeks += 1
        if not part: problems.append(f'nothing after a seek to {at}'); continue
        if 'K' not in part[0][5]: problems.append(f'seek to {at} did not start at a key picture')
        off = [p for p in part if times[p[4]] != p[0]]
        if off and not learned: problems.append(f'seek to {at}: {len(off)} of {len(part)} wrong')
    raw = backwards(shown(args.old, bad))
    return problems, f'{len(after)} packets, {raw} steps back before, {backwards(frames)} after, {seeks} seeks, step {step:.0f}'


def ordinary(args, path):
    if path.startswith('+'):
        path = path[1:]
        old, new = packets(args.old, path), packets(args.new, path)
        problems = []
        if [p[3:] for p in old] != [p[3:] for p in new]: problems.append('packets lost, added or moved')
        if sorted(p[0] for p in old) != sorted(p[0] for p in new): problems.append('the set of times changed')
        a = b = 0
        # Decoding all of a 4K film takes minutes. A number of packets, not a time: times are what changed.
        for part in ('%+#45', '14%+#45'):
            part = ('-read_intervals', part)
            before, after = shown(args.old, path, *part), shown(args.new, path, *part)
            a, b = a + backwards(before), b + backwards(after)
            if len(before) != len(after): problems.append(f'pictures lost at {part[1]}')
        if b: problems.append(f'{b} steps back when shown')
        return problems, f'{len(new)} packets, {a} steps back before, {b} after'
    same = True
    count = 0
    for stream in ('v:0', 'a:0'):
        for extra in ((), ('-read_intervals', '3%+1')):
            limit = extra or ('-read_intervals', '%+20')
            old, new = (packets(probe, path, *limit, stream=stream) for probe in (args.old, args.new))
            same &= old == new
            count += len(new)
    return ([] if same else ['packets changed']), f'{count} packets the same'


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--old', required=True)
    parser.add_argument('--new', required=True)
    parser.add_argument('--clips', type=Path, required=True)
    parser.add_argument('--learned', default='', help='names whose stream does not state a depth')
    parser.add_argument('files', nargs='*')
    args = parser.parse_args()
    args.learned = set(args.learned.split(','))
    names = sorted(p.stem[5:] for p in args.clips.glob('good_*.mp4'))
    failed = 0
    with ThreadPoolExecutor(4) as pool:
        jobs = [(n, pool.submit(pair, args, n)) for n in names]
        jobs += [(Path(f.lstrip('+')).name, pool.submit(ordinary, args, f)) for f in args.files]
        for name, job in jobs:
            problems, note = job.result()
            failed += bool(problems)
            print(('FAIL ' if problems else 'ok   ') + f'{name}: {note}' + ''.join('\n     ' + p for p in problems))
    print(f'display order files: {len(jobs)} files, {failed} failed')
    return failed != 0


if __name__ == '__main__':
    sys.exit(main())
