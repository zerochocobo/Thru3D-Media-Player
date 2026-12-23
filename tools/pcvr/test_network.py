"""Private loopback contract test. No network discovery, real accounts or user media."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import sys
from threading import Thread
from urllib.parse import urlsplit, parse_qs

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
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
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            pass

    def do_DELETE(self):
        if self.path == "/Users/user/FavoriteItems/movie" and self.authorized():
            self.server.stars.append(False)
            return self.send(204)
        self.send(403)

    def do_POST(self):
        if self.path == "/Users/user/FavoriteItems/movie" and self.authorized():
            self.server.stars.append(True)
            return self.send(204)
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path.startswith("/Sessions/Playing") and self.authorized() and data["ItemId"] == "movie":
            self.server.reports.append((self.path, data))
            return self.send(204)
        if self.path == "/Users/AuthenticateByName" and data == {"Username":"fixture","Pw":"demo-only"}:
            return self.send(200, {"User":{"Id":"user"},"AccessToken":"fixture-token"})
        self.send(401)

    def do_PROPFIND(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("Depth") != "1" or not self.authorized():
            return self.send(403)
        rows = [(self.path,True)]
        if self.path == "/dav/":
            rows.extend([("/dav/sub/",True),("/other/bad.mp4",False),("/dav/sub/nested.mp4",False)])
        else:
            rows.append(("/dav/sub/clip%20%2B%20%2520.mp4",False))
            rows.append(("/dav/sub/one%20photo.png",False))
        xml = '<D:multistatus xmlns:D="DAV:">'
        for path, folder in rows:
            xml += f'<D:response><D:href>{path}</D:href><D:propstat><D:prop><D:resourcetype>'
            if folder:
                xml += "<D:collection/>"
            xml += f'</D:resourcetype><D:getcontentlength>{len(self.server.clip)}</D:getcontentlength></D:prop></D:propstat></D:response>'
        self.send(207,(xml + "</D:multistatus>").encode())

    def authorized(self):
        if self.path.startswith("/dav/"):
            return self.headers.get("Authorization") == "Basic Zml4dHVyZTpkZW1vLW9ubHk="
        auth = self.headers.get("Authorization") or self.headers.get("X-Emby-Authorization","")
        if auth.startswith("Emby "):
            return self.headers.get("X-Emby-Token") == "fixture-token"
        return auth.startswith("MediaBrowser ") and 'Token="fixture-token"' in auth

    def do_CONNECT(self):
        if self.path == "example.com:443" and not self.headers.get("Authorization"):
            self.server.checks += 1
        self.send(407)

    def do_GET(self):
        parsed = urlsplit(self.path)
        if parsed.netloc:
            if parsed.hostname!="pcvr-route.invalid" or self.headers.get("Authorization"):
                self.server.leaked = True
                return self.send(403)
            self.server.proxied.add(parsed.path)
        path = parsed.path
        args = parse_qs(parsed.query)
        if path == "/System/Info/Public":
            if self.headers.get("X-Emby-Authorization") and not self.headers.get("Authorization"):
                return self.send(200, {"Id":"fixture","Version":"1.0","ProductName":"Jellyfin","OperatingSystem":"fnOS"})
            return self.send(200, {"Id":"fixture","Version":"1.0"})
        if path in ("/direct.mp4", "/unavailable.mp4"):
            if any(self.headers.get(k) for k in ("Authorization","X-Emby-Token","X-Emby-Authorization","Cookie")):
                self.server.leaked = True
                return self.send(403)
            self.server.attempts.add(path)
            if path == "/unavailable.mp4":
                return self.send(503)
            path = "/cast.mp4"
        if path in ("/cast.mp4", "/cast.png"):
            if self.headers.get("Authorization") or self.headers.get("X-Emby-Token"):
                return self.send(403)
            if path == "/cast.png": return self.send(200, self.server.poster, Content_Type="image/png")
        elif not self.authorized():
            return self.send(403)
        if path == "/dav/sub/one%20photo.png":
            return self.send(200,self.server.poster,Content_Type="image/png")
        movie = {"Id":"movie","Name":"Sample","Type":"Movie","Path":"https://example.invalid/a.mp4?token=fixture-token","RunTimeTicks":40000000}
        movie["ImageTags"] = {"Primary":"poster"}
        if path in ("/Items/movie/Images/Primary", "/Items/movie/Images/Primary/0"):
            return self.send(200,self.server.poster)
        if path == "/Users/user/Views":
            return self.send(200,{"Items":[{"Id":"lib","Name":"Library","IsFolder":True}]})
        if path == "/Users/user/Items":
            if "Filters" in args and args["Filters"] == ["IsFavorite"]:
                if "ParentId" in args or "Series" not in args["IncludeItemTypes"][0]:
                    return self.send(400)
                return self.send(200,{"Items":[{"Id":"series","Name":"Series","Type":"Series"}],"TotalRecordCount":1})
            if "SearchTerm" in args and ("ParentId" in args or args["SearchTerm"] != ["A+B"]):
                return self.send(400)
            return self.send(200,{"Items":[movie],"TotalRecordCount":1})
        if path == "/Shows/series/Episodes":
            if args.get("SeasonId") != ["season"] or args.get("Limit") != ["200"]:
                return self.send(400)
            # Listed by date, two rows an answer, and one of them has no file.
            rows = [{"Id":"e10","IndexNumber":10},{"Id":"e2","IndexNumber":2},
                {"Id":"e3","IndexNumber":3,"LocationType":"Virtual"},{"Id":"e1","IndexNumber":1}]
            start = int(args["StartIndex"][0])
            return self.send(200,{"Items":[dict(r,Type="Episode",Name="Part",SeriesId="series",SeasonId="season") for r in rows[start:start+2]],
                "TotalRecordCount":len(rows)})
        if path == "/Users/user/Items/movie":
            return self.send(200,movie)
        if path == "/Items/movie/PlaybackInfo":
            base = f"http://127.0.0.1:{self.server.server_port}/"
            return self.send(200,{"MediaSources":[{"Id":"unsupported","SupportsDirectPlay":False},{"Id":"version"},{"Id":"other"},
                {"Id":"direct","Protocol":"Http","Path":base+"direct.mp4"},
                {"Id":"fallback","Protocol":"Http","Path":base+"unavailable.mp4"}]})
        if path == "/Videos/movie/stream":
            if args.get("MediaSourceId")==["fallback"]:
                self.server.attempts.add("fallback")
            elif args.get("MediaSourceId") != ["version"]:
                self.server.attempts.add("unexpected server fallback")
                return self.send(400)
        if path not in ("/cast.mp4", "/Videos/movie/stream", "/dav/sub/clip%20%2B%20%2520.mp4"):
            return self.send(404)
        data = self.server.clip
        header = self.headers.get("Range","")
        if not header.startswith("bytes="):
            return self.send(416)
        start = int(header[6:].split("-")[0])
        if not 0 <= start < len(data):
            return self.send(416)
        self.server.reads.append((self.headers.get("Authorization","").split(" ",1)[0] or ("fnOS" if self.headers.get("X-Emby-Authorization") else ""), start))
        self.send(206, data[start:], Content_Range=f"bytes {start}-{len(data)-1}/{len(data)}")

def main(engine, project, sample):
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        server.handle_error = lambda *_: None
        server.clip = Path(sample).read_bytes()
        server.poster = Path(sample).with_name("pcvr-photo.png").read_bytes()
        server.reads = []
        server.attempts = set()
        server.stars = []
        server.reports = []
        server.proxied, server.checks, server.leaked = set(), 0, False
        if len(server.clip) < 1000:
            raise ValueError("Missing test clip")
        worker = Thread(target=server.serve_forever,daemon=True)
        worker.start()
        import uuid
        settings = Path(project).resolve().parents[1] / ("network-test-settings-"+uuid.uuid4().hex)
        settings.mkdir()
        try:
            result = subprocess.run([engine,"--path",project,"--xr-mode","off","--audio-driver","Dummy",
                "--position","-2400,-1200","--max-fps","60","--quit-after","3000",
                "--script","res://pcvr_tests/test_network.gd","--",str(server.server_port)],
                env={**os.environ,"APPDATA":str(settings)}, timeout=130,
                stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            output = result.stdout
            if any(secret in output for secret in [b"demo-only",b"fixture-token",b"Zml4dHVyZTpkZW1vLW9ubHk="]):
                raise RuntimeError("Fixture secret appeared in engine logs")
            sys.stdout.buffer.write(output)
            # The deliberately unavailable STRM endpoint returns 503, once, before the server fallback opens.
            if b"ERROR:" in output or output.count(b"Not opened: ") != 1:
                raise RuntimeError("Expected one failed direct open and no errors")
            if result.returncode or b"PCVR_NETWORK_OK" not in output or b"instances leaked" in output:
                raise RuntimeError("Network playback test failed")
            for scheme in ("Basic", "MediaBrowser", "Emby", "fnOS"):
                offsets = {start for auth, start in server.reads if auth == scheme}
                if 0 not in offsets or not any(offsets):
                    raise RuntimeError(f"Missing byte-range seek for {scheme}")
            if server.checks != 1 or server.proxied != {"/cast.mp4","/cast.png"} or server.leaked:
                raise RuntimeError("Wrong proxy routing")
            if server.attempts != {"/direct.mp4", "/unavailable.mp4", "fallback"}:
                raise RuntimeError("STRM routing mismatch " + str(server.attempts))
            if server.stars != [True, False] * 3:
                raise RuntimeError("Server favorite toggle missing")
            stops = [p for path, p in server.reports if path == "/Sessions/Playing/Stopped"]
            minimal = {"ItemId","MediaSourceId","PlaySessionId","PositionTicks"}
            if (len(stops) != 2 or min(x["PositionTicks"] for x in stops) < 40000000
                    or sum(set(x)==minimal for x in stops)!=1
                    or sum(x.get("QueueableMediaTypes")==["Video"] for x in stops)!=1):
                raise RuntimeError("Confirmed playback reports missing " + str(server.reports))
            print("PCVR_RANGE_OK",len(server.reads))
        finally:
            server.shutdown()
            worker.join()

if __name__ == "__main__":
    main(*sys.argv[1:])
