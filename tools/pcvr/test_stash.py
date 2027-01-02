"""The PC player against a Stash that streams only a scene's primary file: test_stash.py ENGINE PROJECT FILM.

The program that asks is whatever Thru3D-Services.exe lies in the stage, so a packaged one can be tried the same way.
"""
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import sys
from threading import Thread
import uuid

KEY = "demo-only-key"
OWN, OTHER = "11", "12"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def send(self, status, body=b"", **headers):
        if isinstance(body, dict):
            body = json.dumps(body).encode()
        self.send_response(status)
        for key, value in headers.items():
            self.send_header(key.replace("_", "-"), str(value))
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except OSError:
            pass

    def scene(self):
        size = len(self.server.clip)
        files = [{"id": key, "basename": name, "path": "/films/Trip/" + name, "width": 1280, "height": 720, "duration": 20.0, "size": size}
                 for key, name in ((OWN, "film_1.mp4"), (OTHER, "film_2.mp4"))]
        files.sort(key=lambda row: row["id"] != self.server.primary)
        return {"id": "4", "title": "Trip", "updated_at": "2026-10-06T12:36:24Z", "files": files, "resume_time": 0, "play_count": 0,
                "last_played_at": None, "rating100": None, "studio": None, "tags": [], "performers": [], "scene_markers": [], "captions": [],
                "sceneStreams": [], "paths": {"stream": self.server.base + "/scene/4/stream", "screenshot": self.server.base + "/scene/4/screenshot",
                                              "vtt": "", "webp": "", "caption": ""}}

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        if self.headers.get("ApiKey") != KEY:
            return self.send(401)
        query, values = body.get("query", ""), body.get("variables", {})
        self.server.asked.append((query.split("{")[0].strip(), values))
        rows = {"count": 1, "scenes": [self.scene()]}
        if "sceneUpdate" in query:
            self.server.primary = values["file"]
            data = {"sceneUpdate": {"id": "4"}}
        elif "sceneAddPlay" in query:
            data = {"sceneAddPlay": {"count": 1}}
        elif "sceneSaveActivity" in query:
            data = {"sceneSaveActivity": True}
        elif "Home" in query:
            data = {"newest": rows, "opened": {"scenes": []}, "begun": {"scenes": []}, "groups": {"count": 0, "groups": []}}
        elif "findGroups" in query:
            data = {"findGroups": {"count": 0, "groups": []}}
        elif "findScenes" in query:
            data = {"version": {"version": "v0.29.0"}, "findScenes": rows}
        else:
            data = {"findScene": self.scene(), "configuration": {"ui": {"trackActivity": True, "minimumPlayPercent": 1}}}
        self.send(200, {"data": data}, Content_Type="application/json")

    def do_GET(self):
        if not self.path.startswith("/scene/4/stream"):
            return self.send(404)
        if self.headers.get("ApiKey") != KEY:
            return self.send(401)
        clip, wanted = self.server.clip, self.headers.get("Range", "")
        first, _, last = wanted.removeprefix("bytes=").partition("-")
        start, end = int(first or 0), min(int(last or len(clip) - 1), len(clip) - 1)
        self.server.streamed.append(self.server.primary)
        self.send(206 if wanted else 200, clip[start:end + 1], Content_Type="video/mp4", Accept_Ranges="bytes",
                  **({"Content_Range": f"bytes {start}-{end}/{len(clip)}"} if wanted else {}))


def main(engine, project, film):
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.handle_error = lambda *_: None
        server.clip = Path(film).read_bytes()
        server.primary, server.asked, server.streamed = OWN, [], []
        server.base = f"http://127.0.0.1:{server.server_port}"
        Thread(target=server.serve_forever, daemon=True).start()
        settings = Path(project).resolve().parents[1] / ("stash-test-settings-" + uuid.uuid4().hex)
        settings.mkdir()
        try:
            result = subprocess.run([engine, "--path", project, "--xr-mode", "off", "--audio-driver", "Dummy", "--position", "-2400,-1200",
                                     "--max-fps", "60", "--quit-after", "9000", "--script", "res://pcvr_tests/test_stash.gd", "--",
                                     str(server.server_port), KEY], env={**os.environ, "APPDATA": str(settings)}, timeout=150,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            sys.stdout.buffer.write(result.stdout)
            names = [name for name, _ in server.asked]
            if KEY.encode() in result.stdout:
                raise RuntimeError("The key appeared in the engine's log")
            if result.returncode or b"PCVR_STASH_OK" not in result.stdout:
                raise RuntimeError("Stash round trip failed")
            if set(server.streamed) != {OWN, OTHER}:
                raise RuntimeError("Both files should have been streamed: " + str(set(server.streamed)))
            if server.primary != OWN:
                raise RuntimeError("The scene's own file did not get its place back")
            plays = [values for name, values in server.asked if name.startswith("mutation Watched")]
            if sum(name.startswith("mutation Played") for name in names) < 1 or not any(values.get("played", 0) > 0 for values in plays):
                raise RuntimeError("What was watched did not reach the server " + str(names))
            print("PCVR_STASH_SERVER_OK", len(server.asked), len(server.streamed))
        finally:
            server.shutdown()


if __name__ == "__main__":
    main(*sys.argv[1:])
