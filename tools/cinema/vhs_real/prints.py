"""Printed and handwritten artwork for the cassette lounge. Plain Python with Pillow.

    python tools/cinema/vhs_real/prints.py

Lettering is Inter (SIL OFL) from Blender's own bundle, and a pen alphabet drawn here
stroke by stroke. All names, titles and labels are made up; nothing copies a brand.
Pictures land in build/vhs-real/prints.
"""
import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

from prints_data import INK_BLUE, INK_RED, TAPES

ROOT = Path(__file__).resolve().parents[3]
WORK = ROOT / 'build/vhs-real'
OUT = WORK / 'prints'
FONTS = WORK / 'fonts'
BLENDER_FONTS = Path('E:/Program Files/Blender Foundation/Blender 5.2/5.2/datafiles/fonts')
SS = 3      # supersampling

PEN = {
    'A': [[(0, 0), (.45, 1), (.9, 0)], [(.18, .36), (.74, .38)]],
    'B': [[(.05, 0), (.06, 1)], [(.04, 1), (.5, .98), (.62, .76), (.42, .55), (.08, .52)], [(.08, .52), (.6, .5), (.76, .25), (.5, .02), (.03, 0)]],
    'C': [[(.76, .84), (.5, 1), (.16, .84), (.03, .48), (.16, .12), (.48, 0), (.78, .15)]],
    'D': [[(.06, 0), (.07, 1)], [(.02, 1), (.5, .94), (.78, .55), (.6, .12), (.03, 0)]],
    'E': [[(.68, 1), (.07, .98), (.05, .02), (.7, 0)], [(.07, .52), (.56, .54)]],
    'F': [[(.68, 1), (.07, .98), (.05, 0)], [(.07, .52), (.54, .54)]],
    'G': [[(.76, .84), (.48, 1), (.14, .82), (.03, .45), (.2, .08), (.54, .02), (.76, .2), (.77, .46)], [(.46, .45), (.84, .46)]],
    'H': [[(.05, 0), (.07, 1)], [(.72, 1), (.7, 0)], [(.06, .52), (.71, .54)]],
    'I': [[(.12, 1), (.11, 0)]],
    'J': [[(.56, 1), (.55, .25), (.38, .02), (.12, .06), (.03, .25)]],
    'K': [[(.05, 0), (.07, 1)], [(.68, 1), (.08, .45)], [(.24, .58), (.72, 0)]],
    'L': [[(.07, 1), (.05, .02), (.62, 0)]],
    'M': [[(0, 0), (.1, 1), (.46, .3), (.84, 1), (.92, 0)]],
    'N': [[(.04, 0), (.06, 1), (.68, .02), (.7, 1)]],
    'O': [[(.44, 1), (.12, .86), (.02, .46), (.18, .06), (.46, 0), (.74, .18), (.8, .58), (.62, .92), (.4, 1)]],
    'P': [[(.05, 0), (.07, 1)], [(.03, .98), (.5, .98), (.68, .74), (.46, .48), (.07, .45)]],
    'R': [[(.05, 0), (.07, 1)], [(.03, .98), (.5, .98), (.66, .75), (.44, .5), (.07, .48)], [(.32, .49), (.72, 0)]],
    'S': [[(.66, .86), (.42, 1), (.14, .88), (.12, .66), (.4, .52), (.68, .34), (.62, .08), (.34, 0), (.04, .14)]],
    'T': [[(0, 1), (.76, .97)], [(.38, .98), (.36, 0)]],
    'U': [[(.05, 1), (.06, .3), (.24, .02), (.54, .04), (.7, .32), (.72, 1)]],
    'V': [[(0, 1), (.36, 0), (.74, 1)]],
    'W': [[(0, 1), (.22, 0), (.5, .72), (.74, 0), (1.0, 1)]],
    'X': [[(.02, 1), (.7, 0)], [(.7, 1), (0, 0)]],
    'Y': [[(0, 1), (.36, .5)], [(.74, 1), (.24, 0)]],
    'Z': [[(.04, .98), (.7, 1), (.02, .02), (.74, 0)]],
    '0': [[(.36, 1), (.1, .8), (.03, .42), (.16, .06), (.38, 0), (.6, .2), (.64, .6), (.5, .92), (.32, 1)]],
    '1': [[(.04, .78), (.24, 1), (.22, 0)]],
    '2': [[(.04, .78), (.2, .98), (.46, .98), (.58, .76), (.42, .46), (.02, .02), (.64, 0)]],
    '3': [[(.06, .9), (.34, 1), (.56, .82), (.46, .6), (.22, .54), (.5, .46), (.62, .24), (.42, .02), (.02, .1)]],
    '4': [[(.44, 0), (.46, 1), (.0, .34), (.66, .34)]],
    '5': [[(.6, 1), (.14, .98), (.08, .56), (.38, .6), (.6, .38), (.5, .08), (.24, 0), (.02, .12)]],
    '6': [[(.52, .98), (.2, .72), (.04, .3), (.22, .02), (.48, .06), (.58, .3), (.4, .52), (.12, .42)]],
    '7': [[(.02, .98), (.62, 1), (.2, 0)]],
    '8': [[(.34, .54), (.1, .74), (.3, 1), (.54, .8), (.32, .54), (.06, .26), (.28, 0), (.58, .2), (.34, .54)]],
    '9': [[(.56, .72), (.34, .5), (.08, .64), (.12, .92), (.4, 1), (.56, .78), (.5, .3), (.34, 0)]],
    "'": [[(.12, 1.04), (.07, .8)]],
    '-': [[(.02, .46), (.42, .48)]],
    '.': [[(.05, .02), (.07, 0)]],
    ',': [[(.1, .06), (.03, -.14)]],
    '/': [[(.42, 1.05), (0, -.08)]],
    '+': [[(.02, .46), (.5, .48)], [(.26, .74), (.25, .2)]],
    '!': [[(.12, 1.04), (.08, .3)], [(.06, .02), (.08, 0)]],
    '&': [[(.72, .3), (.42, 0), (.08, .1), (.08, .36), (.44, .74), (.36, .98), (.16, .9), (.2, .64), (.74, 0)]],
    '#': [[(.24, .9), (.1, .1)], [(.56, .9), (.42, .1)], [(.02, .64), (.7, .66)], [(0, .34), (.66, .36)]],
    ':': [[(.06, .62), (.08, .6)], [(.05, .12), (.07, .1)]],
    '(': [[(.3, 1.1), (.06, .7), (.06, .3), (.28, -.1)]],
    ')': [[(.02, 1.1), (.26, .7), (.26, .3), (.04, -.1)]],
}
STRAIGHT = set('AEFHIKLMNTVWXYZ147-/+#')


