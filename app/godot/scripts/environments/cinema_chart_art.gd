extends RefCounted
## Textured geometry for the hall picker. Uses the same ordered, unlit materials
## as RayMenu thumbnails so overlay and mono composition see identical artwork.
const CHAIR := """<svg xmlns="http://www.w3.org/2000/svg" width="144" height="120" viewBox="0 0 72 60">
<defs><linearGradient id="pad" x1="0" y1="0" x2="0" y2="1">
<stop stop-color="white"/><stop offset="1" stop-color="#c5cbd5"/></linearGradient></defs>
<rect x="9" y="2" width="54" height="41" rx="11" fill="url(#pad)"/>
<path d="M4 23 Q9 22 10 27 L12 44 H60 L62 27 Q63 22 68 23 Q71 24 71 29 L69 48 Q68 55 60 55 H12 Q4 55 3 48 L1 29 Q1 24 4 23" fill="white"/>
<path d="M13 46H59" stroke="#b6becd" stroke-width="3" stroke-linecap="round"/>
<path d="M12 55V58 H21V55 M51 55V58 H60V55" fill="#a0a8b4"/>
</svg>"""
const SCREEN := """<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="88" viewBox="0 0 1024 88">
<defs><linearGradient id="spill" x1="0" y1="0" x2="0" y2="1">
<stop stop-color="white" stop-opacity=".36"/><stop offset="1" stop-color="white" stop-opacity="0"/></linearGradient></defs>
<path d="M10 43 Q512 -30 1014 43 L946 88 H78 Z" fill="url(#spill)"/>
<path d="M10 43 Q512 -30 1014 43" fill="none" stroke="white" stroke-linecap="round" stroke-width="8"/>
</svg>"""
## Show a film frame, never the hidden room's image or aspect ratio.
const MYSTERY := """<svg xmlns="http://www.w3.org/2000/svg" width="400" height="240">
<defs><radialGradient id="halo" cx=".5" cy=".5" r=".66">
<stop stop-color="#265b55"/><stop offset="1" stop-color="#0c1721"/></radialGradient></defs>
<rect width="400" height="240" rx="21" fill="url(#halo)"/>
<path d="M20 26H384 M20 214H384" stroke="#9eead9" opacity=".18" stroke-width="12" stroke-dasharray="16,15"/>
<path d="M130 98 Q137 98 138 86 Q139 98 146 98 Q139 98 138 110 Q137 98 130 98
M250 151 Q259 151 260 136 Q261 151 270 151 Q261 151 260 166 Q259 151 250 151" fill="#abf7e2" opacity=".8"/>
<circle cx="254" cy="88" r="2.8" fill="#efe2be"/><circle cx="105" cy="149" r="2" fill="#efe2be"/>
</svg>"""
var _textures := {}
var _covers := {}

func _vector(svg: String) -> Texture2D:
	if not _textures.has(svg):
		var image := Image.new()
		if image.load_svg_from_string(svg) != OK: return null
		image.fix_alpha_edges()
		image.generate_mipmaps()
		_textures[svg] = ImageTexture.create_from_image(image)
	return _textures[svg]

func _image(menu, parent: Node3D, mesh: Mesh, texture: Texture2D, pos: Vector3, ink: Color) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = pos
	var material: StandardMaterial3D = menu._material(ink, 12)
	material.albedo_texture = texture
	material.vertex_color_use_as_albedo = mesh is ArrayMesh
	part.material_override = material
	parent.add_child(part)
	if parent == menu: menu._decorations.append(part)
	return part

func screen(menu, centre: Vector2, width: float) -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(width, width * 88.0 / 1024)
	_image(menu, menu, quad, _vector(SCREEN), Vector3(centre.x, centre.y, .003), menu.ACCENT)

func mystery(menu, parent: Node3D, size: Vector2) -> void:
	var quad := QuadMesh.new()
	quad.size = size
	_image(menu, parent, quad, _vector(MYSTERY), Vector3(0,0,.003), Color.WHITE)

## Each block is one draw, including the selected chair. The seat centres are
## also used for the numbered hit targets on the close-up chart.
func chairs(menu, parent: Node3D, centres: PackedVector2Array, colors: PackedColorArray, size: Vector2) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in centres.size():
		surface.set_color(colors[i])
		for uv in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]:
			var p: Vector2 = centres[i] + (uv - Vector2(.5,.5)) * size * Vector2(1,-1)
			surface.set_uv(uv)
			surface.add_vertex(Vector3(p.x,p.y,0))
		for j in [0,1,2,0,2,3]: surface.add_index(4*i+j)
	_image(menu, parent, surface.commit(), _vector(CHAIR), Vector3(0,0,.004), Color.WHITE)

## Round the photo itself and darken its foot for the live, translated title.
## Only the tiny cover of a visible room is requested, never the full scene.
func cover(menu, parent: Node3D, id: String, size: Vector2) -> void:
	if not _covers.has(id):
		var path := "res://backgrounds/previews/halls/" + id + ".jpg"
		if not ResourceLoader.exists(path): return
		_covers[id] = load(path)
	var photo: Texture2D = _covers[id]
	if photo == null: return
	var aspect := size.aspect() / photo.get_size().aspect()
	var scale := Vector2(minf(1.,aspect), minf(1.,1./aspect))
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := size * .5
	var r := .017
	var rows := PackedFloat32Array()
	for i in 5: rows.append(-half.y + r * (1.-cos(i*PI/8.)))
	rows.append(-half.y + size.y*.22)
	rows.append(-half.y + size.y*.55)
	for i in 5: rows.append(half.y - r * (1.-cos((4-i)*PI/8.)))
	for i in rows.size():
		var y := rows[i]
		var edge := maxf(0., absf(y)-half.y+r)
		var x := half.x-r+sqrt(maxf(0.,r*r-edge*edge))
		var shade := lerpf(.08,1.,smoothstep(.0,.56,y/size.y+.5))
		surface.set_color(Color(shade,shade,shade))
		for side in [-1,1]:
			surface.set_uv(Vector2(side*x,-y)/size*scale + Vector2(.5,.5))
			surface.add_vertex(Vector3(side*x,y,0))
		if i > 0:
			for j in [0,2,3,0,3,1]: surface.add_index(2*(i-1)+j)
	_image(menu, parent, surface.commit(), photo, Vector3(0,0,.003), Color.WHITE)
