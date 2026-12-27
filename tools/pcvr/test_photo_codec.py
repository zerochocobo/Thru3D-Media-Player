"""Run Thru3D-Photo.exe over its own pipe. Pictures are made here; --samples adds a folder of real ones."""
import argparse
import base64
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zlib

import photo_codec
from isolation import ROOT, safe

OPEN, NEXT, RESET, FIT, HEIF, PACK, INSV = 1, 2, 3, 4, 5, 6, 7
# One 64x64 HEVC picture each, made with x265: red, green, blue, yellow. They share their settings.
HVCC = base64.b64decode("AQQIAAAAn6gAAAAAHvAA/P34+AAADwOgAAEAF0ABDAH//wQIAAADAJ+oAAADAAAeugJAoQABACpCAQEECAAAAwCfqAAAAwAAHqAggQWW6kky"
                        "vAW4EBAwIAAAAwAgAAADACGiAAEAB0QBwXKwIkA=")
TILES = [base64.b64decode(text) for text in ("AAAAGigBrwT4QTJTN/6NSX//5lX7//Hx3qNN8634", "AAAAGigBrwT4QTJS2nxAKf//Ke///8HPeo03zrfg",
                                             "AAAAGigBrwT4QTJTN/85lh1/9zc///qDeo03zrfg", "AAAAGigBrwT4QTJS2n817x//90O/v/ozeo03zrfg")]
COLORS = [(255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0)]


class Codec:
    def __init__(self, program):
        self.child = subprocess.Popen([str(program)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                      creationflags=subprocess.CREATE_NO_WINDOW)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.child.stdin.close()
        try:
            assert self.child.wait(10) == 0, self.child.returncode
        finally:
            self.child.kill()
            self.child.stdout.close()

    def call(self, op, body=b""):
        self.child.stdin.write(struct.pack("<II", len(body), op) + body)
        self.child.stdin.flush()
        size, code = struct.unpack("<II", self.child.stdout.read(8))
        return code, self.child.stdout.read(size)

    def open(self, data, edge=2048):
        code, body = self.call(OPEN, struct.pack("<II", edge, 0) + data)
        return struct.unpack("<5q", body) if code == 1 else code

    def next(self):
        code, body = self.call(NEXT)
        if code != 1:
            return code
        return struct.unpack("<iii", body[:12]) + (body[16:],) if body else None


def gif(width, height, frames, delay, loops):
    colors = [(230, 26, 26), (26, 230, 26), (26, 26, 230)] + [(0, 0, 0)] * 125
    out = b"GIF89a" + struct.pack("<HHBBB", width, height, 0xF6, 0, 0) + b"".join(bytes(c) for c in colors)
    if loops is not None:
        out += b"\x21\xff\x0bNETSCAPE2.0\x03\x01" + struct.pack("<H", loops) + b"\0"
    for f in range(frames):
        out += b"\x21\xf9\x04\0" + struct.pack("<H", delay) + b"\0\0" + b"\x2c" + struct.pack("<HHHHB", 0, 0, width, height, 0) + b"\x07"
        codes = b"".join((b"\x80" if i % 120 == 0 else b"") + bytes([f % 3]) for i in range(width * height)) + b"\x81"
        out += b"".join(bytes([len(codes[i:i + 255])]) + codes[i:i + 255] for i in range(0, len(codes), 255)) + b"\0"
    return out + b";"


def png(width, height, rows, extra=b"", alpha=False):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6 if alpha else 2, 0, 0, 0)) + extra
            + chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b""))


def box(kind, *parts):
    data = b"".join(parts)
    return struct.pack(">I", 8 + len(data)) + kind + data


