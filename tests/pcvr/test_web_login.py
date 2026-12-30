"""Exercise the real offscreen sign-in form with a disposable loopback page.

A verification page may keep its text box in a frame, of the same site or of another one.
"""
import base64
import json
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

FORM = """<style>body{margin:0}input{display:block;width:95vw;height:40vh}
    button{position:fixed;right:0;bottom:0;width:20vw;height:20vh}</style>
    <input oninput="if(this.value=='fixture')%s">
    <button onclick="document.querySelector('input').focus()">Go</button>"""
# Loading a frame may take the focus. The box of its own page must not count while the frame has it.
HOLDER = """<style>body{margin:0}iframe{display:block;border:0;width:100vw;height:100vh}</style>
    <iframe src="http://%s:%d/inner"></iframe><script>onmessage=()=>location.href='/done'</script>"""


class Page(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        port = self.server.server_port
        body = {"/": FORM % "location.href='/done'", "/inner": FORM % "parent.postMessage('done','*')",
                "/same": HOLDER % ("127.0.0.1", port), "/other": HOLDER % ("localhost", port)}.get(self.path, "").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def sign_in(program, port, path):
    origin = "http://127.0.0.1:" + str(port)
    child = subprocess.Popen([program], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             text=True, encoding="utf-8", creationflags=subprocess.CREATE_NO_WINDOW)

    def send(data):
        child.stdin.write(json.dumps(data) + "\n")
        child.stdin.flush()

    # A click, and later the same box again after its keyboard was put away.
    press = [{"action":op,"x":0.9,"y":0.9} for op in ("down","up")]
    timeout = threading.Timer(20, child.kill)
    timeout.start()
    step, waited, frames, times = "press", 0, 0, []
    try:
        send({"provider":"fixture", "vr":True, "url":origin+path, "review":None})
        for line in child.stdout:
            message = json.loads(line)
            if message["event"] == "navigation":
                if message["url"] == origin+"/done" and step == "typed":
                    send("done")
                    assert child.wait(timeout=10) == 0
                    gaps = sorted(b-a for a, b in zip(times, times[1:]))
                    print("PCVR_WEB_LOGIN_OK", path, frames, "ms between pictures", round(gaps[len(gaps)//2]*1000))
                    return
                send("allow" if message["url"] in [origin+path, origin+"/inner", "http://localhost:%d/inner" % port] else "block")
                continue
            if message["event"] != "preview":
                raise AssertionError("Sign-in host failed")
            assert base64.b64decode(message["frame"]).startswith(b"\xff\xd8")
            frames += 1
            times.append(time.monotonic())
            waited += 1
            editing, batch, was = message["editing"], [], step
            if frames == 2:
                batch = [{"action":"zoom_in","y":0}]*4
            elif step == "press" and editing:
                step, batch = "close", [{"action":"keyboard_close","y":0}]
            elif step == "press" and frames > 3:
                # Enlarged, the page must still be pressed where it is pointed at.
                batch = press
            elif step == "close" and not editing:
                step, batch = "again", press
            elif step == "again" and editing:
                step, batch = "typed", [{"action":"text", "text":"fixturX", "y":0}, {"action":"backspace", "text":"", "y":0},
                                        {"action":"text", "text":"e", "y":0}]
            if step != was:
                waited = 0
            assert waited < 25, "%s: stuck at '%s', keyboard %s" % (path, step, "shown" if editing else "not shown")
            send(batch)
        raise AssertionError(path + ": the window closed at '" + step + "'")
    finally:
        timeout.cancel()
        child.stdin.close()
        if child.poll() is None:
            child.wait(timeout=12)


def run(program):
    failed = []
    with ThreadingHTTPServer(("127.0.0.1", 0), Page) as site:
        threading.Thread(target=site.serve_forever, daemon=True).start()
        for path in ("/", "/same", "/other"):
            try:
                sign_in(program, site.server_port, path)
            except AssertionError as error:
                print("PCVR_WEB_LOGIN_FAILED", error)
                failed.append(path)
        site.shutdown()
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(run(Path(sys.argv[1]).resolve(strict=True)))
