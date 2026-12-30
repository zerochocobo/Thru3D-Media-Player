extends RefCounted
## What the surfaces of an imported glTF or FBX model are drawn with: the source's own material
## (colour, metal, roughness, normal, occlusion, glow, clear coat, glass) standing in a neutral
## photo studio. Metal and gloss have no colour of their own to show, only what they mirror, so
## without surroundings a car comes out as a black lump whatever its file says.
##
## The engine's sky reflections are not used: the player takes its sky away whenever a menu or a film
## sits on compositor layers, and every reflection would blink with it. The studio is a small
## cubemap made by tools/scene_import/build_studio_light.py, blurrier with every mip level.
##
## The work is done in two steps, around the textures being shrunk and compressed: `prepare` reads
## the source and settles what each material is, `finish` replaces it.
const Audit := preload("res://scripts/scene_import/scene_import_audit.gd")
const Data := preload("res://scripts/scene_import/scene_mesh_data.gd")
const Light := preload("res://scripts/scene_import/scene_light.gd")
const STUDIO := "res://environments/model_light/studio.res"
## What `prepare` leaves on a material for `finish`.
const RECIPE := &"scene_surface"
## On a finished material: which of the levels in `set_light` it goes by.
const KIND := &"scene_surface_kind"
const LIT := "lit"
## Light and shadow already painted into the colour (a bake, a scan): shown much as it is.
const BAKED := "baked"
const UNLIT := "unlit"

const KEPT_SLOTS := [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_METALLIC, BaseMaterial3D.TEXTURE_ROUGHNESS,
	BaseMaterial3D.TEXTURE_NORMAL, BaseMaterial3D.TEXTURE_AMBIENT_OCCLUSION, BaseMaterial3D.TEXTURE_EMISSION]
## The slots that only shape the light: half the colour's size is enough, and they go first.
const DETAIL_SLOTS := [BaseMaterial3D.TEXTURE_METALLIC, BaseMaterial3D.TEXTURE_ROUGHNESS,
	BaseMaterial3D.TEXTURE_NORMAL, BaseMaterial3D.TEXTURE_AMBIENT_OCCLUSION]
## A plain dielectric mirrors four parts in a hundred, seen head-on.
const PLAIN_GLINT := 0.04
## Blender's own default is 0.5; anything glossier was set on purpose.
const MATTE := 0.45
const DARK := 0.02
## The share of a model that has to look baked before any of it is taken as such.
const MOSTLY := 0.8

static var _studio: Cubemap
static var _diffuse := PackedFloat32Array()
static var _levels := 1
static var _ready := false
static var _scene_turn := 0.0
static var _lamp_turn := 0.0

## The studio is a global uniform, so it has to exist before any of the shaders compile.
static func ensure_globals() -> void:
	if _ready: return
	_ready = true
	var light := load(STUDIO) as Resource
	var bytes: PackedByteArray = light.get_meta("faces")
	var size: int = light.get_meta("size")
	_levels = light.get_meta("levels")
	_diffuse = light.get_meta("diffuse")
	var face := bytes.size() / 6
	var faces: Array[Image] = []
	for index in 6: faces.append(Image.create_from_data(size, size, true, Image.FORMAT_RH, bytes.slice(index * face, (index + 1) * face)))
	_studio = Cubemap.new()
	_studio.create_from_images(faces)
	RenderingServer.global_shader_parameter_add("scene_studio", RenderingServer.GLOBAL_VAR_TYPE_SAMPLERCUBE, _studio)
	RenderingServer.global_shader_parameter_add("scene_studio_turn", RenderingServer.GLOBAL_VAR_TYPE_VEC2, Vector2(1, 0))
	RenderingServer.global_shader_parameter_add("scene_room", RenderingServer.GLOBAL_VAR_TYPE_MAT4, Projection.IDENTITY)

## The studio turns with the scene the viewer is in: snap turns move the scene, and reflections
## left behind would slide over everything.
static func set_turn(yaw: float) -> void:
	if is_equal_approx(yaw, _scene_turn): return
	_scene_turn = yaw
	_turn()

## The studio's lamps, walked round the model by the viewer's light button.
static func set_lamp_turn(yaw: float) -> void:
	if is_equal_approx(yaw, _lamp_turn): return
	_lamp_turn = yaw
	_turn()

static func _turn() -> void:
	var yaw := _scene_turn + _lamp_turn
	if _ready: RenderingServer.global_shader_parameter_set("scene_studio_turn", Vector2(cos(yaw), sin(yaw)))

## How the studio lights what is shown, in display brightness: `ambient` on ordinary surfaces,
## `mirrored` in what they reflect, `baked` on those that bring their own light. `form` is how much
## brighter their tops are than their undersides, `baked_form` the same for baked ones (a little keeps
## them from looking like cut-outs), `haze` how much of the studio shows on surfaces that are not
## metal, `blur` how rough a mirror is at least: inside a room its own walls would be in the way, and
## the studio's lamps on its floor look like something that is not there.
const ROOM := {"ambient": 0.9, "mirrored": 0.8, "baked": 0.96, "form": 0.6, "baked_form": 0.15, "haze": 0.35, "blur": 0.55}
## A scene lit by its own lamps: the studio is only what keeps the rest from being black. Whatever is
## still baked there glows by its own picture (see `_settle_glow`).
const LAMPLIT := {"ambient": 0.2, "mirrored": 0.4, "baked": 0.96, "form": 0.6, "baked_form": 0.15, "haze": 0.35, "blur": 0.55}
## A single object, in the viewer or put into a scene.
const OBJECT := {"ambient": 0.86, "mirrored": 0.97, "baked": 0.95, "form": 1.0, "baked_form": 0.4, "haze": 1.0, "blur": 0.0}

## Lights the given surfaces (from `materials`); `dim` is over everything, their glow included.
static func set_light(surfaces: Array[ShaderMaterial], light: Dictionary, dim: float) -> void:
	for material in surfaces:
		var lit: bool = material.get_meta(KIND) == LIT
		material.set_shader_parameter("level", Vector4(_linear(light.ambient if lit else light.baked), _linear(light.mirrored), dim, light.form if lit else light.baked_form))
		if lit: material.set_shader_parameter("mirror", Vector2(light.haze, light.blur))

