"""Drive Thru3D-Stereo.dll without the player: open, decode, seek, measure, save pictures."""
import argparse
import ctypes as c
import hashlib
import json
from pathlib import Path
import sys
import time

NO_TIME = -(1 << 63)
AGAIN, END = -11, -2
KINDS = {1: "mvc", 2: "mv-hevc", 3: "fs3d", 4: "title"}
READ = c.CFUNCTYPE(c.c_int, c.c_void_p, c.POINTER(c.c_uint8), c.c_int)
SEEK = c.CFUNCTYPE(c.c_int64, c.c_void_p, c.c_int64, c.c_int)
STOP = c.CFUNCTYPE(c.c_int, c.c_void_p)


def fields(text):
    kinds = {"i": c.c_int, "q": c.c_int64, "p": c.c_void_p, "u": c.c_uint}
    out = []
    for item in text.split():
        name, kind = item.split(":")
        out.append((name, kinds[kind] if kind in kinds else c.c_char * int(kind)))
    return out


class Open(c.Structure):
    _fields_ = [*fields("size:i request:i playlist:i threads:i opaque:p"), ("read", READ), ("seek", SEEK), ("cancelled", STOP)]


class Info(c.Structure):
    _fields_ = fields("kind:i streams:i video:i width:i height:i fps_num:i fps_den:i start:q duration:q seekable:i "
                      "baseline_um:i fov_millidegrees:i has_disparity:i disparity_ppm:i container:32")


class Stream(c.Structure):
    _fields_ = fields("type:i id:i disposition:i codec:32 format:24 tb_num:i tb_den:i start:q duration:q bit_rate:q frames:q "
                      "extra:p extra_size:i profile:i level:i coded_bits:i raw_bits:i width:i height:i sar_num:i sar_den:i "
                      "fps_num:i fps_den:i range:i primaries:i transfer:i matrix:i chroma:i rate:i channels:i block_align:i "
                      "frame_size:i initial_padding:i trailing_padding:i seek_preroll:i layout:64 tag:u")


class Packet(c.Structure):
    _fields_ = fields("stream:i size:i flags:i data:p pts:q dts:q duration:q position:q note:p note_size:i skip:p skip_size:i")


class Curve(c.Structure):
    _fields_ = [("pivots", c.c_int), ("pivot", c.c_int * 9), ("mixed", c.c_int * 8), ("order", c.c_int * 8),
                ("constant", c.c_int64 * 8), ("factor", c.c_int64 * 7 * 3 * 8)]


class Dolby(c.Structure):
    _fields_ = [*fields("profile:i full_range:i depth:i denominator:i"), ("curve", Curve * 3),
                ("matrix", c.c_int * 2 * 9), ("offset", c.c_int * 2 * 3), ("lms", c.c_int * 2 * 9)]


class Picture(c.Structure):
    _fields_ = [("handle", c.c_void_p), ("data", c.c_void_p * 4), ("stride", c.c_int * 4),
                *fields("format:24 width:i height:i key:i pts:q dts:q duration:q range:i primaries:i transfer:i matrix:i chroma:i"), ("dolby", c.POINTER(Dolby))]


def load(path):
    dll = c.CDLL(str(path))
    dll.t3_open.restype = c.c_void_p
    dll.t3_open.argtypes = [c.POINTER(Open), c.POINTER(Info), c.c_char_p, c.c_int]
    dll.t3_stream.argtypes = [c.c_void_p, c.c_int, c.POINTER(Stream)]
    dll.t3_tag.argtypes = [c.c_void_p, c.c_int, c.c_int, c.POINTER(c.c_char_p), c.POINTER(c.c_char_p)]
    dll.t3_chapter.argtypes = [c.c_void_p, c.c_int, c.POINTER(c.c_int64), c.POINTER(c.c_int64), c.POINTER(c.c_char_p)]
    dll.t3_read.argtypes = dll.t3_send.argtypes = [c.c_void_p, c.POINTER(Packet)]
    dll.t3_seek.argtypes = [c.c_void_p, c.c_int, c.c_int64, c.c_int]
    dll.t3_receive.argtypes = [c.c_void_p, c.POINTER(Picture)]
    for name in ("t3_release", "t3_flush", "t3_close"):
        getattr(dll, name).argtypes = [c.c_void_p]
        getattr(dll, name).restype = None
    dll.t3_disc.argtypes = [c.POINTER(Open), c.c_char_p, c.c_int]
    dll.t3_build.restype = c.c_char_p
    assert dll.t3_api_version() == 2
    return dll


