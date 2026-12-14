"""Install a modern auditorium using shared scans and a dedicated grille."""

import json
import struct
import speaker_grille


SCANS = {'velvet_black', 'wood_color', 'metal_brushed', 'carpet_color', 'wall_color', 'cloud_felt'}


def _expose_black_leather(data, packed):
    """Match black leather under the house lights in the two modern rooms.

    COLOR_0.rgb stores sqrt(irradiance / 8). Scale that exposure by 0.36
    (~13% in linear light) to keep the upholstery dark under a full wash.
    Leave alpha, the off-state UVs and all three film strips untouched.
    """
    done = set()
    for mesh in data['meshes']:
        if not mesh['name'].startswith('Seats_'):
            continue
        for primitive in mesh['primitives']:
            index = primitive['attributes']['COLOR_0']
            if index in done:
                continue
            done.add(index)
            accessor = data['accessors'][index]
            view = data['bufferViews'][accessor['bufferView']]
            if accessor['componentType'] != 5123 or accessor['type'] != 'VEC4' or not accessor.get('normalized'):
                raise ValueError('Expected normalized 16-bit RGBA seat lighting')
            offset = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
            stride = view.get('byteStride', 8)
            for vertex in range(accessor['count']):
                pos = offset + vertex * stride
                rgb = struct.unpack_from('<3H', packed, pos)
                struct.pack_into('<3H', packed, pos, *(round(channel * 0.36) for channel in rgb))
    if not done:
        raise ValueError('No seat lights in the auditorium model')


def install_model(source, destination):
    """Compact Blender's single-buffer GLB, keeping the unique seat texture embedded."""
    raw = source.read_bytes()
    magic, version, size, length, tag = struct.unpack_from('<4sIII4s', raw)
    if (magic, version, size, tag) != (b'glTF', 2, len(raw), b'JSON'):
        raise ValueError(f'Unexpected GLB header in {source}')
    data = json.loads(raw[20 : 20 + length])
    binary = memoryview(raw)[28 + length :]
    if struct.unpack_from('<I4s', raw, 20 + length) != (len(binary), b'BIN\0') or len(data['buffers']) != 1:
        raise ValueError('Expected one embedded BIN chunk')
    views = data['bufferViews']

    def content(view):
        start = view.get('byteOffset', 0)
        return binary[start : start + view['byteLength']]

    images = {image['name']: image for image in data['images']}
    removed = set()
    for name in SCANS:
        image = images[name]
        index = image.pop('bufferView')
        uri = f'../grand_cinema/cinema_{name}.jpg'
        if content(views[index]) != (destination.parent / uri).read_bytes():
            raise ValueError(f'Scan mismatch for {name} in {source}')
        image['uri'] = uri
        removed.add(index)

    # Preserve every remaining bufferView, realigning each to
    # four bytes as required by glTF. This exporter only uses dense accessors.
    packed = bytearray()
    remap = {}
    data['bufferViews'] = []
    for index, view in enumerate(views):
        if index in removed:
            continue
        remap[index] = len(data['bufferViews'])
        data['bufferViews'].append(dict(view, byteOffset=len(packed)))
        packed.extend(content(view))
        packed.extend(bytes(-len(packed) % 4))
    for item in data['accessors'] + data['images']:
        if 'sparse' in item:
            raise ValueError('Unexpected sparse accessor in auditorium')
        if 'bufferView' in item:
            item['bufferView'] = remap[item['bufferView']]
    data['buffers'][0]['byteLength'] = len(packed)
    _expose_black_leather(data, packed)
    speaker_grille.bind(data, packed, destination.parent.name)
    header = json.dumps(data, separators=(',', ':')).encode('utf-8')
    header += b' ' * (-len(header) % 4)
    prefix = struct.pack('<4sIII4s', b'glTF', 2, 28 + len(header) + len(packed), len(header), b'JSON')
    destination.write_bytes(prefix + header + struct.pack('<I4s', len(packed), b'BIN\0') + packed)
