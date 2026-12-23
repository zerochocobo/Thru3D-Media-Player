"""PDF helper rules with documents made here and a local server. No network and no real files.
python -B tools/pcvr/test_pdf.py <Thru3D-Pdf.exe>"""
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import unittest

EXE = Path(sys.argv.pop(1)).resolve()
PAD = bytes.fromhex("28BF4E5E4E758A4164004E56FFFA01082E2E00B6D0683E802F0CA9FE6453697A")


def rc4(key, data):
    s, j, out = list(range(256)), 0, bytearray()
    for i in range(256):
        j = (j + s[i] + key[i % len(key)]) & 255
        s[i], s[j] = s[j], s[i]
    i = j = 0
    for byte in data:
        i = (i + 1) & 255
        j = (j + s[i]) & 255
        s[i], s[j] = s[j], s[i]
        out.append(byte ^ s[(s[i] + s[j]) & 255])
    return bytes(out)


def document(pages=3, password=None, filler=0):
    """Each page is 300 x 400 points: a black top half, and a colour of its own below it."""
    objects = [b"<</Type/Catalog/Pages 2 0 R>>",
               b"<</Type/Pages/Count %d/Kids[%s]>>" % (pages, b" ".join(b"%d 0 R" % (3 + n * 3) for n in range(pages)))]
    for n in range(pages):
        colour = [b"1 0 0", b"0 1 0", b"0 0 1"][n % 3]
        content = b"0 0 0 rg 0 200 300 200 re f " + colour + b" rg 0 0 300 200 re f"
        objects += [b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 400]/Resources<<>>/Contents %d 0 R>>" % (4 + n * 3),
                    b"<</Length %d>>stream\n" % len(content) + content + b"\nendstream",
                    b"<</Length %d>>stream\n" % filler + b"\x55" * filler + b"\nendstream"]
    trailer, ident = b"", hashlib.md5(b"thru3d").digest()
    if password is not None:
        padded = (password + PAD)[:32]
        owner = rc4(hashlib.md5(padded).digest()[:5], padded)
        key = hashlib.md5(padded + owner + struct.pack("<i", -4) + ident).digest()[:5]
        for index, body in enumerate(objects):
            if b"stream\n" in body:
                head, data = body.split(b"stream\n", 1)
                data = data[:-len(b"\nendstream")]
                own = hashlib.md5(key + struct.pack("<I", index + 1)[:3] + b"\0\0").digest()[:10]
                objects[index] = head + b"stream\n" + rc4(own, data) + b"\nendstream"
        objects.append(b"<</Filter/Standard/V 1/R 2/P -4/O<%s>/U<%s>>>" % (owner.hex().encode(), rc4(key, PAD).hex().encode()))
        trailer = b"/Encrypt %d 0 R/ID[<%s><%s>]" % (len(objects), ident.hex().encode(), ident.hex().encode())
    out, places = bytearray(b"%PDF-1.4\n"), []
    for index, body in enumerate(objects):
        places.append(len(out))
        out += b"%d 0 obj\n" % (index + 1) + body + b"\nendobj\n"
    table = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1) + b"".join(b"%010d 00000 n \n" % at for at in places)
    out += b"trailer\n<</Size %d/Root 1 0 R%s>>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, trailer, table)
    return bytes(out)


