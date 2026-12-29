"""Small films and discs with sound and subtitles in several languages, for test_track_language.gd: disc_media.py SAMPLES OUT.

OUT/films has Film.mkv, whose own tracks have languages, and Bare.mkv, whose subtitles are only beside it.

OUT/bd/BDMV has two titles of one clip each and no menu. OUT/dvd/VIDEO_TS has one title, whose tables put the tracks in
another order than its stream. As on real discs the streams themselves carry no language, only the tables do.
Every sound is a tone of its own, named in TONES. Needs ffmpeg; SAMPLES holds synthetic-pgs.sup and synthetic-vob.idx."""
from pathlib import Path
import json
import struct
import subprocess
import sys

TONES = {"rus": 300, "eng": 500, "jpn": 700, "fra": 900, "zho": 1100, "eng2": 1300}
FILMS = {1: (12, ["rus", "eng", "jpn"], ["rus", "zho", "eng"]), 2: (8, ["fra", "zho"], ["fra"])}


def ffmpeg(*args): subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *map(str, args)], check=True)


def inputs(seconds, size, rate, tones):
    args = ["-f", "lavfi", "-i", "testsrc2=size=%s:rate=%s:duration=%d" % (size, rate, seconds)]
    for tone in tones: args += ["-f", "lavfi", "-i", "sine=frequency=%d:sample_rate=48000:duration=%d" % (TONES[tone], seconds)]
    return args


def sized(body, form="I"): return struct.pack(">" + form, len(body)) + body


def films(samples, out):
    root = out / "films"
    root.mkdir(parents=True, exist_ok=True)
    def cues(path, word): path.write_text("1\n00:00:00,200 --> 00:00:19,000\n%s\n" % word, encoding="utf-8"); return path
    own = [cues(out / ("%s.srt" % name), name) for name in ("inner-eng", "inner-chi")]
    ffmpeg(*inputs(20, "640x360", "24", ["rus", "eng", "jpn"]), "-i", own[0], "-i", own[1], *[v for i in range(6) for v in ("-map", i)],
           "-c:v", "libx264", "-preset", "ultrafast", "-g", 24, "-c:a", "aac", "-c:s", "srt", "-metadata:s:a:0", "language=rus",
           "-metadata:s:a:1", "language=eng", "-metadata:s:a:2", "language=jpn", "-metadata:s:s:0", "language=eng", "-metadata:s:s:1", "language=chi",
           "-disposition:a:0", "default", "-disposition:a:1", "original", "-disposition:a:2", 0, "-disposition:s:0", "default", "-disposition:s:1", 0, root / "Film.mkv")
    ffmpeg(*inputs(20, "640x360", "24", ["eng", "jpn"]), "-map", 0, "-map", 1, "-map", 2, "-c:v", "libx264", "-preset", "ultrafast", "-g", 24, "-c:a", "aac",
           "-metadata:s:a:0", "language=eng", "-metadata:s:a:1", "language=jpn", root / "Bare.mkv")
    cues(root / "Film.ja.srt", "beside-ja")
    for name in ("en", "ja", "zh"): cues(root / ("Bare.%s.srt" % name), "beside-" + name)


