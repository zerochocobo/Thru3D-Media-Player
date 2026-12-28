extends SceneTree
## What makes a scene from the web fit to stand in: thinned and joined instead of cut
## (scene_import_fit.gd), brought to metres (scene_import_units.gd), entered on its floor
## (scene_import_layout.gd), and the same the second time (scene_import_cache.gd). Scenes are built here.
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Audit := preload("res://scripts/scene_import/scene_import_audit.gd")
const Fit := preload("res://scripts/scene_import/scene_import_fit.gd")
const Data := preload("res://scripts/scene_import/scene_mesh_data.gd")
const Units := preload("res://scripts/scene_import/scene_import_units.gd")
const Layout := preload("res://scripts/scene_import/scene_import_layout.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const Library := preload("res://scripts/scene_import/scene_import_library.gd")
const Props := preload("res://scripts/scene_import/scene_props_library.gd")
var checks := 0
var failures := 0
var output := ProjectSettings.globalize_path("res://../../build/output/scene-fit")

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error(label)

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	_joining()
	_thinning()
	_units()
	_entering()
	_twice()
	_library()
	print("Scene fit: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

# ---------------------------------------------------------------------------- building

func _paint(colour: Color) -> StandardMaterial3D:
	var made := StandardMaterial3D.new()
	made.albedo_color = colour
	made.roughness = 0.6
	if colour.a < 1.0: made.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return made

## As an imported mesh is; the engine's own shapes are not looked into.
func _solid(shape: PrimitiveMesh, material: Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shape.get_mesh_arrays())
	mesh.surface_set_material(0, material)
	return mesh

func _box(size: Vector3, at: Vector3, material: Material, split: int = 0) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.subdivide_width = split
	mesh.subdivide_height = split
	mesh.subdivide_depth = split
	var node := MeshInstance3D.new()
	node.mesh = _solid(mesh, material)
	node.position = at
	return node

## Floor, four walls, a ceiling and some furniture, `unit` numbers to the metre. `inverted` turns the floor over.
func _room(size: Vector3, unit: float = 1.0, furnished: bool = true, inverted: bool = false) -> Node3D:
	var room := Node3D.new()
	var plaster := _paint(Color(0.8, 0.78, 0.7))
	var wood := _paint(Color(0.5, 0.3, 0.2))
	var boards := PlaneMesh.new()
	boards.size = Vector2(size.x, size.z)
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = _solid(boards, wood)
	if inverted: ground.rotation.x = PI
	room.add_child(ground)
	room.add_child(_box(Vector3(size.x, 0.1, size.z), Vector3(0, size.y + 0.05, 0), plaster))
	for side in [-1.0, 1.0]:
		room.add_child(_box(Vector3(0.1, size.y, size.z), Vector3(side * size.x * 0.5, size.y * 0.5, 0), plaster))
		room.add_child(_box(Vector3(size.x, size.y, 0.1), Vector3(0, size.y * 0.5, side * size.z * 0.5), plaster))
	if furnished:
		for index in 4:
			var corner := Vector3(size.x * (-0.3 + 0.6 * (index % 2)), 0, size.z * (-0.3 + 0.6 * (index / 2)))
			var high := 0.45 + 0.3 * index
			room.add_child(_box(Vector3(size.x * 0.15, high, size.z * 0.15), corner + Vector3.UP * high * 0.5, wood))
	var around := Node3D.new()
	for node in room.get_children():
		room.remove_child(node)
		around.add_child(node)
	room.add_child(around)
	around.scale = Vector3.ONE * unit
	return room

func _own(node: Node, scene: Node) -> void:
	for child in node.get_children():
		child.owner = scene
		_own(child, scene)

func _export(scene: Node3D, name: String) -> String:
	var path := output.path_join(name + ".glb")
	_own(scene, scene)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	_check(document.append_from_scene(scene, state) == OK and document.write_to_filesystem(state, path) == OK, "%s is written" % name)
	scene.free()
	return path

func _load(path: String, more: Dictionary = {}) -> Dictionary:
	var options := {"use_cache": false}
	options.merge(more, true)
	var result: Dictionary = Loader.new().load_scene(path, Budget.HIGH, options)
	_check(result.has("root"), "%s opens (%s)" % [path.get_file(), result.get("error", "")])
	return result

func _tight(triangles: int, batches: int) -> Dictionary:
	var limits: Dictionary = Budget.limits(Budget.HIGH).duplicate()
	limits.triangles = triangles
	limits.batches = batches
	return {"limits": limits}

## Everything that is drawn, in the scene's space: corners, normals and the colour of each triangle's first corner.
func _drawn(root: Node3D) -> Dictionary:
	var area := {}
	var agree := 0
	var triangles := 0
	var bounds := AABB()
	for item in Audit.drawables(root):
		var to_scene := Audit.to_root(item.node, root)
		for surface in item.mesh.get_surface_count():
			var from: Array = item.mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = from[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = from[Mesh.ARRAY_NORMAL]
			var order: PackedInt32Array = from[Mesh.ARRAY_INDEX]
			var material := item.node.get_active_material(surface) as ShaderMaterial
			var colour: Vector4 = material.get_shader_parameter("albedo_color")
			var name := Color(colour.x, colour.y, colour.z).to_html(false)
			for at in range(0, order.size(), 3):
				var a := to_scene * points[order[at]]
				var b := to_scene * points[order[at + 1]]
				var c := to_scene * points[order[at + 2]]
				var facing := (c - a).cross(b - a)
				if to_scene.basis.determinant() < 0.0: facing = -facing
				area[name] = area.get(name, 0.0) + facing.length() * 0.5
				if facing.dot(to_scene.basis.inverse().transposed() * normals[order[at]]) > 0.0: agree += 1
				triangles += 1
				bounds = AABB(a, Vector3.ZERO) if triangles == 1 else bounds.expand(a)
				bounds = bounds.expand(b).expand(c)
	return {"area": area, "agree": agree, "triangles": triangles, "bounds": bounds}

func _same(before: Dictionary, after: Dictionary, slack: float) -> bool:
	if before.area.keys().size() != after.area.keys().size(): return false
	for name in before.area:
		if absf(float(after.area.get(name, 0.0)) - float(before.area[name])) > float(before.area[name]) * slack: return false
	return before.bounds.position.distance_to(after.bounds.position) < 0.02 and before.bounds.end.distance_to(after.bounds.end) < 0.02

# ---------------------------------------------------------------------------- checks

func _joining() -> void:
	# Three hundred objects of three materials, some mirrored, some see-through.
	var scene := Node3D.new()
	var paints := [_paint(Color(0.8, 0.2, 0.2)), _paint(Color(0.2, 0.7, 0.3)), _paint(Color(0.3, 0.3, 0.9, 0.4))]
	for index in 300:
		var node := _box(Vector3(0.4, 0.3, 0.2), Vector3(index % 20, index / 20 % 3, index / 60 * 2.0), paints[2 if index % 50 == 0 else index % 2])
		node.name = "Thing%d" % index
		node.rotation = Vector3(0.1, 0.02 * index, 0)
		if index % 7 == 0: node.scale = Vector3(-1, 1, 1.5)
		scene.add_child(node)
	var path := _export(scene, "many")
	var apart := _load(path, _tight(800000, 1000))
	var joined := _load(path, _tight(800000, 40))
	if apart.has("root") and joined.has("root"):
		var before := _drawn(apart.root)
		var after := _drawn(joined.root)
		_check(apart.info.stats.batches == 300 and joined.info.stats.batches <= 40, "Objects that look alike are drawn together (%d draws)" % joined.info.stats.batches)
		_check(joined.info.actions.meshes_culled == 0 and joined.info.over_budget.is_empty() and after.triangles == before.triangles, "and not one of them is left out (%d of %d triangles)" % [after.triangles, before.triangles])
		_check(_same(before, after, 0.001), "each where it stood, in its own colour (%s, %s)" % [before.area, after.area])
		_check(before.agree == before.triangles and after.agree == after.triangles, "and right side out, the mirrored ones too (%d, %d of %d)" % [before.agree, after.agree, after.triangles])
		var clear := Audit.drawables(joined.root).filter(func(item: Dictionary) -> bool: return (item.node.get_active_material(0) as ShaderMaterial).shader.code.contains("ALPHA ="))
		_check(clear.size() == 6, "What can be seen through stays apart while there is room (%d)" % clear.size())
		_check(Audit.drawables(joined.root).all(func(item: Dictionary) -> bool: return not item.mesh.has_meta(Data.HELD)), "Nothing of the import stays on the meshes")
		apart.root.free()
		joined.root.free()

	# Texture places, colours at the corners and tangents go along; markers stay where they can be found.
	var held := Node3D.new()
	var picture := Image.create(16, 16, false, Image.FORMAT_RGB8)
	picture.fill(Color.WHITE)
	var bumpy := _paint(Color(0.9, 0.9, 0.9))
	bumpy.albedo_texture = ImageTexture.create_from_image(picture)
	bumpy.normal_enabled = true
	picture.fill(Color(0.5, 0.5, 1.0))
	bumpy.normal_texture = ImageTexture.create_from_image(picture)
	for index in 12: held.add_child(_box(Vector3.ONE, Vector3(index * 2, 0, 0), bumpy))
	var sheet := held.get_child(3) as MeshInstance3D
	sheet.name = "thru3d_floor"
	var textured := _load(_export(held, "textured"), _tight(800000, 4))
	if textured.has("root"):
		var parts := Audit.drawables(textured.root)
		_check(textured.root.find_child("thru3d_floor*", true, false) != null and parts.size() <= 4, "Marked floors are not taken away (%d draws)" % parts.size())
		for item in parts:
			var from: Array = item.mesh.surface_get_arrays(0)
			var count: int = from[Mesh.ARRAY_VERTEX].size()
			var uvs: PackedVector2Array = from[Mesh.ARRAY_TEX_UV]
			_check(uvs.size() == count and uvs[0] != uvs[1] and from[Mesh.ARRAY_TANGENT] != null and from[Mesh.ARRAY_TANGENT].size() == count * 4, "Pictures and bumps keep their places")
		textured.root.free()

	var uneven := PackedColorArray([Color.RED])
	Fit._add(uneven, null, 2, Color.WHITE)
	Fit._add(uneven, PackedColorArray([Color.BLUE]), 1, Color.WHITE)
	_check(uneven == PackedColorArray([Color.RED, Color.WHITE, Color.WHITE, Color.BLUE]), "Meshes without colours are white among the others")

func _thinning() -> void:
	var scene := Node3D.new()
	var clay := _paint(Color(0.7, 0.5, 0.4))
	for index in 6:
		var ball := SphereMesh.new()
		ball.radius = 1.0
		ball.height = 2.0
		ball.radial_segments = 96
		ball.rings = 60
		var node := MeshInstance3D.new()
		node.name = "Ball%d" % index
		node.mesh = _solid(ball, clay)
		node.position = Vector3(0, 1, -4.0 - index * 8.0)
		scene.add_child(node)
	scene.add_child(_box(Vector3(20, 0.2, 60), Vector3(0, -0.1, -24), _paint(Color(0.4, 0.4, 0.45))))
	var spawn := Node3D.new()
	spawn.name = "thru3d_spawn"
	scene.add_child(spawn)
	var path := _export(scene, "dense")
	var whole := _load(path)
	var thinned := _load(path, _tight(20000, 200))
	if not whole.has("root") or not thinned.has("root"): return
	var before := _drawn(whole.root)
	var after := _drawn(thinned.root)
	_check(before.triangles > 60000 and after.triangles <= 20000 and after.triangles == int(thinned.info.stats.triangles), "Dense meshes are thinned to the limit (%d of %d)" % [after.triangles, before.triangles])
	_check(thinned.info.actions.meshes_culled == 0 and int(thinned.info.actions.triangles_thinned) == before.triangles - after.triangles and thinned.info.stats.meshes == 7, "with every object still there")
	_check(_same(before, after, 0.02), "and still the shape it was (%s, %s)" % [before.area, after.area])
	var near: Mesh = thinned.root.find_child("Ball0", true, false).mesh
	var far: Mesh = thinned.root.find_child("Ball5", true, false).mesh
	_check(near.surface_get_array_index_len(0) > far.surface_get_array_index_len(0), "What is far gives way before what is near (%d, %d)" % [near.surface_get_array_index_len(0), far.surface_get_array_index_len(0)])
	whole.root.free()
	thinned.root.free()

func _guess(scene: Node3D) -> float:
	var unit := Units.guess(scene, Audit.drawables(scene))
	scene.free()
	return unit

func _units() -> void:
	var size := Vector3(6, 2.8, 5)
	_check(_guess(_room(size)) == 1.0, "A room in metres stays as it is")
	_check(_guess(_room(size, 100.0)) == 0.01, "Centimetres are told")
	_check(_guess(_room(size, 1.0 / 0.0254)) == 0.0254, "and inches")
	_check(_guess(_room(size, 1000.0)) == 0.001, "and millimetres")
	_check(_guess(_room(size, 0.01)) == 100.0, "and a room the size of a matchbox")
	var odd := _guess(_room(size, 10.0))
	_check(absf(odd - 0.1) < 0.02, "A room to no known scale gets the height of a room (%s)" % odd)
	_check(_guess(_room(Vector3(40, 14, 60))) == 1.0, "A great hall with chairs in it stays great")
	_check(_guess(_room(Vector3(1.8, 2.3, 1.6), 1.0, false)) == 1.0, "A lift is as small as it is")
	var statue := Node3D.new()
	statue.add_child(_box(Vector3(0.3, 0.6, 0.3), Vector3(0, 0.3, 0), _paint(Color.GRAY)))
	_check(_guess(statue) == 1.0, "A small thing is not a small room")
	var figure := Node3D.new()
	for part in [[Vector3(0.3, 0.9, 0.3), 0.45], [Vector3(0.6, 0.1, 0.3), 1.5], [Vector3(0.3, 0.4, 0.3), 1.8]]: figure.add_child(_box(part[0], Vector3(0, part[1], 0), _paint(Color.GRAY)))
	_check(_guess(figure) == 1.0, "nor is a figure as tall as a person")
	var globe := SphereMesh.new()
	globe.radius = 100.0
	globe.height = 200.0
	var sky := Node3D.new()
	var dome := MeshInstance3D.new()
	dome.mesh = _solid(globe, _paint(Color.WHITE))
	sky.add_child(dome)
	_check(_guess(sky) == 1.0, "A sphere to look around in stays as wide as it is")
	var field := Node3D.new()
	field.add_child(_box(Vector3(300, 0.5, 300), Vector3.ZERO, _paint(Color.GREEN)))
	field.add_child(_box(Vector3(4, 7, 4), Vector3(20, 3.5, 0), _paint(Color.GRAY)))
	_check(_guess(field) == 1.0, "Open country stays as wide as it is")

	var lit := _room(size, 100.0)
	var lamp := OmniLight3D.new()
	lamp.position = Vector3(0, 200, 0)
	lamp.omni_range = 500.0
	lamp.light_energy = 3.0
	lit.add_child(lamp)
	var opened := _load(_export(lit, "centimetres"))
	if opened.has("root"):
		var bounds: AABB = opened.info.stats.bounds
		_check(is_equal_approx(opened.info.unit, 0.01) and absf(bounds.size.x - 6.1) < 0.05 and absf(bounds.size.y - 2.9) < 0.05, "A scene opens in metres (%s)" % bounds)
		_check((opened.root as Node3D).transform.is_equal_approx(Transform3D.IDENTITY) and not opened.root is VisualInstance3D, "and its root carries none of it")
		var kept: Array = opened.root.find_children("*", "OmniLight3D", true, false)
		_check(kept.size() == 1 and absf(Audit.to_root(kept[0], opened.root).origin.y - 2.0) < 0.01, "Its lamp hangs where it did")
		_check((opened.info.layout.spawn as Transform3D).origin.y < 0.05 and opened.info.layout.source == "fallback", "The viewer stands on its floor")
		opened.root.free()
	var thing := _load(output.path_join("centimetres.glb"), {"cull": false})
	if thing.has("root"):
		_check(thing.info.unit == 1.0 and (thing.info.stats.bounds as AABB).size.x > 600.0, "As a thing to put somewhere it is left as it is")
		thing.root.free()
	var ours := _load(output.path_join("centimetres.glb"), {"unit": 1.0})
	if ours.has("root"):
		_check(ours.info.unit == 1.0, "and so is a scene whose size was seen to")
		ours.root.free()
	# In a room everyone has the scene as large as its host has it, whatever was kept from before.
	for entry in Cache.entries("user://test_scene_fit_known"): Cache.remove(entry.key, "user://test_scene_fit_known")
	for step in [[{}, 0.01, false], [{"unit": 0.01}, 0.01, true], [{"unit": 1.0}, 1.0, false], [{"unit": 1.0}, 1.0, true], [{}, 0.01, false], [{}, 0.01, true]]:
		var again := _load(output.path_join("centimetres.glb"), {"use_cache": true, "cache_dir": "user://test_scene_fit_known"}.merged(step[0]))
		if again.has("root"):
			_check(is_equal_approx(again.info.unit, step[1]) and again.get("cached", false) == step[2], "A told size is kept to (%s, %s, %s)" % [step, again.info.unit, again.get("cached", false)])
			again.root.free()

func _entering() -> void:
	var turned := _room(Vector3(5, 2.8, 5), 1.0, true, true)
	var items := Audit.drawables(turned)
	var place := Layout.resolve(turned, Audit.audit(turned).bounds)
	_check(place.source == "fallback" and absf((place.spawn as Transform3D).origin.y) < 0.05 and items.size() == 10, "A floor built face down is stood on, not the roof over it (%s, %s)" % [place.source, place.spawn.origin])
	turned.free()
	var corridor := _room(Vector3(1.4, 2.6, 8), 1.0, false)
	place = Layout.resolve(corridor, Audit.audit(corridor).bounds)
	_check(place.source == "fallback" and absf((place.spawn as Transform3D).origin.y) < 0.05, "A corridor is a place to stand in (%s, %s)" % [place.source, place.spawn.origin])
	corridor.free()
	var plinth := Node3D.new()
	plinth.add_child(_box(Vector3(1.4, 0.5, 1.4), Vector3(0, 0.25, 0), _paint(Color.GRAY)))
	_check(Layout.resolve(plinth, Audit.audit(plinth).bounds).source == "outside", "A plinth in the open is not")
	plinth.free()

func _twice() -> void:
	# A plain colour, a drawn line, and the same scene out of the cache.
	var scene := Node3D.new()
	scene.add_child(_box(Vector3(4, 0.2, 4), Vector3.ZERO, _paint(Color(0.1, 0.2, 0.6))))
	var points := PackedVector3Array([Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 2, 0), Vector3(0, 2, 0)])
	var line := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 1, 2, 2, 3])
	line.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	line.surface_set_material(0, _paint(Color.BLACK))
	var drawn := MeshInstance3D.new()
	drawn.name = "Outline"
	drawn.mesh = line
	scene.add_child(drawn)
	var path := _export(scene, "twice")
	var store := output.path_join("cache")
	DirAccess.make_dir_recursive_absolute(store)
	for known in Cache.entries(store): Cache.remove(known.key, store)
	for time in 2:
		var result := _load(path, {"use_cache": true, "cache_dir": store})
		if not result.has("root"): return
		_check(result.get("cached", false) == (time == 1), "The second time it comes from the cache")
		var colours := {}
		for item in Audit.drawables(result.root):
			var material := item.node.get_active_material(0) as ShaderMaterial
			colours[item.node.name] = [material.get_shader_parameter("albedo_color"), str(material.get_meta(Surface.KIND, ""))]
		_check(colours.size() == 2, "Both parts are there")
		for name in colours:
			var colour: Variant = colours[name][0]
			if name == &"Outline": _check(colour is Vector4 and colour.x < 0.01 and colours[name][1] == Surface.UNLIT, "Drawn lines keep their black and take no light (%s)" % [colours[name]])
			else: _check(colour is Vector4 and absf(colour.z - 0.6) < 0.02 and colour.x < 0.2, "Plain colours are kept (%s)" % [colour])
		result.root.free()

