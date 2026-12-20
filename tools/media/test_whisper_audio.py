"""Exercise the production filter graph on PCM; writes only reproducible build output."""
import argparse
import json
import math
from pathlib import Path
import re
import subprocess
import sys

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RATE = 48000


def graph():
    source = (ROOT / "native/mpv/whisper_audio.h").read_text(encoding="utf-8")
    body = source.split("static const char* graph()", 1)[1].split("static bool valid", 1)[0]
    return "".join(json.loads(s) for s in re.findall(r'"(?:[^"\\]|\\.)*"', body)).split("lavfi=[", 1)[1][:-1]


def process(ffmpeg, chain, pcm, layout="stereo"):
    result = subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-f", "f32le", "-ar", str(RATE),
                             "-ch_layout", layout, "-i", "pipe:0", "-af", chain, "-f", "f32le", "pipe:1"],
                            input=pcm.astype("<f4").tobytes(), capture_output=True, check=True)
    return np.frombuffer(result.stdout, dtype="<f4").reshape(-1, 2)


def rms(pcm):
    return float(np.sqrt(np.mean(np.square(pcm.astype(np.float64)))))


def db_ratio(a, b):
    return 20 * math.log10(max(rms(a), 1e-15) / max(rms(b), 1e-15))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--output", type=Path, default=ROOT / "build/output/system-volume-boost/pcm")
    parser.add_argument("--multichannel", action="store_true", help="Compile and test the project stereo peak guard (requires a C compiler)")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    time = np.arange(RATE * 8) / RATE
    signal = np.zeros_like(time)
    # A low-level harmonic signal, loud action, return to low-level audio, silence.
    quiet = (0.65 * np.sin(2 * np.pi * 230 * time) + 0.35 * np.sin(2 * np.pi * 1430 * time)) * 10 ** (-42 / 20)
    signal[RATE:3 * RATE] = quiet[RATE:3 * RATE]
    loud = 0.9 * np.sin(2 * np.pi * 137 * time)
    signal[3 * RATE:4 * RATE] = loud[3 * RATE:4 * RATE]
    signal[4 * RATE:7 * RATE] = quiet[4 * RATE:7 * RATE]
    signal[3 * RATE] = 0.999  # A sudden transient tests peak limiting.
    source = np.column_stack((signal, signal * 0.37)).astype(np.float32)
    source.tofile(args.output / "source.f32le")
    base = graph()
    report = {"sample_rate": RATE, "frames": len(source), "graph": base, "levels": {}, "checks": 0}

    def check(condition, message):
        report["checks"] += 1
        if not condition:
            raise AssertionError(message)

    # Parallel compression: mix=0.5 then multiply by two, retaining all of
    # the dry signal. File gain > 1 goes before the limiter. AO cuts are
    # tested separately in the C++ command controller.
    def profile(boost, multiple=1):
        return base.replace("mix=0", "mix=0.5" if boost else "mix=0").replace(
            "volume=1:", f"volume={multiple * (2 if boost else 1)}:")

    for enabled in (False, True):
        for multiple in (1, 2, 5):
            name = f"{multiple}x-{'on' if enabled else 'off'}"
            output = process(args.ffmpeg, profile(enabled, multiple), source)
            check(len(output) == len(source), name + ": lookahead compensation preserves frame count")
            check(np.isfinite(output).all(), name + ": finite output")
            gain = db_ratio(output[2*RATE:3*RATE], source[2*RATE:3*RATE])
            expected = 20 * math.log10(multiple * (2 if enabled else 1))
            check(abs(gain - expected) < 0.1, name + ": quiet gain")
            peak = float(np.max(np.abs(output)))
            check(peak <= 0.95001, name + ": sample peak")
            balance_error = float(np.max(np.abs(output[:, 1] - output[:, 0] * 0.37)))
            check(balance_error < 2e-6, name + ": linked stereo")
            check(np.max(np.abs(output[:RATE - 300])) == 0, name + ": silence")
            check(abs(db_ratio(output[6*RATE:7*RATE], source[6*RATE:7*RATE]) - expected) < 0.2,
                  name + ": recovery")
            report["levels"][name] = {"quiet_gain_db": gain, "sample_peak": peak, "stereo_error": balance_error}

    # A near-full-scale click must not make the following syllable much
    # quieter. A slow attack on the parallel branch trips the shared limiter.
    transient = np.sin(2 * np.pi * 137 * time[:2*RATE]) * 10**(-18/20)
    transient[:RATE] = 0
    transient[RATE:RATE+RATE//1000] = .999
    stereo = np.column_stack((transient, transient))
    y = process(args.ffmpeg, profile(True), stereo)
    report["after_click_db"] = {}
    for start, end in [(3, 13), (15, 45), (50, 100)]:
        window = slice(RATE + RATE*start//1000, RATE + RATE*end//1000)
        delta = db_ratio(y[window], stereo[window])
        report["after_click_db"][f"{start}-{end}ms"] = delta
        check(delta > -.6, "limited transient must not suppress following audio")
    check(np.max(np.abs(y)) <= .95001, "transient sample peak")

    commands = []
    for i in range(11):
        t = 1 + i * .015
        wet = 1 - i / 10
        commands += [f"{t} volume volume {1+wet:.8f}", f"{t} acompressor mix {wet/(1+wet):.8f}"]
    sweep = "asetnsamples=n=240:p=0,asendcmd=c='" + ";".join(commands) + "'," + profile(True)
    report["disable_db"] = {}
    for db, expected in [(-42, 6.02), (-24, 3.90), (-18, 2.40), (-6, .83)]:
        tone = np.sin(2 * np.pi * 137 * time[:2*RATE]) * 10**(db/20)
        stereo = np.column_stack((tone, tone))
        y = process(args.ffmpeg, sweep, stereo)
        change = db_ratio(y[67200:91200], y[19200:43200])
        check(abs(change + expected) < .12, f"disable parallel compression at {db} dBFS")
        check(abs(db_ratio(y[67200:91200], stereo[67200:91200])) < .01, "unity after release")
        report["disable_db"][str(db)] = change
    ramp = "asendcmd=c='1 volume volume 5;2 volume volume 1'," + base
    y = process(args.ffmpeg, ramp, source)
    check(abs(db_ratio(y[72000:90000], source[72000:90000]) - 13.98) < .05, "runtime 5x")
    check(abs(db_ratio(y[120000:138000], source[120000:138000])) < .01, "runtime reset")

    if args.multichannel:
        sys.path.insert(0, str(ROOT / "research/multichannel"))
        import mix_compare
        mix_compare.OUT = args.output.resolve()
        guard, digest = mix_compare.build_peak()
        report["guard_sha256"] = digest
        for layout, channels in [("5.1", 6), ("7.1", 8)]:
            pcm = np.tile(loud[:RATE, None], (1, channels))
            pcm[:, 3] = 0  # LFE
            out = process(args.ffmpeg, profile(True, 5) + "," + mix_compare.FILTERS["swr1000"], pcm, layout)
            check(np.max(np.abs(out)) > 1, layout + ": coherent channels stress downmix")
            safe = mix_compare.protect(guard, out)
            check(len(safe) == RATE and np.isfinite(safe).all(), layout + ": frame count")
            peak = float(np.max(np.abs(safe)))
            check(.5 < peak <= .951, layout + ": protected downmix")
            report[layout] = {"peak_before": float(np.max(np.abs(out))), "peak_after": peak}
    report["passed"] = True
    (args.output / "measurements.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
