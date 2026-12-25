extends Node3D
## Things a viewer puts in a scene: models and pictures they hold, turn, resize and leave
## standing, over whatever is behind them (an imported scene, a panorama, the dark background
## or passthrough). A model is the same file a scene is, read by the same loader under a much
## smaller budget. This node sits at the origin of the place being decorated, so each thing's
## own transform is its place there. See docs/design/SCENE_DECOR_CN.md.
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
const DoodleEffects := preload("res://scripts/toolbox/doodle_effects.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Unity := preload("res://scripts/scene_import/scene_import_unity.gd")
const PropBudget := preload("res://scripts/scene_import/gaussian_prop_budget.gd")
const GaussianFile := preload("res://scripts/model_viewer/gaussian_file.gd")
const GaussianRaster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const GAUSSIAN_FULL := GaussianFile.PROP_FULL
const CACHE := "user://scene_props/cache"
## A render layer of their own, so the two lamps below light the player's own drawings and nothing
## else. Models stand in the photo studio their surfaces carry (scene_surface.gd).
const LAYER := 1 << 5
const KEY_YAW := 30.0
## One model, and everything out at once. The viewer's own scanned figures run 95-150 thousand
## triangles with 4K textures, and some close to a million. High is measured on Quest 3 (600
## thousand triangles at 2048 textures: 9 ms of GPU, full rate; 900 thousand: 10 ms, still full
## rate; 1.29 million: 69 frames a second; inside an imported scene 960 thousand ran at 58).
## `smooth_triangles` is that line: what plays at full rate, scene and all. Passing it is the
## viewer's choice, not a refusal: someone walking round a scene with no film on would rather have
## the model than the frame rate, so the menus say how far over they are and let them. Low's line
## is a guess that lets one or two ordinary figures in. `triangles` and `total_triangles` are only
## there to keep the headset from running out of memory; draw calls are not a reason to refuse.
const LIMITS := {
	Budget.LOW: {"triangles": 2000000, "batches": 100000, "texture_bytes": 32 * 1024 * 1024, "texture_size": 1024,
		"sky_width": 4096, "lights": 0, "file_bytes": 64 * 1024 * 1024, "total_triangles": 2000000, "smooth_triangles": 320000, "count": 6,
		"images": 8, "image_size": 1024, "splats": 60000, "total_splats": 120000},
	Budget.HIGH: {"triangles": 4000000, "batches": 100000, "texture_bytes": 64 * 1024 * 1024, "texture_size": 2048,
		"sky_width": 4096, "lights": 0, "file_bytes": 128 * 1024 * 1024, "total_triangles": 4000000, "smooth_triangles": 1000000, "count": 8,
		"images": 12, "image_size": 2048, "splats": 150000, "total_splats": 300000},
}
## A new model arrives this long on its longest side, a picture this long, this far ahead and this far below the eyes.
const ARRIVAL_SIZE := 0.4
const ARRIVAL_PICTURE := 0.6
const ARRIVAL_AHEAD := 0.6
const ARRIVAL_DROP := 0.25
## Longest side, in metres, a prop can be squeezed or stretched to.
const SIZE_RANGE := Vector2(0.03, 30.0)
## A hand this close to a prop's surface takes it; otherwise the hand's ray picks, this far out.
const TOUCH := 0.08
const RAY_REACH := 12.0
## A ray passing this close counts as on it, as a share of the distance (about a degree): a thin or
## far thing is still easy to point at.
const RAY_SLACK := 0.0175
## Stick on the holding hand: forward and back as a share of the distance per second, sideways in turns per second.
const PUSH_RATE := 1.5
const SPIN_RATE := 0.5
const HOLD_RANGE := Vector2(0.0, 15.0)
## The other thing the stick does, once A has switched it: sideways resizes (doublings a second), forward and back tips it over.
const SIZE_RATE := 1.0
const TILT_RATE := 0.4
## What the holding hand's stick does: "move" turns and sends away, "shape" resizes and tips.
const STICK_MODES := ["move", "shape"]
const HANDS := ["left_hand", "right_hand"]
## Both faces of the box draw, so what shows is about twice this.
const HALO := Color(0.35, 0.72, 1.0, 0.07)
## A bare hand feels nothing, so it sees more: brighter under it, warm while it holds.
const HALO_BARE := Color(0.35, 0.72, 1.0, 0.13)
const HALO_HELD := Color(1.0, 0.72, 0.3, 0.1)
## A bare hand holding from afar: the prop rides the hand's ray, and reaching out or drawing in
## moves it this many times the hand's travel per metre it stood away when taken (at least once).
const REACH_GAIN := 2.0
const REACH_RANGE := Vector2(0.15, 15.0)
## Two bare hands in the model viewer: the spread has to change this much before it resizes, hands
## closer together than this count as this far apart, and the middle between them has to move this
## far, level and upright, before the model goes along, this many times as far.
const STRETCH_SLACK := 1.08
const STRETCH_LEAST := 0.15
const SLIDE_SLACK := Vector2(0.03, 0.06)
const SLIDE_GAIN := 1.5
## The two pictures over a prop saying what the stick does now: sideways on the left, forward and back on the right.
const HINT_GLYPHS := {
	"turn": '<path d="M18.9 9.4A9 4 0 1 0 20.5 13.4M17 14.1L20.5 13.4 20.5 17M12 1.5V5.5M12 18.5V22.5"/>',
	"push": '<path d="M12 3V21M8.5 6.5L12 3 15.5 6.5M6.5 15.5L12 21 17.5 15.5"/>',
	"size": '<path d="M5 19L19 5M12.5 5H19V11.5M5 12.5V19H11.5"/>',
	"tilt": '<g transform="rotate(-90 12 12)"><path d="M18.9 9.4A9 4 0 1 0 20.5 13.4M17 14.1L20.5 13.4 20.5 17M12 1.5V5.5M12 18.5V22.5"/></g>',
}
const HINTS := {"move": ["turn", "push"], "shape": ["size", "tilt"]}
## After them, the key that changes the stick's job: A under the right thumb, X under the left.
const HINT_KEYS := {"left_hand": '<path d="M-2.6 -3.4L2.6 3.4M2.6 -3.4L-2.6 3.4"/>', "right_hand": '<path d="M-2.8 3.4L0 -3.6 2.8 3.4M-1.7 1H1.7"/>'}
const HINT_SHAPE := Vector2(70.0, 24.0)
## The hint's height as a share of its distance from the eyes, so it reads the same near and far.
const HINT_SIZE := 0.05

## The list of things, or what is being read, changed.
signal changed
## Something was moved, resized, added by hand or taken away: the arrangement is worth saving.
signal arranged
## A hand should feel something: a prop came under it (light) or was taken (firm).
signal felt(hand: String, strength: float)
var app: Node
## Grips take props only while the viewer is decorating.
var active := false
## In pose editing, pinches and hover feedback belong to the skeleton. Controller grips still take the model.
var controller_grips_only := false
## Says which thing a hand would take: the box round it, a pulse, the stick's plate. The model viewer
## shows only one thing, so there it would only cover what is being looked at.
var marks := true
## Bare hands take only what they touch, steadied against shaking (the model viewer, where a pinch
## from afar turns the model or calls the menu instead).
var touch_only := false
var busy := false
var cache_dir := CACHE
var play_model_animations := false
var error := ""
## The numbers behind the last refusal: {triangles, limit, out, total_limit}; empty when it was not about size.
var refused := {}
## {node, id, kind, title, longest (metres at scale 1), radius (same), extent, triangles, batches, texture_bytes, cached}
var items: Array[Dictionary] = []
## The prop taken last, for the menu's actions on "this one"; empty when it is gone.
var selected := {}
var stick_mode := "move"
## hand -> {item, offset, bare, mode}: "rigid" keeps `offset`, the prop's transform in the hand's
## space; "reach" (a bare hand that took it from afar) keeps where it sits on the ray instead;
## "both" is one of two bare hands that took it from afar together (`take_both`).
var _holds := {}
## Both hands on one prop: {item, start, middle, along, apart}, and pivot when taken from afar.
var _pair := {}
var _hover := {}
var _halo := MeshInstance3D.new()
var _hint := MeshInstance3D.new()
var _hint_textures := {}
var _hinted := {}
var _key := DirectionalLight3D.new()
var _fill := DirectionalLight3D.new()
var _dim := 1.0
var _generation := 0
## The worker reading a picture; -1 when none. One at a time: `busy` holds the next back.
var _picture_task := -1
## One file decoder per prop collection. A discarded load still holds its slot until
## joined; changing scenes repeatedly must not pile up SPZ/SOG decompression buffers.
var _gaussian_thread: Thread
var _gaussian_load := {}
var _gaussian_budget: PropBudget
## Tests stand in for the controllers through these: (hand) -> Transform3D or null, (hand) -> [origin, direction] or null.
var pose_source := Callable()
var ray_source := Callable()
## (hand) -> Vector3 or null: where a hand touches things (between a bare hand's pinching fingers);
## null falls back to the pose's origin. (hand) -> bool: the hand is bare, with no controller in it.
var touch_source := Callable()
var bare_source := Callable()
## () -> Transform3D or null: the viewer's head, which the hint turns to face.
var head_source := Callable()

func setup(owner: Node) -> void:
	app = owner
	for lamp in [_key, _fill]:
		lamp.light_cull_mask = LAYER
		lamp.shadow_enabled = false
		lamp.light_specular = 0.0
		lamp.visible = false
		add_child(lamp)
	_key.rotation_degrees = Vector3(-50, KEY_YAW, 0)
	_fill.rotation_degrees = Vector3(25, -150, 0)
	var box := BoxMesh.new()
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.albedo_color = HALO
	glow.cull_mode = BaseMaterial3D.CULL_DISABLED
	box.material = glow
	_halo.mesh = box
	_halo.visible = false
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_halo)
	var quad := QuadMesh.new()
	quad.size = Vector2(HINT_SHAPE.x / HINT_SHAPE.y, 1.0)
	var face := StandardMaterial3D.new()
	face.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	face.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	face.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	# Over the prop it speaks for, never behind it.
	face.no_depth_test = true
	face.render_priority = 100
	quad.material = face
	_hint.mesh = quad
	_hint.visible = false
	_hint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_hint)

