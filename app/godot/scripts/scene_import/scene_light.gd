extends RefCounted
## Light for imported scenes. A model file has shapes and colours; the sun through the windows, the dark
## under a table and what a polished floor mirrors were added by the site it was shown on, and stay
## there. Without them a white room is one flat white. So once, while a scene is read, a native tool
## (native/unity-scene/scene_light.cpp) works out how light would fall in it, and its surfaces keep the
## result: soft light in a coarse block of cells, how far the sun gets, and a picture of the room for
## glossy things to mirror. Nothing is computed while the scene is shown, and there are no lamps to draw.
const Audit := preload("res://scripts/scene_import/scene_import_audit.gd")
const Data := preload("res://scripts/scene_import/scene_mesh_data.gd")
## On a material, until the light is worked out: its look as the tool wants it (see `note`).
const NOTE := &"scene_light"
## On a scene, until it is shown: what the tool answered. Kept with the scene, since a graphics driver does
## not give back every kind of texture made of it.
const ANSWER := &"scene_light_answer"
const MAGIC := 0x4C533354
const VERSION := 1
## Request v2 carries a bearing after the version. The answer still has format 1.
const REQUEST_VERSION := 2
const BEARINGS := ["auto", "front", "back", "left", "right"]
const ORIGINAL := &"scene_light_original"
## What scene_surface.gd leaves out of a shader until its light is there.
const SWITCH := "#define ROOM_LIT"
const FINE := "#define ROOM_LIT_FINELY"
const GLOW_OF_PICTURES := 0.6

## On Android the plugin's `scene_light(description, output)`: empty when it worked, or a short reason.
static var baker: Callable

static func available(tool: String) -> bool:
	return not baker.is_null() or (not tool.is_empty() and FileAccess.file_exists(tool))

# ------------------------------------------------------------------------------------- what is described

## Keeps what a scene's materials look like while their pictures can still be read.
static func note(items: Array[Dictionary], recipe_key: StringName) -> void:
	var materials := Audit.materials(items).filter(func(material: Material) -> bool: return material is BaseMaterial3D and material.has_meta(recipe_key))
	var used := {}
	for material: BaseMaterial3D in materials:
		for texture in [material.albedo_texture, material.emission_texture]: if texture != null: used[texture] = true
	var edge := 256 if used.size() <= 24 else 128 if used.size() <= 96 else 64
	var small := {}
	for texture: Texture2D in used: small[texture] = _small(texture, edge)
	for material: BaseMaterial3D in materials:
		var recipe: Dictionary = material.get_meta(recipe_key)
		var glow := material.emission.srgb_to_linear() * material.emission_energy_multiplier if material.emission_enabled else Color.BLACK
		var glowing: Image = small.get(material.emission_texture) if material.emission_enabled else null
		var shines: bool = recipe.kind != "lit"
		# A picture that brings its own light lights the room a little, as a lit poster does.
		if shines:
			var tint := material.albedo_color.srgb_to_linear()
			glow = tint * GLOW_OF_PICTURES
			glowing = small.get(material.albedo_texture)
		var move: Array = recipe.moves.get("albedo", [])
		if recipe.sets.is_empty() and (material.uv1_scale != Vector3.ONE or material.uv1_offset != Vector3.ZERO):
			move = [Vector2(material.uv1_scale.x, 0), Vector2(0, material.uv1_scale.y), Vector2(material.uv1_offset.x, material.uv1_offset.y)]
		if glowing != null and not shines and recipe.sets.get("glow", 0) != recipe.sets.get("albedo", recipe.sets.get("glow", 0)):
			# Laid out by another set of coordinates than the one that is passed on: its average has to do.
			var mean := _average(glowing)
			glow = Color(glow.r * mean.r, glow.g * mean.g, glow.b * mean.b)
			glowing = null
		var mode := 0
		if material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR: mode = 2
		elif recipe.see_through > 0.3 or material.blend_mode == BaseMaterial3D.BLEND_MODE_ADD: mode = 3
		elif material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED: mode = 1
		if material.cull_mode == BaseMaterial3D.CULL_DISABLED: mode |= 8
		material.set_meta(NOTE, {"paint": material.albedo_color, "glow": Vector3(glow.r, glow.g, glow.b), "mode": mode,
			"cutoff": material.alpha_scissor_threshold, "picture": small.get(material.albedo_texture), "glow_picture": glowing, "move": move})

