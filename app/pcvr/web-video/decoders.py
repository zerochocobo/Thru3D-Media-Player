"""Which picture sizes this GPU decodes, asked from Direct3D 11 the way the player's FFmpeg will.

YouTube's 4K and 8K exist only as VP9 and AV1, and many cards that run a headset well decode no AV1.
"""
import ctypes as c
import uuid

VIDEO_DEVICE = "10ec4d5b-975a-4689-b9e4-d0aac30fe333"
NV12, P010 = 103, 104
PROFILES = {
    "vp9": ("463707f8-a1d0-4585-876d-83aa6d60b89e", NV12),
    "vp910": ("a4c749ef-6ecf-48aa-8448-50a7a1165ff7", P010),
    "av1": ("b8be4ccb-cf53-46ba-8d59-d6b8a6da5d2a", NV12),
    "av110": ("b8be4ccb-cf53-46ba-8d59-d6b8a6da5d2a", P010),
}
SIZES = ((8192, 8192), (8192, 4352), (4096, 4096), (4096, 2304))


class Desc(c.Structure):
    _fields_ = [("profile", c.c_byte * 16), ("width", c.c_uint), ("height", c.c_uint), ("format", c.c_uint)]


def guid(text):
    return (c.c_byte * 16).from_buffer_copy(uuid.UUID(text).bytes_le)


def method(thing, index, *types):
    table = c.cast(thing, c.POINTER(c.POINTER(c.c_void_p)))[0]
    return lambda *args: c.WINFUNCTYPE(c.c_long, c.c_void_p, *types)(table[index])(thing, *args)


def release(thing):
    if thing:
        method(thing, 2)()


def sizes():
    """{codec: [width, height]} with the largest supported frame, or None when D3D11 gives no answer."""
    device, context, video = c.c_void_p(), c.c_void_p(), c.c_void_p()
    create = c.WinDLL("d3d11").D3D11CreateDevice
    create.argtypes = [c.c_void_p, c.c_int, c.c_void_p, c.c_uint, c.c_void_p, c.c_uint, c.c_uint, c.c_void_p, c.c_void_p, c.c_void_p]
    create.restype = c.c_long
    # The default adapter, hardware only, with video support: FFmpeg opens the same one.
    if create(None, 1, None, 0x800, None, 0, 7, c.byref(device), None, c.byref(context)) < 0:
        return None
    try:
        if method(device, 0, c.c_void_p, c.c_void_p)(guid(VIDEO_DEVICE), c.byref(video)) < 0:
            return None
        known = method(video, 13, c.c_void_p, c.c_uint, c.c_void_p)
        count = method(video, 14, c.c_void_p, c.c_void_p)
        config = method(video, 15, c.c_void_p, c.c_uint, c.c_void_p)
        open_decoder = method(video, 3, c.c_void_p, c.c_void_p, c.c_void_p)
        found = {}
        for name, (profile, pixels) in PROFILES.items():
            usable = c.c_int()
            if known(guid(profile), pixels, c.byref(usable)) < 0 or not usable.value:
                continue
            for width, height in SIZES:
                desc = Desc(guid(profile), width, height, pixels)
                total, setup, decoder = c.c_uint(), (c.c_byte * 256)(), c.c_void_p()
                # Drivers list configurations for sizes they then refuse, so open one.
                if (count(c.byref(desc), c.byref(total)) >= 0 and total.value
                        and config(c.byref(desc), 0, setup) >= 0
                        and open_decoder(c.byref(desc), setup, c.byref(decoder)) >= 0 and decoder):
                    release(decoder)
                    found[name] = [width, height]
                    break
        return found
    finally:
        release(video)
        release(context)
        release(device)


if __name__ == "__main__":
    print(sizes())