def bluray(samples, out):
    root = out / "bd/BDMV"
    for name in ("PLAYLIST", "CLIPINF", "STREAM"): (root / name).mkdir(parents=True, exist_ok=True)
    for number, (seconds, sounds, captions) in FILMS.items():
        clip = root / ("STREAM/%05d.m2ts" % number)
        args = inputs(seconds, "1280x720", "24", sounds)
        for _ in captions: args += ["-i", samples / "synthetic-pgs.sup"]
        maps = [v for i in range(1 + len(sounds)) for v in ("-map", "%d:%s" % (i, "a" if i else "v"))]
        for i in range(len(captions)): maps += ["-map", "%d:s" % (1 + len(sounds) + i)]
        ffmpeg(*args, *maps, "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-g", 24, "-bf", 0, "-c:a", "ac3", "-b:a", "192k",
               "-c:s", "copy", "-map_metadata", -1, "-t", seconds, "-f", "mpegts", "-mpegts_m2ts_mode", 1, clip)
        found = json.loads(subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts,pos,flags:stream=id",
                                           "-of", "json", str(clip)], check=True, capture_output=True).stdout)
        keys = [(int(p["pts"]), int(p["pos"]) // 192) for p in found["packets"] if "K" in p["flags"]]
        begin, packets = keys[0][0] // 2, clip.stat().st_size // 192
        video = b"\x05\x1b\x51\x30\0\0" # H.264, 720p, 24 frames
        rows = [(0x1011, video)] + [(0x1100 + i, b"\x05\x81\x31" + s.encode()) for i, s in enumerate(sounds)]
        rows += [(0x1200 + i, b"\x05\x90" + s.encode() + b"\0") for i, s in enumerate(captions)]
        # The clip: where it starts, what is in it, and where each key picture is.
        info = sized(b"\0\0\1\1" + bytes(4) + struct.pack(">II", 6000000, packets) + bytes(128) + sized(bytes(30), "H"))
        order = sized(b"\0\1" + struct.pack(">IBBHIII", 0, 1, 0, 0x1001, 0, begin, begin + seconds * 45000))
        program = sized(b"\0\1" + struct.pack(">IHBB", 0, 0x100, len(rows), 0) + b"".join(struct.pack(">H", pid) + about for pid, about in rows))
        coarse = b"".join(struct.pack(">II", i << 14 | pts >> 19 & 0x3fff, spn) for i, (pts, spn) in enumerate(keys))
        fine = b"".join(struct.pack(">I", 1 << 28 | (pts >> 9 & 0x7ff) << 17 | spn & 0x1ffff) for pts, spn in keys)
        table = b"\0\1" + (0x1011 << 80 | 1 << 66 | len(keys) << 50 | len(keys) << 32 | 14).to_bytes(12, "big") + struct.pack(">I", 4 + len(coarse)) + coarse + fine
        places, body = [], info
        for part in (order, program, sized(b"\0\1" + table), sized(b"")):
            places.append(40 + len(body)); body += part
        (root / ("CLIPINF/%05d.clpi" % number)).write_bytes(b"HDMV0200" + struct.pack(">5I", *places, 0) + bytes(12) + body)
        # The playlist: the clip from end to end, its tracks with their languages, one chapter.
        streams = bytes(2) + bytes([1, len(sounds), len(captions), 0, 0, 0, 0, 0]) + bytes(4)
        streams += b"".join(b"\x09\1" + struct.pack(">H", pid) + bytes(6) + about for pid, about in rows)
        item = b"%05dM2TS" % number + struct.pack(">HBII", 1, 0, begin, begin + seconds * 45000) + bytes(12) + sized(streams, "H")
        films = sized(struct.pack(">HHH", 0, 1, 0) + sized(item, "H"))
        marks = sized(struct.pack(">HBBHIHI", 1, 0, 1, 0, begin, 0xffff, 0))
        about = sized(b"\0\1" + bytes(12))
        (root / ("PLAYLIST/%05d.mpls" % number)).write_bytes(b"MPLS0200" + struct.pack(">III", 40 + len(about), 40 + len(about) + len(films), 0) +
                                                            bytes(20) + about + films + marks)
    (root / "index.bdmv").write_bytes(b"INDX0200" + struct.pack(">II", 78, 0) + bytes(24) + sized(bytes(34)) + sized(bytes(26)))


SECTOR = 2048
# What the tables say of each track: its language, whom it is for, and its number in the stream.
DVD_SOUNDS = [("ru", 1, 1, "rus"), ("en", 3, 0, "eng2"), ("en", 1, 2, "eng")]
DVD_CAPTIONS = [("en", 1), ("zh", 0)]


def dvd(samples, out, seconds=12):
    root = out / "dvd/VIDEO_TS"
    root.mkdir(parents=True, exist_ok=True)
    film = root / "VTS_01_1.VOB"
    tones = [tone for _, _, _, tone in sorted(DVD_SOUNDS, key=lambda s: s[2])]
    captions = [v for _ in DVD_CAPTIONS for v in ("-i", samples / "synthetic-vob.idx")]
    maps = [v for i in range(1 + len(tones)) for v in ("-map", "%d:%s" % (i, "a" if i else "v"))]
    for i in range(len(DVD_CAPTIONS)): maps += ["-map", "%d:s:0" % (1 + len(tones) + i)]
    ffmpeg(*inputs(seconds, "720x480", "30000/1001", tones), *captions, *maps, "-c:v", "mpeg2video", "-b:v", "2M", "-aspect", "16:9", "-g", 15,
           "-c:a", "ac3", "-b:a", "192k", "-c:s", "copy", "-map_metadata", -1, "-t", seconds, "-f", "dvd", film)
    last = film.stat().st_size // SECTOR - 1
    clock = bytes([0, 0, int(str(seconds), 16), 0xc0])
    pad = lambda data: data + bytes(-len(data) % SECTOR)

    def fill(size, fields):
        data = bytearray(size)
        for at, value in fields.items(): data[at:at + len(value)] = value
        return bytes(data)
    word, half = (lambda v: struct.pack(">I", v)), (lambda v: struct.pack(">H", v))
    listed = lambda rows, head: head + struct.pack(">HI", 0, 7 + len(rows)) + rows

    chapters = listed(word(12) + half(1) + half(1), half(1))
    sounds = b"".join(half(0x8000 | number << 8) for _, _, number, _ in DVD_SOUNDS)
    # For a 4:3 screen, a wide one, letterboxed and cut: only the wide number is right here.
    subs = b"".join(bytes([0x80 | 31, number, 31, 31]) for _, number in DVD_CAPTIONS)
    pgc = fill(0xec, {2: b"\1\1", 4: clock, 0xc: sounds, 0x1c: subs, 0xe4: struct.pack(">4H", 0, 0xec, 0xee, 0x106)})
    pgc += b"\1\0" + bytes(4) + clock + struct.pack(">4I", 0, 0, 0, last) + struct.pack(">HBB", 1, 0, 1)
    chain = listed(b"\x81\0\0\0" + word(16) + pgc, half(1))
    cells = listed(struct.pack(">HBBII", 1, 1, 0, 0, last), half(1))
    parts = [pad(b) for b in (chapters, chain, cells, word(7) + word(0))]
    places, at = [], 1
    for part in parts:
        places.append(at); at += len(part) // SECTOR
    # MPEG-2, NTSC, 16:9; AC-3 with a language, two channels.
    attributes = b"\x4c\0" + b"\0" + bytes([len(DVD_SOUNDS)])
    attributes += b"".join(b"\4\1" + lang.encode() + bytes([0, use, 0, 0]) for lang, use, _, _ in DVD_SOUNDS)
    attributes = attributes.ljust(0x55, b"\0") + bytes([len(DVD_CAPTIONS)]) + b"".join(b"\1\0" + lang.encode() + b"\0\1" for lang, _ in DVD_CAPTIONS)
    ifo = fill(SECTOR, {0: b"DVDVIDEO-VTS", 0xc: word(2 * at + last), 0x1c: word(at - 1), 0x21: b"\x11", 0x80: word(0x3d7), 0xc4: word(at),
                        0xc8: word(places[0]), 0xcc: word(places[1]), 0xe0: word(places[2]), 0xe4: word(places[3]), 0x200: attributes}) + b"".join(parts)
    for name in ("VTS_01_0.IFO", "VTS_01_0.BUP"): (root / name).write_bytes(ifo)

    titles = pad(listed(struct.pack(">BBHHBBI", 0, 1, 1, 0, 1, 1, 3 * 2), half(1)))
    known = pad(listed(word(12) + fill(356 + 6 * len(DVD_CAPTIONS), {0: word(355 + 6 * len(DVD_CAPTIONS)), 0x108: attributes}), half(1)))
    # What a player does first: go to title 1. It lies behind the table of the disc itself.
    first = fill(0xec, {0xe4: half(0xec)}) + struct.pack(">HHHH", 1, 0, 0, 15) + b"\x30\2\0\0\0\1\0\0"
    disc = fill(SECTOR, {0: b"DVDVIDEO-VMG", 0xc: word(5), 0x1c: word(2), 0x21: b"\x11", 0x26: struct.pack(">HHB", 1, 1, 1), 0x3e: half(1),
                         0x80: word(0x3ff + len(first)), 0x84: word(0x400), 0xc4: word(1), 0xd0: word(2), 0x400: first}) + titles + known
    for name in ("VIDEO_TS.IFO", "VIDEO_TS.BUP"): (root / name).write_bytes(disc)


if __name__ == "__main__":
    for make in (films, bluray, dvd): make(Path(sys.argv[1]), Path(sys.argv[2]))