## Every material made here under `root`, each once.
static func materials(root: Node) -> Array[ShaderMaterial]:
	var found: Array[ShaderMaterial] = []
	for material in Audit.materials(Audit.drawables(root)):
		if material is ShaderMaterial and material.has_meta(KIND): found.append(material)
	return found

## One plain colour in the studio (the viewer's clay).
static func plain(colour: Color, roughness: float) -> ShaderMaterial:
	ensure_globals()
	var source := StandardMaterial3D.new()
	source.albedo_color = colour
	source.roughness = roughness
	source.set_meta(RECIPE, {"sets": {}, "moves": {}, "coat": 0.0, "see_through": 0.0,
		"glint": Vector4(PLAIN_GLINT, PLAIN_GLINT, PLAIN_GLINT, 1.0), "kind": LIT})
	return _make(source, false, false, {})

static func _linear(level: float) -> float:
	return Color(level, level, level).srgb_to_linear().r

# ---------------------------------------------------------------------------- reading the source

## What the engine's reader leaves out of a material, from the glTF file itself: which UV set and
## transform each map uses, clear coat, transmission and specular strength. Keyed by material.
static func extras(state: GLTFState) -> Dictionary:
	var found := {}
	var sources: Variant = state.json.get("materials", []) if state.json is Dictionary else []
	var made := state.get_materials()
	if not sources is Array or sources.size() != made.size(): return found
	for index in made.size():
		if not sources[index] is Dictionary or not made[index] is BaseMaterial3D: continue
		found[made[index]] = _extra(sources[index])
		var gloss := _dictionary(_dictionary(sources[index], "extensions"), "KHR_materials_pbrSpecularGlossiness")
		if not gloss.is_empty(): _take_specular_gloss(state, gloss, made[index], found[made[index]])
	return found

## The older way to describe a surface: a colour, the colour of its reflections, and how sharp they
## are. The engine turns it into metal and roughness only when the file has pictures for both.
static func _take_specular_gloss(state: GLTFState, gloss: Dictionary, material: BaseMaterial3D, extra: Dictionary) -> void:
	if gloss.has("specularGlossinessTexture") and gloss.has("diffuseTexture"): return
	var tint := _numbers(gloss, "specularFactor", [1.0, 1.0, 1.0])
	var specular := Vector3(tint[0], tint[1], tint[2])
	var sharp := _number(gloss, "glossinessFactor", 1.0)
	var picture := _picture(state, _dictionary(gloss, "specularGlossinessTexture"))
	if picture != null:
		# One picture without the other: its average, for want of anything finer.
		if picture.is_compressed(): picture.decompress()
		picture.convert(Image.FORMAT_RGBA8)
		picture.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
		var mean := picture.get_pixel(0, 0).srgb_to_linear()
		specular *= Vector3(mean.r, mean.g, mean.b)
		sharp *= mean.a
	specular = specular.clamp(Vector3.ZERO, Vector3.ONE)
	material.metallic = 0.0
	material.roughness = clampf(1.0 - sharp, 0.0, 1.0)
	if gloss.has("diffuseTexture"):
		extra["glint"] = Vector4(specular.x, specular.y, specular.z, 1.0)
		return
	var paint := _numbers(gloss, "diffuseFactor", [1.0, 1.0, 1.0, 1.0])
	var diffuse := Vector3(paint[0], paint[1], paint[2]).clamp(Vector3.ZERO, Vector3.ONE)
	var kept := 1.0 - maxf(specular.x, maxf(specular.y, specular.z))
	var metal := _metal_in(_brightness(diffuse), _brightness(specular), kept)
	var from_diffuse := diffuse * kept / (1.0 - PLAIN_GLINT) / maxf(1.0 - metal, 0.001)
	var from_specular := (specular - Vector3.ONE * PLAIN_GLINT * (1.0 - metal)) / maxf(metal, 0.001)
	var base := from_diffuse.lerp(from_specular, metal * metal).clamp(Vector3.ZERO, Vector3.ONE)
	material.metallic = metal
	material.albedo_color = Color(base.x, base.y, base.z, clampf(paint[3], 0.0, 1.0)).linear_to_srgb()

static func _brightness(colour: Vector3) -> float:
	return sqrt(0.299 * colour.x * colour.x + 0.587 * colour.y * colour.y + 0.114 * colour.z * colour.z)

## How much metal gives this diffuse and this specular brightness (Khronos' own conversion).
static func _metal_in(diffuse: float, specular: float, kept: float) -> float:
	if specular < PLAIN_GLINT: return 0.0
	var middle := diffuse * kept / (1.0 - PLAIN_GLINT) + specular - 2.0 * PLAIN_GLINT
	return clampf((sqrt(maxf(middle * middle - 4.0 * PLAIN_GLINT * (PLAIN_GLINT - specular), 0.0)) - middle) / (2.0 * PLAIN_GLINT), 0.0, 1.0)

## A copy of the picture a glTF texture reference points at.
static func _picture(state: GLTFState, reference: Dictionary) -> Image:
	var index := int(_number(reference, "index", -1))
	var textures := state.get_textures()
	if index < 0 or index >= textures.size(): return null
	var source: int = textures[index].src_image
	var images := state.get_images()
	if source < 0 or source >= images.size() or images[source] == null: return null
	var image := images[source].get_image()
	return null if image == null or image.is_empty() else image.duplicate()

static func _dictionary(from: Variant, key: String) -> Dictionary:
	var value: Variant = from.get(key) if from is Dictionary else null
	return value if value is Dictionary else {}

static func _number(from: Dictionary, key: String, fallback: float) -> float:
	var value: Variant = from.get(key)
	return float(value) if (value is float or value is int) and is_finite(value) else fallback

static func _numbers(from: Dictionary, key: String, fallback: Array) -> Array:
	var value: Variant = from.get(key)
	if not value is Array or value.size() != fallback.size(): return fallback
	return fallback if value.any(func(part: Variant) -> bool: return not (part is float or part is int)) else value

