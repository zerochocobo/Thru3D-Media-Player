"""Bake an original perforated surround grille into the modern halls' trim budget."""
import numpy as np

WIDTH, HEIGHT = 576, 928
# A centred 530 x 830 mm opening at one texel per millimetre. Leave space
# outside the opening for black masking and enough bleed for the mip chain.
OPENING = np.array([530, 830])
URI = '../cinema_materials/grille.png'
# Cabinet size against the drawing: the small room hangs smaller speakers.
SCALE = {'scope_cinema': 1.0, 'studio_cinema': .7}


def bind(data, blob, hall):
    """Retarget only the modern halls. Keep the vertex, draw and image counts."""
    images = {item['name']: i for i, item in enumerate(data['images'])}
    velvet = images['velvet_black']
    data['images'][velvet] = dict(name='grille', mimeType='image/png', uri=URI)
    for mat in data['materials']:
        pbr = mat.get('pbrMetallicRoughness', {})
        if 'baseColorTexture' not in pbr or mat['name'] == 'HallSpeaker':
            continue
        tex = data['textures'][pbr['baseColorTexture']['index']]
        if tex['source'] == velvet:
            # Use the finer weave already on the walls for the cabinet sides
            # and black trim. Match the sampled linear mean of the old velvet.
            tex['source'] = images['wall_color']
            color = pbr.get('baseColorFactor', [1., 1., 1., 1.])
            pbr['baseColorFactor'] = [v * k for v, k in zip(color, (.173, .186, .245, 1.))]
    mesh = next(m for m in data['meshes'] if m['name'] == 'Hall')
    face, = [p for p in mesh['primitives'] if data['materials'][p['material']]['name'] == 'HallSpeaker']

    def array(index, columns):
        acc = data['accessors'][index]
        view = data['bufferViews'][acc['bufferView']]
        dtype = {5123: '<u2', 5125: '<u4', 5126: '<f4'}[acc['componentType']]
        offset = view.get('byteOffset', 0) + acc.get('byteOffset', 0)
        assert 'byteStride' not in view
        return np.frombuffer(blob, dtype, acc['count'] * columns, offset).reshape(-1, columns)

    pos = array(face['attributes']['POSITION'], 3)
    uv = array(face['attributes']['TEXCOORD_0'], 2)
    indices = array(face['indices'], 1).reshape(-1, 6)
    assert len(indices) * 4 == len(pos)
    # The same primitive includes the black screen reveal and exit signs.
    # Give those faces the plain swatch below the grille, never a tiled cone.
    uv[:] = (.5, .98)
    count, opening = 0, OPENING * SCALE[hall]
    for pair in indices:
        quad = np.unique(pair)
        assert len(quad) == 4
        points = pos[quad]
        offsets = points - points[0]
        if not np.allclose(np.sort(np.linalg.norm(offsets, axis=1))[1:3], opening * .001, atol=1e-5):
            continue
        a, b, c = pos[pair[:3]]
        normal = np.cross(b-a, c-a)
        normal /= np.linalg.norm(normal)
        right = np.cross([0., 1., 0.], normal)
        right /= np.linalg.norm(right)
        up = np.cross(normal, right)
        xy = (points - points.mean(axis=0)) @ np.stack([right, up], axis=1)
        assert np.allclose(np.abs(xy), opening * .0005, atol=1e-5)
        uv[quad] = .5 + xy * [1000. / SCALE[hall] / WIDTH, -1000. / SCALE[hall] / HEIGHT]
        count += 1
    assert count == {'scope_cinema': 16, 'studio_cinema': 10}[hall], count


def _finish(x, y):
    # Recessed waveguide, cone, roll surround and dust cap seen through a
    # staggered perforated sheet. These are reflectance values under the
    # existing room and screen bakes, never emissive.
    def feather(r, width=1.):
        return np.clip(.5 - r / width, 0., 1.)

    def line(r, width):
        return np.exp(-(r / width) ** 2)

    radius = np.hypot(x, y + 149.)
    horn = ((x / 186.) ** 6 + ((y - 211.) / 109.) ** 6) ** (1 / 6)
    cone = 8. + 10. * radius / 164. - 5. * x / 164. + 3. * (y + 149.) / 164.
    cone += 10. * line(radius - 166., 7) - 6. * line(radius - 151., 5)
    cone += (10. - radius * .17) * feather(radius - 70, 3)
    inside = 15. + (cone - 15.) * feather(radius - 188, 3)
    inside += 8. * line(radius - 192., 2) - 10. * line(radius - 180., 4)
    inside += (14. * horn - 14. + 8. * line(horn - .96, .05)) * feather(horn - 1., .04)
    # Rounded lip and a grazing reflection at the edge of each aperture.
    row = np.rint(y / 5.)
    dy = y - row * 5.
    dx = (x + 3. * (row % 2) + 3.) % 6. - 3.
    hole = np.hypot(dx, dy)
    gap = np.minimum(265. - abs(x), 415. - abs(y))
    body = 32. + 2. * y / 415. + 1.5 * x / 265.
    grille = body + (inside - body) * feather(hole - 2.15, .75)
    grille -= 4. * dy * line(hole - 2.3, .38)
    grille = body + (grille - body) * feather(12. - gap)
    grille += 8. * line(gap - 5., 1.4) - 18. * line(gap - 9., 1.7)
    grille *= .64 + .36 * feather(8. - gap, 16.)
    bolt = np.hypot(abs(x) - 244., abs(y) - 394.)
    grille += (12. + 26. * line(bolt - 5., 1.) - grille) * feather(bolt - 7.)
    # A small inset brushed plate. No lettering or brand.
    plate = np.maximum(abs(x) - 33., abs(y + 374.) - 10.)
    grille += (10. - grille) * feather(plate - 2.)
    grille += (55. + 1.3 * (y + 374.)) * feather(plate)
    return np.where(gap < -4., 17., grille)


def bake(path):
    import bpy
    # Four subpixel taps, then let Godot build the trilinear mip chain.
    y, x = np.indices((HEIGHT, WIDTH), dtype=np.float32)
    x += .5 - WIDTH / 2
    y += .5 - HEIGHT / 2
    gray = sum(_finish(x + dx, y + dy) for dx in (-.25, .25) for dy in (-.25, .25)) * .25
    rgba = np.ones((HEIGHT, WIDTH, 4), dtype=np.float32)
    rgba[:, :, :3] = gray[:, :, None] / 255.
    image = bpy.data.images.new('Grille', WIDTH, HEIGHT, alpha=False)
    image.colorspace_settings.name = 'Non-Color'
    image.pixels.foreach_set(rgba.ravel())
    image.file_format = 'PNG'
    path.parent.mkdir(parents=True, exist_ok=True)
    image.filepath_raw = str(path)
    image.save()
    bpy.data.images.remove(image)
