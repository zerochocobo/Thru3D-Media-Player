"""Ask Thru3D-Voice.exe what the player asks: tracks, captions, a sample, its codes. Then the ways it can go wrong."""
import http.server
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

import voices

REPLY, FRAMES, WAV, DIALOGUE, CODES, FAILED = 2, 3, 4, 5, 6, 9


def start(folder, request, wav=b""):
    body = json.dumps(request, ensure_ascii=False).encode("utf8")
    p = subprocess.Popen([str(folder / voices.PROGRAM)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    p.stdin.write(struct.pack("<II", len(body) + len(wav), len(body)) + body + wav)
    p.stdin.flush()
    return p


def call(folder, request, wav=b"", expect=""):
    """The parts of an answer. Input stays open like the player keeps it."""
    p = start(folder, request, wav)
    guard = threading.Timer(90, p.kill)
    guard.start()
    rows = []
    while len(head := p.stdout.read(8)) == 8:
        size, kind = struct.unpack("<II", head)
        rows.append((kind, p.stdout.read(size)))
        if kind in (1, FAILED):
            break
    p.wait(10)
    guard.cancel()
    p.stdin.close()
    p.stdout.close()
    said = rows[-1][1].decode() if rows and rows[-1][0] == FAILED else "" if rows and rows[-1][0] == 1 else "died"
    if said.split(":")[0] != expect:
        raise AssertionError((request["op"], said, expect))
    return rows[:-1]


class Files(http.server.BaseHTTPRequestHandler):
    """Ranges, and only for whoever sends the header of the account."""
    root = None
    refused = 0

    def do_GET(self):
        path = self.root / Path(self.path.partition("?")[0]).name
        if self.headers.get("X-Test") != "yes" or not path.is_file():
            Files.refused += 1
            self.send_error(403)
            return
        data = path.read_bytes()
        first, _, last = self.headers.get("Range", "bytes=0-").partition("=")[2].partition("-")
        first, last = int(first), min(int(last or len(data) - 1), len(data) - 1)
        self.send_response(206)
        self.send_header("Content-Type", "video/x-matroska")
        self.send_header("Content-Range", "bytes %d-%d/%d" % (first, last, len(data)))
        self.send_header("Content-Length", str(last - first + 1))
        self.end_headers()
        try:
            self.wfile.write(data[first:last + 1])
        except OSError:
            pass

    def log_message(self, *args):
        pass


def media(work):
    lines = "".join("%d\n00:00:%02d,000 --> 00:00:%02d,500\nLine %d of the captions\n\n" % (i + 1, i * 4, i * 4 + 3, i) for i in range(5))
    (work / "lines.srt").write_text(lines, encoding="utf8")
    film = work / "声音 样本.mkv"
    subprocess.run(["ffmpeg", "-nostdin", "-n", "-loglevel", "error", "-f", "lavfi", "-i", "sine=f=220:r=48000:d=20", "-f", "lavfi", "-i",
                    "aevalsrc=0|0|0.3*sin(440*t)|0|0|0:c=5.1:s=48000:d=20", "-i", str(work / "lines.srt"), "-map", "0", "-map", "1", "-map", "2",
                    "-c:a:0", "aac", "-c:a:1", "ac3", "-c:s", "srt", str(film)], check=True)
    return film


def exercise(folder, work):
    film = media(work)
    here = {"file": str(film)}
    facts = json.loads(call(folder, {"op": "probe", **here})[0][1])
    assert [t["stream_index"] for t in facts["audio_tracks"]] == [0, 1] and 19 < facts["duration"] < 21, facts
    frames = call(folder, {"op": "scan", "index": 0, "start": 0, "end": 8, **here})
    assert all(kind == FRAMES for kind, _ in frames) and struct.unpack_from("<dII", frames[-1][1])[2] == 1
    found = [json.loads(data) for kind, data in call(folder, {"op": "subtitles", "index": 2, "start": 0, **here})]
    assert sum(len(part["cues"]) for part in found) == 5 and found[-1]["last"], found
    (kind, sample), = call(folder, {"op": "extract", "index": 0, "start": 2, "end": 6, **here})
    assert kind == WAV and len(sample) == 44 + 4 * 48000 * 4 and struct.unpack_from("<HHI", sample, 20) == (1, 2, 48000)
    parts = dict(call(folder, {"op": "extract", "index": 1, "start": 2, "end": 6, **here}))
    assert set(parts) == {WAV, DIALOGUE}, "Speech of a surround track comes from its centre"
    began = time.time()
    (kind, codes), = call(folder, {"op": "encode"}, sample)
    count, = struct.unpack_from("<I", codes, 8)
    assert kind == CODES and codes[:8] == b"T3VOICE1" and 37 <= count <= 125 and len(codes) == 12 + count * 32
    print("PCVR_VOICE encoded_s=%.1f frames=%d" % (time.time() - began, count), flush=True)
    # The same recording from a server that wants a header, through its private address.
    Files.root = work
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Files)
    server.handle_error = lambda *_: None
    threading.Thread(target=server.serve_forever, daemon=True).start()
    shutil.copyfile(film, work / "film.mkv")
    url = "http://127.0.0.1:%d/film.mkv?name=%%E5%%A3%%B0" % server.server_port
    (_, remote), = call(folder, {"op": "extract", "index": 0, "start": 2, "end": 6, "url": url, "headers": "X-Test: yes\r\n", "proxy": ""})
    assert remote == sample
    call(folder, {"op": "probe", "url": url, "headers": "", "proxy": ""}, expect="voice_input_network")
    assert Files.refused
    server.shutdown()
    server.server_close()
    # What cannot be read is refused with a fixed word, never a path or an address.
    (work / "broken.mp4").write_bytes(b"\0\0\0\x20ftypisom" + bytes(4000))
    call(folder, {"op": "probe", "file": str(work / "broken.mp4")}, expect="voice_probe_failed")
    call(folder, {"op": "probe", "file": str(work / "gone.mp4")}, expect="voice_input_unavailable")
    call(folder, {"op": "extract", "index": 0, "start": 18, "end": 26, **here}, expect="voice_extract")
    call(folder, {"op": "encode"}, sample[:44], expect="voice_encode_failed")
    # The player ended in the middle of the longest step.
    p = start(folder, {"op": "encode"}, sample)
    time.sleep(0.7)
    assert p.poll() is None, "The step should still be running"
    p.stdin.close()
    assert p.wait(3) == 4
    p.stdout.close()


def models(folder, work):
    """A folder of its own, so that no other test meets a missing model."""
    bare = work / "bare"
    bare.mkdir()
    for path in folder.iterdir():
        if path.suffix == ".dll" or path.name in (voices.PROGRAM, "pcvr-vad.onnx"):
            os.link(path, bare / path.name)
    wav = b"RIFF" + bytes(40) + bytes(48000 * 4 * 4)
    call(bare, {"op": "encode"}, wav, expect="voice_model_missing")
    for name in voices.MODEL["files"]:
        shutil.copyfile(folder / name, bare / name)
    with (bare / "moss_audio_tokenizer_encode.data").open("r+b") as f:
        f.seek(20_000_000)
        f.write(b"\xff" * 64)
    call(bare, {"op": "encode"}, wav, expect="voice_model_damaged")


if __name__ == "__main__":
    folder = Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(dir=folder.parent, prefix="voice-") as name:
        exercise(folder, Path(name))
        models(folder, Path(name))
    print("PCVR_VOICE_OK")