static func _small(texture: Texture2D, edge: int) -> Image:
	var image := texture.get_image()
	if image == null or image.is_empty(): return null
	# Without a display the engine hands out the texture's own image instead of a copy.
	if DisplayServer.get_name() == "headless": image = image.duplicate()
	if image.is_compressed() and image.decompress() != OK: return null
	image.clear_mipmaps()
	while maxi(image.get_width(), image.get_height()) >= edge * 2 and mini(image.get_width(), image.get_height()) > 1: image.shrink_x2()
	if maxi(image.get_width(), image.get_height()) > edge:
		var scale := float(edge) / maxi(image.get_width(), image.get_height())
		image.resize(maxi(int(image.get_width() * scale), 1), maxi(int(image.get_height() * scale), 1), Image.INTERPOLATE_BILINEAR)
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	return image

static func _average(image: Image) -> Color:
	var one := image.duplicate() as Image
	one.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
	return one.get_pixel(0, 0).srgb_to_linear()

## Writes the scene down for the tool. False when there is nothing in it to light.
static func _describe(path: String, root: Node3D, layout: Dictionary, core: AABB, detail: Dictionary) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return false
	var spawn: Transform3D = layout.spawn
	file.store_32(MAGIC)
	file.store_32(REQUEST_VERSION)
	file.store_32(0) # Automatic
	_store(file, spawn.origin + spawn.basis.y.normalized() * float(detail.eye))
	_store(file, -spawn.basis.z.normalized())
	_store(file, core.position)
	_store(file, core.end)
	for name in ["cells", "rays", "sun", "mirror"]: file.store_32(int(detail[name]))
	var pictures := {}
	var materials := {}
	var pieces: Array[Dictionary] = []
	for item in Audit.drawables(root):
		if not item.node is MeshInstance3D or not item.mesh is ArrayMesh: continue
		for surface in item.mesh.get_surface_count():
			var material: Material = item.node.get_active_material(surface)
			if material == null or not material.has_meta(NOTE) or item.mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES: continue
			var note: Dictionary = material.get_meta(NOTE)
			for name in ["picture", "glow_picture"]:
				if note[name] != null and not pictures.has(note[name]): pictures[note[name]] = pictures.size()
			if not materials.has(material): materials[material] = materials.size()
			pieces.append({"item": item, "surface": surface, "material": materials[material]})
	if pieces.is_empty(): return false
	file.store_32(pictures.size())
	for picture: Image in pictures:
		file.store_32(picture.get_width())
		file.store_32(picture.get_height())
		file.store_buffer(picture.get_data())
	file.store_32(materials.size())
	for material: Material in materials:
		var note: Dictionary = material.get_meta(NOTE)
		var paint: Color = note.paint
		_store(file, Vector3(paint.r, paint.g, paint.b))
		file.store_float(paint.a)
		_store(file, note.glow)
		file.store_32(note.mode)
		file.store_float(note.cutoff)
		file.store_32(pictures.get(note.picture, -1))
		file.store_32(pictures.get(note.glow_picture, -1))
		var move: Array = note.move if not note.move.is_empty() else [Vector2(1, 0), Vector2(0, 1), Vector2.ZERO]
		for part: Vector2 in move:
			file.store_float(part.x)
			file.store_float(part.y)
	file.store_32(pieces.size())
	for piece in pieces:
		var arrays := Data.arrays(piece.item.mesh, piece.surface)
		var place := Audit.to_root(piece.item.node, root)
		var points: PackedVector3Array = place * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if place.basis.determinant() < 0:
			# Mirrored in place: read backwards, the corners go round the way they are drawn.
			if corners.is_empty(): corners = PackedInt32Array(range(points.size() - points.size() % 3))
			corners.reverse()
		var material: ShaderMaterial = piece.item.node.get_active_material(piece.surface) as ShaderMaterial
		var coloured: bool = colours.size() == points.size() and material != null and material.shader.code.contains("COLOR")
		file.store_32(piece.material)
		file.store_32(points.size())
		file.store_32(corners.size())
		file.store_32((1 if uvs.size() == points.size() else 0) | (2 if coloured else 0))
		file.store_buffer(points.to_byte_array())
		if uvs.size() == points.size(): file.store_buffer(uvs.to_byte_array())
		if coloured: file.store_buffer(colours.to_byte_array())
		file.store_buffer(corners.to_byte_array())
	file.store_32(0)
	return file.get_error() == OK

