"""Black-box checks for the native player companion. Uses no live accounts."""
import base64
import json
from pathlib import Path
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import time
import tempfile
import threading
import struct
import subprocess
import sys
import unittest
from urllib.request import Request, urlopen

from disc_server import damaged_image
import services


def clip(units, video, kind):
    """A Blu-ray stream of [units] groups of packets, numbered so that every one is different."""
    def packet(pid, serial, start=False, payload=b""):
        return bytes(4) + bytes([0x47, 64 * start | pid >> 8, pid & 255, 16 | serial & 15]) + (payload or serial.to_bytes(3, "big")).ljust(184, b"\xff")
    tracks = b"".join(bytes([k, 0xe0 | pid >> 8, pid & 255, 0xf0, 0]) for k, pid in [(kind, video)] + [(0x83, 0x1100)] * (kind == 0x1b))
    table = bytes([0, 2, 0xb0, 13 + len(tracks), 0, 1, 1, 0, 0, 0xf0, 1, 0xf0, 0]) + tracks + bytes(4)
    head = [packet(0, 0, True, bytes([0, 0, 0xb0, 13, 0, 1, 1, 0, 0, 0, 1, 0xe1, 0, 0, 0, 0, 0])), packet(0x100, 0, True, table)]
    return b"".join(head + [packet(video, i) for i in range(2, units * 32)])


class DestinationTest(unittest.TestCase):
    def test_refuse_production_outputs(self):
        for name in ["android", "app/godot", "app/pcvr", ".", "build/pcvr", "build/pcvr/../../android"]:
            with self.assertRaises(ValueError):
                services.destination(services.ROOT / name)


