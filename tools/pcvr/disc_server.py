"""A WebDAV server over given folders, for test_disc_folder.gd: disc_server.py NAME=FOLDER ... (prints its port).

Every file is answered with a redirect to a second address that refuses the password, as many servers do, with a
name in it that is not escaped. The folder "slow" is a Blu-ray's that takes two seconds for each list.
With DISC_BLANK, the path of a JSON list of [offset, length], those bytes of every image are served as zeros.

disc_server.py --image OUT.iso [--no-start] CLIP.m2ts [OTHER_EYE.m2ts] writes a small Blu-ray image whose navigation
files are blank instead, for test_disc_recovery.gd; with --no-start the volume's record at the front is gone too."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import quote, unquote
from xml.sax.saxutils import escape
import base64
import json
import os
import re
import struct
import sys
import threading
import time

ROOTS = {}
BLANK = []
LOGIN = "Basic " + base64.b64encode(b"viewer:fixture-token").decode()
asked = {"list": 0, "get": 0, "leaked": 0}


ThreadingHTTPServer.daemon_threads = True
ThreadingHTTPServer.handle_error = lambda *_args: None # a reader that left


class Files(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_args): pass

    def target(self):
        parts = [p for p in unquote(self.path.split("?")[0]).split("/") if p]
        if not parts: return "", None
        if parts[0] not in ROOTS or ".." in parts: return None, None
        return parts, Path(ROOTS[parts[0]], *parts[1:])

    def answer(self, status, body=b"", headers=()):
        self.send_response(status)
        for name, value in headers: self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_PROPFIND(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        parts, path = self.target()
        if self.headers.get("Authorization") != LOGIN: return self.answer(401, headers=[("WWW-Authenticate", 'Basic realm="fixture"')])
        slow = "/" + self.path.strip("/").split("/")[0] == "/slow"
        if not slow and (parts is None or path is not None and not path.exists()): return self.answer(404)
        asked["list"] += 1
        if slow:
            time.sleep(2)
            parts, path = [self.path.strip("/")], None
        here = "/" + "/".join(parts)
        rows = [(here.rstrip("/") + "/", True, 0)]
        if slow: rows += [(here + "/" + name + "/", True, 0) for name in ("PLAYLIST", "CLIPINF", "STREAM", "AUXDATA")]
        elif path is None: rows += [("/" + name + "/", True, 0) for name in ROOTS]
        elif path.is_dir() and self.headers.get("Depth") != "0":
            rows += [(here + "/" + p.name + ("/" if p.is_dir() else ""), p.is_dir(), 0 if p.is_dir() else p.stat().st_size) for p in path.iterdir()]
        elif path.is_file(): rows = [(here, False, path.stat().st_size)]
        text = '<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">'
        for name, folder, size in rows:
            text += "<D:response><D:href>" + escape(quote(name)) + "</D:href><D:propstat><D:prop>" + \
                ("<D:resourcetype><D:collection/></D:resourcetype>" if folder else "<D:resourcetype/><D:getcontentlength>%d</D:getcontentlength>" % size) + \
                "<D:getlastmodified>Tue, 01 Dec 2026 00:00:00 GMT</D:getlastmodified></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
        self.answer(207, (text + "</D:multistatus>").encode(), [("Content-Type", "application/xml")])

    def do_GET(self):
        if self.path == "/asked": return self.answer(200, repr(asked).encode())
        parts, path = self.target()
        if path is None or not path.is_file(): return self.answer(404)
        if "?kept" not in self.path:
            if self.headers.get("Authorization") != LOGIN: return self.answer(401, headers=[("WWW-Authenticate", 'Basic realm="fixture"')])
            port = self.server.server_address[1]
            return self.answer(302, headers=[("Location", "http://127.0.0.2:%d%s?kept&as=A film|one" % (port, self.path))])
        asked["get"] += 1
        asked["leaked"] += "Authorization" in self.headers
        size = path.stat().st_size
        wanted = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        first, last = (int(wanted[1]), min(int(wanted[2] or size - 1), size - 1)) if wanted else (0, size - 1)
        if first > last: return self.answer(416)
        self.send_response(206 if wanted else 200)
        if wanted: self.send_header("Content-Range", f"bytes {first}-{last}/{size}")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(last - first + 1))
        self.end_headers()
        with path.open("rb") as stream:
            stream.seek(first)
            left = last - first + 1
            while left:
                block = stream.read(min(left, 1 << 18))
                if BLANK and path.suffix.lower() == ".iso": block = blanked(block, last + 1 - left)
                try: self.wfile.write(block)
                except OSError: return
                left -= len(block)

    do_HEAD = lambda self: self.answer(405)



def blanked(block, at):
    for start, count in BLANK:
        first, end = max(start, at), min(start + count, at + len(block))
        if first < end: block = block[:first - at] + bytes(end - first) + block[end - at:]
    return block


def damaged_image(main, second=None, start=True):
    """A UDF 2.50 image as Blu-ray discs have: [main] is its largest clip, [second] the clip of a 3D film's other
    eye, laid between the main clip's pieces. The files a player finds the film by are blank. Without [start] so
    are the first sectors, and only the reserve record at the end says where everything is."""
    sector, part, clips = 2048, 288, 600
    unit = 6144 # whole packets in whole sectors
    if second:
        count = min(60, len(main) // unit, len(second) // unit)
        cut = lambda data, i: len(data) // unit * i // count * unit
        pieces = [[data[cut(data, i):cut(data, i + 1)] for i in range(count)] for data in (main, second)]
    else: pieces = [[main[:len(main) // 2 // unit * unit], main[len(main) // 2 // unit * unit:]]]
    runs, block = [[] for _ in pieces], clips
    for i in range(len(pieces[0])):
        for own, data in zip(reversed(runs), reversed(pieces)): # the other eye's piece comes first
            own.append((block, len(data[i])))
            block += -(-len(data[i]) // sector)
        block += 0 if second else 5
    d = bytearray((part + block + (300 if not start else 1)) * sector)
    put = lambda at, form, *values: struct.pack_into("<" + form, d, at, *values)

    def entry(at, size, extents, metadata):
        put(at, "H", 266); put(at + 34, "H", 0 if metadata else 1); put(at + 56, "Q", size)
        width = 8 if metadata else 16
        put(at + 212, "I", width * len(extents))
        for i, (where, count) in enumerate(extents): put(at + 216 + i * width, "II", count, where)
    meta = lambda number: (part + 32 + number) * sector
    put(256 * sector, "H", 2); put(256 * sector + 16, "II", 16 * sector, 32)
    put(32 * sector, "H", 5); put(32 * sector + 188, "I", part)
    volume = 33 * sector
    put(volume, "H", 6); put(volume + 212, "I", sector); put(volume + 248, "IIH", sector, 0, 1)
    put(volume + 264, "II", 70, 2); d[volume + 440:volume + 444] = bytes([1, 6, 1, 0]); d[volume + 446:volume + 448] = bytes([2, 64])
    d[volume + 451:volume + 474] = b"*UDF Metadata Partition"
    put(34 * sector, "H", 8)
    entry(part * sector, 160 * sector, [(32, 160 * sector)], True)
    put(meta(0), "H", 256); put(meta(0) + 404, "IH", 1, 1)
    tree = {"BDMV": {"index.bdmv": 120, "MovieObject.bdmv": 200, "PLAYLIST": {"00000.mpls": 300}, "CLIPINF": {"00000.clpi": 900},
                     "STREAM": {"%05d.m2ts" % i: own for i, own in enumerate(runs)}}}
    free, empty = [1], [400]

    def folder(items):
        own = free[0]; free[0] += 2
        at = meta(own + 1)
        for name, item in [("", None), *items.items()]:
            child = own
            if isinstance(item, dict): child = folder(item)
            elif item is not None:
                child = free[0]; free[0] += 1
                if isinstance(item, int): entry(meta(child), item, [(empty[0], item)], False); empty[0] += 1
                else: entry(meta(child), sum(n for _, n in item), item, False)
            text = b"\x08" + name.encode() if name else b""
            put(at, "H", 257); d[at + 18:at + 20] = bytes([10 if not name else 2 if isinstance(item, dict) else 0, len(text)])
            put(at + 24, "IH", child, 1); d[at + 38:at + 38 + len(text)] = text
            at += (38 + len(text) + 3) // 4 * 4
        entry(meta(own), at - meta(own + 1), [(own + 1, at - meta(own + 1))], True)
        return own
    folder(tree)
    for own, data in zip(runs, pieces):
        for (where, count), piece in zip(own, data): d[(part + where) * sector:(part + where) * sector + count] = piece
    if start: return bytes(d)

    # The reserve record: checked by position and checksums, unlike what the front holds.
    def tag(at, location, length):
        put(at + 2, "H", 3); put(at + 10, "HI", length, location)
        crc = 0
        for value in d[at + 16:at + 16 + length]:
            crc ^= value << 8
            for _ in range(8): crc = (crc << 1 ^ (0x1021 if crc & 0x8000 else 0)) & 0xffff
        put(at + 8, "H", crc); d[at + 4] = 0
        d[at + 4] = sum(d[at:at + 16]) & 255
    last = len(d) // sector - 1
    sequence, mirror = last - 255, (part + 200) * sector
    for place in (last, last - 256):
        put(place * sector, "H", 2); put(place * sector + 24, "II", 16 * sector, sequence); tag(place * sector, place, 496)
    d[sequence * sector:(sequence + 3) * sector] = d[32 * sector:35 * sector]
    put((sequence + 1) * sector + 490, "I", 200)
    for i, length in enumerate((496, 494, 496)): tag((sequence + i) * sector, sequence + i, length)
    d[mirror:mirror + sector] = d[part * sector:(part + 1) * sector]
    d[mirror + 27] = 251; tag(mirror, 200, 208); tag(meta(0), 0, 496)
    d[:(part + 1) * sector] = bytes((part + 1) * sector)
    return bytes(d)


if __name__ == "__main__" and "--image" in sys.argv:
    names = [a for a in sys.argv[1:] if not a.startswith("--")]
    Path(names[0]).write_bytes(damaged_image(*[Path(n).read_bytes() for n in names[1:]], start="--no-start" not in sys.argv))
elif __name__ == "__main__":
    ROOTS.update(value.split("=", 1) for value in sys.argv[1:])
    if os.environ.get("DISC_BLANK"): BLANK.extend(json.loads(Path(os.environ["DISC_BLANK"]).read_text()))
    server = ThreadingHTTPServer(("127.0.0.1", 0), Files)
    kept = ThreadingHTTPServer(("127.0.0.2", server.server_address[1]), Files) # another server, still this PC
    threading.Thread(target=kept.serve_forever, daemon=True).start()
    print(server.server_address[1], flush=True)
    server.serve_forever()
