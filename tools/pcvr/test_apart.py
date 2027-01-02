"""test_apart.py ENGINE PROJECT: a film with all its sound behind all its picture, from a server that takes its time to
answer (about 45 s). The reader has to keep a request at each of the two places once it has seen what the film is like,
and do with one where the server will not have two."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from threading import Lock, Thread
import time

RATE = 500_000  # bytes a second of the clip
ANSWER = .35


def boxes(data, at, end):
    while at + 8 <= end:
        size, kind = struct.unpack(">I4s", data[at:at + 8])
        yield kind, at, at + 8, at + size
        at += size


def find(data, path, at, end):
    for kind, start, inside, stop in boxes(data, at, end):
        if kind == path[0]:
            if len(path) == 1:
                yield start, inside, stop
            else:
                yield from find(data, path[1:], inside, stop)


def apart(data):
    """The same film, every chunk of the picture first and then every chunk of the sound."""
    u32 = lambda at: struct.unpack(">I", data[at:at + 4])[0]
    start, inside, end = next(find(data, [b"moov"], 0, len(data)))
    tracks = []
    for _, at, stop in find(data, [b"trak"], inside, end):
        picture = data[next(find(data, [b"mdia", b"hdlr"], at, stop))[1] + 8:][:4] == b"vide"
        _, at, stop = next(find(data, [b"mdia", b"minf", b"stbl"], at, stop))
        table = {kind: a for kind, _, a, _ in boxes(data, at, stop)}
        runs = [(u32(table[b"stsc"] + 8 + 12 * n), u32(table[b"stsc"] + 12 + 12 * n)) for n in range(u32(table[b"stsc"] + 4))]
        sizes = [u32(table[b"stsz"] + 4) or u32(table[b"stsz"] + 12 + 4 * n) for n in range(u32(table[b"stsz"] + 8))]
        chunks, sample, run = [], 0, 0
        for n in range(u32(table[b"stco"] + 4)):
            while run + 1 < len(runs) and runs[run + 1][0] <= n + 1:
                run += 1
            count = runs[run][1]
            chunks.append((u32(table[b"stco"] + 8 + 4 * n), sum(sizes[sample:sample + count])))
            sample += count
        tracks.append((not picture, table[b"stco"] + 8 - start, chunks))
    ftyp, moov, body = data[:next(find(data, [b"ftyp"], 0, len(data)))[2]], bytearray(data[start:end]), []
    place = len(ftyp) + len(moov) + 8
    for _, table, chunks in sorted(tracks):
        for n, (at, size) in enumerate(chunks):
            moov[table + 4 * n:table + 4 * n + 4] = struct.pack(">I", place)
            body.append(data[at:at + size])
            place += size
    body = b"".join(body)
    return ftyp + bytes(moov) + struct.pack(">I4s", len(body) + 8, b"mdat") + body


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        server, name = self.server, self.path.strip("/")
        clip = server.normal if name == "normal" else server.apart
        start = int(self.headers.get("Range", "bytes=0-").split("=")[1].split("-")[0])
        time.sleep(ANSWER)
        with server.lock:
            server.asked[name] = server.asked.get(name, 0) + 1
            held = server.open.setdefault(name, set())
            refused = name == "refuses" and any(not self.gone(other) for other in held)
            if name == "closes":
                for other in held:
                    other.shutdown(2)
                held.clear()
            if not refused:
                held.add(self.connection)
                server.most[name] = max(server.most.get(name, 0), sum(not self.gone(other) for other in held))
        if refused:
            self.send_response(403)
            self.send_header("X-Thru3D-Upstream-Reason", "cdn_connections_limited")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        try:
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{len(clip)-1}/{len(clip)}")
            self.send_header("Content-Length", str(len(clip) - start))
            self.end_headers()
            sent, begun = start, time.time()
            while sent < len(clip):
                self.wfile.write(clip[sent:sent + 16384])
                sent += 16384
                ahead = (sent - start - RATE) / (RATE * 4) - (time.time() - begun)
                if ahead > 0:
                    time.sleep(ahead)
        except OSError:
            pass
        finally:
            with server.lock:
                held.discard(self.connection)

    @staticmethod
    def gone(connection):
        """The player has hung up."""
        import select
        try:
            return bool(select.select([connection], [], [], 0)[0]) and not connection.recv(1, 2)
        except (OSError, ValueError):
            return True


def main():
    engine, project = sys.argv[1:3]
    with tempfile.TemporaryDirectory(prefix="pcvr-apart-") as folder:
        folder = Path(folder)
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24",
            "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", "-t", "90", "-c:v", "libx264", "-preset", "ultrafast", "-g", "48",
            "-b:v", "3900k", "-minrate", "3900k", "-maxrate", "3900k", "-bufsize", "1M", "-x264-params", "nal-hrd=cbr", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", str(folder / "clip.mp4")], check=True)
        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        server.handle_error = lambda *_: None  # The player hanging up is part of this.
        server.daemon_threads = True
        server.normal = (folder / "clip.mp4").read_bytes()
        server.apart = apart(server.normal)
        server.asked, server.open, server.most, server.lock = {}, {}, {}, Lock()
        Thread(target=server.serve_forever, daemon=True).start()
        env = dict(os.environ, http_proxy="", https_proxy="")
        run = subprocess.run([engine, "--path", project, "--xr-mode", "off", "--audio-driver", "Dummy", "--position", "-2400,-1200",
            "--max-fps", "60", "--quit-after", "3600", "--script", "res://pcvr_tests/test_apart.gd", "--",
            f"http://127.0.0.1:{server.server_port}/"], env=env, timeout=80, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        server.shutdown()
        text = run.stdout.decode("utf-8", "replace")
        print(text)
        print("PCVR_APART requests", server.asked, "at once", server.most)
        # Two places, the jump's two, what it took to notice, and the index at the start.
        if run.returncode or "PCVR_APART_OK" not in text or server.asked["apart"] > 12 or server.asked["normal"] > 4 or \
                server.most["normal"] > 1 or server.most["apart"] != 2:
            raise SystemExit("PCVR separated film failed")


if __name__ == "__main__":
    main()
