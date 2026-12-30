extends Node
## Imported scenes as a viewing environment. An active scene sits on top of the plain dark
## background, so the built-in scenes and their logic never see it: choosing any background
## in the scene menu simply turns the imported scene off.
signal lighting_changed
signal view_relocated(previous: Transform3D, current: Transform3D)

const SeatPlacement := preload("res://scripts/seat_placement.gd")
const Library := preload("res://scripts/scene_import/scene_import_library.gd")
const ShaderWarmup := preload("res://scripts/shader_warmup.gd")
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Gaussian := preload("res://scripts/scene_import/scene_import_gaussian.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Unity := preload("res://scripts/scene_import/scene_import_unity.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const Light := preload("res://scripts/scene_import/scene_light.gd")
const Platform := preload("res://scripts/scene_import/scene_import_platform.gd")
const Motion := preload("res://scripts/scene_import/scene_import_motion.gd")
const Sound := preload("res://scripts/scene_import/scene_import_sound.gd")
const Layout := preload("res://scripts/scene_import/scene_import_layout.gd")
const Audit := preload("res://scripts/scene_import/scene_import_audit.gd")
const Gallery := preload("res://scripts/scene_import/scene_gallery.gd")
const GalleryView := preload("res://scripts/scene_import/scene_gallery_view.gd")
const Panorama := preload("res://scripts/app_background.gd")
## The card that stands for a file still being copied in.
const ADDING := "adding"
## On a lamp: the reach it was made with, before the scene's size was applied.
const LIGHT_REACH := "scene_reach"
const SECTION := "scene_import"
const BAKE_STEPS := [1.0, 0.5, 0.0]
const THUMBNAIL_SIZE := Vector2i(384, 216)
## A render layer of its own, so the thumbnail camera sees the scene and nothing else in the world.
const THUMBNAIL_LAYER := 1 << 19
const EYE_HEIGHT := 1.6
## Watching in place takes one of these; each is an eye height above the level the viewer is on.
## Entry files store indices. In particular, 2 has always meant lying down.
const POSTURES := ["stand", "sit", "lie", "recline"]
const BODY_HEIGHT_KEY := "body_height"
## Centimetres: the range of the setting and its default.
const BODY_HEIGHT := Vector3(140, 200, 170)
## A head this low above the floor is a headset that is not tracking yet.
const TRACKED_HEAD := 0.2
const FilmLight := preload("res://scripts/environments/cinema_film_light.gd")
const XrFloor := preload("res://scripts/xr_floor.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
## Reflected screen light, as with the built-in scenes: medium by default, then high, off, low.
const SCREEN_LIGHT_STEPS := [0.7, 1.0, 0.0, 0.35]
## Ambient for imported glTF scenes: bright when the scene brings no light of its own, low when it does,
## so its lamps set the mood and only the corners they miss stay dark.
const AMBIENT := 0.75
const LIT_AMBIENT := 0.1
const SLOW_SAMPLE_MS := 1000
const SLOW_SETTLE := 0.35
## How long the scene takes to dim for a film and come back, and how often the fade is applied.
const DIM_SECONDS := 0.8
const DIM_APPLY_SECONDS := 0.1
var app: Node
var library := Library.new()
var active_id := ""
var pending_id := ""
var error := ""
var bake := 1.0
var _root: Node3D
var _gaussian: Gaussian
## A scan can have a foot-level home while the viewer is currently in flight.
var _spawn_grounded := false
var _grounded := false
var _pending_thumbnail := false
var _sky: Sky
var _source := ""
var _shown := false
var _selecting := false
## One successful transition, only for this run. No room files or history stack.
var _exit_target := {}
var _spawn := Transform3D.IDENTITY
var _thumbnails := {}
## Counts card pictures taken, so the menu notices one that replaced another.
var _shots := 0
var screen_light := 0.7
## The scene's brightness while a film plays, as a share of its own; 1 leaves it alone.
var play_dim := 1.0
var _dimmed := 1.0
var _dim_wait := 0.0
var _sky_tint: Variant
var _film: Node = FilmLight.new()
var _lamp := SpotLight3D.new()
var _ambient_saved := {}
var _lights: Array[Light3D] = []
## What a glTF or FBX scene is drawn with, and which of the studio's settings lights it.
var _surfaces: Array[ShaderMaterial] = []
var _studio := Surface.ROOM
var _thrown := Color.BLACK
var _backdrop: ShaderMaterial
## The daylight outside a scene that had its light worked out (scene_light.gd), shown unless the viewer chose something else.
var _room_gain := Vector3.ONE
var _light_folder := ""
var _bearing := "auto"
var _wanted_bearing := "auto"
var _light_thread: Thread
var _light_owner := 0
var _baking := ""
var _turn_failed := false
var _day: Sky
var _day_backdrop: ShaderMaterial
var _loader: RefCounted
var _layout := {}
var motion := Motion.new()
var sound := Sound.new()
var gallery := Gallery.new()
## The gallery scene asked for last: the one to open when it arrives. Earlier ones only land in the library.
var _gallery_wanted := ""
var _gallery_taking := ""
## Loads the panorama a viewer puts behind a scene that came without a sky.
var _panorama: Node = Panorama.new()
var posture := "stand"
## Shared between ordinary imported rooms for this run, independent of the cinema.
var view_tilt_degrees := 0
var _level_rig: Variant = null
var _view_right := Vector3.RIGHT
var body_height := BODY_HEIGHT.z
## How far the scene is raised from where its level meets the real floor.
var _raised := 0.0
var _calibrated := false
## What the scene on show was read as, for the diagnostic log (no titles: they can be the viewer's own file names).
var _entry_report := {}
## When to log how the scene actually shows after entering it (0: nothing due), and the latest it waits for a warm-up.
var _view_due_ms := 0
var _view_deadline_ms := 0
const VIEW_AFTER_MS := 4000
const VIEW_WAIT_MS := 20000
## Where the viewer fixed the screen, in the scene's space (see Library.screen_pin); null while it follows them.
var _pin: Variant = null
## What the pinned screen was last placed from, and where it ended up: placed again when any of it changes.
var _pin_applied := []
## The worker looking for room ahead of the entry point, for a scene's first screen place; -1 when none.
var _screen_task := -1
var _screen_generation := 0
## Where a following screen was put on entry, in the scene's space, until the head is tracked:
## the scene still rises to the posture's height then, and the screen goes with it.
var _follow_place: Variant = null

func setup(owner: Node) -> void:
	app = owner
	Platform.configure()
	if Engine.has_singleton("QuestPlayer"): library.platform = Engine.get_singleton("QuestPlayer")
	add_child(library)
	library.load_catalog()
	library.added.connect(_added)
	add_child(motion)
	if Gallery.offered(): gallery.load_catalog()
	add_child(gallery)
	_panorama.choice = "dark"
	add_child(_panorama)
	_panorama.changed.connect(func() -> void:
		if _root and not _panorama.loading: app._update_background())
	bake = clampf(float(app.settings.get_value(SECTION, "bake", 1.0)), 0.0, 1.0)
	screen_light = clampf(float(app.settings.get_value(SECTION, "screen_light", 0.7)), 0.0, 1.0)
	play_dim = clampf(float(app.settings.get_value(SECTION, "play_dim", 1.0)), 0.05, 1.0)
	body_height = clampf(float(app.settings.get_value(SECTION, BODY_HEIGHT_KEY, BODY_HEIGHT.z)), BODY_HEIGHT.x, BODY_HEIGHT.y)
	Unity.ensure_globals()
	_film.fast_layer = app.get("modern_gpu") == true
	# Reading the viewport four times a second cost about four FPS in imported
	# rooms. Limit only that fallback, not the layer or asynchronous GPU copies.
	_film.eye_buffer_interval_ms = SLOW_SAMPLE_MS
	add_child(_film)
	_lamp.shadow_enabled = false
	_lamp.light_specular = Loader.LAMP_GLOSS
	_lamp.spot_angle = 80.0
	_lamp.spot_angle_attenuation = 0.6
	_lamp.visible = false
	add_child(_lamp)
	var saved := str(app.settings.get_value(SECTION, "active", ""))
	# Back to the scene the viewer left on, when the plain background it sits on is still chosen.
	if library.entries.has(saved) and app.background.choice == "dark": activate.call_deferred(saved, false)

func tier() -> String:
	return Budget.LOW if app.get("low_end_gpu") else Budget.HIGH

## Where the load of the pending scene has got to ({stage, fraction}; fraction -1 when unknown).
func load_progress() -> Dictionary:
	if pending_id.is_empty() or _loader == null:
		return {}
	return _loader.progress()

func snapshot() -> Dictionary:
	var rows := library.rows()
	# What is happening to the scene being brought in, for its card: copying first, then each import stage.
	var stage := ""
	var fraction := -1.0
	if library.busy:
		rows.append({"id": ADDING, "title": library.adding.get_basename(), "added": int(Time.get_unix_time_from_system()) + 1, "summary": {}, "thumb": false})
		stage = "Copying file"
		fraction = library.progress()
	elif not pending_id.is_empty() and _loader:
		var state: Dictionary = _loader.progress()
		stage = str(state.stage)
		fraction = float(state.fraction)
	return {"rows": rows, "active": active_id, "pending": ADDING if library.busy else pending_id, "busy": library.busy,
		"stage": stage, "stage_progress": snappedf(fraction, 0.01) if fraction >= 0.0 else -1.0,
		"error": error if not error.is_empty() else library.error, "bake": bake, "tier": tier(), "screen_light": screen_light,
		"gallery": {"rows": gallery.snapshot(library.origins()), "anchor": str(app.settings.get_value(SECTION, "gallery_anchor", ""))},
		"gaussian": _gaussian != null, "can_walk": can_walk(), "baked": _source == "unity" and _root != null, "movement": motion.mode, "posture": posture, "play_dim": play_dim, "size": library.size(active_id), "size_stop": library.size_stop(active_id), "size_fine": library.size_fine(active_id), "own_sky": _sky != null, "daylight": _day != null,
		"direction": _wanted_bearing, "turning": _bearing != _wanted_bearing, "turn_failed": _turn_failed,
		"lighting": library.lighting(active_id), "light_percent": library.light_percent(active_id), "backdrop": library.backdrop(active_id),
		"screen_pinned": _pin is Transform3D, "shots": _shots, "floor_ready": _gaussian != null or motion.prepared or motion.mode == Motion.FIXED}

func add(uri: String, title: String, bytes: int = -1) -> void:
	error = ""
	library.add(uri, title, bytes)

## A picked file is in the library: go straight on to showing it, so one choice reads as one action.
func _added(id: String, fresh: bool) -> void:
	if not _gallery_taking.is_empty():
		# From the gallery: it arrives the way its catalogue entry describes it, and only the scene
		# asked for last opens, so several can be fetched in a row without the room changing each time.
		if fresh: _apply_preset(id, gallery.row(_gallery_taking))
		if _gallery_taking == _gallery_wanted:
			_gallery_wanted = ""
			activate(id)
		return
	activate(id)
	if not fresh: error = "Already in My scenes"

## Asks the gallery for a scene; it opens once it is here unless another is asked for meanwhile.
func gallery_get(slug: String) -> void:
	error = ""
	if gallery.request(slug, tier()): _gallery_wanted = slug

func gallery_cancel(slug: String) -> void:
	gallery.cancel(slug)
	if _gallery_wanted == slug: _gallery_wanted = ""

## Where the viewer was in the gallery, by the first scene on that page: page numbers shift when the list does.
func gallery_anchor(slug: String) -> void:
	if str(app.settings.get_value(SECTION, "gallery_anchor", "")) == slug: return
	app.settings.set_value(SECTION, "gallery_anchor", slug)
	app.settings.save(app.settings_path)

func gallery_preview(slug: String) -> Texture2D:
	return gallery.preview(slug)

## Downloads that have arrived whole go into the library, one at a time and never across a copy.
func _take_downloads() -> void:
	if library.busy: return
	for item in gallery.rows:
		var path: String = gallery.ready_path(item.slug)
		if path.is_empty(): continue
		_gallery_taking = item.slug
		var taken := library.adopt(path, GalleryView.title(item) + "." + path.get_extension(), item.slug)
		_gallery_taking = ""
		gallery.settle(item.slug, "" if taken else (library.error if not library.error.is_empty() else "Could not save scene"))
		return

## The entry point, posture, panorama and card picture the catalogue gives a scene; the viewer can change any of them after.
func _apply_preset(id: String, item: Dictionary) -> void:
	var preset: Dictionary = item.get("preset", {})
	var place: Variant = preset.get("entry")
	if place is Array and place.size() == 4 and place.all(func(value: Variant) -> bool: return (value is float or value is int) and is_finite(value)):
		library.set_entry(id, Transform3D(Basis(Vector3.UP, float(place[3])), Vector3(place[0], place[1], place[2])), maxi(0, POSTURES.find(str(preset.get("posture", "stand")))))
	if str(preset.get("backdrop", "")) in Panorama.BUILTINS: library.set_backdrop(id, str(preset.backdrop))
	var picture := gallery.preview(str(item.get("slug", "")))
	if picture and not FileAccess.file_exists(library.thumbnail_path(id)):
		DirAccess.make_dir_recursive_absolute(library.thumbnail_path(id).get_base_dir())
		if picture.get_image().save_jpg(library.thumbnail_path(id), 0.85) == OK: library.remember_thumb(id)

func remove(ids: Array) -> void:
	ids = ids.filter(func(id): return library.entries.has(str(id)))
	if ids.is_empty(): return
	# In a room the scene on show is the room's: it stays.
	if ids.has(active_id) and app.has_method("room_scene_allows") and not app.room_scene_allows(): return
	if ids.has(active_id) or ids.has(pending_id): deactivate()
	for id in ids: _thumbnails.erase(str(id))
	library.remove(ids)
	# What the viewer had standing in those scenes goes with them.
	var decor: Variant = app.get("scene_decor")
	if decor != null: decor.forget_scenes(ids)

## The scene on show as a place to put things in: where its own space sits in the world; null when none shows.
func space() -> Variant:
	return _root.global_transform if _shown and _root != null else null

## The share of its own brightness the scene shows at now (down while a film plays).
func dimmed() -> float:
	return _dimmed if _shown else 1.0

func _previous_environment(id: String) -> Dictionary:
	if app.get("room_scene_changing") == true or library.visiting.has(id) or library.visiting.has(active_id): return {}
	if not active_id.is_empty(): return {"scene": active_id}
	var background := str(app.scenery.global_background_id()) if app.scenery.has_method("global_background_id") else str(app.background.choice)
	return {} if background in ["", "dark", "custom"] else {"background": background}

func activate(id: String, remember: bool = true) -> void:
	if app.has_method("room_scene_allows") and not app.room_scene_allows():
		if app.has_method("room_scene_denied"): app.room_scene_denied()
		return
	if not library.entries.has(id) or not pending_id.is_empty() or not Library.supported(library.source_path(id)): return
	if id == active_id and _root != null: return
	var previous := _previous_environment(id) if remember else {}
	error = ""
	pending_id = id
	if app.background.choice != "dark" or (app.scenery.has_method("global_background_pending") and app.scenery.global_background_pending()):
		_selecting = true
		app.scenery.select("global", "dark")
		_selecting = false
	_loader = Loader.new()
	_loader.finished.connect(_loaded.bind(id, previous, _loader.get_instance_id()), CONNECT_ONE_SHOT)
	var options := {"cache_dir": library.directory, "scene_size": library.size(id)}
	var item: Dictionary = library.entries.get(id, {})
	# Scenes of our own gallery were brought to size by hand; a room's scene is as large as its host has it.
	if library.visiting.has(id): options["unit"] = float(item.get("unit", 1.0))
	elif not str(item.get("origin", "")).is_empty(): options["unit"] = 1.0
	# Scenes read before rooms had a sound are read again only for someone who listens for it.
	if app.has_method("scene_sound_wanted"): options["room"] = app.scene_sound_wanted()
	if library.entry(id) is Transform3D: options["entry"] = (library.entry(id) as Transform3D).origin
	_loader.start(library.source_path(id), tier(), options)

func _loaded(result: Dictionary, id: String, previous: Dictionary, request: int) -> void:
	var wanted := _loader != null and _loader.get_instance_id() == request and pending_id == id and library.entries.has(id)
	var keep: String = _loader.light_folder if wanted and _loader is Loader else ""
	if wanted: _loader = null
	pending_id = "" if wanted else pending_id
	if not wanted or result.has("error"):
		if result.has("root"): result.root.free()
		if wanted: error = str(result.get("error", "Scene could not be read")).left(120)
		return
	_release()
	_exit_target = previous
	var info: Dictionary = result.info
	_root = result.root
	_sky = info.get("sky") as Sky
	_backdrop = Unity.sky_backdrop(_sky)
	if _sky == null and info.get("light", {}).has("surfaces"):
		_light_folder = keep
		_day = Light.day()
		_day_backdrop = Light.day_backdrop()
		RenderingServer.frame_pre_draw.connect(_place_light)
	_layout = info.layout
	_source = str(info.get("source", ""))
	if _source == "gaussian": _gaussian = _root.get_node("Splats") as Gaussian
	_lights.assign(_root.find_children("*", "Light3D", true, false).filter(func(light: Node) -> bool: return light.has_meta(Loader.LIGHT_ENERGY)))
	_surfaces = Surface.materials(_root) if _source != "unity" and _gaussian == null else ([] as Array[ShaderMaterial])
	# A car or a statue opened as a scene is looked at from outside, and shines as it would in a showroom.
	_studio = Surface.LAMPLIT if not _lights.is_empty() else Surface.OBJECT if _layout.get("source") == "outside" else Surface.ROOM
	Surface.set_light(_surfaces, _studio, _dimmed)
	# The viewer's floor position lands on the scene's spawn point, facing what the spawn faces.
	var origin := (app.xr_origin as Node3D).global_transform
	var head := (app.xr_camera as Node3D).global_transform
	var facing := Transform3D(SeatPlacement.upright(head.basis), Vector3(head.origin.x, origin.origin.y, head.origin.z))
	if _gaussian:
		# Scans keep their original capture heading when looking straight up.
		var ahead := -head.basis.z
		ahead.y = 0.0
		facing.basis = Basis.looking_at(ahead.normalized()) if ahead.length() > 0.2 else Basis.IDENTITY
	_view_right = facing.basis.x
	var ratio := library.take_unit(id, float(info.get("unit", 1.0)))
	var decor: Variant = app.get("scene_decor")
	if ratio != 1.0 and decor != null and not library.visiting.has(id): decor.rescale_scene(id, ratio)
	# A place the viewer picked for this scene comes before the one the scene or its layout gives.
	var chosen: Variant = library.entry(id)
	_spawn = chosen if chosen is Transform3D else (info.layout.spawn as Transform3D).orthonormalized()
	if _gaussian:
		_spawn_grounded = library.entry_grounded(id) if chosen is Transform3D else _layout.source == "floor"
	var size := library.size(id)
	_root.transform = facing * Transform3D(Basis.from_scale(Vector3.ONE * size), Vector3.ZERO) * _spawn.affine_inverse()
	_size_lights(size)
	_root.visible = false
	app.add_child(_root)
	if _gaussian:
		_gaussian.head_provider = _eye_pose
	else:
		ShaderWarmup.cover(_root, "scene:" + id)
	_sky_tint = (_sky.sky_material as ShaderMaterial).get_shader_parameter("tint") if _sky and _sky.sky_material is ShaderMaterial else null
	if _source == "unity": Unity.set_look(_root, 1.0, bake)
	motion.attach(_root, info.stats.bounds, _gaussian != null, _gaussian.ground if _gaussian else null)
	_pin = library.screen_pin(id)
	_enter_pose(id)
	if library.screen_pin(id) == null: _probe_screen(id)
	sound.enter(info.get("room", {}), _spawn.origin + Vector3.UP * eye_height() / size, size)
	_load_backdrop(library.backdrop(id) if _sky == null else "")
	active_id = id
	if _day:
		_apply_lighting()
		if _room_gain != Vector3.ZERO: set_direction(library.direction(id))
	app.settings.set_value(SECTION, "active", id)
	app.settings.save(app.settings_path)
	# Replace a former capture-eye picture once when the automatic view changes.
	var refresh_card := false
	if _gaussian and chosen == null:
		var previous_summary: Dictionary = library.entries[id].summary.get(tier(), {})
		refresh_card = (bool(previous_summary.get("floor_spawn", false)) != _spawn_grounded
			or bool(previous_summary.get("outside_spawn", false)) != (_layout.source == "outside"))
	if not result.get("cached", false): library.note_summary(id, tier(), info)
	app._update_background()
	# A room's scene is not the viewer's: no card picture for it. One read anew may look different now.
	if not library.visiting.has(id): _capture_thumbnail(id, refresh_card or not result.get("cached", false))
	var stats: Dictionary = info.get("stats", {})
	var actions: Dictionary = info.get("actions", {})
	var gallery_slug := str(library.entries[id].get("origin", ""))
	_entry_report = {"id": id.left(8), "origin": gallery_slug if not gallery_slug.is_empty() else "own",
		"format": library.source_path(id).get_extension().to_lower(), "source": _source, "tier": str(info.get("tier", "")),
		"cached": bool(result.get("cached", false)), "unit": snappedf(float(info.get("unit", 1.0)), 0.0001), "triangles": int(stats.get("triangles", 0)), "batches": int(stats.get("batches", 0)),
		"over_budget": info.get("over_budget", []), "culled": int(actions.get("meshes_culled", 0)),
		"thinned": int(actions.get("triangles_thinned", 0)), "joined": int(actions.get("meshes_joined", 0)),
		"bounds": stats.get("bounds", AABB()), "picked_entry": chosen is Transform3D}
	if _gaussian:
		_entry_report.merge({"splats": stats.splats, "drawn": stats.drawn, "can_walk": can_walk(), "entry_grounded": _spawn_grounded})
		if _gaussian.ground: _entry_report["ground"] = _gaussian.ground.summary()
	DiagnosticLog.record("scene_enter", diagnostic())
	_view_due_ms = Time.get_ticks_msec() + VIEW_AFTER_MS
	_view_deadline_ms = Time.get_ticks_msec() + VIEW_WAIT_MS

## How large the scene is shown now, as a share of the size it was modelled at.
func size() -> float:
	return _root.global_basis.get_scale().x if _root != null else 1.0

## Sets the size from its coarse stop and fine share (see the library's SIZE_STOPS).
func set_size_parts(stop: int, fine: float) -> bool:
	stop = clampi(stop, 0, library.SIZE_STOPS.size() - 1)
	return set_size(library.SIZE_STOPS[stop] * clampf(fine, library.SIZE_FINE.x, library.SIZE_FINE.y), stop)

## Shows the scene larger or smaller about the floor under the viewer, and remembers it for this scene.
func set_size(value: float, stop: int = -1) -> bool:
	if app.has_method("room_scene_allows") and not app.room_scene_allows(): return false
	if not _shown or not library.entries.has(active_id): return false
	if not library.set_size(active_id, value, stop):
		error = "Could not save scene library"
		return false
	error = ""
	var factor := library.size(active_id) / size()
	if is_equal_approx(factor, 1.0): return true
	var under := _eye_pose().origin if _gaussian and not _grounded else _feet() + Vector3.UP * _raised
	_root.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * factor), under - under * factor) * _root.global_transform
	motion.resize_home(_spawn.origin, factor)
	_size_lights(size())
	_pin_applied = []
	_place_screen()
	return true

