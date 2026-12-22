"""Black-box checks for the native player companion. Uses no live accounts."""
import base64
import json
from pathlib import Path
from http.client import HTTPConnection
import time
import tempfile
import struct
import subprocess
import sys
import unittest

import services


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
        reply = self.ask("capture", mode=mode,picture=True,source="clip.mov",start=0,end=1000000)
        self.assertIn("clip", reply["base"])
        prefix = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC")
        encoded = prefix + base64.b64decode(reply["chunk"])
        def read(content):
            return self.ask("capture_read",prefix=base64.b64encode(content).decode()).get("mode", {})
        self.assertTrue(read(encoded)["stereo_sbs"])
        self.assertEqual(read(encoded)["fisheye_fov"],190)
        self.assertFalse(read(encoded[:-1]+bytes([encoded[-1]^1])))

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

    def test_token_owner(self):
        a = dict(provider="emby", id="a"*32, username="demo", host="127.0.0.1", port="1")
        a["previous"] = dict(a, url="http://127.0.0.1:2", uid="old", token="never-send")
        self.assertEqual(self.ask("media", account=a, query={"action":"login"}), {})
        self.assertFalse(self.ask("media", account=dict(a, token="never-send"), query={"action":"login"}))


if __name__ == "__main__":
    if len(sys.argv) > 1 and not sys.argv[1].startswith("-"):
        ServiceTest.program = Path(sys.argv.pop(1)).absolute()
    unittest.main()