class ServiceTest(unittest.TestCase):
    program = None

    def setUp(self):
        if not self.program:
            self.skipTest("Run with the path to the companion")
        self.child = subprocess.Popen([str(self.program)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.addCleanup(self.close)

    def close(self):
        self.child.stdin.close()
        try:
            self.assertEqual(self.child.wait(timeout=10), 0)
        finally:
            if self.child.poll() is None:
                self.child.kill()
                self.child.wait()
            self.child.stdout.close()

    def ask(self, op, **data):
        raw = json.dumps(dict(op=op, **data)).encode()
        self.child.stdin.write(struct.pack("<I", len(raw)) + raw)
        self.child.stdin.flush()
        size, = struct.unpack("<I", self.child.stdout.read(4))
        self.assertTrue(0 < size <= 48 * 1024 * 1024)
        return json.loads(self.child.stdout.read(size))

    def test_remote_session(self):
        # Intentionally offset the UI epoch from the child. No discovery or requests.
        pairs = {"192.168.0.2:47989":dict(ip="192.168.0.2",port=47989,name="Fixture",id="do-not-log")}
        def send(epoch, action="", **kwargs):
            return self.ask("remote",client=epoch,focus=True,discover=False,action=action,**kwargs)
        def wait(epoch,predicate,response):
            deadline=time.monotonic()+4
            while not predicate(response):
                self.assertLess(time.monotonic(),deadline)
                time.sleep(.01)
                response=send(epoch)
            return response
        scan=send(80,"scan",args={},pairs=json.dumps(pairs))
        status=wait(80,lambda r:r["status"]["state"]=="list",scan)["status"]
        self.assertEqual(80,status["epoch"])
        self.assertNotIn("do-not-log",json.dumps(status))
        self.assertTrue(status["hosts"][0]["paired"])
        self.assertFalse(send(81,"quit",args={"epoch":1}).get("success"))
        self.assertEqual("list",send(80)["status"]["state"])
        forget=send(82,"forget",args={"ip":"192.168.0.2"})
        self.assertEqual("{}",wait(82,lambda r:"store" in r,forget)["store"])
        denied=send(82,saved=False)
        self.assertEqual("storage",wait(82,lambda r:r["status"]["state"]=="error",denied)["status"]["error"])
        kept=send(83,"scan",args={})
        self.assertEqual(1,len(wait(83,lambda r:r["status"]["state"]=="list",kept)["status"]["hosts"]))
        end=send(84,"stop",args={})
        wait(84,lambda r:r["status"]["state"]=="idle",end)

    def test_web(self):
        info = self.ask("web", event="init")
        self.assertEqual(info["server"], "")
        target = self.ask("web", event="address", url="example.org")["url"]
        self.assertTrue(target.startswith("https://example.org"))
        self.assertEqual(self.ask("web", event="address", url="file:///C:/")["url"], "")
        result = self.ask("web", event="visit", url=target, title="Example")
        self.assertEqual(len(result["snapshot"]["history"]), 1)
        self.assertNotIn("save",result)
        result = self.ask("web", event="edit", request=dict(action="toggle_bookmark",url=target,title="Example"))
        self.assertEqual(json.loads(result["save"])["bookmarks"][0]["url"],target)
        self.assertEqual(json.loads(result["save"])["history"],[])
        result = self.ask("web",event="visit",url=target,title="Example",record=True)
        self.assertEqual(json.loads(result["save"])["history"][0]["url"],target)
        cleared = self.ask("web",event="edit",request=dict(action="clear_history"))
        self.assertEqual(cleared["snapshot"]["history"],[])
        self.assertEqual(len(cleared["snapshot"]["bookmarks"]),1)

    def test_voice_effect(self):
        samples = b"".join(struct.pack("<h", (i % 120 - 60) * 100) for i in range(1600))
        for style in range(1, 5):
            result = self.ask("voice_effect", style=style, pcm=base64.b64encode(samples).decode())
            voice = base64.b64decode(result["pcm"])
            self.assertEqual(len(voice), len(samples))
            self.assertNotEqual(voice, samples)

    def test_speech(self):
        def plan(text, line):
            return self.ask("speech", voice="Ava", language="en", line=line,
                            events=[dict(start=1, end=4, text=text)])
        self.assertTrue(plan("English", 2)["line_missing"])
        bilingual = plan("English\nSecond sentence", 2)
        self.assertFalse(bilingual["line_missing"])
        cue, = bilingual["cues"]
        self.assertEqual(cue["text"], "Second sentence.")
        self.assertEqual(cue["start"], 1)
        self.assertEqual(cue["attempts"][0]["skip"], 0)
        self.assertTrue(cue["attempts"][-1]["precision"])

    def test_detection(self):
        raw = "<i>日语字幕</i>".encode("gb18030")
        data = base64.b64encode(raw).decode()
        sample = self.ask("decode", sample=True, bytes=data)
        self.assertEqual(base64.b64decode(sample["sample"]), " 日语字幕 ".encode("gb18030"))
        self.assertEqual(self.ask("decode", detected={"GB18030":99}, bytes=data)["text"],"<i>日语字幕</i>")

    def test_rules(self):
        def cue(start, text, language="en"):
            return dict(a=start, b=start+1000, text=text, language=language)
        rows = [cue(0, "abc"*20), cue(1000, "Hello"), cue(1010, "Hello"), cue(3000, "Hello"),
                cue(5000, "你好", "zh"), cue(8000, "Invalid") | dict(b=10)]
        work = self.ask("film", rows=rows, target="zh-Hans", language="auto")
        self.assertEqual([c["text"] for c in work["cues"]], ["Hello"])
        self.assertEqual([c["a"] for c in work["rows"]], [1000,3000,5000])
        self.assertEqual(work["translated"], 1)
        self.assertEqual(work["after"][-1]["text"], "你好")
        done = self.ask("commit", rows=[dict(text="Hello", language="en", translation="您好")])
        self.assertEqual(done["translated"], 3)
        self.assertEqual(done["cues"], [])
        restored = self.ask("film", rows=done["rows"], target="zh-Hans", language="auto")
        self.assertEqual(restored["cues"], [])
        text = self.ask("srt", rows=restored["rows"], translated=True)["srt"]
        self.assertEqual(text.count("您好"), 2)
        self.assertIn("00:00:05,000 --> 00:00:06,000\n你好", text)

    def test_layout(self):
        import base64
        mode = {"geometry":2, "stereo_sbs":True,"fisheye_fov":190}
        reply = self.ask("capture", folder=tempfile.gettempdir(), home=tempfile.gettempdir(),
                         request=dict(kind="screenshot", mode=mode, source_name="clip.mov", position_us=0))
        self.assertEqual("clip_00-00-00.000", reply["base"])
        prefix = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC")
        encoded = prefix + base64.b64decode(reply["chunk"])
        def read(content):
            return self.ask("capture_read",prefix=base64.b64encode(content).decode()).get("mode", {})
        self.assertTrue(read(encoded)["stereo_sbs"])
        self.assertEqual(read(encoded)["fisheye_fov"],190)
        self.assertFalse(read(encoded[:-1]+bytes([encoded[-1]^1])))

    def plan(self, folder, kind="clip", start=1000000, end=2500000, one_eye=False, home=None, **more):
        request = dict(kind=kind, mode=dict(geometry=1, stereo_sbs=True), source_name="Movie_180_LR.mkv", title="My film")
        request |= dict(position_us=start) if kind == "screenshot" else dict(start_us=start, end_us=end)
        if kind == "clip": request["loop_id"] = "a"
        return self.ask("capture", request=request | more, folder=str(folder), home=str(home or folder), one_eye=one_eye, size=[4096, 2048])

    def test_saved_names(self):
        with tempfile.TemporaryDirectory() as made:
            folder = Path(made)
            shot = "Movie_180_LR_00-00-01.000"
            clip = "Movie_180_LR_00-00-01.000--00-00-02.500"
            self.assertEqual(shot, self.plan(folder, "screenshot")["base"])
            self.assertEqual(clip, self.plan(folder, "live_clip")["base"])
            self.assertEqual(clip, self.plan(folder)["base"])
            # Taken names are numbered. A file of the other kind is not in the way.
            (folder/(shot + ".png")).write_bytes(b"x")
            (folder/(shot + "_2.png")).write_bytes(b"x")
            self.assertEqual(shot + "_3", self.plan(folder, "screenshot")["base"])
            (folder/(clip + ".mkv")).write_bytes(b"x")
            self.assertEqual(clip + "_2", self.plan(folder, "live_clip")["base"])
            # The same loop again, by today's name and by the one before it; an empty file is no clip.
            self.assertEqual(clip + ".mkv", self.plan(folder)["exists"])
            (folder/(clip + ".mkv")).unlink()
            older = folder/("pcvr-clip-" + clip + ".mp4")
            older.write_bytes(b"")
            self.assertEqual(clip, self.plan(folder)["base"])
            older.write_bytes(b"x")
            self.assertEqual(older.name, self.plan(folder)["exists"])
            # A film that must not be named.
            self.assertRegex(self.plan(folder, source_name="", title="secret")["base"], r"^clip_\d{8}_\d{6}_\d{3}$")

    def test_saved_names_by_rule(self):
        with tempfile.TemporaryDirectory() as made:
            folder = Path(made)
            rule = dict(name_rule=dict(parts=["title", "kind", "layout", "text"], gap="-", text="mine"))
            self.assertEqual("My film-screenshot-180_LR-mine", self.plan(folder, "screenshot", **rule)["base"])
            self.assertEqual("My film-recording-180_LR-mine", self.plan(folder, "live_clip", **rule)["base"])
            # One eye of a spatial film is saved flat.
            flat = self.plan(folder, one_eye=True, packing="spatial", **rule)
            self.assertEqual("My film-clip-180-mine", flat["base"])
            self.assertFalse(json.loads(flat["mode"])["stereo_sbs"])
            first = self.plan(folder, **rule)
            self.assertEqual("My film-clip-180_LR-mine", first["base"])
            name = first["base"] + ".mp4"
            (folder/name).write_bytes(b"x")
            self.assertTrue(self.ask("capture_saved", home=str(folder), record=first["record"], name=name)["noted"])
            self.assertEqual(name, self.plan(folder, **rule)["exists"])
            # Another range, or another rule, is another clip; a deleted one can be saved again.
            self.assertEqual(first["base"] + "_2", self.plan(folder, end=3000000, **rule)["base"])
            self.assertIn("base", self.plan(folder, name_rule=dict(parts=["title", "text"], gap="-", text="mine")))
            self.assertNotIn("Movie_180", (folder/"saved_clips.json").read_text(encoding="utf8"))
            (folder/name).unlink()
            self.assertEqual(first["base"], self.plan(folder, **rule)["base"])

    def test_saved_names_beside_older_files(self):
        # Before they had a folder of their own, files were saved among the player's data. They stay there.
        with tempfile.TemporaryDirectory() as made:
            home = Path(made)
            folder = home/"Captures" # not there before the first file
            clip = "Movie_180_LR_00-00-01.000--00-00-02.500"
            rule = dict(name_rule=dict(parts=["title", "kind"], gap="-", text=""))
            self.assertEqual(clip, self.plan(folder, home=home)["base"])
            for name in (clip + ".mp4", "pcvr-clip-" + clip + ".mkv"):
                (home/name).write_bytes(b"x")
                self.assertEqual({"success": True, "exists": name, "older": True}, self.plan(folder, home=home))
                (home/name).unlink()
            # A picture or recording there is not in the way of a new one.
            (home/"Movie_180_LR_00-00-01.000.png").write_bytes(b"x")
            self.assertEqual("Movie_180_LR_00-00-01.000", self.plan(folder, "screenshot", home=home)["base"])
            # The record stays with the player's data and knows a clip in either place, the new one first.
            first = self.plan(folder, home=home, **rule)
            self.ask("capture_saved", home=str(home), record=first["record"], name="a.mp4")
            self.assertTrue((home/"saved_clips.json").is_file())
            (home/"a.mp4").write_bytes(b"x")
            self.assertTrue(self.plan(folder, home=home, **rule)["older"])
            folder.mkdir()
            (folder/"a.mp4").write_bytes(b"x")
            self.assertEqual({"success": True, "exists": "a.mp4", "older": False}, self.plan(folder, home=home, **rule))
            self.assertEqual(["a.mp4"], [p.name for p in folder.iterdir()])

    def test_saved_names_in_deep_folder(self):
        # The folder need not exist to be measured. Windows opens nothing longer than 259 characters.
        for deep in (60, 150, 200, 215):
            folder = Path("C:/") / ("d" * (deep - 3))
            for kind, rule in (("screenshot", {}), ("clip", {}), ("clip", dict(name_rule=dict(parts=["name", "time", "text"], gap="_", text="t" * 24)))):
                base = self.plan(folder, kind, source_name="很长的片名" * 40 + ".mkv", **rule)["base"]
                self.assertLessEqual(len(str(folder/(base + "_9999.png"))), 259)
                self.assertLessEqual(len(base.encode()), 240)
                if deep <= 150: self.assertIn("00-00-01.000", base)
                self.assertTrue(base)

    def test_saved_views(self):
        with tempfile.TemporaryDirectory() as made:
            folder = Path(made)
            shot = "Movie_180_LR_00-00-01.000"
            clip = "Movie_180_LR_00-00-01.000--00-00-02.500"
            one, piece = (name.replace("_LR", "") for name in (shot, clip)) # no pair any more, and not called one
            flat = dict(stereo_sbs=False, top_bottom=False, stereo_half=False, swap_eyes=False)
            film = lambda **more: dict(geometry=1, stereo_sbs=True) | more
            # One eye: which half goes to the film program, and a name and a mark of its own.
            for eye, name in enumerate(("_left", "_right")):
                for kind, base in (("screenshot", one), ("live_clip", piece), ("clip", piece)):
                    kept = self.plan(folder, kind, view=dict(eye=eye))
                    self.assertEqual(base + name, kept["base"])
                    self.assertEqual([eye, 0, 0], kept["cut"])
                    self.assertEqual(flat, {k: json.loads(kept["mode"])[k] for k in flat})
                    self.assertFalse({"look", "both_eyes", "other_eye"} & kept.keys())
            self.assertEqual([1, 0, 0], self.plan(folder, "screenshot", mode=film(swap_eyes=True), view=dict(eye=0))["cut"])
            self.assertEqual([1, 1, 1], self.plan(folder, "screenshot", mode=film(top_bottom=True, stereo_half=True), view=dict(eye=1))["cut"])
            # A film with one picture has nothing to take away.
            plain = self.plan(folder, "screenshot", mode=dict(geometry=1, stereo_sbs=False), view=dict(eye=1))
            self.assertEqual((shot, False), (plain["base"], "cut" in plain))
            # The same loop kept another way is another clip. Neither is taken for the whole one.
            (folder/(clip + ".mp4")).write_bytes(b"x")
            self.assertEqual(piece + "_left", self.plan(folder, view=dict(eye=0))["base"])
            (folder/(piece + "_left.mp4")).write_bytes(b"x")
            self.assertEqual(piece + "_left.mp4", self.plan(folder, view=dict(eye=0))["exists"])
            self.assertEqual(piece + "_right", self.plan(folder, view=dict(eye=1))["base"])
            self.assertEqual(clip + ".mp4", self.plan(folder)["exists"])
            rule = dict(name_rule=dict(parts=["title", "kind"], gap="-", text=""))
            records = {self.plan(folder, **rule, **kept)["record"] for kept in ({}, dict(view=dict(eye=0)), dict(view=dict(eye=1)))}
            self.assertEqual(3, len(records))
            # The view ahead: an ordinary flat picture, as fine as the film straight ahead.
            look = [1, 0, 0, 0, 1, 0, 0, 0, -1, 0, 0, 0, 0.7673, 0.4316, 0, 0]
            ahead = self.plan(folder, "screenshot", view=dict(eye=0, look=look))
            self.assertEqual([0, 0, 0], ahead["cut"])
            self.assertEqual([1, 180], ahead["lens"])
            self.assertEqual(0, json.loads(ahead["mode"])["geometry"])
            self.assertEqual(16, len(ahead["look"]))
            self.assertAlmostEqual(0.7673 / 0.4316, ahead["size"][0] / ahead["size"][1], 2)
            self.assertEqual(-1, self.plan(folder, "screenshot", mode=dict(geometry=3, stereo_sbs=False), view=dict(eye=0, look=look))["cut"][0])
            # Eyes in two streams: the file gives the one it holds first; where they take turns it stays whole.
            apart = lambda eye, one: self.plan(folder, start=0, one_eye=one, packing="spatial", view=dict(eye=eye, apart=True))
            self.assertFalse({"cut", "both_eyes", "other_eye"} & apart(0, True).keys())
            self.assertTrue(apart(1, True)["other_eye"])
            self.assertTrue(apart(0, False)["both_eyes"] and apart(1, False)["both_eyes"])
            # Found again, and told again what it holds.
            for one, told in ((True, "other_eye"), (False, "both_eyes")):
                name = apart(1, one)["base"] + ".mp4"
                (folder/name).write_bytes(b"x")
                self.assertEqual({"success": True, "exists": name, "older": True, told: True}, apart(1, one))
                (folder/name).unlink()

    def test_name_examples(self):
        mode = dict(version=1, geometry=0, stereo_sbs=False)
        ask = {k: dict(kind=k, mode=mode, start_us=754567000, end_us=780000000, source_name="Show.S01E02.1080p.mkv", title="Show S01E02 Pilot",
                       name_rule=dict(parts=["title", "kind"], gap=" ", text="")) for k in ("screenshot", "recording")}
        names = json.loads(self.ask("capture_names", json=json.dumps(ask))["names"])
        self.assertEqual("Show S01E02 Pilot screenshot.png", names["screenshot"])
        self.assertEqual("Show S01E02 Pilot recording.mp4", names["recording"])
        self.assertEqual("00-12-34.567", names["parts"]["time"])
        self.assertEqual("{}", self.ask("capture_names", json="[")["names"])
        for one in ask.values(): one.update(mode=dict(mode, stereo_sbs=True), view=dict(eye=1), name_rule=dict(parts=["name", "time"], gap="_", text=""))
        names = json.loads(self.ask("capture_names", json=json.dumps(ask))["names"])
        self.assertTrue(names["screenshot"].endswith("_right.png") and names["recording"].endswith("_right.mp4"), names)

    def test_decoder(self):
        for encoding, text in (("GB18030", "字幕"), ("Big5", "電影"), ("cp949", "한글"),
                               ("windows-1252", "café"), ("UTF-16LE", "映画")):
            self.assertEqual(self.ask("decode", charset=encoding,
                bytes=base64.b64encode(text.encode(encoding)).decode())["text"], text)

    def test_library(self):
        with tempfile.TemporaryDirectory(dir=self.program.parent) as folder:
            book = Path(folder)/"fixture.txt"
            book.write_text("A memorable line of text.", encoding="utf8")
            opened = self.ask("book", path=str(book))
            self.assertTrue(opened["chapters"])
            self.assertIn("memorable", str(self.ask("chapter", index=0)["blocks"]))
            self.assertIn("memorable", str(self.ask("book_search", query="memorable")))
            self.assertIn("memorable", self.ask("book_excerpt", at="0/0/0")["text"])
            video = Path(folder)/"sample.mp4"
            video.touch()
            xml = video.with_suffix(".danmaku.xml")
            xml.write_text('<i><d p="1.50,1,25,16777215,1,0,0,2">Hello</d></i>', encoding="utf8")
            data = self.ask("sidecar", path=str(video))
            self.assertIn("Hello", data["segments"]["1"])
            xml.write_text('<!DOCTYPE i><i/>', encoding="utf8")
            self.assertFalse(self.ask("sidecar", path=str(video))["segments"])

    def test_receiver(self):
        self.assertTrue(self.ask("listen", enabled=True, loopback=True)["enabled"])
        for _ in range(100):
            state = self.ask("status")
            if state.get("running"): break
            time.sleep(.02)
        self.assertTrue(state["running"], state)
        self.assertEqual(state["address"], "127.0.0.1")
        def call(action, params):
            service = "urn:schemas-upnp-org:service:AVTransport:1"
            raw = ('<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>'
                   f'<u:{action} xmlns:u="{service}"><InstanceID>0</InstanceID>{params}'
                   f'</u:{action}></s:Body></s:Envelope>')
            http = HTTPConnection("127.0.0.1",state["port"], timeout=4)
            try:
                http.request("POST","/AVTransport/control",raw,{"SOAPAction": f'"{service}#{action}"',"Content-Type":"text/xml"})
                response = http.getresponse()
                self.assertEqual(response.status, 200, response.read()[:350])
            finally:
                http.close()
        # Only a proposal. No connection to the proposed stream is made.
        address = "http://192.0.2.1/sample.mp4"
        call("SetAVTransportURI", f"<CurrentURI>{address}</CurrentURI><CurrentURIMetaData/>")
        call("Play", "<Speed>1</Speed>")
        state = self.ask("status")
        token = state["pending_token"]
        self.assertGreater(token,0)
        self.assertNotIn("uri", self.ask("accept", token=token+1))
        self.assertEqual(self.ask("accept", token=token)["uri"], address)
        self.assertTrue(self.ask("publish",state=dict(token=token,state="PLAYING",position_ms=500))["success"])
        self.ask("finish", token=token)
        self.assertFalse(self.ask("listen", enabled=False)["enabled"])

    def film(self, **where):
        told = self.ask("disc_image", recover=True, **where)
        if "url" not in told: return None
        def read(first=0, last=""):
            with urlopen(Request(told["url"], headers={"Range": f"bytes={first}-{last}"}), timeout=20) as answer: return answer.read()
        data = read()
        self.assertEqual(told["size"], len(data))
        self.assertTrue(data[len(data) // 3:len(data) // 3 + 5000] == read(len(data) // 3, len(data) // 3 + 4999))
        return told["stereo"], data

    def test_damaged_disc(self):
        main, other = clip(90, 0x1011, 0x1b), clip(60, 0x1012, 0x20)
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, "film.iso")
            def disc(data):
                self.ask("disc_image", recover=True, path=str(Path(folder, "none.iso"))) # lets go of the last one
                path.write_bytes(data)
                return self.film(path=str(path))
            for start in (True, False):
                self.assertTrue((False, main) == disc(damaged_image(main, start=start)))
                stereo, both = disc(damaged_image(main, other, start=start))
                self.assertTrue(stereo)
                self.assertEqual(0, len(both) % 6144)
                self.assertTrue(all(both[i] == 0x47 for i in range(4, len(both), 192)))
                # Every numbered packet of both eyes, each eye's in its order.
                for pid, own in ((0x1011, main), (0x1012, other)):
                    numbers = lambda data: [data[i + 8:i + 11] for i in range(0, len(data), 192) if (data[i + 5] & 31) << 8 | data[i + 6] == pid]
                    self.assertTrue(numbers(own) == numbers(both))
            # With its navigation in place, nothing here stands in for the disc.
            whole = bytearray(damaged_image(main))
            for i, name in enumerate((b"INDX0200", b"MOBJ0200", b"MPLS0200", b"HDMV0200")): whole[(688 + i) * 2048:(688 + i) * 2048 + 8] = name
            self.assertIsNone(disc(bytes(whole)))
            self.assertIsNone(disc(bytes(3 << 20)))
            # An encrypted one, of whose units only the first 16 bytes can be read.
            locked = bytes(v if i % 6144 < 16 else v ^ i * 37 & 255 for i, v in enumerate(main))
            self.assertIsNone(disc(damaged_image(locked)))
            self.ask("disc_image", recover=True, path=str(Path(folder, "none.iso")))

    def test_damaged_disc_on_a_server(self):
        main = clip(90, 0x1011, 0x1b)
        image = damaged_image(main, start=False)
        seen = []
        class Files(BaseHTTPRequestHandler):
            def log_message(self, *_args): pass
            def do_GET(self):
                seen.append((self.path, self.headers.get("X-Login")))
                first, last = (int(v) if v else len(image) - 1 for v in self.headers["Range"][6:].split("-"))
                self.send_response(206)
                self.send_header("Content-Range", f"bytes {first}-{last}/{len(image)}")
                self.send_header("Content-Length", str(last - first + 1))
                self.end_headers()
                # Every third answer breaks off.
                try: self.wfile.write(image[first:last + 1][:9000 if len(seen) % 3 == 0 else None])
                except OSError: pass
                self.close_connection = True
        server = ThreadingHTTPServer(("127.0.0.1", 0), Files)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        port = server.server_address[1]
        where = dict(size=len(image), headers="X-Login: fixture\r\n")
        self.assertTrue((False, main) == self.film(url=f"http://127.0.0.1:{port}/film.iso", **where))
        self.assertEqual({("/film.iso", "fixture")}, set(seen))
        seen.clear()
        # Through the player's proxy: no one else knows this name.
        self.assertTrue((False, main) == self.film(url="http://disc.invalid/film.iso", route=f"127.0.0.1:{port}", **where))
        self.assertEqual({("http://disc.invalid/film.iso", "fixture")}, set(seen))

    def test_token_owner(self):
        a = dict(provider="emby", id="a"*32, username="demo", host="127.0.0.1", port="1")
        a["previous"] = dict(a, url="http://127.0.0.1:2", uid="old", token="never-send")
        self.assertEqual(self.ask("media", account=a, query={"action":"login"}), {})
        self.assertFalse(self.ask("media", account=dict(a, token="never-send"), query={"action":"login"}))


if __name__ == "__main__":
    if len(sys.argv) > 1 and not sys.argv[1].startswith("-"):
        ServiceTest.program = Path(sys.argv.pop(1)).absolute()
    unittest.main()
