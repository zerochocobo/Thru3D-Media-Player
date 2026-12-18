extends SceneTree
## Packs the exported workshop for the player.
## Args: <workshop.glb | existing workshop.res> <destination .res> [skin .json]
## A skin (tools/magic_cottage/skins) names other textures for the surface slots and other glow colours.
## Either input goes through the same finishing pass, so the shipped resource can be
## refreshed without Blender as well as rebuilt from the master.
##
## The finishing pass lets the fixed room cull back faces. Some Blender pieces (window
## reveals, ridge boards) face away from the seat and only showed because every material
## was double sided. Those triangles are found by occlusion rays from around the seat,
## and turned to face it. Hand-held props and the settle around the viewer stay double sided.

# The source scans are already imported for the beach with mipmaps and VRAM
# compression. Sharing them keeps distant stone from shimmering in the headset.
const TEXTURES := {
	"rock": "res://environments/private_beach/rock_boulder_dry_diff_2k.jpg",
	"oak": "res://environments/private_beach/wood_table_001_diff_2k.jpg",
	"cloth": "res://environments/magic_cottage/coverlet.jpg",
}
# The settle wraps the viewer, so it keeps both sides and never blocks the occlusion rays.
# export_workshop.py stores baked light at half strength (8-bit corner colours keep headroom);
# unshaded room materials lift it back. Flames and the brew draw a little brighter than lit stone.
const LIGHT_LIFT := 2.0
const EMBER_LIFT := 3.0
# The brew glows teal on its own; glass, brass and glaze use the sheen shader.
const BREW_LIFT := 1.8
const Film := preload("res://environments/magic_cottage/film_screen.gd")
const SHEEN := preload("res://environments/magic_cottage/room_sheen.gdshader")
# The planter is lifted to the hand and seen from every side, so it is never turned to the seat.
const HELD := ["Settle", "Jug", "Planter", "Dose0", "Dose1", "Dose2", "Dose3", "Dose4", "Dose5"]
const SEAT := Vector3(0, 1.15, 1.82)
# Seated head room: lean, turn and look up from the cushion.
const HEAD := [Vector3.ZERO, Vector3(-.3, 0, 0), Vector3(.3, 0, 0), Vector3(0, .25, 0), Vector3(0, -.2, 0),
	Vector3(0, .1, -.4), Vector3(-.25, .1, -.3), Vector3(.25, .1, -.3)]
# "Weightless tide" lifts the furniture up to about 0.9 m and lowers the room.
const LIFT := Vector3(0, -.95, 0)

var hall: Node3D
var skin := {}
var space: PhysicsDirectSpaceState3D

func _initialize() -> void:
	var paths := OS.get_cmdline_user_args()
	# Replace only the outdoor mesh in installed rooms, keeping their imported
	# textures, baked furniture, interactive nodes and clearance maps intact.
	if paths.size() > 1 and paths[0] == "--landscapes":
		for id in paths.slice(1):
			var path := "res://environments/magic_cottage/skins/%s/room.res" % id
			var source := load(path) as PackedScene
			if not source:
				quit(1)
				return
			hall = source.instantiate()
			hall.get_node("Landscape").free()
			skin = {"name": id}
			var updated := PackedScene.new()
			if not add_landscape() or updated.pack(hall) != OK or ResourceSaver.save(updated, path, ResourceSaver.FLAG_COMPRESS) != OK:
				push_error("Landscape rebuild failed: " + id)
				quit(1)
				return
			hall.free()
		quit()
		return
	if paths.size() > 2: skin = JSON.parse_string(FileAccess.get_file_as_string(paths[2]))
	if paths[0].ends_with(".res") or paths[0].ends_with(".tres"):
		hall = (load(paths[0]) as PackedScene).instantiate()
	else:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(paths[0], state) != OK:
			quit(1)
			return
		hall = doc.generate_scene(state)
	get_root().add_child(hall)
	for node in hall.get_children():
		if node is MeshInstance3D and str(node.name) != "Settle":
			var body := StaticBody3D.new()
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(node.mesh.get_faces())
			var holder := CollisionShape3D.new()
			holder.shape = shape
			body.add_child(holder)
			body.transform = node.transform
			get_root().add_child(body)
	_pack.call_deferred(paths[1])

