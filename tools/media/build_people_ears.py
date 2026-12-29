"""Write native/mpv/surround_ears_people.h, the ears of four people to choose from besides the ordinary ones.

python -I tools/media/build_people_ears.py <folder with H11 to H14 _48K_24bit_256tap_FIR_SOFA.sofa> [--check]

Source: SADIE II database, University of York, subjects H11 to H14, free-field responses, diffuse-field equalised,
48 kHz: https://www.york.ac.uk/sadie-project/database.html, as SOFA files at
https://sofacoustics.org/data/database/sadie/. Each file names its own licence. Those of H10 to H15 are under Apache
2.0. In that place H3 to H9 and H16 to H20 still carry an older one that rules out commercial use: leave them alone.
This script uses subjects H11 to H14.

What makes them fit the ordinary ears (surround_ears.h, a dummy head), so that a choice changes where sounds seem to
be and little else:
- One ear of each person stands for both sides. Voices stay in the middle.
- The same 153 directions, read between the measured ones.
- Below 200 Hz as loud as the ordinary ears from every direction, above 800 Hz entirely the person's own. An ear's
  shape does nothing down there, and it is where films have their weight.
- The same tone over all directions together, a third of an octave at a time.
- Kept without their arrival times, which makes them short. The player puts back those of a round head of the size
  that fits the measured ones best.
Needs numpy, scipy and h5py.
"""
from pathlib import Path
import re
import sys

import h5py
import numpy as np
from scipy.spatial import ConvexHull

ROOT = Path(__file__).resolve().parents[2]
EARS = [("H11", 0), ("H12", 0), ("H13", 1), ("H14", 1)]  # 0 the left ear, 1 the right one.
FILE = "{}_48K_24bit_256tap_FIR_SOFA.sofa"
SIZE, TAPS, RATE = 2048, 128, 48000
PITCH = np.fft.rfftfreq(SIZE, 1 / RATE)


def ordinary():
    """{(height, angle): [near ear, far ear]} in the order of surround_ears.h, which is the order written here."""
    text = (ROOT / "native/mpv/surround_ears.h").read_text(encoding="utf-8")
    scale = float(re.search(r"kEarScale = ([\d.e+-]+)f", text)[1])
    found = re.finditer(r"\{(\d+), (-?\d+), \{\n(.*?)\}, \{\n(.*?)\}\},", text, re.S)
    ears = {(int(each[2]), int(each[1])): np.array([[int(value) for value in each[part].replace("\n", "").strip(",").split(",")] for part in (3, 4)]) * scale for each in found}
    assert len(ears) == 153
    return ears


def towards(angle, height):  # Ahead, left, up.
    angle, height = np.radians(angle), np.radians(height)
    return np.stack([np.cos(height) * np.cos(angle), np.cos(height) * np.sin(angle), np.sin(height)], -1)


def arrival(side):
    """Samples from the middle of a round head to an ear, as EarMap::arrival in room_sound.h."""
    angle = np.arccos(np.clip(side, -1, 1))
    return np.where(angle < np.pi / 2, -.0825 / 343 * RATE * side, .095 / 343 * RATE * (angle - np.pi / 2))


def smooth(level, octaves):
    low = np.searchsorted(PITCH, PITCH * 2 ** (-octaves / 2))
    high = np.maximum(np.searchsorted(PITCH, PITCH * 2 ** (octaves / 2), side="right"), low + 1)
    total = np.concatenate([[0], np.cumsum(level)])
    return (total[high] - total[low]) / (high - low)


def shares(grid):
    """How much of the whole sphere is nearest to each direction; the grid is one half of it."""
    points = np.random.default_rng(1).normal(size=(60000, 3))
    points /= np.linalg.norm(points, axis=1)[:, None]
    points[:, 1] = abs(points[:, 1])
    return np.bincount((points @ grid.T).argmax(1), minlength=len(grid)) / len(points)


def head_size(responses, places, heights):
    """Against the round head above, from the time between the ears below 3 kHz."""
    spectra = np.fft.rfft(responses, 8192) * np.clip((3000 - np.fft.rfftfreq(8192, 1 / RATE)) / 1000, 0, 1)
    match = np.fft.fftshift(np.fft.irfft(spectra[:, 1] * np.conj(spectra[:, 0]), 8192 * 8), axes=1)
    between = (match[:, 8192 * 4 - 800:8192 * 4 + 801].argmax(1) - 800) / 8
    side = places[:, 1]
    round_head = arrival(-side) - arrival(side)
    used = (abs(heights) < 40) & (abs(side) > .25)
    return float((between[used] * round_head[used]).sum() / (round_head[used] ** 2).sum())