static func _store(file: FileAccess, value: Vector3) -> void:
	file.store_float(value.x)
	file.store_float(value.y)
	file.store_float(value.z)

# ----------------------------------------------------------------------------------------- what comes back

## Works out the light of a scene as it stands and leaves it with the scene, for `apply`. Returns what is
## worth knowing about it, or {error}. Blocking, for a worker thread.
static func light(root: Node3D, layout: Dictionary, core: AABB, detail: Dictionary, folder: String, tool: String, keep: String = "") -> Dictionary:
	if not available(tool): return {"error": "unavailable"}
	DirAccess.make_dir_recursive_absolute(folder)
	var name := "light-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var from := ProjectSettings.globalize_path(folder.path_join(name + ".t3sl"))
	var to := ProjectSettings.globalize_path(folder.path_join(name + ".t3sd"))
	var began := Time.get_ticks_msec()
	var result := {"error": "nothing to light"}
	if _describe(from, root, layout, core, detail):
		var described := Time.get_ticks_msec()
		var problem := _run(from, to, tool)
		var answer := FileAccess.get_file_as_bytes(to) if problem.is_empty() else PackedByteArray()
		result = read(answer) if problem.is_empty() else {"error": problem}
		if not result.has("error"):
			root.set_meta(ANSWER, answer)
			# Reuse the exact model-space geometry and material samples on a worker.
			# No GPU readback or access to live nodes when turning the sun.
			var retained := false
			if not keep.is_empty():
				DirAccess.make_dir_recursive_absolute(keep)
				var description := keep.path_join("room.t3sl")
				# A portable installation and the Windows cache may be on different drives.
				retained = DirAccess.rename_absolute(from, description) == OK
				if not retained:
					var copy := description + ".partial"
					retained = DirAccess.copy_absolute(from, copy) == OK and DirAccess.rename_absolute(copy, description) == OK
					if FileAccess.file_exists(copy): DirAccess.remove_absolute(copy)
				if retained:
					for bearing in BEARINGS.slice(1):
						var old := keep.path_join(str(bearing) + ".t3sd")
						if FileAccess.file_exists(old): DirAccess.remove_absolute(old)
			result = result.report
			result["relight"] = retained
			result.merge({"describe_ms": described - began, "bake_ms": Time.get_ticks_msec() - described,
				"surfaces": _switch_on(root, SWITCH + ("\n" + FINE if detail.get("fine", false) else ""))})
	for path in [from, to]: if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	return result

## Only the selected bearing changes. The native tool still traces walls, recomputes
## indirect light and draws a new reflection map. One background task per viewer.
static func relight(folder: String, direction: String, tool: String) -> Dictionary:
	var index := BEARINGS.find(direction)
	if index <= 0 or folder.is_empty(): return {"error":"unavailable"}
	var answer := folder.path_join(direction + ".t3sd")
	if FileAccess.file_exists(answer) and FileAccess.get_size(answer) <= 64 * 1024 * 1024:
		var cached := read(FileAccess.get_file_as_bytes(answer))
		if not cached.has("error"): return cached
	if not available(tool): return {"error":"unavailable"}
	var name := "light-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var source := folder.path_join(name + ".t3sl")
	var partial := folder.path_join(name + ".t3sd")
	var result := {"error":"no description"}
	var description := folder.path_join("room.t3sl")
	if FileAccess.file_exists(description) and DirAccess.copy_absolute(description, source) == OK:
		var file := FileAccess.open(source, FileAccess.READ_WRITE)
		if file and file.get_32() == MAGIC and file.get_32() == REQUEST_VERSION and file.store_32(index):
			file.close()
			var problem := _run(source, partial, tool)
			result = read(FileAccess.get_file_as_bytes(partial)) if problem.is_empty() else {"error":problem}
			if not result.has("error"): DirAccess.rename_absolute(partial, answer)
	for path in [source, partial]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	return result