## A bench can stand in its own numbers to find where a headset gives way.
var limit_override := {}

func limits(tier: String) -> Dictionary:
	if not limit_override.is_empty(): return limit_override
	var baseline: Dictionary = LIMITS.get(tier, LIMITS[Budget.LOW])
	if not GaussianFile.Native.available(): return baseline
	# Imported data, placements and the current stereo view have different
	# costs. Each source has a reserve for a partial close-up. Four full-size
	# sources fit, and copies share the same immutable data and spatial index.
	var cap := 120_000 if tier == Budget.LOW else 300_000
	return baseline.merged({"splats": cap, "total_splats": cap * int(baseline.count),
		"resident_splats": 4 * GaussianFile.Native.PROP_RESERVE * cap,
		"visible_splats": 2 * cap, "stream_bytes": GaussianFile.MAX_BYTES}, true)

func gaussian_file_limit(path: String, tier: String) -> int:
	var settings := limits(tier)
	# The native PLY and SPLAT readers stream bounded record batches.
	# SPZ and SOG can inflate large buffers, so retain their file gate.
	if path.get_extension().to_lower() in ["ply", "splat"] and settings.has("stream_bytes"):
		return int(settings.stream_bytes)
	return int(settings.file_bytes)

func triangles() -> int:
	var total := 0
	for item in items: total += int(item.triangles)
	return total

func count(kind: String) -> int:
	return items.filter(func(item: Dictionary) -> bool: return str(item.kind) == kind).size()

## Per-placement reservations used by admission, independent of head pose.
func splats() -> int:
	var total := 0
	for item in items: total += int(item.get("drawn", 0))
	return total

## The decoration page reports a snapshot of submitted splats. A group
## of shared copies may reserve far more than one frame can actually draw.
func drawn_splats() -> int:
	if not _gaussian_budget: return splats()
	var total := 0
	for item in items:
		if not item.has("gaussian"): continue
		var visual: Node3D = item.gaussian
		if not visual.is_visible_in_tree(): continue
		total += visual.drawn_count() if visual is GaussianRaster else int(item.drawn)
	return total

## A library id names content. A repeated item costs another small order
## texture, accounted for by the placement cap. No cache outlives the props.
func resident_splats() -> int:
	var total := 0
	var seen := {}
	for item in items:
		if not item.has("gaussian"): continue
		var key := str(item.get("source_key", ""))
		if not key.is_empty():
			if seen.has(key): continue
			seen[key] = true
		total += int(item.resident)
	return total

