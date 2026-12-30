extends SceneTree
## What imported materials turn into (scene_surface.gd), against small glTF files written here.
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const FbxNotes := preload("res://scripts/scene_import/scene_import_fbx.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
var checks := 0
var failures := 0
var output := ProjectSettings.globalize_path("res://../../build/output/scene-surface")

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error(label)

## One quad per material, each a metre square, laid out in a row. `pictures` are RGBA images, `layout`
## scales the first UV set, `more` is merged into the file (extensions, lamps).
func _glb(name: String, materials: Array, pictures: Array = [], options: Dictionary = {}) -> String:
	var data := PackedByteArray()
	var views := []
	var add := func(bytes: PackedByteArray) -> int:
		while data.size() % 4 != 0: data.append(0)
		views.append({"buffer": 0, "byteOffset": data.size(), "byteLength": bytes.size()})
		data.append_array(bytes)
		return views.size() - 1
	var repeat: float = options.get("repeat", 1.0)
	var points := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)])
	var accessors := [
		{"bufferView": add.call(points.to_byte_array()), "componentType": 5126, "count": 4, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0]},
		{"bufferView": add.call(PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK]).to_byte_array()), "componentType": 5126, "count": 4, "type": "VEC3"},
		{"bufferView": add.call(PackedVector2Array([Vector2(0, repeat), Vector2(repeat, repeat), Vector2(repeat, 0), Vector2.ZERO]).to_byte_array()), "componentType": 5126, "count": 4, "type": "VEC2"},
		{"bufferView": add.call(PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2.ZERO]).to_byte_array()), "componentType": 5126, "count": 4, "type": "VEC2"},
		{"bufferView": add.call(PackedInt32Array([0, 1, 2, 0, 2, 3]).to_byte_array()), "componentType": 5125, "count": 6, "type": "SCALAR"}]
	var attributes := {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2, "TEXCOORD_1": 3}
	if options.has("colour"):
		var shade: Color = options.colour
		accessors.append({"bufferView": add.call(PackedFloat32Array([shade.r, shade.g, shade.b, shade.r, shade.g, shade.b, shade.r, shade.g, shade.b, shade.r, shade.g, shade.b]).to_byte_array()),
			"componentType": 5126, "count": 4, "type": "VEC3"})
		attributes["COLOR_0"] = accessors.size() - 1
	var images := []
	for picture: Image in pictures: images.append({"bufferView": add.call(picture.save_png_to_buffer()), "mimeType": "image/png"})
	var meshes := []
	var nodes := []
	for index in materials.size():
		meshes.append({"primitives": [{"attributes": attributes, "indices": 4, "material": index}]})
		nodes.append({"mesh": index, "translation": [index * float(options.get("spacing", 1.5)), 0, 0], "name": "Part%d" % index})
	var file := {"asset": {"version": "2.0"}, "buffers": [{"byteLength": data.size()}], "bufferViews": views, "accessors": accessors,
		"materials": materials, "meshes": meshes, "nodes": nodes, "scene": 0, "scenes": [{"nodes": range(nodes.size())}]}
	if not images.is_empty(): file.merge({"images": images, "textures": range(images.size()).map(func(source: int) -> Dictionary: return {"source": source})})
	if options.get("lamp", false):
		file["extensionsUsed"] = ["KHR_lights_punctual"]
		file["extensions"] = {"KHR_lights_punctual": {"lights": [{"type": "point", "intensity": 100}]}}
		nodes.append({"name": "Lamp", "translation": [0, 1, 1], "extensions": {"KHR_lights_punctual": {"light": 0}}})
		file.scenes[0].nodes = range(nodes.size())
	while data.size() % 4 != 0: data.append(0)
	file.buffers[0].byteLength = data.size()
	var text := JSON.stringify(file).to_utf8_buffer()
	while text.size() % 4 != 0: text.append(0x20)
	var path := output.path_join(name + ".glb")
	var out := FileAccess.open(path, FileAccess.WRITE)
	for word in [0x46546c67, 2, 28 + text.size() + data.size(), text.size(), 0x4e4f534a]: out.store_32(word)
	out.store_buffer(text)
	out.store_32(data.size())
	out.store_32(0x004e4942)
	out.store_buffer(data)
	out.close()
	return path

func _open(name: String, materials: Array, pictures: Array = [], options: Dictionary = {}, tier: String = Budget.HIGH) -> Array[ShaderMaterial]:
	var found: Array[ShaderMaterial] = []
	var result := Loader.new().load_scene(_glb(name, materials, pictures, options), tier, {"use_cache": false})
	_check(result.has("root"), "%s loads (%s)" % [name, result.get("error", "")])
	if not result.has("root"): return found
	for index in materials.size():
		var part := result.root.find_child("Part%d" % index, true, false) as MeshInstance3D
		found.append((part.mesh.surface_get_material(0) if part else null) as ShaderMaterial)
	_lamps = result.root.find_children("*", "Light3D", true, false).size()
	result.root.free()
	return found