def person(path, ear, grid):
    """Decibels at the near and the far ear for every direction of the grid, and the size of the head."""
    with h5py.File(path, "r") as file:
        licence = file.attrs["License"]
        licence = licence.decode() if isinstance(licence, bytes) else str(licence)
        assert "Apache License, Version 2.0" in licence, f"{path.name}: {licence[:60]}"
        responses, places = file["Data.IR"][:].astype(float), file["SourcePosition"][:]
        assert file["Data.SamplingRate"][0] == RATE
    at = towards(places[:, 0], places[:, 1])
    level = 20 * np.log10(np.maximum(abs(np.fft.rfft(responses[:, ear], SIZE)), 1e-4))
    corners = ConvexHull(at).simplices
    inverse = np.linalg.inv(np.transpose(at[corners], (0, 2, 1)))
    heard = [[], []]
    for place in grid:
        for far, side in enumerate((1, -1) if ear == 0 else (-1, 1)):
            weights = np.einsum("tij,j->ti", inverse, place * [1, side, 1])
            best = weights.min(1).argmax()
            weight = np.clip(weights[best], 0, None)
            heard[far].append(weight / weight.sum() @ level[corners[best]])
    return np.array(heard), head_size(responses, at, places[:, 1])


def shortest(level):
    """The response with these decibels that is over soonest."""
    cepstrum = np.fft.irfft(level * np.log(10) / 20, SIZE)
    cepstrum[..., 1:SIZE // 2] *= 2
    cepstrum[..., SIZE // 2 + 1:] = 0
    taps = np.fft.irfft(np.exp(np.fft.rfft(cepstrum)), SIZE)[..., :TAPS]
    taps[..., -16:] *= .5 + .5 * np.cos(np.pi * np.arange(16) / 16)
    return taps


def level(taps):
    return 20 * np.log10(np.maximum(abs(np.fft.rfft(taps, SIZE)), 1e-5))


class Ordinary:
    """What the others are matched to. Levels are by near and far ear, direction and pitch."""

    def __init__(self):
        ears = ordinary()
        self.heights, self.angles = np.array(list(ears), float).T
        self.grid = towards(self.angles, self.heights)
        self.weight = shares(self.grid)
        self.levels = level(np.array(list(ears.values()))).transpose(1, 0, 2)
        self.tone = self.together(self.levels)

    def together(self, levels):
        return smooth(10 * np.log10(np.einsum("d,edb->b", self.weight, 10 ** (levels / 10)) / 2), 1 / 3)

    def matched(self, path, ear):
        heard, size = person(path, ear, self.grid)
        own = np.clip(np.log2(np.maximum(PITCH, 1) / 200) / 2, 0, 1)
        own = own * own * (3 - 2 * own)
        for _ in range(2):  # The second time for what the first one left below 800 Hz.
            tone = np.interp(PITCH, [0, 14000, 17000], [1, 1, 0]) * np.clip(self.tone - self.together(heard), -9, 9)
            heard = self.levels * (1 - own) + (heard + tone) * own
        return heard, size


def main():
    source, usual = Path(sys.argv[1]), Ordinary()
    lines = ["#pragma once", "// Generated by tools/media/build_people_ears.py. Do not edit.",
             "// SADIE II database, University of York. Apache License 2.0, see third_party/player-licenses/resonance-audio-ears.txt.",
             '#include "surround_ears.h"', "", "namespace quest::audio {", f"constexpr int kPersonTaps = {TAPS};",
             "// The size of a round head with the same arrival times, and the near and the far ear for every direction of",
             "// kEarResponses, without those times.",
             "struct PersonEars { float size, scale; int16_t taps[std::size(kEarResponses)][2][kPersonTaps]; };",
             "inline constexpr PersonEars kPersonEars[] = {"]
    for name, ear in EARS:
        heard, size = usual.matched(source / FILE.format(name), ear)
        taps = shortest(heard).transpose(1, 0, 2)
        scale = abs(taps).max() / 32767
        whole = np.round(taps / scale).astype(int)
        lines.append(f"{{{size:.4f}f, {scale:.10g}f, {{ // {name}, {'right' if ear else 'left'} ear")
        for near, far in whole:
            lines.append("{{" + ",".join(map(str, near)) + "},")
            lines.append("{" + ",".join(map(str, far)) + "}},")
        lines.append("}},")
        left = level(whole * scale).transpose(1, 0, 2)
        used = (PITCH > 90) & (PITCH < 14000)
        print(f"{name} ear {ear}: head {size:.3f}, all directions together {abs(usual.together(left) - usual.tone)[used].max():.2f} dB off the ordinary tone at most")
    lines += ["};", "} // namespace quest::audio", ""]
    text = "\n".join(lines)
    target = ROOT / "native/mpv/surround_ears_people.h"
    if "--check" in sys.argv:
        assert target.read_text(encoding="utf-8") == text, "surround_ears_people.h is not what this makes"
    else:
        target.write_text(text, encoding="utf-8", newline="\n")
    print(target.name, len(text), "characters,", len(EARS) * len(usual.grid) * 2 * TAPS * 2, "bytes in the player")


if __name__ == "__main__":
    main()
