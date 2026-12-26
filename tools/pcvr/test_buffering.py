"""test_buffering.py ENGINE PROJECT: slow, broken and dead sources on loopback, all at once (about 40 s)."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from threading import Lock, Thread
import time

RATE = 500_000  # bytes a second of the clip


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        state, name = self.server.state, self.path.strip("/")
        with self.server.lock:
            state.setdefault(name, []).append(time.time())
            turn, first = len(state[name]), self.server.cut.get(name)
        if name == "count":
            return self.answer(json.dumps({k: len(v) for k, v in state.items()}).encode())
        clip = self.server.lines if name in ("many", "early") else self.server.clip
        start = int(self.headers.get("Range", "bytes=0-").split("=")[1].split("-")[0])
        if first and (name in ("gone", "refused") or name == "drop" and time.time() - first < 12):
            # The cloud core names the reason of a refusal it knows.
            return self.answer(b"", 503 if name == "drop" else 403, "cdn_connections_limited" if name == "refused" else "")
        self.send_response(206)
        self.send_header("Content-Range", f"bytes {start}-{len(clip)-1}/{len(clip)}")
        self.send_header("Content-Length", str(len(clip) - start))
        self.end_headers()
        # The index and the first seconds come freely.
        limit = {"many": 1e9, "early": 1e9, "slow": RATE * .55, "drop": RATE * 2, "gone": RATE * 2, "refused": RATE * 2, "dead": RATE * 2, "seek": RATE * 2}[name]
        free, sent, begun = 3 * RATE, start, time.time()
        try:
            while sent < len(clip):
                if sent >= 5 * RATE and (not first and name not in ("slow", "many", "early") or name == "dead" or name == "seek" and start < 10 * RATE):
                    with self.server.lock:
                        self.server.cut.setdefault(name, time.time())
                    if name in ("dead", "seek"):
                        self.server.over.wait(60)
                    self.close_connection = True
                    self.connection.close()
                    return
                self.wfile.write(clip[sent:sent + 16384])
                sent += 16384
                ahead = (sent - max(free, start)) / limit - (time.time() - begun)
                if sent > free and ahead > 0:
                    time.sleep(ahead)
        except OSError:
            pass

    def answer(self, body, status=200, reason=""):
        self.send_response(status)
        if reason:
            self.send_header("X-Thru3D-Upstream-Reason", reason)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *map(str, args)], check=True)


def main():
    from threading import Event
    engine, project = sys.argv[1:3]
    with tempfile.TemporaryDirectory(prefix="pcvr-buffering-") as folder:
        folder = Path(folder)
        sound = ["-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000"]
        ffmpeg("-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24", *sound, "-t", 40, "-c:v", "libx264", "-preset", "ultrafast", "-g", 48,
               "-b:v", "3900k", "-minrate", "3900k", "-maxrate", "3900k", "-bufsize", "1M", "-x264-params", "nal-hrd=cbr", "-pix_fmt", "yuv420p",
               "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", folder / "clip.mp4")
        # A still picture for five seconds, and stamps that start over in the middle.
        ffmpeg("-f", "lavfi", "-t", 5, "-i", "testsrc2=size=640x360:rate=24", "-vf", "setpts=PTS+gte(N\\,48)*5/TB", "-fps_mode", "passthrough",
               "-c:v", "libx264", "-preset", "ultrafast", "-g", 24, "-pix_fmt", "yuv420p", folder / "gap.mkv")
        ffmpeg("-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24", *sound, "-t", 5, "-c:v", "libx264", "-preset", "ultrafast", "-g", 24,
               "-pix_fmt", "yuv420p", "-c:a", "aac", folder / "part.ts")
        part = (folder / "part.ts").read_bytes()
        (folder / "splice.ts").write_bytes(part + part)
        # As many languages as a web release carries, a line every two seconds in each.
        (folder / "lines.srt").write_text("".join(
            f"{t//2+1}\n00:{t//60:02d}:{t%60:02d},000 --> 00:{t//60:02d}:{t%60+1:02d},900\nline {t}\n\n" for t in range(0, 120, 2)))
        ffmpeg("-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24", "-i", folder / "lines.srt", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
               "-map", "0:v", "-map", "2:a", *["-map", "1"] * 40, "-t", 118, "-c:v", "libx264", "-preset", "ultrafast", "-g", 48, "-b:v", "1500k",
               "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "96k", "-c:s", "srt", folder / "lines.mkv")
        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        server.handle_error = lambda *_: None  # The player hanging up is part of this.
        server.daemon_threads = True
        server.clip = (folder / "clip.mp4").read_bytes()
        server.lines = (folder / "lines.mkv").read_bytes()
        server.state, server.cut, server.lock, server.over = {}, {}, Lock(), Event()
        Thread(target=server.serve_forever, daemon=True).start()
        env = dict(os.environ, http_proxy="", https_proxy="")
        run = subprocess.run([engine, "--path", project, "--xr-mode", "off", "--audio-driver", "Dummy", "--position", "-2400,-1200",
            "--max-fps", "60", "--quit-after", "5400", "--script", "res://pcvr_tests/test_buffering.gd", "--",
            f"http://127.0.0.1:{server.server_port}/", folder.as_posix()], env=env, timeout=110, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        server.over.set()
        server.shutdown()
        text = run.stdout.decode("utf-8", "replace")
        print(text)
        print("PCVR_BUFFERING requests", {k: len(v) for k, v in server.state.items()})
        if run.returncode or "PCVR_BUFFERING_OK" not in text or len(server.state["slow"]) > 4:
            raise SystemExit("PCVR buffering failed")


if __name__ == "__main__":
    main()