var _lamps := 0

func _picture(colour: Color, half: Variant = null) -> Image:
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(colour)
	if half is Color: image.fill_rect(Rect2i(0, 0, 32, 28), half)
	return image

func _kind(material: ShaderMaterial) -> String:
	return str(material.get_meta(Surface.KIND, "")) if material else "none"

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var red := _picture(Color(0.7, 0.2, 0.1))
	var night := _picture(Color.BLACK)
	var lights := _picture(Color.BLACK, null)
	lights.fill_rect(Rect2i(0, 0, 6, 6), Color.WHITE)
	var emissive := func(image: int, base: Variant, factor := 1.0) -> Dictionary:
		var made := {"emissiveFactor": [factor, factor, factor], "emissiveTexture": {"index": image}, "pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": 0.8}}
		if base != null: made.pbrMetallicRoughness["baseColorTexture"] = {"index": base}
		return made

	# Plain metal, gloss, coat and glass keep what the file says of them.
	var plain := _open("plain", [
		{"pbrMetallicRoughness": {"baseColorFactor": [0.8, 0.8, 0.8, 1], "metallicFactor": 1.0, "roughnessFactor": 0.1}},
		{"pbrMetallicRoughness": {"baseColorFactor": [0.5, 0.1, 0.1, 1]}},
		{"pbrMetallicRoughness": {"baseColorFactor": [0.5, 0, 0, 1], "metallicFactor": 0.0, "roughnessFactor": 0.4}, "extensions": {"KHR_materials_clearcoat": {"clearcoatFactor": 1.0, "clearcoatRoughnessFactor": 0.03}}},
		{"alphaMode": "BLEND", "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 0.2], "metallicFactor": 0.0, "roughnessFactor": 0.0}},
		{"pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": 0.0}, "extensions": {"KHR_materials_transmission": {"transmissionFactor": 1.0}}},
		{"pbrMetallicRoughness": {"baseColorFactor": [0.5, 0.5, 0.5, 1], "metallicFactor": 0.0}, "extensions": {"KHR_materials_unlit": {}}}])
	_check(plain.all(func(material: ShaderMaterial) -> bool: return material != null), "Every material is replaced")
	if plain.has(null) or plain.size() < 6: return _finish()
	_check(plain[0].get_shader_parameter("metallic") == 1.0 and is_equal_approx(plain[0].get_shader_parameter("roughness"), 0.1), "Metal stays metal")
	_check(plain[1].get_shader_parameter("metallic") == 0.0, "Metal and roughness left at the file format's defaults mean nobody set them")
	_check(plain[2].shader.code.contains("coated") and not plain[0].shader.code.contains("coated"), "Clear coat is drawn where the file has it")
	_check(plain[3].shader.code.contains("ALPHA =") and plain[4].shader.code.contains("ALPHA =") and not plain[0].shader.code.contains("ALPHA ="), "Glass is seen through, by alpha or by transmission")
	_check(_kind(plain[5]) == Surface.UNLIT and _kind(plain[0]) == Surface.LIT, "Unlit surfaces stay unlit")

	var walls := _open("coplanar", [{"name":"wall"}, {"name":"finish"}, {"name":"glass", "alphaMode":"BLEND"}], [], {"spacing":0.0})
	_check(walls[0].get_shader_parameter("depth_layer") != walls[1].get_shader_parameter("depth_layer"), "Overlapping solid finishes have distinct depths")
	_check(not walls[2].shader.code.contains("depth_layer") and not plain[0].shader.code.contains("depth_layer"), "Glass and separate surfaces keep their own depth")

	# The older colour, specular and gloss, with and without its pictures.
	var gloss := func(diffuse: Array, specular: Array, sharp: float, pictures := {}) -> Dictionary:
		var told := {"diffuseFactor": diffuse, "specularFactor": specular, "glossinessFactor": sharp}
		told.merge(pictures)
		return {"extensions": {"KHR_materials_pbrSpecularGlossiness": told}}
	var older := _open("specular_gloss", [
		gloss.call([0.02, 0.02, 0.02, 1], [0.95, 0.64, 0.54], 0.85),
		gloss.call([0.6, 0.05, 0.05, 1], [0.04, 0.04, 0.04], 0.7),
		gloss.call([1, 1, 1, 1], [0.5, 0.5, 0.5], 0.6, {"diffuseTexture": {"index": 0}}),
		gloss.call([0.02, 0.02, 0.02, 1], [1, 1, 1], 1.0, {"specularGlossinessTexture": {"index": 1}})],
		[red, _picture(Color(0.95, 0.95, 0.95, 0.75))])
	var copper: Vector4 = older[0].get_shader_parameter("albedo_color")
	_check(older[0].get_shader_parameter("metallic") > 0.9 and is_equal_approx(older[0].get_shader_parameter("roughness"), 0.15)
		and copper.x > copper.y and copper.y > copper.z and copper.x > 0.9, "A bright specular colour over a black one is metal of that colour (%s)" % copper)
	_check(older[1].get_shader_parameter("metallic") < 0.01 and is_equal_approx(older[1].get_shader_parameter("roughness"), 0.3), "Paint stays paint")
	_check(older[2].get_shader_parameter("albedo_map") is Texture2D and (older[2].get_shader_parameter("glint") as Vector4).x > 0.45, "A picture with one specular colour keeps both")
	_check(older[3].get_shader_parameter("metallic") > 0.9 and absf(older[3].get_shader_parameter("roughness") - 0.25) < 0.02, "A specular picture alone counts by its average")

	# Blender's FBX keeps metal and roughness in the old Phong fields, and leaves out full metal.
	var notes := FbxNotes.surfaces(_fbx("blender", "Blender (stable FBX IO) - 5.2.2", {"Steel": {"Shininess": 64.0}, "Rubber": {"Shininess": 1.0, "ReflectionFactor": 0.0}}))
	_check(notes.size() == 2 and notes.get("Steel", Vector2.ZERO).is_equal_approx(Vector2(1.0, 0.2)) and notes.get("Rubber", Vector2.ONE).is_equal_approx(Vector2(0.0, 0.9)), "Metal and roughness are read from Blender's FBX (%s)" % notes)
	_check(FbxNotes.surfaces(_fbx("other", "FBX SDK 2020", {"Steel": {"Shininess": 64.0}})).is_empty(), "Other programs mean something else by those fields")
	var short := FileAccess.get_file_as_bytes(output.path_join("blender.fbx"))
	var cut := FileAccess.open(output.path_join("cut.fbx"), FileAccess.WRITE)
	cut.store_buffer(short.slice(0, short.size() * 2 / 3))
	cut.close()
	_check(FbxNotes.surfaces(output.path_join("cut.fbx")).size() <= 1 and FbxNotes.surfaces(output.path_join("missing.fbx")).is_empty(), "A broken or missing file gives nothing")

	# The ways a bake arrives.
	var glow := _open("glow_bakes", [emissive.call(0, 0), emissive.call(0, null), emissive.call(0, 1)], [red, _picture(Color(0.4, 0.4, 0.4))])
	_check(glow.all(func(material: ShaderMaterial) -> bool: return _kind(material) == Surface.BAKED), "A bake in the glow map is one, with the colour's own copy, alone or over another colour (%s)" % [glow.map(_kind)])
	_check(glow.all(func(material: ShaderMaterial) -> bool: return not material.shader.code.contains("glow_color")), "And is not lit twice")
	var dark := _open("black_glow", [emissive.call(1, 0)], [red, night])
	_check(_kind(dark[0]) == Surface.BAKED or not dark[0].shader.code.contains("glow_color"), "A black glow map is dropped instead of blackening the surface")
	_check(dark[0].get_shader_parameter("albedo_map") is Texture2D, "Its colour is still there")
	var lamps := _open("lamps", [emissive.call(1, 0)], [red, lights], {"repeat": 3.0})
	_check(_kind(lamps[0]) == Surface.LIT and lamps[0].shader.code.contains("glow_color"), "A few lit lamps on a surface are lamps, not a bake")
	var texture_only := {"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0.0, "roughnessFactor": 0.9}}
	var scan := _open("scan", [texture_only], [red])
	_check(_kind(scan[0]) == Surface.BAKED, "A model that is one matte picture all over is a bake")
	scan = _open("lit_scan", [texture_only], [red], {"lamp": true})
	_check(_kind(scan[0]) == Surface.LIT and _lamps == 1, "Unless its file brings lamps, which are kept")
	var lit_bake := _open("lit_bake", [emissive.call(0, 0)], [red], {"lamp": true})
	_check(_kind(lit_bake[0]) == Surface.BAKED and _lamps == 0, "A bake in the glow map is one all the same, and the lamps it was made with go")
	var tiled := _open("tiled", [texture_only], [red], {"repeat": 4.0})
	_check(_kind(tiled[0]) == Surface.LIT, "A repeating pattern is not")
	var mostly := _open("mostly_plain", [texture_only, plain_grey(), plain_grey()], [red])
	_check(_kind(mostly[0]) == Surface.LIT, "One part with a picture does not make a bake of the rest")

	# Vertex colours, UV sets and the maps that shape the light.
	var tinted := _open("tinted", [plain_grey()], [], {"colour": Color(0.2, 0.9, 0.2)})
	var untinted := _open("untinted", [plain_grey()], [], {"colour": Color.BLACK})
	_check(tinted[0].shader.code.contains("COLOR.rgb") and not untinted[0].shader.code.contains("COLOR.rgb"), "Vertex colours show, except an all-black set")
	var shaped := {"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicRoughnessTexture": {"index": 1}},
		"occlusionTexture": {"index": 1, "texCoord": 1, "strength": 0.5}, "normalTexture": {"index": 2}}
	var bumpy := _picture(Color(0.5, 0.5, 1.0))
	var full := _open("shaped", [shaped], [red, _picture(Color(0.8, 0.5, 1.0)), bumpy])
	_check(full[0].shader.code.contains("open_map, UV2)") and is_equal_approx(full[0].get_shader_parameter("open_strength"), 0.5), "Occlusion uses its own UV set and strength")
	_check(full[0].get_shader_parameter("normal_map") is Texture2D and full[0].shader.code.contains("metal_texel.b") , "Normal, metal and roughness maps are read")
	var modest := _open("shaped", [shaped], [red, _picture(Color(0.8, 0.5, 1.0)), bumpy], {}, Budget.LOW)
	_check(modest[0].get_shader_parameter("normal_map") == null and modest[0].shader.code.contains("metal_texel.b"), "Older headsets leave the normal maps out of whole scenes")

	# Light and dimming reach what was made.
	Surface.set_light(full, Surface.ROOM, 0.25)
	var level: Vector4 = full[0].get_shader_parameter("level")
	_check(is_equal_approx(level.z, 0.25) and level.x > 0.5 and level.y > 0.5, "The studio lights a surface and dims with the scene")
	var clay := Surface.plain(Color(0.6, 0.6, 0.6), 0.85)
	_check(_kind(clay) == Surface.LIT and not clay.shader.code.is_empty(), "The viewer's clay stands in the same studio")
	_finish()

