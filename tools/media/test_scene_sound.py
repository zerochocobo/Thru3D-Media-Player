"""How the player's scenes sound: the production filter for each scene, run through FFmpeg and measured against plain stereo.

python tools/media/test_scene_sound.py --scenes <file with the line test_scene_sound.gd prints> [--clips a.wav b.wav] [--calibrate]
Without clips it plays noise with the balance of a film. Every scene must be as loud as plain stereo, no duller,
even on both sides, in step with the picture, with its low bass, and the same at 44.1 kHz. With speakers above (7.1.4)
everything from around stays as it is, and what is above comes from its side. --calibrate prints the LEVEL lines for
scene_sound.gd instead (start from zeros there). --seats takes the far seats of the halls instead of the scenes.
Needs the program that test_headphone_surround.py builds.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import subprocess

import numpy as np

from test_headphone_surround import ROOT, build

RATE = 48000
FIVE, SEVEN = ("FL", "FR", "FC", "LFE", "SL", "SR"), ("FL", "FR", "FC", "LFE", "BL", "BR", "SL", "SR")
LAYOUT = {("FL", "FR"): "stereo", FIVE: "5.1(side)", SEVEN: "7.1"}
TALL = (*SEVEN, "TFL", "TFR", "TBL", "TBR")


def film(names, seconds=6):
    """Pink noise, one part shared by both sides, voices in the middle, quieter surrounds."""
    rng = np.random.default_rng(3)
    count = RATE * seconds
    slope = 1 / np.sqrt(np.maximum(np.fft.rfftfreq(count, 1 / RATE), 40))
    pink = [np.fft.irfft(np.fft.rfft(rng.standard_normal(count)) * slope, count) for _ in range(9)]
    pink = [0.05 * p / p.std() for p in pink]
    level = {"FL": .6, "FR": .6, "FC": 1.2, "LFE": 0, "SL": .4, "SR": .4, "BL": .4, "BR": .4}
    if len(names) == 2: return np.stack([pink[0] + .6 * pink[1], pink[0] + .6 * pink[2]], 1)
    return np.stack([level[n] * (pink[i] + (pink[8] * .5 if n in ("FL", "FR") else 0)) for i, n in enumerate(names)], 1)


def stereo(x, names):
    side = lambda s: x[:, names.index("F" + s)] + .7071 * sum(x[:, names.index(n)] for n in ("FC", "S" + s, "B" + s) if n in names)
    return np.stack([side("L"), side("R")], 1)


def loudness(x):
    """ITU-R BS.1770, for 48 kHz stereo."""
    f = np.fft.rfftfreq(len(x), 1 / RATE)
    z = np.exp(-2j * np.pi * f / RATE)
    head = (1.53512485958697 - 2.69169618940638 * z + 1.19839281085285 * z ** 2) / (1 - 1.69065929318241 * z + .73248077421585 * z ** 2)
    low = (1 - 2 * z + z ** 2) / (1 - 1.99004745483398 * z + .99007225036621 * z ** 2)
    y = np.fft.irfft(np.fft.rfft(x, axis=0) * (head * low)[:, None], len(x), axis=0)
    power = np.cumsum(np.vstack([[0, 0], y ** 2]), axis=0)
    at = np.arange(0, len(x) - 19200, 4800)
    block = ((power[at + 19200] - power[at]) / 19200).sum(1)
    block = block[block > 10 ** ((-70 + .691) / 10)]
    block = block[block > block.mean() / 10]
    return -.691 + 10 * np.log10(block.mean())


def treble(x):
    power = (np.abs(np.fft.rfft(x, axis=0)) ** 2).sum(1)
    f = np.fft.rfftfreq(len(x), 1 / RATE)
    return 10 * np.log10(power[(f >= 3000) & (f < 10000)].sum() / power[(f >= 300) & (f < 1000)].sum())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--scenes", type=Path, required=True)
    parser.add_argument("--clips", type=Path, nargs="*", default=[])
    parser.add_argument("--calibrate", action="store_true")
    parser.add_argument("--seats", action="store_true")
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--compiler", default=shutil.which("cl") or shutil.which("clang++") or shutil.which("g++") or "c++")
    parser.add_argument("--output", type=Path, default=ROOT / "build/output/scene-sound")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    start = "SEATS " if args.seats else "SCENES "
    text = next(line for line in args.scenes.read_text(encoding="utf-8").splitlines() if line.startswith(start))
    scenes = json.loads(text[len(start):])
    program = build(args.compiler, args.output)
    for name, lines in scenes.items():
        (args.output / f"{name}.txt").write_text(lines, encoding="utf-8", newline="\n")

    def play(scene, names, x, rate=RATE, turned=0):
        sound, layout = x.astype("<f4").tobytes(), "-".join(names).lower()
        if scene:  # Its echo behind the channels of the track, by FFmpeg as in the player.
            (args.output / scene).mkdir(exist_ok=True)  # Each its own: only the last few files of a folder are kept.
            graph = subprocess.run([program, "graph", scene, LAYOUT.get(names, "-".join(names).lower()), f"{scene}.txt", str(rate)], cwd=args.output, check=True, capture_output=True, text=True).stdout
            graph = graph.split("lavfi=[", 1)[1].rsplit("]:o=", 1)[0].replace("asplit", "[0:a]asplit", 1)
            sound = subprocess.run([args.ffmpeg, "-hide_banner", "-loglevel", "error", "-filter_complex_threads", "1", "-f", "f32le", "-ar", str(rate), "-ch_layout",
                                    LAYOUT.get(names, "7.1.4"), "-i", "pipe:0", "-filter_complex", graph, "-ar", str(RATE), "-f", "f32le", "pipe:1"],
                                   cwd=args.output, input=sound, capture_output=True, check=True).stdout
            layout += "-dl-dr"
        done = subprocess.run([program, "play", layout, f"{scene}.txt" if scene else "ring", str(turned)], cwd=args.output, input=sound, capture_output=True, check=True)
        return np.frombuffer(done.stdout, "<f4").reshape(-1, 2).astype(float)

    clips = []
    for path in args.clips:
        raw = subprocess.run([args.ffmpeg, "-v", "error", "-ss", "12", "-t", "16", "-i", str(path), "-f", "f32le", "-"], capture_output=True, check=True).stdout
        count = len(raw) // 4 // (16 * RATE)
        names = FIVE if count == 6 else SEVEN
        x = np.frombuffer(raw, "<f4").reshape(-1, count).astype(float) * .5
        clips += [(names, x), (("FL", "FR"), stereo(x, names))]
    if not clips: clips = [(names, film(names)) for names in LAYOUT]
    plain = [(loudness(stereo(x, names)), treble(stereo(x, names))) for names, x in clips]

    def above(scene):
        x = film(SEVEN, 2)
        around, tall = play(scene, SEVEN, x), play(scene, TALL, np.hstack([x, np.zeros((len(x), 4))]))
        assert np.abs(tall - around).max() < 1e-4, (scene, np.abs(tall - around).max())
        noise = .03 * np.random.default_rng(5).standard_normal(RATE)
        level = {}
        for name in ("FL", "TFL", "TBR"):
            one = np.zeros((RATE, 12))
            one[:, TALL.index(name)] = noise
            level[name] = 10 * np.log10((play(scene, TALL, one) ** 2).sum(0))
        left, right = level["TFL"][0] - level["TFL"][1], level["TBR"][1] - level["TBR"][0]
        total = lambda name: 10 * np.log10((10 ** (level[name] / 10)).sum())
        assert left > 2 and right > 2, (scene, left, right)
        assert abs(total("TFL") - total("FL")) < 6, (scene, total("TFL") - total("FL"))
        heights[scene] = f"above {left:+.1f}/{right:+.1f} dB, {total('TFL') - total('FL'):+.1f} dB to the front"

    def measure(scene):
        rows = []
        for (names, x), (loud, bright) in zip(clips, plain):
            if not scene and len(names) == 2: continue  # The ring leaves stereo alone.
            y = play(scene, names, x)
            assert y.shape == (len(x), 2), (scene, names, y.shape)
            rows.append((loudness(y) - loud, treble(y) - bright, np.abs(y).max()))
        rows = np.array(rows)
        deep = np.fft.rfft(np.random.default_rng(1).standard_normal(RATE * 3))
        deep[:90] = deep[330:] = 0  # 30 to 110 Hz.
        deep = np.fft.irfft(deep)
        hum = [np.zeros((RATE * 3, 6)) for _ in range(2)]
        for x, name in zip(hum, ("LFE", "FC")): x[:, FIVE.index(name)] = .02 * deep / deep.std()
        low, front = (np.sqrt((play(scene, FIVE, x)[RATE // 2:] ** 2).mean()) for x in hum)
        bass = 20 * np.log10(low / front + 1e-9)
        above(scene)
        if not scene: return rows, (0, 0), 0, 0, bass
        click = np.zeros((RATE * 2, 2))
        click[RATE // 2] = .5
        ears = play(scene, ("FL", "FR"), click)
        first = [(np.argmax(np.abs(ear) > .2 * np.abs(ear).max()) - RATE // 2) / RATE * 1000 for ear in ears.T]
        power = (ears ** 2).sum(0)
        tone = .1 * np.sin(2 * np.pi * 440 * np.arange(RATE * 2) / RATE)[:, None].repeat(2, 1)
        level = [np.sqrt((play(scene, ("FL", "FR"), t, r)[RATE:RATE + 44100 // 2] ** 2).mean())
                 for r, t in ((RATE, tone), (44100, .1 * np.sin(2 * np.pi * 440 * np.arange(RATE * 2) / 44100)[:, None].repeat(2, 1)))]
        return rows, first, 10 * np.log10(power[0] / power[1]), 20 * np.log10(level[1] / level[0]), bass

    heights = {}
    with ThreadPoolExecutor(3) as pool: results = dict(zip(["", *scenes], pool.map(measure, ["", *scenes])))
    failed = []
    for scene, (rows, first, sides, rate, bass) in results.items():
        loud, bright, peak = rows.T
        print(f"{scene or 'ring':14}", "loud", *(f"{v:+.1f}" for v in loud), "| treble", *(f"{v:+.1f}" for v in bright),
              f"| peak {peak.max():.2f} | first {first[0]:.2f}/{first[1]:.2f} ms | left-right {sides:+.2f} dB | 44.1 kHz {rate:+.2f} dB | bass {bass:+.1f} dB | {heights[scene]}")
        if args.calibrate and scene: print(f"    LEVEL [{np.clip(-bright.mean(), 0, 3):.1f}, {-loud.mean():.1f}, {max(0, 6 - bass) if bass > -30 else 0:.1f}]")
        # From a side seat one half of the picture is nearer, and the walls beside it do more to the low end.
        elif scene and (abs(loud.mean()) > 1 or np.abs(loud).max() > 2.5 or bright.mean() < -2.5 or max(first) > 2 or abs(sides) > (2 if args.seats else .6) or peak.max() > .9): failed.append(scene)
        # The television in the video hall has no bass. Away from the usual seat floor and walls add to the voice's own low
        # end, or take from it: the middle of the giant hall's last row is the lowest, at 4.9.
        if not (bass < -30 if scene == "vhs_cinema" else 4.5 < bass < 9 if args.seats else 5 < bass < 7): failed.append(f"{scene} bass")
    if not args.calibrate:
        assert not failed, failed
        print("Scene sound passed")


if __name__ == "__main__":
    main()
