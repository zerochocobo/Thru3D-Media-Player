"""Run actual PC worker protocol with synthetic pixels and silence. No headset."""
import argparse
import collections
import json
import os
from pathlib import Path
import random
import struct
import subprocess

from isolation import safe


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

def check(folder):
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
    for mode in ("ja","zh","en"):
        assert exercise(folder,mode,[(16000*256+7,bytes(128000))]) == [(1,b"")]
    print("PCVR_AI_PROTOCOL_OK")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("directory",type=Path)
    args = p.parse_args()
    check(safe(args.directory.resolve()))
