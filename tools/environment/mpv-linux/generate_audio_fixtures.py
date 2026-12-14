"""Generate comparison files using FFmpeg with libopus."""
import subprocess
from pathlib import Path


OUT = Path(__file__).resolve().parents[3] / "build" / "multichannel"


def fixture(name, layout, tones, *encoder, duration=1):
    signals = "|".join(f"{gain}*sin(2*PI*{hz}*t)" if gain else "0" for gain, hz in tones)
    src = f"aevalsrc={signals}:c={layout}:s=48000:d={duration}"
    subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-f", "lavfi",
                    "-i", src, "-c:a", *encoder, "-fflags", "+bitexact", str(OUT / name)],
                   check=True)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    front = [(0.03, 310), (0.04, 510), (0.05, 610), (0.06, 70)]
    rear = [(0.07, 710), (0.08, 810)]
    side = [(0.09, 910), (0.10, 1010)]
    fixture("native71.wav", "7.1", front + rear + side, "pcm_s24le")
    fixture("custom71.mov", "FL+FR+FC+LFE+SL+SR+BL+BR", front + side + rear, "pcm_s24le")
    four = [(0.3, 200), (0.2, 300), (0.1, 400), (0.05, 500)]
    fixture("quad.opus", "quad", four, "libopus", "-mapping_family", "1")
    fixture("ambi.opus", "ambisonic 1", four, "libopus", "-mapping_family", "2")
    fixture("ambi_plus2.opus", "ambisonic 1+stereo", four + [(0.16, 550), (0.18, 600)],
            "libopus", "-mapping_family", "2")
    # Identical, in-phase speaker signals exercise the peak margin, with silent LFE.
    stress = [(0.65, 440)] * 8
    stress[3] = (0, 0)
    fixture("stress.wav", "7.1", stress, "pcm_s24le")