static func _extra(source: Dictionary) -> Dictionary:
	var extensions := _dictionary(source, "extensions")
	var pbr := _dictionary(source, "pbrMetallicRoughness")
	var gloss := _dictionary(extensions, "KHR_materials_pbrSpecularGlossiness")
	var maps := {
		"albedo": _dictionary(gloss, "diffuseTexture") if gloss.has("diffuseTexture") else _dictionary(pbr, "baseColorTexture"),
		"metal": _dictionary(gloss, "specularGlossinessTexture") if not gloss.is_empty() else _dictionary(pbr, "metallicRoughnessTexture"),
		"normal": _dictionary(source, "normalTexture"), "open": _dictionary(source, "occlusionTexture"),
		"glow": _dictionary(source, "emissiveTexture")}
	var extra := {"sets": {}, "moves": {}}
	for name in maps:
		if maps[name].is_empty(): continue
		var move := _dictionary(_dictionary(maps[name], "extensions"), "KHR_texture_transform")
		extra.sets[name] = int(_number(move, "texCoord", _number(maps[name], "texCoord", 0)))
		if not move.is_empty(): extra.moves[name] = _move(move)
	extra["open_strength"] = _number(maps.open, "strength", 1.0)
	var coat := _dictionary(extensions, "KHR_materials_clearcoat")
	extra["coat"] = clampf(_number(coat, "clearcoatFactor", 0.0), 0.0, 1.0)
	extra["coat_roughness"] = clampf(_number(coat, "clearcoatRoughnessFactor", 0.0), 0.0, 1.0)
	extra["see_through"] = clampf(_number(_dictionary(extensions, "KHR_materials_transmission"), "transmissionFactor", 0.0), 0.0, 1.0)
	var specular := _dictionary(extensions, "KHR_materials_specular")
	var ior := maxf(_number(_dictionary(extensions, "KHR_materials_ior"), "ior", 1.5), 1.0)
	var glint := Vector3.ONE * pow((ior - 1.0) / (ior + 1.0), 2.0) * clampf(_number(specular, "specularFactor", 1.0), 0.0, 1.0)
	var tint := _numbers(specular, "specularColorFactor", [1.0, 1.0, 1.0])
	glint *= Vector3(tint[0], tint[1], tint[2])
	glint = glint.clamp(Vector3.ZERO, Vector3.ONE)
	extra["glint"] = Vector4(glint.x, glint.y, glint.z, clampf(_number(specular, "specularFactor", 1.0), 0.0, 1.0))
	return extra

## KHR_texture_transform as (row u, row v, offset).
static func _move(source: Dictionary) -> Array[Vector2]:
	var size := _numbers(source, "scale", [1.0, 1.0])
	var shift := _numbers(source, "offset", [0.0, 0.0])
	var angle := _number(source, "rotation", 0.0)
	return [Vector2(cos(angle) * size[0], sin(angle) * size[1]), Vector2(-sin(angle) * size[0], cos(angle) * size[1]), Vector2(shift[0], shift[1])]

## Settles what each material is while its textures can still be read. `more` comes from `extras`,
## `lamps` tells whether the file has lights of its own. True when the model as a whole brings its
## light painted on.
static func prepare(items: Array[Dictionary], more: Dictionary, normal_maps: bool = true, lamps: bool = false) -> bool:
	var weights := _weights(items)
	var baked := 0.0
	var shaded := 0.0
	var perhaps: Array[Dictionary] = []
	for material in weights:
		var recipe: Dictionary = {"sets": {}, "moves": {}, "open_strength": 1.0, "coat": 0.0, "coat_roughness": 0.0,
			"see_through": 0.0, "glint": Vector4(PLAIN_GLINT, PLAIN_GLINT, PLAIN_GLINT, 1.0), "kind": LIT}
		recipe.merge(more.get(material, {}), true)
		for slot in BaseMaterial3D.TEXTURE_MAX:
			if slot not in KEPT_SLOTS: material.set_texture(slot, null)
		if not normal_maps or not material.normal_enabled: material.set_texture(BaseMaterial3D.TEXTURE_NORMAL, null)
		if not material.ao_enabled: material.set_texture(BaseMaterial3D.TEXTURE_AMBIENT_OCCLUSION, null)
		_settle_glow(items, material, recipe)
		if material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
			recipe.kind = UNLIT
		else:
			var mapped: bool = material.metallic_texture != null or material.roughness_texture != null
			# glTF's metal and roughness are both 1 when a file does not say, which is what a script that
			# only cares for the colour leaves behind. Nobody paints fully rough metal.
			if material.metallic > 0.99 and material.roughness > 0.99 and not mapped: material.metallic = 0.0
			shaded += weights[material]
			if recipe.kind == BAKED: baked += weights[material]
			elif not lamps and _looks_baked(material, recipe, mapped) and _unwrapped(items, material):
				baked += weights[material]
				perhaps.append(recipe)
		if recipe.kind != LIT:
			for slot in DETAIL_SLOTS: material.set_texture(slot, null)
		material.set_meta(RECIPE, recipe)
	# In a scene baked into its glow maps the dim corners are bakes too, not surfaces with a few lamps on.
	if baked > shaded * 0.5:
		for material in weights:
			var recipe: Dictionary = material.get_meta(RECIPE)
			if recipe.kind != LIT or not recipe.has("may_glow"): continue
			_take_glow(material, recipe)
			for slot in DETAIL_SLOTS: material.set_texture(slot, null)
			baked += weights[material]
	# One picture alone proves nothing: a black plastic part with a swatch for a colour has that too.
	# Whoever bakes a model bakes it whole.
	if baked <= shaded * MOSTLY: return not weights.is_empty() and shaded == 0.0
	for recipe in perhaps: recipe.kind = BAKED
	return true

## How much each material covers, by area: a door handle has more triangles than the wall it is in.
static func _weights(items: Array[Dictionary]) -> Dictionary:
	var found := {}
	var known := {}
	for item in items:
		var size := 1.0
		var above: Node = item.node
		while above is Node3D:
			size *= pow(absf(above.transform.basis.determinant()), 2.0 / 3.0)
			above = above.get_parent()
		for surface in item.mesh.get_surface_count():
			var material := _worn(item.node, item.mesh, surface)
			if not material is BaseMaterial3D: continue
			var spot := [item.mesh, surface]
			if not known.has(spot): known[spot] = _area(item.mesh, surface)
			found[material] = found.get(material, 0.0) + known[spot] * size
	return found

