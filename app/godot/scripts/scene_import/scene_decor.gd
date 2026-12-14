extends Node
## Decorating: the viewer's own models and pictures, standing where they were left in each
## place. The small VHS room also supports decoration. The large built-in
## scenes reserve their budget for the scenery. Each layout is read when its place comes
## on show and written back whenever something there is moved.
const Library := preload("res://scripts/scene_import/scene_props_library.gd")
const VhsPictures := preload("res://scripts/environments/vhs_pictures.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Platform := preload("res://scripts/scene_import/scene_import_platform.gd")
const ModelAnimation := preload("res://scripts/model_viewer/model_animation.gd")
const FrozenPose := preload("res://scripts/model_viewer/model_pose_snapshot.gd")
## The scenes with their own things to hold and their own load to carry.
const BUILTIN_SCENES := ["cinema", "private_beach", "magic_cottage", "christmas_cabin"]
const THUMBNAIL_SIZE := Vector2i(384, 216)
## A render layer the card camera alone sees (the scene importer's own is 1 << 19).
const THUMBNAIL_LAYER := 1 << 18
const HINT_MS := 8000
var app: Node
var library := Library.new()
var props: Node3D = Props.new()
## The place on show; empty where nothing can be put (a built-in scene, an immersive film).
var place := ""
var decorating := false
var error := ""
## Something the viewer asked for could not be done: {title, text, args, removed}. The menu puts it
## in front of them and it goes when they have read it.
var notice := {}
## Reasons that hold wherever the thing is put: one newly brought in for these is not kept.
const UNUSABLE := ["Model is too detailed to place", "Model has nothing to show", "Picture could not be read", "Unity scene bundles cannot be placed"]
## When the how-to line under the view stops showing.
var hint_until := 0
## The place whose things are in memory: a place hidden for a moment keeps them.
var _held_place := ""
## Things still to be read for this place: [{id, local}]; local is null for one the viewer just asked for.
var _queue: Array = []
## Rows of this place that could not be read here (too detailed for this headset): kept in the file.
var _unread: Array = []
var _dirty := false
## Decorating was on when the place went out of sight for a moment: it comes back on with the place.
var _resume := false
## Something fills the whole view (an immersive film, a picture, a puzzle), so no place is on show.
var _covered := false
## Files picked and waiting their turn to be copied in: [{uri, title, bytes}].
var _adds: Array = []
var _thumbnails := {}
var _shots := 0
var _relight := 0.0
var _entering := false
var _enter_task := -1

func setup(owner: Node) -> void:
	app = owner
	Platform.configure()
	if Engine.has_singleton("QuestPlayer"): library.platform = Engine.get_singleton("QuestPlayer")
	add_child(library)
	library.load_catalog()
	library.added.connect(_added)
	props.name = "SceneProps"
	add_child(props)
	props.setup(app)
	props.play_model_animations = true
	props.visible = false
	props.arranged.connect(_arranged)
	props.changed.connect(_props_changed)
	props.felt.connect(_felt)

func tier() -> String:
	return Budget.LOW if app.get("low_end_gpu") else Budget.HIGH

## The place the viewer is looking at, from what the background update decided to show.
func _key(passthrough: bool) -> String:
	if passthrough: return "passthrough"
	var scenes: Variant = app.get("scene_import")
	if scenes != null and scenes.movable(): return "scene:" + str(scenes.active_id)
	var choice := str(app.background.choice)
	if choice == "cinema":
		var room: Variant = app.get("grand_cinema_environment")
		if room and room.active and room.hall_id == "vhs_cinema": return "vhs_cinema"
	if choice in BUILTIN_SCENES: return ""
	if choice == "dark":
		# A scene on its way in, or the one being restored at startup, shows the dark background for a moment.
		if scenes != null and (not str(scenes.pending_id).is_empty() or scenes.library.entries.has(str(app.settings.get_value(scenes.SECTION, "active", "")))): return ""
		return "dark"
	if choice == "custom":
		var scenery: Variant = app.get("scenery")
		var id := str(scenery.library.bindings.get("global", {}).get("id", "")) if scenery != null else ""
		return "panorama:" + (id if not id.is_empty() else "custom")
	return "panorama:" + choice

## Called by the background update: `hidden` while something fills the whole view (an immersive
## film, a picture, a puzzle), `passthrough` while the camera is what the viewer sees.
func present(hidden: bool, passthrough: bool) -> void:
	_covered = hidden
	var key := "" if hidden else _key(passthrough)
	if key == place: return
	place = key
	props.visible = not key.is_empty()
	var was := decorating or _resume
	set_decorating(false)
	_save()
	if key.is_empty():
		_set_animation_visibility(false)
		# Hidden for a moment keeps everything ready; a built-in scene needs the memory.
		_resume = was and hidden
		if not hidden: _release()
		return
	if key == _held_place:
		_update_prints()
		_set_animation_visibility(true)
		# Back from a moment out of sight (a system panel, a film): decorating goes on, without the how-to again.
		if _resume:
			set_decorating(true)
			hint_until = 0
		_resume = false
		return
	_resume = false
	_release()
	_held_place = key
	for row in library.placed(key): _queue.append({"id": str(row.item), "local": Library.unpack(row.at), "row": row})

## Reads the place again at the next background update: a room's layout came or went.
func reload() -> void:
	_save()
	_release()
	place = "?"

func _release() -> void:
	_set_animation_visibility(false)
	props.clear()
	_queue.clear()
	_unread.clear()
	_reading = {}
	_dirty = false
	_held_place = ""

## Where this place's own space sits in the world: the scene itself, or the play area.
func _space() -> Transform3D:
	if place == "vhs_cinema": return app.grand_cinema_environment.global_transform
	var scenes: Variant = app.get("scene_import")
	if place.begins_with("scene:") and scenes != null:
		var space: Variant = scenes.space()
		if space is Transform3D: return space
	return (app.xr_origin as Node3D).global_transform

func _process(delta: float) -> void:
	_copy_next()
	if place.is_empty(): return
	var space := _space()
	if not props.global_transform.is_equal_approx(space): props.global_transform = space
	var scenes: Variant = app.get("scene_import")
	if place == "vhs_cinema":
		props.set_dim(app.grand_cinema_environment.print_brightness())
	else:
		props.set_dim(float(scenes.dimmed()) if place.begins_with("scene:") and scenes != null else 1.0)
	_relight -= delta
	if _relight <= 0.0:
		_relight = 0.5
		props.relight()
	if not props.busy and not _queue.is_empty(): _read_next()
	if _dirty and not props.holding() and not props.busy and _queue.is_empty(): _save()

func _read_next() -> void:
	var next: Dictionary = _queue.pop_front()
	var id := str(next.id)
	if not library.items.has(id): return
	_reading = next
	props.add(library.source_path(id), tier(), (app.xr_camera as Node3D).global_transform, id, str(library.items[id].kind), next.local)

## The thing being read now: {id, local, row}; empty between reads.
var _reading := {}

func _arranged() -> void:
	_dirty = true
	if place != "vhs_cinema" or props.holding(): return
	# A newly imported picture belongs in front of the viewer until moved.
	if _reading.is_empty(): VhsPictures.hang(props.selected, props.items)
	_update_prints()

func _update_prints() -> void:
	if place == "vhs_cinema":
		app.grand_cinema_environment.cover_prints(VhsPictures.occupied(props.items))

func _props_changed() -> void:
	_update_prints()
	if props.busy or _reading.is_empty(): return
	var asked := _reading
	_reading = {}
	if not str(props.error).is_empty():
		# One being restored that this headset turns away keeps its place in the file.
		if asked.has("row"): _unread.append(asked.row)
		else: _refuse(asked, str(props.error))
	elif not props.items.is_empty() and str(props.items.back().id) == str(asked.id):
		var item: Dictionary = props.items.back()
		if str(item.kind) == "model":
			library.note_triangles(str(asked.id), int(item.triangles))
			var animation := ModelAnimation.new()
			animation.bind(item.node, false)
			if animation.player != null:
				item["model_animation"] = animation
				item["animation"] = Library.animation_config(asked.get("row", {}).get("animation"))
				_apply_animation(item)
			var ref := str(asked.get("pose", asked.get("row", {}).get("pose", "")))
			if not ref.is_empty():
				item["pose"] = ref
				if not FrozenPose.apply(item.node, library.read_pose(str(item.id), ref)):
					error = "Could not load pose"
		_picture(item)

func _apply_animation(item: Dictionary) -> void:
	var animation: ModelAnimation = item.model_animation
	var config: Dictionary = item.animation
	if config.is_empty():
		animation.stop()
		return
	if config.has("random"): animation.select_random()
	elif animation.player.has_animation(StringName(config.clip)): animation.select(StringName(config.clip))
	else:
		animation.stop()
		return
	animation.reset()
	animation.set_playing(not place.is_empty())

func _set_animation_visibility(on: bool) -> void:
	for item in props.items:
		if not item.has("model_animation") or item.animation.is_empty(): continue
		var animation: ModelAnimation = item.model_animation
		if item.animation.has("random") or animation.player.has_animation(StringName(item.animation.clip)):
			animation.set_playing(on)

## A placement's instance ID identifies its live node, including when several copies share a file.
func set_animation(instance: int, value: Variant) -> bool:
	if not available(): return false
	var config := Library.animation_config(value)
	for item in props.items:
		var node: Node3D = item.node
		if node.get_instance_id() != instance or not item.has("model_animation"): continue
		var animation: ModelAnimation = item.model_animation
		if config.has("clip") and not animation.player.has_animation(StringName(config.clip)): return false
		if item.animation == config and not item.has("pose"): return true
		var previous: Dictionary = item.animation
		var previous_pose: String = item.get("pose", "")
		var was_dirty := _dirty
		item.erase("pose")
		item.animation = config
		_dirty = true
		if not _save():
			item.animation = previous
			if not previous_pose.is_empty(): item["pose"] = previous_pose
			_dirty = was_dirty
			return false
		if not previous_pose.is_empty(): animation.stop()
		_apply_animation(item)
		return true
	return false

func _animation_rows() -> Array:
	var totals := {}
	var seen := {}
	var rows: Array = []
	for item in props.items:
		if item.has("model_animation"): totals[item.id] = int(totals.get(item.id, 0)) + 1
	for item in props.items:
		if not item.has("model_animation"): continue
		var node: Node3D = item.node
		var animation: ModelAnimation = item.model_animation
		var clips := animation.player.get_animation_list()
		var config: Dictionary = item.animation
		if config.has("clip") and not clips.has(config.clip): config = {}
		seen[item.id] = int(seen.get(item.id, 0)) + 1
		var title := str(library.items.get(item.id, {}).get("title", item.title))
		if totals[item.id] > 1: title += " · %d" % seen[item.id]
		rows.append({"instance": node.get_instance_id(), "title": title, "clips": clips, "animation": config})
	return rows

## A thing the viewer asked to have out was turned away: say why, with the numbers, where they will see it.
func _refuse(asked: Dictionary, reason: String) -> void:
	var id := str(asked.id)
	var numbers: Dictionary = props.refused
	var text := reason
	var args: Array = []
	if reason == "Model is too detailed to place" and not numbers.is_empty():
		text = "This model has %s triangles. This headset can place models of up to %s."
		args = [int(numbers.triangles), int(numbers.limit)]
	elif reason == "No room left for this model" and not numbers.is_empty():
		text = "The models out here add up to %s triangles; with this one they would pass the limit of %s. Put some away first."
		args = [int(numbers.out), int(numbers.total_limit)]
	var dropped: bool = asked.get("fresh", false) and reason in UNUSABLE
	if not dropped and numbers.has("triangles"): library.note_triangles(id, int(numbers.triangles))
	notice = {"title": str(library.items.get(id, {}).get("title", "")), "text": text, "args": args, "removed": dropped}
	if dropped: remove([id])
	props.error = ""
	_show_notice()

## The menu comes back with the notice if it had got out of the way.
func _show_notice() -> void:
	var scenery: Variant = app.get("scenery")
	var menu: Variant = app.get("scenery_menu")
	if scenery == null or menu == null: return
	if not menu.visible: scenery.open()
	if menu.visible: menu.show_decor()

func seen_notice() -> void:
	notice = {}

func _save() -> bool:
	if not _dirty or _held_place.is_empty(): return true
	_dirty = false
	var rows: Array = props.layout(Library.pack)
	# Being read, still waiting to be, or unreadable here: they keep their places.
	if _reading.has("row"): rows.append(_reading.row)
	for waiting in _queue:
		if waiting.has("row"): rows.append(waiting.row)
	rows.append_array(_unread)
	if library.set_placed(_held_place, rows): return true
	error = library.error
	return false

func _felt(hand: String, strength: float) -> void:
	var controller: Variant = app.get("left_controller" if hand == "left_hand" else "right_controller")
	if controller is XRController3D: controller.trigger_haptic_pulse("haptic", 0.0, strength, 0.03, 0.0)

## Why nothing can be put where the viewer is now, as a line for the menu; empty when it can.
## The built-in scenes carry their own load: adding to it would cost the film its frame rate.
func unavailable() -> String:
	if available(): return ""
	return "Built-in 3D scenes cannot be decorated, to keep video playback smooth" if not _covered and str(app.background.choice) in BUILTIN_SCENES else "Decoration is not available in this scene"

## What the headset is drawing here, in triangles: the scene's own, the things out, and how far
## the two together pass what this headset draws at full rate. Past it nothing is refused: the
## viewer is told, and chooses.
func drawn() -> Dictionary:
	var scene: int = app.grand_cinema_environment.decor_base_triangles if place == "vhs_cinema" else 0
	var scenes: Variant = app.get("scene_import")
	if place.begins_with("scene:") and scenes != null:
		var summary: Variant = scenes.library.entries.get(place.trim_prefix("scene:"), {}).get("summary", {})
		var kept: Variant = summary.get(scenes.tier() if scenes.has_method("tier") else tier(), {}) if summary is Dictionary else {}
		if kept is Dictionary: scene = int(kept.get("triangles", 0))
	var out: int = props.triangles()
	var smooth := int(props.limits(tier()).get("smooth_triangles", props.limits(tier()).total_triangles))
	return {"scene": scene, "items": out, "total": scene + out, "smooth": smooth, "over": maxi(0, scene + out - smooth)}

## Whether things can be put where the viewer is now.
func available() -> bool:
	return not place.is_empty()

func set_decorating(on: bool) -> void:
	on = on and available() and (not app.has_method("room_scene_allows") or app.room_scene_allows())
	if on == decorating: return
	decorating = on
	props.active = on
	if not on: props.drop_all()
	hint_until = Time.get_ticks_msec() + HINT_MS if on else 0

## B steps out of decorating; false when there was nothing to step out of.
func back() -> bool:
	if not decorating: return false
	set_decorating(false)
	return true

## A or X changes what the stick does to the thing in hand; false when not decorating.
func switch_sticks() -> bool:
	if not decorating: return false
	props.switch_sticks()
	hint_until = Time.get_ticks_msec() + HINT_MS / 2
	return true

## A menu opened over the view: whatever is in hand is left where it is.
func let_go() -> void:
	props.drop_all()

## Puts a copy of one of the viewer's things in front of them, and starts decorating.
func put(id: String, pose_name: String = "") -> bool:
	if not library.items.has(id) or (app.has_method("room_scene_denied") and app.room_scene_denied()): return false
	if not available():
		error = unavailable()
		return false
	error = ""
	props.error = ""
	var next := {"id": id, "local": null}
	if not pose_name.is_empty():
		var ref := str(library.items[id].get("poses", {}).get(pose_name, ""))
		if ref.is_empty(): return false
		next["pose"] = ref
	_queue.append(next)
	set_decorating(true)
	return true

## Files picked for decorating: each is copied in, then put in front of the viewer.
func add_files(files: Array) -> void:
	error = ""
	library.error = ""
	for file in files:
		if file is Dictionary and not str(file.get("uri", "")).is_empty(): _adds.append({"uri": str(file.uri), "title": str(file.get("title", "")), "bytes": int(file.get("bytes", -1))})

func _copy_next() -> void:
	if library.busy: return
	# A file that could not be brought in at all.
	if not str(library.error).is_empty() and notice.is_empty():
		notice = {"title": str(library.adding).get_basename(), "text": str(library.error), "args": [], "removed": false}
		library.error = ""
		_show_notice()
	if _adds.is_empty(): return
	var next: Dictionary = _adds.pop_front()
	library.add(str(next.uri), str(next.title), int(next.bytes))

func _added(id: String, fresh: bool) -> void:
	# A model the viewer is opening is looked at there, not put in the scene behind it.
	var viewer: Variant = app.get("model_viewer") if app else null
	if viewer != null and viewer.active: return
	if available() and put(id): _queue.back()["fresh"] = fresh

## Takes back the thing held last ("selected") or everything in this place ("all").
func take_back(which: String) -> void:
	if which == "all":
		props.clear()
		_queue.clear()
		_unread.clear()
		_dirty = false
		if not _held_place.is_empty(): library.set_placed(_held_place, [])
	elif not (props.selected as Dictionary).is_empty(): props.remove(props.selected)

## Removes things from the library, and every copy of them from every place.
func remove(ids: Array) -> void:
	for id in ids:
		props.remove_id(str(id))
		_thumbnails.erase(str(id))
		_queue = _queue.filter(func(row: Dictionary) -> bool: return str(row.id) != str(id))
		_unread = _unread.filter(func(row: Dictionary) -> bool: return str(row.item) != str(id))
	library.remove(ids, props.cache_dir)

func rename(id: String, title: String) -> bool:
	return library.rename(id, title)

## A scene left the scene library: what stood in it goes too.
func forget_scenes(ids: Array) -> void:
	for id in ids: library.forget_place("scene:" + str(id))

## A model becomes the scene itself: its file joins My scenes and opens.
func enter(id: String) -> bool:
	var scenes: Variant = app.get("scene_import")
	if scenes == null or _entering or not library.items.has(id) or str(library.items[id].kind) != "model" or scenes.library.busy: return false
	var source := library.source_path(id)
	var folder := ProjectSettings.globalize_path(str(scenes.library.directory).path_join("sources"))
	DirAccess.make_dir_recursive_absolute(folder)
	var copy := folder.path_join("%d.%s" % [Time.get_ticks_usec(), source.get_extension()])
	var title := str(library.items[id].title) + "." + source.get_extension()
	_entering = true
	set_decorating(false)
	_enter_task = WorkerThreadPool.add_task(func() -> void: _entered.call_deferred(copy, title, DirAccess.copy_absolute(source, copy)))
	return true

func _entered(copy: String, title: String, result: int) -> void:
	if _enter_task >= 0: WorkerThreadPool.wait_for_task_completion(_enter_task)
	_enter_task = -1
	_entering = false
	var scenes: Variant = app.get("scene_import")
	if result != OK or scenes == null or not scenes.library.adopt(copy, title, ""):
		if FileAccess.file_exists(copy): DirAccess.remove_absolute(copy)
		error = "Could not open this model as a scene"

## The picture on a thing's card; null until it has been put somewhere once.
func thumbnail(id: String) -> Texture2D:
	if _thumbnails.has(id): return _thumbnails[id]
	var path: String = library.thumbnail_path(id)
	if not FileAccess.file_exists(path): return null
	var image := Image.load_from_file(path)
	if image == null or image.is_empty(): return null
	_thumbnails[id] = ImageTexture.create_from_image(image)
	return _thumbnails[id]

## A model opened in the model viewer gets its card's picture the same way.
func photograph(item: Dictionary) -> void:
	_picture(item)

## Photographs a thing for its card the first time it is out.
func _picture(item: Dictionary) -> void:
	var id := str(item.id)
	if id.is_empty() or FileAccess.file_exists(library.thumbnail_path(id)): return
	var image: Image
	if item.has("surface"):
		image = ((item.surface as StandardMaterial3D).albedo_texture as Texture2D).get_image()
		if image == null or image.is_empty(): return
		if image.is_compressed(): image.decompress()
		image.clear_mipmaps()
		image.resize(THUMBNAIL_SIZE.x, maxi(1, THUMBNAIL_SIZE.x * image.get_height() / image.get_width()), Image.INTERPOLATE_BILINEAR)
	else:
		if DisplayServer.get_name() == "headless": return
		var node: Node3D = item.node
		var seen: Array = node.find_children("*", "VisualInstance3D", true, false)
		for part in seen: (part as VisualInstance3D).layers |= THUMBNAIL_LAYER
		var viewport := SubViewport.new()
		viewport.size = THUMBNAIL_SIZE
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		var camera := Camera3D.new()
		camera.cull_mask = THUMBNAIL_LAYER
		camera.fov = 40.0
		var surroundings := Environment.new()
		surroundings.background_mode = Environment.BG_COLOR
		surroundings.background_color = Color(0.09, 0.1, 0.12)
		surroundings.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		surroundings.ambient_light_color = Color.WHITE
		surroundings.ambient_light_energy = 0.6
		camera.environment = surroundings
		viewport.add_child(camera)
		add_child(viewport)
		# From its front, a little above and to one side, far enough to hold all of it.
		var reach: float = float(item.radius) * node.global_basis.get_scale().x
		var facing := node.global_basis.orthonormalized()
		var from := node.global_position + facing * Vector3(0.45, 0.35, 1.0).normalized() * reach * 3.1
		camera.near = maxf(0.005, reach * 0.05)
		camera.far = reach * 12.0
		camera.look_at_from_position(from, node.global_position, Vector3.UP)
		camera.current = true
		for frame in 3: await get_tree().process_frame
		await RenderingServer.frame_post_draw
		image = viewport.get_texture().get_image()
		viewport.queue_free()
		if is_instance_valid(node):
			for part in seen:
				if is_instance_valid(part): (part as VisualInstance3D).layers &= ~THUMBNAIL_LAYER
		if image == null or image.is_empty(): return
	DirAccess.make_dir_recursive_absolute(library.thumbnail_path(id).get_base_dir())
	if image.get_format() != Image.FORMAT_RGB8: image.convert(Image.FORMAT_RGB8)
	if image.save_jpg(library.thumbnail_path(id), 0.85) != OK: return
	_thumbnails.erase(id)
	_shots += 1

## How to use the hands, shown for a while after decorating starts.
func caption() -> Array:
	if not decorating or Time.get_ticks_msec() >= hint_until: return []
	return ["Decorating", "Grip to pick up · Stick pushes and turns · Both grips resize" if props.stick_mode == "move"
		else "Grip to pick up · Stick resizes and tilts · Both grips resize", "A or X switches the stick · B to finish"]

func snapshot() -> Dictionary:
	var chosen: Dictionary = props.selected
	var limit: Dictionary = props.limits(tier())
	# By the name the viewer gave it; a file the bench put out has only its own.
	var held := str(library.items.get(str(chosen.get("id", "")), {}).get("title", chosen.get("title", "")))
	var animated: Array = _animation_rows() if available() else []
	var animated_selection: int = chosen.node.get_instance_id() if chosen.has("model_animation") and available() else 0
	var problem := error if not error.is_empty() else str(library.error) if not str(library.error).is_empty() else str(props.error)
	return {"rows": library.rows(place), "place": place, "available": available(), "why": unavailable(), "decorating": decorating,
		"out": props.items.size(), "models": props.count("model"), "images": props.count("image"),
		"model_limit": int(limit.count), "image_limit": int(limit.images), "triangle_limit": int(limit.triangles), "smooth_limit": int(limit.get("smooth_triangles", limit.total_triangles)),
		"waiting": _queue.size() + (1 if props.busy else 0), "unread": _unread.size(),
		"busy": library.busy or not _adds.is_empty(), "adding": str(library.adding) if library.busy else "",
		"progress": snappedf(library.progress(), 0.01) if library.busy else 0.0,
		"load": drawn(), "error": problem, "notice": notice.duplicate(true), "selected": held, "selected_id": str(chosen.get("id", "")), "shots": _shots,
		"animations": animated, "selected_animation": animated_selection,
		"entering": _entering, "stick_mode": props.stick_mode, "scenes": app.get("scene_import") != null, "viewer": app.get("model_viewer") != null}

func _exit_tree() -> void:
	if _enter_task >= 0: WorkerThreadPool.wait_for_task_completion(_enter_task)
	_enter_task = -1