def spline(points, n=9):
    if len(points) < 3:
        return points
    p = [np.array(points[0]) * 2 - points[1]] + [np.array(q, float) for q in points] + [np.array(points[-1]) * 2 - points[-2]]
    out = []
    for i in range(1, len(p) - 2):
        for k in range(n):
            t = k / n
            out.append(.5 * (2 * p[i] + (p[i + 1] - p[i - 1]) * t + (2 * p[i - 1] - 5 * p[i] + 4 * p[i + 1] - p[i + 2]) * t * t
                             + (3 * p[i] - p[i - 1] - 3 * p[i + 1] + p[i + 2]) * t ** 3))
    return out + [np.array(points[-1], float)]


def write(image, text, x, y, height, ink, width, seed=1, slant=.10, spacing=.30, rise=0.0, felt=False):
    """Pen lettering, baseline at y (pixels, downwards), cap height in pixels. Returns the end x."""
    rng = random.Random(seed)
    mask = Image.new('L', image.size, 0)
    d = ImageDraw.Draw(mask)
    pen = x
    for index, ch in enumerate(text.upper()):
        if ch == ' ':
            pen += height * rng.uniform(.42, .56)
            continue
        strokes = PEN[ch]
        size = height * rng.uniform(.90, 1.08)
        squash = rng.uniform(.80, .96)
        lean = slant + rng.uniform(-.05, .05)
        drop = rng.uniform(-.05, .05) * height
        wide = max(q[0] for s in strokes for q in s) * squash * size
        for s in strokes:
            jitter = [(px + rng.uniform(-.025, .025), py + rng.uniform(-.03, .03)) for px, py in s]
            path = jitter if ch in STRAIGHT else spline(jitter)
            if ch in STRAIGHT:      # a hand never draws quite straight
                q = []
                for a, b in zip(path, path[1:]):
                    bow = rng.uniform(-.022, .022)
                    for k in range(8):
                        t = k / 8
                        q.append((a[0] + (b[0] - a[0]) * t + bow * math.sin(math.pi * t), a[1] + (b[1] - a[1]) * t))
                path = q + [path[-1]]
            pts = [(pen + (px * squash + py * lean) * size, y + drop - py * size + rise * (pen - x)) for px, py in path]
            m = len(pts)
            for i, (a, b) in enumerate(zip(pts, pts[1:])):
                t = i / max(m - 1, 1)
                w = width * (.86 + .22 * math.sin(t * 2.4 + index) if not felt else .96 + .08 * math.sin(t * 3 + index))
                steps = max(1, int(math.dist(a, b) / max(w * .2, .5)))
                for k in range(steps + 1):
                    cx, cy = a[0] + (b[0] - a[0]) * k / steps, a[1] + (b[1] - a[1]) * k / steps
                    d.ellipse((cx - w / 2, cy - w / 2, cx + w / 2, cy + w / 2), fill=255)
        pen += wide + height * spacing * rng.uniform(.75, 1.15)
    a = np.asarray(mask.filter(ImageFilter.GaussianBlur(width * .10)), np.float32) / 255
    grain = fractal(mask.size[::-1], max(width * .8, 2), seed)
    a = a * (np.clip(.86 + .10 * grain, 0, 1) if felt else np.clip(.80 + .22 * grain, 0, 1))
    base = np.asarray(image.convert('RGB'), np.float32) / 255
    ink = np.array(ink, np.float32) / 255
    base = base * (1 - a[..., None]) + base * ink * a[..., None] * .35 + ink * a[..., None] * .65
    image.paste(Image.fromarray((np.clip(base, 0, 1) * 255).astype(np.uint8)))
    return pen


