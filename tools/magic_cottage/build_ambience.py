"""Render the attic's local sound sources. Run from the repo with Python, NumPy, SciPy and FFmpeg.

Only the six CC0 field recordings in app/godot/assets/audio are sampled (see its CREDITS.txt).
All transients, instruments, orchestration, foley, impulse responses and the record are original.
Each file is a mono emitter. Localisation and distance belong to Godot's two XR ears.
"""
from __future__ import annotations

import argparse
import json
import math
import subprocess
import zlib
from pathlib import Path

import numpy as np
from scipy import signal

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "app/godot/environments/magic_cottage/ambience"
FIELDS = ROOT / "app/godot/assets/audio"
REPORT = ROOT / "build/magic-cottage-audio"
SR = 24000
TAU = 2 * math.pi


def ffmpeg(*args, source=None):
    return subprocess.run(["ffmpeg", "-v", "error", "-nostdin", *args],
                          input=source, stdout=subprocess.PIPE, check=True).stdout


def clock(length):
    return np.arange(round(length * SR)) / SR


def unit(a):
    return a / max(1e-7, np.mean(a * a) ** .5)


def band(a, low, high, order=2):
    return signal.sosfilt(signal.butter(order, [low, high], "bandpass", fs=SR, output="sos"), a)


def smooth(t):
    s = np.clip(t, 0., 1.)
    return s * s * (3 - 2 * s)


def db(v):
    return 20 * math.log10(max(1e-9, v))


def read_mono(path, start=0., duration=None):
    source = ["-ss", str(start), "-i", str(path)] if start else ["-i", str(path)]
    if duration:
        source += ["-t", str(duration)]
    return np.frombuffer(ffmpeg(*source, "-ar", str(SR), "-ac", "1", "-f", "f32le", "-"), "<f4")


