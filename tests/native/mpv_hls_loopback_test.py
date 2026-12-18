"""End-to-end check of MPV patch 0011 with a host libmpv (research/hls_loopback/build_host.sh).

The "sender" serves on this machine's LAN address only, so its loopback port has nobody
listening, as on the headset in the reported case. Its playlist lists the segments at
http://127.0.0.1:<same port>/proxy?..., the shape a TVBox-style app produces when casting.

Usage (WSL): python3 tests/native/mpv_hls_loopback_test.py /var/tmp/hlsloop/prefix/lib/libmpv.so /var/tmp/hlsloop/prefix/bin/ffmpeg
"""

from collections import Counter
import ctypes as C
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
from threading import Thread
from time import monotonic
import os

VERBOSE = bool(os.environ.get("HLS_LOOPBACK_VERBOSE"))


class Event(C.Structure):
    _fields_ = [("id", C.c_int), ("error", C.c_int), ("user", C.c_uint64), ("data", C.c_void_p)]


class EndFile(C.Structure):
    _fields_ = [("reason", C.c_int), ("error", C.c_int)]


class LogMessage(C.Structure):
    _fields_ = [("prefix", C.c_char_p), ("level", C.c_char_p), ("text", C.c_char_p), ("log_level", C.c_int)]


def segments(ffmpeg, directory, count=2):
    """Two one-second MPEG-2 transport stream segments, 64x64 at 10 fps."""
    names = []
    for n in range(count):
        frames = bytearray(b"YUV4MPEG2 W64 H64 F10:1 Ip A1:1 C420jpeg\n")
        for f in range(10):
            frames += b"FRAME\n" + bytes([(n * 40 + f * 8) % 256]) * (64 * 64) + bytes([128]) * (2 * 32 * 32)
        path, raw = Path(directory) / f"seg{n}.ts", Path(directory) / f"seg{n}.y4m"
        raw.write_bytes(bytes(frames))
        subprocess.run([ffmpeg, "-loglevel", "error", "-y", "-f", "yuv4mpegpipe", "-i", str(raw), "-c:v", "mpeg2video",
                        "-output_ts_offset", str(n), "-f", "mpegts", str(path)], check=True)
        names.append(path.read_bytes())
    return names


def lan_address():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        probe.connect(("10.255.255.255", 1))  # no packet is sent; picks the outgoing interface
        address = probe.getsockname()[0]
    assert not address.startswith("127."), address
    return address


