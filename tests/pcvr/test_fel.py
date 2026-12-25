"""Compare one picture of a Dolby Vision Profile 7 film with the two layers put together here by the book.

python -B tests/pcvr/test_fel.py <stage or package's project> <file> [seconds] [other places to seek to ...]

ETSI GS CCM 001, 5.4 and annex B.3, in NumPy, from what ffmpeg decodes of either layer and ffprobe says
of the picture's RPU. There is no free Profile 7 clip to keep in the repository, so the file is the
caller's. It is only read. The file may have both layers in one track, or one each.
"""
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image

stage, film = Path(sys.argv[1]).resolve(), sys.argv[2]
seconds = float(sys.argv[3]) if len(sys.argv) > 3 else 85.1
work = stage / "logs/fel"
work.mkdir(parents=True, exist_ok=True)


def tool(*args, **more):
    made = subprocess.run([str(a) for a in args], capture_output=True, **more)
    if made.returncode:
        sys.exit(made.stderr.decode("utf-8", "replace")[-600:])
    return made.stdout


tracks = [s for s in json.loads(tool("ffprobe", "-v", "error", "-show_streams", "-of", "json", film))["streams"]
          if s["codec_name"] == "hevc"]
first = max(tracks, key=lambda s: (s["width"], -s["index"]))
second = next((s for s in tracks if s is not first), None)
start = float(first.get("start_time", 0))


def frames(track):
    # Frames near the place, in the order of display.
    read = tool("ffprobe", "-v", "error", "-select_streams", track["index"], "-read_intervals", f"{seconds + start - 2:.3f}%+4",
                "-show_frames", "-of", "json", film)
    return [f for f in json.loads(read)["frames"] if "pts_time" in f]


near = frames(first)
at = max(i for i, f in enumerate(near) if float(f["pts_time"]) - start <= seconds + 0.0005)
picture = near[at]
pts = float(picture["pts_time"]) - start


def order(track):
    # The packets' times as the file has them.
    read = tool("ffprobe", "-v", "error", "-select_streams", track["index"], "-show_entries", "packet=pts_time", "-of", "csv=p=0", film)
    return [float(p) for p in read.decode().replace(",", " ").split() if p != "N/A"]


def rpu(frame):
    return next((s for s in frame.get("side_data_list", []) if s["side_data_type"] == "Dolby Vision Metadata"), None)


