"""Generate an original 64 x 12 pixel white PGS rectangle 1s–5s over the PCVR speech test clip."""
import struct
import subprocess
import sys
from pathlib import Path

def packet(pts,kind,data):
    return b"PG"+struct.pack(">IIBH",pts,0,kind,len(data))+data

def fixture(root):
    sup = root/"synthetic-pgs.sup"
    rect = struct.pack(">HH",64,12)+(b"\x01"*64+b"\0\0")*12
    pcs = struct.pack(">HHBHBBBB",960,540,0x10,0,128,0,0,1)+struct.pack(">HBBHH",0,0,0,400,440)
    with sup.open("xb") as stream:
        stream.write(packet(90000,22,pcs)
        +packet(90000,23,struct.pack(">BBHHHH",1,0,400,440,64,12))
        +packet(90000,20,bytes([0,0,1,235,128,128,255]))
        +packet(90000,21,struct.pack(">HBB",0,0,192)+len(rect).to_bytes(3,"big")+rect)
        +packet(90000,128,b"")
        +packet(450000,22,struct.pack(">HHBHBBBB",960,540,0x10,1,0,0,0,0))
        +packet(450000,128,b""))
    subprocess.run(["ffmpeg","-n","-loglevel","error","-i","pcvr-speech.mp4","-i",sup.name,
                    "-map","0:v","-map","0:a","-map","1:s","-c","copy","-disposition:s:0","default",
                    "-t","8","synthetic-pgs.mkv"],cwd=root,check=True)

def vobsub(root):
    # The clear presentation at 5s carries the end time for this PGS stream.
    # Without -fix_sub_duration the DVD encoder writes a ten-minute cue.
    sub = root / "synthetic-vob.sub"
    subprocess.run(["ffmpeg", "-nostdin", "-n", "-loglevel", "error", "-fix_sub_duration",
                    "-i", "synthetic-pgs.mkv", "-map", "0:s:0", "-c:s", "dvdsub", "-f", "dvd",
                    sub.name], cwd=root, check=True, timeout=60)
    data = sub.read_bytes()
    packets = [i for i in range(0, len(data), 2048) if b"\0\0\x01\xbd" in data[i:i+2048]]
    if len(packets) != 1:
        raise ValueError("Expected one synthetic DVD subtitle packet")
    with sub.with_suffix(".idx").open("x", encoding="ascii") as index:
        index.write("# VobSub index file, v7 (do not modify this line!)\nsize: 960x540\n")
        index.write("palette: " + ", ".join(["000000"] + ["ffffff"] * 15) + "\n")
        index.write(f"id: en, index: 0\ntimestamp: 00:00:01:000, filepos: {packets[0]:09x}\n")


def two_languages(root):
    """synthetic-two.idx: the rectangle in English from 1s, and again in Chinese, as a stream of its own, from 3s."""
    sub, index = (root / ("synthetic-vob" + kind) for kind in (".sub", ".idx"))
    data, text = sub.read_bytes(), index.read_text("ascii")
    at = int(text.split("filepos: ")[1], 16)
    pack = bytearray(data[at:at+2048])
    packet = pack.index(b"\0\0\x01\xbd")
    number = packet + 9 + pack[packet+8]
    if pack[number] != 0x20:
        raise ValueError("Expected the first subtitle stream")
    pack[number] = 0x21
    (root / "synthetic-two.sub").write_bytes(data + pack)
    (root / "synthetic-two.idx").write_text(text + f"id: zh, index: 1\ntimestamp: 00:00:03:000, filepos: {len(data):09x}\n"
        "id: de, index: 2\n", "ascii")


def audit_samples(root):
    vobsub(root)
    two_languages(root)
    def make(source, *args):
        subprocess.run(["ffmpeg","-nostdin","-n","-loglevel","error","-f","lavfi","-i",source,*args],
                       cwd=root, check=True, timeout=120)

    for extension in ("gif","tiff"):
        make("testsrc=size=128x72:duration=1","-frames:v","1","poster."+extension)
    for name, tag in (("pq","16"),("hlg","18")):
        make("testsrc2=size=960x540:duration=5:rate=24","-pix_fmt","yuv420p10le","-c:v","libx265",
             "-preset","ultrafast","-x265-params",f"log-level=error:pools=3:colorprim=9:transfer={tag}:colormatrix=9",
             "-color_primaries","9","-color_trc",tag,"-colorspace","9",f"test-hdr-{name}.mp4")
    make("sine=frequency=493:duration=725:sample_rate=24000","-c:a","flac","../music/long-test.flac")


if __name__=="__main__":
    root=Path(sys.argv[1]).resolve()
    if not root.is_relative_to(Path(__file__).resolve().parents[3]/"build"/"pcvr") or root.name!="samples":
        raise ValueError("Use a staged PCVR samples folder")
    fixture(root)
    if "--audit" in sys.argv[2:]:
        audit_samples(root)
