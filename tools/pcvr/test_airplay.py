"""Loopback-only discovery parameters, listener, PIN callback and media fixtures."""
import json
import plistlib
import socket
import struct
import subprocess
import sys
from pathlib import Path
from isolation import ROOT, safe
import vault


def verify(folder):
    # This tool accepts only a fresh test DLL built with PC_LOCAL_TEST.
    if safe(folder/"airplay-loopback-only.sha256").read_text()!=vault.sha(folder/"Thru3D-AirPlay.dll"):
        raise ValueError("Expected a loopback-only test receiver")
    p = subprocess.Popen([str(folder/"Thru3D-Services.exe")],cwd=folder,stdin=subprocess.PIPE,stdout=subprocess.PIPE)

    def ask(op,**data):
        raw = json.dumps(dict(op=op,**data)).encode()
        p.stdin.write(struct.pack("<I",len(raw))+raw)
        p.stdin.flush()
        n, = struct.unpack("<I",p.stdout.read(4))
        assert 0<n<65536
        answer = json.loads(p.stdout.read(n))
        assert answer.get("success")
        return answer

    def call(s,cmd,num):
        s.sendall((cmd+" RTSP/1.0\r\nCSeq: "+str(num)+"\r\nContent-Length: 0\r\n\r\n").encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            packet = s.recv(8192)
            assert packet and len(buf)<65536
            buf += packet
        header,body = buf.split(b"\r\n\r\n",1)
        assert b" 200 " in header.split(b"\r\n")[0],cmd
        size = next((int(line.split(b":")[1]) for line in header.splitlines()
                     if line.lower().startswith(b"content-length:")),0)
        assert size<65536
        while len(body)<size:
            chunk=s.recv(size-len(body))
            assert chunk
            body+=chunk
        return body

    try:
        for protected in (False, True, False):
            state = ask("air_start",password=protected)
            assert state["state"]=="ready" and not state["active"] and not state["pin"],"Receiver startup failed"
            port = state["port"]
            with socket.create_connection(("127.0.0.1",port),timeout=4) as s:
                call(s,"OPTIONS *",1)
                info = plistlib.loads(call(s,"GET /info",2))
                assert info["name"]=="Thru3D"
                assert info["displays"][0]["width"]==1920
                if protected:
                    call(s,"POST /pair-pin-start",3)
                    code = ask("air_poll")["pin"]
                    assert len(code)==4 and code.isdigit()
                    assert not ask("air_poll",foreground=False)["pin"]
            ask("air_stop")
            with socket.socket() as s:
                s.settimeout(1)
                assert s.connect_ex(("127.0.0.1",port))!=0
        print("PCVR_AIRPLAY loopback OPTIONS /info PIN foreground shutdown restart OK")
    finally:
        p.stdin.close()
        try:
            assert p.wait(timeout=8)==0
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
            p.stdout.close()


def media(path):
    for name,size,color in [("wide","320x180","red"),("tall","180x320","blue")]:
        subprocess.run(["ffmpeg","-hide_banner","-loglevel","error","-n","-f","lavfi","-i",
                        "color="+color+":size="+size,"-frames:v","1","-c:v","libx264","-tune","zerolatency",
                        "-pix_fmt","yuv420p",str(path/("air-"+name+".h264"))],check=True)
    subprocess.run(["ffmpeg","-hide_banner","-loglevel","error","-n","-f","lavfi","-i",
                    "sine=frequency=440:sample_rate=44100","-t","0.8","-ac","2","-c:a","aac","-f","adts",
                    str(path/"air-tone.aac")],check=True)


if __name__=="__main__":
    stage=safe(Path(sys.argv[1]).resolve())
    if ROOT/"build/pcvr" not in stage.parents: raise ValueError("Expected test stage")
    verify(stage/"inference")
    samples=stage/"build/output/cinema-desktop-video/samples"
    media(samples)
    subprocess.run(["ffmpeg","-hide_banner","-loglevel","error","-n","-f","lavfi","-i",
                    "color=green:size=2560x1440","-frames:v","1","-c:v","libx265","-x265-params",
                    "log-level=error:pools=2:frame-threads=1","-tune","zerolatency","-pix_fmt","yuv420p",
                    str(samples/"remote.hevc")],check=True)