def level(x):
    """K-weighted short-window energy. A soft gate keeps quiet event tails out of the match."""
    # BS.1770 prefilter and RLB coefficients, calculated for this sample rate.
    k = math.tan(math.pi * 1681.974450955533 / SR)
    v = 10 ** (3.999843853973347 / 20)
    b = v ** .4996667741545416
    d = k / .7071752369554196
    num = [v + b*d + k*k, 2*(k*k - v), v - b*d + k*k]
    den = [1 + d + k*k, 2*(k*k - 1), 1 - d + k*k]
    filtered = signal.lfilter(num, den, x)
    k = math.tan(math.pi * 38.13547087602444 / SR)
    d = k / .5003270373238773
    a0 = 1 + d + k*k
    filtered = signal.lfilter([1, -2, 1], [1, 2*(k*k-1)/a0, (1-d+k*k)/a0], filtered)
    hop = SR // 10
    frames = max(4, len(filtered) // hop)
    a = np.pad(filtered, (0, max(0, frames * hop - len(filtered))))[:frames * hop]
    gates = np.convolve((a.reshape(-1, hop) ** 2).mean(axis=1), [.25] * 4, mode="valid")
    gates = gates[gates > max(1e-7, gates.mean() * .1)]
    if not len(gates):
        raise ValueError("Silent source")
    return -.691 + 10 * math.log10(gates.mean())


class Stem:
    def __init__(self, name, length):
        self.name = name
        self.rng = np.random.default_rng(zlib.crc32(name.encode()))
        self.t = clock(length)
        self.x = np.zeros_like(self.t)

    def add(self, at, x):
        # Reflection tails and the record's delayed notes wrap into the next bar.
        i = round(at * SR) % len(self.x)
        n = min(len(self.x) - i, len(x))
        self.x[i:i+n] += x[:n]
        if n < len(x):
            self.x[:len(x)-n] += x[n:]

    def air(self, at, dur, low, high, amp, rise=.07, curve=2., flutter=0.):
        t = clock(dur)
        x = unit(band(self.rng.normal(size=len(t)), low, high))
        env = smooth(t / rise) * np.maximum(0., 1. - t / dur) ** curve
        if flutter:
            env *= .74 + .26 * np.sin(TAU * flutter * t + .14 * np.sin(t * 27.))
        self.add(at, x * amp * env)

    def tone(self, at, dur, hz, amp, fall=5., rise=.008, end=None, color=(1., .23, .07), wobble=0.):
        t = clock(dur)
        phase = hz * t + (0 if end is None else (.5 * (end - hz) / dur) * t * t)
        phase += wobble * np.sin(t * 27.)
        wave = np.zeros_like(t)
        for i, part in enumerate(color):
            f, a = part if isinstance(part, tuple) else (i + 1, part)
            if f * max(hz, end or hz) < SR * .43:
                wave += a * np.sin(TAU * (f * phase + self.rng.uniform(-.01, .01))) * np.exp(-t * fall * (1 + i*.37) / dur)
        self.add(at, wave * amp * smooth(t / rise) * smooth((dur - t) / min(.14, dur*.18)))

    def drop(self, at, hz, amp):
        self.air(at, .046, 700, 5900, .22 * amp, .002)
        self.tone(at + .006, .083, hz, amp, 6., .0019, hz * 1.54, (1., .09))

    def knock(self, at, hz, amp, material="wood"):
        inharmonic = {"wood": (1., (1.64, .42), (2.81, .27), (4.53, .12)),
                      "metal": (1., (2.71, .57), (4.16, .27), (5.45, .13)),
                      "ceramic": (1., (1.34, .46), (2.37, .29), (3.57, .15))}
        self.air(at, .056, 430, 6100, amp*.48, .0014)
        self.tone(at, .19 if material == "wood" else .63, hz, amp, rise=.0017, color=inharmonic[material])

    def fire(self, at, dur, amp):
        self.air(at, dur, 91, 515, amp, .27, .8)
        self.air(at, dur, 590, 3900, amp*.12, .27, .97)
        for _ in range(round(6.5*dur)):
            delay = self.rng.random() * dur
            s = at + delay
            gain = amp * self.rng.uniform(.12, 1.3) * min(1., delay*5, (dur-delay)*3)
            self.air(s, self.rng.uniform(.013, .058), 520, self.rng.uniform(2400, 7500), gain, .001, 3.)
            self.tone(s, .04, self.rng.uniform(200, 460), 1.3 * gain, 7., .0015, 120.)

    def field(self, name, start, low, high, gain):
        x = read_mono(FIELDS / (name + ".ogg"), start, len(self.t)/SR + .05)
        self.x += unit(band(x[:len(self.t)], low, high)) * gain

    def room(self, decay, amount, cutoff=5800):
        # Diffuse tail with a few separate early returns. Never start the IR at zero delay.
        t = clock(decay)
        ir = band(self.rng.normal(size=len(t)), 135, cutoff)
        ir *= smooth((t-.014)/.031) * np.exp(-6.5*t / decay)
        ir *= amount / np.linalg.norm(ir)
        for delay, gain in ((.022,.69), (.041,.48), (.071,-.31)):
            ir[round(delay*SR)] += gain * amount
        tail = signal.oaconvolve(self.x, ir)
        self.x += tail[:len(self.t)]
        self.x[:len(tail)-len(self.t)] += tail[len(self.t):]

    def render(self, target, overlap=0., loop=False):
        x = band(self.x, 49, 10000)
        if overlap:
            # Equal-power handoff between unrelated pieces of natural sound. The
            # actual file seam is now between adjacent samples from the same take.
            n = round(SR * overlap)
            curve = np.linspace(0, math.pi*.5, n)
            x[n:2*n] = x[-n:] * np.cos(curve) + x[n:2*n] * np.sin(curve)
            x = x[n:-n]
            loop = True
        edge = round(SR * (.012 if loop else .016))
        fade = np.sin(np.linspace(0, math.pi/2, edge)) ** 2
        x[:edge] *= fade
        x[-edge:] *= fade[::-1]
        x *= 10 ** ((target - level(x)) / 20)
        # Soft headroom for brief knocks, then a hard limit on the encoded peak.
        x = .61 * np.tanh(x / .61)
        path = OUT / (self.name + ".ogg")
        ffmpeg("-y", "-f", "f32le", "-ar", str(SR), "-ac", "1", "-i", "-", "-map_metadata", "-1",
               "-c:a", "libvorbis", "-q:a", "3" if self.name == "record" else "2", "-fflags", "+bitexact",
               str(path), source=x.astype("<f4").tobytes())
        decoded = read_mono(path)
        seam = db(abs(float(decoded[0]) - float(decoded[-1])))
        peak = db(np.max(np.abs(decoded)))
        measured = level(decoded)
        if peak > -1.5 or measured < target - 4 or measured > target + 1 or seam > -41:
            raise ValueError(f"{self.name}: peak={peak:.1f} level={measured:.1f} seam={seam:.1f}")
        return {"file":path.name, "seconds":round(len(decoded)/SR, 3), "loop":loop,
                "level":round(measured, 2), "peak_dbfs":round(peak, 2), "seam_jump_dbfs":round(seam, 2),
                "bytes":path.stat().st_size}


def beds():
    for id_, seconds in [("river",24.7), ("garden",21.3), ("rain",23.8), ("leaves",27.4),
                         ("coals",21.9), ("alpine",22.8), ("wake",28.5), ("halyard",19.7),
                         ("deep",24.1), ("vent",18.3), ("drive",22.6), ("traffic",29.7),
                         ("silk",21.6), ("sand",24.4), ("grotto",22.2), ("reeds",20.7)]:
        s = Stem(id_, seconds + 4.)
        r = s.rng
        t = s.t
        if id_ == "river":
            s.field("mountain_stream", 92, 88, 5500, .46)
            s.field("ocean_waves", 142, 130, 1700, .71)
        elif id_ == "garden":
            s.field("forest_wind", 104, 175, 4150, .91)
            s.field("summer_night", 47, 930, 6700, .24)
        elif id_ == "rain":
            s.field("gentle_rain", 97, 120, 8500, 1.)
            for a in r.uniform(0, seconds+3.6, 30):
                s.drop(a, r.uniform(490, 1470), r.uniform(.32,1.45))
        elif id_ == "leaves":
            s.field("forest_wind", 242, 90, 7900, 1.)
            for a in r.uniform(1., seconds+1., 12):
                s.air(a, r.uniform(.57, 1.53), 1070, 6200, r.uniform(.07,.29), .33, 1.)
        elif id_ == "coals":
            s.field("forest_wind", 65, 90, 340, .43)
            for a in np.arange(0., seconds+2., 2.2):
                s.fire(a, 3.4, .94)
        elif id_ == "alpine":
            s.field("forest_wind", 305, 76, 720, 1.)
            for a in [1., 10., 19.]:
                s.air(a, 7.2, 270, 369, .72, 3., .85)
        elif id_ == "wake":
            s.field("ocean_waves", 237, 76, 7400, 1.)
        elif id_ == "halyard":
            s.field("forest_wind", 164, 94, 1510, .85)
            s.field("ocean_waves", 560, 66, 394, .59)
        elif id_ == "deep":
            s.field("ocean_waves", 407, 68, 262, 1.)
            s.field("mountain_stream", 202, 168, 620, .24)
            s.room(1.4, .33, 1150)
        elif id_ == "vent":
            s.x += unit(band(r.normal(size=len(t)), 81, 690)) * (.78 + .08*np.sin(.67*t))
            s.x += unit(band(r.normal(size=len(t)), 1120, 2380)) * .069
        elif id_ == "drive":
            s.x += unit(band(r.normal(size=len(t)), 78, 235)) * (.65 + .15*np.sin(.93*t))
            for f, v in [(82.4,.22),(123.5,.32),(164.87,.13),(248.1,.06)]:
                s.x += v*np.sin(TAU*f*t + .34*np.sin(.7*t))
        elif id_ == "traffic":
            s.field("distant_city", 193, 81, 3650, 1.)
        elif id_ == "silk":
            s.field("forest_wind", 123, 150, 1840, .74)
            for a in r.uniform(0., seconds+1., 17):
                s.air(a, r.uniform(.19,.98), 680, 3450, r.uniform(.2,.52), .092, 1.1)
        elif id_ == "sand":
            s.field("forest_wind", 381, 83, 830, .87)
            s.field("summer_night", 86, 2170, 5910, .087)
        elif id_ == "grotto":
            s.field("mountain_stream", 142, 94, 2310, 1.)
            s.field("ocean_waves", 281, 71, 365, .49)
            s.room(2.3,.43, 2850)
        elif id_ == "reeds":
            s.field("summer_night", 147, 431, 5320, .27)
            s.field("forest_wind", 272, 128, 3800, .69)
        yield s.render(-24, overlap=2.)


def call(s, at, pitch, amp):
    for d, v, f, end, a in [(0., .124, 1., 1.38, .69), (.165, .224, 1.27, .92, 1.), (.46,.1,.95,1.18,.48)]:
        s.tone(at+d, v, pitch*f, amp*a, 1.6, .029, pitch*end, (1.,.31), .14)


def events():
    lengths = {"scholar_studio":11, "tea_house":18, "sun_temple":15, "tree_house":10,
               "crystal_cave":16, "deep_sea":22, "desert_tent":14, "starship":18,
               "city_loft":16, "snow_cabin":20, "captains_cabin":10}
    for id_, dur in lengths.items():
        s = Stem("event_" + id_, dur)
        r = s.rng
        if id_ == "deep_sea":
            # A pair of breath-like, gently bending calls over the wake.
            s.air(0., dur, 66, 257, .71, 9., .92)
            for a, base, rise in [(4.4,226.,155.), (9.2,218.,201.), (13.1,253.,112.)]:
                u = clock(4.1) / 4.1
                hz = base + rise * (np.sin(u*math.pi)**1.5 - .24*u) + 2.8*np.sin(u*31.)
                wave = np.cumsum(hz) * TAU / SR
                s.add(a, (np.sin(wave) + .31*np.sin(2*wave)) * np.sin(math.pi*u)**2 * .44)
            for t, f, length, end in [(2.1,116,6.2,171), (7.7,168,4.7,103), (12.2,180,5.,113)]:
                s.tone(t, length, f, 1.21, 1.9, 1.8, end, (1., .66, .18, .12, .08), .027)
                s.tone(t+.22, length, f*2.014, .46, 1.97, 1.53, end*1.996, wobble=.031)
                s.air(t, length, 211, 530, .31, 1.78, .9)
            s.room(3.1, .71, 1530)
        elif id_ in ("starship", "city_loft"):
            s.air(.03, dur-.06, 72, 355, 1., 6.6, .91)
            s.air(1., dur-2., 280, 1390, .36, 6.3, 1.01)
            if id_ == "city_loft":
                rotor = TAU * (17.4*s.t - .072*s.t**2 + .04*np.sin(4.9*s.t))
                s.x *= .37 + 1.7*(.5+.5*np.sin(rotor))**3 + .21*np.cos(rotor*.5)
                s.tone(.35, 14., 195, .4, 1.15, 5.8, 162)
            else:
                for f in (84, 125, 168.4):
                    s.tone(.23, 16., f, .61, 1.2, 7., f*.76, wobble=.019)
                for a in (10.9, 11.4):
                    s.knock(a, 137, .96, "metal")
                    s.air(a+.16, 1.52, 580, 1800, .32, .15)
            s.room(1.24,.27,2300)
        elif id_ == "tree_house":
            # The squirrel lands on the next post, then holds still for a look.
            for a in (1.24,2.57,3.91,8.18,9.72):
                s.air(a-.42,.61,386,2610,.38,.19,1.6)
                for b in (a,a+.064):
                    s.air(b,.16,480,3640,.45,.017,2.2,31)
                    s.knock(b,r.uniform(250,419),.37)
            s.air(4.51,1.27,513,3310,.29,.27,1.41,8.)
            s.air(5.42,.67,633,3720,.21,.23,1.6,5.)
            s.room(.63,.36)
        elif id_ == "snow_cabin":
            s.air(.12,19.6,94,426,.24,5.,.81)
            for a, gain in ((.2,1.),(.55,.54),(1.1,.36)):
                while a < dur - .57:
                    s.air(a,.42,310,1900,.33*gain,.056,1.82)
                    s.air(a+.015,.34,110,420,.52*gain,.043)
                    s.knock(a+.025, r.uniform(139,203), .21*gain)
                    a += r.uniform(.31,.46)
                    if 7.1 < a < 12.4:
                        a = 12.4 + r.uniform(0.,.32)
            for a in (8.36,10.21):
                s.air(a,.93,273,1360,.24,.22,1.4)
            s.room(.62,.34,2100)
        elif id_ in ("scholar_studio","sun_temple"):
            # Match the wing hinge and the longer beat/glide cycle in motion.gdshaderinc.
            s.air(.1,dur-.2,280,1510,.23,3.8,.97)
            for i in range(1 if id_=="scholar_studio" else 4):
                phase = r.uniform(0.,TAU) if i else 0.
                for a in np.arange(.3+phase/6.65,dur-.74,TAU/6.65):
                    gain = .41+.59*smooth((math.sin(a*1.86+phase*.37)+.4)/.98)
                    s.air(a,.63,151,894,.32*gain,.182,1.31)
                    s.air(a+.06,.44,940,3670,.182*gain,.152,1.47)
                if i:
                    call(s, r.uniform(3.,11.),r.uniform(1200,1800),.36)
            s.room(1.54,.47)
        elif id_ == "captains_cabin":
            for a in (2.,5.,8.):
                s.air(a-.43,.91,212,4800,.34,.19,1.1)
                s.air(a+.25,1.54,116,3170,.64,.059)
                for j in range(27):
                    s.drop(a+.28+r.random()**2*.77,r.uniform(290,1600),r.uniform(.18,.58))
            s.room(.8,.17)
        elif id_ == "desert_tent":
            s.air(.16,13.6,72,556,.94,4.,1.11)
            for a in r.uniform(1.,11.4,14):
                s.air(a,1.49,1370,5210,.12,.29,1.31)
                s.tone(a,1.2,r.uniform(370,749),.21,3.6,.23,r.uniform(192,291))
            s.room(1.23,.3)
        elif id_ == "tea_house":
            for a in (3.4, 8.1, 12.2):
                s.air(a,4.9,310,2460,.33,1.21,1.1)
                call(s,a+1.58,r.uniform(1260,1630),.18)
            for i,f in enumerate((293.67,440.,659.25)):
                s.tone(3.8+.82*i,9.5,f,.18,2.7,2.36, f*.999)
            s.room(1.53,.39)
        elif id_ == "crystal_cave":
            for a in (.2,1.9,3.,4.2,5.,5.94,6.27,7.83,8.4,9.9,10.2,11.7):
                f = r.choice([293.7,440.,493.9,659.3,880.,1108.7])
                s.drop(a,f*.72,.96)
                s.tone(a+.08,3.74,f,.39,5.3,.09,f*1.002,(1.,(2.01,.27),(3.87,.18)))
            s.room(3.7,.83)
        s.x *= np.sin(math.pi*s.t/dur)**.69
        quiet = id_ in ("tree_house","snow_cabin","scholar_studio","sun_temple")
        yield s.render(-24.5 if quiet else -21.5)


def ink():
    # Match Keepsakes._scholar: after the initial reach, 23% of each
    # 420 ms movement is a lift. Only sound the part touching the paper.
    s = Stem("ink", 2.18)
    t = clock(.42 * .77)
    u = t / (.42 * .77)
    speed = 4 * u * (1 - u)  # derivative of the smoothstep nib path
    for i, (weight, attack, release) in enumerate(((.91,.17,.40), (.62,.24,.48),
                                                   (1.,.29,.23), (.74,.14,.37))):
        # Soft fibres sliding under pressure, with a finer dry edge as
        # the brush picks up speed. No pitched attack or periodic tremolo.
        fibres = unit(band(s.rng.normal(size=len(t)), 720, 1920, 3))
        tooth = unit(band(s.rng.normal(size=len(t)), 1740, 3960, 3))
        # Sample the grain by distance along the stroke: fewer tiny catches
        # as the hairs slow down at either end of the mark.
        grain = np.interp(smooth(u), np.linspace(0, 1, 36), s.rng.uniform(.38, 1.24, 36))
        pressure = smooth(u / attack) * smooth((1 - u) / release)
        stroke = .68 * fibres + tooth * (.17 + .45 * weight * speed)
        s.add(.26 + .42 * (i + .23), stroke * grain * pressure * weight)
    s.room(.18, .08, 2700)
    return s.render(-35.)


def actions(take=0):
    if not take:
        yield ink()
    lengths = {"feed":1.94,"log":2.6,"coffee":1.81,"tap":1.34,"chart":1.23,
               "shade":1.8,"tea":2.38,"chime":3.7,"bird":2.1,"crystal":2.48,"lantern":1.2,
               "coal":2.34,"wheel":1.76,"harp":1.94, "twig":1.42,"drip":2.5,"groan":2.36,
               "relay":.96,"bubbles":2.2,"swallow":1.98,"cloth":2.09, "spark":1.63}
    for key, dur in lengths.items():
        if take and key not in ("tea", "coffee", "tap", "log", "wheel", "coal"):
            continue
        s = Stem(f"{key}_{take}" if take else key, dur)
        r = s.rng
        if key in ("feed","twig"):
            s.air(.04,.43,830,4800,.41,.14,1.5,26.)
            for a in r.uniform(.36,.91,14):
                if key == "feed":
                    s.drop(a,r.uniform(461,1590),.66)
                else:
                    s.knock(a,r.uniform(283,711),.3)
        elif key in ("log","coal","spark"):
            if key == "log":
                s.knock(.05,270,.68)
                s.air(.22,.64,296,1200,.59,.29)
                s.knock(.79,171,1.33)
                s.knock(.891,218,.81)
            elif key == "coal":
                s.knock(.035,390,.53,"metal")
                s.air(.14,.59,320,3110,.34,.19,1.61,28.)
            start = {"log":.81,"coal":.26,"spark":.03}[key]
            s.fire(start,dur-start-.13,.66)
        elif key in ("tea","coffee"):
            s.knock(.03,1000 if key=="tea" else 683,.46,"ceramic")
            a = .38 if key=="tea" else .23
            n = dur - a - .51
            s.air(a,n,320,3200,.26,.16,.64,17.)
            for v in r.uniform(0,n,82):
                s.drop(a+v,r.uniform(270,1120)*(1+.5*v/n),r.uniform(.12,.47))
            s.knock(a+n+.083,798,.26,"ceramic")
        elif key == "tap":
            for a in (.04,(.203,.248,.171)[take]):
                s.knock(a,(459,413,493)[take],.89,"ceramic")
                s.tone(a,.63,187,.76,4.7,.003,177.)
        elif key in ("relay","chart","shade"):
            s.knock(.03,391,.49)
            if key == "shade":
                s.air(.11,1.28,120,1640,.63,.27,.71)
                s.tone(.12,1.2,188,.36,1.4,.26,236.)
                s.knock(1.31,263,.33)
            else:
                for a,f in [(.05,492),(.143,739)]:
                    s.tone(a,.46,f,.38,6.,.018,f*1.006)
        elif key in ("chime","crystal","harp"):
            for i,f in enumerate({"chime":[659,988,1318],"crystal":[493.88],
                                  "harp":[329.63]}[key]):
                a = .007+i*.24
                s.air(a,.047,1300,4800,.16,.003)
                parts = (1.,.6,.34,.16,.13,.09) if key=="harp" else (1.,(2.009,.26),(3.08,.11),(5.37,.06))
                s.tone(a,dur-a-.05,f,.54,6.,.007,color=parts)
                s.tone(a,dur-a-.04,f*1.003,.27,5.,.012,color=parts)
        elif key in ("bird","swallow"):
            call(s,.104,1310,.49)
            call(s,.93,1560,.37)
            s.air(.75,.71,680,2610,.17,.17,1.1,11.)
        elif key == "lantern":
            s.knock(.04,798,.47,"metal")
            s.air(.11,.86,112,798,.59,.13)
        elif key in ("wheel","groan"):
            for a in (.03,(.62,.53,.75)[take]):
                s.air(a,.64,130,1040,.51,.12,1.88,21.)
                s.tone(a,.49,183,.57,3.,.1,234.,(1.,.62,.2,.23,.08),.53)
                s.knock(a+.42,161,.63)
        elif key in ("drip","bubbles"):
            for a in ((.09,.73) if key=="drip" else r.uniform(.16,1.51,23)):
                s.drop(a,r.uniform(273,1060),r.uniform(.46,.86))
        elif key == "cloth":
            for a in (.05,.58):
                s.air(a,1.11,282,2130,.58,.32,1.68,9.)
        if key in ("drip","crystal","swallow","chime"):
            s.room(1.39,.59)
        else:
            s.room(.35,.24)
        yield s.render(-21. if not take else -22.)


def variations():
    for take in (1, 2):
        yield from actions(take)
    # Distant rainfall stays on the loop. The near excursions are sparse
    # impacts on an eave or a pane, with their own baked early reflections.
    for name, hz, decay in (("tile", 784, .34), ("pane", 1278, .23), ("canvas", 319, .18)):
        s = Stem(name, 2.8)
        for a in sorted(s.rng.uniform(.03, 2.12, 18)):
            s.air(a, .11, 740, 4300, .12, .004)
            s.tone(a, .23, hz*s.rng.uniform(.91, 1.09), s.rng.uniform(.08,.24), 8., .002)
        s.room(decay, .27, 4300)
        yield s.render(-26.)


def record():
    # Original eight bars in F. Soft tines, upright bass and brushed cymbal,
    # with a slightly late swung upper voice answering the piano chord.
    beat = 60 / 76
    s = Stem("record", 32*beat)
    bars = [
        (29,36,[53,57,60,64,67],[(1.66,72),(2.02,76),(3.1,74)]),
        (26,33,[53,57,60,64],[(.7,72),(1.04,69),(2.65,65)]),
        (31,38,[53,57,58,62],[(.02,67),(1.67,69),(2.,72)]),
        (36,28,[52,58,62,69],[(.7,74),(1.07,70),(2.,67),(3.63,64)]),
        (33,40,[55,60,64,71],[(.05,64),(2.,67),(2.66,69)]),
        (26,30,[54,60,64,69],[(.06,72),(1.66,69),(2.08,66),(3.,64)]),
        (31,38,[53,58,62,69],[(.06,65),(1.65,67),(2.,70),(3.,69)]),
        (36,28,[52,58,62,67],[(.68,67),(1.,62),(2.,64),(3.71,67)])]
    def note(n):
        return 440 * 2 ** ((n-69)/12.)
    def tine(at,n,gain,dur):
        f = note(n)
        s.tone(at,dur,f,gain,4.1,.012,color=(1.,.29,.084,.046))
        s.tone(at,dur*.93,f*1.0019,.39*gain,4.2,.01)
        s.tone(at,.17,f*3.97,.18*gain,5.,.003)
    for i, (root, fifth, chord, line) in enumerate(bars):
        start = i*beat*4
        for k,n in enumerate((root,fifth)):
            a = start+beat*2*k+.016
            s.tone(a,1.66,note(n),.57,3.8,.017,color=(1.,.81,.46,.21,.16,.11))
            s.air(a,.069,164,1560,.085,.002)
        for k in range(4):
            a = start+beat*k
            s.air(a,.45,3800,9200,.034,.01)
            s.air(a+.34,.44,880,6250,.039,.24,1.)
            if k%2:
                s.air(a,.24,740,7180,.049,.012)
                s.air(a+.66*beat,.14,4600,8700,.03,.012)
        for k,n in enumerate(chord):
            tine(start+.029+.017*k,n,.18,2.65)
            if i%2==0:
                tine(start+2.67*beat+.012*k,n,.106,1.24)
        for a,n in line:
            tine(start+a*beat+s.rng.uniform(.014,.04),n,s.rng.uniform(.22,.31),1.43)
    s.room(.94,.22,4200)
    yield s.render(-21.,loop=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parts = [beds, events, actions, record, variations]
    parser.add_argument("--only", choices=[p.__name__ for p in parts])
    args = parser.parse_args()
    OUT.mkdir(parents=True,exist_ok=True)
    REPORT.mkdir(parents=True,exist_ok=True)
    metrics = []
    for part in parts:
        if args.only and part.__name__ != args.only:
            continue
        for row in part():
            metrics.append(row)
            print(row["file"], row["level"], row["peak_dbfs"], row["seam_jump_dbfs"], flush=True)
    (REPORT / ((args.only or "levels")+".json")).write_text(json.dumps(metrics,indent=2),encoding="utf8")
    print(f"{len(metrics)} mono emitters, {sum(row['bytes'] for row in metrics):,} bytes")