## A lamp's reach is in metres whatever its node's scale: it is kept in step with the scene's size.
func _size_lights(size: float) -> void:
	for light in _root.find_children("*", "Light3D", true, false):
		var reach := "omni_range" if light is OmniLight3D else "spot_range" if light is SpotLight3D else ""
		if reach.is_empty(): continue
		if not light.has_meta(LIGHT_REACH): light.set_meta(LIGHT_REACH, light.get(reach))
		light.set(reach, float(light.get_meta(LIGHT_REACH)) * size)

## A place kept in the scene's space, out in the world: where it is, turned as it was, never resized.
func _out(place: Transform3D) -> Transform3D:
	var pose := _root.global_transform * place
	pose.basis = pose.basis.orthonormalized()
	return pose

## The scene menu chose a background: an imported scene only lives on the dark one it set itself.
func background_selected() -> void:
	if not _selecting: deactivate()

## Exiting is distinct from stopping flight, returning to the entry point
## and deleting a scene. Release first so a failed restore stays on dark.
func exit_scene() -> bool:
	if active_id.is_empty() or not pending_id.is_empty() or library.busy: return false
	if app.get("room_scene_changing") == true or library.visiting.has(active_id): return false
	if app.has_method("room_scene_allows") and not app.room_scene_allows(): return false
	var previous := _exit_target
	error = ""
	deactivate()
	var id := str(previous.get("scene", ""))
	if library.entries.has(id) and not library.visiting.has(id) and FileAccess.file_exists(library.source_path(id)):
		activate(id, false)
	elif previous.has("background"):
		app.scenery.select("global", str(previous.background))
	return true