class Source:
    def __init__(self, path, request=0, playlist=-1, threads=0):
        self.file = open(path, "rb", buffering=0)
        self.size = Path(path).stat().st_size
        self.reads = self.bytes = self.jumps = 0
        self.open = Open(c.sizeof(Open), request, playlist, threads, None, READ(self.read), SEEK(self.seek), STOP(lambda _: 0))

    def read(self, _, data, count):
        self.reads += 1
        got = self.file.readinto((c.c_uint8 * count).from_address(c.addressof(data.contents)))
        self.bytes += got
        return got

    def seek(self, _, at, whence):
        if whence == 65536:
            return self.size
        self.jumps += 1
        return self.file.seek(at, whence)


class Stereo:
    def __init__(self, dll, path, request=0, playlist=-1, threads=0):
        self.dll, self.source, self.info = dll, Source(path, request, playlist, threads), Info()
        reason = c.create_string_buffer(128)
        begin = time.perf_counter()
        self.handle = dll.t3_open(self.source.open, self.info, reason, 128)
        self.opened = time.perf_counter() - begin
        self.reason = reason.value.decode()
        self.streams = []
        if self.handle:
            for i in range(self.info.streams):
                item = Stream()
                assert dll.t3_stream(self.handle, i, item) == 0
                self.streams.append(item)
        self.ended = False

    def tags(self, stream=-1):
        out, key, value = {}, c.c_char_p(), c.c_char_p()
        while self.dll.t3_tag(self.handle, stream, len(out), key, value) == 0:
            out[key.value.decode()] = value.value.decode("utf8", "replace")
        return out

    def chapters(self):
        out, a, b, title = [], c.c_int64(), c.c_int64(), c.c_char_p()
        while self.dll.t3_chapter(self.handle, len(out), a, b, title) == 0:
            out.append((a.value / 1e6, b.value / 1e6))
        return out

    def seconds(self, pts):
        s = self.streams[self.info.video]
        return pts * s.tb_num / s.tb_den

    def seek(self, seconds):
        s = self.streams[self.info.video]
        ret = self.dll.t3_seek(self.handle, self.info.video, round(seconds * s.tb_den / s.tb_num), 1)
        self.dll.t3_flush(self.handle)
        self.ended = False
        return ret

    def pictures(self):
        """Yields each picture; it is released on the next step."""
        packet, picture = Packet(), Picture()
        self.audio = 0
        while True:
            ret = self.dll.t3_receive(self.handle, picture)
            if ret == 0:
                yield picture
                self.dll.t3_release(picture.handle)
                continue
            if ret == END:
                return
            if ret != AGAIN:
                raise RuntimeError(f"receive {ret}")
            if self.ended:
                return
            ret = self.dll.t3_read(self.handle, packet)
            if ret == END:
                self.dll.t3_send(self.handle, None)
                self.ended = "draining"
                while (ret := self.dll.t3_receive(self.handle, picture)) == 0:
                    yield picture
                    self.dll.t3_release(picture.handle)
                return
            if ret < 0:
                raise RuntimeError(f"read {ret}")
            if packet.stream == self.info.video:
                if self.dll.t3_send(self.handle, packet) < 0:
                    raise RuntimeError("send")
            else:
                self.audio += 1

    def close(self):
        if self.handle:
            self.dll.t3_close(self.handle)
        self.handle = None
        self.source.file.close()