static func _run(from: String, to: String, tool: String) -> String:
	if not baker.is_null(): return str(baker.call(from, to))
	var output: Array = []
	var code := OS.execute(tool, ["light", from, to], output, true)
	if code == 0: return ""
	var reason := str(output[0]).strip_edges() if not output.is_empty() else ""
	return "failed (%d)" % code if reason.is_empty() else reason.left(200)

static func _vector(from: StreamPeerBuffer) -> Vector3:
	return Vector3(from.get_float(), from.get_float(), from.get_float())

## An answer of the tool: {report, values (for the shader), cells, sun, mirror (their pictures)} or {error}.
static func read(answer: PackedByteArray) -> Dictionary:
	var from := StreamPeerBuffer.new()
	from.data_array = answer
	if answer.size() < 164 or from.get_u32() != MAGIC or from.get_u32() != VERSION: return {"error": "no light"}
	var size := Vector3i(from.get_32(), from.get_32(), from.get_32())
	var sun_size := from.get_32()
	var mirror_size := from.get_32()
	from.get_32()
	if size.x < 1 or size.y < 1 or size.z < 1 or size.x > 1024 or size.y > 1024 or size.z > 1024 or size.x * size.y * size.z > 1048576:
		return {"error":"invalid light cells"}
	if sun_size < 1 or sun_size > 4096 or mirror_size < 1 or mirror_size > 256 or (mirror_size & (mirror_size - 1)) != 0:
		return {"error":"invalid light maps"}
	var origin := _vector(from)
	var cell := from.get_float()
	if not is_finite(cell) or cell <= 0.0: return {"error":"invalid room cell"}
	var peak := from.get_float()
	var sun_to := _vector(from)
	var values := {"sun_colour": _vector(from), "sun_corner": _vector(from), "sun_right": _vector(from), "sun_up": _vector(from)}
	values["sun_to"] = Vector4(sun_to.x, sun_to.y, sun_to.z, 1.0 / from.get_float())
	for name in ["room_eye", "room_low", "room_high"]: values[name] = _vector(from)
	values.merge({"room_from": Vector4(origin.x, origin.y, origin.z, cell), "room_edge": 0.5 / size.z,
		"room_over": Vector4(1.0 / (cell * size.x), 1.0 / (cell * size.y), 1.0 / (cell * size.z), peak)})
	var report := {"cells": size, "cell": snappedf(cell, 0.001)}
	for name in ["sun_seen", "sky_seen", "exposure"]: report[name] = snappedf(from.get_float(), 0.001)
	var layer := size.x * size.y * 4
	var face := 0
	var edge := mirror_size
	while edge > 0:
		face += edge * edge * 6
		edge /= 2
	var at := from.get_position()
	if at + layer * size.z * 2 + sun_size * sun_size * 2 + face * 6 != answer.size(): return {"error": "light ends early"}
	var cells: Array[Image] = []
	for index in size.z * 2:
		cells.append(Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, answer.slice(at, at + layer)))
		at += layer
	var sun := Image.create_from_data(sun_size, sun_size, false, Image.FORMAT_RG8, answer.slice(at, at + sun_size * sun_size * 2))
	at += sun_size * sun_size * 2
	var mirror: Array[Image] = []
	for index in 6:
		mirror.append(Image.create_from_data(mirror_size, mirror_size, true, Image.FORMAT_RGBH, answer.slice(at, at + face)))
		at += face
	values["room_blur"] = float(mirror[0].get_mipmap_count())
	return {"report": report, "values": values, "cells": cells, "sun": sun, "mirror": mirror}

static func _switch_on(root: Node3D, switches: String) -> int:
	var shaders := {}
	var count := 0
	for material in Audit.materials(Audit.drawables(root)):
		if not material is ShaderMaterial or material.shader == null: continue
		if not shaders.has(material.shader):
			shaders[material.shader] = material.shader.code.contains("#ifdef ROOM_LIT")
			if shaders[material.shader]: material.shader.code = material.shader.code.replace("shader_type spatial;", "shader_type spatial;\n" + switches)
		if shaders[material.shader]: count += 1
	return count