## Reads `path` in the background. With `local` it goes where it stood (this node's space);
## without, in front of `head` (the viewer's head, in the world). `id` names it in the library.
func add(path: String, tier: String, head: Transform3D, id: String = "", kind: String = "model", local: Variant = null) -> void:
	if busy: return
	error = ""
	refused = {}
	if kind == "model" and Unity.is_bundle(path): error = "Unity scene bundles cannot be placed"
	elif kind in ["model", "gaussian"] and count("model") + count("gaussian") >= int(limits(tier).count): error = "Too many models out at once"
	elif kind == "gaussian" and splats() >= int(limits(tier).total_splats): error = GAUSSIAN_FULL
	elif kind == "gaussian" and FileAccess.get_size(path) > gaussian_file_limit(path, tier): error = "File is too large to place"
	elif kind == "image" and count("image") >= int(limits(tier).images): error = "Too many pictures out at once"
	if not error.is_empty():
		changed.emit()
		return
	busy = true
	var generation := _generation
	var options := {"tier": tier, "head": head, "id": id, "local": local}
	if kind == "gaussian":
		# Sample every copy at the same resolution so its saved scale and pivot
		# do not depend on the order other props were placed or restored in.
		options["generation"] = generation
		options["title"] = path.get_file().get_basename()
		_gaussian_load = options
		var settings := limits(tier)
		var budget := int(settings.splats)
		if settings.has("resident_splats") and not id.is_empty():
			var key := "%s/%s/%d/%s" % [tier, id, budget, path]
			options.source_key = key
			for item in items:
				if item.get("source_key", "") == key:
					var shared := (item.gaussian as GaussianRaster).shared_model()
					if not shared.is_empty():
						options.reuse = shared
						return
		# Check copies first. If the pool is already full, decoding another
		# source just to reject it would cause our largest temporary spike.
		var remaining := int(settings.resident_splats) - resident_splats() if settings.has("resident_splats") else -1
		if settings.has("resident_splats") and remaining <= 0:
			_gaussian_load = {}
			busy = false
			error = GAUSSIAN_FULL
			changed.emit()
			return
		_gaussian_thread = Thread.new()
		var decode := func() -> Dictionary:
			return GaussianFile.new().read_for_display(path, tier == Budget.LOW, budget, false, remaining)
		if _gaussian_thread.start(decode, Thread.PRIORITY_LOW) != OK:
			_gaussian_thread = null
			_gaussian_load = {}
			busy = false
			error = GaussianFile.BAD
			changed.emit()
		return
	if kind == "image":
		var edge := int(limits(tier).image_size)
		# A second print can have a different crop, but owns the same source pixels.
		for item in items:
			if item.kind == "image" and item.source_path == path and item.id == id:
				busy = false
				_hang_picture(item.surface.albedo_texture, item.transparent, path, options)
				return
		_picture_task = WorkerThreadPool.add_task(func() -> void:
			var image := Image.load_from_file(path)
			if image != null and not image.is_empty():
				var longest := maxi(image.get_width(), image.get_height())
				if longest > edge: image.resize(maxi(1, image.get_width() * edge / longest), maxi(1, image.get_height() * edge / longest), Image.INTERPOLATE_LANCZOS)
				if image.is_compressed(): image.decompress()
				image.generate_mipmaps()
			_pictured.call_deferred(image, path, options, generation))
		return
	var loader := Loader.new()
	loader.finished.connect(func(result: Dictionary) -> void: _loaded(result, options, generation))
	# A tier name of its own keeps a prop's cache entry apart from the same file used as a scene.
	var animate := play_model_animations and path.get_extension().to_lower() == "glb"
	loader.start(path, "prop-" + tier, {"limits": limits(tier), "cull": false, "cache_dir": cache_dir, "model_animations": animate})

func _loaded(result: Dictionary, options: Dictionary, generation: int) -> void:
	if generation != _generation:
		# Cleared while it was read: it belongs to a place the viewer has left.
		if result.has("root"): (result.root as Node).free()
		return
	busy = false
	var tier := str(options.tier)
	if result.has("error"):
		error = str(result.error)
		changed.emit()
		return
	var root: Node3D = result.root
	var info: Dictionary = result.info
	var stats: Dictionary = info.stats
	# A scene over budget loses its far objects; a prop has no far, so it is turned away whole.
	# Judged against the limits as they are now: a cached reading carries the verdict of the day it was made.
	var over: Array = ["triangles", "batches", "texture_bytes"].filter(func(name: String) -> bool: return int(stats[name]) > int(limits(tier)[name]))
	if not over.is_empty(): error = "Model is too detailed to place"
	elif triangles() + int(stats.triangles) > int(limits(tier).total_triangles): error = "No room left for this model"
	if not error.is_empty() and (error == "No room left for this model" or over.has("triangles")):
		refused = {"triangles": int(stats.triangles), "limit": int(limits(tier).triangles), "out": triangles(), "total_limit": int(limits(tier).total_triangles)}
	var bounds: AABB = stats.bounds
	var longest := maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
	if error.is_empty() and longest <= 0.0: error = "Model has nothing to show"
	if not error.is_empty():
		root.free()
		changed.emit()
		return
	# The holder's origin is the model's middle, so turning and resizing happen about it.
	var holder := Node3D.new()
	root.position -= bounds.get_center()
	holder.add_child(root)
	var surfaces := Surface.materials(root)
	Surface.set_light(surfaces, Surface.OBJECT, _dim)
	if surfaces.is_empty():
		for node in root.find_children("*", "VisualInstance3D", true, false): (node as VisualInstance3D).layers |= LAYER
	_arrive(holder, {"kind": "model", "surfaces": surfaces, "title": str(info.get("name", "")), "longest": longest, "radius": bounds.size.length() * 0.5, "extent": bounds.size,
		"triangles": int(stats.triangles), "batches": int(stats.batches), "texture_bytes": int(stats.texture_bytes),
		"cached": bool(result.get("cached", false))}, options, ARRIVAL_SIZE)

## Only for a GLB whose placement was withdrawn while the loader was running.
## The loader owns its worker until _loaded receives and discards the stale tree.
func cancel_model_load() -> void:
	if not busy or _gaussian_thread or _picture_task >= 0: return
	_generation += 1
	busy = false

## A drawing can glow even with its lamps off. Surface overrides belong only to
## this copy. The cached mesh and a second copy in the viewer stay untouched.
func prepare_drawing(item: Dictionary) -> void:
	if item.has("drawing_effects"): return
	var effects := DoodleEffects.attach(item.node, _dim)
	if not effects.is_empty():
		item["drawing_effects"] = effects
	# Older mixed drawings may have a tube with a shader and stars without
	# animation coordinates. Continue dimming their remaining PBR surfaces.
	var lights := {}
	for mesh: MeshInstance3D in item.node.find_children("*", "MeshInstance3D", true, false):
		if not mesh.mesh: continue
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(surface) as BaseMaterial3D
			if not source or not source.emission_enabled: continue
			if not lights.has(source):
				var copy := source.duplicate() as BaseMaterial3D
				lights[source] = copy
				copy.emission_energy_multiplier = source.emission_energy_multiplier * _dim
			mesh.set_surface_override_material(surface, lights[source])
	if not lights.is_empty(): item["drawing_lights"] = lights

