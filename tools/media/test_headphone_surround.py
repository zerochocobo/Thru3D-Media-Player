"""Build the player's surround sound, run its unit tests, then measure every speaker of the ring in each ear."""
import argparse
from concurrent.futures import ThreadPoolExecutor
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


def build(compiler, output, name="headphone_surround"):
    program = output / (name + (".exe" if os.name == "nt" else ""))
    source = ROOT / f"tests/native/test_{name}.cpp"
    if Path(compiler).stem.lower() == "cl":
        command = [compiler, "-nologo", "-std:c++17", "-EHsc", "-O2", "-utf-8", "-D_CRT_SECURE_NO_WARNINGS", str(source), f"-Fe:{program}", f"-Fo:{output}\\"]
    else:
        command = [compiler, "-std=c++17", "-O2", str(source), "-o", str(program)]
    subprocess.run(command, check=True, stdout=subprocess.DEVNULL)
    return program


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default=shutil.which("cl") or shutil.which("clang++") or shutil.which("g++") or "c++")
    parser.add_argument("--output", type=Path, default=ROOT / "build/output/headphone-surround")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(2) as pool:
        program, room = pool.map(lambda name: build(args.compiler, args.output, name), ("headphone_surround", "room_sound"))
    print(subprocess.run([room], cwd=args.output, check=True, capture_output=True, text=True).stdout.strip())
    print(subprocess.run([program, "."], cwd=args.output, check=True, capture_output=True, text=True).stdout.strip())
    time = np.arange(RATE * 2) / RATE
    for layout, sides in ROOMS.items():
        tones = [300 + 200 * index for index in range(len(sides))]
        film = np.stack([0.1 * np.sin(2 * np.pi * tone * time) for tone in tones], axis=1).astype("<f4")
        done = subprocess.run([program, "play", layout, "ring", "0"], cwd=args.output, input=film.tobytes(), capture_output=True, check=True)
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