func _pack(destination: String) -> void:
	await physics_frame
	await physics_frame
	space = get_root().world_3d.direct_space_state
	var turned := 0
	var materials := {}
	for node in hall.get_children():
		if node is MeshInstance3D:
			turned += finish(node, materials)
	# Every interior, including the observatory, has its own window and roof clearances.
	if not skin.is_empty():
		hall.set_meta("screen_front", front_map())
		hall.set_meta("screen_over", over_map())
	# The sky and its reflections surround the building and must never enter
	# the wall / roof maps. Only the room itself can limit the owner's screen.
	if skin.get("landscape", false):
		if not add_landscape():
			quit(1)
			return
	hall.get_parent().remove_child(hall)
	var packed := PackedScene.new()
	var err := packed.pack(hall)
	if err == OK:
		err = ResourceSaver.save(packed, destination, ResourceSaver.FLAG_COMPRESS)
	var triangles := 0
	var vertices := 0
	for node in hall.get_children():
		if node is MeshInstance3D:
			for surface in node.mesh.get_surface_count():
				triangles += node.mesh.surface_get_array_index_len(surface) / 3
				vertices += node.mesh.surface_get_array_len(surface)
	print("WORKSHOP PACK ", error_string(err), " ", hall.get_child_count(), " nodes, ", triangles, " triangles, ", vertices, " vertices, ", turned, " turned to the seat")
	hall.free()
	quit(err)

## Build the distant scenery offline. Only moving pieces pay for animation
## attributes. They share a second opaque surface with no texture fetches.
func add_landscape() -> bool:
	var directory: String = get_script().resource_path.get_base_dir().path_join("concepts")
	var kit = load(directory.path_join("room_kit.gd")).new()
	var script := load(directory.path_join(skin.name + ".gd")) as GDScript
	if not script or not script.can_instantiate():
		push_error("Cannot load landscape for " + skin.name)
		return false
	script.new().build_landscape(kit)
	if skin.name in ["captains_cabin","sun_temple","tree_house","scholar_studio","snow_cabin"]:
		# Stars share the existing opaque surface. Store offsets about their
		# centres in colour so the daytime triangles collapse to a point.
		var stars := RandomNumberGenerator.new()
		stars.seed = hash(skin.name)
		kit.layer = 4
		for i in 165:
			var p := Vector3(0,stars.randf_range(.14,.81),-1.).rotated(Vector3.UP,stars.randf_range(-1.84,1.84))*53.
			var radius := stars.randf_range(.044,.109)
			var side := Vector3.RIGHT*radius
			var top := Vector3.UP*radius
			kit.tri_colors(p-side,p+side,p+top,Color(0,.5,radius*8.),Color(1,.5,radius*8.),Color(.5,1,radius*8.))
	if kit.tags.size() * 3 != kit.vertices.size():
		push_error("Missing landscape triangle tags in " + skin.name)
		return false
	var mesh := ArrayMesh.new()
	for moving in [false, true]:
		if not add_outdoor_surface(mesh, kit, moving): return false
	var item := MeshInstance3D.new()
	item.name = "Landscape"
	item.mesh = mesh
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hall.add_child(item)
	item.owner = hall
	return true

func add_outdoor_surface(mesh: ArrayMesh, kit, moving: bool) -> bool:
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var shared := {}
	for tri in kit.tags.size():
		var tag: Vector4 = kit.tags[tri]
		if moving != (tag.x != 0.): continue
		if not moving: tag.y = kit.colors[tri * 3].a
		# Two sides of the same joint can have different pivots or phases.
		if not shared.has(tag): shared[tag] = {}
		var corners: Dictionary = shared[tag]
		for i in range(tri * 3, tri * 3 + 3):
			var v: Vector3 = kit.vertices[i]
			var color: Color = kit.colors[i]
			var key := Vector4(v.x, v.y, v.z, color.to_rgba32() >> 8)
			if not corners.has(key):
				corners[key] = points.size()
				points.append(v)
				colors.append(color)
				if moving:
					uv.append(Vector2(tag.x, tag.y))
					uv2.append(Vector2(tag.z, tag.w))
			indices.append(corners[key])
	if indices.is_empty():
		if moving: return true
		push_error("Empty landscape")
		return false
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var material: Material
	if moving:
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		var animated := ShaderMaterial.new()
		animated.shader = load("res://environments/magic_cottage/motion/%s.gdshader" % skin.name)
		if not animated.shader: return false
		animated.resource_name = "landscape_motion"
		material = animated
	elif not skin.get("master", false) and skin.name != "attic":
		var paint := ShaderMaterial.new()
		paint.resource_name = "vista"
		paint.shader = load("res://environments/magic_cottage/vistas/relief.gdshader")
		var fields := load("res://environments/magic_cottage/vistas/relief.png") as Texture2D
		if not paint.shader or not fields: return false
		paint.set_shader_parameter("fields", fields)
		material = paint
	else:
		var paint := StandardMaterial3D.new()
		paint.resource_name = "landscape"
		paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		paint.vertex_color_use_as_albedo = true
		paint.vertex_color_is_srgb = true
		paint.cull_mode = BaseMaterial3D.CULL_DISABLED
		material = paint
	print(skin.name, " ", material.resource_name, " vertices ", points.size(), " triangles ", indices.size() / 3)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count() - 1, material)
	return true