func deactivate() -> void:
	_exit_target = {}
	if _root == null and active_id.is_empty() and pending_id.is_empty(): return
	pending_id = ""
	_loader = null
	# A screen left fixed in the scene could be anywhere: it comes back in front of the viewer.
	var pinned := screen_pinned()
	_release()
	active_id = ""
	app.settings.set_value(SECTION, "active", "")
	app.settings.save(app.settings_path)
	app._update_background()
	if pinned and app.has_method("_place_screen"): app._place_screen(true)

func _release() -> void:
	_restore_level_view()
	# The sky and the panorama outlive the scene: hand them back at full brightness.
	_dimmed = 1.0
	_apply_dim()
	_ambient(false)
	_stop_screen_light()
	motion.detach()
	sound.leave()
	if _root: _root.queue_free()
	_root = null
	_gaussian = null
	_spawn_grounded = false
	_grounded = false
	_pending_thumbnail = false
	_sky = null
	_lights.clear()
	_surfaces.clear()
	_backdrop = null
	if _day: RenderingServer.frame_pre_draw.disconnect(_place_light)
	_room_gain = Vector3.ONE
	_light_folder = ""
	_bearing = "auto"
	_wanted_bearing = "auto"
	_turn_failed = false
	_day = null
	_day_backdrop = null
	_layout = {}
	_source = ""
	_shown = false
	_raised = 0.0
	_pin = null
	_pin_applied = []
	_screen_generation += 1
	_follow_place = null
	_entry_report = {}
	_view_due_ms = 0

