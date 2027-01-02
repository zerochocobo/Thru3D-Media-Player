"""Run actual PC worker protocol with synthetic pixels and silence. No headset."""
import argparse
import collections
import json
import os
from pathlib import Path
import random
import shutil
import struct
import subprocess
import tempfile

from isolation import ROOT, safe


def exercise(folder, mode, requests, backend="cpu", adapter=None, profile=False):
    env = dict(os.environ)
    env.pop("THRU3D_PCVR_MODEL_TEST_PROFILE", None)
    if adapter is not None:
        env["THRU3D_PCVR_ADAPTER"] = str(adapter)
    if profile:
        env["THRU3D_PCVR_MODEL_TEST_PROFILE"] = "1"
    data = b"".join(struct.pack("<II",len(body),flags) + body for flags,body in requests)
    p = subprocess.run([str(folder/"Thru3D-Inference.exe"), mode, backend], input=data, capture_output=True,
                       cwd=folder, env=env, check=True, timeout=90)
    results, raw = [], p.stdout
    for _ in requests:
        size, provider = struct.unpack_from("<II",raw)
        if provider not in (1,2) or len(raw) < size+8:
            raise RuntimeError("Malformed inference response")
        if backend == "cpu" or adapter == 9999:
            assert provider == 1
        results.append((provider,raw[8:8+size]))
        raw = raw[8+size:]
    assert not raw
    return results