def planes(picture):
    """Y, U, V as arrays in the file's own bit depth."""
    import numpy as np
    name = picture.format.decode()
    deep = name.endswith(("10le", "12le"))
    out = []
    for i in range(3):
        w, h = (picture.width, picture.height) if i == 0 else ((picture.width + 1) // 2, (picture.height + 1) // 2)
        size = picture.stride[i] * h
        raw = np.ctypeslib.as_array((c.c_uint8 * size).from_address(picture.data[i])).reshape(h, picture.stride[i])
        out.append((raw.view("<u2")[:, :w] if deep else raw[:, :w]).copy())
    return out


def save(picture, path):
    import numpy as np
    from PIL import Image
    y, u, v = (p.astype(np.float32) for p in planes(picture))
    scale = 4 if picture.format.decode().endswith("10le") else 1
    y, u, v = y / scale, u / scale - 128, v / scale - 128
    u, v = (np.repeat(np.repeat(p, 2, 0), 2, 1)[:y.shape[0], :y.shape[1]] for p in (u, v))
    y = (y - 16) * 1.164
    rgb = np.stack([y + 1.793 * v, y - 0.213 * u - 0.533 * v, y + 2.112 * u], -1)
    Image.fromarray(rgb.clip(0, 255).astype(np.uint8)).save(path)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("dll")
    p.add_argument("media")
    p.add_argument("--fs3d", choices=("left", "right"))
    p.add_argument("--disc", action="store_true")
    p.add_argument("--flat", action="store_true", help="read a disc title with one eye; prints its packets' times")
    p.add_argument("--playlist", type=int, default=-1)
    p.add_argument("--threads", type=int, default=0)
    p.add_argument("--seek", type=float, action="append", default=[])
    p.add_argument("--frames", type=int, default=0)
    p.add_argument("--save")
    p.add_argument("--hash", action="store_true", help="digest of every picture and time stamp")
    a = p.parse_args()
    dll = load(a.dll)
    request = 4 if a.flat else 3 if a.disc else {"left": 1, "right": 2}.get(a.fs3d, 0)
    if a.disc:
        source = Source(a.media, 3)
        text = c.create_string_buffer(32768)
        begin = time.perf_counter()
        ret = dll.t3_disc(source.open, text, 32768)
        print("titles", ret, f"{time.perf_counter()-begin:.2f}s", source.bytes, "bytes", text.value.decode()[:1500])
    s = Stereo(dll, a.media, request, a.playlist, a.threads)
    if not s.handle:
        print("refused:", s.reason, f"{s.opened:.3f}s", s.source.bytes, "bytes")
        return 1
    i = s.info
    print(json.dumps({"kind": KINDS[i.kind], "container": i.container.decode(), "size": [i.width, i.height],
                      "fps": [i.fps_num, i.fps_den], "start": i.start / 1e6, "duration": i.duration / 1e6,
                      "open_s": round(s.opened, 3), "read": s.source.bytes, "jumps": s.source.jumps,
                      "chapters": len(s.chapters()), "tags": s.tags()}, ensure_ascii=False))
    for n, t in enumerate(s.streams):
        print(" stream", n, t.codec.decode(), t.format.decode(), t.width, t.height, t.rate, t.layout.decode(), s.tags(n))
    if i.kind == 4:
        packet = Packet()
        for at in [None, *a.seek]:
            begin = time.perf_counter()
            ret = 0 if at is None else s.seek(at)
            count = {}
            first, last = None, None
            for _ in range(a.frames or 2000):
                if dll.t3_read(s.handle, packet) < 0:
                    break
                count[packet.stream] = count.get(packet.stream, 0) + 1
                if packet.stream == i.video and packet.pts != NO_TIME:
                    first = packet.pts if first is None else first
                    last = packet.pts
            print(f" from {at}: ret {ret} video {s.seconds(first or 0):.3f}..{s.seconds(last or 0):.3f} packets {count} {time.perf_counter()-begin:.3f}s")
        s.close()
        return 0
    for at in a.seek:
        begin = time.perf_counter()
        ret = s.seek(at)
        for picture in s.pictures():
            first = s.seconds(picture.pts)
            print(f" seek {at}: ret {ret} first {first:.3f}s key {picture.key} after {time.perf_counter()-begin:.3f}s")
            if a.save:
                save(picture, f"{a.save}-{at:g}.png")
            break
    if a.seek:
        s.seek(i.start / 1e6)
    digest = hashlib.sha256()
    begin, cpu, count, last, gaps = time.perf_counter(), time.process_time(), 0, None, 0
    for picture in s.pictures():
        count += 1
        if last is not None and picture.pts <= last:
            gaps += 1
        last = picture.pts
        if a.hash:
            digest.update(str(picture.pts).encode())
            for plane in planes(picture):
                digest.update(plane.tobytes())
        if count == 1:
            print(" first", f"{s.seconds(picture.pts):.3f}", picture.format.decode(), picture.width, picture.height,
                  "colour", picture.range, picture.primaries, picture.transfer, picture.matrix,
                  "dolby %d" % picture.dolby.contents.profile if picture.dolby else "")
            if a.save:
                save(picture, a.save + "-first.png")
        if a.frames and count >= a.frames:
            break
    wall, cpu = time.perf_counter() - begin, time.process_time() - cpu
    print(f" pictures {count} last {s.seconds(last or 0):.3f} out_of_order {gaps} others {s.audio} "
          f"rate {count/wall:.1f}/s cores {cpu/wall:.2f}", digest.hexdigest()[:16] if a.hash else "")
    s.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