func _gaussian_head() -> Transform3D:
	var head: Variant = _head()
	return head if head is Transform3D else Transform3D.IDENTITY

func _poll_gaussian() -> void:
	var options := _gaussian_load
	var result: Dictionary
	if _gaussian_thread:
		if _gaussian_thread.is_alive(): return
		result = _gaussian_thread.wait_to_finish()
		_gaussian_thread = null
	else:
		result = options.reuse
	_gaussian_load = {}
	busy = false
	if int(options.generation) != _generation: return
	if result.has("error"):
		error = str(result.error)
		changed.emit()
		return
	var drawn := int(result.drawn)
	var settings := limits(str(options.tier))
	var extra := 0 if options.has("reuse") else int(result.get("resident", drawn))
	if splats() + drawn > int(settings.total_splats) or (settings.has("resident_splats") and resident_splats() + extra > int(settings.resident_splats)):
		error = GAUSSIAN_FULL
		changed.emit()
		return
	var visual := GaussianRaster.new()
	visual.prepare(result, _gaussian_head)
	if result.has("cloud") and settings.has("visible_splats"):
		if not _gaussian_budget:
			_gaussian_budget = PropBudget.new()
			_gaussian_budget.setup(int(settings.visible_splats))
		_gaussian_budget.attach(visual)
		result["source_key"] = options.get("source_key", "")
	result["drawn"] = drawn
	result["title"] = options.title
	show_gaussian(visual, result.bounds, options.head, str(options.id), result, options.local)

## The viewer and decoration share the same file orientation and centred grab box.
func show_gaussian(visual: Node3D, bounds: AABB, head: Transform3D, id: String, info: Dictionary, local: Variant = null) -> void:
	var holder := Node3D.new()
	if info.get("camera_frame", true):
		visual.basis = Basis(Vector3.RIGHT, PI)
	visual.position = -(visual.basis * bounds.get_center())
	if visual is VisualInstance3D: (visual as VisualInstance3D).layers |= LAYER
	if visual.has_method("set_dim"): visual.set_dim(_dim)
	holder.add_child(visual)
	var extent := bounds.size
	_arrive(holder, {"kind": "gaussian", "longest": maxf(extent.x, maxf(extent.y, extent.z)),
		"radius": extent.length() * 0.5, "extent": extent, "triangles": 0, "batches": 1,
		"title": str(info.get("title", "")), "cached": info.has("shapes"), "gaussian": visual,
		"source_key": info.get("source_key", ""),
		"texture_bytes": int(info.get("texture_bytes", int(info.drawn) * 68)),
		"resident": int(info.get("resident", info.drawn)),
		"splats": info.count, "sampled": info.sampled, "drawn": info.drawn},
		{"head": head, "id": id, "local": local}, ARRIVAL_SIZE)

func _pictured(image: Image, path: String, options: Dictionary, generation: int) -> void:
	if generation != _generation: return
	# The pool keeps a finished task until it is collected.
	if _picture_task >= 0: WorkerThreadPool.wait_for_task_completion(_picture_task)
	_picture_task = -1
	busy = false
	if image == null or image.is_empty():
		error = "Picture could not be read"
		changed.emit()
		return
	_hang_picture(ImageTexture.create_from_image(image), image.detect_alpha() != Image.ALPHA_NONE, path, options)

func _hang_picture(texture: Texture2D, transparent: bool, path: String, options: Dictionary) -> void:
	var size := texture.get_size() / float(maxi(texture.get_width(), texture.get_height()))
	var surface := StandardMaterial3D.new()
	surface.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	surface.cull_mode = BaseMaterial3D.CULL_DISABLED
	surface.albedo_texture = texture
	surface.texture_repeat = false
	surface.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if transparent: surface.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	surface.albedo_color = Color(_dim, _dim, _dim)
	var quad := QuadMesh.new()
	quad.size = size
	quad.material = surface
	var picture := MeshInstance3D.new()
	picture.mesh = quad
	picture.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var holder := Node3D.new()
	holder.add_child(picture)
	_arrive(holder, {"kind": "image", "title": path.get_file().get_basename(), "longest": 1.0, "radius": size.length() * 0.5, "extent": Vector3(size.x, size.y, 0.02),
		"triangles": 2, "batches": 1, "texture_bytes": texture.get_width() * texture.get_height() * 4 * 4 / 3, "cached": false, "surface": surface,
		"source_path": path, "transparent": transparent, "picture_quad": quad, "full_size": size,
		"picture": Picture.DEFAULT.duplicate(), "stereo_supported": false, "stereo_status": "off"}, options, ARRIVAL_PICTURE)

func _arrive(holder: Node3D, item: Dictionary, options: Dictionary, arrival: float) -> void:
	holder.name = "Prop%d" % get_child_count()
	add_child(holder)
	if options.local is Transform3D: holder.transform = options.local
	else:
		var head: Transform3D = options.head
		var ahead := -head.basis.z
		ahead.y = 0.0
		ahead = ahead.normalized() if ahead.length() > 0.2 else Vector3.FORWARD
		# glTF models and pictures face +Z: that side is turned to the viewer.
		holder.global_transform = Transform3D(Basis.looking_at(ahead).scaled(Vector3.ONE * (arrival / float(item.longest))),
			head.origin + ahead * ARRIVAL_AHEAD + Vector3.DOWN * ARRIVAL_DROP)
	item["node"] = holder
	item["id"] = str(options.id)
	items.append(item)
	if not options.local is Transform3D:
		selected = item
		arranged.emit()
	_light()
	changed.emit()

func clear() -> void:
	_generation += 1
	# A picture still being read is let finish, so the next read never overlaps it.
	if _picture_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_picture_task)
		_picture_task = -1
	busy = _gaussian_thread != null
	if not busy: _gaussian_load = {}
	if _gaussian_budget:
		_gaussian_budget.clear()
		_gaussian_budget = null
	_holds.clear()
	_pair.clear()
	_hover.clear()
	selected = {}
	_halo.visible = false
	_hint.visible = false
	for item in items: (item.node as Node).queue_free()
	items.clear()
	_light()
	changed.emit()

## Takes one prop away for good.
func remove(item: Dictionary) -> void:
	if not items.has(item): return
	for hand in _holds.keys():
		if _holds[hand].item == item: _holds.erase(hand)
	_pair.clear()
	if selected == item: selected = {}
	items.erase(item)
	if _gaussian_budget and item.has("gaussian"):
		_gaussian_budget.detach(item.gaussian)
		if count("gaussian") == 0: _gaussian_budget = null
	(item.node as Node).queue_free()
	_light()
	arranged.emit()
	changed.emit()