## Some architectural models put a finish exactly on its backing wall, or export
## two adjoining solids with both sides visible. Find overlapping, flat floor and
## wall patches in metres. Limit the work for detailed meshes and repeated props.
static func separate_layers(root: Node3D, items: Array[Dictionary]) -> void:
	var planes := {}
	var remaining := 100000
	for item in items:
		if not item.node is MeshInstance3D or item.node.skin != null: continue
		var place := Audit.to_root(item.node, root)
		var mesh := item.mesh as ArrayMesh
		if mesh == null or mesh.get_blend_shape_count() > 0: continue
		for surface in mesh.get_surface_count():
			if mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES: continue
			var material := _worn(item.node, mesh, surface) as BaseMaterial3D
			if material == null or not material.has_meta(RECIPE) or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED: continue
			if material.get_meta(RECIPE).see_through > 0.01: continue
			var arrays := Data.arrays(mesh, surface)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: Variant = arrays[Mesh.ARRAY_INDEX]
			var indexed: bool = indices != null and not indices.is_empty()
			var count: int = (indices.size() if indexed else points.size()) / 3
			for face in range(0, count, maxi(1, count / 128)):
				remaining -= 1
				if remaining < 0: break
				var at := face * 3
				var a := place * points[indices[at] if indexed else at]
				var b := place * points[indices[at + 1] if indexed else at + 1]
				var c := place * points[indices[at + 2] if indexed else at + 2]
				if (b - a).cross(c - a).length_squared() < 0.0001: continue
				var low := a.min(b).min(c)
				var high := a.max(b).max(c)
				var axis := (high - low).min_axis_index()
				if high[axis] - low[axis] > 0.00001: continue
				var key := Vector2i(axis, roundi(low[axis] * 10000.0))
				var plane: Dictionary = planes.get_or_add(key, {})
				var x := (axis + 1) % 3
				var y := (axis + 2) % 3
				var rect := Rect2(Vector2(low[x], low[y]), Vector2(high[x]-low[x], high[y]-low[y]))
				plane[material] = plane[material].merge(rect) if plane.has(material) else rect
			if remaining < 0: break
		if remaining < 0: break
	# Keep one order per material even when the same pair meet on different walls.
	var neighbours := {}
	for plane: Dictionary in planes.values():
		if plane.size() < 2 or plane.size() > 128: continue
		var materials := plane.keys()
		for i in materials.size():
			var a: Material = materials[i]
			for j in range(i):
				var b: Material = materials[j]
				if not plane[a].intersects(plane[b]): continue
				neighbours.get_or_add(a, {})[b] = true
				neighbours.get_or_add(b, {})[a] = true
	# Eight slots per side bound the bias. Even a crowded plane must not
	# pull unrelated objects through nearby surfaces.
	var layers := {}
	for material in neighbours:
		var used := {}
		for other in neighbours[material]:
			if layers.has(other): used[layers[other]] = true
		var layer := 0
		while used.has(layer) and layer < 7: layer += 1
		layers[material] = layer
		material.get_meta(RECIPE)["depth_layer"] = layer

## Close enough from some hundreds of its triangles.
static func _area(mesh: Mesh, surface: int) -> float:
	if not mesh is ArrayMesh or mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES: return 0.0
	var arrays := Data.arrays(mesh, surface)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var corners: Variant = arrays[Mesh.ARRAY_INDEX]
	var indexed: bool = corners != null and not corners.is_empty()
	var count: int = (corners.size() if indexed else points.size()) / 3
	if count == 0: return 0.0
	var step := maxi(count / 512, 1)
	var sum := 0.0
	var seen := 0
	for triangle in range(0, count, step):
		var at := triangle * 3
		var a := points[corners[at] if indexed else at]
		sum += (points[corners[at + 1] if indexed else at + 1] - a).cross(points[corners[at + 2] if indexed else at + 2] - a).length()
		seen += 1
	return sum * count / seen

## Bakes arrive in the glow as often as in the colour. A glow map that covers the whole surface is the
## picture of that surface, and showing the colour's own light under it would wash it out.
static func _settle_glow(items: Array[Dictionary], material: BaseMaterial3D, recipe: Dictionary) -> void:
	var picture := material.emission_texture
	var strength := material.emission.get_luminance() * material.emission_energy_multiplier
	if not material.emission_enabled or strength < DARK:
		material.emission_enabled = false
		material.emission_texture = null
		return
	if picture == null: return
	var seen := _glance(picture, _spots(items, material, _set_name(recipe, "glow"), recipe.moves.get("glow", [])))
	if seen.peak < DARK:
		material.emission_enabled = false
		material.emission_texture = null
		return
	if strength > 1.01 or material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED: return
	if _same_picture(picture, material.albedo_texture):
		recipe.kind = BAKED
		material.emission_enabled = false
		material.emission_texture = null
	elif seen.covered > 0.8 and seen.mean > 0.06: _take_glow(material, recipe)
	elif seen.covered > 0.2: recipe["may_glow"] = true

## Shows the glow map alone, as the baked picture it is.
static func _take_glow(material: BaseMaterial3D, recipe: Dictionary) -> void:
	recipe.kind = BAKED
	var tint := (material.emission.srgb_to_linear() * material.emission_energy_multiplier).linear_to_srgb()
	material.albedo_color = Color(tint, material.albedo_color.a)
	material.albedo_texture = material.emission_texture
	recipe.sets["albedo"] = recipe.sets.get("glow", 0)
	recipe.moves.erase("albedo")
	if recipe.moves.has("glow"): recipe.moves["albedo"] = recipe.moves.glow
	recipe["primary"] = recipe.sets.get("metal", recipe.sets.get("normal", recipe.sets.get("open", recipe.sets.get("glow", 0))))
	material.emission_enabled = false
	material.emission_texture = null

static func _same_picture(one: Texture2D, other: Texture2D) -> bool:
	if one == other: return true
	if other == null or one.get_size() != other.get_size(): return false
	return one.get_image().get_data() == other.get_image().get_data()

