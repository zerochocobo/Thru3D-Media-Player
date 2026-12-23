"""The Windows page extractor's process rules, without a network: private stdin, stop, answers."""
from pathlib import Path
import json
import os
import socket
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import web_adapters
import web_video

FOLDER = None


class Extractor(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(self.work.cleanup)

    def start(self, **env):
        child = subprocess.Popen([str(FOLDER / "python.exe"), "-I", str(FOLDER / "run.py")], stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=subprocess.CREATE_NO_WINDOW,
                                 env=dict(os.environ, **env))
        self.addCleanup(self.finish, child)
        return child

    def finish(self, child):
        child.kill()
        child.wait()
        for pipe in (child.stdin, child.stdout, child.stderr):
            pipe.close()

    def test_files(self):
        self.assertEqual(web_video.YTDLP["sha256"], web_video.sha(FOLDER / "yt-dlp.zip"))
        for name in ("Python-LICENSE.txt", "QuickJS-ng-LICENSE.txt", "yt-dlp-LICENSE.txt", "EJS-NOTICE.txt", "NOTICE.txt"):
            self.assertTrue((FOLDER / name).stat().st_size > 100, name)
        run = subprocess.run([str(FOLDER / "qjs.exe"), "-e", "print(6*7)"], capture_output=True, text=True,
                             creationflags=subprocess.CREATE_NO_WINDOW)
        self.assertEqual("42", run.stdout.strip())

    def test_malformed(self):
        for line in (b"{}\n", b"not json\n", b"x" * (300 * 1024 + 2)):
            child = self.start()
            out, _ = child.communicate(line, timeout=60)
            self.assertIn(child.returncode, (1, 3))  # The pipe may close before the answer.
            self.assertEqual(b"", out)

    def test_private_and_unsupported(self):
        child = self.start()
        request = dict(page="https://192.0.2.1/never", stereo=True, decoders=False, work=self.work.name,
                       cookies=[{"name": "do-not-log", "value": "do-not-log"}])
        out, error = child.communicate(json.dumps(request).encode() + b"\n", timeout=90)
        self.assertNotEqual(0, child.returncode)
        self.assertNotIn(b"do-not-log", out + error)
        self.assertFalse([p for p in Path(self.work.name).glob("*") if b"do-not-log" in p.read_bytes()])

    def test_player_gone(self):
        # A proxy that never answers: the page is being fetched when the player goes.
        with socket.create_server(("127.0.0.1", 0)) as silent:
            silent.settimeout(60)
            address = "http://127.0.0.1:%d" % silent.getsockname()[1]
            child = self.start(HTTPS_PROXY=address, HTTP_PROXY=address)
            child.stdin.write(json.dumps(dict(page="https://www.youtube.com/watch?v=aqz-KE-bpKQ", work=self.work.name, cookies=[])).encode() + b"\n")
            child.stdin.flush()
            held, _ = silent.accept()
            self.addCleanup(held.close)
            self.assertIsNone(child.poll())
            child.stdin.close()  # What Windows does to the pipe when the player ends.
            child.wait(5)

    def test_any_folder_name(self):
        # The letters of no Windows code page.
        place = Path(self.work.name) / "\u0141\ud55c\u6d4b \U0001f600"
        place.mkdir()
        (place / "tmp.js").write_text("console.log(6*7)", "utf8")
        code = ("import runpy,sys,types\nfrom pathlib import Path\nfolder=Path(sys.argv[1])\n"
                "text=(folder/'run.py').read_text('utf8').split('\\ncode = 1')[0]\nrules={'__file__':str(folder/'run.py')}\nexec(text,rules)\n"
                "rules['beside'](str(folder/'yt-dlp.zip'))\nfrom yt_dlp.extractor.youtube.jsc._builtin import quickjs\nimport subprocess\n"
                "with quickjs.Popen([str(folder/'qjs.exe'),'--script',sys.argv[2]],text=True,stdin=-1,stdout=-1,stderr=-1) as child:\n"
                "    print(child.communicate_or_kill()[0].strip())")
        run = subprocess.run([str(FOLDER / "python.exe"), "-I", "-c", code, str(FOLDER), str(place / "tmp.js")],
                             capture_output=True, text=True, timeout=60, creationflags=subprocess.CREATE_NO_WINDOW)
        self.assertEqual("42", run.stdout.strip(), run.stderr[-400:])

    def test_decoder_answer(self):
        code = "import runpy,json,sys;print(json.dumps(runpy.run_path(sys.argv[1])['sizes']()))"
        run = subprocess.run([str(FOLDER / "python.exe"), "-I", "-c", code, str(FOLDER / "decoders.py")],
                             capture_output=True, text=True, timeout=60, creationflags=subprocess.CREATE_NO_WINDOW)
        sizes = json.loads(run.stdout)
        self.assertLessEqual(set(sizes), {"vp9", "vp910", "av1", "av110"})

    def test_session_scope(self):
        groups = json.loads(web_adapters.scope())
        flat = [name for group in groups for name in group]
        self.assertIn("youtube.com", flat)
        for name in flat:
            self.assertRegex(name, r"^[a-z0-9.-]+\.[a-z]+$")


if __name__ == "__main__":
    FOLDER = Path(sys.argv.pop(1)).resolve()
    unittest.main()