def check_photos(folder):
    for mode, side in (("photo-fast",512),("photo-quality",518)):
        rgb = random.Random(23).randbytes(side*side*4)
        # A portrait uses all ten bits of the content height in quality mode.
        flags = 21 | ((side//2-1)<<12) | ((side-1)<<22)
        for provider in ("cpu","auto"):
            backend, data = exercise(folder,mode,[(flags,rgb)],provider)[0]
            assert len(data)==side*side*2 and max(data)>min(data)
            assert all(data[i:i+side]==data[i+side:i+2*side] for i in range(0,len(data),2*side))
            print("PCVR_AI photo",mode,provider,backend,side,flush=True)
    # The cutout of a photo starts afresh for every square: no memory of the one before.
    noise, plain = random.Random(23).randbytes(512*512*4), bytes(512*512*4)
    for provider in ("cpu","auto"):
        rows = exercise(folder,"photo-matte",[(1,noise),(1,plain),(1,noise)],provider)
        assert all(len(data)==512*512*2 for _,data in rows) and rows[0][1]==rows[2][1]
        print("PCVR_AI photo photo-matte",provider,rows[0][0],512,flush=True)

def check_panorama(folder):
    # A near floor under a far sky, and nothing at all.
    width, height = 1036, 518
    noise = random.Random(23).randbytes(width*height*4)
    maps = {}
    for provider in ("cpu", "auto"):
        rows = exercise(folder,"panorama",[(1,noise),(1,bytes(width*height*4)),(1,noise)],provider)
        assert all(len(data)==width*height*4 for _,data in rows) and rows[0][1]==rows[2][1]
        maps[provider] = struct.unpack("<%df" % (width*height), rows[0][1])
        assert min(maps[provider])>=0 and 0.9<max(maps[provider])<=1
        print("PCVR_AI panorama",provider,rows[0][0],flush=True)
    assert max(abs(a-b) for a,b in zip(maps["cpu"],maps["auto"])) < 0.05

def check_portrait(folder,mode,side):
    # Use an odd width to exercise the asymmetric pad. Cropped replies must
    # agree with a full square containing short mirrored margins on black.
    w = side*9//16+1
    left = (side-w)//2
    rgb = random.Random(side+1).randbytes(w*side*4)
    def centered(row):
        band=min(side//16,w-1)
        pixels=[row[i:i+4] for i in range(0,len(row),4)]
        right=side-w-left
        a,b=min(left,band),min(right,band)
        return (bytes(4*(left-a))+b"".join(reversed(pixels[1:a+1]))+row+
                b"".join(reversed(pixels[w-1-b:w-1]))+bytes(4*(right-b)))
    full=b"".join(centered(rgb[i:i+4*w]) for i in range(0,len(rgb),4*w))
    for backend in ("cpu","auto"):
        flags = (side<<16)|256
        rows = exercise(folder,mode,[(257,full),(flags,rgb),(flags|1,rgb),(256,full)],backend)
        assert rows[0]==rows[3] and rows[1]==rows[2]
        ref=rows[0][1]
        trimmed=b"".join(ref[i+left:i+left+w] for i in range(0,len(ref),side))
        assert rows[1][1]==trimmed
    for length,flags in ((len(rgb)-1,flags),(len(rgb),flags|2),(len(full),flags)):
        result=subprocess.run([str(folder/"Thru3D-Inference.exe"),mode,"cpu"],
                              input=struct.pack("<II",length,flags),capture_output=True,cwd=folder,timeout=15)
        assert result.returncode==3 and result.stdout==bytes(8)


def check_lite_video(folder):
    # The first payload can be an odd-width portrait. Its square and model
    # must come from that request even if the 256 file is not on disk.
    side, width = 320, 181
    data = random.Random(17).randbytes(width*side*4)
    first = ((side<<16) | 257, data)
    again = ((side<<16) | 256, data)
    sizes = [first, (258,bytes(2*384*384*4)), (256,bytes(256*256*4)),
             (256,bytes(512*512*4)), again]
    expected = {}
    for backend in ("cpu", "auto"):
        answers = exercise(folder, "matte", sizes, backend)
        assert [len(reply) for _, reply in answers] == [
            2*width*side, 2*384*384, 2*256*256, 2*512*512, 2*width*side]
        assert answers[0] == answers[-1]
        expected[backend] = answers[0]
    parent = safe(ROOT/"build/pcvr")
    parent.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=parent, prefix="matte-first-") as tmp:
        isolated = safe(Path(tmp))
        for name in ("Thru3D-Inference.exe", "pcvr-ort.dll", "DirectML.dll", "pcvr-p320.onnx"):
            shutil.copyfile(safe(folder/name), isolated/name)
        for backend, reference in expected.items():
            assert exercise(isolated, "matte", [first], backend)[0] == reference
        assert exercise(isolated, "matte", [first], "auto", 9999)[0] == expected["cpu"]
    print("PCVR_AI light portrait first, resize, stereo, CPU fallback OK", flush=True)


def check_fixed_video(folder, sides=(512,640,768)):
    for side in sides:
        mode = "p%d" % side
        check_portrait(folder,mode,side)
        rgb = random.Random(side).randbytes(side*side*4)
        blank = bytes(len(rgb))
        # Stereo input is row-interleaved. Distinct eyes exercise the two
        # independent hold states. Explicit reset must repeat the first result.
        pair = b"".join(rgb[i:i+side*4]+blank[i:i+side*4] for i in range(0,len(rgb),side*4))
        for backend in ("cpu","auto"):
            rows = exercise(folder,mode,[(257,rgb),(259,pair),(258,pair),(259,pair),(257,blank)],backend)
            assert all(len(value)==side*side*2 for _,value in rows)
            assert rows[1]==rows[3]
            if backend == "cpu":
                assert exercise(folder,mode,[(257,rgb)],"auto",9999)[0] == rows[0]
            mono, stereo, black = rows[0][1], rows[1][1], rows[-1][1]
            for i in range(0,len(mono),side*2):
                assert mono[i:i+side]==mono[i+side:i+side*2]==stereo[i:i+side]
                assert black[i:i+side]==stereo[i+side:i+side*2]
            print("PCVR_AI",mode,backend,rows[0][0],"mono, stereo, reset",flush=True)
        # Incorrect eye count, variable size and oversized requests must be
        # rejected from the header alone, without allocating a frame.
        for size,flags in ((len(rgb),259),(320*320*4,257),(2*len(rgb)+4,259)):
            result = subprocess.run([str(folder/"Thru3D-Inference.exe"),mode,"cpu"],
                                    input=struct.pack("<II",size,flags),capture_output=True,
                                    cwd=folder,timeout=15)
            assert result.returncode==3 and result.stdout==bytes(8)


def check_depth_memory(folder, backends=("cpu","auto")):
    # Thru3D remembers the frames before within a scene: not across a seek or a cut, and never for a still picture.
    width, height = 512, 288
    def picture(seed, centre, shift=0):
        # Soft cells behind one large bright shape: where it stands is where the picture is near.
        draw = random.Random(seed)
        cells = [[draw.randrange(20,120) for _ in range(width//64+3)] for _ in range(height//64+2)]
        rows = bytearray()
        for y in range(height):
            (j, v), above, below = divmod(y,64), cells[y//64], cells[y//64+1]
            for x in range(width):
                i, u = divmod(x+shift,64)
                q = ((above[i]*(64-u)+above[i+1]*u)*(64-v)+(below[i]*(64-u)+below[i+1]*u)*v)//4096
                near = ((x+shift-centre)/90)**2+((y-200)/170)**2 < 1
                rows += bytes((230,170-y//4,130-y//4,255) if near else (q,q,q+40,255))
        return bytes(rows)
    a, b, c = picture(1,130), picture(1,130,3), picture(2,382)
    for backend in backends:
        rows = [data for _,data in exercise(folder,"depth",[(257,a),(512,b),(512,c),(512,c),(257,a),(260,c),(512,b),(261,c),(512,b)],backend)]
        alone = {k: exercise(folder,"depth",[(257,v)],backend)[0][1] for k,v in (("b",b),("c",c))}
        assert rows[0] == rows[4], "a seek starts over"
        assert rows[1] != alone["b"], "the second frame goes on from the first"
        assert rows[2] == alone["c"], "a cut starts over"
        assert rows[5] == exercise(folder,"depth",[(261,c)],backend)[0][1], "a still picture stands alone"
        assert rows[6] == rows[1], "and leaves the film as it was"
        assert rows[8] == alone["b"], "unless it was told to start over"
        print("PCVR_AI depth memory",backend,"seek, cut, still",flush=True)


def check(folder):
    check_depth_memory(folder)
    check_fixed_video(folder)
    check_lite_video(folder)
    for side in (256,320,384,512):
        check_portrait(folder,"matte",side)
    check_photos(folder)
    check_panorama(folder)
    for mode, width, height in (("matte",256,256),("rvm",256,256),("depth",512,288),("depth-zip",512,288)):
        rgb = random.Random(23).randbytes(width*height*4)
        request = (257,rgb)
        cpu = exercise(folder,mode,[request,(256,rgb),request])
        reference = cpu[0][1]
        assert len(reference) == width*height*2 and reference == cpu[-1][1]
        assert all(reference[i:i+width] == reference[i+width:i+2*width]
                   for i in range(0,len(reference),width*2))
        if mode.startswith("depth"):
            assert max(reference)-min(reference) > 10
            for flags in (4, 8):
                field = exercise(folder,mode,[(257 | flags,rgb)])[0][1]
                assert len(field) == len(reference) and max(field)-min(field) > 10
                # 200% disparity: 0.9 / photo_half_shift(512, 2), quantized to R8.
                peak = max(abs(a-b) for i in range(0,len(field),width*2)
                           for a,b in zip(field[i:i+width-1],field[i+1:i+width]))
                assert peak <= 13, (flags, peak)
                print("PCVR_AI",mode,"flags", flags, "max horizontal gradient", peak)
        else:
            pair = exercise(folder,mode,[(259,rgb*2)])[0][1]
            assert len(pair) == len(reference)
            # The chosen size comes with the picture. Back at the first one, nothing is left of the others.
            sizes = [(1,rgb), *[(256,bytes(side*side*4)) for side in (512,320,384)], (256,rgb)]
            replies = exercise(folder,mode,sizes)
            assert [len(data) for _,data in replies] == [2*side*side for side in (256,512,320,384,256)]
            assert replies[0][1] == replies[-1][1]
        fallback = exercise(folder,mode,[request],"auto",9999)[0][1]
        assert fallback == reference
        existing = set(folder.glob("pcvr-provider*.json"))
        provider, first = exercise(folder,mode,[request],"auto",profile=True)[0]
        assert len(first) == len(reference)
        events = collections.Counter()
        for trace in set(folder.glob("pcvr-provider*.json")) - existing:
            for row in json.loads(trace.read_text(encoding="utf8")):
                name = row.get("args",{}).get("provider")
                if name:
                    events[name] += 1
        print("PCVR_AI", mode, "provider",provider, dict(events), "invalid_adapter=cpu", flush=True)
        # Some drivers have no supported kernels even when provider creation succeeds.
        if provider == 2 and not events["DmlExecutionProvider"]:
            raise RuntimeError("DirectML selected but no GPU kernel executed")
    for mode in ("tiny-ja.ja","tiny-zh.zh-Hans","tiny-en-ru-uk.en"):
        assert exercise(folder,mode,[(16000*256+7,bytes(128000))]) == [(1,b"")]
    print("PCVR_AI_PROTOCOL_OK")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("directory",type=Path)
    p.add_argument("--video-only",action="store_true")
    args = p.parse_args()
    (check_fixed_video if args.video_only else check)(safe(args.directory.resolve()))