## Called by the background update with whether scenery may show right now; returns whether the scene does.
func present(allowed: bool) -> bool:
	var was_shown := _shown
	_shown = allowed and _root != null
	if was_shown != _shown: _sync_view_tilt()
	if _root: _root.visible = _shown
	_ambient(_shown and _source != "unity" and _gaussian == null)
	if not _shown:
		_stop_screen_light()
		motion.suspend()
	return _shown

## A pinned screen goes back to its place in the scene; otherwise the ordinary screen stays in
## front of the viewer. Screens named by the scene's author are not used.
func _place_screen() -> void:
	var video: Node = app.get("video")
	if video == null or app.get("photo_active") or video.geometry != Geometry.Geometry.FLAT or not video.has_method("set_flat_world_pose"): return
	if screen_pinned():
		# Kept by the middle of its bottom edge, so a resized screen still stands where it stood.
		var pose := _out(_pin as Transform3D)
		pose.origin += pose.basis.y * _screen_height(video) * 0.5
		video.set_flat_world_pose(pose)
		_pin_applied = [_root.global_transform, video._flat.size, video.screen_rotation, video.global_transform * video.flat_pose]

## How tall the picture stands as it is turned on its screen.
static func _screen_height(video: Node) -> float:
	var turn := deg_to_rad(float(video.screen_rotation))
	var size: Vector2 = video._flat.size
	return absf(cos(turn)) * size.y + absf(sin(turn)) * size.x

## Entering a scene, the screen is put in front of the entry point, at the viewer's usual distance
## or short of the wall ahead, so a small room never leaves it outside or where the last scene had
## it. It keeps following the viewer from there: only the viewer pins it.
func _probe_screen(id: String) -> void:
	# Lying, the viewer looks up: a screen ahead at floor level would be out of sight.
	if _screen_task >= 0 or _root == null or posture == "lie" or app.get("video") == null: return
	# Worked out in the scene's own space, where the viewer's metre is this long.
	var metre := 1.0 / size()
	var eye := _spawn.origin + Vector3.UP * eye_height() * metre
	var heading := Basis(Vector3.UP, _spawn.basis.get_euler().y)
	if _gaussian:
		# No triangle mesh to probe. A floor entry uses the same eye height
		# and lower screen limit as a mesh. A flying entry already is the eye.
		var video: Node = app.video
		_follow_place = Layout.default_screen(eye if _spawn_grounded else _spawn.origin, _spawn.origin.y if _spawn_grounded else -INF,
			heading, float(video.screen_distance) * metre, INF, _screen_height(video) * metre)
		_place_following()
		if _calibrated: _follow_place = null
		return
	var reach := (maxf(float(app.video.screen_distance), Layout.SCREEN_NEAREST) + Layout.SCREEN_WALL_GAP) * metre
	var jobs := Layout.probe_jobs(_root, eye, heading, reach)
	var generation := _screen_generation
	_screen_task = WorkerThreadPool.add_task(func() -> void:
		var free := Layout.free_ahead(jobs, eye, heading, reach)
		_probed.call_deferred(id, generation, eye, heading, free))

func _probed(id: String, generation: int, eye: Vector3, heading: Basis, free: float) -> void:
	WorkerThreadPool.wait_for_task_completion(_screen_task)
	_screen_task = -1
	# Left, swapped or pinned by the viewer in the meantime: a scene entered since still needs its own.
	if generation != _screen_generation or id != active_id or _root == null or library.screen_pin(id) != null:
		if _root != null and generation != _screen_generation and library.screen_pin(active_id) == null: _probe_screen(active_id)
		return
	var video: Node = app.get("video")
	var metre := 1.0 / size()
	var place := Layout.default_screen(eye, _spawn.origin.y, heading, float(video.screen_distance) * metre, free, _screen_height(video) * metre)
	_follow_place = place
	_place_following()
	if _calibrated: _follow_place = null

