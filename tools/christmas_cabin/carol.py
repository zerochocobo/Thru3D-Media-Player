"""Bake the Christmas cabin's instrumental 'Silent Night', in B flat, for a quiet room.

Melody by Franz Xaver Gruber (1818). The accompaniment, voicings, performance,
instrument synthesis and recording are original to this scene. No samples are used.
Like tools/thru3d_film/score.py, note releases and room reflections wrap onto the
beginning of the next pass. Requires NumPy, SciPy and FFmpeg with libvorbis.
"""

import json
import math
from pathlib import Path
import re
import subprocess

import numpy as np
from scipy import signal
from scipy.io import wavfile


ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / "build/christmas_cabin/carol"
OUT = ROOT / "app/godot/environments/christmas_cabin/carol.ogg"
RATE = 44100
TAU = 2 * np.pi
TARGET_LUFS = -24.0
# Two gentle pulses per measure. Cadences get a little extra time to breathe.
BAR_SECONDS = (
    4.32,
    4.70,
    4.83,
    4.65,
    4.88,
    4.56,
    4.79,
    4.58,
    4.87,
    4.72,
    4.90,
    4.74,
    5.36,
    4.54,
    4.70,
    5.15,
)
BAR_START = np.r_[0.0, np.cumsum(BAR_SECONDS)]
FRAMES = round(BAR_START[-1] * RATE)

# The twelve bars of the hymn. Durations are in sixths of one measure.
OPENING = [(65, 1.5), (67, 0.5), (65, 1.0), (62, 3.0)]
ANSWER = [(67, 2.0), (67, 1.0), (70, 1.5), (69, 0.5), (67, 1.0)]
MELODY = [
    OPENING,
    OPENING,
    [(72, 2.0), (72, 1.0), (69, 3.0)],
    [(70, 2.0), (70, 1.0), (65, 3.0)],
    ANSWER,
    OPENING,
    ANSWER,
    OPENING,
    [(72, 2.0), (72, 1.0), (75, 1.5), (72, 0.5), (69, 1.0)],
    [(70, 3.0), (74, 3.0)],
    [(70, 1.5), (65, 0.5), (62, 1.0), (65, 1.5), (63, 0.5), (60, 1.0)],
    [(58, 6.0)],
]

# Bass, two sustained middle voices and a colour note for the keyboard.
CHORDS = {
    "Bb": (46, 53, 62, 65),
    "Bb6": (46, 55, 62, 65),
    "Bb/D": (50, 53, 58, 65),
    "Eb": (51, 55, 58, 63),
    "Eb/G": (43, 55, 58, 63),
    "Gm": (43, 53, 58, 62),
    "Cm": (48, 55, 58, 63),
    "F": (41, 53, 57, 60),
    "F/A": (45, 53, 60, 65),
    "F7": (41, 51, 57, 63),
    "Fsus": (41, 53, 58, 60),
    "Bb/F": (41, 53, 58, 62),
}
PROGRESSION = [
    ("Bb6", "F/A"),
    ("Bb", "Bb/D"),
    ("Bb6", "Gm"),
    ("F/A", "F7"),
    ("Bb", "Bb/D"),
    ("Eb", "Eb/G"),
    ("Bb/D", "Gm"),
    ("Eb", "Cm"),
    ("Bb/F", "Bb/D"),
    ("F/A", "F7"),
    ("Bb", "Gm"),
    ("Bb/F", "F7"),
    ("Bb", "Bb6"),
    ("Eb/G", "Gm"),
    ("Cm", "Fsus"),
    ("Bb", "Bb6"),
]


def clock(duration):
    return np.arange(round(duration * RATE), dtype=np.float64) / RATE


def hz(key):
    return 440 * 2 ** ((key - 69) / 12)


def soft_edge(t, attack, release):
    rise = 0.5 - 0.5 * np.cos(np.pi * np.minimum(1, t / attack))
    fall = 0.5 - 0.5 * np.cos(np.pi * np.minimum(1, (len(t) / RATE - t) / release))
    return rise * fall


def piano(key, hold, velocity):
    """A sustained tine and its slightly mistuned resonator under a felt attack."""
    t = clock(hold + 1.10)
    p = TAU * hz(key) * t
    strike = (0.24 + 0.48 * velocity) * np.exp(-t * 8.3)
    detune = 1.0 + 0.00095 + 0.00065 * math.sin(key * 1.37)
    slow = 0.74 * np.sin(p + strike * np.sin(2.006 * p)) + 0.26 * np.sin(detune * p + 0.13)
    slow += 0.24 * np.sin(2.0018 * p + 0.22) * np.exp(-t * 0.83)
    slow += 0.16 * np.sin(3.006 * p + 0.81) * np.exp(-t * 1.71)
    slow += 0.048 * np.sin(5.014 * p + 0.38) * np.exp(-t * 3.7)
    y = slow * np.exp(-t * (0.70 + 0.008 * (key - 58))) * (0.97 + 0.03 * np.cos(t * TAU * 1.5 + key))
    y *= np.exp(-np.maximum(0, t - hold) * 4.2)
    return y * soft_edge(t, 0.016 + 0.009 * (1 - velocity), 0.14)