## Gives a scene, new or from the cache, the light that was left with it.
static func apply(root: Node3D) -> void:
	if not root.has_meta(ANSWER): return
	var found := read(root.get_meta(ANSWER))
	root.remove_meta(ANSWER)
	if found.has("error"): return
	var values := textures(found)
	root.set_meta(ORIGINAL, values)
	bind_light(Audit.materials(Audit.drawables(root)), values)

static func textures(found: Dictionary) -> Dictionary:
	var values: Dictionary = found.values
	var cells := ImageTexture3D.new()
	cells.create(Image.FORMAT_RGBA8, found.cells[0].get_width(), found.cells[0].get_height(), found.cells.size(), false, found.cells)
	var mirror := Cubemap.new()
	mirror.create_from_images(found.mirror)
	values.merge({"room_cells": cells, "sun_reach": ImageTexture.create_from_image(found.sun), "room_mirror": mirror})
	return values

static func bind_light(surfaces: Array, values: Dictionary) -> void:
	for material in surfaces:
		if not material is ShaderMaterial or material.shader == null or not material.shader.code.contains(SWITCH): continue
		for name in values: material.set_shader_parameter(name, values[name])

## Before a scene is stored: the notes would stay with it.
static func release(root: Node3D) -> void:
	for material in Audit.materials(Audit.drawables(root)): if material != null and material.has_meta(NOTE): material.remove_meta(NOTE)

# ------------------------------------------------------------------------------------- while it is shown

## The surfaces find their place in the light by where the scene stands. Called right before each frame is
## drawn: a frame's delay would let the shadows swim as the scene turns.
static func set_place(scene: Transform3D) -> void:
	RenderingServer.global_shader_parameter_set("scene_room", Projection(scene.affine_inverse()))

## Linear multipliers over the existing light field. The direction, shadows and
## reflection geometry stay fixed. A zero gain selects the ordinary studio fallback.
static func gain(kind: String, percent: int) -> Vector3:
	var colour := Vector3.ONE
	match kind:
		"moon": colour = Vector3(0.12, 0.21, 0.42)
		"warm": colour = Vector3(1.12, 0.71, 0.39)
		"off": return Vector3.ZERO
	return colour * (percent / 100.0)

static func set_gain(surfaces: Array[ShaderMaterial], value: Vector3) -> void:
	for material in surfaces:
		if material.get_shader_parameter("room_cells") != null:
			material.set_shader_parameter("room_gain", value)

## The day outside, behind a scene that was lit by one and brought no sky of its own.
static func day() -> Sky:
	var sky := Sky.new()
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	sky.sky_material = _day_material("shader_type sky;\n%svoid sky() { COLOR = day(EYEDIR) * tint; }\n")
	return sky

## The same for the display's layer backdrop.
static func day_backdrop() -> ShaderMaterial:
	return _day_material("""shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled, fog_disabled;
varying vec3 world_direction;
%svoid vertex() { world_direction = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - CAMERA_POSITION_WORLD; }
void fragment() { ALBEDO = day(normalize(world_direction)) * tint; }
""")

static func _day_material(code: String) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = code % DAY
	material.set_shader_parameter("tint", Vector3.ONE)
	return material

const DAY := """uniform vec3 tint = vec3(1.0);
vec3 day(vec3 way) {
	vec3 colour = mix(vec3(0.80, 0.89, 0.96), vec3(0.27, 0.50, 0.88), sqrt(clamp(way.y, 0.0, 1.0)));
	colour = mix(colour, vec3(0.60, 0.62, 0.64), smoothstep(0.0, 0.25, -way.y));
	// So slow a change shows as steps without a little noise.
	return colour * (1.0 + (fract(sin(dot(way.xy + way.z, vec2(127.1, 311.7))) * 43758.5) - 0.5) * 0.012);
}
"""