func _library() -> void:
	var shelf := Library.new()
	shelf.directory = output.path_join("shelf")
	DirAccess.make_dir_recursive_absolute(shelf.directory.path_join("sources"))
	for id in ["aa11", "bb22", "cc33"]:
		var file := FileAccess.open(shelf.directory.path_join("sources/%s.glb" % id), FileAccess.WRITE)
		file.store_8(0)
		file.close()
	var row := func(id: String, more: Dictionary) -> Dictionary:
		return {"title": id, "name": id + ".glb", "file": id + ".glb", "bytes": 1, "added": 1, "summary": {}}.merged(more)
	# As a version before the wider row wrote it.
	var old := FileAccess.open(shelf.directory.path_join("library.json"), FileAccess.WRITE)
	old.store_string(JSON.stringify({"version": 1, "entries": {
		"aa11": row.call("aa11", {"size": 0.04, "size_stop": 0, "entry": [100, 0, -200, 0.5, 0], "screen": [100, 50, -500, 0, 0, 0, 1]}),
		"bb22": row.call("bb22", {"size": 0.025, "size_stop": 0}),
		"cc33": row.call("cc33", {"size": 5.0, "size_stop": 6})}}))
	old.close()
	shelf.load_catalog()
	_check(shelf.entries.size() == 3 and shelf.size_stop("cc33") == 7 and is_equal_approx(shelf.SIZE_STOPS[7], 5.0) and is_equal_approx(shelf.size("cc33"), 5.0), "Sizes set before the row grew stay on their stops")
	var stood: Vector3 = (shelf.entry("aa11") as Transform3D).origin * shelf.size("aa11")
	_check(is_equal_approx(shelf.take_unit("aa11", 0.01), 0.01), "A scene turns out to be in centimetres")
	_check(((shelf.entry("aa11") as Transform3D).origin * shelf.size("aa11")).is_equal_approx(stood) and is_equal_approx(shelf.size("aa11"), 4.0), "It looks as large as it was set, seen from the same place (%s)" % shelf.size("aa11"))
	_check(is_equal_approx(float(shelf.entries["aa11"].screen[2]), -5.0) and is_equal_approx(float(shelf.entries["aa11"].screen[6]), 1.0), "and its screen stands where it stood")
	_check(is_equal_approx(shelf.take_unit("aa11", 0.01), 1.0), "That happens once")
	shelf.take_unit("bb22", 0.0254)
	_check(is_equal_approx(shelf.size("bb22"), 1.0), "Where the row had come to its end the scene is shown at its real size")
	shelf.entries.clear()
	shelf.load_catalog()
	_check(is_equal_approx(shelf.take_unit("aa11", 0.01), 1.0) and is_equal_approx(shelf.size("aa11"), 4.0), "and is remembered")
	shelf.free()

	var things := Props.new()
	things.directory = output.path_join("things")
	DirAccess.make_dir_recursive_absolute(things.directory)
	things.places["scene:aa11"] = [{"item": "x", "at": [100, 0, 50, 0, 0, 0, 1, 20]}]
	things.rescale_place("scene:aa11", 0.01)
	var at: Array = things.places["scene:aa11"][0].at
	_check(is_equal_approx(at[0], 1.0) and is_equal_approx(at[2], 0.5) and is_equal_approx(at[6], 1.0) and is_equal_approx(at[7], 0.2), "What was put into the scene stays in its place (%s)" % [at])
	things.free()
