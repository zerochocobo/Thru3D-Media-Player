"""Pinned Windows DLLs shared by the PCVR extension and the headless film worker.
Leave the engine integration, C++ headers, import libraries and Quest inputs alone.
"""
import hashlib
import zipfile

from isolation import ROOT, safe

URL = "https://github.com/BtbN/FFmpeg-Builds/releases/download/autobuild-2025-08-31-13-00/ffmpeg-n6.1.3-win64-lgpl-shared-6.1.zip"
SHA256 = "b5af042081d2f7887c18894801e1d91ccb6d565ebcea0d32c0070869f5f611cc"
FILES = {
    "avformat-60.dll": "1dbf4477b95f598510300b028b38bb992aa22db91ff06e87252c1c547e0a9bac",
    "avutil-58.dll": "51ac46f78aff9909494f1088380b376b70a50e3926cf1210e103c32f4628c75b",
    "swresample-4.dll": "c042c12e8c20ca0d5353e486750598551e8cb63dff1b1e1215b1bd29bc86ea69",
    "avcodec-60.dll": "451ff31cb34195c610f7f8bcd6fdd829042c5cf9c2bcc6201b83b358abc8c52e",
    "swscale-7.dll": "cd54ae6a68c3cc3ec406ef7dbe484ed1c6f7c39474a5030bd23add4f6b5def23",
}


def install(folder, names):
    """Extract only verified runtime files. Never overlay an older PCVR build."""
    folder = safe(folder)
    if ROOT/"build/pcvr" not in folder.parents or set(names)!=set(FILES):
        raise ValueError("Review the PCVR FFmpeg ABI or destination")
    archive = safe(ROOT/"tmp/pcvr-toolchains"/URL.rsplit("/",1)[1])
    if not archive.is_file() or hashlib.sha256(archive.read_bytes()).hexdigest()!=SHA256:
        raise ValueError(f"Place {URL} at {archive} and verify SHA256 {SHA256}")
    with zipfile.ZipFile(archive) as bundle:
        prefix = archive.stem+"/"
        license_text = safe(ROOT/"third_party/desktop-video/LICENSE-ffmpeg.txt").read_bytes()
        if license_text.replace(b"\r\n",b"\n")!=bundle.read(prefix+"LICENSE.txt"):
            raise ValueError("Review FFmpeg license")
        for name, expected in FILES.items():
            digest = hashlib.sha256()
            with bundle.open(prefix+"bin/"+name) as src, safe(folder/name).open("xb") as dst:
                while data := src.read(1024*1024):
                    digest.update(data)
                    dst.write(data)
            if digest.hexdigest()!=expected:
                raise ValueError("Unexpected DLL in the pinned PCVR runtime: "+name)
    return dict(FILES)


def verify(stage):
    """Check the loaded ABI capabilities without requiring a connected headset or GPU."""
    import ctypes as c
    stage = safe(stage)
    if stage.parent!=ROOT/"build/pcvr":
        raise ValueError("Expected an isolated test stage")
    player = stage/"app/godot/pcvr/decoder"
    for folder in (player,stage/"inference"):
        for name,digest in FILES.items():
            if hashlib.sha256(safe(folder/name).read_bytes()).hexdigest()!=digest:
                raise ValueError("Unpinned PCVR FFmpeg runtime in "+str(folder))
    dll = c.CDLL(str(player/"avcodec-60.dll"))
    util = c.CDLL(str(player/"avutil-58.dll"))
    d3d11 = util.av_hwdevice_find_type_by_name(b"d3d11va")
    dll.avcodec_find_decoder_by_name.restype=c.c_void_p
    dll.avcodec_get_hw_config.restype=c.POINTER(c.c_int)
    dll.avcodec_get_hw_config.argtypes=[c.c_void_p,c.c_int]
    if not d3d11 or not dll.avcodec_find_decoder_by_name(b"libdav1d"):
        raise ValueError("Missing D3D11 or AV1 CPU fallback")
    for name in (b"h264",b"hevc",b"av1"):
        decoder=dll.avcodec_find_decoder_by_name(name)
        if not decoder:
            raise ValueError("Missing video decoder")
        for i in range(32):
            item=dll.avcodec_get_hw_config(decoder,i)
            # AVCodecHWConfig stores pixel format, flags, then device type.
            if item and item[1]&1 and item[2]==d3d11:
                break
            if not item:
                raise ValueError("Missing D3D11VA config for "+name.decode())
        else:
            raise ValueError("Unexpectedly many FFmpeg device profiles")
    print("PCVR_FFMPEG D3D11VA H264 HEVC AV1 and dav1d registered")


if __name__=="__main__":
    import sys
    verify(safe(sys.argv[1]))
