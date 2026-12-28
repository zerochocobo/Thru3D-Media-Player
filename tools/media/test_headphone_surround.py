"""Build the production surround filter, run its unit test, then measure every speaker of the ring in each ear with FFmpeg."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RATE = 48000
LEFT, RIGHT, BOTH, SILENT = "left", "right", "both", "silent"
ROOMS = {"5.1": [LEFT, RIGHT, BOTH, SILENT, LEFT, RIGHT], "5.1(side)": [LEFT, RIGHT, BOTH, SILENT, LEFT, RIGHT],
         "7.1": [LEFT, RIGHT, BOTH, SILENT, LEFT, RIGHT, LEFT, RIGHT]}


def build(compiler, output):
    program = output / ("surround.exe" if os.name == "nt" else "surround")
    source = ROOT / "tests/native/test_headphone_surround.cpp"
    if Path(compiler).stem.lower() == "cl":
        command = [compiler, "-nologo", "-std:c++17", "-EHsc", "-O1", "-utf-8", "-D_CRT_SECURE_NO_WARNINGS", str(source), f"-Fe:{program}", f"-Fo:{output}\\"]
    else:
        command = [compiler, "-std=c++17", "-O1", str(source), "-o", str(program)]
    subprocess.run(command, check=True, stdout=subprocess.DEVNULL)
    return program


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--compiler", default=shutil.which("cl") or shutil.which("clang++") or shutil.which("g++") or "c++")
    parser.add_argument("--output", type=Path, default=ROOT / "build/output/headphone-surround")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    program = build(args.compiler, args.output)
    print(subprocess.run([program, "."], cwd=args.output, check=True, capture_output=True, text=True).stdout.strip())
    time = np.arange(RATE * 2) / RATE
    for layout, sides in ROOMS.items():
        graph = subprocess.run([program, ".", layout], cwd=args.output, check=True, capture_output=True, text=True).stdout
        assert graph.endswith("]:o=[threads=1]")  # More threads slow every seek down.
        graph = graph.split("lavfi=[", 1)[1].rsplit("]:o=", 1)[0].replace("anull[film]", "[0:a]anull[film]")
        tones = [300 + 200 * index for index in range(len(sides))]
        film = np.stack([0.1 * np.sin(2 * np.pi * tone * time) for tone in tones], axis=1).astype("<f4")
        done = subprocess.run([args.ffmpeg, "-hide_banner", "-loglevel", "error", "-f", "f32le", "-ar", str(RATE), "-ch_layout", layout,
                               "-i", "pipe:0", "-filter_complex", graph, "-f", "f32le", "pipe:1"],
                              cwd=args.output, input=film.tobytes(), capture_output=True, check=True)
        ears = np.frombuffer(done.stdout, "<f4").reshape(-1, 2)[RATE // 2:RATE // 2 + RATE]
        level = 2 * np.abs(np.fft.rfft(ears, axis=0)) / len(ears)
        assert np.abs(ears).max() < 0.9, layout
        for tone, side in zip(tones, sides):
            left, right = level[tone]
            if side == BOTH: assert abs(left / right - 1) < 0.02 and left > 0.04, (layout, tone, left, right)
            elif side == SILENT: assert max(left, right) < 0.015, (layout, tone, left, right)
            else:
                near, far = (left, right) if side == LEFT else (right, left)
                assert near > far * 1.3 and near > 0.06, (layout, tone, left, right)
        print(layout, " ".join(f"{left:.3f}/{right:.3f}" for left, right in level[tones]))


if __name__ == "__main__":
    main()