## Puts a screen that follows the viewer at its place for this entry; it follows them from there.
func _place_following() -> void:
	var video: Node = app.get("video")
	if video == null or app.get("photo_active") or video.geometry != Geometry.Geometry.FLAT or screen_pinned(): return
	var pose := _out(_follow_place as Transform3D)
	pose.origin += pose.basis.y * _screen_height(video) * 0.5
	video.set_flat_world_pose(pose)
	# Following from here on, not from where the last scene had it.
	if app.has_method("_capture_follow_screen"): app._capture_follow_screen(video, app._head_pose())

func _exit_tree() -> void:
	if _light_thread: _light_thread.wait_to_finish()
	_light_thread = null
	if _level_rig != null and is_instance_valid(app.xr_origin) and app.xr_origin.is_inside_tree():
		app.xr_origin.global_transform = _level_rig
	if _screen_task >= 0: WorkerThreadPool.wait_for_task_completion(_screen_task)
	sound.leave()

## Straight on for someone who has just entered, wherever the scene was turned to since: songs come from there.
func front() -> Basis:
	return SeatPlacement.upright((_root.global_transform * _spawn).basis) if _root else Basis.IDENTITY

## Whether the flat video stays where the viewer fixed it in this scene, rather than in front of them.
func screen_pinned() -> bool:
	# A cut-out person (Alpha) is placed on its own: the pin is where the movie screen stands.
	var portrait: Variant = app.get("portrait_screen")
	if portrait != null and portrait.active: return false
	var video: Node = app.get("video")
	return _shown and _pin is Transform3D and video != null and not app.get("photo_active") and video.geometry == Geometry.Geometry.FLAT

## Fixes the screen in the scene where it is now, or lets it follow the viewer again from where it is.
func set_screen_pinned(on: bool) -> bool:
	if not _shown or not library.entries.has(active_id): return false
	var place: Variant = null
	if on:
		var video: Node = app.get("video")
		if video == null: return false
		var pose: Transform3D = video.global_transform * video.flat_pose
		# Nothing open: the screen would come up in front, at its usual distance.
		if str(video.get("local_uri")).is_empty() and app.has_method("_view_pose"):
			var ahead: Variant = app._view_pose(video.screen_distance, 0.0)
			if ahead is Transform3D: pose = ahead
		pose.basis = pose.basis.orthonormalized()
		pose.origin -= pose.basis.y * _screen_height(video) * 0.5
		place = _root.global_transform.affine_inverse() * pose
	if not library.set_screen_pin(active_id, place):
		error = "Could not save scene library"
		return false
	error = ""
	_pin = library.screen_pin(active_id)
	_pin_applied = []
	return true

func _pin_held(video: Node) -> bool:
	return _pin_applied.size() == 4 and (_pin_applied[0] as Transform3D).is_equal_approx(_root.global_transform) \
		and (_pin_applied[1] as Vector2).is_equal_approx(video._flat.size) and is_equal_approx(float(_pin_applied[2]), float(video.screen_rotation)) \
		and (_pin_applied[3] as Transform3D).is_equal_approx(video.global_transform * video.flat_pose)

# Free movement, to the player, is the same thing here as in the built-in scenes: the members
# below are the ones it drives on whichever scene is showing.

## Whether there is a scene on show to move through.
func movable() -> bool:
	return _shown

func is_gaussian() -> bool:
	return _gaussian != null

func can_walk() -> bool:
	return _gaussian == null or _gaussian.ground != null

## "watch" while the viewer stays put, "move" while walking or flying.
var interaction: String:
	get: return "move" if _shown and motion.moving() else "watch"

func set_interaction(value: String) -> bool:
	if not _shown: return false
	_set_motion(motion.resume_mode() if value == "move" else Motion.FIXED)
	return true

## What the viewer is doing in the scene: a posture while watching, else the way of moving.
func stance() -> String:
	return motion.mode if motion.moving() else posture

## A posture stops at the viewer's own landing. Walk and fly start moving.
func set_stance(value: String) -> void:
	if not _shown: return
	if value in POSTURES:
		posture = value
		_set_motion(Motion.FIXED)
		_settle()
	elif value in [Motion.WALK, Motion.FLY]: _set_motion(value)

func _set_motion(mode: String) -> void:
	var was_moving := motion.moving()
	motion.set_mode(mode)
	if was_moving == motion.moving() or _gaussian: return
	# The viewer can turn while roaming. Keep this new horizontal axis fixed
	# throughout the next viewing session, even while pointing at the slider.
	if was_moving: _view_right = SeatPlacement.upright(_eye_pose().basis).x
	_sync_view_tilt()

func can_tilt() -> bool:
	return _shown and _gaussian == null and not motion.moving()

func set_view_tilt(degrees: int) -> void:
	if not can_tilt(): return
	var value := clampi(degrees, 0, 90)
	if value == view_tilt_degrees: return
	view_tilt_degrees = value
	_sync_view_tilt()

func _sync_view_tilt() -> void:
	if not can_tilt() or view_tilt_degrees == 0:
		_restore_level_view()
		return
	var rig := app.xr_origin as Node3D
	var previous := rig.global_transform
	if _level_rig == null:
		# A remembered tilt must never pivot around an untracked camera at the floor.
		if not _calibrated: return
		_level_rig = previous
	SeatPlacement.pitch_view(rig, app.xr_camera, _level_rig.basis, _view_right, view_tilt_degrees)
	view_relocated.emit(previous, rig.global_transform)

func _restore_level_view() -> void:
	if _level_rig == null: return
	var rig := app.xr_origin as Node3D
	var previous := rig.global_transform
	rig.global_transform = _level_rig
	_level_rig = null
	view_relocated.emit(previous, rig.global_transform)

## Pitching around the eyes moves the tracking origin, never the floor.
func _floor_y() -> float:
	return _level_rig.origin.y if _level_rig != null else (app.xr_origin as Node3D).global_position.y

## Eye height above the level the viewer is on, from their body height.
func eye_height(pose: String = posture) -> float:
	var standing := body_height / 100.0 - 0.1
	match pose:
		"lie": return 0.4
		"recline": return standing * 0.50
		"sit": return standing * 0.6875
	return standing

func set_body_height(centimetres: float) -> void:
	body_height = clampf(centimetres, BODY_HEIGHT.x, BODY_HEIGHT.y)
	app.settings.set_value(SECTION, BODY_HEIGHT_KEY, body_height)
	app.settings.save(app.settings_path)
	if _root: _settle()

func _head_height() -> float:
	var head := (app.xr_camera as Node3D).global_position.y - _floor_y()
	# A runtime without a floor keeps the head near its origin: that head is real, not untracked.
	_calibrated = head >= TRACKED_HEAD or XrFloor.floorless
	return head if _calibrated else eye_height("stand")

## Puts the eyes at the posture's height whatever the viewer's real posture is: the scene is raised
## by the difference between the real head height and the wanted one. Measured when called; real
## movement afterwards is followed as usual.
func _settle() -> void:
	if _root == null: return
	var wanted := _head_height() - (0.0 if _gaussian and not _grounded else eye_height())
	_root.global_position.y += wanted - _raised
	_raised = wanted
	if _shown and _calibrated and view_tilt_degrees > 0 and _level_rig == null: _sync_view_tilt()
	_place_screen()
	if _follow_place is Transform3D:
		_place_following()
		if _calibrated: _follow_place = null