def heic(eyes=1, turn=None, mirror=None, crop=None, disparity=None, focal=None, swapped=False):
    """Every eye is 120x60, cut from two tiles beside each other: red and green, then blue and yellow."""
    shared = [box(b"hvcC", HVCC), box(b"ispe", struct.pack(">III", 0, 64, 64)), box(b"ispe", struct.pack(">III", 0, 120, 60)),
              box(b"colr", b"nclx", struct.pack(">HHHB", 1, 13, 6, 128))]
    own = [3, 4]
    if crop:
        shared.append(box(b"clap", struct.pack(">IIIIiIiI", crop[0], 1, crop[1], 1, crop[2], 1, crop[3], 1)))
        own.append(len(shared))
    if turn is not None:
        shared.append(box(b"irot", bytes([turn])))
        own.append(len(shared))
    if mirror is not None:
        shared.append(box(b"imir", bytes([mirror])))
        own.append(len(shared))
    if focal is not None:
        shared.append(box(b"uuid", bytes.fromhex("22cc04c7d6d94e079d904eb6ecbaf3a3"), struct.pack(">Iiii", 16 << 8, round(focal * 65536), 32768, 32768)))
        own.append(len(shared))
    if disparity is not None:
        shared.append(box(b"uuid", bytes.fromhex("de22508536cb436587432f8705e7c78a"), struct.pack(">i", disparity)))
    items, places, links, use, media = [], [], [], [], b""
    for eye in range(eyes):
        for tile in (0, 1):
            data = TILES[eye * 2 + tile]
            items.append((eye * 10 + tile + 1, b"hvc1"))
            places.append((eye * 10 + tile + 1, 0, len(media), len(data)))
            use.append((eye * 10 + tile + 1, [1, 2]))
            media += data
        items.append((eye * 10 + 5, b"grid"))
        places.append((eye * 10 + 5, 1, eye * 8, 8))
        use.append((eye * 10 + 5, own))
        links.append(box(b"dimg", struct.pack(">HHHH", eye * 10 + 5, 2, eye * 10 + 1, eye * 10 + 2)))
    if disparity is not None:
        use.append((99, [len(shared)]))

    def meta(start):
        where = b"".join(struct.pack(">HHHHII", i, method, 0, 1, at + (0 if method else start), size) for i, method, at, size in places)
        parts = [struct.pack(">I", 0), box(b"hdlr", bytes(8), b"pict", bytes(13)), box(b"pitm", struct.pack(">IH", 0, 5)),
                 box(b"iinf", struct.pack(">IH", 0, len(items)), *(box(b"infe", struct.pack(">BBHHH", 2, 0, 0, i, 0), kind, b"\0") for i, kind in items)),
                 box(b"iloc", struct.pack(">IBBH", 1 << 24, 0x44, 0, len(places)), where), box(b"iref", bytes(4), *links),
                 box(b"iprp", box(b"ipco", *shared), box(b"ipma", struct.pack(">II", 0, len(use)), *(struct.pack(">HB", i, len(p)) + bytes(p) for i, p in use))),
                 box(b"idat", struct.pack(">BBBBHH", 0, 0, 0, 1, 120, 60) * eyes)]
        if eyes == 2:
            pair = (15, 5) if swapped else (5, 15)
            parts.append(box(b"grpl", box(b"ster", struct.pack(">IIIII", 0, 99, 2, *pair))))
        return box(b"meta", *parts)
    head = box(b"ftyp", b"heic", bytes(4), b"mif1heic")
    return head + meta(len(head) + len(meta(0)) + 8) + box(b"mdat", media)