## How far each patch of the front wall reaches into the room (see film_screen.gd front_depth).
func front_map() -> PackedFloat32Array:
	var depth := PackedFloat32Array()
	depth.resize(Film.FRONT_COLS * Film.FRONT_ROWS)
	depth.fill(Film.FRONT_NONE)
	var opening := -Film.FRONT_LEFT
	for node in hall.get_children():
		if not node is MeshInstance3D: continue
		for s in node.mesh.get_surface_count():
			var arrays: Array = node.mesh.surface_get_arrays(s)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			for t in index.size() / 3:
				var a: Vector3 = node.transform * points[index[t * 3]]
				var b: Vector3 = node.transform * points[index[t * 3 + 1]]
				var c: Vector3 = node.transform * points[index[t * 3 + 2]]
				var lo := a.min(b).min(c)
				var hi := a.max(b).max(c)
				# Only what belongs to the wall: nothing reaching back into the room, and not the floor.
				if hi.z > Film.FRONT_ZONE or lo.z < -5.3 or hi.y < .05: continue
				# Do not clamp a high ceiling into the last row of wall cells.
				if lo.y >= Film.FRONT_ROWS * Film.FRONT_CELL: continue
				# A rolled corner may still fit between the tables despite sharing
				# their 20 cm cells. Keep the true inner edges before rounding.
				if hi.z > Film.WALL_STOP - Film.WALL_GAP:
					opening = minf(opening, maxf(0., maxf(lo.x, -hi.x)))
				for row in range(Film.front_cell(lo.y, Film.FRONT_ROWS, 0.), Film.front_cell(hi.y, Film.FRONT_ROWS, 0.) + 1):
					for col in range(Film.front_cell(lo.x, Film.FRONT_COLS, Film.FRONT_LEFT), Film.front_cell(hi.x, Film.FRONT_COLS, Film.FRONT_LEFT) + 1):
						var at := row * Film.FRONT_COLS + col
						depth[at] = maxf(depth[at], hi.z)
	if skin.get("landscape", false): hall.set_meta("screen_opening", opening)
	return depth

## The underside of whatever hangs over each patch of floor before the seat (see film_screen.gd headroom).
func over_map() -> PackedFloat32Array:
	var height := PackedFloat32Array()
	height.resize(Film.FRONT_COLS * Film.OVER_ROWS)
	height.fill(Film.OVER_NONE)
	for node in hall.get_children():
		if not node is MeshInstance3D or str(node.name) in HELD: continue
		for s in node.mesh.get_surface_count():
			var arrays: Array = node.mesh.surface_get_arrays(s)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			for t in index.size() / 3:
				var a: Vector3 = node.transform * points[index[t * 3]]
				var b: Vector3 = node.transform * points[index[t * 3 + 1]]
				var c: Vector3 = node.transform * points[index[t * 3 + 2]]
				var lo := a.min(b).min(c)
				var hi := a.max(b).max(c)
				# The side a triangle is drawn from, as in face_seat. Only undersides: the top of a tall
				# bookcase is furniture beside the picture, not a roof over it.
				var normal := (c - a).cross(b - a)
				if hi.y < Film.OVER_FROM or normal.length() < 1e-9 or normal.normalized().y > -.2: continue
				# Twice the triangle's area on the floor plan.
				var plan := (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)
				for row in range(Film.over_row(lo.z), Film.over_row(hi.z) + 1):
					for col in range(Film.front_cell(lo.x, Film.FRONT_COLS, Film.FRONT_LEFT), Film.front_cell(hi.x, Film.FRONT_COLS, Film.FRONT_LEFT) + 1):
						var x0 := Film.FRONT_LEFT + col * Film.FRONT_CELL
						var z0 := Film.OVER_BACK + row * Film.OVER_STEP
						var low := Film.OVER_NONE
						# The triangle's own height where it crosses the cell: at the cell's corners and
						# centre that it covers, and at its own corners that lie in the cell.
						for k in 9:
							var x := x0 + Film.FRONT_CELL * .5 * (k % 3)
							var z := z0 + Film.OVER_STEP * .5 * (k / 3)
							var wb := ((x - a.x) * (c.z - a.z) - (z - a.z) * (c.x - a.x)) / plan
							var wc := ((b.x - a.x) * (z - a.z) - (b.z - a.z) * (x - a.x)) / plan
							if wb >= -.02 and wc >= -.02 and wb + wc <= 1.02: low = minf(low, a.y + (b.y - a.y) * wb + (c.y - a.y) * wc)
						for corner in [a, b, c]:
							if corner.x >= x0 and corner.x <= x0 + Film.FRONT_CELL and corner.z >= z0 and corner.z <= z0 + Film.OVER_STEP: low = minf(low, corner.y)
						if low < Film.OVER_FROM: continue
						var at := row * Film.FRONT_COLS + col
						height[at] = minf(height[at], low)
	return height

