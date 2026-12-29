extends Node
## Decorating: the viewer's own models and pictures, standing where they were left in each
## place. The small VHS room also supports decoration. The large built-in
## scenes reserve their budget for the scenery. Each layout is read when its place comes
## on show and written back whenever something there is moved.
const Library := preload("res://scripts/scene_import/scene_props_library.gd")
const VhsPictures := preload("res://scripts/environments/vhs_pictures.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
const GaussianRaster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Platform := preload("res://scripts/scene_import/scene_import_platform.gd")
const ModelAnimation := preload("res://scripts/model_viewer/model_animation.gd")
const FrozenPose := preload("res://scripts/model_viewer/model_pose_snapshot.gd")
## The scenes with their own things to hold and their own load to carry.
const BUILTIN_SCENES := ["cinema", "private_beach", "galaxy_concert", "aegean_terrace", "magic_cottage", "christmas_cabin"]
const THUMBNAIL_SIZE := Vector2i(384, 216)
## A render layer the card camera alone sees (the scene importer's own is 1 << 19).
const THUMBNAIL_LAYER := 1 << 18
const HINT_MS := 8000
## Exactly one result for an accepted put_at, including cancellation during a load.
signal placement_finished(id: String, success: bool, message: String)
var _placing := {}
var app: Node
var library := Library.new()
var props: Node3D = Props.new()
var picture_editor := preload("res://scripts/scene_import/scene_picture_editor.gd").new()
var _stereo := preload("res://scripts/scene_import/scene_picture_stereo.gd").new()
var _preview := {}
## The place on show; empty where nothing can be put (a built-in scene, an immersive film).
var place := ""
var decorating := false
var error := ""
## Something the viewer asked for could not be done: {title, text, args, removed}. The menu puts it
## in front of them and it goes when they have read it.
var notice := {}
## Reasons that hold wherever the thing is put: one newly brought in for these is not kept.
const UNUSABLE := ["Model is too detailed to place", "Model has nothing to show", "Picture could not be read", "Unity scene bundles cannot be placed",
	"Could not read Gaussian splats", "Unsupported Gaussian splat format"]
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
var _taking_picture := false
var _picture_queue: Array[Array] = []
var _relight := 0.0
var _entering := false
var _enter_task := -1
var _enter_copy := ""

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
	add_child(picture_editor)
	picture_editor.setup(app, self)
	set_picture_platform(library.platform)

func set_picture_platform(platform: Object) -> void:
	_stereo.setup(platform, tier() == Budget.LOW)
	_sync_pictures()

func _sync_pictures() -> void:
	_stereo.sync(props.items, library.visiting, props.visible)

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
	# A hidden layout and a public venue both have an empty key. Only the former keeps props.
	if key == place and (hidden or key == _held_place): return
	place = key
	_cancel_placement()
	props.visible = not key.is_empty()
	var was := decorating or _resume
	set_decorating(false)
	_save()
	if key.is_empty():
		_sync_pictures()
		_set_animation_visibility(false)
		# Hidden for a moment keeps everything ready; a built-in scene needs the memory.
		_resume = was and hidden
		if not hidden: _release()
		return
	if key == _held_place:
		_sync_pictures()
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
	picture_editor.cancel()
	cancel_picture_preview()
	_cancel_placement()
	_set_animation_visibility(false)
	_reading = {}
	props.clear()
	_sync_pictures()
	_queue.clear()
	_unread.clear()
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
	if not _placing.is_empty():
		var problem := _placement_problem(_placing.place_key, _placing.id)
		if not problem.is_empty(): _cancel_placement(problem)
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
	if decorating: picture_editor.tick(delta)
	if _dirty and not props.holding() and not props.busy and _queue.is_empty(): _save()

func _read_next() -> void:
	var next: Dictionary = _queue.pop_front()
	var id := str(next.id)
	if not library.items.has(id): return
	# Resuming an unchanged draft and pressing Save here again must not
	# stack two copies. Never move or replace a different instance.
	if next.has("place_key") and not _dirty:
		for item in props.items:
			if item.id != id or not item.node.transform.is_equal_approx(next.local): continue
			for row in library.placed(place):
				if row.item != id or not Library.unpack(row.at).is_equal_approx(next.local): continue
				props.selected = item
				_placing = {}
				placement_finished.emit(id, true, "")
				return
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
	if asked.has("place_key"):
		_finish_placement(asked)
		return
	if not str(props.error).is_empty():
		# One being restored that this headset turns away keeps its place in the file.
		if asked.has("row"): _unread.append(asked.row)
		else: _refuse(asked, str(props.error))
	elif not props.items.is_empty() and str(props.items.back().id) == str(asked.id):
		var item: Dictionary = props.items.back()
		if str(item.kind) == "image":
			item.picture = Picture.config(asked.get("row", {}).get("picture"))
			Picture.apply(item)
			_sync_pictures()
		elif str(item.kind) == "gaussian":
			library.note_splats(str(asked.id), int(item.splats))
		elif str(item.kind) == "model":
			if library.items.get(item.id, {}).get("drawing", false): props.prepare_drawing(item)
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

## Preview updates geometry and picking immediately. Only release starts a new
## stereo job and writes the placement. An interrupted drag never becomes a save.
func edit_picture(item: Dictionary, changes: Dictionary, pose: Transform3D, commit: bool) -> bool:
	if not decorating or not available() or not item.has("picture") or not props.items.has(item): return false
	if not pose.is_finite() or pose.basis.determinant() <= 0.0 or props.holding(): return false
	if changes.get("stereo", false) and not item.stereo_supported: return false
	if not _preview.is_empty() and _preview != item: cancel_picture_preview()
	var node: Node3D = item.node
	if _preview.is_empty():
		_preview = item
		item["picture_before"] = {"local": node.transform, "picture": item.picture}
	var config: Dictionary = item.picture.duplicate()
	config.merge(changes, true)
	item.picture = Picture.config(config)
	node.global_transform = pose
	Picture.apply(item)
	if not commit: return true
	var before: Dictionary = item.picture_before
	item.erase("picture_before")
	_preview = {}
	if place == "vhs_cinema" and before.picture.crop != item.picture.crop:
		VhsPictures.refit(item, before.local, props.items)
	var was_dirty := _dirty
	_dirty = true
	if not _save():
		_dirty = was_dirty
		node.transform = before.local
		item.picture = before.picture
		Picture.apply(item)
		return false
	_update_prints()
	_sync_pictures()
	return true

func cancel_picture_preview() -> void:
	if _preview.is_empty(): return
	var item := _preview
	_preview = {}
	var before: Dictionary = item.picture_before
	item.erase("picture_before")
	if not is_instance_valid(item.node): return
	item.node.transform = before.local
	item.picture = before.picture
	Picture.apply(item)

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

func _save(exclude_instance: int = 0) -> bool:
	if not _dirty or _held_place.is_empty(): return true
	_dirty = false
	var rows: Array = props.layout(Library.pack, exclude_instance)
	# Being read, still waiting to be, or unreadable here: they keep their places.
	if _reading.has("row"): rows.append(_reading.row)
	for waiting in _queue:
		if waiting.has("row"): rows.append(waiting.row)
	rows.append_array(_unread)
	if rows.size() > Library.MAX_PLACED:
		error = "Too many models out at once"
		return false
	if library.set_placed(_held_place, rows): return true
	error = library.error
	# This is a layout failure, not a pending import that needs a second dialog.
	library.error = ""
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
	return {"scene": scene, "items": out, "total": scene + out, "smooth": smooth, "over": maxi(0, scene + out - smooth), "splats": props.drawn_splats()}

## Whether things can be put where the viewer is now.
func available() -> bool:
	return not place.is_empty()

## The model viewer hides the current place and uses a separate background. Check
## the global background that closing it will reveal, including a hidden imported scene.
func can_place_after_viewer() -> bool:
	if app == null or (app.has_method("room_scene_allows") and not app.room_scene_allows()): return false
	if app.get("temporary_passthrough") or app.background.choice == "passthrough": return true
	var scenes: Variant = app.get("scene_import")
	if scenes != null and not str(scenes.active_id).is_empty(): return true
	return not _key(false).is_empty()

func set_decorating(on: bool) -> void:
	on = on and available() and not app.get("photo_active") and (not app.has_method("room_scene_allows") or app.room_scene_allows())
	if on == decorating: return
	decorating = on
	props.active = on
	if not on: let_go()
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
	picture_editor.cancel()
	cancel_picture_preview()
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

func _placement_problem(place_key: String, id: String) -> String:
	if app.get("room_scene_locked") == true or app.get("room_scene_changing") == true or library.visiting.has(id) \
			or (app.has_method("room_scene_allows") and not app.room_scene_allows()):
		return "Scene locked while in a room"
	if not available() or place != place_key or place != _held_place or not library.items.get(id, {}).get("drawing", false):
		return "Decoration is not available in this scene"
	var scenes: Variant = app.get("scene_import")
	var scenery: Variant = app.get("scenery")
	if (scenes != null and not str(scenes.pending_id).is_empty()) or (scenery != null and scenery.has_method("global_background_pending") and scenery.global_background_pending()):
		return "Scene is busy. Try again."
	if place.begins_with("scene:") and (scenes == null or place != "scene:" + str(scenes.active_id) or not scenes.space() is Transform3D):
		return "Decoration is not available in this scene"
	return ""

## First placement of a drawing, already centred in its own GLB. The ordinary
## put() intentionally normalises the size and faces the camera; this must not.
func put_at(place_key: String, id: String, local: Transform3D) -> bool:
	error = _placement_problem(place_key, id)
	if not error.is_empty(): return false
	if not _placing.is_empty():
		error = "Scene is busy. Try again."
		return false
	var scale := local.basis.get_scale().x
	if not local.is_finite() or scale <= 0.0 or local.basis.determinant() <= 0.0 \
			or not local.basis.scaled(Vector3.ONE / scale).is_equal_approx(local.basis.orthonormalized()):
		error = "Could not save decoration"
		return false
	_placing = {"id": id, "local": local, "place_key": place_key}
	_queue.append(_placing)
	return true

func _cancel_placement(message: String = "Decoration is not available in this scene") -> void:
	if _placing.is_empty(): return
	var id := str(_placing.id)
	if _reading.has("place_key"):
		_reading = {}
		props.cancel_model_load()
	else:
		_queue.erase(_placing)
	_placing = {}
	placement_finished.emit(id, false, message)

func _finish_placement(asked: Dictionary) -> void:
	var id := str(asked.id)
	var problem := _placement_problem(asked.place_key, id)
	var item: Dictionary = {}
	if not str(props.error).is_empty():
		if problem.is_empty(): problem = str(props.error)
		props.error = ""
	elif not props.items.is_empty() and str(props.items.back().id) == id:
		item = props.items.back()
	else:
		problem = "Could not save decoration"
	var was_dirty := _dirty
	if problem.is_empty():
		# Unlike restoring a row this is a new placement. Queueing or loading
		# alone is not success: wait until its exact local transform is on disk.
		props.prepare_drawing(item)
		_dirty = true
		if not _save(): problem = error
	if not problem.is_empty():
		if not item.is_empty():
			props.remove(item)
			_dirty = was_dirty
	else:
		error = ""
		props.selected = item
		library.note_triangles(id, int(item.triangles))
		_picture(item)
	_placing = {}
	placement_finished.emit(id, problem.is_empty(), problem)

## Live instance IDs distinguish two copies of one drawing. They never cross
## a scene change or get stored in the library.
func _drawing_rows() -> Array:
	var result := []
	if not available(): return result
	var counts := {}
	for item in props.items:
		var model: Dictionary = library.items.get(item.id, {})
		if not model.get("drawing", false): continue
		counts[item.id] = int(counts.get(item.id, 0)) + 1
		var label := str(model.title)
		if counts[item.id] > 1: label += " · %d" % counts[item.id]
		result.append({"instance": item.node.get_instance_id(), "id": item.id, "title": label})
	return result

func _drawing(instance: int) -> Dictionary:
	if available():
		for item in props.items:
			if item.node.get_instance_id() == instance and library.items.get(item.id, {}).get("drawing", false): return item
	return {}

## Horizontal and vertical angles from the current view, distance in metres.
func locate_drawing(instance: int) -> Dictionary:
	var item := _drawing(instance)
	if item.is_empty(): return {}
	var head := app.xr_camera as Node3D
	var p := head.global_transform.affine_inverse() * (item.node as Node3D).global_position
	var flat := Vector2(p.x, p.z).length()
	return {"distance": p.length() / XRServer.world_scale, "yaw": rad_to_deg(atan2(p.x, -p.z)) if flat > 0.0001 else 0.0,
		"pitch": rad_to_deg(atan2(p.y, flat))}

## Both operations are local to a single copy. Commit before freeing its node;
## a failed write leaves both the visible and the stored arrangement unchanged.
func change_drawing(instance: int, put_away: bool) -> bool:
	var item := _drawing(instance)
	if item.is_empty(): return false
	error = _placement_problem(place, item.id)
	if not error.is_empty(): return false
	var node := item.node as Node3D
	var before := node.transform
	var was_dirty := _dirty
	if not put_away:
		var head: Transform3D = (app.xr_camera as Node3D).global_transform
		var unit := XRServer.world_scale
		var reach := float(item.radius) * node.global_basis.get_scale().x
		node.global_position = head.origin - head.basis.z.normalized() * maxf(Props.ARRIVAL_AHEAD * unit, reach + .15 * unit)
	_dirty = true
	if not _save(instance if put_away else 0):
		node.transform = before
		_dirty = was_dirty
		return false
	if put_away:
		props.remove(item)
		_dirty = false
	else:
		props.selected = item
	return true

## Files picked for decorating: each is copied in, then put in front of the viewer.
func add_files(files: Array) -> void:
	error = ""
	library.error = ""
	for file in files:
		if file is Dictionary and not str(file.get("uri", "")).is_empty(): _adds.append({"uri": str(file.uri), "title": str(file.get("title", "")), "bytes": int(file.get("bytes", -1))})

func _copy_next() -> void:
	if library.busy: return
	if library.drawing_result:
		library.drawing_result = false
		library.error = ""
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
	picture_editor.cancel()
	cancel_picture_preview()
	if which == "all":
		_cancel_placement()
		_reading = {}
		props.clear()
		_queue.clear()
		_unread.clear()
		_dirty = false
		if not _held_place.is_empty(): library.set_placed(_held_place, [])
	elif not (props.selected as Dictionary).is_empty(): props.remove(props.selected)
	_sync_pictures()

## Removes things from the library, and every copy of them from every place.
func remove(ids: Array) -> void:
	picture_editor.cancel()
	cancel_picture_preview()
	if not _placing.is_empty() and ids.has(_placing.id): _cancel_placement()
	for id in ids:
		if str(_reading.get("id", "")) == str(id): _reading = {}
		props.remove_id(str(id))
		_thumbnails.erase(str(id))
		_queue = _queue.filter(func(row: Dictionary) -> bool: return str(row.id) != str(id))
		_unread = _unread.filter(func(row: Dictionary) -> bool: return str(row.item) != str(id))
	_sync_pictures()
	for id in ids:
		if library.items.get(id, {}).get("kind") == "image": _stereo.forget(str(id))
	library.remove(ids, props.cache_dir)

func rename(id: String, title: String) -> bool:
	return library.rename(id, title)

## A scene left the scene library: what stood in it goes too.
func forget_scenes(ids: Array) -> void:
	for id in ids: library.forget_place("scene:" + str(id))

func rescale_scene(id: String, ratio: float) -> void:
	library.rescale_place("scene:" + id, ratio)

## A model becomes the scene itself: its file joins My scenes and opens.
func enter(id: String) -> bool:
	var scenes: Variant = app.get("scene_import")
	if scenes == null or _entering or not library.items.has(id) or str(library.items[id].kind) not in ["model", "gaussian"] or scenes.library.busy: return false
	var gaussian := str(library.items[id].kind) == "gaussian"
	if gaussian and not preload("res://scripts/scene_import/scene_import_library.gd").GAUSSIAN_SCENES: return false
	var source := library.source_path(id)
	var folder := ProjectSettings.globalize_path(str(scenes.library.directory).path_join("sources"))
	DirAccess.make_dir_recursive_absolute(folder)
	var copy := folder.path_join("%d.%s" % [Time.get_ticks_usec(), source.get_extension()])
	if FileAccess.file_exists(copy): return false
	var title := str(library.items[id].title) + "." + source.get_extension()
	_entering = true
	_enter_copy = copy
	set_decorating(false)
	_enter_task = WorkerThreadPool.add_task(func() -> void:
		var result := DirAccess.copy_absolute(source, copy)
		var digest := FileAccess.get_sha256(copy) if gaussian and result == OK else ""
		if gaussian and digest.is_empty(): result = ERR_FILE_CANT_READ
		_entered.call_deferred(copy, title, result, digest))
	return true

func _entered(copy: String, title: String, result: int, digest: String) -> void:
	if _enter_copy != copy: return
	if _enter_task >= 0: WorkerThreadPool.wait_for_task_completion(_enter_task)
	_enter_task = -1
	_enter_copy = ""
	_entering = false
	var scenes: Variant = app.get("scene_import")
	var opened := false
	if result == OK and scenes != null:
		opened = scenes.library.adopt(copy, title, "") if digest.is_empty() else scenes.library.adopt(copy, title, "", digest)
	if not opened:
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
func photograph(item: Dictionary, ready_picture: Callable = Callable()) -> void:
	var path: String = library.thumbnail_path(str(item.id))
	if FileAccess.file_exists(path):
		if ready_picture.is_valid(): ready_picture.call(Image.load_from_file(path))
		return
	_picture(item, ready_picture)

## Photographs a thing for its card the first time it is out.
func _picture(item: Dictionary, ready_picture: Callable = Callable()) -> void:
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
		if not is_instance_valid(item.get("node")): return
		var node: Node3D = item.node
		if not node.is_visible_in_tree(): return
		# Only one card uses the shared camera layer at a time.
		if _taking_picture:
			_picture_queue.append([item, ready_picture])
			return
		_taking_picture = true
		var source := item.get("gaussian") as GaussianRaster
		var separate := source != null and not source.shared_model().is_empty()
		var seen: Array = [] if separate else node.find_children("*", "VisualInstance3D", true, false)
		for part in seen: (part as VisualInstance3D).layers |= THUMBNAIL_LAYER
		var viewport := preload("res://scripts/scene_import/scene_thumbnail.gd").new()
		viewport.size = THUMBNAIL_SIZE
		viewport.own_world_3d = separate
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
		viewport.capture(_card_ready.bind(id, weakref(node), seen, ready_picture), source)
		return
	_write_card_image(id, image, ready_picture)

func _card_ready(image: Image, id: String, model: WeakRef, seen: Array, ready_picture: Callable) -> void:
	_taking_picture = false
	for part in seen:
		if is_instance_valid(part): (part as VisualInstance3D).layers &= ~THUMBNAIL_LAYER
	if not _picture_queue.is_empty(): _next_card.call_deferred()
	if image == null or image.is_empty() or not model.get_ref() or not library.items.has(id): return
	_write_card_image(id, image, ready_picture)

func _next_card() -> void:
	while not _taking_picture and not _picture_queue.is_empty():
		var job: Array = _picture_queue.pop_front()
		_picture(job[0], job[1])

func _write_card_image(id: String, image: Image, ready_picture: Callable) -> void:
	DirAccess.make_dir_recursive_absolute(library.thumbnail_path(id).get_base_dir())
	if image.get_format() != Image.FORMAT_RGB8: image.convert(Image.FORMAT_RGB8)
	if image.save_jpg(library.thumbnail_path(id), 0.85) != OK: return
	_thumbnails.erase(id)
	_shots += 1
	if ready_picture.is_valid(): ready_picture.call(image)

## How to use the hands, shown for a while after decorating starts.
func caption() -> Array:
	if not decorating or Time.get_ticks_msec() >= hint_until: return []
	return ["Decorating", "Grip to pick up · Stick pushes and turns · Both grips resize" if props.stick_mode == "move"
		else "Grip to pick up · Stick resizes and tilts · Both grips resize", "A or X switches the stick · B to finish"]

func snapshot(include_cards := true) -> Dictionary:
	var chosen: Dictionary = props.selected
	var limit: Dictionary = props.limits(tier())
	# By the name the viewer gave it; a file the bench put out has only its own.
	var held := str(library.items.get(str(chosen.get("id", "")), {}).get("title", chosen.get("title", "")))
	var animated: Array = _animation_rows() if available() else []
	var animated_selection: int = chosen.node.get_instance_id() if chosen.has("model_animation") and available() else 0
	var problem := error if not error.is_empty() else str(library.error) if not str(library.error).is_empty() else str(props.error)
	return {"rows": library.rows(place) if include_cards else [], "card_revision": library.card_revision,
		"place": place, "available": available(), "why": unavailable(), "decorating": decorating,
		"out": props.items.size(), "models": props.count("model") + props.count("gaussian"), "images": props.count("image"),
		"model_limit": int(limit.count), "image_limit": int(limit.images), "triangle_limit": int(limit.triangles), "smooth_limit": int(limit.get("smooth_triangles", limit.total_triangles)),
		"waiting": _queue.size() + (1 if props.busy else 0), "unread": _unread.size(),
		"busy": library.busy or not _adds.is_empty(), "adding": str(library.adding) if library.busy else "",
		"progress": snappedf(library.progress(), 0.01) if library.busy else 0.0,
		"load": drawn(), "error": problem, "notice": notice.duplicate(true), "selected": held, "selected_id": str(chosen.get("id", "")), "shots": _shots,
		"animations": animated, "selected_animation": animated_selection, "drawings": _drawing_rows(),
		"entering": _entering, "stick_mode": props.stick_mode, "scenes": app.get("scene_import") != null, "viewer": app.get("model_viewer") != null}

func _exit_tree() -> void:
	_stereo.close()
	_cancel_placement()
	if _enter_task >= 0: WorkerThreadPool.wait_for_task_completion(_enter_task)
	_enter_task = -1
	if not _enter_copy.is_empty() and FileAccess.file_exists(_enter_copy): DirAccess.remove_absolute(_enter_copy)
	_enter_copy = ""
	_entering = false