def check_insv(program, files):
    """Insta360 photos: a panorama marked as one, or nothing. Real ones only, from --samples."""
    def ask(codec, data, edge=1024):
        return codec.call(INSV, struct.pack("<II", edge, 0) + data)
    with Codec(program) as codec:
        assert ask(codec, bytes(4096)) == (1, b"") and ask(codec, b"\xff\xd8" + bytes(4000) + b"8db42d694ccc418790edff439fe026bf") == (1, b"")
        for path in files:
            data = path.read_bytes()
            code, made = ask(codec, data)
            assert code == 1 and made[:2] == b"\xff\xd8" and b'GPano:ProjectionType="equirectangular"' in made[:70000], path.name
            assert codec.call(FIT, struct.pack("<II", 1024, 1 << 24) + made)[1][:8] == struct.pack("<ii", 1024, 512), path.name
            # Its own picture is a panorama already; without its trailer a photo is the picture it is; damage ends nothing.
            assert ask(codec, made) == (1, b"") and ask(codec, data[:-40]) == (1, b"")
            broken = bytearray(data)
            broken[len(data) // 3:len(data) // 3 + 20000] = bytes(20000)
            assert ask(codec, bytes(broken))[0] in (1, 3)


def check_heif(program):
    eyes = []

    def ask(codec, data, edge=16384, both=1):
        code, body = codec.call(HEIF, struct.pack("<II", edge, both) + data)
        if code != 1:
            return code, None, None
        width, height, facts, disparity, view = struct.unpack("<iiIhH", body[:16])
        stereo = facts & 1
        eyes.append((facts >> 1 & 32767, facts >> 16))  # one eye as the camera made it

        def color(x, y):
            at = 16 + (y * width + x) * 4
            return min(range(4), key=lambda i: sum(abs(a - b) for a, b in zip(COLORS[i], body[at:at + 3])))
        for i in range(16, len(body), 4 * 997):
            near = min(max(abs(a - b) for a, b in zip(c, body[i:i + 3])) for c in COLORS)
            assert near < 90 and body[i + 3] == 255, body[i:i + 4]
        return (width, height, stereo, disparity, view), color, body
    with Codec(program) as codec:
        info, at, body = ask(codec, heic())
        assert info == (120, 60, 0, 0, 0) and (at(20, 30), at(100, 30)) == (0, 1), info
        for i, want in ((20, COLORS[0]), (100, COLORS[1])):
            got = body[16 + (30 * 120 + i) * 4:][:3]
            assert max(abs(a - b) for a, b in zip(got, want)) <= 6, tuple(got)
        # The stereo group names the eyes; the primary picture and the order of the items do not.
        info, at, _ = ask(codec, heic(2, disparity=-250, focal=.5))
        assert info == (240, 60, 1, -250, 9000) and [at(x, 30) for x in (20, 100, 140, 220)] == [0, 1, 2, 3], info
        info, at, _ = ask(codec, heic(2, swapped=True))
        assert info == (240, 60, 1, 0, 0) and [at(x, 30) for x in (20, 100, 140, 220)] == [2, 3, 0, 1], info
        info, at, _ = ask(codec, heic(2, disparity=100), both=0)
        assert info[:3] == (120, 60, 0) and (at(20, 30), at(100, 30)) == (0, 1), info
        info, _, _ = ask(codec, heic(2), edge=120)
        assert info[:2] == (120, 30) and set(eyes) == {(120, 60)}, (info, eyes)
        for turn, size, first, last in ((1, (60, 120), 1, 0), (2, (120, 60), 1, 0), (3, (60, 120), 0, 1)):
            info, at, _ = ask(codec, heic(turn=turn))
            assert info[:2] == size and (at(5, 5), at(size[0] - 6, size[1] - 6)) == (first, last), (turn, info)
        info, at, _ = ask(codec, heic(mirror=1))
        assert (at(20, 30), at(100, 30)) == (1, 0)
        info, at, _ = ask(codec, heic(mirror=0))
        assert (at(20, 30), at(100, 30)) == (0, 1)
        info, at, _ = ask(codec, heic(crop=(50, 40, 35, 0)))
        assert info[:2] == (50, 40) and at(2, 2) == at(47, 37) == 1, info
        good = heic(2, disparity=-250)
        for size in (12, 40, 200, len(good) // 2, len(good) - 20):
            assert ask(codec, good[:size])[0] in (2, 3), size
        for i in range(28, len(good), 7):
            code, _ = codec.call(HEIF, struct.pack("<II", 16384, 1) + good[:i] + bytes([good[i] ^ 0xFF]) + good[i + 1:])
            assert code in (1, 2, 3), (i, code)
        assert ask(codec, good)[0][:3] == (240, 60, 1)


def check_moving(program):
    with Codec(program) as codec:
        assert codec.open(gif(64, 48, 3, 7, 0)) == (3, 64, 48, 3, 0)
        first = [codec.next() for _ in range(3)]
        assert [f[:3] for f in first] == [(64, 48, 70000)] * 3
        assert [f[3][:4] for f in first] == [b"\xe6\x1a\x1a\xff", b"\x1a\xe6\x1a\xff", b"\x1a\x1a\xe6\xff"]
        assert codec.next() is None and codec.call(RESET) == (1, b"") and codec.next() == first[0]
        assert codec.open(gif(640, 480, 2, 5, 1), 128) == (3, 640, 480, 2, 2)
        assert codec.next()[:2] == (128, 96)


def check_damage(program):
    good = gif(64, 48, 3, 7, 0)
    with Codec(program) as codec:
        # One process survives every one of these, and still opens a good picture.
        for data in (good[:-400], b"GIF89a" + b"\xff" * 400, b"RIFF\0\0\0\0WEBPVP8X" + bytes(60), bytes(4096), b"x" * 40,
                     struct.pack(">I", 24) + b"ftypavif\0\0\0\0avifmif1" + bytes(200)):
            assert codec.open(data) in (2, 3), data[:16]
            assert codec.next() == 3
        assert codec.open(good)[0] == 3 and codec.next()[:2] == (64, 48)
        assert codec.call(FIT, struct.pack("<II", 100000, 1) + good)[0] == 3


def check_large(program):
    width, height = 3000, 2000
    row = b"\0" + b"\xf0\x20\x20" * (width // 2) + b"\x20\x20\xf0" * (width // 2)
    data = png(width, height, row * height)
    with Codec(program) as codec:
        code, body = codec.call(FIT, struct.pack("<II", 16384, 8192 * 8192) + data)
        assert code == 1 and struct.unpack("<ii", body[:8]) == (width, height) and body[16:20] == b"\xf0\x20\x20\xff"
        code, body = codec.call(FIT, struct.pack("<II", 1500, 8192 * 8192) + data)
        assert code == 1 and struct.unpack("<ii", body[:8]) == (1500, 1000)
        assert body[16 + 1499 * 4:16 + 1500 * 4] == b"\x20\x20\xf0\xff"
        code, body = codec.call(FIT, struct.pack("<II", 16384, 1500000) + data)
        assert code == 1 and struct.unpack("<ii", body[:8]) == (1500, 1000)


def texel(data, width, x, y):
    """One pixel of a BC7 level that only uses mode 6."""
    block = int.from_bytes(data[(y // 4 * ((width + 3) // 4) + x // 4) * 16:][:16], "little")
    assert block & 127 == 64
    at = y % 4 * 4 + x % 4
    place = block >> 65 & 7 if at == 0 else block >> (64 + at * 4) & 15
    weight = (0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64)[place]
    ends = [[(block >> (7 + c * 14 + e * 7) & 127) * 2 + (block >> (63 + e) & 1) for c in range(4)] for e in (0, 1)]
    return tuple((a * (64 - weight) + b * weight + 32) >> 6 for a, b in zip(*ends))


def check_pack(program):
    """As a graphics card keeps it: every level is there, and shows the picture."""
    width, height = 1027, 514
    color = lambda x, y: (x * 255 // width, y * 255 // height, 255 if x // 64 % 2 else 30)
    rows = b"".join(b"\0" + b"".join(bytes(color(x, y)) for x in range(width)) for y in range(height))
    with Codec(program) as codec:
        code, body = codec.call(PACK, struct.pack("<II", 16384, 1 << 28) + png(width, height, rows))
        assert code == 1 and struct.unpack("<iii", body[:12]) == (width, height, 11)
        at, w, h, scale = 16, width, height, 1
        for level in range(11):
            data = body[at:at + (w + 3) // 4 * ((h + 3) // 4) * 16]
            for x, y in [(1, 1), (w // 2, h // 3), (w - 1, h - 1)] if level < 4 else [(0, 0)]:
                r, g, b, a = texel(data, w, x, y)
                want = color(min(x * scale + scale // 2, width - 1), min(y * scale + scale // 2, height - 1))
                assert a == 255 and (level > 3 or abs(r - want[0]) < 9 and abs(g - want[1]) < 9 and abs(b - want[2]) < 60), (level, x, y, (r, g, b), want)
            at += len(data)
            w, h, scale = max(1, w // 2), max(1, h // 2), scale * 2
        assert at == len(body)
        code, body = codec.call(PACK, struct.pack("<II", 512, 1 << 28) + png(width, height, rows))
        assert code == 1 and struct.unpack("<iii", body[:12]) == (512, 256, 10)
        assert codec.call(PACK, struct.pack("<II", 16384, 1 << 28) + b"not a picture at all")[0] == 3
        clear = bytearray(png(64, 64, (b"\0" + b"\x40\x50\x60\xff" * 64) * 63 + b"\0" + b"\x40\x50\x60\xff" * 63 + b"\x40\x50\x60\x80", alpha=True))
        assert codec.call(PACK, struct.pack("<II", 16384, 1 << 28) + clear)[0] == 3 # the room shows through it
        assert codec.call(PACK, struct.pack("<II", 16384, (1 << 28) + 4) + png(width, height, rows))[0] == 3


def check_samples(program, folder):
    kinds = {"AVIF": 1, "WEBP": 2, "GIF": 3, "APNG": 4, "RAW": 5}
    known = folder / "samples-20261011.json"
    if known.is_file():
        for item in json.loads(known.read_text(encoding="utf-8"))["files"]:
            with Codec(program) as codec:
                code, body = codec.call(HEIF, struct.pack("<II", 16384, 1) + (folder / item["file"]).read_bytes())
            assert code == 1, item["file"]
            width, height, facts, *rest = struct.unpack("<iiIhH", body[:16])
            info = (width, height, facts & 1, *rest)
            print("HEIC", item["file"], info)
            if "eye_size" in item:
                assert info[:3] == (item["eye_size"][0] * 2, item["eye_size"][1], 1) and info[3] == round(item["disparity"] * 10000), info
            else:
                assert not info[2]
        return
    for path in sorted(p for p in folder.rglob("*") if p.is_file() and p.parent.name in (*kinds, "Invalid", "Unsupported")):
        group = path.parent.name
        with Codec(program) as codec:
            info = codec.open(path.read_bytes(), 2048)
            frames = []
            while group in kinds and isinstance(info, tuple) and len(frames) < 400:
                frame = codec.next()
                if not isinstance(frame, tuple):
                    assert frame is None, (path.name, frame)
                    break
                frames.append(frame[:3])
            print(group, path.name, info, len(frames), frames[:1])
            if group in kinds:
                assert isinstance(info, tuple) and info[0] == kinds[group] and frames, path.name
                assert len(frames) == info[3] or info[3] == 1, path.name
            else:
                assert info in (2, 3) or codec.next() in (2, 3), path.name


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", type=Path)
    parser.add_argument("--samples", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=safe(ROOT / "build/pcvr")) as temporary:
        if args.stage:
            program = safe(args.stage.resolve() / "inference" / photo_codec.PROGRAM)
        else:
            import ffmpeg_runtime
            photo_codec.build(Path(temporary))
            ffmpeg_runtime.install(Path(temporary), set(ffmpeg_runtime.FILES))
            program = Path(temporary) / photo_codec.PROGRAM
        for case in (check_moving, check_damage, check_large, check_pack, check_heif):
            case(program)
            print("PASS", case.__name__)
        check_insv(program, sorted(args.samples.rglob("*.insp")) if args.samples else [])
        print("PASS check_insv")
        if args.samples:
            check_samples(program, args.samples)
            print("PASS check_samples")
    sys.exit(0)