## Where on its picture a material is worn: places on some thousands of its triangles, several on each
## where there are few (a wall is two), and how much surface each stands for.
static func _spots(items: Array[Dictionary], material: BaseMaterial3D, uv: String, move: Array) -> PackedVector3Array:
	var found := PackedVector3Array()
	for item in items:
		var mesh := item.mesh as ArrayMesh
		if mesh == null: continue
		for surface in mesh.get_surface_count():
			if _worn(item.node, mesh, surface) != material or mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES: continue
			var arrays := Data.arrays(mesh, surface)
			var uvs := PackedVector2Array()
			if uv in ["UV", "UV2"]:
				var plain: Variant = arrays[Mesh.ARRAY_TEX_UV if uv == "UV" else Mesh.ARRAY_TEX_UV2]
				if plain != null: uvs = plain
			else:
				var packed: Variant = arrays[Mesh.ARRAY_CUSTOM0 if uv.begins_with("sets_a") else Mesh.ARRAY_CUSTOM1]
				if packed is PackedFloat32Array:
					for index in range(0 if uv.ends_with("xy") else 2, packed.size() - 1, 4): uvs.append(Vector2(packed[index], packed[index + 1]))
			if uvs.is_empty(): continue
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var corners: Variant = arrays[Mesh.ARRAY_INDEX]
			var indexed: bool = corners != null and not corners.is_empty()
			var count: int = (corners.size() if indexed else uvs.size()) / 3
			var places := clampi(1024 / maxi(count, 1), 1, 128)
			for triangle in range(0, count, maxi(count / 2048, 1)):
				var at := triangle * 3
				var a: int = corners[at] if indexed else at
				var b: int = corners[at + 1] if indexed else at + 1
				var c: int = corners[at + 2] if indexed else at + 2
				var size := (points[b] - points[a]).cross(points[c] - points[a]).length() / places
				for place in places:
					# Evenly scattered over the triangle (an additive recurrence, folded back at the far edge).
					var along := fposmod(0.5 + place * 0.7548777, 1.0)
					var across := fposmod(0.5 + place * 0.5698403, 1.0)
					if along + across > 1.0:
						along = 1.0 - along
						across = 1.0 - across
					var spot := uvs[a] + (uvs[b] - uvs[a]) * along + (uvs[c] - uvs[a]) * across
					if not move.is_empty(): spot = Vector2(move[0].dot(spot), move[1].dot(spot)) + move[2]
					found.append(Vector3(spot.x, spot.y, size))
	return found

## A quick look at a picture: its brightest spot anywhere, and over the places it is worn its average
## and how much is not black.
static func _glance(texture: Texture2D, spots: PackedVector3Array) -> Dictionary:
	var unknown := {"peak": 1.0, "mean": 0.0, "covered": 0.0}
	var image := texture.get_image()
	if image == null or image.is_empty(): return unknown
	if image.is_compressed() and image.decompress() != OK: return unknown
	image.clear_mipmaps()
	while maxi(image.get_width(), image.get_height()) >= 512 and mini(image.get_width(), image.get_height()) > 1: image.shrink_x2()
	var size := image.get_size()
	var peak := 0.0
	for y in range(0, size.y, 2):
		for x in range(0, size.x, 2):
			var light := image.get_pixel(x, y)
			peak = maxf(peak, maxf(light.r, maxf(light.g, light.b)))
	var sum := 0.0
	var lit := 0.0
	var all := 0.0
	for spot in spots:
		var light := image.get_pixel(clampi(int(fposmod(spot.x, 1.0) * size.x), 0, size.x - 1), clampi(int(fposmod(spot.y, 1.0) * size.y), 0, size.y - 1))
		var value := maxf(light.r, maxf(light.g, light.b))
		peak = maxf(peak, value)
		sum += value * spot.z
		all += spot.z
		if value > DARK: lit += spot.z
	return {"peak": peak, "mean": sum / maxf(all, 1e-12), "covered": lit / maxf(all, 1e-12)}

## One picture and nothing that says how it takes light. Not asked in a file with lamps: exporters
## leave those out unless told to, so whoever sent them meant them to light something.
static func _looks_baked(material: BaseMaterial3D, recipe: Dictionary, mapped: bool) -> bool:
	return material.albedo_texture != null and not mapped and material.normal_texture == null and material.ao_texture == null \
		and material.metallic < 0.1 and material.roughness >= MATTE and recipe.coat < 0.01 and recipe.see_through < 0.01

## Whether a material's picture is laid out once over what it covers, as bakes and scans are; one that
## repeats is a pattern, and has no light of its own.
static func _unwrapped(items: Array[Dictionary], material: BaseMaterial3D) -> bool:
	var once := Rect2(-0.01, -0.01, 1.02, 1.02)
	for item in items:
		var mesh := item.mesh as ArrayMesh
		if mesh == null: continue
		for surface in mesh.get_surface_count():
			if _worn(item.node, mesh, surface) != material: continue
			var uvs: Variant = Data.arrays(mesh, surface)[Mesh.ARRAY_TEX_UV]
			if uvs == null or uvs.is_empty(): return false
			for uv: Vector2 in uvs:
				if not once.has_point(uv * Vector2(material.uv1_scale.x, material.uv1_scale.y) + Vector2(material.uv1_offset.x, material.uv1_offset.y)): return false
	return true

static func _worn(node: Node, mesh: Mesh, surface: int) -> Material:
	var own: Material = node.get_surface_override_material(surface) if node is MeshInstance3D else null
	return own if own else mesh.surface_get_material(surface)

# ---------------------------------------------------------------------------- making the surfaces

## Puts the finished materials in place of the prepared ones. `coloured` tells whether the source's
## vertex colours are part of its look: always in glTF, in FBX only where there is no picture.
static func finish(items: Array[Dictionary], gltf: bool) -> int:
	var shaders := {}
	var made := {}
	var painted := {}
	for item in items:
		var node: Node = item.node
		var mesh: Mesh = item.mesh
		for surface in mesh.get_surface_count():
			var source := _worn(node, mesh, surface) as BaseMaterial3D
			if source == null or not source.has_meta(RECIPE): continue
			var spot := [mesh, surface]
			if not painted.has(spot): painted[spot] = (gltf or source.albedo_texture == null) and _painted(mesh, surface)
			var bumpy: bool = source.normal_texture != null and mesh is ArrayMesh and mesh.surface_get_format(surface) & Mesh.ARRAY_FORMAT_TANGENT
			# Drawn lines face nowhere: there is no light on them, only their own colour.
			var flat: bool = mesh is ArrayMesh and not (mesh.surface_get_format(surface) & Mesh.ARRAY_FORMAT_NORMAL)
			var key := [source, painted[spot], bumpy, flat]
			if not made.has(key): made[key] = _make(source, painted[spot], bumpy, shaders, flat)
			if node is MeshInstance3D and node.get_surface_override_material(surface): node.set_surface_override_material(surface, made[key])
			else: mesh.surface_set_material(surface, made[key])
		if node is MeshInstance3D and node.material_override is BaseMaterial3D and node.material_override.has_meta(RECIPE):
			var key := [node.material_override, false, false, false]
			if not made.has(key): made[key] = _make(node.material_override, false, false, shaders)
			node.material_override = made[key]
	return made.size()