func seen(from: Vector3, point: Vector3) -> bool:
	var direction := (point - from).normalized()
	var query := PhysicsRayQueryParameters3D.create(from, point - direction * .004)
	query.hit_back_faces = true
	return space.intersect_ray(query).is_empty()

func finish(item: MeshInstance3D, materials: Dictionary) -> int:
	var held := str(item.name) in HELD
	# New handles and lips change the bounding box, not where a hand grasps the
	# original pot or ewer. Match the pivots of all the other packed rooms.
	var pivot := item.position
	if skin.get("master", false):
		if item.name == &"Jug": pivot = Vector3(4.,1.34591,-3.0710878)
		if item.name == &"Planter": pivot = Vector3(4.05,1.3305,-3.64)
	var source := item.mesh as ArrayMesh
	var mesh := ArrayMesh.new()
	var turned := 0
	var eyes: Array[Vector3] = []
	for offset in HEAD:
		eyes.append(item.transform.affine_inverse() * (SEAT + offset))
		if str(item.name) not in ["Shell", "Lead", "MirrorSeal"]:
			eyes.append(item.transform.affine_inverse() * (SEAT + offset + LIFT))
	for s in source.get_surface_count():
		var arrays := source.surface_get_arrays(s)
		if not held:
			turned += face_seat(item, arrays, eyes)
			# The deck retains its normals and second UV set for the baked cone of light.
			if skin.get("landscape", false) and source.surface_get_material(s).resource_name != "sheen" and arrays[Mesh.ARRAY_TEX_UV2] == null:
				arrays = visible_from_seat(item, arrays)
		if pivot != item.position:
			arrays[Mesh.ARRAY_VERTEX] = Transform3D(Basis.IDENTITY,item.position-pivot) * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_name(s, source.surface_get_name(s))
		mesh.surface_set_material(s, room_material(source.surface_get_material(s), held, materials))
	item.position = pivot
	item.mesh = mesh
	return turned

## Reserve geometry for the open view. Fixed, unlit surfaces already use back-face
## culling. Drop triangles facing away from every point of a box around both
## eyes, covering the elevated seat, leaning and the desk inspection cameras.
## Held objects, two-sided glaze and the settle are never processed here.
func visible_from_seat(item: MeshInstance3D, arrays: Array) -> Array:
	const CENTER := Vector3(0, 1.4, -.3)
	const EXTENT := Vector3(2.7, 1.35, 3.)
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var world := item.transform * positions
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var saved := PackedInt32Array()
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	var uv := PackedVector2Array()
	var mapped := PackedInt32Array()
	mapped.resize(positions.size())
	mapped.fill(-1)
	for i in range(0, index.size(), 3):
		var a := world[index[i]]
		var face := (world[index[i+2]] - a).cross(world[index[i+1]] - a)
		if face.dot(CENTER - a) + face.abs().dot(EXTENT) < 0.: continue
		for j in range(i, i + 3):
			var old := index[j]
			if mapped[old] < 0:
				mapped[old] = points.size()
				points.append(positions[old])
				colors.append(arrays[Mesh.ARRAY_COLOR][old])
				if arrays[Mesh.ARRAY_TEX_UV] != null: uv.append(arrays[Mesh.ARRAY_TEX_UV][old])
			saved.append(mapped[old])
	if saved.is_empty(): return arrays
	var result := []
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_INDEX] = saved
	result[Mesh.ARRAY_VERTEX] = points
	result[Mesh.ARRAY_COLOR] = colors
	if not uv.is_empty(): result[Mesh.ARRAY_TEX_UV] = uv
	return result