def fractal(shape, size, seed=1, octaves=3):
    """Smooth noise, about -1..1, features `size` pixels wide."""
    rng = np.random.default_rng(seed)
    out = np.zeros(shape, np.float32)
    total = 0
    for k in range(octaves):
        s = max(size / 2 ** k, 1)
        h, w = int(shape[0] / s) + 3, int(shape[1] / s) + 3
        small = Image.fromarray(rng.uniform(-1, 1, (h, w)).astype(np.float32), 'F')
        big = np.asarray(small.resize((int(w * s), int(h * s)), Image.BICUBIC))[:shape[0], :shape[1]]
        out += big / 1.7 ** k
        total += 1 / 1.7 ** k
    return out / total * 1.4


_cache = {}


def font(px, weight=500):
    key = (int(px), weight)
    if key not in _cache:
        f = ImageFont.truetype(str(FONTS / 'Inter.ttf'), int(px))
        f.set_variation_by_axes([14, weight])
        _cache[key] = f
    return _cache[key]


class Sheet:
    """Millimetre canvas, origin at the centre, y up."""

    def __init__(self, w, h, ppmm, colour=(255, 255, 255), mode='RGB'):
        self.w, self.h, self.k = w, h, ppmm * SS
        self.im = Image.new(mode, (round(w * self.k), round(h * self.k)), colour)
        self.d = ImageDraw.Draw(self.im)

    def xy(self, x, y): return (x + self.w / 2) * self.k, (self.h / 2 - y) * self.k

    def box(self, x, y, w, h, colour, r=0):
        a, b = self.xy(x - w / 2, y + h / 2), self.xy(x + w / 2, y - h / 2)
        self.d.rounded_rectangle((*a, *b), r * self.k, fill=colour)

    def frame(self, x, y, w, h, colour, line, r=0):
        a, b = self.xy(x - w / 2, y + h / 2), self.xy(x + w / 2, y - h / 2)
        self.d.rounded_rectangle((*a, *b), r * self.k, outline=colour, width=max(1, round(line * self.k)))

    def poly(self, pts, colour): self.d.polygon([self.xy(*p) for p in pts], fill=colour)

    def disc(self, x, y, r, colour):
        a, b = self.xy(x - r, y + r), self.xy(x + r, y - r)
        self.d.ellipse((*a, *b), fill=colour)

    def ring(self, x, y, r, colour, line):
        a, b = self.xy(x - r, y + r), self.xy(x + r, y - r)
        self.d.ellipse((*a, *b), outline=colour, width=max(1, round(line * self.k)))

    def line(self, pts, colour, w):
        self.d.line([self.xy(*p) for p in pts], fill=colour, width=max(1, round(w * self.k)), joint='curve')

    def text(self, x, y, s, cap, colour, weight=500, anchor='mm', track=0.0):
        f = font(cap / .727 * self.k, weight)
        if track:
            w = sum(f.getlength(c) for c in s) + track * self.k * (len(s) - 1)
            px, py = self.xy(x, y)
            px -= w / 2 if anchor[0] == 'm' else w if anchor[0] == 'r' else 0
            for c in s:
                self.d.text((px, py), c, colour, f, 'l' + anchor[1])
                px += f.getlength(c) + track * self.k
        else:
            self.d.text(self.xy(x, y), s, colour, f, anchor)

    def pen(self, x, y, s, cap, ink, width, **kw):
        px, py = self.xy(x, y)
        return write(self.im, s, px, py, cap * self.k, ink, width * self.k, **kw)

    def save(self, name, size=None):
        OUT.mkdir(parents=True, exist_ok=True)
        im = self.im.resize((self.im.width // SS, self.im.height // SS), Image.LANCZOS)
        im.save(OUT / (name + '.png'))
        return im




def cassette():
    # Face label: pre-printed form, filled in by hand.
    s = Sheet(76, 45, 20, (238, 232, 214))
    s.box(0, 18.2, 76, 8.6, (196, 62, 32))
    s.box(0, 13.35, 76, .7, (226, 150, 44))
    s.text(-34.5, 18.0, 'VIDEO CASSETTE', 2.6, (246, 238, 220), 760, 'lm', .25)
    s.text(34.5, 18.0, 'E-180', 3.3, (246, 238, 220), 800, 'rm')
    for y in (4.2, -3.6, -11.4):
        s.line([(-34.5, y), (34.5, y)], (150, 140, 124), .16)
    s.text(-34.5, 11.0, 'TITLE', 1.25, (130, 118, 100), 600, 'lm', .12)
    s.text(-34.5, -13.4, 'DATE', 1.25, (130, 118, 100), 600, 'lm', .12)
    s.text(4, -13.4, 'LENGTH', 1.25, (130, 118, 100), 600, 'lm', .12)
    for x, t in ((20, 'SP'), (27.4, 'LP')):
        s.frame(x, -18.6, 2.3, 2.3, (130, 118, 100), .16)
        s.text(x + 2.2, -18.6, t, 1.5, (130, 118, 100), 600, 'lm')
    s.pen(-26, 4.9, "SUMMER '88 -", 5.2, INK_BLUE, .52, seed=3, rise=-.010)
    s.pen(-32, -2.6, 'BEACH + LAKE HOUSE', 4.2, INK_BLUE, .50, seed=8, rise=.006)
    s.pen(-30, -20.0, '14/8/88', 3.6, INK_BLUE, .46, seed=5)
    s.pen(5, -20.0, '2 HR', 3.4, INK_BLUE, .46, seed=9)
    s.pen(18.9, -19.8, 'X', 2.6, INK_BLUE, .42, seed=12)
    s.save('cassette_face')
    # Spine label.
    s = Sheet(147, 19, 16, (238, 232, 214))
    s.box(-67, 0, 13, 19, (196, 62, 32))
    s.box(-60.1, 0, .9, 19, (226, 150, 44))
    s.text(-67, 2.2, 'E', 3.0, (246, 238, 220), 800)
    s.text(-67, -3.0, '180', 3.0, (246, 238, 220), 800)
    s.line([(-55, -5.2), (69, -5.2)], (150, 140, 124), .16)
    s.pen(-53, -3.4, "SUMMER '88 - BEACH", 6.2, INK_BLUE, .66, seed=21, spacing=.22, rise=-.004)
    s.pen(45, -3.2, 'KEEP!', 5.4, INK_RED, .80, seed=33, spacing=.24, rise=.02)
    s.save('cassette_spine')
    # Relief moulded into the shell: arrows and the way in.
    s = Sheet(187.4, 102.9, 12, 0, 'L')
    for x in (-74, 74):
        s.poly([(x - 4, 27.2), (x + 4, 27.2), (x, 32.4)], 255)
    s.text(0, 29.6, 'INSERT THIS SIDE INTO RECORDER', 2.3, 255, 620, 'mm', .35)
    s.text(0, -45.8, 'DO NOT TOUCH THE TAPE INSIDE', 1.6, 255, 560, 'mm', .3)
    s.text(-76, -45.6, 'PS', 2.0, 255, 600)
    s.ring(76, -45.2, 2.0, 255, .35)
    s.save('cassette_mould')


KEYS = {}


def remote():
    """Silk-screen of the remote's face, white on black, and the figures on its keys."""
    s = Sheet(50, 170, 20, (0, 0, 0))
    W = (225, 222, 212)
    s.text(-14.4, 64.4, 'POWER', 1.4, W, 640, 'mm', .10)
    s.text(14.4, 64.4, 'TV/VIDEO', 1.3, W, 640, 'mm', .06)
    s.text(0, 64.4, 'MUTE', 1.4, W, 640, 'mm', .08)
    s.line([(-21, 9.3), (21, 9.3)], W, .22)
    s.text(-14.4, -26.6, 'VOLUME', 1.5, W, 660, 'mm', .12)
    s.text(14.4, -26.6, 'CHANNEL', 1.5, W, 660, 'mm', .10)
    s.text(0, -2.2, 'SLEEP', 1.25, W, 620, 'mm', .05)
    s.text(0, -17.0, 'DISPLAY', 1.25, W, 620, 'mm', .05)
    s.line([(-21, -31.6), (-7.6, -31.6)], W, .22); s.line([(7.6, -31.6), (21, -31.6)], W, .22)
    s.text(0, -31.6, 'V C R', 1.9, W, 760)
    for x, t in ((-14.4, 'REW'), (0, 'PLAY'), (14.4, 'F.FWD')):
        s.text(x, -44.6, t, 1.4, W, 640, 'mm', .08)
    for x, t in ((-14.4, 'REC'), (0, 'STOP'), (14.4, 'PAUSE')):
        s.text(x, -57.4, t, 1.4, W if t != 'REC' else (232, 70, 44), 640, 'mm', .08)
    s.text(0, -73.5, 'REMOTE CONTROL UNIT', 1.75, W, 560, 'mm', .42)
    s.save('remote_face')
    # Figures and symbols on the caps, in the same frame as the face.
    s = Sheet(50, 170, 20, 0, 'L')
    for i, t in enumerate('123456789'):
        s.text((i % 3 - 1) * 14.4, 53.4 - (i // 3) * 10.8, t, 4.0, 255, 640)
    s.text(0, 53.4 - 3 * 10.8, '0', 4.0, 255, 640)
    s.text(-14.4, 53.4 - 3 * 10.8, '-/--', 2.4, 255, 640)
    s.text(14.4, 53.4 - 3 * 10.8, 'CH', 2.4, 255, 640)
    for x in (-14.4, 14.4):
        s.box(x, .2, 4.2, .8, 255); s.box(x, .2, .8, 4.2, 255)
        s.box(x, -17.2, 4.2, .8, 255)
    # transport symbols: rewind, play, forward; record, stop, pause
    def tri(x, y, w, h): s.poly([(x - w / 2, y + h / 2), (x + w / 2, y), (x - w / 2, y - h / 2)], 255)
    tri(0, -38.4, 3.2, 3.6)
    for x in (12.9, 15.7): tri(x, -38.4, 2.8, 3.0)
    for x in (-12.9, -15.7): tri(x, -38.4, -2.8, 3.0)
    s.disc(-14.4, -51.2, 1.7, 255)
    s.box(0, -51.2, 3.0, 3.0, 255)
    s.box(13.6, -51.2, .95, 3.2, 255); s.box(15.2, -51.2, .95, 3.2, 255)
    s.save('remote_caps')


def tissue():
    """Film for the soft pack, unrolled: 262 mm along the pack, 361 mm round it, the top in the middle."""
    s = Sheet(262, 361, 7, (226, 236, 232))
    sea, white = (112, 180, 176), (248, 250, 246)
    a = np.asarray(s.im).astype(np.float32)
    h, w = a.shape[:2]
    v = np.abs((np.arange(h) / h - .5) * 361)
    t = np.clip((v - 26) / 62, 0, 1)
    t = t * t * (3 - 2 * t)
    a = a * (1 - t[:, None, None]) + np.array(sea, np.float32) * t[:, None, None]
    s.im = Image.fromarray(a.astype(np.uint8)); s.d = ImageDraw.Draw(s.im)
    rng = random.Random(5)
    # Loose sprigs, two tones, scattered along both edges of the top.
    def leaf(x, y, a, l, c):
        pts = []
        for k in range(13):
            q = k / 12
            pts.append((q * l, math.sin(math.pi * q ** .8) * l * .21))
        pts += [(p, -o) for p, o in pts[::-1]]
        s.poly([(x + p * math.cos(a) - o * math.sin(a), y + p * math.sin(a) + o * math.cos(a)) for p, o in pts], c)
    for side in (-1, 1):
        for i in range(15):
            x, y, a = -118 + i * 17 + rng.uniform(-4, 4), side * (40 + rng.uniform(-5, 7)), rng.uniform(.3, 1.2) * side + (math.pi if i % 2 else 0)
            c = (150, 203, 196) if i % 3 else (88, 156, 154)
            stem = [(x + 16 * k / 8 * math.cos(a), y + 16 * k / 8 * math.sin(a) + 1.4 * math.sin(k * .8)) for k in range(9)]
            s.line(stem, c, .5)
            for k in range(1, 9):
                leaf(*stem[k], a + (.8 if k % 2 else -.8), 6.4 - k * .35, c)
    for side, turn in ((1, 180), (-1, 0)):
        band = Sheet(262, 50, 7, (0, 0, 0))
        lay = Image.new('L', band.im.size, 0)
        band.im, band.d = lay, ImageDraw.Draw(lay)
        band.text(-86, 6, 'soft', 14, 255, 420, 'lm')
        band.text(-41, 6.2, 'facial tissues', 8.4, 255, 300, 'lm')
        band.text(88, 9.4, '2 ply', 4.4, 255, 600, 'rm')
        band.text(88, 2.2, '120 sheets', 3.0, 255, 500, 'rm')
        mask = lay.rotate(turn)
        cy = s.h / 2 - side * 93
        s.im.paste(Image.new('RGB', lay.size, white), (0, round((cy - 25) * s.k)), mask)
        s.d = ImageDraw.Draw(s.im)
    s.box(0, 0, 124, 21, (238, 243, 239), 10.5)
    s.frame(0, 0, 124, 21, (128, 186, 182), .5, 10.5)
    s.text(-39, 7.4, 'tear along the line', 2.0, (80, 140, 142), 520, 'mm', .1)
    # Seam and code on the underside.
    s.box(0, 176, 262, 9, (205, 222, 218)); s.box(0, -176, 262, 9, (205, 222, 218))
    s.save('tissue_film')


IVORY = (222, 214, 196)


def dial(name, marks, title, big, ring, sweep=(-135, 135), dots=()):
    """Escutcheon behind a rotary knob: scale, figures and its name."""
    s = Sheet(134, 134, 9, (0, 0, 0))
    n = len(marks)
    for i, t in enumerate(marks):
        a = math.radians(90 - (sweep[0] + (sweep[1] - sweep[0]) * i / (n - 1 if sweep[1] - sweep[0] < 360 else n)))
        c, q = math.cos(a), math.sin(a)
        if t:
            s.line([(ring * c, ring * q), ((ring + 2.6) * c, (ring + 2.6) * q)], IVORY, .45)
            gap = 6.0 if ring > 40 else 3.9
            s.text((ring + gap) * c, (ring + gap - .4) * q, t, big, IVORY, 620)
        else:
            s.line([(ring * c, ring * q), ((ring + 1.7) * c, (ring + 1.7) * q)], IVORY, .32)
    s.text(0, -ring - (5.6 if ring > 40 else 2.6), title, 2.7, IVORY, 640, 'mm', .42)
    s.save(name)


def television():
    dial('dial_volume', ['0', '', '1', '', '2', '', '3', '', '4', '', '5', '', '6', '', '7', '', '8', '', '9', '', '10'], 'VOLUME', 3.0, 47)
    dial('dial_channel', ['2', '3', '4', '5', '6', '7', '8', '9', '10', '11', '12', '13', 'U'], '', 3.4, 47, (0, 360))
    dial('dial_tone', ['L', '', '', '', '', '', '', '', '', '', 'H'], 'TONE', 2.4, 28.6)
    dial('dial_tune', ['-', '', '', '', '', '', '', '', '', '', '+'], 'FINE TUNING', 2.4, 28.6)
    # The control strip, 1051 x 61 mm, black with cream print.
    s = Sheet(1051, 61, 4, (0, 0, 0))
    names = ('POWER', 'AFC', 'VIDEO', 'STEREO', 'BASS', 'LOCK')
    for i, t in enumerate(names):
        s.text(329 + 32 * i, -22.4, t, 2.5, IVORY, 620, 'mm', .16)
    for i, t in enumerate(('R', 'Y', 'G', 'B')):
        s.text(-462 + 25 * i, -17.6, t, 2.5, IVORY, 620)
    s.text(-424, 19.4, 'COLOR PRESET', 2.5, IVORY, 620, 'mm', .16)
    s.text(-244, -23.0, 'PRESS TO OPEN', 2.3, IVORY, 600, 'mm', .2)
    s.save('strip')
    # Tuner glass, 362 x 39 mm, printed on the back.
    s = Sheet(362, 39, 7, (9, 9, 10))
    green, amber = (158, 200, 160), (226, 168, 92)
    s.text(-176, 9.6, 'VHF', 3.1, green, 680, 'lm', .2)
    s.text(-176, -9.8, 'UHF', 3.1, amber, 680, 'lm', .2)
    s.line([(-156, 0), (172, 0)], (120, 128, 120), .35)
    for i in range(83):
        x = -154 + i * 3.95
        k = 4.6 if i % 10 == 0 else 3.2 if i % 5 == 0 else 1.9
        s.line([(x, 1.0), (x, 1.0 + k)], green, .3)
        s.line([(x, -1.0), (x, -1.0 - k)], amber, .3)
    for i, t in enumerate(('2', '3', '4', '5', '6', '7', '8', '9', '10', '11', '12', '13')):
        s.text(-150 + i * 28.6, 10.0, t, 4.0, green, 560)
    for i, t in enumerate(('14', '20', '26', '32', '38', '44', '50', '56', '62', '68', '74', '83')):
        s.text(-150 + i * 28.6, -10.2, t, 4.0, amber, 560)
    s.save('tuner')
    s = Sheet(160, 14, 12, (0, 0, 0))
    s.text(0, 0, 'COLOR TELEVISION', 5.2, (255, 255, 255), 560, 'mm', 2.2)
    s.save('badge')


def deck():
    """The recorder's front, 553 x 161 mm: legends in cream on black."""
    s = Sheet(553, 161, 7, (0, 0, 0))
    s.text(-262, 66.5, 'VIDEO CASSETTE RECORDER', 3.6, IVORY, 620, 'lm', .7)
    s.text(-26, 66.5, 'HQ', 3.8, IVORY, 760, 'rm', .5)
    for i, t in enumerate(('EJECT', 'REW', 'STOP', 'PLAY', 'REC', 'F.FWD', 'PAUSE', 'SLOW', 'STILL')):
        s.text((-45 + 41 * i) * .7, -67.6, t, 2.5, IVORY if t != 'REC' else (226, 92, 62), 640, 'mm', .10)
    for i, t in enumerate(('TIMER', 'SPEED', 'INPUT', 'RESET')):
        s.text((-336 + 59 * i) * .7, -67.6, t, 2.5, IVORY, 620, 'mm', .10)
    s.text(235.9, -51.0, 'TRACKING', 2.5, IVORY, 640, 'mm', .12)
    for i in range(11):
        a = math.radians(225 - 27 * i)
        r = 37.6 if i % 5 else 38.4
        s.line([(235.9 + 35.4 * math.cos(a), -5 + 35.4 * math.sin(a)), (235.9 + r * math.cos(a), -5 + r * math.sin(a))], IVORY, .36)
    for x, t in ((114.8 - 38.8, 'HOUR'), (114.8, 'MIN'), (114.8 + 38.8, 'SEC')):
        s.text(x, 57.6, t, 2.1, IVORY, 620, 'mm', .1)
    s.save('deck')


def tapes():
    """Spines of the sleeves in the console: 195 x 36 mm each, one sheet of twelve."""
    s = Sheet(195, 36 * len(TAPES), 6, (200, 200, 200))
    for i, (paper_, band, hand, other) in enumerate(TAPES):
        y = s.h / 2 - 36 * (i + .5)
        s.box(0, y, 195, 36, paper_)
        if hand:
            s.box(-84, y, 27, 36, band)
            s.box(-69.2, y, 1.6, 36, tuple(min(255, c + 50) for c in band))
            s.text(-84, y + 5.4, 'E', 6.5, (244, 240, 228), 800)
            s.text(-84, y - 5.6, '180', 6.5, (244, 240, 228), 800)
            s.line([(-62, y - 8.6), (90, y - 8.6)], (150, 142, 128), .25)
            s.pen(-60, y - 6.6, hand, 13.0 if len(hand) < 12 else 10.6, other, 1.35, seed=40 + i, spacing=.22, rise=(-1) ** i * .008)
        else:
            s.box(0, y + 14.6, 195, 2.0, band)
            s.box(0, y - 14.6, 195, 2.0, band)
            s.text(-84, y, other, 10.5, band, 800, 'lm', 1.0)
            s.text(88, y + 4.0, 'VIDEO', 3.6, band, 700, 'rm', .5)
            s.text(88, y - 3.6, '%d MIN' % (92 + i * 3), 3.0, band, 560, 'rm', .3)
    s.save('tapes')


def clock():
    """Dial, 400 mm across: printed on cream enamel."""
    s = Sheet(400, 400, 4, (0, 0, 0), 'RGB')
    for i in range(60):
        a = math.radians(90 - 6 * i)
        c, q = math.cos(a), math.sin(a)
        r0, w = (163, 3.2) if i % 5 == 0 else (171, 1.1)
        s.line([(r0 * c, r0 * q), (177 * c, 177 * q)], (255, 255, 255), w)
    s.ring(0, 0, 178.5, (255, 255, 255), 1.1)
    for h in range(1, 13):
        a = math.radians(90 - 30 * h)
        s.text(141 * math.cos(a), 141 * math.sin(a) - .5, str(h), 25, (255, 255, 255), 560)
    s.text(0, 62, 'QUARTZ', 6.5, (255, 255, 255), 560, 'mm', 2.4)
    s.save('clock')


def flask():
    """Lithographed tin for the vacuum flask, unrolled: 516 x 236 mm. Two sprays of poppies."""
    s = Sheet(516, 236, 4, (150, 40, 28))
    rng = random.Random(8)
    for y, c, h in ((114, (222, 204, 166), 5), (108, (176, 128, 56), 1.4), (-114, (222, 204, 166), 5), (-108, (176, 128, 56), 1.4)):
        s.box(0, y, 516, h, c)
    def petal(x, y, a, l, w, c):
        pts = []
        for k in range(17):
            t = k / 16
            wob = 1 + .07 * math.sin(9 * t + a * 3)
            pts.append((l * math.sin(math.pi * t * .5) ** .8 * wob if False else l * t, w * math.sin(math.pi * t ** .62) ** .8 * wob))
        full = pts + [(p, -o) for p, o in pts[::-1]]
        s.poly([(x + p * math.cos(a) - o * math.sin(a), y + p * math.sin(a) + o * math.cos(a)) for p, o in full], c)
    def flower(x, y, r, a0, c1, c2):
        for ring, (k, l, col) in enumerate(((6, r, c1), (5, r * .72, c2))):
            for i in range(k):
                petal(x, y, a0 + ring * .5 + 2 * math.pi * i / k, l, l * .44, tuple(int(q * rng.uniform(.94, 1.03)) if q < 240 else q for q in col))
        s.disc(x, y, r * .24, (206, 146, 44))
        for i in range(14):
            q = 2 * math.pi * i / 14
            s.disc(x + r * .32 * math.cos(q), y + r * .32 * math.sin(q), r * .035, (112, 62, 22))
    def spray(ox, flip):
        green, pale = (62, 88, 52), (112, 132, 76)
        for ex, ey, bend in ((0, 58, 10), (-46, 26, -16), (44, 14, 18), (14, -30, 6)):
            pts = [(ox + flip * (ex * t + bend * math.sin(math.pi * t)), -92 + (ey + 92) * t) for t in np.linspace(0, 1, 24)]
            s.line(pts, green, 2.0)
            for k in range(5, 20, 4):
                a = math.atan2(pts[k + 1][1] - pts[k][1], pts[k + 1][0] - pts[k][0])
                petal(*pts[k], a + (.75 if k % 8 else -.75), 27, 6.4, green if k % 8 else pale)
        cream, blush, white = (232, 214, 178), (216, 146, 106), (240, 230, 206)
        flower(ox, 62, 34, .3, cream, white)
        flower(ox - flip * 46, 28, 25, .8, blush, cream)
        flower(ox + flip * 45, 16, 28, .1, white, cream)
        flower(ox + flip * 15, -30, 18, .6, blush, white)
    spray(-129, 1); spray(129, -1)
    s.save('flask')


def paper():
    """A few creases and fibres shared by every paper label."""
    n = 1024
    base = fractal((n, n), 130, 4, 4) * .5 + fractal((n, n), 5, 5, 2) * .5
    Image.fromarray((np.clip(.5 + .22 * base, 0, 1) * 255).astype(np.uint8)).save(OUT / 'paper_fibre.png')


SHEETS = dict(cassette=cassette, remote=remote, paper=paper, tissue=tissue, television=television, deck=deck, tapes=tapes, clock=clock, flask=flask)


def fonts():
    """Blender ships its fonts as WOFF2, which Pillow cannot open."""
    FONTS.mkdir(parents=True, exist_ok=True)
    for name in ('Inter', 'DejaVuSansMono'):
        if not (FONTS / (name + '.ttf')).exists():
            from fontTools.ttLib import TTFont
            f = TTFont(str(BLENDER_FONTS / (name + '.woff2')))
            f.flavor = None
            f.save(str(FONTS / (name + '.ttf')))


def main(names=()):
    fonts()
    OUT.mkdir(parents=True, exist_ok=True)
    for name in names or SHEETS:
        SHEETS[name]()
        print('PRINTED', name, flush=True)


if __name__ == '__main__':
    main(sys.argv[1:])