## The posture a scene is entered with: the one saved with its entry point, else standing.
func _enter_pose(id: String) -> void:
	posture = POSTURES[library.entry_pose(id) % POSTURES.size()]
	_grounded = _spawn_grounded
	_raised = 0.0
	_settle()

func _feet() -> Vector3:
	var head := (app.xr_camera as Node3D).global_position
	return Vector3(head.x, _floor_y(), head.z)

## Aim at the floor as shown, which can differ from the real floor for a seated viewer.
func movement_floor_y() -> float:
	return _floor_y() + _raised

func _eye_pose() -> Transform3D:
	return (app.xr_camera as Node3D).global_transform

func poll_sticks(stick: Vector2, turn: Vector2, delta: float, _blocked: bool = false) -> bool:
	if not _shown or not motion.moving(): return false
	var before := _root.transform
	motion.poll_sticks(stick, turn, delta, (app.xr_camera as Node3D).global_transform, _feet())
	# Home may land on a floor even in flight mode. Only flying away from
	# that spot switches to eye coordinates. Turning in place keeps the floor.
	if _grounded and motion.mode == Motion.FLY and before.basis.is_equal_approx(_root.basis) and before.origin != _root.position:
		_grounded = false
		_raised = _head_height()
	# A pinned screen goes with the scene.
	if not before.is_equal_approx(_root.transform): _place_screen()
	return true

func pointer_press(hand: String, origin: Vector3, direction: Vector3) -> bool:
	return _shown and motion.pointer_press(hand, origin, direction, _eye_pose().origin)

func pointer_release(hand: String, origin: Vector3, direction: Vector3, valid: bool) -> bool:
	if not _shown: return false
	var handled := motion.pointer_release(hand, origin, direction, valid, _feet())
	if motion.landed:
		# A landing puts the new spot at the real floor; the posture's height is taken again from there.
		_grounded = _gaussian != null
		_raised = 0.0
		_settle()
	return handled

func update_pointer(hand: String, origin: Vector3, direction: Vector3, valid: bool = true) -> void:
	motion.update_pointer(hand, origin, direction, valid and _shown, (app.xr_camera as Node3D).global_position)

func cancel_pointer(hand: String) -> void:
	motion.cancel_pointer(hand)

func suspend() -> void:
	motion.suspend()

func home() -> void:
	motion.home()
	if _root: _enter_pose(active_id)

## A co-watch guest is put beside the host: the scene turns and slides under the viewer so that
## `eye` (world) is where the viewer's head is, facing `heading`. Up and down stay as they are.
func place_viewer(eye: Vector3, heading: float, _others: Array = []) -> bool:
	if not _shown or _root == null or not eye.is_finite(): return false
	var camera := app.xr_camera as Node3D
	var forward := -camera.global_basis.z
	var turn := Basis(Vector3.UP, atan2(-forward.x, -forward.z) - heading)
	var head := camera.global_position
	var place := _root.global_transform
	_root.global_transform = Transform3D(turn * place.basis, turn * (place.origin - eye) + Vector3(head.x, eye.y, head.z))
	_place_screen()
	return true

## Where the viewer stands and faces now becomes where this scene is entered from then on,
## and the scene's card is photographed again from there.
func set_entry() -> bool:
	if app.has_method("room_scene_allows") and not app.room_scene_allows(): return false
	if not _shown or not library.entries.has(active_id): return false
	var ahead := -(app.xr_camera as Node3D).global_transform.basis.z
	ahead.y = 0.0
	# Looking straight up or down gives no heading: keep the one the scene is entered with now.
	var heading := Basis.looking_at(ahead.normalized()) if ahead.length() > 0.2 else (_root.global_transform * _spawn).basis.orthonormalized()
	# Preserve an airborne viewpoint, otherwise save the standing level as on a mesh.
	var level := _eye_pose().origin - _feet() if _gaussian and not _grounded else Vector3.UP * _raised
	var place := (_root.global_transform.affine_inverse() * Transform3D(heading, _feet() + level)).orthonormalized()
	if not library.set_entry(active_id, place, POSTURES.find(posture), _grounded):
		error = "Could not save scene library"
		return false
	error = ""
	_spawn = library.entry(active_id)
	_spawn_grounded = _grounded
	motion.mark_home(-level)
	_capture_thumbnail(active_id, true)
	return true

func _ambient(wanted: bool) -> void:
	var display: Variant = app.get("display")
	var surroundings: Environment = display.environment if display else null
	if surroundings == null: return
	if wanted and _ambient_saved.is_empty():
		for key in ["ambient_light_source", "ambient_light_color", "ambient_light_energy"]: _ambient_saved[key] = surroundings.get(key)
		surroundings.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		surroundings.ambient_light_color = Color.WHITE
		surroundings.ambient_light_energy = _ambient_level()
	elif not wanted and not _ambient_saved.is_empty():
		for key in _ambient_saved: surroundings.set(key, _ambient_saved[key])
		_ambient_saved.clear()

func set_play_dim(level: float) -> void:
	play_dim = clampf(level, 0.05, 1.0)
	app.settings.set_value(SECTION, "play_dim", play_dim)
	app.settings.save(app.settings_path)

## Down while a film really plays and up again a moment after it stops, as the hall's lights do.
func _fade(delta: float) -> void:
	var video: Node = app.get("video")
	var showing: bool = video != null and not app.get("photo_active") and video.geometry == Geometry.Geometry.FLAT and video.has_active_presentation()
	var wanted := play_dim if showing and (not app.has_method("_film_dark") or app._film_dark()) else 1.0
	_dim_wait -= delta
	if is_equal_approx(_dimmed, wanted) or _dim_wait > 0.0: return
	_dim_wait = DIM_APPLY_SECONDS
	_dimmed = move_toward(_dimmed, wanted, DIM_APPLY_SECONDS / DIM_SECONDS)
	_apply_dim()

func _ambient_level() -> float:
	return (AMBIENT if _lights.is_empty() else LIT_AMBIENT) * _dimmed

## The scene's own brightness: baked surfaces through their exposure, lit ones through the ambient
## light and their own lamps, and the sky behind either. The screen's reflected light is not part of it.
func _apply_dim() -> void:
	if _root == null: return
	if _gaussian: _gaussian.set_dim(_dimmed)
	elif _source == "unity": Unity.set_look(_root, _dimmed, bake)
	else: Surface.set_light(_surfaces, _studio, _dimmed)
	if not _ambient_saved.is_empty(): (app.get("display").environment as Environment).ambient_light_energy = _ambient_level()
	for light in _lights: light.light_energy = float(light.get_meta(Loader.LIGHT_ENERGY)) * _dimmed
	if _sky:
		if _sky_tint is Vector3:
			for material in [_sky.sky_material, _backdrop]:
				if material: (material as ShaderMaterial).set_shader_parameter("tint", (_sky_tint as Vector3) * _dimmed)
	elif _daytime(): _tint_day()
	elif _panorama.choice != "dark":
		_panorama._material.energy_multiplier = _dimmed
		# The display copies a panorama's brightness when it is handed the sky.
		app._update_background()