class Helper:
    def __init__(self):
        self.child = subprocess.Popen([str(EXE)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.notes = 0

    def ask(self, **request):
        data = json.dumps(request).encode()
        self.child.stdin.write(struct.pack("<I", len(data)) + data)
        self.child.stdin.flush()
        while True:
            head = self.child.stdout.read(4)
            if len(head) != 4:
                return {}, b""
            reply = json.loads(self.child.stdout.read(struct.unpack("<I", head)[0]))
            if "received" in reply:
                self.notes += 1
                continue
            return reply, self.child.stdout.read(int(reply.get("bytes", 0)))

    def close(self):
        self.child.stdin.close()
        self.child.wait(5)
        noise = self.child.stderr.read()
        self.child.stdout.close()
        self.child.stderr.close()
        return noise


class Pages(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.files, cls.seen, cls.sent, cls.broken = {}, [], [0], [0]
        rules = cls

        class Server(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *_):
                pass

            def do_GET(self):
                name = self.path.split("?")[0]
                rules.seen.append((self.headers["Host"], name, self.headers.get("Authorization")))
                if name == "/moved.pdf":
                    self.send_response(302)
                    self.send_header("Location", f"http://localhost:{self.server.server_port}/plain.pdf")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                if name not in rules.files or (name == "/locked.pdf" and self.headers.get("Authorization") != "Basic Zml4dHVyZQ=="):
                    self.send_response(404 if name not in rules.files else 401)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                data = rules.files[name]
                start, end = 0, len(data) - 1
                if name != "/whole.pdf" and self.headers.get("Range"):
                    start, end = (int(v) for v in self.headers["Range"].split("=")[1].split("-"))
                    end = min(end, len(data) - 1)
                    self.send_response(206)
                    self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
                else:
                    self.send_response(200)
                self.send_header("Content-Length", str(end + 1 - start))
                self.end_headers()
                try:
                    for at in range(start, end + 1, 65536):
                        if name == "/broken.pdf" and rules.broken[0] <= 0:
                            self.connection.shutdown(socket.SHUT_RDWR)
                            return
                        rules.broken[0] -= 1
                        self.wfile.write(data[at:min(at + 65536, end + 1)])
                        rules.sent[0] += min(65536, end + 1 - at)
                except OSError:
                    pass

        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), Server)
        cls.server.daemon_threads = True
        cls.server.handle_error = lambda *_: None
        cls.address = f"http://127.0.0.1:{cls.server.server_port}"
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def setUp(self):
        self.helper = Helper()
        self.seen.clear()
        self.sent[0] = 0

    def tearDown(self):
        self.assertEqual(self.helper.close(), b"")

    def look(self, data):
        """Width, height and the colours in the middle of the upper and lower half."""
        import io
        try:
            from PIL import Image
        except ImportError:
            self.assertEqual(data[:2], b"\xff\xd8")
            return None
        with Image.open(io.BytesIO(data)) as image:
            image = image.convert("RGB")
            w, h = image.size
            return (w, h), image.getpixel((w // 2, h // 4)), image.getpixel((w // 2, h * 3 // 4))

    def near(self, picture, size, top, bottom):
        if picture is None:
            return
        self.assertEqual(picture[0], size)
        for got, want in ((picture[1], top), (picture[2], bottom)):
            self.assertTrue(all(abs(a - b) < 12 for a, b in zip(got, want)), (got, want))

    def test_local(self):
        with tempfile.TemporaryDirectory() as folder:
            place = Path(folder) / ("名字 long " + "x" * 120) / ("y" * 100)
            Path("\\\\?\\" + str(place)).mkdir(parents=True)
            path = str(place / "书.pdf")
            with open("\\\\?\\" + path, "wb") as f:
                f.write(document())
            self.assertEqual(self.helper.ask(op="open", file=path.replace("\\", "/"))[0], {"pages": 3})
            for index, colour in enumerate([(255, 0, 0), (0, 255, 0), (0, 0, 255)]):
                reply, data = self.helper.ask(op="page", index=index, edge=800)
                self.assertEqual((reply["width"], reply["height"], reply["bytes"]), (600, 800, len(data)))
                self.near(self.look(data), (600, 800), (0, 0, 0), colour)
            self.assertEqual(self.helper.ask(op="page", index=3, edge=800)[0], {"error": "PDF_UNAVAILABLE"})
            self.assertEqual(self.helper.ask(op="page", index=0, edge=4096)[0]["height"], 4096)

    def test_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            for name, data, error in (("locked", document(password=b"open"), "PDF_PASSWORD_UNSUPPORTED"),
                                      ("junk", b"not a document" * 99, "PDF_UNAVAILABLE"), ("empty", b"", "PDF_UNAVAILABLE")):
                path = Path(folder) / name
                path.write_bytes(data)
                self.assertEqual(self.helper.ask(op="open", file=str(path))[0], {"error": error}, name)
            self.assertEqual(self.helper.ask(op="open", file=str(Path(folder) / "absent.pdf"))[0], {"error": "PDF_UNAVAILABLE"})
            path = Path(folder) / "owner"
            path.write_bytes(document(password=b"")) # Restricted, but anyone may read it.
            self.assertEqual(self.helper.ask(op="open", file=str(path))[0], {"pages": 3})

    def test_remote(self):
        self.files["/locked.pdf"] = document()
        fields = "Authorization: Basic Zml4dHVyZQ==\r\n"
        self.assertEqual(self.helper.ask(op="open", url=self.address + "/locked.pdf", headers=fields)[0], {"pages": 3})
        self.near(self.look(self.helper.ask(op="page", index=1, edge=400)[1]), (300, 400), (0, 0, 0), (0, 255, 0))
        self.assertEqual(self.helper.ask(op="open", url=self.address + "/locked.pdf", headers="")[0], {"error": "PDF_NETWORK_UNAVAILABLE"})
        self.assertEqual(self.helper.ask(op="open", url=self.address + "/absent.pdf")[0], {"error": "PDF_NETWORK_UNAVAILABLE"})
        self.assertEqual(self.helper.ask(op="open", url="file:///C:/Windows/win.ini")[0], {"error": "PDF_NETWORK_UNAVAILABLE"})

    def test_redirect_keeps_credentials_home(self):
        self.files["/plain.pdf"] = document()
        self.assertEqual(self.helper.ask(op="open", url=self.address + "/moved.pdf", headers="Authorization: Basic Zml4dHVyZQ==\r\n")[0], {"pages": 3})
        self.assertTrue(any(name == "/moved.pdf" and field for _, name, field in self.seen))
        self.assertTrue(all(field is None for host, name, field in self.seen if name == "/plain.pdf"), self.seen)

    def test_server_without_ranges(self):
        self.files["/whole.pdf"] = document()
        self.assertEqual(self.helper.ask(op="open", url=self.address + "/whole.pdf")[0], {"pages": 3})
        self.assertEqual(self.helper.ask(op="page", index=2, edge=400)[0]["width"], 300)
        self.assertEqual(sum(1 for row in self.seen if row[1] == "/whole.pdf"), 1)

    def test_large_document_is_read_in_pieces(self):
        self.files["/large.pdf"] = document(24, filler=5 * 1048576)
        total = len(self.files["/large.pdf"])
        self.assertEqual(self.helper.ask(op="open", url=self.address + "/large.pdf")[0], {"pages": 24})
        self.near(self.look(self.helper.ask(op="page", index=23, edge=400)[1]), (300, 400), (0, 0, 0), (0, 0, 255))
        self.assertLess(self.sent[0], total * 0.7, (self.sent, total))

    def test_lost_server(self):
        self.files["/broken.pdf"] = document(6, filler=9 * 1048576)
        self.broken[0] = 8
        self.assertEqual(self.helper.ask(op="open", url=self.address + "/broken.pdf")[0], {"error": "PDF_NETWORK_UNAVAILABLE"})
        self.broken[0] = 10 ** 9
        self.assertEqual(self.helper.ask(op="open", url=self.address + "/broken.pdf")[0], {"pages": 6})


if __name__ == "__main__":
    unittest.main()
