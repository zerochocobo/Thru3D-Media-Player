"""Turn one atlas's raw prints into the two shipping maps. Needs SciPy and Pillow, so it runs outside Blender.

    python -B tools/cinema/vhs_real/compose.py props
"""
import re
import sys
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import binary_opening, distance_transform_edt, find_objects, gaussian_filter, label, median_filter

WORK = Path(__file__).resolve().parents[3] / 'build' / 'vhs-real'
# cinema_near_field.gdshaderinc turns the code back into roughness with this power.
SHADER = WORK.parents[1] / 'app/godot/shaders/cinema_near_field.gdshaderinc'
POLISH_POWER = float(re.search(r'pow\(1\.0 - polish, ([\d.]+)\)', SHADER.read_text(encoding='utf8')).group(1))
PAPER = .32
TISSUE = .295          # mirrors nothing at all
DARK_METAL = .4        # metal is stored this dark and the shader's metal_gain (2.5) makes it bright again, so a
                       # thin line of it that blends into the paint beside it in the distance cannot sparkle
BOARDS = ('table', 'sidetable', 'console')
SHADE = .80            # how much of the soft contact shade goes into the colour


def surface_code(rough, metal, pile):
    plain = .40 + .45 * (1 - np.clip((rough - .05) / .75, 0, 1) ** (1 / POLISH_POWER))
    shiny = .925 + .075 * np.clip((.46 - rough) / .39, 0, 1)
    code = np.where(metal > .5, shiny, plain)
    return np.where(pile > .5, .08, code)


def steady(at, sigma, colour, finish, normal, plain):
    """Take out of one patch what is too fine for the distance it is seen from: slopes that turn within
    a texel or two, and slivers of metal. What is lost in relief is made up in roughness."""
    n = normal[at] * 2 - 1
    n /= np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-4)
    own = plain[at] * 2 - 1
    known = (plain[at].min(-1) >= 0)[..., None].astype(np.float32)
    blur = lambda v: gaussian_filter(v * known, (sigma, sigma, 0), mode='nearest') / np.maximum(gaussian_filter(known, (sigma, sigma, 0), mode='nearest'), 1e-3)
    relief = n - own
    slow = blur(relief)
    lost = np.clip(blur((relief ** 2).sum(-1, keepdims=True)) - (slow ** 2).sum(-1, keepdims=True), 0, 1)[..., 0]
    out = own + slow
    out /= np.maximum(np.linalg.norm(out, axis=-1, keepdims=True), 1e-4)
    normal[at] = np.where(known > 0, out * .5 + .5, normal[at])
    rough, metal = finish[at][..., 0], finish[at][..., 1]
    rough = np.sqrt(rough ** 2 + .5 * lost)
    shiny = metal > .5
    broad = binary_opening(np.pad(shiny, 3, mode='edge'), np.hypot(*np.mgrid[-2:3, -2:3]) < 2.4)[3:-3, 3:-3]
    sliver = shiny & ~broad
    finish[at + (0,)] = np.where(sliver, np.maximum(rough, .58), rough)
    finish[at + (1,)] = np.where(sliver, 0, metal)
    colour[at] = np.where(sliver[..., None], colour[at] * .45, colour[at])


def rubbed(at, finish, normal, plain):
    """Lacquered furniture. A joint in a flat top is thinner than a texel: its rounded edges would mirror
    the lamp as a dotted line, so there it is only drawn. Edges that stand out have lost their polish."""
    step = lambda v, a, b: np.clip((v - a) / (b - a), 0, 1)
    known = plain[at].min(-1) >= 0
    own, n = plain[at] * 2 - 1, normal[at] * 2 - 1
    wood = known & (finish[at][..., 1] < .5) & (finish[at][..., 2] < .5)
    up = np.float32((0, 1, 0))
    flat = wood * step(own[..., 1], .990, .998) * step(np.linalg.norm(n - up, axis=-1), .03, .07)
    n += (up - n) * flat[..., None]
    n /= np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-4)
    normal[at] = np.where(known[..., None], n * .5 + .5, normal[at])
    edge = wood * np.maximum(step(1 - np.abs(own).max(-1), .01, .08), step(n[..., 1] - own[..., 1], .12, .35))
    rough = finish[at][..., 0]
    finish[at + (0,)] = rough + np.maximum(.48 - rough, 0) * edge