## How the imported scene stands now, for the diagnostic log: a scene that loads but cannot be seen
## (PICO Neo 3: the eye buffer drew almost nothing after it loaded) shows here whether
## it was hidden, still warming, off to one side of the viewer or just dark.
func diagnostic() -> Dictionary:
	var report := _entry_report.duplicate()
	report.erase("bounds")
	report["pending"] = not pending_id.is_empty()
	if not error.is_empty(): report["error"] = error
	if _root == null or not is_instance_valid(_root): return report if not report.is_empty() or report.pending else {}
	var background: Variant = app.get("background")
	report.merge({"shown": _shown, "visible": _root.is_visible_in_tree(), "warming": ShaderWarmup.covering(_root),
		"background": str(background.choice) if background else "", "photo": bool(app.get("photo_active")),
		"size": snappedf(size(), 0.001), "posture": posture, "moving": motion.moving(), "calibrated": _calibrated, "raised": snappedf(_raised, 0.01),
		"lights": _lights.size(), "ambient": snappedf(_ambient_level(), 0.01) if not _ambient_saved.is_empty() else -1.0,
		"dim": snappedf(_dimmed, 0.01), "bake": bake, "sky": _sky != null, "panorama": panorama() != null})
	# PICO draws a slow eye buffer into a smaller region of its images (xr_display.gd): the share in use now.
	var display: Variant = app.get("display")
	if display != null and display.has_method("render_fraction"): report["render_fraction"] = snappedf(float(display.render_fraction()), 0.01)
	var bounds: AABB = _entry_report.get("bounds", AABB())
	var eye := app.get("xr_camera") as Node3D
	if eye == null or bounds.size == Vector3.ZERO: return report
	var world := _root.global_transform * bounds
	var head := eye.global_position
	var inside := world.grow(0.05).has_point(head)
	report.merge({"bounds_m": _rounded(world.size), "head_inside": inside,
		"head_from_centre_m": _rounded(head - world.get_center()),
		"head_to_bounds_m": 0.0 if inside else snappedf(head.distance_to(_closest(world, head)), 0.01)})
	# What the eye buffer can draw of it: geometry on a layer the camera sees, inside the view.
	var camera := eye as Camera3D
	var planes: Array = camera.get_frustum() if camera else []
	var mask: int = camera.cull_mask if camera else 0xFFFFF
	var drawable := 0
	var in_view := 0
	for item in Audit.drawables(_root):
		var node := item.node as VisualInstance3D
		if not node.is_visible_in_tree() or (node.layers & mask) == 0: continue
		drawable += 1
		if camera and _in_view(planes, node.global_transform * node.get_aabb()): in_view += 1
	report["drawable"] = drawable
	if camera: report["in_view"] = in_view
	return report

static func _rounded(v: Vector3) -> Array:
	return [snappedf(v.x, 0.01), snappedf(v.y, 0.01), snappedf(v.z, 0.01)]

static func _closest(box: AABB, point: Vector3) -> Vector3:
	return point.clamp(box.position, box.end)

## Outside the view when every corner lies beyond one plane (the camera's planes face outwards).
static func _in_view(planes: Array, box: AABB) -> bool:
	for plane in planes:
		var beyond := true
		for corner in 8:
			if not plane.is_point_over(box.get_endpoint(corner)):
				beyond = false
				break
		if beyond: return false
	return true

func _log_view() -> void:
	if _view_due_ms == 0 or Time.get_ticks_msec() < _view_due_ms: return
	# Logged once the warm-up has let the scene be drawn, or anyway when it takes too long.
	if _root != null and ShaderWarmup.covering(_root) and Time.get_ticks_msec() < _view_deadline_ms:
		_view_due_ms = Time.get_ticks_msec() + 1000
		return
	_view_due_ms = 0
	DiagnosticLog.record("scene_view", diagnostic())

func _process(delta: float) -> void:
	if _light_thread and not _light_thread.is_alive(): _light_ready()
	_take_downloads()
	_log_view()
	if _pending_thumbnail and _shown and _gaussian and _gaussian.multimesh:
		_pending_thumbnail = false
		_capture_thumbnail(active_id, true)
	if _shown:
		_fade(delta)
		sound.follow(_root.global_transform.affine_inverse() * _eye_pose().origin, size())
	Surface.set_turn(_root.global_basis.get_euler().y if _shown and not _surfaces.is_empty() else 0.0)
	# Walking, a new film, a resize or anything that put the screen elsewhere: back to its place.
	if screen_pinned() and not _pin_held(app.video): _place_screen()
	# A scene restored before the headset tracks takes its height once the head is known.
	if _shown and not _calibrated and (_gaussian or not motion.moving()): _settle()
	if not _shown or screen_light <= 0.0 or _gaussian: return
	var video: Node = app.get("video")
	var playing: bool = video != null and not app.get("photo_active") and video.geometry == Geometry.Geometry.FLAT and video.has_active_presentation()
	if not playing:
		_stop_screen_light()
		return
	_film.set_enabled(true)
	_film.update(delta, video, true, 1.0)
	# Only the one-second viewport fallback needs extra smoothing. Follow the
	# sampler's actual cadence for everything else, including cuts.
	var binding: Variant = video.get("_binding")
	var slow: bool = binding == null or (not binding.layer and not _film.fast_eye_active(video))
	var target: Color = (_film.colors[0] + _film.colors[1] + _film.colors[2]) / 3.0
	_thrown = _thrown.lerp(target, 1.0 - exp(-delta / SLOW_SETTLE)) if slow else target
	_throw(_thrown * screen_light, video.global_transform * video.flat_pose, video._flat.size)

func _stop_screen_light() -> void:
	# Discard a pending sample too, so it cannot relight the next scene.
	if not _film.set_enabled(false): return
	_thrown = Color.BLACK
	_throw(Color.BLACK, Transform3D.IDENTITY, Vector2.ONE)

## One light for both kinds of scene: a real lamp for lit glTF materials, and the same
## position and colour handed to the unlit Unity surfaces through global uniforms.
func _throw(colour: Color, pose: Transform3D, size: Vector2) -> void:
	var lit := maxf(colour.r, maxf(colour.g, colour.b)) > 0.004
	_lamp.visible = lit
	if not lit:
		Unity.set_screen_light(Vector3.ZERO, Vector3(0, 0, 1), Vector3.ZERO, 10.0)
		return
	var normal := pose.basis.z.normalized()
	var reach := clampf(maxf(size.x, size.y) * 4.0, 8.0, 60.0)
	var spread := clampf(size.x * size.y / 6.0, 0.4, 3.0)
	_lamp.global_transform = Transform3D(Basis.looking_at(normal, pose.basis.y.normalized()), pose.origin + normal * 0.15)
	_lamp.light_color = colour
	_lamp.light_energy = 2.0 * spread
	_lamp.spot_range = reach
	# The Unity surfaces work in display space, where the same light is its square root.
	# Those surfaces dim through their exposure, which would take the screen's light down with them.
	var shown := Vector3(sqrt(maxf(colour.r, 0.0)), sqrt(maxf(colour.g, 0.0)), sqrt(maxf(colour.b, 0.0))) * spread / maxf(_dimmed, 0.05)
	Unity.set_screen_light(pose.origin + normal * 0.15, normal, shown, reach)

func cycle_screen_light() -> void:
	set_screen_light(SCREEN_LIGHT_STEPS[(SCREEN_LIGHT_STEPS.find(screen_light) + 1) % SCREEN_LIGHT_STEPS.size()])

func set_screen_light(level: float) -> void:
	screen_light = clampf(level, 0.0, 1.0)
	app.settings.set_value(SECTION, "screen_light", screen_light)
	app.settings.save(app.settings_path)
	if screen_light <= 0.0: _stop_screen_light()

func sky() -> Sky:
	return null if not _shown else _day if _daytime() else _sky

## Once everything has moved for the frame about to be drawn.
func _place_light() -> void:
	if _root and _root.is_inside_tree(): Light.set_place(_root.global_transform)

