"""Page reader rules with two drawn pages. No network and no real comics.
python -B tools/pcvr/test_comic.py <Thru3D-Comic.exe>"""
import base64
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import zlib

EXE = Path(sys.argv.pop(1)).resolve()
PAGES = Path(__file__).resolve().parents[2] / "app/pcvr/tests/comic_pages.gd"
WIDTH, HEIGHT = 900, 800


def drawn(name):
    packed = re.search(r'const %s := "([^"]+)"' % name, PAGES.read_text(encoding="utf8")).group(1)
    grey = zlib.decompress(base64.b64decode(packed))
    return bytes(value for value in grey for _ in range(3))


class Reader:
    def __init__(self, program=EXE):
        self.child = subprocess.Popen([str(program)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd=tempfile.gettempdir())

    def ask(self, width, height, rgb, ahead=0):
        self.send(width, height, rgb, ahead)
        return self.answer()

    def give_up(self):
        self.send(0, 0, b"")

    def send(self, width, height, rgb, ahead=0):
        self.child.stdin.write(struct.pack("<III", width, height, ahead) + rgb)
        self.child.stdin.flush()

    def answer(self):
        head = self.child.stdout.read(4)
        return json.loads(self.child.stdout.read(struct.unpack("<I", head)[0])) if len(head) == 4 else {}

    def close(self):
        self.child.stdin.close()
        self.child.stdout.close()
        return self.child.wait(20)


class Pages(unittest.TestCase):
    def setUp(self):
        self.reader = Reader()
        self.addCleanup(self.reader.close)

    def bubbles(self, name):
        reply = self.reader.ask(WIDTH, HEIGHT, drawn(name))
        self.assertEqual(("ready", [WIDTH, HEIGHT]), (reply["state"], reply["page_size"]))
        return [row for row in reply["blocks"] if row["eligible"]]

    def test_bubbles(self):
        first = self.bubbles("FIRST")
        self.assertEqual([("zh", "今天天气真好我们出去玩吧"), ("en", "WHERE ARE WE GOING?")], [(b["language"], b["text"]) for b in first])
        left, top, right, bottom = first[0]["hit_rect"]
        self.assertTrue(50 < left < 80 and 50 < top < 80 and 460 < right < 490 and 340 < bottom < 370)
        self.assertEqual(bottom - top, len(first[0]["hit_rows"]))
        second = self.bubbles("SECOND")
        self.assertEqual([("ja", "日本の夏はとても暑い")], [(b["language"], b["text"]) for b in second])

    def test_nothing_to_read(self):
        reply = self.reader.ask(64, 48, bytes([90]) * (64 * 48 * 3), ahead=1)
        self.assertEqual(("ready", []), (reply["state"], reply["blocks"]))

    def test_given_up(self):
        """Every page has one answer, a request to give up has none, whenever it comes."""
        self.reader.give_up()
        begun = time.monotonic()
        self.bubbles("FIRST")
        whole = time.monotonic() - begun
        for wait in (0, 0.3):
            self.reader.send(WIDTH, HEIGHT, drawn("FIRST"))
            time.sleep(wait)
            begun = time.monotonic()
            self.reader.give_up()
            self.assertEqual({"state": "error", "error": "cancelled"}, self.reader.answer())
            print("given up after %.2f s, whole page %.2f s" % (time.monotonic() - begun, whole))
        self.reader.give_up()
        self.assertEqual(["日本の夏はとても暑い"], [row["text"] for row in self.bubbles("SECOND")])

    def test_closed_while_reading(self):
        self.reader.send(WIDTH, HEIGHT, drawn("FIRST"))
        self.assertEqual(0, self.reader.close())

    def test_impossible_page_ends(self):
        self.assertEqual({}, self.reader.ask(5000, 5000, b""))
        self.assertEqual(4, self.reader.child.wait(20))

    def test_any_folder(self):
        """The models are found beside the program whatever the install folder is called."""
        with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as root:
            home = Path(root) / "播放器 テスト"
            home.mkdir()
            for name in (EXE.name, "pcvr-ort.dll", "onnxruntime_providers_shared.dll", "DirectML.dll", "multi_PP-OCRv6_det_small.onnx",
                         "multi_PP-OCRv6_rec_small.onnx", "manga_det_v0.2.onnx"):
                shutil.copyfile(EXE.parent / name, home / name)
            reader = Reader(home / EXE.name)
            reply = reader.ask(64, 48, bytes([90]) * (64 * 48 * 3))
            self.assertEqual(0, reader.close())
            self.assertEqual("ready", reply.get("state"))
            (home / "multi_PP-OCRv6_rec_small.onnx").unlink()
            broken = Reader(home / EXE.name)
            self.assertEqual({}, broken.ask(64, 48, b""))
            self.assertEqual(5, broken.child.wait(20))


if __name__ == "__main__":
    unittest.main(verbosity=2)