## Gives each seen back face its own vertices, wound and lit toward the viewer,
## which is how the double-sided material used to draw it.
func face_seat(item: MeshInstance3D, arrays: Array, eyes: Array[Vector3]) -> int:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var to_room := item.transform
	var copies := PackedInt32Array()
	for t in index.size() / 3:
		var a := index[t * 3]; var b := index[t * 3 + 1]; var c := index[t * 3 + 2]
		var centre := (points[a] + points[b] + points[c]) / 3.
		# The side the triangle is drawn from. Smoothed corner normals lean over a rim and used to
		# turn half of its triangles, which left a sawtooth edge seen from anywhere but the seat.
		var face := (points[c] - points[a]).cross(points[b] - points[a])
		var visible := false
		for eye in eyes:
			if face.dot(eye - centre) >= 0.: continue
			for corner in [centre, centre.lerp(points[a], .7), centre.lerp(points[b], .7), centre.lerp(points[c], .7)]:
				if seen(to_room * eye, to_room * Vector3(corner)):
					visible = true
					break
			if visible: break
		if not visible: continue
		var start := points.size() + copies.size()
		copies.append_array([a, c, b])
		index[t * 3] = start; index[t * 3 + 1] = start + 1; index[t * 3 + 2] = start + 2
	for slot in arrays.size():
		var data: Variant = arrays[slot]
		if slot == Mesh.ARRAY_INDEX or data == null or copies.is_empty(): continue
		if slot == Mesh.ARRAY_TANGENT:
			for v in copies: data.append_array([-data[v * 4], -data[v * 4 + 1], -data[v * 4 + 2], data[v * 4 + 3]])
		elif slot == Mesh.ARRAY_NORMAL:
			for v in copies: data.append(-normals[v])
		else:
			for v in copies: data.append(data[v])
		arrays[slot] = data
	arrays[Mesh.ARRAY_INDEX] = index
	return copies.size() / 3

func room_material(material: Material, held: bool, materials: Dictionary) -> Material:
	var base := material as BaseMaterial3D
	if base == null: return material
	var key := base.resource_name + ("/held" if held else "")
	if materials.has(key): return materials[key]
	if base.resource_name == "sheen":
		var sheen := ShaderMaterial.new()
		sheen.shader = SHEEN
		sheen.resource_name = "sheen"
		sheen.set_shader_parameter("lift", LIGHT_LIFT)
		materials[key] = sheen
		return sheen
	var copy := base.duplicate() as BaseMaterial3D
	copy.cull_mode = BaseMaterial3D.CULL_DISABLED if held else BaseMaterial3D.CULL_BACK
	copy.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# The importer turns this on for some materials only; every surface carries baked light now.
	copy.vertex_color_use_as_albedo = true
	var lift := srgb(EMBER_LIFT if copy.resource_name == "ember" else BREW_LIFT if copy.resource_name == "brew" else LIGHT_LIFT)
	copy.albedo_color = Color(copy.albedo_color.r * lift, copy.albedo_color.g * lift, copy.albedo_color.b * lift, copy.albedo_color.a)
	if skin.get("textures", {}).has(copy.resource_name): copy.albedo_texture = skin_texture(skin.textures[copy.resource_name])
	elif TEXTURES.has(copy.resource_name): copy.albedo_texture = load(TEXTURES[copy.resource_name])
	if copy.resource_name == "ember" and skin.has("ember"): copy.emission = Color(skin.ember[0], skin.ember[1], skin.ember[2])
	materials[key] = copy
	return copy

## A skin texture is a project resource, or for a prototype a file beside the exported model.
func skin_texture(path: String) -> Texture2D:
	if path.begins_with("res://"): return load(path)
	var image := Image.load_from_file(OS.get_cmdline_user_args()[0].get_base_dir().path_join(path))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

## Material colours are sRGB; this is the value whose linear brightness is the given gain.
static func srgb(linear: float) -> float:
	return 1.055 * pow(linear, 1. / 2.4) - .055
