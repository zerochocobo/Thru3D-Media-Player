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
        if self.path == "/Users/user/FavoriteItems/actor" and self.authorized():
            self.server.actor = False
            return self.send(204)
        self.send(403)

    # A DLNA server that names a file's address only in the list of its folder ("quiet").
    ITEMS = {
        "clip": ("object.item.videoItem","A film",'<res protocolInfo="http-get:*:video/mp4:*" size="1">/cast.mp4</res><res protocolInfo="http-get:*:text/srt:*" xml:lang="zh">/house/film.srt</res><upnp:albumArtURI>/cast.png</upnp:albumArtURI>'),
        "photo": ("object.item.imageItem.photo","A photo",'<res resolution="64x48" protocolInfo="http-get:*:image/png:*">/cast.png?small</res><res resolution="4000x3000" protocolInfo="http-get:*:image/png:*">/cast.png</res>'),
        "plain": ("object.item.imageItem.photo","Without a small one",'<res resolution="4000x3000" protocolInfo="http-get:*:image/png:*">/cast.png</res>'),
        "book": ("object.item","A story",'<res protocolInfo="http-get:*:application/epub+zip:*">/house/story.epub</res>'),
        "song": ("object.item.audioItem.musicTrack","A song",'<res protocolInfo="http-get:*:audio/x-flac:*">/house/7</res>'),
    }

    def browse(self, body):
        import re
        from xml.sax.saxutils import escape
        wanted = re.search("<ObjectID>(.*)</ObjectID>", body)[1]
        rows = "".join(f'<item id="{i}" parentID="0"><dc:title>{t}</dc:title><upnp:class>{c}</upnp:class>{r}</item>' for i,(c,t,r) in self.ITEMS.items()
            if "BrowseDirectChildren" in body and (wanted=="0" or i=="plain") or wanted==i and i!="photo")
        if wanted == "0" and "BrowseDirectChildren" in body:
            rows = '<container id="inner" childCount="1"><dc:title>Inner</dc:title></container><container id="shown" childCount="9"><dc:title>Shown</dc:title><upnp:albumArtURI>/cast.png</upnp:albumArtURI></container>' + rows
        total = rows.count("</item>") + rows.count("</container>")
        self.send(200, ('<s:Envelope xmlns:s="x"><s:Body><u:BrowseResponse xmlns:u="y"><Result>' + escape('<DIDL-Lite xmlns:dc="d" xmlns:upnp="u">' + rows + "</DIDL-Lite>")
            + f"</Result><TotalMatches>{total}</TotalMatches></u:BrowseResponse></s:Body></s:Envelope>").encode())

    def do_POST(self):
        if self.path == "/house/control":
            return self.browse(self.rfile.read(int(self.headers["Content-Length"])).decode())
        if self.path == "/Users/user/FavoriteItems/movie" and self.authorized():
            self.server.stars.append(True)
            return self.send(204)
        if self.path == "/Users/user/FavoriteItems/actor" and self.authorized():
            self.server.actor = True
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
        if self.path == "/dav/pictures/":
            rows += [("/dav/pictures/reel"+n,False) for n in (".mp4",".idx",".sub")]
        elif self.path == "/dav/":
            rows.extend([("/dav/sub/",True),("/other/bad.mp4",False),("/dav/sub/nested.mp4",False)])
        else:
            rows.append(("/dav/sub/clip%20%2B%20%2520.mp4",False))
            rows.append(("/dav/sub/one%20photo.png",False))
            rows += [("/dav/sub/"+n,False) for n in ("clip%20%2B%20%2520.fr.ass","clip%20%2B%20%2520.zh.srt","clip%20%2B%20%2520.danmaku.xml","clip%20%2B%20%2520.si.mix.m4a","other.srt","Who%3F%20%22Me%22%3A%201%2A2.strm")]
        xml = '<D:multistatus xmlns:D="DAV:">'
        for path, folder in rows:
            xml += f'<D:response><D:href>{path}</D:href><D:propstat><D:prop><D:resourcetype>'
            if folder:
                xml += "<D:collection/>"
            xml += f'</D:resourcetype><D:getcontentlength>{len(self.server.poster if path.endswith('.png') else self.server.clip)}</D:getcontentlength></D:prop></D:propstat></D:response>'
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
        if path == "/description.xml":
            return self.send(200, b"<root><device><UDN>uuid:house</UDN><friendlyName>House</friendlyName><serviceList><service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>"
                b"<controlURL>/house/control</controlURL></service></serviceList></device></root>")
        if path == "/moved.srt" and (self.headers.get("Authorization") or self.headers.get("X-Emby-Token")):
            self.server.leaked = True
        if path in ("/house/film.srt", "/moved.srt"):
            return self.send(200,b"1\n00:00:00,000 --> 00:00:04,000\nBeside\n")
        if path in ("/cast.mp4", "/cast.png"):
            if self.headers.get("Authorization") or self.headers.get("X-Emby-Token"):
                return self.send(403)
            if path == "/cast.png": return self.send(200, self.server.poster, Content_Type="image/png")
        elif not self.authorized():
            return self.send(403)
        if path in ("/Items/picture1/File", "/Items/picture2/File", "/Items/picture3/File"):
            self.server.pictures.append(path.split("/")[2])
            return self.send(200,self.server.poster,Content_Type="image/png")
        if path.startswith("/Users/user/Items/picture"):
            return self.send(200,{"Id":path.rsplit("/",1)[1],"Name":"Pair","Type":"Photo","MediaType":"Photo","Path":"/media/pair.png"})
        if path == "/dav/sub/clip%20%2B%20%2520.zh.srt":
            # Kept at another address, as some drives do.
            return self.send(302,Location=f"http://localhost:{self.server.server_port}/moved.srt")
        if path in ("/Videos/movie/version/Subtitles/3/Stream.srt", "/Videos/movie/version/Subtitles/4/Stream.srt"):
            return self.send(200,b"1\n00:00:00,000 --> 00:00:04,000\nBeside\n")
        if path in ("/Videos/movie/version/Subtitles/6/Stream.sup", "/dav/pictures/reel.idx", "/dav/pictures/reel.sub"):
            self.server.drawn.append(path.rsplit(".",1)[1])
            return self.send(200,(self.server.samples/{"sup":"synthetic-pgs.sup","idx":"synthetic-two.idx","sub":"synthetic-two.sub"}[self.server.drawn[-1]]).read_bytes())
        if path == "/dav/sub/Who%3F%20%22Me%22%3A%201%2A2.strm":
            return self.send(200,b"clip + %20.mp4\r\n")
        if path == "/dav/sub/clip%20%2B%20%2520.danmaku.xml":
            return self.send(200,b'<?xml version="1.0"?><i><d p="1.0,1,25,16777215,0,0,0,0">hello</d></i>')
        if path == "/dav/sub/one%20photo.png":
            return self.send(200,self.server.poster,Content_Type="image/png")
        movie = {"Id":"movie","Name":"Sample","Type":"Movie","Path":"https://example.invalid/a.mp4?token=fixture-token","RunTimeTicks":40000000}
        movie["ImageTags"] = {"Primary":"poster"}
        if path in ("/Items/movie/Images/Primary", "/Items/movie/Images/Primary/0"):
            return self.send(200,self.server.poster)
        if path == "/Users/user/Views":
            return self.send(200,{"Items":[{"Id":"lib","Name":"Library","IsFolder":True}]})
        if path in ("/Genres", "/Tags"):
            name = {"/Genres":"Drama","/Tags":"Sea"}[path]
            return self.send(200,{"Items":[{"Id":"7","Name":name}],"TotalRecordCount":1})
        if path == "/Users/user/Items" and ("Genres" in args or "Tags" in args):
            hit = args.get("Genres") == ["Drama"] and args.get("Tags") == ["Sea"]
            return self.send(200,{"Items":[movie] if hit else [],"TotalRecordCount":int(hit)})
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
        actor = {"Id":"actor","Name":"Performer","Type":"Person","UserData":{"IsFavorite":self.server.actor},"ImageTags":{"Primary":"face"}}
        if path == "/Users/user/Items/actor":
            return self.send(200,actor)
        if path == "/Persons":
            if args.get("Filters") != ["IsFavorite"] or args.get("UserId") != ["user"] or "ParentId" in args:
                return self.send(400)
            return self.send(200,{"Items":[actor] if self.server.actor else [],"TotalRecordCount":int(self.server.actor)})
        if path == "/Items/movie/PlaybackInfo":
            # Too many questions at once: the first one is put off.
            self.server.hurried = getattr(self.server,"hurried",0) + 1
            if self.server.hurried == 1:
                return self.send(429, Retry_After=1)
            base = f"http://127.0.0.1:{self.server.server_port}/"
            return self.send(200,{"MediaSources":[{"Id":"unsupported","SupportsDirectPlay":False},
                {"Id":"version","Path":"/media/Sample.mp4","MediaStreams":[{"Type":"Audio","IsExternal":True,"Index":5,"Path":"/media/Sample.si.mix.m4a","DeliveryUrl":"/Videos/movie/version/Audio/5.m4a"},
                    {"Type":"Subtitle","IsExternal":True,"IsTextSubtitleStream":True,"Index":3,"DisplayTitle":"Chinese","Language":"chi"},
                    {"Type":"Subtitle","IsExternal":True,"IsTextSubtitleStream":True,"Index":4,"DisplayTitle":"English","Language":"eng"},
                    {"Type":"Subtitle","IsExternal":True,"Codec":"pgssub","Index":6,"Path":"/media/Sample.chi.sup","Language":"chi"},
                    {"Type":"Subtitle","IsExternal":False,"IsTextSubtitleStream":True,"Index":2}]},{"Id":"other"},
                {"Id":"direct","Protocol":"Http","Path":base+"direct.mp4"},
                {"Id":"fallback","Protocol":"Http","Path":base+"unavailable.mp4"}]})
        if path == "/Videos/movie/stream":
            if args.get("MediaSourceId")==["fallback"]:
                self.server.attempts.add("fallback")
            elif args.get("MediaSourceId") != ["version"]:
                self.server.attempts.add("unexpected server fallback")
                return self.send(400)
        sound = path in ("/dav/sub/clip%20%2B%20%2520.si.mix.m4a", "/Videos/movie/version/Audio/5.m4a")
        if not sound and path not in ("/cast.mp4", "/Videos/movie/stream", "/dav/sub/clip%20%2B%20%2520.mp4", "/dav/pictures/reel.mp4"):
            return self.send(404)
        data = self.server.sound if sound else self.server.clip
        if sound: self.server.sounds.add(path)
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
        server.sound = (Path(sample).parent / "web-stream/other.m4a").read_bytes()
        server.sounds = set()
        server.samples, server.drawn = Path(sample).parent, []
        server.reads = []
        server.attempts = set()
        server.stars = []
        server.actor = False
        server.pictures = []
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
                "--position","-2400,-1200","--max-fps","60","--quit-after","9000",
                "--script","res://pcvr_tests/test_network.gd","--",str(server.server_port)],
                env={**os.environ,"APPDATA":str(settings)}, timeout=240,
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
            if getattr(server,"hurried",0) < 2:
                raise RuntimeError("A server that was asked too fast was not asked again")
            if len(server.sounds) != 2:
                raise RuntimeError("Sound beside a film was not read " + str(server.sounds))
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
