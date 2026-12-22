"""Exercise the real offscreen sign-in form with a disposable loopback page."""
import base64
import json
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class Page(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        body = b"""<style>body{margin:0}input{display:block;width:95vw;height:40vh}</style>
        <input oninput="if(this.value=='fixture')location.href='/done'">"""
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def run(program):
    with ThreadingHTTPServer(("127.0.0.1", 0), Page) as site:
        threading.Thread(target=site.serve_forever, daemon=True).start()
        origin = "http://127.0.0.1:" + str(site.server_port)
        child = subprocess.Popen([program], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 text=True, encoding="utf-8", creationflags=subprocess.CREATE_NO_WINDOW)

        def send(data):
            child.stdin.write(json.dumps(data) + "\n")
            child.stdin.flush()

        timeout = threading.Timer(35, child.kill)
        timeout.start()
        try:
            send({"provider":"fixture", "vr":True, "url":origin+"/", "review":None})
            frames = 0
            typed = False
            for line in child.stdout:
                message = json.loads(line)
                if message["event"] == "navigation":
                    if message["url"] == origin+"/done" and typed:
                        send("done")
                        assert child.wait(timeout=10) == 0
                        print("PCVR_WEB_LOGIN_OK", frames)
                        return
                    send("allow" if message["url"] == origin+"/" else "block")
                elif message["event"] == "preview":
                    assert base64.b64decode(message["frame"]).startswith(b"\xff\xd8")
                    frames += 1
                    if message["editing"] and not typed:
                        typed = True
                        send([{"action":"text", "text":"fixture", "y":0}])
                    elif frames>1 and not typed:
                        send([{"action":op,"x":0.4,"y":0.15} for op in ("down","up")])
                    else:
                        send([])
                else:
                    raise AssertionError("Sign-in host failed")
            raise AssertionError("No navigation after typing")
        finally:
            timeout.cancel()
            child.stdin.close()
            if child.poll() is None:
                child.wait(timeout=12)
            site.shutdown()


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve(strict=True))