## Every copy of a thing that left the library.
func remove_id(id: String) -> void:
	if not _gaussian_load.is_empty() and str(_gaussian_load.id) == id: _generation += 1
	for item in items.filter(func(row: Dictionary) -> bool: return str(row.id) == id): remove(item)

## Where everything stands, for the library, with the animation configured for each copy.
func layout(pack: Callable, exclude_instance: int = 0) -> Array:
	var rows: Array = []
	for item in items:
		if str(item.id).is_empty(): continue
		if exclude_instance != 0 and item.node.get_instance_id() == exclude_instance: continue
		var row := {"item": str(item.id), "at": pack.call((item.node as Node3D).transform)}
		if item.has("picture"):
			var before: Dictionary = item.get("picture_before", {})
			if not before.is_empty(): row.at = pack.call(before.local)
			var config := Picture.pack(before.get("picture", item.picture))
			if not config.is_empty(): row["picture"] = config
		var animation: Dictionary = item.get("animation", {})
		if item.has("pose"): row["pose"] = item.pose
		elif not animation.is_empty(): row["animation"] = animation.duplicate()
		rows.append(row)
	return rows

## Longest side of a prop as it stands now, in metres.
func size_of(item: Dictionary) -> float:
	return float(item.longest) * (item.node as Node3D).global_basis.get_scale().x

func resize(item: Dictionary, metres: float) -> void:
	var node: Node3D = item.node
	node.global_basis = node.global_basis.orthonormalized().scaled(Vector3.ONE * (clampf(metres, SIZE_RANGE.x, SIZE_RANGE.y) / float(item.longest)))

func holding() -> bool:
	return not _holds.is_empty()

## The prop a hand would take: the one it touches, else the nearest one its ray crosses.
func pick(hand: String) -> Dictionary:
	return _pick(hand).get("item", {})

## {item, near}: what `pick` finds, and whether the hand touches it rather than points at it.
## `near_only` leaves the ray out.
func _pick(hand: String, near_only: bool = false) -> Dictionary:
	var touch: Variant = _touch(hand)
	var best := {}
	var nearest := INF
	if touch is Vector3:
		for item in items:
			var gap := _gap(item, touch)
			if gap > TOUCH: continue
			# Inside two at once (a thing standing in a larger one), the smaller.
			if gap < nearest or (gap == nearest and _reach(item) < _reach(best)):
				nearest = gap
				best = item
	if not best.is_empty(): return {"item": best, "near": true}
	var ray: Variant = _ray(hand) if not near_only else null
	if not ray is Array: return {}
	for item in items:
		var along := _entry(item, ray[0], ray[1])
		if along < nearest or (is_finite(along) and along == nearest and _reach(item) < _reach(best)):
			nearest = along
			best = item
	return {"item": best, "near": false} if not best.is_empty() else {}

## How far `point` is from a prop's box as it stands, 0 inside. The box, not a ball round it: a
## standing figure's ball is as deep as the figure is tall, and takes in hands half a metre off.
func _gap(item: Dictionary, point: Vector3) -> float:
	var node: Node3D = item.node
	var local := node.global_basis.orthonormalized().transposed() * (point - node.global_position)
	return (local.abs() - _half(item)).max(Vector3.ZERO).length()

## How far along a ray it comes into a prop's box, 0 from inside; INF when it passes by.
func _entry(item: Dictionary, origin: Vector3, direction: Vector3) -> float:
	var node: Node3D = item.node
	var turn := node.global_basis.orthonormalized().transposed()
	var from := turn * (origin - node.global_position)
	var towards := turn * direction.normalized()
	var half := _half(item) + Vector3.ONE * maxf(0.005, from.length() * RAY_SLACK)
	var enters := 0.0
	var leaves := RAY_REACH
	for axis in 3:
		if absf(towards[axis]) < 0.000001:
			if absf(from[axis]) > half[axis]: return INF
			continue
		var a := (-half[axis] - from[axis]) / towards[axis]
		var b := (half[axis] - from[axis]) / towards[axis]
		enters = maxf(enters, minf(a, b))
		leaves = minf(leaves, maxf(a, b))
	return enters if enters <= leaves else INF

func _half(item: Dictionary) -> Vector3:
	return (item.extent as Vector3) * (0.5 * (item.node as Node3D).global_basis.get_scale().x)

func _reach(item: Dictionary) -> float:
	return float(item.radius) * (item.node as Node3D).global_basis.get_scale().x

## A grip went down, or a bare hand pinched or closed. True when it took a prop (or joined the
## other hand on one), so nothing else acts on it. `near_only`: only what the hand touches (a fist
## points at nothing). A bare hand taking from afar holds it on its ray ("reach"), not at arm's end.
func press(hand: String, bare: bool = false, near_only: bool = false) -> bool:
	if not active or not visible or (bare and controller_grips_only): return false
	var pose: Variant = _pose(hand)
	if not pose is Transform3D or _holds.has(hand): return false
	var other: String = HANDS[1 - HANDS.find(hand)]
	# With one hand already holding, the second grip anywhere joins it: stretching needs no aim.
	var found: Dictionary = {"item": _holds[other].item, "near": true} if _holds.has(other) else _pick(hand, near_only)
	var item: Dictionary = found.get("item", {})
	if item.is_empty(): return false
	_holds[hand] = {"item": item, "bare": bare, "mode": "reach" if bare and not found.near else "rigid"}
	if not _anchor(hand):
		_holds.erase(hand)
		return false
	if _holds.size() == 2: _begin_pair(item)
	selected = item
	_hover.clear()
	_halo.visible = false
	felt.emit(hand, 0.45)
	changed.emit()
	return true

## Two bare hands take it together from afar: it keeps how it is turned, slides with the hands and
## resizes about `pivot`. Either letting go lets go of it.
func take_both(item: Dictionary, pivot: Vector3) -> bool:
	if not active or not visible or controller_grips_only or holding(): return false
	for hand in HANDS:
		if not _pose(hand) is Transform3D: return false
	for hand in HANDS: _holds[hand] = {"item": item, "bare": true, "mode": "both"}
	_begin_pair(item)
	_pair.pivot = pivot
	selected = item
	_hover.clear()
	changed.emit()
	return true

func release(hand: String) -> bool:
	if not _holds.erase(hand): return false
	_pair.clear()
	# The hand that stays keeps the prop where the two left it, unless it had to be touching it and is not.
	for staying in _holds.keys():
		if _holds[staying].mode == "both" or (touch_only and _holds[staying].bare and _pick(staying, true).get("item", {}) != _holds[staying].item):
			_holds.erase(staying)
		else: _anchor(staying)
	felt.emit(hand, 0.2)
	arranged.emit()
	return true