## Vertex colours that are there to be seen: an all-black set is a leftover of some other use.
static func _painted(mesh: Mesh, surface: int) -> bool:
	if not mesh is ArrayMesh or not (mesh.surface_get_format(surface) & Mesh.ARRAY_FORMAT_COLOR): return false
	var colours: Variant = Data.arrays(mesh, surface)[Mesh.ARRAY_COLOR]
	if colours == null or colours.is_empty(): return false
	for index in range(0, colours.size(), maxi(colours.size() / 4096, 1)):
		var colour: Color = colours[index]
		if maxf(colour.r, maxf(colour.g, colour.b)) > DARK: return true
	return false

## The reader puts the set the colour uses in UV and one other in UV2; the rest from set 2 up are in
## the custom channels, in their own order.
static func _set_name(recipe: Dictionary, name: String) -> String:
	var sets: Dictionary = recipe.sets
	var first := 0
	for owner in ["albedo", "metal", "normal", "open", "glow"]:
		if sets.has(owner):
			first = sets[owner]
			break
	first = recipe.get("primary", first)
	var second := 0 if first != 0 else 1
	for owner in ["glow", "open"]:
		if sets.get(owner, first) != first: second = sets[owner]
	var wanted: int = sets.get(name, first)
	if wanted == second and wanted != first: return "UV2"
	return {2: "sets_a.xy", 3: "sets_a.zw", 4: "sets_b.xy", 5: "sets_b.zw"}.get(wanted, "UV") if wanted != first else "UV"

static func _channel(channel: int) -> String:
	return ["r", "g", "b", "a"][channel] if channel < 4 else "g"

static func _make(source: BaseMaterial3D, painted: bool, bumpy: bool, shaders: Dictionary, flat: bool = false) -> ShaderMaterial:
	var recipe: Dictionary = source.get_meta(RECIPE)
	var kind: String = UNLIT if flat else recipe.kind
	# A Vector4, as the uniform is: when a material is saved, the engine throws away a value whose type
	# is not the uniform's own, and a cached scene came back with every plain colour white.
	var colour := source.albedo_color
	var values := {"level": Vector4(1, 1, 1, 0), "albedo_color": Vector4(colour.r, colour.g, colour.b, colour.a)}
	var uniforms := ""
	var sampled := {}
	var filter := "filter_nearest_mipmap" if source.texture_filter in [BaseMaterial3D.TEXTURE_FILTER_NEAREST, BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS, BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC] else "filter_linear_mipmap"
	var repeat := "repeat_enable" if source.texture_repeat else "repeat_disable"
	# One line of shader reads each map; maps shared by several slots (glTF packs three into one) are read once.
	var code := ""
	for entry in [["albedo", source.albedo_texture], ["metal", source.metallic_texture], ["rough", source.roughness_texture],
			["normal", source.normal_texture if bumpy else null], ["open", source.ao_texture], ["glow", source.emission_texture]]:
		var name: String = entry[0]
		if entry[1] == null: continue
		var uv := _set_name(recipe, "metal" if name == "rough" else name)
		var move: Array = recipe.moves.get("metal" if name == "rough" else name, [])
		if recipe.sets.is_empty() and (source.uv1_scale != Vector3.ONE or source.uv1_offset != Vector3.ZERO):
			move = [Vector2(source.uv1_scale.x, 0), Vector2(0, source.uv1_scale.y), Vector2(source.uv1_offset.x, source.uv1_offset.y)]
		var reading := [entry[1], uv, move]
		if sampled.has(reading):
			code += "\tvec4 %s_texel = %s_texel;\n" % [name, sampled[reading]]
			continue
		sampled[reading] = name
		uniforms += "uniform sampler2D %s_map : %s, %s, %s;\n" % [name, "hint_normal" if name == "normal" else "hint_default_white", filter, repeat]
		values[name + "_map"] = entry[1]
		if not move.is_empty():
			uniforms += "uniform vec4 %s_turn;\nuniform vec2 %s_shift;\n" % [name, name]
			values[name + "_turn"] = Vector4(move[0].x, move[0].y, move[1].x, move[1].y)
			values[name + "_shift"] = move[2]
			uv = "vec2(dot({0}_turn.xy, {1}), dot({0}_turn.zw, {1})) + {0}_shift".format([name, uv])
		code += "\tvec4 %s_texel = texture(%s_map, %s);\n" % [name, name, uv]
	var vertex := ""
	for spare in [["sets_a", "CUSTOM0"], ["sets_b", "CUSTOM1"]]:
		if not code.contains(spare[0]): continue
		uniforms += "varying vec4 %s;\n" % spare[0]
		vertex += "\t%s = %s;\n" % spare
	if kind == LIT: vertex += ROOM_VERTEX

	var see_through: bool = recipe.see_through > 0.01 and kind == LIT
	var blended := see_through or source.transparency in [BaseMaterial3D.TRANSPARENCY_ALPHA, BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS, BaseMaterial3D.TRANSPARENCY_ALPHA_HASH]
	if recipe.has("depth_layer") and not blended:
		uniforms += "uniform highp float depth_layer;\n"
		values["depth_layer"] = float(recipe.depth_layer)
		vertex += LAYER_VERTEX
	if not vertex.is_empty(): vertex = "void vertex() {\n%s}\n" % vertex
	code += "\tvec3 paint = to_linear(albedo_color.rgb%s)%s;\n" % [" * albedo_texel.rgb" if source.albedo_texture else "", " * COLOR.rgb" if painted else ""]
	# How much of the surface is there at all, apart from how well one sees through it.
	code += "\tfloat there = %s%s;\n" % ["albedo_texel.a" if source.albedo_texture else "1.0", " * COLOR.a" if painted else ""]
	if source.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		uniforms += "uniform float cutoff;\n"
		values["cutoff"] = source.alpha_scissor_threshold
		code += "\tif (there * albedo_color.a < cutoff) discard;\n"
	code += "\tvec3 glow = vec3(0.0);\n"
	if source.emission_enabled:
		uniforms += "uniform vec3 glow_color;\n"
		var glow := source.emission.srgb_to_linear() * source.emission_energy_multiplier
		values["glow_color"] = Vector3(glow.r, glow.g, glow.b)
		code += "\tglow = glow_color%s;\n" % (" * to_linear(glow_texel.rgb)" if source.emission_texture else "")

	var modes: Array[String] = []
	modes.append(["cull_back", "cull_front", "cull_disabled"][source.cull_mode])
	if source.blend_mode == BaseMaterial3D.BLEND_MODE_ADD: modes.append("blend_add")
	if source.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS: modes.append("depth_prepass_alpha")
	var alpha := "\tALPHA = there * albedo_color.a;\n" if blended else ""
	if kind == UNLIT:
		modes.append("unshaded")
		code += "\tALBEDO = %s;\n%s" % [_output("paint + glow"), alpha]
	else:
		modes.append("ambient_light_disabled")
		if kind == BAKED:
			modes.append("specular_disabled")
			code += BAKED_BODY.replace("LIGHT_FROM_ABOVE", "%.3f" % _light_on(Vector3.UP)) + alpha
			code += "\tEMISSION = %s;\n" % _output("shown")
		else:
			uniforms += "uniform float metallic;\nuniform float roughness;\nuniform vec4 glint;\nuniform vec2 mirror = vec2(1.0, 0.0);\n"
			values.merge({"metallic": source.metallic, "roughness": source.roughness, "glint": recipe.glint})
			code += "\tfloat metal = metallic%s;\n" % (" * metal_texel." + _channel(source.metallic_texture_channel) if source.metallic_texture else "")
			code += "\tfloat rough = roughness%s;\n" % (" * rough_texel." + _channel(source.roughness_texture_channel) if source.roughness_texture else "")
			code += "\tfloat open = 1.0;\n"
			if source.ao_texture:
				uniforms += "uniform float open_strength;\n"
				values["open_strength"] = recipe.open_strength
				code += "\topen = mix(1.0, open_texel.%s, open_strength);\n" % _channel(source.ao_texture_channel)
			code += "\tvec3 body = NORMAL;\n\tvec3 normal = NORMAL;\n"
			if bumpy:
				uniforms += "uniform float normal_scale;\n"
				values["normal_scale"] = source.normal_scale
				# Two channels say it all, and on a headset only two are stored.
				code += "\tvec2 lean = normal_texel.rg * 2.0 - 1.0;\n\tfloat rise = sqrt(max(1.0 - dot(lean, lean), 0.0));\n" \
					+ "\tnormal = normalize((TANGENT * lean.x + BINORMAL * lean.y) * normal_scale + NORMAL * rise);\n\tNORMAL = normal;\n"
			code += LIT_BODY
			if recipe.coat > 0.01:
				uniforms += "uniform float coat;\nuniform float coat_roughness;\n"
				values.merge({"coat": recipe.coat, "coat_roughness": recipe.coat_roughness})
				code += COAT_BODY
			if see_through:
				uniforms += "uniform float see_through;\n"
				values["see_through"] = recipe.see_through
				code += "\tfloat blocks = 1.0 - see_through * max(paint.r, max(paint.g, paint.b));\n\tmatte *= 1.0 - see_through;\n"
			elif blended: code += "\tfloat blocks = albedo_color.a;\n\tmatte *= blocks;\n"
			code += GLASS_BODY if blended else "\tvec3 shown = matte + gloss + glow;\n"
			code += "\tEMISSION = %s;\n" % _output("rolled_off(shown)")
	var text := HEADER.replace("MODES", ", ".join(modes)) + uniforms
	if kind != UNLIT: text += STUDIO_CODE.replace("LAST_LEVEL", "%.1f" % (_levels - 1)).replace("DIFFUSE_LIGHT", _diffuse_code())
	if kind == LIT: text += Light.DECLARATIONS
	text += vertex + "void fragment() {\n" + code + "}\n"
	if not shaders.has(text):
		shaders[text] = Shader.new()
		shaders[text].code = text
	var material := ShaderMaterial.new()
	material.shader = shaders[text]
	material.resource_name = source.resource_name
	material.render_priority = source.render_priority
	material.set_meta(KIND, kind)
	if source.has_meta(Light.NOTE): material.set_meta(Light.NOTE, source.get_meta(Light.NOTE))
	for name in values: material.set_shader_parameter(name, values[name])
	return material

