"""Pack the cassette room's clock into its existing, vertex-lit prop surface."""

import math
import struct


CLOCK_Y = 2.083
# Bake angle, length, depth, finish, radius. Shader IDs 1, 2, 3 are in
# hour, minute, second order. Keep the hands apart during the light bake.
HANDS = ((2.4, .096, -.83, 'Dark', .009),
         (.75, .134, -.82, 'Dark', .006),
         (4.86, .159, -.814, 'Paprika', .002))


def pack_clock(doc, binary):
    """Edit only the hands' positions and the unused component of ScreenR."""
    props = next(m for m in doc['meshes'] if m['name'] == 'Seats_Props')
    primitive, = props['primitives']

    def attribute(name, size):
        accessor = doc['accessors'][primitive['attributes'][name]]
        view = doc['bufferViews'][accessor['bufferView']]
        if accessor['componentType'] != 5126 or accessor['type'] != f'VEC{size}' or 'sparse' in accessor:
            raise ValueError(f'Expected dense float {name} on VHS props')
        offset = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
        return offset, view.get('byteStride', 4 * size), accessor['count']

    pos, stride, count = attribute('POSITION', 3)
    uv, uv_stride, uv_count = attribute('TEXCOORD_3', 2)
    if count != uv_count:
        raise ValueError('Missing VHS prop light coordinates')
    counts = [0] * len(HANDS)
    for i in range(count):
        point = pos + i * stride
        tag = uv + i * uv_stride + 4
        if struct.unpack_from('<f', binary, tag)[0] != 0:
            raise ValueError('Expected a free CUSTOM0.w on VHS props')
        x, y, z = struct.unpack_from('<3f', binary, point)
        y -= CLOCK_Y
        if abs(x) > .2 or abs(y) > .2:
            continue
        for index, (angle, length, depth, _, radius) in enumerate(HANDS):
            # After bevel splitting the rim vertices aren't contiguous. Match
            # both end rings in the hand's own frame, excluding ticks and hub.
            c, s = math.cos(angle), math.sin(angle)
            along = x * c + y * s
            across = x * s - y * c
            if min(abs(along), abs(along - length)) > 1e-5:
                continue
            if abs(math.hypot(across, z - depth) - radius) > 1e-5:
                continue
            # Twelve o'clock is +Y. Flatten each hand about its depth plane
            # so they clear each other even when all three overlap.
            struct.pack_into('<3f', binary, point, across, CLOCK_Y + along, depth + (z - depth) / 3)
            struct.pack_into('<f', binary, tag, index + 1)
            counts[index] += 1
            break
    if counts != [48, 48, 48]:
        raise ValueError(f'Unexpected clock hand vertex counts: {counts}')