def planes(data, w, h):
    y = np.frombuffer(data, "<u2", w * h).reshape(h, w)
    c = np.frombuffer(data, "<u2", w * h // 2, w * h * 2).reshape(2, h // 2, w // 2)
    return y.astype(np.int64), c.astype(np.int64)


def picture_of(source, inputs, pick, w, h):
    raw = tool("ffmpeg", "-nostdin", "-v", "error", *inputs, "-i", source, "-map", "0:v:0" if source != film else f"0:{first['index']}",
               "-vf", pick, "-frames:v", "1", "-pix_fmt", "yuv420p10le", "-f", "rawvideo", "-")
    return planes(raw, w, h)


W, H = first["width"], first["height"]
base_y, base_c = picture_of(film, ["-ss", f"{max(0, pts - 3):.3f}", "-copyts"], f"select=gte(t\\,{pts + start - 0.002:.4f})", W, H)

# The second layer as a film of its own, from a few seconds before the picture.
if second is None:
    whole = tool("ffmpeg", "-nostdin", "-v", "error", "-i", film, "-map", f"0:{first['index']}", "-c", "copy",
                 "-bsf:v", "hevc_mp4toannexb", "-f", "hevc", "-")
    stamps = order(first)
    starts = [m.start() for m in re.finditer(b"\0\0\1", whole)] + [len(whole)]
    out = bytearray()
    for a, b in zip(starts, starts[1:]):
        if whole[a + 3] >> 1 == 63:
            out += b"\0\0\0\1" + whole[a + 5:b].rstrip(b"\0")
    index = sorted(stamps).index(min(stamps, key=lambda t: abs(t - start - pts)))
else:
    out = tool("ffmpeg", "-nostdin", "-v", "error", "-i", film, "-map", f"0:{second['index']}", "-c", "copy", "-bsf:v",
               "hevc_mp4toannexb", "-f", "hevc", "-")
    stamps = order(second)
    index = sorted(stamps).index(min(stamps, key=lambda t: abs(t - start - pts)))
# Pictures that refer to something before the film's first key picture never come out of a decoder.
pictures = [m.group(1)[0] >> 1 for m in re.finditer(rb"\x00\x00\x01([\x00-\x3f]).[\x80-\xff]", bytes(out[:64 << 20]), re.S)]
lost = 0
while pictures[1 + lost] in (8, 9):
    lost += 1
index -= lost
(work / "second.hevc").write_bytes(out)
size = json.loads(tool("ffprobe", "-v", "error", "-f", "hevc", "-show_streams", "-of", "json", work / "second.hevc"))["streams"][0]
w, h = size["width"], size["height"]
el_y, el_c = picture_of(work / "second.hevc", ["-f", "hevc"], f"select=eq(n\\,{index})", w, h)

says = rpu(picture)
if says is None:
    # The RPU of the packet that lies beside the picture's own. The order of display is another matter:
    # the second layer alone may have B pictures.
    packets = order(first)
    place = packets.index(min(packets, key=lambda t: abs(t - start - pts)))
    says = rpu(min(frames(second), key=lambda f: abs(float(f["pts_time"]) - stamps[place])))
unit, levels, up = 2.0 ** -int(says["coef_log2_denom"]), 1 << int(says["vdr_bit_depth"]), w * 2 == W


def numbers(text):
    out = []
    for part in str(text).split():
        a, _, b = part.partition("/")
        out.append(float(a) / float(b or 1))
    return out


def shaped(c, sig):
    part = says["components"][c]
    pivots = [p / 1024 for p in numbers(part["pivots"])]
    sig = [np.clip(s, numbers(says["components"][i]["pivots"])[0] / 1024, numbers(says["components"][i]["pivots"])[-1] / 1024) if s is not None else None
           for i, s in enumerate(sig)]
    s, result = sig[c], np.zeros_like(sig[c])
    which = np.clip(np.searchsorted(pivots, s, "right") - 1, 0, len(part["pieces"]) - 1)
    for i, piece in enumerate(part["pieces"]):
        here = which == i
        if not here.any():
            continue
        if piece["mapping_idc_name"] == "polynomial":
            k = [v * unit for v in numbers(piece["poly_coef"])] + [0, 0]
            result[here] = (k[0] + k[1] * s[here] + k[2] * s[here] ** 2)
        else:
            k, a, b, d = np.array(numbers(piece["mmr_coef"])) * unit, sig[0][here], sig[1][here], sig[2][here]
            value = np.full(a.shape, numbers(piece["mmr_constant"])[0] * unit)
            terms = [a, b, d, a * b, a * d, b * d, a * b * d]
            for order in range(int(piece["mmr_order"])):
                for j, term in enumerate(terms):
                    value += k[order * 7 + j] * term ** (order + 1)
            result[here] = value
    return np.clip(np.floor(result * 65536), 0, 65535) / 65536


def whole_value(c, value, residual):
    part = says["components"][c]
    if int(says["disable_residual_flag"]) or "nlq_offset" not in part:
        extra = 0
    else:
        q = residual - int(part["nlq_offset"])
        extra = np.sign(q) * ((np.abs(q) - 0.5) * int(part["linear_deadzone_slope"]) + int(part["linear_deadzone_threshold"])) * unit
        limit = int(part["vdr_in_max"]) * unit
        extra = np.clip(extra, -limit, limit)
    return np.clip(np.floor((value + extra) * levels + 0.5), 0, levels - 1) / levels


def taller(p, taps):
    # Rows between two of the smaller picture's. An even row leans towards the one above.
    rows = np.arange(p.shape[0] * 2)
    y, s = rows >> 1, np.where(rows & 1, -1, 1)
    value = sum(k * p[np.clip(y + n * s, 0, p.shape[0] - 1)] for n, k in taps.items())
    return np.clip(np.floor(value / sum(taps.values()) + 0.5), 0, 1023)


def wider(p):
    at = lambda n: p[:, np.clip(np.arange(p.shape[1]) + n, 0, p.shape[1] - 1)]
    between = 22 * (at(-3) + at(4)) + 94 * (at(-2) + at(3)) - 524 * (at(-1) + at(2)) + 2456 * (at(0) + at(1))
    out = np.empty((p.shape[0], p.shape[1] * 2))
    out[:, ::2], out[:, 1::2] = p, np.clip(np.floor(between / 4096 + 0.5), 0, 1023)
    return out


if up:
    el_y = wider(taller(el_y, {-2: -3, -1: 29, 0: 111, 1: -9}))
    el_c = [wider(taller(p, {0: 3, -1: 1})) for p in el_c]
luma = whole_value(0, shaped(0, [base_y / 1024, None, None]), el_y)
column = lambda n: base_y[:, np.clip(np.arange(0, W, 2) + n, 0, W - 1)]
rows = np.floor((column(-1) + 2 * column(0) + column(1) + 2) / 4)
small = np.floor((rows[::2] + rows[1::2] + 1) / 2) / 1024
sig = [small, base_c[0] / 1024, base_c[1] / 1024]
colour = [whole_value(c, shaped(c, sig), el_c[c - 1]) for c in (1, 2)]


def spread(p):
    # Chroma lies on the even columns, and on the even rows (top left) or between two.
    down = 0.0 if picture.get("chroma_location") == "topleft" else -0.25
    def along(p, count, shift):
        x = np.clip(np.arange(count) / 2 + shift, 0, p.shape[0] - 1)
        low = np.floor(x).astype(int)
        part = (x - low).reshape(-1, *[1] * (p.ndim - 1))
        return p[low] * (1 - part) + p[np.minimum(low + 1, p.shape[0] - 1)] * part
    return along(along(p, H, down).T, W, 0.0).T


ycc = np.stack([luma, spread(colour[0]), spread(colour[1])], -1) - numbers(says["ycc_to_rgb_offset"])
m1, m2, c1, c2, c3 = 2610 / 16384, 2523 / 32, 3424 / 4096, 2413 / 128, 2392 / 128
lms = np.maximum(ycc @ np.array(numbers(says["ycc_to_rgb_matrix"])).reshape(3, 3).T, 0) ** (1 / m2)
lms = np.maximum(np.maximum(lms - c1, 0) / (c2 - c3 * lms), 0) ** (1 / m1)
to_rgb = np.array([[3.06441879, -2.16597676, 0.10155818], [-0.65612108, 1.78554118, -0.12943749], [0.01736321, -0.04725154, 1.03004253]])
rgb = np.maximum(lms @ (to_rgb @ np.array(numbers(says["rgb_to_lms_matrix"])).reshape(3, 3)).T, 0) ** m1
expected = np.minimum(((c1 + c2 * rgb) / (1 + c3 * rgb)) ** m2 * 255, 255)

shutil.copy(Path(__file__).with_suffix(".gd"), stage / "app/godot/pcvr_tests/test_fel.gd")
runner = Path(__file__).resolve().parents[2] / "build/pcvr/devtools/run.py"
ours, log = work / "ours.png", stage / "logs/fel.log"
ours.unlink(missing_ok=True)
subprocess.run([sys.executable, str(runner), "test_fel", "fel", "--", film, f"{pts + 0.001:.3f}", str(ours), "48", *sys.argv[4:]], cwd=stage,
               env=dict(os.environ, STAGE=str(stage), LIMIT="90"), stdout=subprocess.DEVNULL)
said = [line for line in log.read_text(encoding="utf-8", errors="replace").splitlines() if "PCVR_" in line or "Dolby Vision without" in line]
print("\n".join(line[:260] for line in said))
kept = json.loads(next(line for line in said if "PCVR_FEL_PICTURE" in line).split(" ", 1)[1])
shown = np.asarray(Image.open(ours).convert("RGB")).astype(float)
off = np.abs(shown - expected)
Image.fromarray((expected + 0.5).astype(np.uint8)).save(work / "expected.png")
ok = kept["fel"] and abs(kept["pts"] - pts * 1000) < 2 and off.mean() < 0.6 and np.percentile(off, 99.99) < 3
print(f"PCVR_FEL_{'OK' if ok else 'FAILED'} at {pts:.3f} s: mean {off.mean():.3f}, 99.99% within {np.percentile(off, 99.99):.2f}, worst {off.max():.1f}")
sys.exit(not ok)