func held_by(hand: String) -> bool:
	return _holds.has(hand)

## Notes how the prop sits against the hand now, so it keeps that while the hand moves. False
## when the hand cannot be followed (no pose, or no ray for a reach).
func _anchor(hand: String) -> bool:
	var hold: Dictionary = _holds[hand]
	var pose: Variant = _pose(hand)
	if not pose is Transform3D: return false
	var node: Node3D = hold.item.node
	if hold.mode == "reach":
		var ray: Variant = _ray(hand)
		if not ray is Array: return false
		var frame := _ray_frame(ray[1])
		var local: Vector3 = frame.inverse() * (node.global_position - (ray[0] as Vector3))
		hold.merge({"local": local, "turn": (pose as Transform3D).basis.orthonormalized(), "basis": node.global_basis,
			"reach": _arm(hand), "gain": maxf(local.length(), 1.0) * REACH_GAIN}, true)
	else:
		hold.offset = (pose as Transform3D).affine_inverse() * node.global_transform
	return true

## The ray's own frame: forward along it, level across.
static func _ray_frame(direction: Vector3) -> Basis:
	var forward := direction.normalized()
	var up := Vector3.UP if absf(forward.dot(Vector3.UP)) < 0.99 else Vector3.BACK
	return Basis.looking_at(forward, up)

## How far out the hand is from the head, level: reaching out grows it, drawing in shrinks it.
func _arm(hand: String) -> float:
	var pose: Variant = _pose(hand)
	var head: Variant = _head()
	if not pose is Transform3D or not head is Transform3D: return 0.0
	var gap: Vector3 = (pose as Transform3D).origin - (head as Transform3D).origin
	return Vector2(gap.x, gap.z).length()

func drop_all() -> void:
	var held := not _holds.is_empty()
	_holds.clear()
	_pair.clear()
	if held: arranged.emit()

func _begin_pair(item: Dictionary) -> void:
	var left: Variant = _pose(HANDS[0])
	var right: Variant = _pose(HANDS[1])
	if not left is Transform3D or not right is Transform3D: return
	var across: Vector3 = (right as Transform3D).origin - (left as Transform3D).origin
	_pair = {"item": item, "start": (item.node as Node3D).global_transform, "middle": ((left as Transform3D).origin + (right as Transform3D).origin) * 0.5,
		"along": across.normalized() if across.length() > 0.01 else Vector3.RIGHT, "apart": maxf(across.length(), 0.01)}

## How many times larger two hands' spread makes what they hold. Steadied in the model viewer for
## bare hands: a spread that only shakes changes nothing.
func _stretch(apart: float) -> float:
	if not touch_only or not _holds.values().all(func(hold: Dictionary) -> bool: return hold.bare): return apart / float(_pair.apart)
	var ratio := maxf(apart, STRETCH_LEAST) / maxf(float(_pair.apart), STRETCH_LEAST)
	return maxf(ratio / STRETCH_SLACK, 1.0) if ratio >= 1.0 else minf(ratio * STRETCH_SLACK, 1.0)

static func _slide(moved: Vector3) -> Vector3:
	var level := Vector2(moved.x, moved.z)
	level = level.normalized() * maxf(0.0, level.length() - SLIDE_SLACK.x)
	return Vector3(level.x, signf(moved.y) * maxf(0.0, absf(moved.y) - SLIDE_SLACK.y), level.y) * SLIDE_GAIN

## A or X while decorating: the stick changes between its two jobs. Returns the mode now on.
func switch_sticks() -> String:
	stick_mode = STICK_MODES[(STICK_MODES.find(stick_mode) + 1) % STICK_MODES.size()]
	for hand in HANDS: felt.emit(hand, 0.25)
	changed.emit()
	return stick_mode

## Sticks while a prop is held by one hand. "move": that hand's stick sends it away or brings it
## in, and turns it. "shape": sideways makes it larger or smaller, forward and back tips it over.
func sticks(left: Vector2, right: Vector2, delta: float) -> void:
	if _holds.size() != 1: return
	var hand: String = _holds.keys()[0]
	var stick := left if hand == HANDS[0] else right
	var hold: Dictionary = _holds[hand]
	if hold.mode == "reach": return
	var offset: Transform3D = hold.offset
	if stick_mode == "shape":
		var grip: Variant = _pose(hand)
		if absf(stick.x) > 0.3:
			var now := float(hold.item.longest) * offset.basis.get_scale().x
			var factor := clampf(now * pow(2.0, stick.x * SIZE_RATE * delta), SIZE_RANGE.x, SIZE_RANGE.y) / now
			if hold.item.has("zoom_anchor"):
				offset.origin += (offset.basis * (hold.item.zoom_anchor as Vector3)) * (1.0 - factor)
			offset.basis = offset.basis * factor
		if absf(stick.y) > 0.3 and grip is Transform3D:
			# About the level line across the viewer's sight of it: forward tips its top away.
			var hands_basis := (grip as Transform3D).basis.orthonormalized()
			var centre: Vector3 = (grip as Transform3D) * offset.origin
			var head: Variant = _head()
			var sight: Vector3 = centre - ((head as Transform3D).origin if head is Transform3D else (grip as Transform3D).origin)
			sight.y = 0.0
			var across := Vector3.UP.cross(sight.normalized()) if sight.length() > 0.01 else hands_basis.x
			offset.basis = Basis((hands_basis.inverse() * across).normalized(), stick.y * TILT_RATE * TAU * delta) * offset.basis
		hold.offset = offset
		return
	if absf(stick.y) > 0.3:
		var distance := offset.origin.length()
		var outward := offset.origin / distance if distance > 0.02 else Vector3.FORWARD
		offset.origin = outward * clampf(distance + stick.y * PUSH_RATE * maxf(distance, 0.3) * delta, HOLD_RANGE.x, HOLD_RANGE.y)
	var pose: Variant = _pose(hand)
	if absf(stick.x) > 0.3 and pose is Transform3D:
		# About the world's upright through the prop's middle, whatever way the hand is turned.
		var upright := ((pose as Transform3D).basis.orthonormalized().inverse() * Vector3.UP).normalized()
		offset.basis = Basis(upright, -stick.x * SPIN_RATE * TAU * delta) * offset.basis
	hold.offset = offset

func _process(_delta: float) -> void:
	if not _gaussian_load.is_empty(): _poll_gaussian()
	if _gaussian_budget: _gaussian_budget.tick(get_viewport())
	follow()
	_point()

