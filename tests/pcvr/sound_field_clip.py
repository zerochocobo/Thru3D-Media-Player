"""Writes into an MP4 what 360 degree films say about their sound: that its four channels are directions around the
camera (SA3D), which FFmpeg reads but does not write.

usage: python -B tests/pcvr/sound_field_clip.py INPUT.mp4 OUTPUT.mp4
"""
import struct
import sys
from pathlib import Path

NOTE = struct.pack(">I4sBBIBBI4I", 36, b"SA3D", 0, 0, 1, 0, 0, 4, 0, 1, 2, 3)
INSIDE = {b"moov": 0, b"trak": 0, b"mdia": 0, b"minf": 0, b"stbl": 0, b"stsd": 8}


def noted(data):
    """The boxes of data, the note added to every sound entry. Its own offsets stay: the header comes last."""
    result, at = b"", 0
    while at + 8 <= len(data):
        size, kind = struct.unpack_from(">I4s", data, at)
        if size == 1 or size == 0 or at + size > len(data):
            raise ValueError("Unexpected box %r" % kind)
        body = data[at + 8:at + size]
        if kind in INSIDE:
            body = body[:INSIDE[kind]] + noted(body[INSIDE[kind]:])
        elif kind == b"mp4a":
            body += NOTE
        result += struct.pack(">I4s", 8 + len(body), kind) + body
        at += size
    return result


if __name__ == "__main__":
    source = Path(sys.argv[1]).read_bytes()
    if source.find(b"moov") < source.find(b"mdat"):
        raise ValueError("The header must come last")
    target = noted(source)
    assert len(target) == len(source) + len(NOTE), "One sound track"
    Path(sys.argv[2]).write_bytes(target)