class Sender(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        server = self.server
        server.hits[self.path] += 1
        if self.path.startswith("/proxy?do=m3u8"):
            kind = self.path.split("kind=")[-1]
            base = {"loopback": f"http://127.0.0.1:{server.server_port}/proxy?do=ts&n=",
                    "relative": "proxy?do=ts&n=",
                    "own": f"http://127.0.0.1:{server.server_port}/proxy?do=ts&n="}[kind]
            lines = ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-DISCONTINUITY", "#EXT-X-TARGETDURATION:1", "#EXT-X-MEDIA-SEQUENCE:0"]
            for n in range(len(server.segments)):
                lines += ["#EXTINF:1.0,", f"{base}{n}"]
            body, mime = ("\n".join(lines + ["#EXT-X-ENDLIST", ""])).encode(), "application/vnd.apple.mpegURL"
        elif self.path.startswith("/proxy?do=ts&n="):
            body, mime = server.segments[int(self.path.rsplit("=", 1)[1])], "video/mp2t"
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def serve(address, data):
    server = ThreadingHTTPServer((address, 0), Sender)
    server.hits, server.segments = Counter(), data
    Thread(target=server.serve_forever, daemon=True).start()
    return server


def play(lib, url, rebase=True):
    """Returns (loaded, restarted, end_error, Thru3D log texts)."""
    handle, string, integer = C.c_void_p, C.c_char_p, C.c_int

    def bind(name, result, *args):
        fn = getattr(lib, "mpv_" + name)
        fn.restype, fn.argtypes = result, args
        return fn

    create = bind("create", handle)
    option = bind("set_option_string", integer, handle, string, string)
    initialize = bind("initialize", integer, handle)
    command = bind("command", integer, handle, C.POINTER(string))
    wait = bind("wait_event", C.POINTER(Event), handle, C.c_double)
    request_log = bind("request_log_messages", integer, handle, string)
    close = bind("terminate_destroy", None, handle)
    core = create()
    assert core
    notes, loaded, restarted, error = [], False, False, None
    try:
        settings = [(b"config", b"no"), (b"idle", b"yes"), (b"ao", b"null"), (b"vo", b"null"),
                    (b"curl-enabled", b"yes"), (b"network-timeout", b"5")]
        if not rebase:
            settings.append((b"demuxer-lavf-loopback-rebase", b"no"))
        for key, value in settings:
            assert option(core, key, value) == 0, key
        assert initialize(core) == 0
        assert request_log(core, b"warn") == 0
        assert command(core, (string * 3)(b"loadfile", url.encode(), None)) == 0
        deadline = monotonic() + 20
        while monotonic() < deadline:
            event = wait(core, 0.1)
            kind = event.contents.id
            if kind == 2:  # MPV_EVENT_LOG_MESSAGE
                text = C.cast(event.contents.data, C.POINTER(LogMessage)).contents.text.decode(errors="replace")
                if text.startswith("Thru3D HLS loopback reference"):
                    notes.append(text.strip())
                elif VERBOSE:
                    print("  log:", text.strip())
            elif kind == 8:  # MPV_EVENT_FILE_LOADED
                loaded = True
            elif kind == 21:  # MPV_EVENT_PLAYBACK_RESTART
                restarted = True
                assert command(core, (string * 2)(b"stop", None)) == 0
            elif kind == 7:  # MPV_EVENT_END_FILE
                end = C.cast(event.contents.data, C.POINTER(EndFile)).contents
                error = end.error
                if VERBOSE:
                    print("  end:", end.reason, end.error)
                # A failed HLS open falls back to the playlist demuxer, which queues the entries.
                if end.reason == 4:
                    assert command(core, (string * 2)(b"stop", None)) == 0
                break
        else:
            raise AssertionError("timed out: " + url)
    finally:
        close(core)
    return loaded, restarted, error, notes


def main():
    lib = C.CDLL(str(Path(sys.argv[1]).resolve(strict=True)))
    with tempfile.TemporaryDirectory() as directory:
        data = segments(sys.argv[2], directory)
    lan = lan_address()
    sender = serve(lan, data)              # nothing listens on 127.0.0.1:<this port>
    own = serve("127.0.0.1", data)         # a playlist this device serves itself
    checks = 0
    try:
        top = f"http://{lan}:{sender.server_port}/proxy?do=m3u8&kind="
        # With the patch: segments come from the sender's LAN address.
        loaded, restarted, error, notes = play(lib, top + "loopback")
        assert loaded and restarted and error == 0, (loaded, restarted, error)
        assert notes == ["Thru3D HLS loopback reference rebased to the playlist host"], notes
        assert sender.hits["/proxy?do=ts&n=0"] >= 1, sender.hits
        checks += 1
        # The kill switch: the old failure, and the fixed text the player turns into a cause.
        before = sender.hits["/proxy?do=ts&n=0"]
        loaded, restarted, error, notes = play(lib, top + "loopback", rebase=False)
        # Ends either with an error or, as in the reported case, by falling back to the playlist demuxer
        # (a redirect to the same unreachable entries); nothing plays either way.
        assert not loaded and not restarted, (loaded, restarted, error)
        assert notes == ["Thru3D HLS loopback reference left on this device"], notes
        assert sender.hits["/proxy?do=ts&n=0"] == before, sender.hits
        checks += 1
        # Relative segments: untouched, no note.
        loaded, restarted, error, notes = play(lib, top + "relative")
        assert loaded and restarted and error == 0 and notes == [], (loaded, restarted, error, notes)
        checks += 1
        # A loopback playlist listing loopback segments (this app's own local server): untouched.
        own_hits = own.hits["/proxy?do=ts&n=0"]
        loaded, restarted, error, notes = play(lib, f"http://127.0.0.1:{own.server_port}/proxy?do=m3u8&kind=own")
        assert loaded and restarted and error == 0 and notes == [], (loaded, restarted, error, notes)
        assert own.hits["/proxy?do=ts&n=0"] > own_hits, own.hits
        checks += 1
    finally:
        sender.shutdown()
        own.shutdown()
    print(f"HLS loopback libmpv checks passed: {checks}")


if __name__ == "__main__":
    main()
