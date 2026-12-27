"""Subtitle search, private store and save-beside-video in the native companion. The relay is on this computer."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import sys
import tempfile
import threading
import time
import unittest

from test_services import ServiceTest

SRT = b"1\n00:00:01,000 --> 00:00:03,000\nFixture line\n\n2\n00:00:04,000 --> 00:00:05,000\nSecond line\n"


class Relay(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def handle(self):
        try:
            super().handle()
        except ConnectionError:
            pass        # the cancelled request

    def answer(self, body, code=200, **headers):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        self.send_response(code)
        for key, value in headers.items():
            self.send_header(key.replace("_", "-"), value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.server.seen.append((self.path, None))
        rows = [dict(id="603", mediaType="movie", title="Fixture\u0007 Film", releaseYear=1999),
                dict(id="../x", mediaType="movie", title="Bad"), dict(id="604", mediaType="person", title="Bad")]
        self.answer(dict(results=rows))

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.seen.append((self.path, body))
        mode = self.server.mode
        if mode == "slow":
            time.sleep(4)
        if mode == "hour":
            return self.answer(b"", 429, X_Subtitle_Limit="network-hour", Retry_After="600")
        if mode == "redirect":
            return self.answer(b"", 302, Location="http://127.0.0.1:9/")
        if self.path.endswith("/search"):
            row = lambda ref, form="srt": dict(ref=ref, format=form, language="zh", ticket="ticket-" + ref,
                                              release="WEB/1080p", machine=ref == "b", hi=False)
            return self.answer(dict(items=[row("a"), row("b"), row("c", "exe")]))
        if body["ticket"] in self.server.spent:
            return self.answer(b"", 410)
        self.server.spent.add(body["ticket"])
        self.answer(b"<html>not a subtitle</html>" if mode == "html" else SRT)


class SubtitleTest(ServiceTest):
    def setUp(self):
        super().setUp()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Relay)
        self.server.daemon_threads = True
        self.server.seen, self.server.spent, self.server.mode = [], set(), ""
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name) / "store"
        self.films = Path(folder.name) / "films"
        self.films.mkdir()
        self.number = 0

    def start(self, action, film="file:///D:/fixture.mp4", playlist=-1, target=None, **values):
        self.number += 1
        reply = self.ask("subtitle_run", id=self.number, root=str(self.root), uri=film, playlist=playlist,
                         relay=f"http://127.0.0.1:{self.server.server_port}", input=dict(action=action, **values), **(target or {}))
        self.assertTrue(reply["success"])
        return self.number

    def wait(self, number):
        end = time.monotonic() + 15
        while time.monotonic() < end:
            reply = self.ask("subtitle_poll", id=number, wait=100)
            self.assertTrue(reply["success"])
            if "result" in reply:
                return reply["result"]
        self.fail("No answer")

    def run_one(self, action, **values):
        return self.wait(self.start(action, **values))

    def search(self, **values):
        return self.run_one("search", id="603", type="movie", language="zh", title="Fixture Film", year=1999, **values)

    def film(self, name="Film.mkv"):
        path = self.films / name
        path.write_bytes(b"film")
        return dict(video=str(path), size=4)

    def test_search_store_and_remove(self):
        first = self.run_one("list", name="The.Fixture.Film.1999.1080p.mkv")
        self.assertEqual([], first["files"])
        self.assertEqual(1999, first["hint"]["year"])
        disc = self.run_one("list", name="VIDEO_TS.IFO", folders=["VIDEO_TS", "Fast & Furious (2009)"])["hint"]
        self.assertEqual(("Fast & Furious", 2009), (disc["query"], disc["year"]))
        show = self.run_one("list", name="02.mkv", series="Fixture: Show", season=1, episode=2)["hint"]
        self.assertEqual(("Fixture: Show", 1, 2), (show["query"], show["season"], show["episode"]))
        self.assertTrue(self.run_one("titles", query="Fast & Furious", year=2009)["titles"])
        self.assertEqual("invalid", self.run_one("titles", query="C:\\films\\a.mkv")["error"])
        self.server.seen.clear()
        self.assertIn("Fixture Film", first["hint"]["query"])
        self.assertEqual([], self.server.seen)      # listing is offline
        titles = self.run_one("titles", query="Fixture Film", locale="zh-CN")["titles"]
        self.assertEqual([("603", "movie")], [(t["id"], t["type"]) for t in titles])
        self.assertNotIn("\u0007", titles[0]["title"])
        found = self.search(remember=True)
        self.assertEqual(["a", "b"], sorted(i["ref"] for i in found["items"]))
        self.assertNotIn("ticket", json.dumps(found))
        got = self.run_one("download", ref="a")
        uri = got["saved"]
        self.assertRegex(uri, r"^substore://local/[0-9a-f]{64}\.srt$")
        self.assertEqual([uri], [f["uri"] for f in got["files"]])
        self.assertEqual(SRT, (self.root / uri.rsplit("/", 1)[1]).read_bytes())
        self.assertEqual("603", self.run_one("list", name="x.mkv")["choice"]["id"])
        # A second film does not see it. The disc's other title does not either.
        self.assertEqual([], self.run_one("list", film="file:///D:/other.mp4", name="x")["files"])
        self.assertEqual([], self.run_one("list", playlist=3, name="x")["files"])
        self.assertGreater(self.ask("subtitle_storage", root=str(self.root), clear=False)["bytes"], len(SRT) - 1)
        self.assertEqual([], self.run_one("remove", uri=uri)["files"])

    def test_remember_is_optional(self):
        self.search(remember=False)
        self.assertNotIn("choice", self.run_one("list", name="x.mkv"))

    def test_failures(self):
        self.assertEqual("expired", self.run_one("download", ref="a")["error"])
        self.server.mode = "hour"
        limited = self.search()
        self.assertEqual("network_hour", limited["error"])
        self.assertRegex(limited["retry_at"], r"^\d\d:\d\d$")
        self.server.mode = "redirect"
        self.assertEqual("unavailable", self.search()["error"])
        self.server.mode = ""
        self.search()
        self.server.mode = "html"
        self.assertEqual("invalid", self.run_one("download", ref="a")["error"])
        self.assertFalse(any(self.root.glob("*.srt")))
        self.server.shutdown()
        self.server.server_close()
        self.assertEqual("offline", self.run_one("titles", query="Fixture Film")["error"])

    def test_cancel(self):
        self.server.mode = "slow"
        slow = self.start("search", id="603", type="movie", language="zh")
        time.sleep(.3)
        began = time.monotonic()
        self.assertTrue(self.ask("subtitle_cancel")["success"])
        self.assertEqual("cancelled", self.wait(slow)["error"])
        self.assertEqual([], self.run_one("list", name="x")["files"])
        self.assertLess(time.monotonic() - began, 2)

    def test_export(self):
        self.search()
        uri = self.run_one("download", ref="a")["saved"]
        done = self.run_one("export", uri=uri, target=self.film())
        self.assertNotIn("error", done, done)
        saved = [p for p in self.films.iterdir() if p.suffix == ".srt"]
        self.assertEqual(1, len(saved))
        self.assertTrue(saved[0].name.startswith("Film."))
        self.assertEqual(SRT, saved[0].read_bytes())
        # The existing file is never replaced.
        saved[0].write_bytes(b"edited by the viewer")
        again = self.run_one("export", uri=uri, target=self.film())
        self.assertEqual("export_exists", again.get("error"), again)
        self.assertEqual(b"edited by the viewer", saved[0].read_bytes())
        self.assertEqual("export_changed", self.run_one("export", uri=uri, target=dict(self.film("B.mkv"), size=9))["error"])
        self.assertEqual("export_disabled", self.run_one("export", uri=uri, target=dict(refused="export_disabled"))["error"])
        self.assertEqual("export_source", self.run_one("export", uri=uri)["error"])
        self.assertEqual(["B.mkv", "Film.mkv", saved[0].name], sorted(p.name for p in self.films.iterdir()))

    def test_only_this_computer_can_answer_for_the_service(self):
        reply = self.ask("subtitle_run", id=1, root=str(self.root), uri="x", relay="http://192.0.2.1:80", input=dict(action="list"))
        self.assertFalse(reply.get("success"))


def load_tests(loader, _tests, _pattern):
    return unittest.TestSuite(SubtitleTest(n) for n in loader.getTestCaseNames(SubtitleTest) if n not in vars(ServiceTest))


if __name__ == "__main__":
    if len(sys.argv) > 1 and not sys.argv[1].startswith("-"):
        ServiceTest.program = Path(sys.argv.pop(1)).absolute()
    unittest.main()
