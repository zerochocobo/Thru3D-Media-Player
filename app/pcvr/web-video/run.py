"""Windows side of the shared extractor: one page per process, everything private on stdin.

The first line holds the request. The pipe then stays open for as long as the player wants
the answer: when it closes (cancelled, or the player is gone) this process and the script
runtime it started end with it.
"""
import ctypes
import hashlib
import io
import json
import os
from pathlib import Path
import runpy
import sys
import tempfile
import threading
import traceback

LIMIT = 300 * 1024
SCRIPT_LIMIT = 16 * 1024 * 1024


def bounded():
    """A job that takes the script runtime down with this process."""
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateJobObjectW.restype = kernel.GetCurrentProcess.restype = ctypes.c_void_p
    kernel.SetInformationJobObject.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
    kernel.AssignProcessToJobObject.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
    here = kernel.GetCurrentProcess()
    job = kernel.CreateJobObjectW(None, None)
    # JOBOBJECT_EXTENDED_LIMIT_INFORMATION on x64; only LimitFlags is set.
    limits = ctypes.create_string_buffer(144)
    limits[16:20] = (0x2000).to_bytes(4, "little")  # KILL_ON_JOB_CLOSE
    if job and kernel.SetInformationJobObject(job, 9, limits, len(limits)):
        kernel.AssignProcessToJobObject(job, here)  # The handle is kept until exit on purpose.


def watch(stream):
    while stream.read(1):
        pass
    os._exit(3)


class Input:
    def __init__(self, data):
        self.buffer = io.BytesIO(data)


def scratch(work):
    """yt-dlp hands the script to QuickJS as a file. Leftovers of a stopped run go first."""
    work.mkdir(parents=True, exist_ok=True)
    for old in work.glob("tmp*"):
        try:
            old.unlink()
        except OSError:  # Another extraction may still hold it.
            pass
    tempfile.tempdir = str(work)


def keep_player(work, bundle):
    """Keep YouTube's public player script as yt-dlp prepared it: 20 s of work saved per video.

    Only entries named "player:" are kept, one file, nothing about the page or the session.
    """
    sys.path.insert(0, bundle)
    from yt_dlp.cache import Cache
    from yt_dlp.extractor.youtube.jsc._builtin.ejs import EJSBaseJCP
    EJSBaseJCP._ENABLE_PREPROCESSED_PLAYER_CACHE = True
    target = work / "player.json"
    load, store = Cache.load, Cache.store

    def digest(entry):
        return hashlib.sha256(json.dumps(entry, sort_keys=True).encode()).hexdigest()

    def kept(self, section, key, *args, **kwargs):
        if not str(key).startswith("player:"):
            return load(self, section, key, *args, **kwargs)
        try:
            if target.stat().st_size > SCRIPT_LIMIT:
                return None
            saved = json.loads(target.read_text("utf8"))
            entry = saved["entry"]
            if saved["sha256"] == digest(entry) and entry["section"] == section and entry["key"] == key:
                return entry["data"]
        except (OSError, ValueError, KeyError, TypeError):
            pass
        return None

    def keep(self, section, key, data, *args, **kwargs):
        if not str(key).startswith("player:"):
            return store(self, section, key, data, *args, **kwargs)
        try:
            entry = {"section": section, "key": key, "data": data}
            text = json.dumps({"sha256": digest(entry), "entry": entry})
            if len(text) <= SCRIPT_LIMIT:
                part = work / ("tmp-player-%d" % os.getpid())
                part.write_text(text, "utf8")
                os.replace(part, target)
        except (OSError, ValueError, TypeError):
            pass

    Cache.load, Cache.store = kept, keep


def beside(bundle):
    """QuickJS reads its script's path in the code page of Windows, which may not know every letter of the
    player's folder. It runs in that folder and gets the bare name."""
    sys.path.insert(0, bundle)
    from yt_dlp.extractor.youtube.jsc._builtin import quickjs
    start = quickjs.Popen

    def run(command, **options):
        place, name = os.path.split(command[-1])
        return start([*command[:-1], name], cwd=place, **options)

    quickjs.Popen = run


def ask_gpu(folder, answer):
    try:
        answer["decoders"] = runpy.run_path(str(folder / "decoders.py"))["sizes"]()
    except Exception:  # No answer keeps to what any PC decodes.
        pass


def main():
    folder = Path(__file__).resolve().parent
    bounded()
    source = sys.stdin.buffer
    line = source.readline(LIMIT + 1)
    if len(line) > LIMIT or not line.endswith(b"\n"):
        raise ValueError("Invalid request")
    request = json.loads(line)
    threading.Thread(target=watch, args=(source,), daemon=True).start()
    # Certificates Windows has not fetched yet are missing from its store. OpenSSL reads both.
    os.environ["SSL_CERT_FILE"] = str(folder / "cacert.pem")
    sys.stdin = Input(json.dumps(request["cookies"]).encode())
    script = "" if request.get("stereo") else str(folder / "qjs.exe")
    page, work, gpu = str(request["page"]), request.get("work"), request.get("decoders")
    del line, request
    answer = {}
    query = threading.Thread(target=ask_gpu, args=(folder, answer), daemon=True)
    if gpu:
        query.start()
    if work:
        work = Path(work)
        scratch(work)
        if script:
            keep_player(work, str(folder / "yt-dlp.zip"))
    if script:
        beside(str(folder / "yt-dlp.zip"))
    sys.argv = ["extract.py", str(folder / "yt-dlp.zip"), script, page]
    runpy.run_path(str(folder / "extract.py"), run_name="__main__")
    if gpu:
        query.join(5)
        print(json.dumps(answer))  # A second line, after the page's own.
    sys.stdout.flush()


code = 1
try:
    main()
    code = 0
except BaseException:
    traceback.print_exc()
    sys.stderr.flush()
os._exit(code)  # The watcher still waits on the open pipe.