def round_lamp(at, colour, finish, lit, code):
    """The lamp in the power key is ten texels across and printed without a soft edge, which shows as a lump
    from half a metre. Draw it again as a true disc."""
    c = colour[at]
    red = (c[..., 0] > .25) & (c[..., 1] < .2 * c[..., 0]) & (finish[at][..., 1] < .5)
    spots, _ = label(red)
    for k, box in enumerate(find_objects(spots), 1):
        spot = spots == k
        h, w = (s.stop - s.start for s in box)
        if not (40 < spot.sum() < 160 and .7 < h / w < 1.4 and finish[at][..., 1][max(box[0].start - 3, 0), box[1].start] > .5):
            continue
        y, x = (v[spot].mean() for v in np.indices(spot.shape))
        far = np.hypot(np.arange(spot.shape[0])[:, None] - y, np.arange(spot.shape[1]) - x)
        cover = np.clip(np.sqrt(spot.sum() / np.pi) + 1.0 - far, 0, 1)
        lit[at] += (lit[at][spot].mean(0) - lit[at]) * cover[..., None]
        code[at] += (np.median(code[at][spot]) - code[at]) * cover
        print('LAMP', box, int(spot.sum()), 'texels', flush=True)


def compose(key):
    raw = np.load(WORK / (key + '_raw.npz'))
    colour, finish, normal, shade = (raw[k].astype(np.float32) for k in ('colour', 'finish', 'normal', 'shade'))
    covered = (normal.max(-1) >= 0) & (np.abs(normal * 2 - 1).max(-1) > .3) & (colour.min(-1) >= 0)
    nearest = distance_transform_edt(~covered, return_distances=False, return_indices=True)
    fill = lambda im: im[tuple(nearest)]
    colour, finish, normal, shade = (fill(k) for k in (colour, finish, normal, shade))
    size = len(colour)
    place = lambda x, y, w, h: np.s_[size - y - h:size - y, x:x + w]
    for (_, *box), sigma in zip(raw['layout'], raw['steady']):
        if sigma:
            steady(place(*box), sigma, colour, finish, normal, raw['plain'])
    boards = [int.from_bytes(b.encode()[:7], 'little') for b in BOARDS]      # bake.hash_name
    for name, *box in raw['layout']:
        if name in boards:
            rubbed(place(*box), finish, normal, raw['plain'])
    ao = np.clip(shade[..., :1], 0, 1)
    # Thin or pale things that light passes through or bounces about in keep a lighter shade; in paper
    # it has no hard edge either, wherever two folds of the cloth happen to meet.
    much = np.full(ao.shape[:2] + (1,), SHADE, np.float32)
    for (_, *box), soft in zip(raw['layout'], raw['soft']):
        if soft:
            at = place(*box)
            much[at] = soft
            if soft < .4:
                ao[at] = gaussian_filter(ao[at], (4, 4, 0), mode='nearest')
                normal[at] = median_filter(normal[at], (3, 3, 1), mode='nearest')
    # Light bounces on inside a pale fold: the deeper the colour, the darker its hollows (Jimenez 2016).
    lift = (2.0404 * colour - .3324) * ao ** 3 + (-4.7951 * colour + .6417) * ao ** 2 + (2.7552 * colour + .6903) * ao
    ao = np.clip(np.maximum(ao, lift), 0, 1)
    lit = np.clip(colour * (1 - much + much * ao), 0, 1)
    code = surface_code(finish[..., 0], finish[..., 1], finish[..., 2])
    lit *= 1 - (1 - DARK_METAL) * np.clip((code[..., None] - .86) / .06, 0, 1)
    for name, *box in raw['layout']:
        if name == int.from_bytes(b'strip', 'little'):
            round_lamp(place(*box), colour, finish, lit, code)
    srgb = np.where(lit <= .0031308, lit * 12.92, 1.055 * np.maximum(lit, 1e-6) ** (1 / 2.4) - .055)
    Image.fromarray((srgb * 255 + .5).astype(np.uint8)).save(WORK / ('cinema_%s_color.jpg' % key), quality=95, subsampling=0)
    n = normal * 2 - 1
    n /= np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-4)
    # Dull things stay below the codes that are given a leather's grain: paper, cork, clay, a label.
    dull = (finish[..., 0] > .62) & (finish[..., 1] < .5) & (finish[..., 2] < .5)
    code[dull] = PAPER
    code[much[..., 0] < .3] = TISSUE
    detail = np.concatenate([n * .5 + .5, code[..., None]], -1)
    Image.fromarray((np.clip(detail, 0, 1) * 255 + .5).astype(np.uint8), 'RGBA').save(WORK / ('cinema_%s_detail.png' % key))
    print('COMPOSED', key, 'covered %.2f' % covered.mean(), 'code', np.percentile(code[covered], (5, 25, 50, 75, 95)).round(2), flush=True)


if __name__ == '__main__':
    for name in sys.argv[1:] or ('props', 'furniture'):
        compose(name)