def celesta(key):
    t = clock(2.55)
    p = TAU * hz(key) * t
    # The wood case and soft mallet tame the bell partials above the fundamental.
    y = np.sin(p) * np.exp(-t * 1.85)
    y += 0.19 * np.sin(2.003 * p + 0.12) * np.exp(-2.45 * t)
    y += 0.105 * np.sin(3.94 * p + 0.26) * np.exp(-4.12 * t)
    return y * soft_edge(t, 0.014, 0.19)


def bowed(key, duration, voice):
    """Two quiet players with independent bow speed and pitch variation."""
    t = clock(duration + 0.49)
    f = hz(key)
    sound = np.zeros_like(t)
    for player, detune in enumerate((-0.0013, 0.0015)):
        seed = key * 0.41 + voice * 0.67 + 1.87 * player
        # Vibrato enters gradually, after the contact between bow and string.
        drift = 0.49 * np.sin(t * TAU * (0.39 + player * 0.08) + seed)
        vibrato = 0.13 * np.minimum(t / 0.65, 1) * np.sin(t * TAU * (4.45 + 0.23 * player) + seed)
        p = TAU * f * (1 + detune) * t + (f / 300) * (drift + vibrato)
        voice_tone = np.zeros_like(t)
        for harmonic, weight in enumerate((1.0, 0.46, 0.30, 0.15, 0.092, 0.049, 0.024), 1):
            voice_tone += weight * np.sin(p * harmonic + 0.32 * harmonic * harmonic)
        sound += voice_tone * (0.48 + 0.045 * np.cos(t * TAU * (0.54 + 0.08 * player) + seed))
    return sound * soft_edge(t, 0.31 + 0.07 * voice, 0.49)