## A binary FBX holding nothing but its writer's name and materials.
func _fbx(name: String, creator: String, materials: Dictionary) -> String:
	var text := func(value: PackedByteArray) -> PackedByteArray:
		var bytes := PackedByteArray([0x53, 0, 0, 0, 0])
		bytes.encode_u32(1, value.size())
		return bytes + value
	var real := func(value: float) -> PackedByteArray:
		var bytes := PackedByteArray([0x44, 0, 0, 0, 0, 0, 0, 0, 0])
		bytes.encode_double(1, value)
		return bytes
	# [name, values, children]
	var made := []
	for title in materials:
		var fields := []
		for field in materials[title]: fields.append(["P", text.call(field.to_utf8_buffer()) + text.call("Number".to_utf8_buffer()) + text.call(PackedByteArray()) + text.call("A".to_utf8_buffer()) + real.call(materials[title][field]), []])
		var id := PackedByteArray([0x4C, 1, 0, 0, 0, 0, 0, 0, 0])
		made.append(["Material", id + text.call(title.to_utf8_buffer() + PackedByteArray([0, 1]) + "Material".to_utf8_buffer()) + text.call(PackedByteArray()), [["Properties70", PackedByteArray(), fields]]])
	var file := "Kaydara FBX Binary  ".to_utf8_buffer() + PackedByteArray([0, 0x1A, 0, 0, 0, 0, 0])
	file.encode_u32(23, 7400)
	for node in [["Creator", text.call(creator.to_utf8_buffer()), []], ["Objects", PackedByteArray(), made]]: file = _fbx_node(file, node)
	file.append_array(PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
	var path := output.path_join(name + ".fbx")
	var out := FileAccess.open(path, FileAccess.WRITE)
	out.store_buffer(file)
	out.close()
	return path

func _fbx_node(file: PackedByteArray, node: Array) -> PackedByteArray:
	var from := file.size()
	file.resize(from + 13)
	file.encode_u32(from + 8, node[1].size())
	file[from + 12] = node[0].length()
	file.append_array(node[0].to_utf8_buffer())
	file.append_array(node[1])
	for child in node[2]: file = _fbx_node(file, child)
	if not node[2].is_empty(): file.append_array(PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
	file.encode_u32(from, file.size())
	return file

func plain_grey() -> Dictionary:
	return {"pbrMetallicRoughness": {"baseColorFactor": [0.5, 0.5, 0.5, 1], "metallicFactor": 0.0, "roughnessFactor": 0.7}}

func _finish() -> void:
	print("Scene surfaces: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