const DECLARATIONS := """#ifdef ROOM_LIT
global uniform highp mat4 scene_room;
uniform vec3 room_gain = vec3(1.0);
uniform highp sampler3D room_cells : filter_linear, repeat_disable;
uniform highp sampler2D sun_reach : filter_nearest, repeat_disable;
uniform samplerCube room_mirror : filter_linear_mipmap;
uniform highp vec4 room_from; // Where the cells begin, and how large one is.
uniform highp vec4 room_over; // One over their extent, and the most light in any of them.
uniform highp float room_edge;
uniform highp vec3 room_low;
uniform highp vec3 room_high;
uniform highp vec3 room_eye;
uniform float room_blur;
uniform highp vec4 sun_to; // Towards it, and one over how deep its picture is.
uniform vec3 sun_colour;
uniform highp vec3 sun_corner;
uniform highp vec3 sun_right;
uniform highp vec3 sun_up;
varying highp vec3 room_spot;
// The light of the cells around a place: its colour and strength, and in `leans` which way it comes from.
vec3 room_light(highp vec3 at, out vec3 leans) {
	at = clamp((at - room_from.xyz) * room_over.xyz, vec3(0.0), vec3(1.0));
	at.z = clamp(at.z, room_edge, 1.0 - room_edge) * 0.5;
	vec4 cell = textureLod(room_cells, at, 0.0);
	vec4 tint = textureLod(room_cells, at + vec3(0.0, 0.0, 0.5), 0.0);
	leans = cell.rgb * 2.0 - 1.0;
	return tint.rgb * (cell.a * cell.a * room_over.w / max(tint.a, 0.05));
}
float sun_open(highp vec2 at, highp float far) {
	return dot(texelFetch(sun_reach, ivec2(at), 0).rg, vec2(255.0 / 65535.0, 65280.0 / 65535.0)) >= far ? 1.0 : 0.0;
}
// How much of the sun gets to a place.
float sun_there(highp vec3 at) {
	at -= sun_corner;
	highp vec2 size = vec2(textureSize(sun_reach, 0));
	highp vec2 spot = vec2(dot(at, sun_right), dot(at, sun_up)) * size - 0.5;
	if (any(lessThan(spot, vec2(1.0))) || any(greaterThanEqual(spot, size - 2.0))) return 1.0;
	highp float far = -dot(at, sun_to.xyz) * sun_to.w;
#ifdef ROOM_LIT_FINELY
	spot += 0.5;
	highp vec2 low = floor(spot);
	vec2 part = spot - low;
	vec2 first = (1.0 - part) * 0.5, last = part * 0.5;
	return dot(vec3(first.y, 0.5, last.y), vec3(
		dot(vec3(first.x, 0.5, last.x), vec3(sun_open(low + vec2(-1.0, -1.0), far), sun_open(low + vec2(0.0, -1.0), far), sun_open(low + vec2(1.0, -1.0), far))),
		dot(vec3(first.x, 0.5, last.x), vec3(sun_open(low + vec2(-1.0, 0.0), far), sun_open(low, far), sun_open(low + vec2(1.0, 0.0), far))),
		dot(vec3(first.x, 0.5, last.x), vec3(sun_open(low + vec2(-1.0, 1.0), far), sun_open(low + vec2(0.0, 1.0), far), sun_open(low + vec2(1.0, 1.0), far)))));
#else
	highp vec2 low = floor(spot);
	vec2 part = spot - low;
	return mix(mix(sun_open(low, far), sun_open(low + vec2(1.0, 0.0), far), part.x),
		mix(sun_open(low + vec2(0.0, 1.0), far), sun_open(low + vec2(1.0, 1.0), far), part.x), part.y);
#endif
}
// The sun itself, on what is polished.
float sun_glare(vec3 normal, vec3 to_eye, float rough) {
	float a = max(rough, 0.2);
	a *= a;
	vec3 halfway = normalize(sun_to.xyz + to_eye);
	float lines = clamp(dot(normal, halfway), 0.0, 1.0);
	float spread = lines * lines * (a * a - 1.0) + 1.0;
	float along = clamp(dot(sun_to.xyz, halfway), 0.05, 1.0);
	return min(a * a / (12.6 * spread * spread * along * along * (rough + 0.5)), 24.0);
}
// What is mirrored towards `way`: the room seen from the entry, moved to where its walls are from here.
vec3 room_seen(vec3 way, float rough) {
	highp vec3 over = 1.0 / (way + vec3(lessThan(abs(way), vec3(0.0001))) * 0.0001);
	highp vec3 walls = max((room_low - room_spot) * over, (room_high - room_spot) * over);
	highp float reach = max(min(walls.x, min(walls.y, walls.z)), 0.0);
	return textureLod(room_mirror, room_spot + way * reach - room_eye, rough * room_blur).rgb;
}
#endif
"""