## Keep drawing the previous light until the entire new solution is ready.
## Further presses replace the request, never start another bake alongside it.
func set_direction(choice: String) -> void:
	if _day == null or library.visiting.has(active_id) or choice not in Light.BEARINGS: return
	_turn_failed = false
	_wanted_bearing = choice
	if choice == _bearing:
		if library.direction(active_id) != choice and not library.set_direction(active_id, choice): _turn_failed = true
	elif choice == "auto":
		_install_light(_root.get_meta(Light.ORIGINAL, {}))
	elif _light_thread == null:
		_begin_light()

func _begin_light() -> void:
	_baking = _wanted_bearing
	_light_owner = _root.get_instance_id()
	_light_thread = Thread.new()
	if _light_thread.start(Light.relight.bind(_light_folder, _baking, Unity.unpacker_executable), Thread.PRIORITY_LOW) != OK:
		_light_thread = null
		_install_light({})

func _light_ready() -> void:
	var answer: Dictionary = _light_thread.wait_to_finish()
	_light_thread = null
	if _day == null or _wanted_bearing == _bearing: return
	if _root.get_instance_id() != _light_owner or _wanted_bearing != _baking:
		_begin_light()
		return
	_install_light({} if answer.has("error") else Light.textures(answer))
	lighting_changed.emit()

func _install_light(values: Dictionary) -> void:
	if values.is_empty() or (library.direction(active_id) != _wanted_bearing and not library.set_direction(active_id, _wanted_bearing)):
		_wanted_bearing = _bearing
		_turn_failed = true
		return
	_bearing = _wanted_bearing
	Light.bind_light(_surfaces, values)

func set_lighting(kind: String, percent: int) -> void:
	if _day == null or library.visiting.has(active_id) or not library.set_lighting(active_id, kind, percent): return
	_apply_lighting()
	if kind == "off": _wanted_bearing = _bearing
	elif library.direction(active_id) != _bearing and _wanted_bearing == _bearing: set_direction(library.direction(active_id))
	app._update_background()

func _apply_lighting() -> void:
	_room_gain = Light.gain(library.lighting(active_id), library.light_percent(active_id))
	Light.set_gain(_surfaces, _room_gain)
	_tint_day()

func _tint_day() -> void:
	# Update even behind a custom panorama, ready for switching back.
	for material in [_day.sky_material, _day_backdrop]:
		(material as ShaderMaterial).set_shader_parameter("tint", _room_gain * _dimmed)

func _daytime() -> bool:
	return _day != null and _room_gain != Vector3.ZERO and _panorama.choice == "dark" and library.backdrop(active_id) != "dark"

## The viewer's panorama for a scene without a sky; null when there is none or the scene has its own.
func panorama() -> Sky:
	return _panorama.ready_sky() if _shown and _sky == null and _panorama.choice != "dark" else null

## Puts a panorama behind the scene on show: a built-in one, one of the viewer's, or none ("").
func set_backdrop(id: String) -> void:
	if app.has_method("room_scene_allows") and not app.room_scene_allows(): return
	if _root == null or _sky != null or not library.set_backdrop(active_id, id): return
	_load_backdrop(id)
	app._update_background()

func _load_backdrop(id: String) -> void:
	var scenery: Variant = app.get("scenery")
	var panoramas: Variant = scenery.get("library") if scenery else null
	if id in Panorama.BUILTINS: _panorama.select(id)
	elif panoramas and panoramas.assets.has(id) and FileAccess.file_exists(panoramas.image_path(id)):
		var asset: Dictionary = panoramas.assets[id]
		_panorama.set_library_asset(panoramas.image_path(id), str(asset.title), int(asset.orientation))
		_panorama.select("custom")
	# One that is gone, or none: the plain dark background the scene sits on.
	else: _panorama.select("dark")

## The scene's sky for the display's layer backdrop; null when the display can show the sky itself.
func backdrop() -> ShaderMaterial:
	return null if not _shown else _day_backdrop if _daytime() else _backdrop

## The picture on a scene's card; null until the scene has been shown once.
func thumbnail(id: String) -> Texture2D:
	if _thumbnails.has(id): return _thumbnails[id]
	var path: String = library.thumbnail_path(id)
	if not FileAccess.file_exists(path): return null
	var image := Image.load_from_file(path)
	if image == null or image.is_empty(): return null
	_thumbnails[id] = ImageTexture.create_from_image(image)
	return _thumbnails[id]

## Photographs the scene from where it is entered: the first time it is on show, and again
## (`retake`) when the viewer moves the entry point.
func _capture_thumbnail(id: String, retake: bool = false) -> void:
	if DisplayServer.get_name() == "headless" or (not retake and FileAccess.file_exists(library.thumbnail_path(id))): return
	if not _shown:
		if _gaussian: _pending_thumbnail = true
		return
	var scene := _root
	var separate := _gaussian != null and not _gaussian.shared_model().is_empty()
	var seen: Array = [] if separate else scene.find_children("*", "VisualInstance3D", true, false)
	for node in seen: (node as VisualInstance3D).layers |= THUMBNAIL_LAYER
	var viewport := preload("res://scripts/scene_import/scene_thumbnail.gd").new()
	viewport.size = THUMBNAIL_SIZE
	viewport.own_world_3d = separate
	var camera := Camera3D.new()
	camera.cull_mask = THUMBNAIL_LAYER
	camera.fov = 80.0
	camera.far = 4000.0
	var surroundings := Environment.new()
	if sky():
		surroundings.background_mode = Environment.BG_SKY
		surroundings.sky = sky()
	elif panorama():
		# Turned as the display turns a panorama: its centre faces forward.
		surroundings.background_mode = Environment.BG_SKY
		surroundings.sky = panorama()
		surroundings.sky_rotation = Vector3(0, PI, 0)
	else:
		surroundings.background_mode = Environment.BG_COLOR
		surroundings.background_color = Color(0.03, 0.03, 0.04)
	surroundings.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	surroundings.ambient_light_color = Color.WHITE
	camera.environment = surroundings
	viewport.add_child(camera)
	add_child(viewport)
	var eyes := EYE_HEIGHT
	if _gaussian and not _spawn_grounded: eyes = 0.0
	elif _spawn_grounded or library.entry(id) is Transform3D: eyes = eye_height(POSTURES[library.entry_pose(id) % POSTURES.size()])
	# The scene may be raised for the viewer's posture; the picture is taken from the entry point itself.
	camera.global_transform = _out(_spawn * Transform3D(Basis.IDENTITY, Vector3(0, eyes / size(), 0)))
	camera.current = true
	viewport.capture(_scene_card_ready.bind(id, weakref(scene), seen), _gaussian)

func _scene_card_ready(image: Image, id: String, target: WeakRef, seen: Array) -> void:
	for node in seen:
		if is_instance_valid(node): (node as VisualInstance3D).layers &= ~THUMBNAIL_LAYER
	if image == null or image.is_empty() or not _root or target.get_ref() != _root: return
	DirAccess.make_dir_recursive_absolute(library.thumbnail_path(id).get_base_dir())
	if image.save_jpg(library.thumbnail_path(id), 0.85) != OK: return
	_thumbnails.erase(id)
	library.remember_thumb(id)
	_shots += 1
	library.changed.emit()

func cycle_bake() -> void:
	set_bake(BAKE_STEPS[(BAKE_STEPS.find(bake) + 1) % BAKE_STEPS.size()])

func set_bake(strength: float) -> void:
	bake = clampf(strength, 0.0, 1.0)
	app.settings.set_value(SECTION, "bake", bake)
	app.settings.save(app.settings_path)
	if _root and _source == "unity": Unity.set_look(_root, _dimmed, bake)
