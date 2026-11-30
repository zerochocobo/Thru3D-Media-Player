"""Surface textures for the crystal cave skin, made from the project's own scans.
Writes build/magic-cottage-design/skins/crystal_cave/*.jpg for pack_workshop.gd:
a smooth worn stone for the floor, crate timber and a striped blanket weave."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/crystal_cave"
SCANS = ROOT / "app/godot/environments/private_beach"
COVERLET = ROOT / "app/godot/environments/magic_cottage/coverlet.jpg"
SIZE = 1024


def scan(path, blur=0.0):
    with Image.open(path) as im:
        im = im.convert("RGB").resize((SIZE, SIZE), Image.Resampling.LANCZOS)
        if blur:
            im = im.filter(ImageFilter.GaussianBlur(blur))
        return np.asarray(im, np.float32) / 255


def save(name, rgb):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)).save(OUT / name, quality=88)


def levelled(rgb, mean, contrast, colour):
    """Pull a scan to a chosen brightness and contrast and keep only a share of its colour."""
    grey = rgb @ np.array([0.2126, 0.7152, 0.0722], np.float32)
    rgb = grey[..., None] + (rgb - grey[..., None]) * colour
    return mean + (rgb - grey.mean()) * contrast / max(grey.std(), 1e-4) * 0.1


def crystal_cave():
    boulder = SCANS / "rock_boulder_dry_diff_2k.jpg"
    # Only the floor is textured (the shell is bare rock colour): the scan worn smooth and pale.
    save("floor.jpg", levelled(np.rot90(scan(boulder, 1.6)).copy(), 0.60, 0.75, 0.08) * np.array([0.97, 1.0, 1.04]))
    save("oak.jpg", levelled(scan(SCANS / "wood_table_001_diff_2k.jpg"), 0.56, 1.4, 0.5))
    cloth = scan(COVERLET)
    lum = cloth @ np.array([0.2126, 0.7152, 0.0722], np.float32)
    lum = (lum - lum.min()) / (lum.max() - lum.min())
    y = np.mgrid[0:SIZE, 0:SIZE][0]
    stripe = 0.5 + 0.5 * np.sign(np.sin(y / SIZE * np.pi * 10)) * (np.abs(np.sin(y / SIZE * np.pi * 10)) > 0.55)
    save("blanket.jpg", (0.42 + lum[..., None] ** 1.3 * 0.42) * (0.78 + 0.22 * stripe[..., None]) * np.array([1.03, 1.0, 0.95]))


if __name__ == "__main__":
    crystal_cave()
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