## The Compatibility renderer shows what a shader gives it as it is; the others expect linear light.
static func _output(shown: String) -> String:
	if RenderingServer.get_current_rendering_method() in ["forward_plus", "mobile"]: return "pow(to_display(%s) * level.z, vec3(2.2))" % shown
	return "to_display(%s) * level.z" % shown

static func _light_on(normal: Vector3) -> float:
	var d := _diffuse
	return d[0] + d[1] * normal.y + d[2] * normal.z + d[3] * normal.x + d[4] * normal.x * normal.y + d[5] * normal.y * normal.z \
		+ d[6] * normal.z * normal.z + d[7] * normal.x * normal.z + d[8] * (normal.x * normal.x - normal.y * normal.y)

static func _diffuse_code() -> String:
	return "%.5f + n.y * (%.5f + %.5f * n.x + %.5f * n.z - %.5f * n.y) + n.x * (%.5f + %.5f * n.x + %.5f * n.z) + n.z * (%.5f + %.5f * n.z)" % [
		_diffuse[0], _diffuse[1], _diffuse[4], _diffuse[5], _diffuse[8], _diffuse[3], _diffuse[8], _diffuse[7], _diffuse[2], _diffuse[6]]

const HEADER := """shader_type spatial;
render_mode MODES;
uniform vec4 albedo_color = vec4(1.0);
// Ambient, mirrored, the dimming over all, form: see set_light.
uniform vec4 level = vec4(1.0, 1.0, 1.0, 0.0);
vec3 to_linear(vec3 c) { return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878); }
vec3 to_display(vec3 c) { return max(1.055 * pow(max(c, vec3(0.0)), vec3(0.416666667)) - 0.055, vec3(0.0)); }
"""
const STUDIO_CODE := """global uniform samplerCube scene_studio : filter_linear_mipmap;
global uniform vec2 scene_studio_turn;
vec3 in_studio(vec3 view_direction, mat4 to_world) {
	vec3 d = (to_world * vec4(view_direction, 0.0)).xyz;
	return vec3(scene_studio_turn.x * d.x - scene_studio_turn.y * d.z, d.y, scene_studio_turn.y * d.x + scene_studio_turn.x * d.z);
}
float studio_light(vec3 n) { return DIFFUSE_LIGHT; }
float studio_seen(vec3 d, float rough) { return textureLod(scene_studio, d, rough * LAST_LEVEL).r; }
// The brightest reflections run past white: they ease into it instead of ending in a flat patch.
vec3 rolled_off(vec3 c) {
	float peak = max(c.r, max(c.g, c.b));
	return peak <= 0.7 ? c : c * ((0.7 + 0.3 * (1.0 - exp((0.7 - peak) / 0.3))) / peak);
}
"""
const BAKED_BODY := """	float above = studio_light(in_studio(NORMAL, INV_VIEW_MATRIX)) / LIGHT_FROM_ABOVE;
	vec3 shown = paint * (level.x * mix(1.0, above, level.w) * (1.0 - min(max(glow.r, max(glow.g, glow.b)), 1.0))) + glow;
	ALBEDO = to_display(paint);
	METALLIC = 0.0;
	ROUGHNESS = 1.0;
"""
## Karis' analytic form of the split sum, with the light rough metal passes between its own facets
## put back. Roughness grows where the normal turns within a pixel, or highlights would glitter.
const LIT_BODY := """	vec3 turn_x = dFdx(normal), turn_y = dFdy(normal);
	rough = clamp(rough, 0.0, 1.0);
	rough = sqrt(sqrt(min(rough * rough * rough * rough + min(0.5 * (dot(turn_x, turn_x) + dot(turn_y, turn_y)), 0.18), 1.0)));
	float facing = clamp(abs(dot(normal, VIEW)), 0.001, 1.0);
	float unlit_by_itself = 1.0 - min(max(glow.r, max(glow.g, glow.b)), 1.0);
	vec4 fit = rough * vec4(-1.0, -0.0275, -0.572, 0.022) + vec4(1.0, 0.0425, 1.04, -0.04);
	float grazing = min(fit.x * fit.x, exp2(-9.28 * facing)) * fit.x + fit.y;
	vec2 split = vec2(-1.04, 1.04) * grazing + fit.zw;
	split.y *= mix(glint.w, 1.0, metal);
	vec3 head_on = mix(glint.rgb, paint, metal);
	vec3 mirrors = head_on * split.x + split.y;
	mirrors *= 1.0 + head_on * (1.0 / (split.x + split.y) - 1.0);
	vec3 gloss, matte;
#ifdef ROOM_LIT
	mat3 to_room = mat3(scene_room) * mat3(INV_VIEW_MATRIX);
	float near_as_bright = 1.0;
	if (room_gain.b > 0.0) {
		vec3 room_body = normalize(to_room * body), room_normal = normalize(to_room * normal);
		vec3 leans;
		vec3 soft = room_light(room_spot + room_body * (dot(abs(room_body), vec3(1.0)) * room_from.w), leans);
		float sunny = dot(room_body, sun_to.xyz) > 0.0 ? max(dot(room_normal, sun_to.xyz), 0.0) : 0.0;
		if (sunny > 0.0) sunny *= sun_there(room_spot + room_body * 0.02);
		// The picture is of the room of the entry: a dark place elsewhere mirrors less.
		near_as_bright = clamp(dot(soft, vec3(0.6, 1.2, 0.2)), 0.1, 1.0);
		gloss = room_gain * mirrors * (room_seen(normalize(to_room * reflect(-VIEW, normal)), rough) * (open * near_as_bright) + sun_colour * (sunny * sun_glare(room_normal, normalize(to_room * VIEW), rough))) * unlit_by_itself;
		matte = room_gain * paint * (1.0 - metal) * (1.0 - mirrors) * ((soft * max(1.0 + 2.0 * dot(leans, room_normal), 0.12) * open + sun_colour * sunny) * unlit_by_itself);
	} else {
#endif
		gloss = mirrors * (studio_seen(in_studio(reflect(-VIEW, normal), INV_VIEW_MATRIX), max(rough, mirror.y * (1.0 - 0.6 * metal))) * level.y * mix(mirror.x, 1.0, metal) * open * unlit_by_itself);
		matte = paint * (1.0 - metal) * (1.0 - mirrors) * (mix(1.0, studio_light(in_studio(normal, INV_VIEW_MATRIX)), level.w) * level.x * open * unlit_by_itself);
#ifdef ROOM_LIT
	}
#endif
	ALBEDO = to_display(paint);
	METALLIC = metal;
	ROUGHNESS = rough;
"""
const COAT_BODY := """	float coated = coat * (0.04 + 0.96 * pow(1.0 - clamp(abs(dot(body, VIEW)), 0.0, 1.0), 5.0));
	matte *= 1.0 - coated;
#ifdef ROOM_LIT
	if (room_gain.b > 0.0) {
		gloss = gloss * (1.0 - coated) + room_gain * room_seen(normalize(to_room * reflect(-VIEW, body)), coat_roughness) * (coated * open * near_as_bright);
	} else {
#endif
		gloss = gloss * (1.0 - coated) + vec3(coated * studio_seen(in_studio(reflect(-VIEW, body), INV_VIEW_MATRIX), max(coat_roughness, mirror.y)) * level.y * mirror.x * open);
#ifdef ROOM_LIT
	}
#endif
"""
## Reverse Z: give coplanar solids distinct depths without moving the model,
## its room lighting or its collision surface. A front beats a double-sided back.
const LAYER_VERTEX := """	highp vec4 eye = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	highp vec4 clip = PROJECTION_MATRIX * eye;
	highp float layer = 7.0 - depth_layer;
	if (dot(MODELVIEW_NORMAL_MATRIX * NORMAL, eye.xyz) > 0.0) layer += 8.0;
	clip.z -= layer * 0.000001;
	POSITION = clip;
"""
## Where on the scene a point is, whatever way the scene has been turned: its light is laid out there.
const ROOM_VERTEX := """#ifdef ROOM_LIT
	room_spot = (scene_room * (MODEL_MATRIX * vec4(VERTEX, 1.0))).xyz;
#endif
"""
## Glass keeps its reflections however clear it is.
const GLASS_BODY := """	float glare = clamp(max(gloss.r, max(gloss.g, gloss.b)), 0.0, 1.0);
	float covers = max(blocks + (1.0 - blocks) * glare, 0.001);
	vec3 shown = (matte + gloss + glow) / covers;
	ALPHA = there * covers;
"""