def render():
    mix = np.zeros((FRAMES, 2), np.float32)
    rng = np.random.default_rng(18181224)

    def put(seconds, sound, gain, pan):
        theta = (pan + 1) * np.pi / 4
        stereo = (sound[:, None] * gain * np.array([np.cos(theta), np.sin(theta)])).astype(np.float32)
        start = round(RATE * seconds) % FRAMES
        n = min(len(stereo), FRAMES - start)
        mix[start : start + n] += stereo[:n]
        if n < len(stereo):
            mix[: len(stereo) - n] += stereo[n:]

    for bar, phrase in enumerate(MELODY, 1):
        assert sum(d for _, d in phrase) == 6.0
        beat = BAR_SECONDS[bar] / 6
        pos = 0.0
        for i, (key, length) in enumerate(phrase):
            at = BAR_START[bar] + pos * beat + 0.022 + rng.uniform(-0.009, 0.009)
            velocity = 0.91 - 0.10 * i / len(phrase) + 0.045 * np.sin(bar * 0.7)
            hold = max(0.16, length * beat * (0.92 if i == len(phrase) - 1 else 0.85))
            put(at, piano(key, hold, velocity), 0.43 * velocity, -0.035)
            if i == 0 and bar in (2, 4, 6, 8, 10, 12):
                put(at + 0.037, celesta(key + 12), 0.042, 0.33)
            pos += length

    chords = [CHORDS[c] for measure in PROGRESSION for c in measure]
    halves = np.sort(np.r_[BAR_START[:-1], BAR_START[:-1] + np.array(BAR_SECONDS) / 2, BAR_START[-1]])
    for j, (bass, middle, upper, colour) in enumerate(chords):
        bar, second = divmod(j, 2)
        half = halves[j + 1] - halves[j]
        at = halves[j] + 0.034
        put(at, piano(bass, half * 0.82, 0.58), 0.205 if not second else 0.153, -0.24)
        # The second hand answers phrases with broken chords instead of shadowing the tune.
        notes = (middle, upper) if not second else (upper, middle)
        if bar in (0, 13, 14, 15):
            notes = (middle, colour)
        for k, key in enumerate(notes):
            if bar == 15 and second and k == 1:
                continue
            delay = (0.31 if k == 0 else 0.68) * half + rng.uniform(-0.022, 0.022)
            put(
                at + delay,
                piano(key, half * (0.73 - 0.22 * k), 0.60),
                0.108 if k == 0 else 0.082,
                -0.34 + 0.18 * k,
            )
    for voice, field in enumerate((1, 2)):
        j = 0
        while j < len(chords):
            stop = j + 1
            while stop < len(chords) and chords[stop][field] == chords[j][field]:
                stop += 1
            duration = halves[stop] - halves[j]
            put(
                halves[j] + 0.009,
                bowed(chords[j][field], duration, voice),
                0.058 if voice == 0 else 0.045,
                -0.37 if voice == 0 else 0.39,
            )
            j = stop

    # A short answering phrase belongs to the intro and coda, leaving the tune exposed.
    for bar, pulse, key, gain in [
        (0, 2.2, 62, 0.095),
        (0, 3.55, 60, 0.085),
        (0, 5.07, 57, 0.074),
        (13, 0.1, 63, 0.19),
        (13, 2.25, 62, 0.12),
        (13, 4.1, 58, 0.14),
        (14, 0.2, 60, 0.17),
        (14, 2.5, 63, 0.14),
        (14, 4.1, 65, 0.12),
        (15, 0.1, 62, 0.18),
        (15, 2.0, 58, 0.14),
    ]:
        at = BAR_START[bar] + BAR_SECONDS[bar] * pulse / 6
        put(at, piano(key, 1.18, 0.65), gain, 0.07)
        if (bar, pulse) in [(0, 2.2), (13, 0.1), (14, 4.1), (15, 0.1)]:
            put(at + 0.025, celesta(key + 12), gain * 0.32, 0.37)

    # A wooden room's short, dark early reflections and tail wrap over the downbeat.
    dry = mix.copy()
    for channel in range(2):
        t = clock(1.60)
        ir = signal.sosfilt(
            signal.butter(2, [140, 3800], btype="bandpass", fs=RATE, output="sos"),
            rng.standard_normal(len(t)),
        ) * np.exp(-t * 5.6)
        ir *= 0.105 / np.linalg.norm(ir)
        for offset, gain in ((0.028, 0.11), (0.042, 0.074), (0.068, -0.058), (0.093, 0.032)):
            ir[round((offset + 0.003 * channel) * RATE)] += gain
        reflected = signal.oaconvolve(
            0.76 * dry[:, channel] + 0.24 * dry[:, 1 - channel], ir.astype(np.float32)
        )
        mix[:, channel] += reflected[:FRAMES]
        mix[: len(reflected) - FRAMES, channel] += reflected[FRAMES:]
    filt = signal.butter(2, [42, 5800], btype="bandpass", fs=RATE, output="sos")
    mix = signal.sosfilt(filt, np.concatenate([mix[-RATE:], mix]), axis=0)[RATE:]
    # The cadence is already quiet. A millisecond of taper prevents codec-edge ticks.
    edge = np.sin(np.linspace(0, np.pi / 2, round(0.0025 * RATE))) ** 2
    mix[: len(edge)] *= edge[:, None]
    mix[-len(edge) :] *= edge[::-1, None]
    return mix.astype(np.float32)


def levels(path):
    cmd = [
        "ffmpeg",
        "-hide_banner",
        "-nostdin",
        "-i",
        str(path),
        "-af",
        f"loudnorm=I={TARGET_LUFS}:TP=-3:LRA=12:print_format=json",
        "-f",
        "null",
        "-",
    ]
    result = subprocess.run(cmd, capture_output=True, encoding="utf-8", errors="replace", check=True)
    return json.loads(re.search(r'\{\s*"input_i".*?\}', result.stderr, re.S).group())


def main():
    WORK.mkdir(parents=True, exist_ok=True)
    master = WORK / "carol.wav"
    wavfile.write(master, RATE, render())
    stats = levels(master)
    gain = min(TARGET_LUFS - float(stats["input_i"]), -3 - float(stats["input_tp"]))
    encoded = WORK / "carol.ogg"
    subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-nostdin",
            "-y",
            "-i",
            str(master),
            "-af",
            f"volume={gain:.3f}dB",
            "-ac",
            "2",
            "-ar",
            str(RATE),
            "-c:a",
            "libvorbis",
            "-q:a",
            "4",
            "-fflags",
            "+bitexact",
            "-map_metadata",
            "-1",
            "-metadata",
            "title=Silent Night - Christmas Cabin",
            "-metadata",
            "composer=Franz Xaver Gruber",
            "-metadata",
            "artist=Thru3D",
            str(encoded),
        ],
        check=True,
    )
    stats = levels(encoded)
    if abs(float(stats["input_i"]) - TARGET_LUFS) > 0.5 or float(stats["input_tp"]) >= -2.0:
        raise RuntimeError(f"Encoded level out of range: {stats}")
    OUT.write_bytes(encoded.read_bytes())
    print(
        f"{FRAMES/RATE:.3f}s stereo / {stats['input_i']} LUFS / {stats['input_tp']} dBTP / {stats['input_lra']} LU / {OUT.stat().st_size} bytes"
    )


if __name__ == "__main__":
    main()
