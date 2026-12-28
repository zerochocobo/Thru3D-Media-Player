"""Install a modern auditorium using shared scans and a dedicated grille."""

import json
import struct
import speaker_grille
import far_chairs
from light_atlas import place


SCANS = {'velvet_black', 'wood_color', 'metal_brushed', 'wall_color', 'cloud_felt'}
# Beside the model: every hall has its own carpet (weave_carpet.py).
OWN = {'carpet_color'}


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
    for name in OWN:
        image = images[name]
        index = image.pop('bufferView')
        image['uri'] = f'cinema_{name}.jpg'
        (destination.parent / image['uri']).write_bytes(content(views[index]))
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
    speaker_grille.bind(data, packed, destination.parent.name)
    header = json.dumps(data, separators=(',', ':')).encode('utf-8')
    header += b' ' * (-len(header) % 4)
    prefix = struct.pack('<4sIII4s', b'glTF', 2, 28 + len(header) + len(packed), len(header), b'JSON')
    ready = source.with_name('installed_' + source.name)
    ready.write_bytes(prefix + header + struct.pack('<I4s', len(packed), b'BIN\0') + packed)
    far_chairs.redraw(ready, destination.parent.name.removesuffix('_cinema'))
    place(ready, destination)
