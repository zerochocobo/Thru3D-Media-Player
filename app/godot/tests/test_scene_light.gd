extends SceneTree
## Light worked out for rooms that come without any (scene_light.gd, native/unity-scene/scene_light.cpp).
## Needs the desktop tool: tools/Test-SceneImport.ps1 builds it.
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Light := preload("res://scripts/scene_import/scene_light.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const Platform := preload("res://scripts/scene_import/scene_import_platform.gd")
const Unity := preload("res://scripts/scene_import/scene_import_unity.gd")
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
var checks := 0
var failures := 0
var output := ProjectSettings.globalize_path("res://../../build/output/scene-light")
var keep_from := ""
## The tool's last answers, read back: textures cannot be.
var answers: Array[Dictionary] = []
var tool := ""

func _initialize() -> void: _run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error(label)

func _box(parent: Node3D, name: String, middle: Vector3, size: Vector3, material: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = name
	node.mesh = BoxMesh.new()
	node.mesh.size = size
	node.mesh.material = material
	node.position = middle
	parent.add_child(node)
	return node

## A white room of 6 by 3 by 5 metres with a window in one of the long walls and a table; `sealed` leaves the window out.
func _room(name: String, options: Dictionary = {}) -> String:
	var scene := Node3D.new()
	scene.name = name
	var white := StandardMaterial3D.new()
	white.resource_name = "White"
	white.albedo_color = Color(0.9, 0.9, 0.9)
	white.roughness = 0.6
	var wood := StandardMaterial3D.new()
	wood.resource_name = "Wood"
	var picture := Image.create(512, 512, true, Image.FORMAT_RGB8)
	picture.fill(Color(0.5, 0.3, 0.15))
	picture.generate_mipmaps()
	wood.albedo_texture = ImageTexture.create_from_image(picture)
	wood.roughness = 0.2
	_box(scene, "Floor", Vector3(0, -0.1, 0), Vector3(6.4, 0.2, 5.4), wood)
	_box(scene, "Ceiling", Vector3(0, 3.1, 0), Vector3(6.4, 0.2, 5.4), white)
	_box(scene, "Left", Vector3(-3.1, 1.5, 0), Vector3(0.2, 3, 5), white)
	_box(scene, "Right", Vector3(3.1, 1.5, 0), Vector3(0.2, 3, 5), white)
	_box(scene, "Back", Vector3(0, 1.5, -2.6), Vector3(6.4, 3, 0.2), white)
	if options.get("sealed", false): _box(scene, "Front", Vector3(0, 1.5, 2.6), Vector3(6.4, 3, 0.2), white)
	else:
		_box(scene, "Below", Vector3(0, 0.3, 2.6), Vector3(6.4, 0.6, 0.2), white)
		_box(scene, "Above", Vector3(0, 2.8, 2.6), Vector3(6.4, 0.4, 0.2), white)
		_box(scene, "Side", Vector3(-2.4, 1.6, 2.6), Vector3(1.6, 2.0, 0.2), white)
		_box(scene, "OtherSide", Vector3(2.4, 1.6, 2.6), Vector3(1.6, 2.0, 0.2), white)
	var table := _box(scene, "Table", Vector3(-1.8, 0.7, -1.6), Vector3(1.6, 0.1, 1.2), white)
	if options.get("mirrored", false): table.scale.x = -1
	if options.get("lamp", false):
		var lamp := OmniLight3D.new()
		lamp.name = "Lamp"
		lamp.position = Vector3(0, 2, 0)
		scene.add_child(lamp)
	for node in scene.get_children(): node.owner = scene
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var path := output.path_join(name + ".glb")
	_check(document.append_from_scene(scene, state) == OK and document.write_to_filesystem(state, path) == OK, "%s is written" % name)
	scene.free()
	return path

func _open(path: String, options: Dictionary = {}, tier: String = Budget.HIGH) -> Dictionary:
	return Loader.new().load_scene(path, tier, {"restore": false, "use_cache": false, "cache_dir": output.path_join("cache")}.merged(options, true))

func _lit(root: Node) -> Array[ShaderMaterial]:
	var found: Array[ShaderMaterial] = []
	for material in Surface.materials(root): if material.shader.code.contains(Light.SWITCH): found.append(material)
	return found

## Runs the tool the way the plugin does on a headset, and keeps a copy of what it answers.
func _bake(from: String, to: String) -> String:
	var said: Array = []
	if OS.execute(tool, ["light", from, to], said, true) != 0: return "failed: %s" % [said]
	answers.append(Light.read(FileAccess.get_file_as_bytes(to)))
	return ""

## What the shader makes of the cells at a place, as brightness for a surface facing `normal`.
func _soft(answer: Dictionary, at: Vector3, normal: Vector3) -> float:
	var from: Vector4 = answer.values.room_from
	var over: Vector4 = answer.values.room_over
	var images: Array[Image] = answer.cells
	var layers := images.size() / 2
	at += normal * from.w * (absf(normal.x) + absf(normal.y) + absf(normal.z))
	var spot := Vector3i(((at - Vector3(from.x, from.y, from.z)) / from.w).floor()).clamp(Vector3i.ZERO, Vector3i(images[0].get_width() - 1, images[0].get_height() - 1, layers - 1))
	var cell := images[spot.z].get_pixel(spot.x, spot.y)
	var lean := Vector3(cell.r, cell.g, cell.b) * 2.0 - Vector3.ONE
	return cell.a * cell.a * over.w * maxf(1.0 + 2.0 * lean.dot(normal), 0.12)

## Whether the sun gets to a place, by the picture the shader reads.
func _sunny(answer: Dictionary, at: Vector3) -> bool:
	var picture: Image = answer.sun
	var sun: Vector4 = answer.values.sun_to
	var from: Vector3 = at - (answer.values.sun_corner as Vector3)
	var spot := Vector2(from.dot(answer.values.sun_right), from.dot(answer.values.sun_up))
	if spot.x < 0 or spot.y < 0 or spot.x >= 1 or spot.y >= 1: return true
	var texel := picture.get_pixel(int(spot.x * picture.get_width()), int(spot.y * picture.get_height()))
	return (texel.r8 + texel.g8 * 256.0) / 65535.0 >= -from.dot(Vector3(sun.x, sun.y, sun.z)) * sun.w

func _keep(from: String, _to: String) -> String:
	keep_from = from
	return "kept"

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	DirAccess.make_dir_recursive_absolute(output.path_join("cache"))
	for entry in Cache.entries(output.path_join("cache")): Cache.remove(entry.key, output.path_join("cache"))
	Platform.configure()
	tool = Unity.unpacker_executable
	_check(FileAccess.file_exists(tool), "The scene tool is built (tools/Test-SceneImport.ps1)")
	Light.baker = _bake
	var path := _room("room")
	var result := _open(path)
	_check(result.has("root"), "A plain room opens")
	if not result.has("root"): _finish(); return
	var light: Dictionary = result.info.light
	_check(light.has("surfaces") and int(light.surfaces) > 0, "A room without lamps has its light worked out: %s" % light)
	var lit := _lit(result.root)
	_check(lit.size() == Surface.materials(result.root).size(), "Every surface of it is lit so")
	_check(lit.all(func(material: ShaderMaterial) -> bool: return not material.has_meta(Light.NOTE)), "Nothing is left of the notes")
	if not answers.is_empty(): _room_light(answers[0])
	if lit.is_empty(): _finish(); return
	_check(Light.gain("day", 100) == Vector3.ONE and Light.gain("off", 150) == Vector3.ZERO, "Default and disabled room light")
	Light.set_gain(lit, Light.gain("moon", 50))
	_check(lit.all(func(surface: ShaderMaterial) -> bool: return surface.get_shader_parameter("room_gain") == Light.gain("moon", 50)), "Moonlight reaches every lit surface")
	# Vectors that are stored as another type than the shader's come back empty from the cache.
	var kinds := {TYPE_VECTOR3: "vec3", TYPE_VECTOR4: "vec4", TYPE_FLOAT: "float"}
	for name in ["room_from", "room_over", "room_edge", "room_low", "room_high", "room_eye", "room_blur", "sun_to", "sun_colour", "sun_corner", "sun_right", "sun_up"]:
		var kind: String = kinds.get(typeof(lit[0].get_shader_parameter(name)), "?")
		var line := RegEx.create_from_string("uniform (highp )?(\\w+) %s\\b" % name).search(lit[0].shader.code)
		_check(line != null and line.get_string(2) == kind, "%s is given as its shader has it" % name)
	for name in ["room_cells", "sun_reach", "room_mirror"]: _check(lit[0].get_shader_parameter(name) is Texture, "%s is given" % name)
	_check(not result.root.has_meta(Light.ANSWER), "What the tool answered is not kept in memory as well")
	result.root.free()
	_check(not DirAccess.dir_exists_absolute(output.path_join("cache/work")) or DirAccess.get_files_at(output.path_join("cache/work")).is_empty(), "No working files stay behind")

	# From the cache: the same light, without working it out again.
	var fresh := _open(path, {"restore": true, "use_cache": true})
	var again := _open(path, {"restore": true, "use_cache": true})
	_check(again.get("cached", false), "The second time it comes from the cache")
	var before := _lit(fresh.root)
	var after := _lit(again.root)
	_check(before.size() == after.size() and not after.is_empty(), "With its light")
	_check(answers.size() == 2, "Not worked out again")
	if not after.is_empty() and not before.is_empty():
		for name in answers[1].values: _check(after[0].get_shader_parameter(name) == answers[1].values[name], "%s comes back as it was" % name)
		var cells: ImageTexture3D = after[0].get_shader_parameter("room_cells")
		_check(cells != null and cells.get_depth() == answers[1].cells.size() and after[0].get_shader_parameter("room_mirror") is Cubemap, "Cells and reflections come back")
	_check(again.info.light.has("surfaces"), "It is still known to be lit")
	var folder := Cache.light_folder(Cache.key(path, Budget.HIGH), output.path_join("cache"))
	_check(FileAccess.file_exists(folder.path_join("room.t3sl")), "Turning the light can reuse the model description")
	var spawn: Transform3D = fresh.info.layout.spawn
	var directions := {"front": -spawn.basis.z, "back": spawn.basis.z, "left": -spawn.basis.x, "right": spawn.basis.x}
	var sunlit := 0
	var shadowed := 0
	for direction in directions:
		var answer := Light.relight(folder, direction, tool)
		_check(not answer.has("error"), "Bake %s: %s" % [direction, answer.get("error","")])
		if answer.has("error"): continue
		var ray: Vector4 = answer.values.sun_to
		var level := Vector3(ray.x, 0, ray.z).normalized()
		_check(level.dot(directions[direction]) > 0.999 and is_equal_approx(ray.y, sin(deg_to_rad(38.0))), "Light source at %s of the original entry" % direction)
		var hits := 0
		for x in range(-28, 29): for z in range(-23, 24):
			if _sunny(answer, Vector3(x * 0.1, 0.02, z * 0.1)): hits += 1
		if level.z > 0.0: sunlit += hits
		else: shadowed += hits
		_check(not _sunny(answer, Vector3(-1.8, 0.02, -2.4)), "The back corner stays behind the wall from %s" % direction)
	var count := answers.size()
	var repeat := Light.relight(folder, "left", tool)
	_check(not repeat.has("error") and answers.size() == count, "Changing back reuses a completed bake")
	_check(sunlit > 50 and shadowed == 0, "Only the window lets light in (%d lit, %d through walls)" % [sunlit, shadowed])
	_check(Light.relight(folder, "../invalid", tool).has("error") and Light.relight(folder, "auto", tool).has("error"), "Other names never reach the tool")
	fresh.root.free()
	again.root.free()

	var low := _open(path, {}, Budget.LOW)
	var plain := _lit(low.root)
	_check(not plain.is_empty() and not plain[0].shader.code.contains(Light.FINE), "Smaller headsets take the simpler shadows")
	_check((plain[0].get_shader_parameter("sun_reach") as Texture2D).get_width() < 2048, "And a smaller picture of them")
	low.root.free()

	var closed := _open(_room("sealed", {"sealed": true}))
	var inside := _lit(closed.root)
	_check(not inside.is_empty(), "A room without a window is lit too")
	if not inside.is_empty():
		var there := _soft(answers.back(), Vector3(0, 0, 0), Vector3.UP)
		_check(there > 0.25 and there < 1.5, "So that one can see in it: %.2f" % there)
	closed.root.free()

	var mirrored := _open(_room("mirrored", {"mirrored": true}))
	_check(mirrored.info.light.has("surfaces"), "A part mirrored in place does no harm: %s" % mirrored.info.light)
	mirrored.root.free()

	# Whoever has light keeps it, and whatever is no scene gets none.
	var lamps := _open(_room("lamp", {"lamp": true}))
	_check(_lit(lamps.root).is_empty() and not lamps.info.light.has("surfaces"), "A scene with lamps of its own keeps them")
	lamps.root.free()
	var model := _open(path, {"cull": false})
	_check(_lit(model.root).is_empty(), "A model to look at stays in the studio")
	model.root.free()

	# Without the tool, or when it gives up, a scene opens as before.
	Unity.unpacker_executable = ""
	Light.baker = Callable()
	var bare := _open(path)
	_check(bare.has("root") and _lit(bare.root).is_empty() and bare.info.light.is_empty(), "Without the tool it opens in the studio's light")
	_check(Surface.materials(bare.root).all(func(material: ShaderMaterial) -> bool: return not material.has_meta(Light.NOTE)), "And keeps no notes")
	bare.root.free()
	Light.baker = _keep
	var given_up := _open(path)
	_check(given_up.has("root") and _lit(given_up.root).is_empty() and given_up.info.light.get("error") == "kept", "When the tool gives up, too")
	_check(not keep_from.is_empty() and not FileAccess.file_exists(keep_from), "And its working files go")
	given_up.root.free()
	Light.baker = Callable()
	# With nothing set by a plugin, the desktop tool itself is run.
	Unity.unpacker_executable = tool
	var desktop := _open(path)
	_check(not _lit(desktop.root).is_empty(), "The desktop runs the tool by itself")
	desktop.root.free()

	# A file that is no description is turned down, not read past its end.
	for wrong: PackedByteArray in [PackedByteArray(), "T3SL".to_ascii_buffer(), PackedByteArray([0x54, 0x33, 0x53, 0x4c, 1, 0, 0, 0, 255, 255, 255, 255])]:
		var bad := output.path_join("bad.t3sl")
		var file := FileAccess.open(bad, FileAccess.WRITE)
		file.store_buffer(wrong)
		file.close()
		var said: Array = []
		_check(OS.execute(tool, ["light", bad, output.path_join("bad.t3sd")], said, true) == 1, "%d wrong bytes are turned down" % wrong.size())

	# Small pictures are copies: the texture itself keeps its size.
	var large := Image.create(1024, 1024, true, Image.FORMAT_RGBA8)
	var texture := ImageTexture.create_from_image(large)
	var small := Light._small(texture, 128)
	_check(small.get_size() == Vector2i(128, 128) and small.get_data().size() == 128 * 128 * 4 and texture.get_image().get_size() == Vector2i(1024, 1024), "Pictures are read from a copy")

	var sky := Light.day()
	_check(sky.sky_material is ShaderMaterial and (sky.sky_material as ShaderMaterial).get_shader_parameter("tint") == Vector3.ONE and Light.day_backdrop().get_shader_parameter("tint") == Vector3.ONE, "The day outside can be dimmed")
	_finish()

func _room_light(answer: Dictionary) -> void:
	_check(not answer.has("error"), "The tool's answer can be read")
	if answer.has("error"): return
	var values: Dictionary = answer.values
	_check(values.room_from.w <= 0.2, "A small room gets small cells: %.2f m" % values.room_from.w)
	var open := _soft(answer, Vector3(0, 0, 1.2), Vector3.UP)
	var under := _soft(answer, Vector3(-1.8, 0, -1.6), Vector3.UP)
	var middle := _soft(answer, Vector3(0, 1.5, -2.5), Vector3.BACK)
	_check(open > under * 1.25, "It is darker under the table than by the window: %.2f, %.2f" % [under, open])
	_check(middle > 0.2 and middle < 1.6, "The wall across from the window is neither black nor blown out: %.2f" % middle)
	var sun: Vector4 = values.sun_to
	_check(absf(Vector3(sun.x, sun.y, sun.z).length() - 1.0) < 0.001 and sun.y > 0.3 and sun.z > 0.0, "The sun stands high enough, on the side of the window")
	var sunny := 0
	for x in range(-28, 29): for z in range(-23, 24): if _sunny(answer, Vector3(x * 0.1, 0.02, z * 0.1)): sunny += 1
	var share := sunny / float(57 * 47)
	_check(share > 0.02 and share < 0.6, "It throws the window onto the floor: %.2f of it" % share)
	_check(float(answer.report.sun_seen) > 0.0, "Where it is seen from the entry")
	_check(not _sunny(answer, Vector3(-1.8, 0.02, -2.4)), "It does not get through the walls")
	var bright := 0.0
	var dark := 10.0
	for face: Image in answer.mirror:
		for x in range(0, face.get_width(), 4): for y in range(0, face.get_height(), 4):
			var value := face.get_pixel(x, y).get_luminance()
			bright = maxf(bright, value)
			dark = minf(dark, value)
	_check(bright > 1.5 and dark < 0.5 and dark >= 0.0, "Polished things show the window, and the dark corners: %.2f to %.2f" % [dark, bright])

func _finish() -> void:
	Unity.unpacker_executable = ""
	Light.baker = Callable()
	print("Scene light: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