## Moves held props with the hands. Public so a test can step it.
func follow() -> void:
	if _holds.is_empty(): return
	if _holds.size() == 2 and not _pair.is_empty():
		var left: Variant = _pose(HANDS[0])
		var right: Variant = _pose(HANDS[1])
		if not left is Transform3D or not right is Transform3D: return
		var across: Vector3 = (right as Transform3D).origin - (left as Transform3D).origin
		if across.length() < 0.01: return
		var item: Dictionary = _pair.item
		var start: Transform3D = _pair.start
		var began := float(item.longest) * start.basis.get_scale().x
		var factor := clampf(_stretch(across.length()), SIZE_RANGE.x / began, SIZE_RANGE.y / began)
		var middle: Vector3 = ((left as Transform3D).origin + (right as Transform3D).origin) * 0.5
		if _pair.has("pivot"):
			var pivot: Vector3 = _pair.pivot
			(item.node as Node3D).global_transform = Transform3D(start.basis * factor, pivot + (start.origin - pivot) * factor + _slide(middle - (_pair.middle as Vector3)))
			return
		var turn := Basis(Quaternion(_pair.along as Vector3, across.normalized()))
		var relative := start.origin - (_pair.middle as Vector3)
		# A camera grid scales about its near sheet, while rotation and
		# translation still follow the actual two-hand grip.
		if item.has("zoom_anchor"):
			relative += (start.basis * (item.zoom_anchor as Vector3)) * (1.0 - factor)
		else: relative *= factor
		(item.node as Node3D).global_transform = Transform3D(turn * start.basis * factor, middle + turn * relative)
		return
	for hand in _holds:
		var hold: Dictionary = _holds[hand]
		var pose: Variant = _pose(hand)
		if not pose is Transform3D: continue
		var node: Node3D = hold.item.node
		if hold.mode != "reach":
			node.global_transform = (pose as Transform3D) * (hold.offset as Transform3D)
			continue
		var ray: Variant = _ray(hand)
		if not ray is Array: continue
		var local: Vector3 = hold.local
		var away := clampf(local.length() + (_arm(hand) - float(hold.reach)) * float(hold.gain), REACH_RANGE.x, REACH_RANGE.y)
		# The wrist turns the prop about its own middle; the ray carries it.
		var turn := (pose as Transform3D).basis.orthonormalized() * (hold.turn as Basis).inverse()
		node.global_transform = Transform3D(turn * (hold.basis as Basis), (ray[0] as Vector3) + _ray_frame(ray[1]) * (local.normalized() * away))

## Shows which prop a grip would take, and lets the hand feel it come under. Public so a test can step it.
func _point() -> void:
	# Most of the time these are scenery. Release a previous hover once,
	# without polling a hand or touching the material on each idle frame.
	if not active or not visible:
		if not _hover.is_empty(): _hover.clear()
		if _halo.visible: _halo.visible = false
		if _hint.visible: _hint.visible = false
		return
	var shown := {}
	var by: String = HANDS[1]
	var tint := HALO
	if _holds.is_empty() and not controller_grips_only:
		for hand in HANDS:
			var item := pick(hand)
			if _hover.get(hand, {}) != item:
				_hover[hand] = item
				if marks and not item.is_empty(): felt.emit(hand, 0.12)
			if shown.is_empty() and not item.is_empty():
				shown = item
				by = hand
				if _bare(hand): tint = HALO_BARE
	elif not _hover.is_empty(): _hover.clear()
	# Held by a bare hand: the box stays, warm, where a controller would have felt the take.
	if shown.is_empty():
		for hand in _holds:
			if _holds[hand].bare:
				shown = _holds[hand].item
				tint = HALO_HELD
				break
	_halo.visible = marks and not shown.is_empty()
	if _halo.visible:
		var material := (_halo.mesh as BoxMesh).material as StandardMaterial3D
		if material.albedo_color != tint: material.albedo_color = tint
		var node: Node3D = shown.node
		_halo.global_transform = Transform3D(node.global_basis * Basis.from_scale((shown.extent as Vector3) * 1.04 + Vector3.ONE * 0.001), node.global_position)
	# The plate speaks of sticks and A/X: nothing for a bare hand.
	if not _holds.is_empty(): _show_hint({} if _holds.values()[0].bare else _holds.values()[0].item, _holds.keys()[0])
	else: _show_hint({} if shown.is_empty() or not marks or _bare(by) else shown, by)

## The prop the hint stands over right now; empty when it shows nothing. For tests and the debug report.
func hinted() -> Dictionary:
	return _hinted if _hint.visible else {}

## Says over `item` what the stick does to it in the mode that is on, and which key on `hand` changes that.
func _show_hint(item: Dictionary, hand: String) -> void:
	var head: Variant = _head() if not item.is_empty() else null
	_hint.visible = head is Transform3D
	if not _hint.visible: return
	_hinted = item
	var picture := stick_mode + "/" + hand
	if not _hint_textures.has(picture): _hint_textures[picture] = _hint_texture(HINTS[stick_mode], hand)
	((_hint.mesh as QuadMesh).material as StandardMaterial3D).albedo_texture = _hint_textures[picture]
	var node: Node3D = item.node
	var eye: Vector3 = (head as Transform3D).origin
	var away := (node.global_position - eye).length()
	# How far the prop stands above its middle as it is turned now; a towering one keeps the hint in view.
	var extent: Vector3 = item.extent
	var rise := (absf(node.global_basis.x.y) * extent.x + absf(node.global_basis.y.y) * extent.y + absf(node.global_basis.z.y) * extent.z) * 0.5
	var at := node.global_position + Vector3.UP * (minf(rise, away * 0.4) + away * HINT_SIZE)
	var facing := eye - at
	if facing.length() < 0.01:
		_hint.visible = false
		return
	var size := clampf(facing.length() * HINT_SIZE, 0.02, 3.0)
	_hint.global_transform = Transform3D(Basis.looking_at(-facing.normalized(), Vector3.UP).scaled(Vector3.ONE * size), at)

func _hint_texture(glyphs: Array, hand: String) -> Texture2D:
	var marks := ""
	for index in glyphs.size():
		marks += '<g transform="translate(%d 3) scale(0.75)" fill="none" stroke="white" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">%s</g>' % [5 + index * 20, HINT_GLYPHS[glyphs[index]]]
	# Two arrows chasing each other, then the key in its ring, in the accent the plate is edged with.
	marks += '<g fill="none" stroke="#7cc8ff" stroke-linecap="round" stroke-linejoin="round"><path d="M46.5 9.5H51.5M49.7 7.5L51.7 9.5 49.7 11.5M51.5 14.5H46.5M48.3 12.5L46.3 14.5 48.3 16.5" stroke-width="1.1"/><circle cx="59.5" cy="12" r="6.6" stroke-width="1.2"/><g transform="translate(59.5 12)" stroke-width="1.5">%s</g></g>' % HINT_KEYS[hand]
	var image := Image.new()
	if image.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="560" height="192" viewBox="0 0 70 24"><rect x="0.6" y="0.6" width="68.8" height="22.8" rx="11.4" fill="#0b1118" fill-opacity="0.8" stroke="#5cb8ff" stroke-opacity="0.7" stroke-width="0.7"/><path d="M24 7V17M44.5 7V17" stroke="white" stroke-opacity="0.25" stroke-width="0.6"/>%s</svg>' % marks) != OK: return null
	image.fix_alpha_edges()
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

