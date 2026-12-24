"""Deterministic, non-personal inputs for side-by-side desktop and headset tests."""
from pathlib import Path
import argparse
import struct
import numpy as np

OUTPUT = Path(__file__).resolve().parents[2] / "build" / "gaussian" / "fixtures"


def room(path, n=69280):
    """A complete interior, not an estimate of any particular real-world room."""
    # Equal solid angles on the six walls of a box. One wall has a relief panel.
    i = np.arange(n)
    y = (i + .5) * (2. / n) - 1.
    angle = i * (np.pi * (3 - np.sqrt(5)))
    radius = np.sqrt(1 - y*y)
    unit = np.stack([np.sin(angle)*radius, y, np.cos(angle)*radius], axis=1)
    t = (1 / np.max(np.abs(unit) / [1.9, 1.35, 2.25], axis=1))
    panel = (unit[:, 2] > .8) & (abs(y) < .29)
    t[panel] *= .72 + .025*np.cos(angle[panel]*15)
    xyz = unit*t[:, None]
    sigma = .02528 * np.sqrt(69280 / n)
    shape = np.where((i % 25 < 23)[:, None], [sigma]*3, [sigma*.7, sigma*.9, sigma*.5])
    surface = np.argmax(np.abs(unit) / [1.9, 1.35, 2.25], axis=1)
    colors = np.array([[112, 131, 144], [155, 143, 114], [110, 154, 143]])[surface]
    tiles = np.floor(xyz*3).sum(axis=1).astype(int) % 2
    colors = colors + tiles[:, None]*28
    colors[panel] = np.array([212, 132, 92]) - tiles[panel, None]*50
    # Positive Z forward. Match the headerless SPLAT file used by ToolScan.
    data = np.empty((n, 32), np.uint8)
    data[:, :24] = np.concatenate([xyz, shape], axis=1).astype("<f4").view(np.uint8)
    data[:, 24:27] = colors
    data[:, 27:] = [224, 255, 128, 128, 128]
    data.tofile(path)


def double_grid(path, side=768, varied=False):
    """Camera-grid PLY with two differently coloured layers and normal SHARP tables."""
    fields = "x y z f_dc_0 f_dc_1 f_dc_2 opacity scale_0 scale_1 scale_2 rot_0 rot_1 rot_2 rot_3"
    count = 2 * side * side
    header = f"ply\nformat binary_little_endian 1.0\nelement vertex {count}\n"
    header += "".join(f"property float {field}\n" for field in fields.split())
    for field, n, typ in [("extrinsic",16,"float"), ("intrinsic",9,"float"), ("image_size",2,"uint"),
                          ("frame",2,"int"), ("disparity",2,"float")]:
        header += f"element {field} {n}\nproperty {typ} {field}\n"
    header += "end_header\n"
    uv = (np.arange(side, dtype=np.float32) + .5) / side - .5
    width, height, focal = (704, 1024, 860.) if varied else (960, 1280, 800.)
    x, y = np.meshgrid(uv * (width/focal), uv * (height/focal))
    rng = np.random.default_rng(8241)
    subject = ((x/.34)**2 + (y/.59)**2) < 1
    pattern = np.cos(70*x)*np.sin(122*y)
    with path.open("wb") as f:
        f.write(header.encode("ascii"))
        for layer in (0, 1):
            z = 1.7 + .1*np.cos(12*x)*np.sin(7*y)
            if layer == 0:
                z = np.where(subject, .84 + .23*(x*x+y*y) + .02*pattern, z - .04)
            data = np.zeros((side, side, 14), dtype="<f4")
            data[:, :, 0:3] = np.stack([x*z, y*z, z], axis=2)
            data[:, :, 3:6] = np.stack([np.where(subject, .9, -.7) + .2*pattern,
                                        .6*np.sin(y*15), .85*np.cos(x*23)], axis=2)
            data[:, :, 6] = 3.7 if layer == 0 else .6
            data[:, :, 7:10] = np.log((z/side)[:, :, None] * [.84, 1.08, .36])
            data[:, :, 10] = 1.
            if varied:
                # A stress case with nearly overlapping sheets and wide,
                # tilted ellipses clustered in patches. Entirely procedural.
                depth = np.clip((1.5*x)**2 + (1.05*y)**2, 0., 1.)
                z = .53 + .95*depth + 2.8*depth**3 + .014*pattern + layer*.002
                data[:, :, :3] = np.stack([x*z, y*z, z], axis=2)
                knots = [0., .1, .25, .5, .75, .9, .95, .99, 1.]
                rank = (7*x + 3*y + .12*np.sin(35*y) + .06*rng.random(x.shape)) % 1.
                major = np.interp(rank, knots, [.4, .55, .66, .88, 1.8, 3.5, 4.9, 6., 6.2])
                mid = np.interp(rank, knots, [.21, .35, .43, .56, 1.1, 2.5, 3.7, 4.1, 4.2])
                minor = np.interp(rank, knots, [.1, .18, .22, .27, .48, .97, 1.3, 1.9, 2.1])
                angle = np.pi*(np.sin(13*x) + np.cos(9*y)) + .13*rng.normal(size=x.shape)
                data[:, :, 10] = np.cos(angle*.5)
                data[:, :, 13] = np.sin(angle*.5)
                axes = np.stack([major, mid, minor], axis=2)
                data[:, :, 7:10] = np.log((z/800.)[:, :, None]*axes)
                data[:, :, 6] = np.clip(1.1 + .58*layer + rng.normal(size=x.shape)*2, -7., 7.)
            data.tofile(f)
        f.write(np.eye(4, dtype="<f4").tobytes())
        f.write(struct.pack("<9f4I2f", focal,0.,width/2,0.,focal,height/2,0.,0.,1.,width,height,1,count,.3,1.3))


def create():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    room(OUTPUT/"room.splat")
    room(OUTPUT/"dense.splat", 1_179_648)
    double_grid(OUTPUT/"double.ply")
    double_grid(OUTPUT/"varied.ply", varied=True)
    double_grid(OUTPUT/"large.ply", side=1024, varied=True)


if __name__ == "__main__":
    argparse.ArgumentParser(description=__doc__).parse_args()
    create()
