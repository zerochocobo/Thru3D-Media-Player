extends RefCounted
## User-supplied scenes (glTF/GLB, FBX, Unity scene bundles) as viewing environments. Self-contained: nothing here is
## referenced by the built-in cinema or beach paths.
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Audit := preload("res://scripts/scene_import/scene_import_audit.gd")
const Layout := preload("res://scripts/scene_import/scene_import_layout.gd")
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Unity := preload("res://scripts/scene_import/scene_import_unity.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const FbxNotes := preload("res://scripts/scene_import/scene_import_fbx.gd")
const GltfViews := preload("res://scripts/scene_import/scene_import_gltf.gd")
const Data := preload("res://scripts/scene_import/scene_mesh_data.gd")
const Units := preload("res://scripts/scene_import/scene_import_units.gd")
const Fit := preload("res://scripts/scene_import/scene_import_fit.gd")
const Room := preload("res://scripts/scene_import/scene_import_room.gd")
const Light := preload("res://scripts/scene_import/scene_light.gd")
const Library := preload("res://scripts/scene_import/scene_import_library.gd")
const Gaussian := preload("res://scripts/scene_import/scene_import_gaussian.gd")
const MAX_JSON_BYTES := 64 * 1024 * 1024
const MAX_SIDECAR_BYTES := 64 * 1024
const MAX_NODES := 100000
const MAX_STORED_TRIANGLES := 8000000
## How the scene's own lights are scaled (see _level); the controller reads LIGHT_ENERGY to dim them.
const LAMP_LEVEL := 0.5
const LAMP_REACH := 2.0
const LAMP_FLOOR := 0.02
const SUN_LEVEL := 1.0
## How strongly lamps show in what is glossy: metal has nothing else to answer them with.
const LAMP_GLOSS := 0.5
const LIGHT_ENERGY := &"scene_light_energy"

## Set on Android to the plugin's ETC2 encoder: (rgba mip chain, width, height, alpha) -> encoded
## mip chain, empty on failure. Without it decoded textures stay uncompressed (four times larger).
static var texture_encoder: Callable
## The same for normal maps: (rgba mip chain, width, height) -> two-channel EAC mip chain.
static var normal_encoder: Callable

signal finished(result: Dictionary)
var _task := -1
static var _active := {}
var _progress_lock := Mutex.new()
var light_folder := ""
var _stage := ""
var _fraction := -1.0

## Where the load has got to, for whoever is waiting: a stage name and how far through it
## (0..1, or -1 when the stage cannot say). Safe to call while the worker runs.
func progress() -> Dictionary:
	_progress_lock.lock()
	var state := {"stage": _stage, "fraction": _fraction}
	_progress_lock.unlock()
	return state

func _report(stage: String, fraction: float = -1.0) -> void:
	_progress_lock.lock()
	_stage = stage
	_fraction = fraction
	_progress_lock.unlock()

## Background load; `finished` fires on the main thread. One load at a time; call from the main thread.
## A cached scene is read by the engine's loader threads, anything else is imported on a worker.
func start(path: String, tier: String, options: Dictionary = {}) -> void:
	# The library card can refresh before the worker receives its first time slice.
	_report("Loading scene")
	Unity.ensure_globals()
	Surface.ensure_globals()
	# Callables do not keep a RefCounted alive; the task must outlive the caller's variable.
	_active[get_instance_id()] = self
	var cache_dir: String = options.get("cache_dir", Cache.ROOT)
	var entry_key := _cache_key(path, tier, options)
	light_folder = Cache.light_folder(entry_key, cache_dir)
	if Cache.has(entry_key, cache_dir):
		var cached := _as_known(await Cache.restore_async(entry_key, cache_dir), options, light_folder)
		if cached:
			finished.emit({"root": cached, "info": cached.get_meta(Cache.META), "cached": true})
			_release.call_deferred(get_instance_id())
			return
	# Worker imports never restore from the cache themselves (see Cache.restore).
	var worker_options := options.duplicate()
	worker_options["restore"] = false
	_task = WorkerThreadPool.add_task(func() -> void: _complete.call_deferred(load_scene(path, tier, worker_options)))

func _complete(result: Dictionary) -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	finished.emit(result)
	_release.call_deferred(get_instance_id())

static func _release(id: int) -> void:
	_active.erase(id)

static func _cache_key(path: String, tier: String, options: Dictionary) -> String:
	if not options.get("use_cache", true) or Library.is_gaussian(path): return ""
	return Cache.key(path, Cache.viewer_tier(tier) if options.get("model_animations", false) else tier)

## A kept scene read with another unit than the one now known has to be read again, and so does one
## that was told its unit when it is to be worked out, or that knows nothing of its room when that is wanted.
static func _as_known(cached: Node3D, options: Dictionary, folder: String) -> Node3D:
	if cached == null: return null
	var info: Dictionary = cached.get_meta(Cache.META, {})
	var known: bool = is_equal_approx(float(options.unit), float(info.get("unit", 1.0))) if options.has("unit") else not info.get("unit_told", false)
	# Rebuild old automatically lit rooms once, leaving all other cached scenes alone.
	if info.get("light", {}).has("surfaces") and Light.available(Unity.unpacker_executable):
		# Windows may evict its cache independently of the portable catalogue.
		if not info.light.has("relight") or (info.light.relight and not FileAccess.file_exists(folder.path_join("room.t3sl"))):
			known = false
	if known and (info.has("room") or not options.get("room", false)):
		Light.apply(cached)
		return cached
	cached.free()
	return null

## Returns {root, info, cached} or {error}. `info` is also stored on the root as metadata.
## Options: limits, cache_dir, use_cache, cull, model_animations (preserve GLB rig and morph tracks),
## unit (what one unit of the file is in metres, when that is known and not to be worked out),
## entry (where the viewer enters instead of the spot found here), room (a kept scene has to know its room).
func load_scene(path: String, tier: String, options: Dictionary = {}) -> Dictionary:
	if Library.is_gaussian(path):
		_report("Reading model")
		return Gaussian.read(path, tier, float(options.get("scene_size", 1.0)))
	Unity.ensure_globals()
	Surface.ensure_globals()
	var limits: Dictionary = options.get("limits", Budget.limits(tier))
	var cache_dir: String = options.get("cache_dir", Cache.ROOT)
	var use_cache: bool = options.get("use_cache", true)
	var unity := Unity.is_bundle(path)
	var problem := _preflight_bundle(path, limits) if unity else _preflight(path, limits)
	if not problem.is_empty(): return {"error": problem}
	var entry_key := _cache_key(path, tier, options)
	if use_cache and options.get("restore", true):
		var cached := _as_known(Cache.restore(entry_key, cache_dir), options, Cache.light_folder(entry_key, cache_dir))
		if cached: return {"root": cached, "info": cached.get_meta(Cache.META), "cached": true}
	# Each source ends as the same thing: a detached tree plus what was done to fit the tier.
	_report("Unpacking scene" if unity else "Reading model")
	var source := Unity.new().read(path, limits, cache_dir.path_join("work")) if unity else _read_model(path, limits, options)
	if source.has("error"): return {"error": source.error}
	_report("Preparing scene")
	var root: Node3D = source.root
	var actions: Dictionary = source.actions
	var stats := Audit.audit(root)
	var layout := Layout.resolve(root, stats.bounds, _sidecar(path))
	if options.get("cull", true) and _over(stats, limits):
		var stand := (layout.spawn as Transform3D).origin
		if not unity:
			actions.merge(Fit.fit(root, stand, limits, func(done: float) -> void: _report("Preparing scene", done)))
			stats = Audit.audit(root)
		# Everything in a scene is shown, slowly if it has to be; only what no headset could draw is left out.
		var bearable: Dictionary = limits if unity else Budget.bearable(limits)
		if _over(stats, bearable):
			actions.meshes_culled += _cull(root, stand, bearable)
			stats = Audit.audit(root)
	var room := {}
	if options.get("cull", true):
		var core := Layout.core_of(Audit.drawables(root), stats.bounds)
		var entry: Vector3 = options.get("entry", Vector3.INF)
		room = Room.solid(root, entry if core.grow(Layout.CORE_MARGIN).has_point(entry) else (layout.spawn as Transform3D).origin, core)
	var light := {}
	if source.get("lightless", false) and options.get("cull", true) and layout.source != "outside":
		_report("Lighting scene")
		light = Light.light(root, layout, Layout.core_of(Audit.drawables(root), stats.bounds), limits.light, cache_dir.path_join("work"),
			Unity.unpacker_executable, Cache.light_folder(entry_key, cache_dir))
	Light.release(root)
	Data.release(root)
	var over: Array[String] = []
	for name in ["triangles", "batches", "texture_bytes"]:
		if int(stats[name]) > int(limits[name]): over.append(name)
	var info := {"version": Cache.VERSION, "tier": tier, "name": path.get_file(), "stats": stats,
		"layout": layout, "actions": actions, "over_budget": over, "source": "unity" if unity else "fbx" if _fbx(path) else "gltf",
		"sky": source.get("sky"), "warnings": source.get("warnings", []), "unit": source.get("unit", 1.0), "unit_told": options.has("unit"), "room": room, "light": light}
	root.set_meta(Cache.META, info)
	if use_cache:
		_report("Saving scene")
		Cache.store(entry_key, root, {"name": info.name, "tier": tier, "triangles": stats.triangles,
			"batches": stats.batches, "texture_bytes": stats.texture_bytes, "over_budget": over}, cache_dir)
	Light.apply(root)
	return {"root": root, "info": info, "cached": false}

static func _fbx(path: String) -> bool:
	return path.get_extension().to_lower() == "fbx"

## glTF and FBX come through the engine's two readers and leave as the same tree.
func _read_model(path: String, limits: Dictionary, options: Dictionary = {}) -> Dictionary:
	var fbx := _fbx(path)
	var model_animations: bool = options.get("model_animations", false)
	var document: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
	var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	if not fbx: GltfViews.attach(state)
	var result := document.append_from_file(path, state)
	if result != OK: return {"error": "Model could not be loaded (%s)" % error_string(result)}
	var root := document.generate_scene(state) as Node3D
	if root == null: return {"error": "Model contains no 3D scene"}
	# FBX has no header to count from: its size is only known once it is read.
	if fbx and int(Audit.audit(root).triangles) > MAX_STORED_TRIANGLES:
		root.free()
		return {"error": "Scene is too detailed for this headset"}
	Data.hold(state)
	# A thing put into a scene is resized as it arrives; a place has to be right from the start.
	var unit := float(options.get("unit", 1.0))
	if options.get("cull", true) and not options.has("unit") and _sidecar(path).is_empty() and root.find_children("thru3d_*", "", true, false).is_empty():
		unit = Units.guess(root, Audit.drawables(root))
	root = Units.apply(root, unit)
	var actions := {"lights_removed": _strip(root, int(limits.lights), fbx, model_animations), "meshes_culled": 0}
	var lightless := false
	var items := Audit.drawables(root)
	# The player's own drawings carry their looks in named plain materials (see doodle_effects.gd).
	var drawing := not fbx and str(Surface._dictionary(state.json, "asset").get("generator", "")).begins_with("Thru3D Drawing")
	if fbx: _take_notes(state, FbxNotes.surfaces(path))
	if drawing: _plain(items)
	else:
		var lamps := root.find_children("*", "Light3D", true, false)
		var baked: bool = Surface.prepare(items, {} if fbx else Surface.extras(state), bool(limits.get("normal_maps", true)), not lamps.is_empty())
		# The lamps a bake was made with can stay in the file. Their light is in the pictures already.
		for lamp in lamps if baked else ([] as Array[Node]):
			_detach(lamp)
			actions.lights_removed += 1
		# Neither painted on nor put in by its maker: the light has to be worked out.
		lightless = not baked and lamps.is_empty() and options.get("cull", true) and limits.has("light") and Light.available(Unity.unpacker_executable)
		if options.get("cull", true): Surface.separate_layers(root, items)
		if lightless: Light.note(items, Surface.RECIPE)
	_report("Processing textures")
	actions.merge(_fit_textures(items, limits))
	actions.textures_compressed = _compress_textures(items)
	if not drawing: actions.surfaces = Surface.finish(items, not fbx)
	return {"root": root, "actions": actions, "unit": unit, "lightless": lightless}

## Metal and roughness the engine's FBX reader leaves out, by material name.
static func _take_notes(state: GLTFState, notes: Dictionary) -> void:
	for material in state.get_materials():
		if not material is BaseMaterial3D or not notes.has(material.resource_name): continue
		if material.metallic_texture != null or material.roughness_texture != null: continue
		material.metallic = notes[material.resource_name].x
		material.roughness = notes[material.resource_name].y

func _plain(items: Array[Dictionary]) -> void:
	for material in Audit.materials(items):
		if not material is BaseMaterial3D: continue
		material.metallic = 0.0
		material.roughness = 1.0
		if not material.emission_enabled: continue
		# A surface that lights itself would wash out with the player's ambient on top:
		# occlusion takes off the ambient it already supplies and leaves the screen's light alone.
		var own := clampf(material.emission.get_luminance() * material.emission_energy_multiplier, 0.0, 1.0)
		var shade := Image.create(1, 1, false, Image.FORMAT_R8)
		shade.set_pixel(0, 0, Color(1.0 - own, 0, 0))
		material.ao_enabled = true
		material.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		material.ao_texture = ImageTexture.create_from_image(shade)

## Every texture once, with how it is used: `detail` only shapes the light, `normal` is stored its
## own way, `alpha` can show.
static func _texture_uses(items: Array[Dictionary]) -> Dictionary:
	var uses := {}
	for material in Audit.materials(items):
		if not material is BaseMaterial3D: continue
		for slot in BaseMaterial3D.TEXTURE_MAX:
			var texture: Texture2D = material.get_texture(slot)
			if texture == null: continue
			var use: Dictionary = uses.get_or_add(texture, {"detail": true, "normal": true, "alpha": false})
			if slot not in Surface.DETAIL_SLOTS: use.detail = false
			if slot != BaseMaterial3D.TEXTURE_NORMAL: use.normal = false
			if slot == BaseMaterial3D.TEXTURE_ALBEDO and material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED: use.alpha = true
	return uses

static func _replace_textures(items: Array[Dictionary], replaced: Dictionary) -> void:
	for material in Audit.materials(items):
		if not material is BaseMaterial3D: continue
		for slot in BaseMaterial3D.TEXTURE_MAX:
			var texture: Texture2D = material.get_texture(slot)
			if texture != null and replaced.get(texture, texture) != texture: material.set_texture(slot, replaced[texture])

## Sizes the textures so that what will be stored (compressed or not) keeps to the budget. The maps
## that only shape the light are half the colour's size to begin with and give way first.
func _fit_textures(items: Array[Dictionary], limits: Dictionary) -> Dictionary:
	var uses := _texture_uses(items)
	var edge := int(limits.texture_size)
	var detail := edge / 2
	while edge > 256 and _stored_bytes(uses, edge, detail) > int(limits.texture_bytes):
		# The maps that only shape the light give way first: colours stay as sharp as they can be.
		if detail > 256: detail /= 2
		else: edge /= 2
	var counts := {"textures_resized": 0, "textures_kept_compressed": 0, "texture_size": edge}
	var replaced := {}
	for texture in uses: replaced[texture] = _shrunk(texture, detail if uses[texture].detail else edge, counts, uses[texture].normal)
	_replace_textures(items, replaced)
	return counts

static func _stored_bytes(uses: Dictionary, edge: int, detail: int) -> int:
	var total := 0.0
	for texture: Texture2D in uses:
		var use: Dictionary = uses[texture]
		var size := Vector2(texture.get_size())
		var shrink := minf(1.0, (detail if use.detail else edge) / maxf(size.x, size.y))
		# Without an encoder they stay in the format they came in, as the audit counts them.
		if texture_encoder.is_null(): total += Audit.texture_bytes(texture) * shrink * shrink
		else: total += size.x * size.y * shrink * shrink * (1.0 if use.normal or use.alpha else 0.5) * 4.0 / 3.0
	return int(total)

## Decoded textures to ETC2 through the platform encoder, when there is one.
func _compress_textures(items: Array[Dictionary]) -> int:
	if texture_encoder.is_null(): return 0
	var uses := _texture_uses(items)
	var replaced := {}
	var count := 0
	for texture in uses:
		_report("Compressing textures", float(replaced.size()) / uses.size())
		replaced[texture] = _compressed(texture, uses[texture])
		if replaced[texture] != texture: count += 1
	_replace_textures(items, replaced)
	return count

static func _compressed(texture: Texture2D, use: Dictionary) -> Texture2D:
	var image := texture.get_image()
	if image == null or image.is_empty() or image.is_compressed(): return texture
	var width := image.get_width() - image.get_width() % 4
	var height := image.get_height() - image.get_height() % 4
	if width < 4 or height < 4: return texture
	var normal: bool = use.normal and not normal_encoder.is_null()
	var alpha: bool = use.alpha and image.detect_alpha() != Image.ALPHA_NONE
	image.convert(Image.FORMAT_RGBA8)
	if width != image.get_width() or height != image.get_height(): image.resize(width, height, Image.INTERPOLATE_BILINEAR)
	image.generate_mipmaps(use.normal)
	var encoded: Variant = normal_encoder.call(image.get_data(), width, height) if normal else texture_encoder.call(image.get_data(), width, height, alpha)
	if not encoded is PackedByteArray or encoded.is_empty(): return texture
	var packed := Image.create_from_data(width, height, true, Image.FORMAT_ETC2_RG11 if normal else Image.FORMAT_ETC2_RGBA8 if alpha else Image.FORMAT_ETC2_RGB8, encoded)
	return ImageTexture.create_from_image(packed) if packed != null and not packed.is_empty() else texture

func _preflight_bundle(path: String, limits: Dictionary) -> String:
	return "Model file too large" if FileAccess.get_size(path) > int(limits.file_bytes) else ""

static func _over(stats: Dictionary, limits: Dictionary) -> bool:
	return int(stats.triangles) > int(limits.triangles) or int(stats.batches) > int(limits.batches)

## Cheap structural checks before the engine parses anything.
func _preflight(path: String, limits: Dictionary) -> String:
	var extension := path.get_extension().to_lower()
	if extension not in ["glb", "gltf", "fbx"]: return "Unsupported scene format"
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return "Model unavailable"
	var size := file.get_length()
	if size > int(limits.file_bytes): return "Model file too large"
	if extension == "fbx":
		# Binary files open with a fixed signature, text ones name their header section early on.
		var head := file.get_buffer(mini(size, 4096)).get_string_from_ascii()
		return "" if head.begins_with("Kaydara FBX Binary") or head.contains("FBXHeaderExtension") else "Unsupported scene format"
	var text := ""
	if extension == "glb":
		if size < 20: return "Invalid GLB header"
		var header := file.get_buffer(20)
		if header.decode_u32(0) != 0x46546c67 or header.decode_u32(4) != 2 or header.decode_u32(8) > size:
			return "Invalid GLB header"
		var length := int(header.decode_u32(12))
		if length <= 0 or length > size - 20 or length > MAX_JSON_BYTES or header.decode_u32(16) != 0x4e4f534a:
			return "Invalid GLB scene data"
		text = file.get_buffer(length).get_string_from_utf8()
	else:
		if size > MAX_JSON_BYTES: return "Invalid glTF scene data"
		text = file.get_as_text()
	var parser := JSON.new()
	if parser.parse(text) != OK or not parser.data is Dictionary: return "Invalid glTF scene data"
	var gltf: Dictionary = parser.data
	var nodes: Variant = gltf.get("nodes", [])
	var accessors: Variant = gltf.get("accessors", [])
	var meshes: Variant = gltf.get("meshes", [])
	if not nodes is Array or not accessors is Array or not meshes is Array: return "Invalid glTF scene data"
	if nodes.size() > MAX_NODES: return "Scene has too many objects"
	var triangles := 0.0
	for mesh in meshes:
		if not mesh is Dictionary or not mesh.get("primitives") is Array: return "Invalid glTF scene data"
		for primitive in mesh.primitives:
			if not primitive is Dictionary: return "Invalid glTF scene data"
			var attributes: Variant = primitive.get("attributes")
			var index: Variant = primitive.get("indices", attributes.get("POSITION") if attributes is Dictionary else null)
			if not (index is float or index is int) or index < 0 or index >= accessors.size(): continue
			var accessor: Variant = accessors[int(index)]
			var count: Variant = accessor.get("count") if accessor is Dictionary else null
			if count is float or count is int: triangles += maxf(float(count), 0.0) / 3.0
	if triangles > MAX_STORED_TRIANGLES: return "Scene is too detailed for this headset"
	return ""

func _sidecar(path: String) -> Dictionary:
	var file := FileAccess.open(path.get_basename() + ".scene.json", FileAccess.READ)
	if file == null or file.get_length() > MAX_SIDECAR_BYTES: return {}
	var parser := JSON.new()
	return parser.data if parser.parse(file.get_as_text()) == OK and parser.data is Dictionary else {}

## Only the model viewer keeps GLB clips, and only their bone and blend shape tracks.
static func _filter_model_animations(player: AnimationPlayer) -> void:
	player.autoplay = ""
	var track_root := player.get_node_or_null(player.root_node)
	for library_name in player.get_animation_library_list():
		var library := player.get_animation_library(library_name)
		for clip in library.get_animation_list():
			var animation := library.get_animation(clip)
			for index in range(animation.get_track_count() - 1, -1, -1):
				if not _model_track(track_root, animation, index): animation.remove_track(index)
			if animation.get_track_count() == 0 or not is_finite(animation.length) or animation.length <= 0.0:
				library.remove_animation(clip)

static func _model_track(root: Node, animation: Animation, index: int) -> bool:
	if root == null or not animation.track_is_enabled(index) or animation.track_get_key_count(index) == 0: return false
	var path := animation.track_get_path(index)
	if path.get_subname_count() != 1: return false
	var target := root.get_node_or_null(NodePath(path.get_concatenated_names()))
	var property := path.get_subname(0)
	match animation.track_get_type(index):
		Animation.TYPE_POSITION_3D, Animation.TYPE_ROTATION_3D, Animation.TYPE_SCALE_3D:
			return target is Skeleton3D and target.find_bone(property) >= 0
		Animation.TYPE_BLEND_SHAPE:
			return target is MeshInstance3D and target.find_blend_shape_by_name(property) >= 0
	return false

## Cameras are discarded, and lights are capped and unshadowed.
func _strip(root: Node3D, lights_allowed: int, fbx: bool = false, model_animations: bool = false) -> int:
	var removed := 0
	for node in root.find_children("*", "Camera3D", true, false):
		_detach(node)
	var keep_animations := model_animations and (root is Skeleton3D or not root.find_children("*", "Skeleton3D", true, false).is_empty())
	for player in root.find_children("*", "AnimationPlayer", true, false):
		if keep_animations: _filter_model_animations(player)
		if not keep_animations or player.get_animation_list().is_empty():
			_detach(player)
	var lights: Array[Light3D] = []
	for node in root.find_children("*", "Light3D", true, false):
		if node.visible and (node as Light3D).light_energy > 0.0: lights.append(node)
		else:
			_detach(node)
			removed += 1
	# FBX keeps a lamp's whole output (Blender writes its watts unchanged, as it does a sun's strength);
	# glTF gives it per steradian. Brought to glTF's terms, a sun keeps the same weight beside lamps.
	if fbx:
		for light in lights: if not light is DirectionalLight3D: light.light_energy /= 4.0 * PI
	_level(lights)
	# The brightest are kept, judged by what each gives at arm's length (a sun the same everywhere).
	lights.sort_custom(func(a: Light3D, b: Light3D) -> bool: return _strength(a) > _strength(b))
	for light in lights.slice(lights_allowed):
		_detach(light)
		removed += 1
	return removed

static func _strength(light: Light3D) -> float:
	return light.light_energy if light is DirectionalLight3D else light.light_energy / (LAMP_REACH * LAMP_REACH)

## Exporters scale light strengths their own way (Blender's watts arrive as thousands of candela and
## washed a room out on a headset), so only the ratios between a scene's lights are kept: its
## strongest lamp gives LAMP_LEVEL at LAMP_REACH metres. Suns share that scale (glTF gives lamps in
## candela and suns in lux, so a dim moon beside bright lamps stays dim), up to SUN_LEVEL; a scene
## lit only by suns has its strongest at SUN_LEVEL. Each lamp ends where it falls to LAMP_FLOOR of
## that level, so it draws only the meshes near it.
func _level(lights: Array[Light3D]) -> void:
	var peak := {}
	for light in lights:
		var kind := light is DirectionalLight3D
		peak[kind] = maxf(peak.get(kind, 0.0), light.light_energy)
	var scale: float = LAMP_LEVEL * LAMP_REACH * LAMP_REACH / peak[false] if peak.has(false) else SUN_LEVEL / peak.get(true, 1.0)
	for light in lights:
		light.shadow_enabled = false
		light.light_indirect_energy = 0.0
		light.light_specular = LAMP_GLOSS
		if light is DirectionalLight3D:
			light.light_energy = minf(light.light_energy * scale, SUN_LEVEL)
		else:
			light.light_energy *= scale
			light.set_param(Light3D.PARAM_ATTENUATION, 2.0)
			light.set_param(Light3D.PARAM_RANGE, minf(light.get_param(Light3D.PARAM_RANGE), sqrt(light.light_energy / (LAMP_LEVEL * LAMP_FLOOR))))
		light.set_meta(LIGHT_ENERGY, light.light_energy)

static func _detach(node: Node) -> void:
	var parent := node.get_parent()
	if parent == null: return
	for child in node.get_children():
		if child is Node3D and node is Node3D: child.transform = node.transform * child.transform
		node.remove_child(child)
		parent.add_child(child)
	parent.remove_child(node)
	node.free()

static func _shrunk(texture: Texture2D, limit: int, counts: Dictionary, normal: bool = false) -> Texture2D:
	var largest := maxi(texture.get_width(), texture.get_height())
	var image := texture.get_image()
	if image == null or image.is_empty(): return texture
	if image.is_compressed():
		if largest > limit: counts.textures_kept_compressed += 1
		return texture
	if largest <= limit and image.has_mipmaps(): return texture
	if largest > limit:
		while maxi(image.get_width(), image.get_height()) >= limit * 2: image.shrink_x2()
		largest = maxi(image.get_width(), image.get_height())
		if largest > limit:
			image.resize(maxi(image.get_width() * limit / largest, 1), maxi(image.get_height() * limit / largest, 1), Image.INTERPOLATE_BILINEAR)
		counts.textures_resized += 1
	image.generate_mipmaps(normal)
	return ImageTexture.create_from_image(image)

## Drops the farthest geometry first until the triangle and batch limits hold.
func _cull(root: Node3D, origin: Vector3, limits: Dictionary) -> int:
	var items := Audit.drawables(root)
	var triangles := 0
	var batches := 0
	for item in items:
		triangles += item.triangles
		batches += item.batches
		var box: AABB = item.bounds
		item.distance = origin.distance_to(origin.clamp(box.position, box.end))
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.distance > b.distance)
	var culled := 0
	# The nearest object always stays: an over-budget scene is reported, never emptied.
	for item in items.slice(0, maxi(items.size() - 1, 0)):
		if triangles <= int(limits.triangles) and batches <= int(limits.batches): break
		var node: Node3D = item.node
		if node == root or String(node.name).to_lower().begins_with(Layout.FLOOR): continue
		triangles -= item.triangles
		batches -= item.batches
		culled += 1
		if node.get_child_count() == 0:
			node.get_parent().remove_child(node)
			node.free()
		elif node is MeshInstance3D: node.mesh = null
		else: node.multimesh = null
	return culled