## Where a hand's ray should end: the middle of what it holds, the near side of what it points
## at, or null for nothing.
func aim(hand: String) -> Variant:
	if _holds.has(hand): return (_holds[hand].item.node as Node3D).global_position
	var item: Dictionary = _hover.get(hand, {})
	if item.is_empty() or not _holds.is_empty(): return null
	var centre: Vector3 = (item.node as Node3D).global_position
	var ray: Variant = _ray(hand)
	if not ray is Array: return centre
	var near := _entry(item, ray[0], ray[1])
	return (ray[0] as Vector3) + (ray[1] as Vector3).normalized() * near if near > 0.02 and is_finite(near) else centre

## The prop under a hand's grip right now; empty when none. For tests and the debug report.
func hovered(hand: String) -> Dictionary:
	return _hover.get(hand, {})

## The share of full brightness everything shows at: props dim with their scene for a film.
func set_dim(level: float) -> void:
	if is_equal_approx(level, _dim): return
	_dim = clampf(level, 0.0, 1.0)
	for item in items:
		if item.has("picture"): Picture.dim(item, Color(_dim, _dim, _dim))
		if item.has("gaussian") and item.gaussian.has_method("set_dim"): item.gaussian.set_dim(_dim)
		if item.has("surfaces"): Surface.set_light(item.surfaces, Surface.OBJECT, _dim)
		if item.has("drawing_effects"): DoodleEffects.set_dim(item.drawing_effects, _dim)
		for source: BaseMaterial3D in item.get("drawing_lights", {}):
			item.drawing_lights[source].emission_energy_multiplier = source.emission_energy_multiplier * _dim
	_light()

## The two lamps make up for what the surroundings do not give: all of it over passthrough or a
## dark background, little in a scene that already has ambient light.
func _light() -> void:
	var surroundings: Environment = app.get("display").environment if app and app.get("display") else null
	var ambient := 0.0
	if surroundings and surroundings.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR:
		ambient = clampf(surroundings.ambient_light_energy * surroundings.ambient_light_color.get_luminance(), 0.0, 1.0)
	_key.light_energy = lerpf(1.1, 0.4, ambient) * _dim
	_fill.light_energy = lerpf(0.4, 0.0, ambient) * _dim
	var lit := items.any(func(item: Dictionary) -> bool: return item.kind == "model" and item.get("surfaces", []).is_empty())
	_key.visible = lit
	_fill.visible = lit and _fill.light_energy > 0.02

func relight() -> void:
	_light()

## Turns the key lamp round the upright by `degrees` (the model viewer's light button).
func turn_key(degrees: float) -> void:
	_key.rotation_degrees.y = fposmod(_key.rotation_degrees.y + degrees, 360.0)
	Surface.set_lamp_turn(deg_to_rad(_key.rotation_degrees.y - KEY_YAW))

func _pose(hand: String) -> Variant:
	if not pose_source.is_null(): return pose_source.call(hand)
	return grip_pose(hand)

## The drawing palette uses the same wrist / grip as a held model, never the aim ray.
func grip_pose(hand: String) -> Variant:
	# A bare hand: its wrist, from the joints (main.gd); null with a controller in that hand.
	var wrist: Variant = app._prop_hand_pose(hand) if app and app.has_method("_prop_hand_pose") else null
	if wrist is Transform3D: return wrist
	var tracker := XRServer.get_tracker(hand) as XRPositionalTracker
	if tracker == null or not tracker.has_pose("grip") or app == null: return null
	var grip := tracker.get_pose("grip")
	if not grip.has_tracking_data or grip.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE: return null
	return ((app.get("xr_origin") as Node3D).global_transform * grip.get_adjusted_transform()).orthonormalized()

func _ray(hand: String) -> Variant:
	if not ray_source.is_null(): return ray_source.call(hand)
	# The pointer ray, a bare hand's included (on Space Pro, the eyes').
	if app and app.has_method("_device_ray"): return app._device_ray(hand)
	return app._controller_ray(hand) if app and app.has_method("_controller_ray") else null

func _touch(hand: String) -> Variant:
	var point: Variant = touch_source.call(hand) if not touch_source.is_null() else (app._prop_touch(hand) if pose_source.is_null() and app and app.has_method("_prop_touch") else null)
	if point is Vector3: return point
	var pose: Variant = _pose(hand)
	return (pose as Transform3D).origin if pose is Transform3D else null

func _bare(hand: String) -> bool:
	if not bare_source.is_null(): return bare_source.call(hand)
	return _holds.has(hand) and _holds[hand].bare or (pose_source.is_null() and app != null and app.has_method("_prop_hand_pose") and app._prop_hand_pose(hand) is Transform3D)

func _head() -> Variant:
	if not head_source.is_null(): return head_source.call()
	var camera: Variant = app.get("xr_camera") if app else null
	return (camera as Node3D).global_transform if camera is Node3D and (camera as Node3D).is_inside_tree() else null

func snapshot() -> Dictionary:
	var rows := []
	for item in items:
		var node: Node3D = item.node
		rows.append({"id": item.id, "kind": item.kind, "title": item.title, "size": size_of(item), "triangles": item.triangles, "batches": item.batches,
			"texture_bytes": item.texture_bytes, "cached": item.cached, "position": [node.global_position.x, node.global_position.y, node.global_position.z]})
	return {"props": rows, "triangles": triangles(), "resident_splats": resident_splats(),
		"reserved_splats": splats(), "drawn_splats": drawn_splats(), "busy": busy, "error": error, "active": active, "held": _holds.keys(), "stick_mode": stick_mode, "hinted": str(hinted().get("id", "")), "key": _key.light_energy, "fill": _fill.light_energy if _fill.visible else 0.0}

func _exit_tree() -> void:
	if _gaussian_budget: _gaussian_budget.controller.stop()
	if _gaussian_thread:
		_gaussian_thread.wait_to_finish()
		_gaussian_thread = null
		_gaussian_load = {}
		busy = false
	if _picture_task >= 0: WorkerThreadPool.wait_for_task_completion(_picture_task)
	_picture_task = -1
