"""A stereo film on 5.1 and 7.1 outputs: only the front pair plays it, and the captions hear it once.

usage: python -B tools/pcvr/test_surround.py STAGE [ENGINE]
No sound card is touched: the engine's movie writer stands in for one. With more than two loudspeakers that writer
spoils the memory of any project, ours or an empty one, and the engine falls over at the end or before (12-25: six of
six runs of an empty project, none in stereo). So a run that ended early is repeated. Playing never uses the writer.
"""
import array
import cmath
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import wave

from isolation import ROOT, safe


def tone(samples, frequency, rate):
    total = sum(v * cmath.exp(2j * cmath.pi * frequency * i / rate) for i, v in enumerate(samples))
    return 2 * abs(total) / len(samples) / 32768


def main(stage, engine):
    project = safe(stage / "app/godot")
    settings = safe(project / "override.cfg")
    if settings.exists():
        raise ValueError("Unexpected override.cfg in the test stage")
    with tempfile.TemporaryDirectory(dir=safe(ROOT / "build/pcvr")) as folder:
        folder = Path(folder)
        clip = folder / "stereo.mkv"
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=320x240:r=30:d=8", "-f", "lavfi", "-i", "sine=500:d=8",
                        "-f", "lavfi", "-i", "sine=700:d=8", "-filter_complex", "[1][2]join=inputs=2:channel_layout=stereo[a]",
                        "-map", "0:v", "-map", "[a]", "-c:v", "libx264", "-c:a", "aac", str(clip)], check=True)
        env = dict(os.environ, APPDATA=str(folder / "roaming"), LOCALAPPDATA=str(folder / "local"))
        for name in ("roaming", "local"):
            (folder / name).mkdir()
        for mode, channels in ((2, 6), (3, 8)):
            film, sound = folder / f"{channels}.avi", folder / f"{channels}.wav"
            for attempt in range(6):
                settings.write_text(f"[editor]\nmovie_writer/speaker_mode={mode}\nmovie_writer/mix_rate=48000\n")
                try:
                    run = subprocess.run([engine, "--path", str(project), "--xr-mode", "off", "--position", "-2400,-1200", "--write-movie", str(film),
                                          "--fixed-fps", "30", "--script", "res://pcvr_tests/surround_probe.gd", "--", str(clip)],
                                         env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
                finally:
                    settings.unlink()
                text = run.stdout.decode("utf8", "replace")
                told = re.search(r"PCVR_SURROUND speakers=(\d) seconds=([\d.]+) peak=\(([\d.]+), ([\d.]+)\)", text)
                # The exit code says nothing, see above. A run that came to its end is judged; so is a fault without a crash.
                if told or run.returncode == 0 or "SCRIPT ERROR" in text: break
                print("PCVR_SURROUND the movie writer fell over, again")
            assert told and "ERROR" not in text, text[:3000]
            subprocess.run(["ffmpeg", "-v", "error", "-i", str(film), "-vn", "-acodec", "pcm_s16le", str(sound)], check=True)
            with wave.open(str(sound)) as w:
                rate = w.getframerate()
                assert w.getnchannels() == channels
                w.setpos(int(rate * 3.5))
                samples = array.array("h", w.readframes(rate // 5))
            heard = [(tone(samples[c::channels], 500, rate), tone(samples[c::channels], 700, rate)) for c in range(channels)]
            print("PCVR_SURROUND", channels, told[0], [tuple(round(v, 3) for v in pair) for pair in heard])
            assert heard[0][0] > .02 and heard[0][1] < .004 and heard[1][1] > .02 and heard[1][0] < .004, heard
            assert abs(heard[0][0] - heard[1][1]) < .005 and all(max(pair) < .001 for pair in heard[2:]), heard
            assert int(told[1]) == mode and 1.8 < float(told[2]) < 2.2 and float(told[3]) > .02 and float(told[4]) > .02, told[0]
    print("PCVR_SURROUND_OK")


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve(), sys.argv[2] if len(sys.argv) > 2 else "godot_console.exe")
