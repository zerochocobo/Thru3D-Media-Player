extends Node3D
## The model viewer (docs/design/MODEL_VIEWER_PLAN_20261204_CN.md): one model at a time, at a size
## that can be read (any scale, or held in the hand), with its box and a person beside it for scale,
## over the viewer's own background (the line-drawn space by default).
##
## A model comes from the file browser, from My items or from the shelf. A file not yet in the
## props library is copied in as "recently viewed" (not kept); "Add to My items" keeps it. The
## things it holds are the same as decorating's (scene_props.gd), so grips and bare hands take it
## the same way.
##
## main.gd owns the input and the menus round it; this node only does what it is asked, and says
## what it shows through `snapshot` (the bar's state).
## The viewer is active. Let the host restore the tracking space before _show can place a model.
signal opening
signal closed(origin: String)
signal model_shown(row: Dictionary, item: Dictionary)
## A scene is already importing. A prop can be put down only after the viewer has closed.
signal gaussian_accepted(prop_id: String)
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const ShaderWarmup := preload("res://scripts/shader_warmup.gd")
const Space := preload("res://scripts/model_viewer/model_viewer_space.gd")
const Bar := preload("res://scripts/model_viewer/model_viewer_bar.gd")
const ModelAnimation := preload("res://scripts/model_viewer/model_animation.gd")
const ModelPose := preload("res://scripts/model_viewer/model_pose.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const GaussianFile := preload("res://scripts/model_viewer/gaussian_file.gd")
const GaussianRaster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const SplatPoints := preload("res://scripts/model_viewer/splat_points.gd")
## What a model opens at, by the size mode's name. Beside these there are "hand", CHOSEN (the scale
## slider's) and none at all, once two hands have pulled it.
const SCALES := {"real": 1.0, "10": 0.1, "100": 0.01}
const CHOSEN := "chosen"
## What the scale slider spans, as far as the preview's largest size and the hand's allow.
const SCALE_RANGE := Vector2(0.01, 10.0)
## Actual size is chosen on opening for models between these lengths (longest side, metres).
const REAL_RANGE := Vector2(0.05, 3.0)
## One tenth or one hundredth is chosen when it brings the model down to this.
const SCALED_MOST := 2.0
## Hand size: the longest side, how far ahead and how far below the eyes.
const HAND_SIZE := 0.3
const HAND_AHEAD := 0.55
const HAND_DROP := 0.35
## How far in front of the viewer a model's near side stands at a floor size.
const FLOOR_GAP := 1.0
## Keeps the centre within the prop ray's reach even when the box is turned diagonally.
const MAX_PREVIEW_SIZE := 8.0
const TURNTABLE_RATE := 0.06
## A press in empty space that turns the model: the ray's swing, times this, is the turn.
const SPIN_GAIN := 2.5
const SPIN_MOVED := deg_to_rad(2.0)
## The same for a bare hand, which shakes and jerks as it pinches.
const HAND_SPIN_GAIN := 1.5
const HAND_SPIN_MOVED := deg_to_rad(5.0)
const EDIT_DRAG_THRESHOLD := deg_to_rad(1.0)
## Sticks with nothing held and the menu closed: sideways turns (turns a second), forward and back
## brings the model in or sends it off (a share of its distance a second).
const STICK_SPIN := 0.35
const STICK_PUSH := 1.0
const DISTANCE_RANGE := Vector2(0.25, 60.0)
const LIGHT_STEP := 45.0
const CLAY := Color(0.78, 0.77, 0.74)
var app: Node
## The props library shared with decorating (scene_props_library.gd), and decorating itself for the cards' pictures.
var library: Node
var decor: Node
var props: Node3D = Props.new()
var space: Node3D = Space.new()
var bar: Node3D = Bar.new()
var animation := ModelAnimation.new()
var joints := ModelPose.new()
var splat_points := SplatPoints.new()
## Put back to fewer splats for being too slow, and the menu has not said so yet.
var _tell_lowered := false
var _pose_name := ""
var _entry_pose_name := ""
var _entry_playing := false
var active := false
## Where the viewer came from, and goes back to on closing: "library" or "decor".
var origin := ""
## The list the model was opened from, for ◀ ▶: rows {id} or {uri, title, bytes}, each with a title.
var source: Array = []
var index := -1
## The folder the first model came from, for the shelf.
var folder: Array = []
## The library id on show; empty while the file is still being copied in.
var current := ""
var title := ""
var scale_mode := ""
## The scale CHOSEN stands for.
var _chosen_scale := 1.0
## The model as it stood when the scale slider was taken; every step of a drag starts from it.
var _slide := {}
## Where the model stood, and how, before the hand button brought it here: the button's second press.
var _before_hand := {}
var display := "texture"
var turntable := false
var person := true
var box := true
## Hands, grips and sticks leave the model alone; the menu's buttons still work on it. Kept from one
## model to the next, and let go on closing.
var locked := false
var status := ""
## How far the copy into the library has got, 0-1; negative when unknown or not copying.
var progress := -1.0
## () -> Transform3D or null; () -> float or null. Tests stand in for the headset.
var head_provider := Callable()
var floor_provider := Callable()
## (hand) -> [origin, direction] or null.
var ray_provider := Callable()
## A row asked for and waiting on its copy into the library.
var _waiting := {}
var _copying := {}
var _opening := {}
var _loading := false
var _gaussian_thread: Thread
var _gaussian_request := {}
var _gaussian_token := 0
var _photo_raster: MultiMeshInstance3D
var _photo_cpu_core: Image
var _photo_save: Thread
var _save_path := ""
var _save_as_scene := false
var _save_token := 0
var _photo_saved := false
## hand -> {start: direction, basis, bare, moved, from: the swing it began turning at}. `spent`: this
## press turns nothing more; `both`: it is one of two bare hands holding the model together.
var _spins := {}
## One captured ray in the joint editor. A negative joint means a bare-hand turn of the whole model.
var _edit_drag := {}
## Clay for the player's own drawings, under their lamps, and for models, in the studio.
var _clay := StandardMaterial3D.new()
var _studio_clay: ShaderMaterial

func setup(owner: Node, props_library: Node, decorating: Node) -> void:
	app = owner
	splat_points.app = owner
	library = props_library
	decor = decorating
	props.name = "ViewerProps"
	add_child(props)
	props.setup(app)
	props.play_model_animations = true
	props.marks = false
	props.touch_only = true
	props.cache_dir = decorating.props.cache_dir if decorating else props.cache_dir
	props.visible = false
	props.changed.connect(_props_changed)
	props.felt.connect(func(hand: String, strength: float) -> void: if decor: decor._felt(hand, strength))
	space.name = "ViewerSpace"
	add_child(space)
	space.visible = false
	ShaderWarmup.cover(space, "model_viewer_space")
	joints.name = "ViewerJoints"
	add_child(joints)
	bar.name = "ModelViewerBar"
	add_child(bar)
	bar.state_provider = func() -> Dictionary: return snapshot(bar.view == "shelf")
	bar.command.connect(command)
	library.added.connect(_added)
	_clay.albedo_color = CLAY
	_clay.roughness = 0.85
	_studio_clay = Surface.plain(CLAY, 0.85)
	Surface.set_light([_studio_clay], Surface.OBJECT, 1.0)

func tier() -> String:
	return Budget.LOW if app and app.get("low_end_gpu") else Budget.HIGH

## Opens `row` ({id} from the library, or {uri, title, bytes} from the file browser); `list` is
## what ◀ ▶ walk (the row among them), `from` where closing goes back to.
func open(row: Dictionary, list: Array = [], from: String = "library") -> void:
	if not active:
		active = true
		origin = from
		folder = list.filter(func(entry: Dictionary) -> bool: return not entry.has("id")) if from == "library" else []
		opening.emit()
		props.visible = true
		props.active = not locked
		space.visible = true
		bar.view = "bar"
		bar.visible = true
	source = list if not list.is_empty() else [row]
	index = source.find_custom(func(entry: Dictionary) -> bool: return _same(entry, row))
	# The browser list also carries the original folder and any prior library id.
	if index >= 0: _show(source[index])
	else:
		index = 0
		_show(row)

func _same(a: Dictionary, b: Dictionary) -> bool:
	if a.has("id") and b.has("id"): return str(a.id) == str(b.id)
	return str(a.get("uri", "")) == str(b.get("uri", "")) and not str(a.get("uri", "")).is_empty()

## The library's id for a row: its own, or the copy already made of that file.
func _known(row: Dictionary) -> String:
	if row.has("id"): return str(row.id) if library.items.has(str(row.id)) else ""
	if row.has("model_id"):
		var id := str(row.model_id)
		return id if library.items.has(id) and not library.visiting.has(id) and FileAccess.file_exists(library.source_path(id)) else ""
	return library.find(str(row.get("title", "")), int(row.get("bytes", -1)))

func _show(row: Dictionary) -> void:
	# A generated row can own both the original data and the import
	# atlases. Only library entries need the row for model_shown.
	_opening = {} if row.has("generated") else row
	_photo_raster = null
	_photo_cpu_core = null
	_photo_saved = false
	_pose_name = ""
	bar.cancel_pose_name()
	splat_points.stop()
	_tell_lowered = false
	_slide.clear()
	_before_hand.clear()
	_loading = false
	_gaussian_token += 1
	_gaussian_request.clear()
	animation.bind(null)
	bar.reset_animation_input()
	joints.bind(null)
	_edit_drag.clear()
	props.controller_grips_only = false
	if bar.view == "joints": bar.view = "bar"
	props.active = not locked
	props.clear()
	_spins.clear()
	current = ""
	title = str(row.get("title", "")).get_basename() if not row.has("id") else str(library.items.get(str(row.id), {}).get("title", row.get("title", "")))
	status = ""
	if row.has("generated"):
		# Session-only until the user explicitly places it or enters it as a scene.
		var model: Dictionary = row.generated
		source = [{"title": title}]
		current = "photo_splat"
		_waiting = {}
		_loading = true
		_photo_raster = GaussianRaster.new()
		var display: Dictionary = model.get("display", model)
		_photo_raster.prepare_viewer(display, _head)
		_open_points(_photo_raster, int(display.get("resident", model.points.size())))
		# GLES readback on Space Pro clamps signed float positions to [0,1]
		# and rounds the small covariances to zero. Keep the original CPU image
		# until close or navigation. The worker holds its own reference on save.
		_photo_cpu_core = model.image
		var count: int = model.points.size()
		props.show_gaussian(_photo_raster, model.bounds, _head(), current,
			{"count": count, "drawn": display.get("drawn", count), "sampled": display.get("sampled", false),
			"texture_bytes": display.get("texture_bytes", count * 68), "resident": display.get("resident", count),
			"camera_frame": false})
		_refresh()
		return
	var known := _known(row)
	if not known.is_empty():
		_waiting = {}
		_load(known)
		return
	if row.has("id") or str(row.get("uri", "")).begins_with("model://"):
		_waiting = {}
		status = "Could not open this model"
		_refresh()
		return
	_waiting = row
	_copy()

func _copy() -> void:
	if not _copying.is_empty() and not library.busy:
		var failed := _copying
		_copying = {}
		if _waiting == failed:
			_waiting = {}
			status = str(library.error) if not str(library.error).is_empty() else "Could not copy file"
			_refresh()
	if _waiting.is_empty() or library.busy: return
	var row := _waiting
	library.error = ""
	status = "Copying file"
	_copying = row
	if not library.add(str(row.get("uri", "")), str(row.get("title", "")), int(row.get("bytes", -1)), false) and not str(library.error).is_empty():
		# Turned away before any copying: unsupported, too large, or the library is full.
		if _waiting == row:
			_waiting = {}
			status = str(library.error)
			library.error = ""
		_copying = {}
	_refresh()

func _added(id: String, _fresh: bool) -> void:
	var completed := _copying
	_copying = {}
	if not active or completed.is_empty() or _waiting != completed: return
	_waiting = {}
	_load(id)

func _load(id: String) -> void:
	current = id
	title = str(library.items[id].title)
	if _is_gaussian(): title += " · " + library.source_path(id).get_extension().to_upper()
	library.seen(id)
	status = "Loading…"
	_loading = true
	if str(library.items[id].kind) == "gaussian":
		_gaussian_request = {"path": library.source_path(id), "token": _gaussian_token}
		_poll_gaussian()
	else:
		props.add(library.source_path(id), tier(), _head(), id, "model", null)
	_refresh()

func _poll_gaussian() -> void:
	if _gaussian_thread:
		if _gaussian_thread.is_alive():
			return
		var result: Dictionary = _gaussian_thread.wait_to_finish()
		_gaussian_thread = null
		if active and result.token == _gaussian_token:
			if result.has("error"):
				props.error = str(result.error)
				_props_changed()
			else:
				var visual := GaussianRaster.new()
				visual.prepare_viewer(result, _head)
				_open_points(visual, int(result.get("resident", 0)))
				props.show_gaussian(visual, result.bounds, _head(), current, result)
	if _gaussian_request.is_empty():
		return
	var low := tier() == Budget.LOW
	var path := str(_gaussian_request.path)
	var token := int(_gaussian_request.token)
	_gaussian_request.clear()
	_gaussian_thread = Thread.new()
	if _gaussian_thread.start(func() -> Dictionary:
		var loaded := GaussianFile.new().read_for_viewer(path, low)
		loaded["token"] = token
		return loaded, Thread.PRIORITY_LOW) != OK:
		_gaussian_thread = null
		props.error = "Could not read Gaussian splats"
		_props_changed()

func _open_points(visual: MultiMeshInstance3D, available: int) -> void:
	var points := splat_points.open(visual, available, tier())
	if points > 0:
		Log.record("model_viewer", {"stage": "splat_points", "opened": points, "kept": splat_points.kept(), "resident": available})

func _exit_tree() -> void:
	if _photo_save: _photo_save.wait_to_finish()
	_discard_private_copy()
	if _gaussian_thread:
		_gaussian_thread.wait_to_finish()

func _props_changed() -> void:
	if not _loading or props.busy: return
	_loading = false
	if not str(props.error).is_empty():
		status = str(props.error)
		if props.refused.has("triangles"): library.note_triangles(current, int(props.refused.triangles))
		props.error = ""
		_refresh()
		return
	if props.items.is_empty(): return
	status = ""
	var item: Dictionary = props.items.back()
	if library.items.get(current, {}).get("drawing", false): props.prepare_drawing(item)
	if item.kind == "gaussian":
		_shown_count = 0
		_count_at = 0
		if not is_instance_valid(_photo_raster): library.note_splats(current, int(item.splats))
	else: library.note_triangles(current, int(item.triangles))
	animation.bind(item.node)
	joints.bind(item.node)
	_apply_display()
	# Opened at the size it reads best at, turned the way it was last set upright.
	scale_mode = _default_size(item)
	_place(item, true)
	if not is_instance_valid(_photo_raster) and library.items.has(current) and not library.visiting.has(current):
		model_shown.emit(_opening, item)
	_refresh()

## A photo reconstruction has no known physical size. Keep it within reach
## instead of treating the builder's normalized dimensions as metres.
func _default_size(entry: Dictionary) -> String:
	if is_instance_valid(_photo_raster): return "hand"
	return initial_size(float(entry.longest))

## The size a model opens at from its longest side: actual size when that is a size a room holds,
## a tenth or a hundredth when that brings it down to a couple of metres, else in the hand.
static func initial_size(longest: float) -> String:
	if longest >= REAL_RANGE.x and longest <= REAL_RANGE.y: return "real"
	if longest > REAL_RANGE.y:
		for mode in ["10", "100"]:
			if longest * float(SCALES[mode]) <= SCALED_MOST: return mode
	return "hand"

## The item on show; empty when none.
func item() -> Dictionary:
	return props.items.back() if not props.items.is_empty() else {}

func _head() -> Transform3D:
	var head: Variant = head_provider.call() if head_provider.is_valid() else null
	if head is Transform3D: return head
	return Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))

func floor_y() -> float:
	var level: Variant = floor_provider.call() if floor_provider.is_valid() else null
	return float(level) if level is float or level is int else 0.0

static func _level(direction: Vector3) -> Vector3:
	direction.y = 0.0
	return direction.normalized() if direction.length() > 0.2 else Vector3.FORWARD

## Half-extents in the chosen frame. The basis already includes the model's display scale.
static func _half_extents(basis: Basis, extent: Vector3) -> Vector3:
	var half := extent * 0.5
	return basis.x.abs() * half.x + basis.y.abs() * half.y + basis.z.abs() * half.z

static func _preview_scale_limit(longest: float) -> float:
	return MAX_PREVIEW_SIZE / maxf(longest, 0.0001)

## The smallest and the largest scale the slider gives a model this long. Hand size is always in it.
static func scale_range(longest: float) -> Vector2:
	var hand := HAND_SIZE / maxf(longest, 0.0001)
	return Vector2(minf(SCALE_RANGE.x, hand), minf(maxf(SCALE_RANGE.y, hand), _preview_scale_limit(longest)))

## Where the slider's reset goes: actual size, or for a model too long for that the size it opens at.
## A camera's picture has its right place at any size, so that one takes the largest.
func _reset_scale(entry: Dictionary) -> float:
	var longest := float(entry.longest)
	var most := _preview_scale_limit(longest)
	return minf(1.0, most) if most >= 1.0 or _from_camera(entry) else scale_for(initial_size(longest), longest)

static func _from_camera(entry: Dictionary) -> bool:
	var raster := entry.get("gaussian") as GaussianRaster
	return raster != null and raster.camera_grid()

## The scale for a size mode: hand size by the model's longest side.
func scale_for(mode: String, longest: float) -> float:
	if mode == "hand": return HAND_SIZE / maxf(longest, 0.0001)
	if mode == CHOSEN: return _chosen_scale
	return minf(float(SCALES.get(mode, 1.0)), _preview_scale_limit(longest))

## Puts the model in front of the viewer at the size mode's scale: a floor size stands on the floor
## with enough space to see it, hand size floats within reach. `fresh` turns it to face the viewer
## and stands it the way it was last set upright; otherwise it keeps how it is turned.
func _place(entry: Dictionary, fresh: bool) -> void:
	props.drop_all()
	var node: Node3D = entry.node
	var head := _head()
	var ahead := _level(-head.basis.z)
	var facing := Basis.looking_at(ahead)
	var turn: Basis = node.global_basis.orthonormalized()
	if fresh: turn = facing * upright_basis(library.items.get(current, {}).get("up", [1, 1]))
	var factor := scale_for(scale_mode, float(entry.longest))
	node.global_basis = turn.scaled(Vector3.ONE * factor)
	var level := floor_y()
	_floor_seen = level
	entry.erase("zoom_anchor")
	if scale_mode == "hand":
		node.global_position = head.origin + ahead * HAND_AHEAD + Vector3.DOWN * HAND_DROP
	elif not _place_camera_grid(entry, head.origin, facing, factor):
		var half := _half_extents(facing.transposed() * node.global_basis, entry.extent)
		var base_distance := half.z + maxf(FLOOR_GAP, float(entry.longest) * factor * 0.5)
		var height := level + half.y - head.origin.y
		var pick_distance := sqrt(maxf(FLOOR_GAP * FLOOR_GAP, pow(Props.RAY_REACH - 1.0, 2) - height * height))
		node.global_position = head.origin + ahead * minf(base_distance, pick_distance) + Vector3.UP * height
	# The floor's lines run the way the model was set down facing, through the spot below it.
	if fresh:
		var below := node.global_position
		below.y = level
		space.set_frame(ahead, below)

## A single-camera reconstruction is only complete from its capture side.
## A far background outlier can move the bounding box metres off that axis.
## Keep the grab box centred but start the eyes at the original camera and
## magnify around the near sheet instead of pushing it through the viewer.
func _place_camera_grid(entry: Dictionary, eye: Vector3, facing: Basis, factor: float) -> bool:
	if not _from_camera(entry) or scale_mode == "hand" or factor < minf(1.0, _preview_scale_limit(float(entry.longest))) * 0.999: return false
	if not upright_basis(library.items.get(current, {}).get("up", [1, 1])).is_equal_approx(Basis.IDENTITY): return false
	var camera := (entry.gaussian as GaussianRaster).position
	var depth := camera.z - (entry.extent as Vector3).z * .5
	if depth <= 0.0 or not camera.is_finite(): return false
	var anchor := camera + Vector3.FORWARD * depth
	var offset := Vector3.FORWARD * maxf(depth, .45) - anchor * factor
	if offset.length() > Props.RAY_REACH - 1.0: return false
	entry.zoom_anchor = anchor
	(entry.node as Node3D).global_transform = Transform3D(facing * factor, eye + facing * offset)
	return true

## How deep a model is along a level direction, from its middle.
static func _depth(basis: Basis, extent: Vector3, ahead: Vector3) -> float:
	return _half_extents(Basis.looking_at(ahead).transposed() * basis, extent).z

func _base(entry: Dictionary) -> float:
	var node: Node3D = entry.node
	return node.global_position.y - _half_extents(node.global_basis, entry.extent).y

## The scale slider: the model takes the size where it is, not where the eyes, which are on the menu,
## happen to look. What stood on the floor stays on it and what floats grows down to it at most. The
## near side keeps its distance, and backs off once the model is too large to be seen from there.
func _resize(entry: Dictionary, wanted: float) -> void:
	var node: Node3D = entry.node
	var extent: Vector3 = entry.extent
	props.drop_all()
	if _slide.is_empty():
		_slide = {"pose": node.global_transform, "eye": _head().origin, "above": _base(entry) - floor_y()}
	var start: Transform3D = _slide.pose
	var limits := scale_range(float(entry.longest))
	var began := start.basis.get_scale().x
	_chosen_scale = clampf(wanted, limits.x, limits.y)
	scale_mode = CHOSEN
	_before_hand.clear()
	# Its turn is the present one: the turntable goes on under a drag.
	var turn := node.global_basis.orthonormalized()
	node.global_basis = turn * Basis.from_scale(Vector3.ONE * _chosen_scale)
	if entry.has("zoom_anchor"):
		node.global_position = start.origin + turn * (entry.zoom_anchor as Vector3) * (began - _chosen_scale)
		return
	var eye: Vector3 = _slide.eye
	var away := start.origin - eye
	away.y = 0.0
	var distance := away.length()
	var ahead := away / distance if distance > 0.01 else _level(-_head().basis.z)
	var before := _depth(turn * Basis.from_scale(Vector3.ONE * began), extent, ahead)
	var near := distance - before
	var stretch := _depth(node.global_basis, extent, ahead) - before
	# From inside a model there is no near side to keep: it only gives way as it grows.
	if near < 0.0: stretch = maxf(0.0, stretch)
	var long := float(entry.longest) * 0.5
	var back := maxf(0.0, long * _chosen_scale - maxf(long * began, near))
	var half := _half_extents(node.global_basis, extent).y
	var level := floor_y()
	var height := start.origin.y
	if absf(float(_slide.above)) < 0.02: height = level + half
	elif float(_slide.above) > 0.0: height = maxf(height, level + half)
	var most := maxf(distance, sqrt(maxf(FLOOR_GAP * FLOOR_GAP, pow(Props.RAY_REACH - 1.0, 2) - pow(height - eye.y, 2))))
	var spot := eye + ahead * minf(distance + stretch + back, most)
	node.global_position = Vector3(spot.x, height, spot.z)

## The hand button. On brings the model within reach at hand size; off puts it back as it stood.
func _hold_near(entry: Dictionary, on: bool) -> void:
	if on == (scale_mode == "hand"): return
	props.drop_all()
	var node: Node3D = entry.node
	if on:
		_before_hand = {"pose": node.global_transform, "mode": scale_mode, "scale": _chosen_scale,
			"standing": absf(_base(entry) - floor_y()) < 0.02, "anchor": entry.get("zoom_anchor")}
		scale_mode = "hand"
		_place(entry, false)
		return
	if _before_hand.is_empty():
		# It opened in the hand (a photo's model): there is no place to go back to, so it gets one.
		scale_mode = CHOSEN
		_chosen_scale = minf(1.0, _preview_scale_limit(float(entry.longest)))
		_place(entry, false)
		return
	scale_mode = str(_before_hand.mode)
	_chosen_scale = float(_before_hand.scale)
	node.global_transform = _before_hand.pose
	if _before_hand.anchor is Vector3: entry.zoom_anchor = _before_hand.anchor
	elif _before_hand.standing: node.global_position.y += floor_y() - _base(entry)
	_floor_seen = floor_y()
	_before_hand.clear()

func _log_size(entry: Dictionary) -> void:
	if app == null: return
	Log.record("model_viewer", {"stage": "size", "preset": scale_mode, "kind": entry.kind,
		"shown_m": snappedf(props.size_of(entry), 0.001), "distance_m": snappedf((entry.node as Node3D).global_position.distance_to(_head().origin), 0.01)})

## The turn that stands a model on the face it was set upright on: local axis `up[0]`, sign `up[1]`.
static func upright_basis(up: Variant) -> Basis:
	if not up is Array or up.size() != 2: return Basis.IDENTITY
	var axis := Vector3.ZERO
	axis[clampi(int(up[0]), 0, 2)] = 1.0 if float(up[1]) >= 0.0 else -1.0
	if axis.is_equal_approx(Vector3.UP): return Basis.IDENTITY
	if axis.is_equal_approx(Vector3.DOWN): return Basis(Vector3.FORWARD, PI)
	return Basis(Quaternion(axis, Vector3.UP))

## The model's own axis nearest the world's upright now: [axis, sign].
static func nearest_up(turn: Basis) -> Array:
	var best := [1, 1]
	var most := -1.0
	for axis in 3:
		var y := turn[axis].normalized().y
		if absf(y) > most:
			most = absf(y)
			best = [axis, 1 if y >= 0.0 else -1]
	return best

## Straighten it and set it down: its nearest axis to the upright becomes the upright (its heading
## kept), and at a floor size it stands on the floor. The side it stands on is remembered for it.
func straighten() -> void:
	var entry := item()
	if entry.is_empty(): return
	var node: Node3D = entry.node
	var scale_now := node.global_basis.get_scale().x
	var turn := node.global_basis.orthonormalized()
	var up := nearest_up(turn)
	var axis := Vector3.ZERO
	axis[int(up[0])] = float(up[1])
	var pointing := turn * axis
	var settled := (Basis(Quaternion(pointing.normalized(), Vector3.UP)) * turn).orthonormalized()
	entry.erase("zoom_anchor")
	node.global_basis = settled.scaled(Vector3.ONE * scale_now)
	if scale_mode != "hand":
		node.global_position.y = floor_y() + _half_extents(node.global_basis, entry.extent).y
	library.remember_up(current, up)

func _can_export_photo() -> bool:
	return is_instance_valid(_photo_raster) and app != null and app.get("photo") != null and preload("res://scripts/platform_methods.gd").supports(app.photo.platform, "save_photo_splat")

static func _write_photo(core: Image, count: int, platform: Object) -> bool:
	var data := preload("res://scripts/photo_portrait_splat.gd").encode(core, count, 1.0)
	return not data.is_empty() and is_instance_valid(platform) and bool(platform.save_photo_splat(data))

func _export_photo() -> void:
	if not _can_export_photo() or _photo_save or _photo_saved: return
	_save_token = _gaussian_token
	status = "Saving…"
	_photo_save = Thread.new()
	if _photo_save.start(_write_photo.bind(_photo_cpu_core, int(item().get("splats", 0)), app.photo.platform)) != OK:
		_photo_save = null
		status = "Could not save. Try again."

func _destination_error(enter: bool) -> String:
	if enter and not preload("res://scripts/scene_import/scene_import_library.gd").GAUSSIAN_SCENES: return "Unsupported scene format"
	if app.has_method("room_scene_allows") and not app.room_scene_allows(): return "Scene locked while in a room"
	if not enter and not decor.can_place_after_viewer(): return "Decoration is not available in this scene"
	if library.busy or (enter and (not app.scene_import or app.scene_import.library.busy or not app.scene_import.pending_id.is_empty())):
		return "Scene is busy. Try again."
	return ""

func _use_gaussian(enter: bool) -> void:
	if not active or not decor or not _is_gaussian() or item().is_empty() or _photo_save: return
	status = _destination_error(enter)
	if not status.is_empty(): return
	if not is_instance_valid(_photo_raster):
		if enter:
			if not decor.enter(current):
				status = "Could not open this model as a scene"
				return
		elif not library.items[current].get("kept", true) and not library.keep(current):
			status = "Could not save decoration"
			return
		gaussian_accepted.emit("" if enter else current)
		return
	# Encode straight into the chosen private library. No Download or recent-file copy.
	var target: Node = app.scene_import.library if enter else library
	var folder := ProjectSettings.globalize_path(str(target.directory).path_join("sources"))
	var path := folder.path_join("generated-%d.splat" % Time.get_ticks_usec())
	if FileAccess.file_exists(path) or DirAccess.make_dir_recursive_absolute(folder) != OK:
		status = "Could not save. Try again."
		return
	_save_token = _gaussian_token
	_save_as_scene = enter
	_save_path = path
	status = "Saving…"
	_photo_save = Thread.new()
	if _photo_save.start(_write_private_copy.bind(_photo_cpu_core, int(item().splats), path)) != OK:
		_photo_save = null
		_save_path = ""
		status = "Could not save. Try again."

static func _write_private_copy(core: Image, count: int, path: String) -> String:
	var data := preload("res://scripts/photo_portrait_splat.gd").encode(core, count, 1.0)
	if data.is_empty(): return ""
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file: return ""
	file.store_buffer(data)
	file.flush()
	var written := file.get_error() == OK and file.get_length() == data.size()
	file.close()
	if not written: return ""
	return FileAccess.get_sha256(path)

func _discard_private_copy() -> void:
	if not _save_path.is_empty() and FileAccess.file_exists(_save_path): DirAccess.remove_absolute(_save_path)
	_save_path = ""

func _finish_private_copy(result: String) -> void:
	if active and _save_token == _gaussian_token:
		status = _destination_error(_save_as_scene) if not result.is_empty() else "Could not save. Try again."
		if status.is_empty():
			var id := ""
			if _save_as_scene:
				if not app.scene_import.library.adopt(_save_path, title + ".splat", "", result):
					status = str(app.scene_import.library.error)
					if status.is_empty(): status = "Could not open this model as a scene"
			else:
				id = library.adopt_gaussian(_save_path, title, true, result)
				if id.is_empty():
					status = str(library.error)
					if status.is_empty(): status = "Could not save decoration"
			if status.is_empty():
				_save_path = ""
				gaussian_accepted.emit(id)
				return
	_discard_private_copy()

func command(operation: String, value: Variant) -> void:
	if joints.editing and operation.begins_with("animation_"): return
	var entry := item()
	match operation:
		"gaussian_quality", "gaussian_preview":
			if not entry.has("gaussian") or not value is Dictionary or value.get("source_uri") != current: return
			entry.gaussian.set_viewer_limit(int(value.value))
			_tell_lowered = false
			if operation == "gaussian_preview":
				splat_points.stop()
				return
			splat_points.keep(entry.gaussian, int(value.value), int(entry.resident))
			_count_at = 0
		"gaussian_place", "gaussian_enter":
			_use_gaussian(operation == "gaussian_enter")
			if active: _refresh()
			return
		"previous", "next":
			if source.size() > 1:
				index = posmod(index + (-1 if operation == "previous" else 1), source.size())
				_show(source[index])
		"open":
			var row: Dictionary = value
			var tab: String = bar.shelf_tab
			var list: Array = _shelf_rows(tab).map(_row_of)
			source = list
			index = maxi(0, list.find_custom(func(other: Dictionary) -> bool: return _same(other, _row_of(row))))
			_show(_row_of(row))
		"scale", "scale_preview":
			if entry.is_empty() or not value is Dictionary or value.get("source_uri") != current: return
			# The slider's own reset comes without a drag.
			var pressed := _slide.is_empty()
			_resize(entry, Bar.scale_at(float(value.value)))
			if operation == "scale_preview": return
			if pressed and _from_camera(entry) and not entry.has("zoom_anchor"): _place(entry, false)
			_slide.clear()
			_log_size(entry)
		"hand":
			if entry.is_empty(): return
			_hold_near(entry, bool(value))
			_log_size(entry)
		"reset":
			if not entry.is_empty():
				if scale_mode.is_empty(): scale_mode = _default_size(entry)
				_place(entry, false)
		"straighten": straighten()
		"turntable": turntable = bool(value)
		"display":
			display = "clay" if str(value) == "clay" else "texture"
			_apply_display()
		"light": props.turn_key(LIGHT_STEP)
		"person": person = bool(value)
		"box": box = bool(value)
		"lock":
			locked = bool(value)
			props.drop_all()
			props.active = not locked
			for hand in _spins: _spins[hand].merge({"spent": true, "moved": true}, true)
		"joint_edit":
			if not active or joints.editing or not joints.available(): return
			_entry_pose_name = _pose_name
			_entry_playing = animation.playing()
			bar.reset_animation_input()
			animation.set_playing(false)
			props.drop_all()
			props.controller_grips_only = true
			_spins.clear()
			joints.enter(_head().origin)
			bar.view = "joints"
		"joint_done", "joint_cancel":
			if not joints.editing: return
			bar.reset_animation_input()
			_edit_drag.clear()
			if operation == "joint_cancel":
				joints.cancel()
				_pose_name = _entry_pose_name
				if _entry_playing: animation.set_playing(true)
			else: joints.leave()
			status = ""
			bar.cancel_pose_name()
			props.controller_grips_only = false
			bar.view = "bar"
			bar.visible = true
		"pose_pick":
			if not joints.editing: return
			var name := str(value)
			var ref := str(library.items.get(current, {}).get("poses", {}).get(name, ""))
			if joints.use_pose(library.read_pose(current, ref)):
				_pose_name = name
				status = ""
			else: status = "Could not load pose"
		"pose_save":
			if not joints.editing: return
			var name := str(value).strip_edges()
			var poses: Dictionary = library.items.get(current, {}).get("poses", {})
			if name.is_empty(): return
			if poses.has(name) and name != _pose_name:
				status = "A pose with this name already exists"
			elif library.save_pose(current, name, ModelPose.Frozen.capture(item().node)):
				_pose_name = name
				command("joint_done", null)
				return
			else: status = "Could not save pose"
		"joint_select":
			joints.select(int(value))
			return # The dropdown redraws when dismissed.
		"joint_rotate_x", "joint_rotate_y", "joint_rotate_z":
			if value is Dictionary and value.source_uri == joints.selected:
				joints.rotate_axis("xyz".find(operation.right(1)), float(value.value))
			return
		"joint_reset": joints.reset_selected()
		"joint_reset_all":
			if joints.editing: joints.restore()
		"animation_clip":
			_resume_animation_pose()
			if value == "random": animation.select_random()
			else: animation.select(StringName(str(value).trim_prefix("clip:")))
			return # The choice field redraws after closing its list.
		"animation_play":
			_resume_animation_pose()
			animation.toggle()
		"animation_reset":
			_resume_animation_pose()
			animation.reset()
		"animation_speed":
			if value is Dictionary and value.source_uri == current: animation.set_speed(float(value.value))
			return
		"animation_speed_reset": animation.set_speed(ModelAnimation.DEFAULT_SPEED)
		"animation_preview", "animation_seek":
			if animation.player and value is Dictionary and value.source_uri == current:
				_resume_animation_pose()
				animation.seek(float(value.value), operation == "animation_seek")
				bar.update_animation_clock(animation.position())
			return
		"save_splat":
			_export_photo()
		"keep":
			if not current.is_empty() and not is_instance_valid(_photo_raster) and library.keep(current):
				if decor and entry.has("gaussian"): decor.photograph(entry)
		"exit":
			close()
			return
	_refresh()

func _resume_animation_pose() -> void:
	joints.resume_animation()
	_pose_name = ""

func _row_of(card: Dictionary) -> Dictionary:
	if card.has("id"): return {"id": str(card.id), "title": str(card.get("title", ""))}
	var row := {"uri": str(card.get("uri", "")), "title": str(card.get("file", card.get("title", ""))), "bytes": int(card.get("bytes", -1))}
	for key in ["location", "model_id"]:
		if card.has(key): row[key] = card[key]
	return row

func _apply_display() -> void:
	var entry := item()
	if entry.is_empty(): return
	for part in (entry.node as Node).find_children("*", "MeshInstance3D", true, false):
		var clay: Material = _clay if part.layers & Props.LAYER else _studio_clay
		(part as MeshInstance3D).material_override = clay if display == "clay" else null

func close() -> void:
	if not active: return
	_photo_raster = null
	_photo_cpu_core = null
	active = false
	_edit_drag.clear()
	props.controller_grips_only = false
	animation.bind(null)
	joints.bind(null)
	props.drop_all()
	props.clear()
	props.active = false
	Surface.set_lamp_turn(0.0)
	props.visible = false
	space.visible = false
	bar.dismiss()
	_opening = {}
	_waiting = {}
	_loading = false
	_gaussian_token += 1
	_gaussian_request.clear()
	_spins.clear()
	current = ""
	scale_mode = ""
	_slide.clear()
	_before_hand.clear()
	turntable = false
	locked = false
	_floor_seen = null
	closed.emit(origin)

## B: the shelf closes first, then the menu, then the viewer.
func back() -> void:
	if bar.visible and bar.back(): return
	if joints.editing:
		command("joint_done", null)
		return
	if bar.visible:
		bar.dismiss()
		return
	close()

func toggle_menu() -> void:
	if bar.visible: bar.dismiss()
	else:
		bar.view = "joints" if joints.editing else "bar"
		bar.visible = true
		bar.refresh()

## A press in empty space: the start of a turn of the model, or a tap that shows or hides the menu.
func press_space(hand: String, bare: bool = false) -> bool:
	if not active: return false
	var entry := item()
	var ray: Variant = ray_provider.call(hand) if ray_provider.is_valid() else null
	if joints.editing:
		if not ray is Array or entry.is_empty() or editing_drag() or props.holding() or bar.has_pointer_capture(): return true
		joints.update_view(_head().origin)
		var joint := joints.hit(ray[0], ray[1])
		if joint < 0 and not bare: return true
		if joints.select(joint):
			bar.reset_animation_input()
			if not bar.visible: toggle_menu()
			else: _refresh()
		if joint < 0 and locked: return true
		var node := entry.node as Node3D
		var from: Vector3 = ray[0]
		var start: Vector3 = (ray[1] as Vector3).normalized()
		if not from.is_finite() or not start.is_finite() or start.is_zero_approx(): return true
		var pivot := joints.point_at(joint) if joint >= 0 else node.global_position
		_edit_drag = {"hand": hand, "joint": joint, "from": from, "start": start, "last": start,
			"depth": maxf(0.15, from.distance_to(pivot)), "basis": node.global_basis,
			"frame": joints.drag_frame() if joint >= 0 else {}, "moved": false}
		return true
	if not ray is Array: return false
	if bare and _take_both(hand, entry): return true
	_spins[hand] = {"start": (ray[1] as Vector3).normalized(), "basis": (entry.node as Node3D).global_basis if not entry.is_empty() else Basis.IDENTITY,
		"bare": bare, "moved": false}
	return true

## A second bare hand pinching while the first still does: the two move and resize the model. One
## standing on the floor stays on it as it grows.
func _take_both(hand: String, entry: Dictionary) -> bool:
	var other: String = Props.HANDS[1 - Props.HANDS.find(hand)]
	var first: Dictionary = _spins.get(other, {})
	if entry.is_empty() or not first.get("bare", false) or first.has("spent"): return false
	var node: Node3D = entry.node
	var pivot := node.global_position
	var base := _base(entry)
	if entry.has("zoom_anchor"): pivot = node.to_global(entry.zoom_anchor)
	elif absf(base - floor_y()) < 0.02: pivot.y = base
	if not props.take_both(entry, pivot): return false
	for side in [hand, other]: _spins[side] = {"spent": true, "both": true, "moved": true}
	return true

## The press ends: true when it was a tap (the ray did not swing).
func release_space(hand: String) -> bool:
	if editing_drag(hand):
		_edit_drag.clear()
		return false
	if not _spins.has(hand): return false
	var spin: Dictionary = _spins[hand]
	_spins.erase(hand)
	if spin.has("both"): props.release(hand)
	return not spin.moved

func spinning(hand: String) -> bool:
	return _spins.has(hand)

func cancel_space(hand: String) -> void:
	if _spins.get(hand, {}).has("both"): props.release(hand)
	_spins.erase(hand)
	if editing_drag(hand): _edit_drag.clear()
	if joints.editing and props.held_by(hand): props.release(hand)

func editing_drag(hand: String = "") -> bool:
	return not _edit_drag.is_empty() and (hand.is_empty() or _edit_drag.hand == hand)

func joint_pointer(ray: Array, hand: String = "") -> Variant:
	if not hand.is_empty() and editing_drag(hand):
		return (ray[0] as Vector3) + (ray[1] as Vector3).normalized() * float(_edit_drag.depth)
	var joint := joints.hit(ray[0], ray[1])
	return joints.point_at(joint) if joint >= 0 else null

## Swinging the ray or moving its origin sideways at constant aim both pull the near face around.
## Measure from the press at the chosen depth so repeated samples never accumulate rotation.
func _update_edit_drag(node: Node3D) -> void:
	if _edit_drag.is_empty(): return
	var drag := _edit_drag
	var ray: Variant = ray_provider.call(drag.hand) if ray_provider.is_valid() else null
	if not ray is Array or (drag.joint >= 0 and drag.joint != joints.selected):
		_edit_drag.clear()
		return
	var direction: Vector3 = (ray[1] as Vector3).normalized()
	if not direction.is_finite() or direction.is_zero_approx() or not (ray[0] as Vector3).is_finite():
		_edit_drag.clear()
		return
	var now := ((ray[0] as Vector3) - (drag.from as Vector3) + direction * float(drag.depth)).normalized()
	if now.is_zero_approx() or now.is_equal_approx(drag.last): return
	var start: Vector3 = drag.start
	var swing := now.angle_to(start)
	var whole: bool = drag.joint < 0
	if not drag.moved and swing < (HAND_SPIN_MOVED if whole else EDIT_DRAG_THRESHOLD): return
	drag.moved = true
	drag.last = now
	var axis := now.cross(start)
	if axis.is_zero_approx() and now.dot(start) < 0.0: return
	var turn := Basis.IDENTITY if axis.is_zero_approx() else Basis(axis.normalized(), maxf(0.0, swing - HAND_SPIN_MOVED) * HAND_SPIN_GAIN if whole else swing * SPIN_GAIN)
	if drag.joint >= 0:
		joints.drag_rotate(drag.frame, turn)
		if bar.visible: bar.update_joint_angles(joints.selected_angles())
	else:
		node.global_basis = turn * (drag.basis as Basis)

func _spin() -> void:
	var entry := item()
	for hand in _spins:
		var spin: Dictionary = _spins[hand]
		if spin.has("spent"): continue
		# Taken in the middle of a turn: what is left of the press must not swing it back.
		if props.holding():
			spin.merge({"spent": true, "moved": true}, true)
			continue
		var ray: Variant = ray_provider.call(hand) if ray_provider.is_valid() else null
		if not ray is Array or entry.is_empty(): continue
		var start: Vector3 = spin.start
		var now: Vector3 = (ray[1] as Vector3).normalized()
		var swing := Vector2(start.x, start.z).angle_to(Vector2(now.x, now.z))
		var starts := HAND_SPIN_MOVED if spin.bare else SPIN_MOVED
		if not spin.moved and absf(swing) > starts:
			spin.moved = true
			# Turning starts from here, so passing the threshold is not a jump.
			spin["from"] = signf(swing) * starts
		if spin.moved and not locked:
			(entry.node as Node3D).global_basis = Basis(Vector3.UP, -(swing - float(spin.from)) * (HAND_SPIN_GAIN if spin.bare else SPIN_GAIN)) * (spin.basis as Basis)
		return

## Sticks with nothing held and the menu closed: sideways turns the model, forward and back moves it
## nearer or further. False when they are not the viewer's.
func sticks(left: Vector2, right: Vector2, delta: float) -> bool:
	var entry := item()
	if not active or entry.is_empty() or props.holding() or bar.visible: return false
	if joints.editing or locked: return true
	var stick := left if left.length() > right.length() else right
	if stick.length() < 0.3: return true
	var node: Node3D = entry.node
	if absf(stick.x) > 0.3: node.global_basis = Basis(Vector3.UP, -stick.x * STICK_SPIN * TAU * delta) * node.global_basis
	if absf(stick.y) > 0.3:
		var head := _head()
		var gap := node.global_position - head.origin
		var level := Vector2(gap.x, gap.z)
		var distance := level.length()
		if distance > 0.01:
			var wanted := clampf(distance * (1.0 + stick.y * STICK_PUSH * delta), DISTANCE_RANGE.x, DISTANCE_RANGE.y)
			var moved := level / distance * wanted
			node.global_position = Vector3(head.origin.x + moved.x, node.global_position.y, head.origin.z + moved.y)
	return true

func _process(delta: float) -> void:
	if _photo_save and not _photo_save.is_alive():
		var result: Variant = _photo_save.wait_to_finish()
		_photo_save = null
		if not _save_path.is_empty():
			_finish_private_copy(str(result))
		elif active and _save_token == _gaussian_token:
			_photo_saved = bool(result)
			status = "Download/Thru3D/Portraits" if _photo_saved else "Could not save. Try again."
		if active: _refresh()
	_poll_gaussian()
	if not active: return
	_copy()
	progress = snappedf(library.progress(), 0.01) if not _waiting.is_empty() and library.busy else -1.0
	var entry := item()
	if entry.is_empty(): return
	_spin()
	var node: Node3D = entry.node
	_update_edit_drag(node)
	if turntable and not joints.editing and not props.holding() and _spins.is_empty():
		node.global_basis = Basis(Vector3.UP, TURNTABLE_RATE * TAU * delta) * node.global_basis
	# Two hands that resized it leave no size mode chosen; the ratio says what it is now.
	var scale_now := node.global_basis.get_scale().x
	if not scale_mode.is_empty() and not is_equal_approx(scale_now, scale_for(scale_mode, float(entry.longest))):
		scale_mode = ""
		_before_hand.clear()
	# The floor moved (a recenter, the room shown or hidden): a model standing on it goes with it.
	var level := floor_y()
	if _floor_seen != null and absf(level - float(_floor_seen)) > 0.001 and not props.holding() and not entry.has("zoom_anchor"):
		if absf(_base(entry) - float(_floor_seen)) < 0.02: node.global_position.y += level - float(_floor_seen)
	_floor_seen = level
	var shown_floor: bool = app != null and app.has_method("model_viewer_floor_shown") and app.model_viewer_floor_shown()
	var eye := _head().origin
	space.show_floor(shown_floor, floor_y())
	space.measure(node, Vector3.ZERO, entry.extent, eye, {"box": box, "person": person, "floor": shown_floor}, floor_y())
	joints.update_view(eye)
	if entry.has("gaussian"): _watch_points(entry)
	if entry.has("gaussian") and Time.get_ticks_msec() >= _count_at:
		_count_at = Time.get_ticks_msec() + 750
		_shown_count = int(entry.gaussian.drawn_count())
		if OS.is_debug_build() and app != null:
			Log.record("model_viewer", {"stage": "gaussian", "drawn": _shown_count,
				"resident": entry.resident, "source": entry.splats, "scale": snappedf(scale_now, .001)})
	if bar.visible:
		if _bar_signature() != _signature: _refresh()
		else:
			bar.update_scale(scale_now)
			if entry.has("gaussian"):
				bar.update_gaussian_measurements(scale_now, _drawn_count(entry), _viewer_fps(), entry.gaussian.point_limit())
		if _tell_lowered and bar.view == "bar":
			_tell_lowered = false
			bar.tell_lowered()
		bar.update_animation_clock(animation.position())

func _watch_points(entry: Dictionary) -> void:
	if app != null and app.has_method("_input_focused") and not app._input_focused():
		splat_points.pause()
		return
	var before: int = entry.gaussian.point_limit()
	if not splat_points.lowered(Time.get_ticks_usec()): return
	Log.record("model_viewer", {"stage": "splat_lowered", "from": before, "to": entry.gaussian.point_limit(), "fps": _viewer_fps()})
	_count_at = 0
	_tell_lowered = true
	_refresh()

var _signature := ""
var _count_at := 0
var _shown_count := 0
## The floor as last drawn, to tell when it moves.
var _floor_seen: Variant = null

func _bar_signature() -> String:
	var entry := item()
	# A change of scale updates the slider and the measurements in place. Only the hand button is redrawn.
	return "%s|%s|%s|%s|%s|%s|%s|%s|%s" % [current, scale_mode == "hand", entry.is_empty(), status, progress,
		library.items.get(current, {}).get("kept", false), animation.playing(), animation.random, animation.clip]

func _refresh() -> void:
	_signature = _bar_signature()
	if bar.visible: bar.refresh()

## The shelf's rows for a tab: recently viewed, My items, the folder the viewer came from.
func _shelf_rows(tab: String) -> Array:
	match tab:
		"recent": return library.recent().filter(func(row: Dictionary) -> bool: return str(row.kind) in ["model", "gaussian"])
		"items": return library.rows().filter(func(row: Dictionary) -> bool: return str(row.kind) in ["model", "gaussian"])
		"folder": return folder
	return []

func _card(row: Dictionary) -> Dictionary:
	var card := row.duplicate()
	var id := _known(row)
	if not row.has("id"): card["file"] = str(row.get("title", ""))
	if not id.is_empty() and library.items.has(id):
		card["title"] = str(library.items[id].title)
		card["triangles"] = int(library.items[id].get("triangles", 0))
		card["kept"] = bool(library.items[id].get("kept", true))
		if decor and FileAccess.file_exists(library.thumbnail_path(id)): card["texture"] = decor.thumbnail(id)
		if row.has("id"): card["id"] = id
	else: card["title"] = str(row.get("title", "")).get_basename()
	return card

func _is_gaussian() -> bool:
	return is_instance_valid(_photo_raster) or str(library.items.get(current, {}).get("kind", "")) == "gaussian"

var _fps_start := 0
var _fps_frames := 0
var _fps_value := 0
var _fps_last := -1

# Count application frames over short windows so a drag feels responsive.
# A second snapshot during a redraw must not count another frame.
func _viewer_fps() -> int:
	var now := Time.get_ticks_usec()
	var frame := Engine.get_process_frames()
	if _fps_last != frame:
		if frame != _fps_last + 1 or now - _fps_start > 1500000 or _fps_start == 0:
			_fps_start = now
			_fps_frames = 0
			_fps_value = roundi(Engine.get_frames_per_second())
		else:
			_fps_frames += 1
			if now - _fps_start >= 350000:
				_fps_value = roundi(_fps_frames * 1000000.0 / (now - _fps_start))
				_fps_start = now
				_fps_frames = 0
		_fps_last = frame
	return _fps_value

func _drawn_count(entry: Dictionary) -> int:
	if entry.has("gaussian") and entry.gaussian.viewer_limit >= 0:
		return entry.gaussian.drawn_count()
	if _shown_count > 0 and _shown_count < int(entry.get("splats", 0)): return _shown_count
	return int(entry.get("drawn", 0)) if entry.get("sampled", false) else 0

## What the bar shows (model_viewer_bar.gd `_state`). Looking up thumbnails is only needed on the shelf.
func snapshot(include_shelf: bool = true) -> Dictionary:
	var entry := item()
	var node: Node3D = entry.get("node") if not entry.is_empty() else null
	var scale_now: float = node.global_basis.get_scale().x if node else 1.0
	var extent: Vector3 = entry.get("extent", Vector3.ZERO)
	var limits: Dictionary = props.limits(tier())
	var triangles := int(entry.get("triangles", library.items.get(current, {}).get("triangles", 0)))
	var state := {"id": current, "title": title, "size": [extent.x, extent.y, extent.z] if node else [], "scale": scale_now, "scale_mode": scale_mode,
		"triangles": triangles, "heavy": triangles > int(limits.get("smooth_triangles", limits.total_triangles)), "display": display, "turntable": turntable,
		"person": person, "box": box, "locked": locked, "kept": bool(library.items.get(current, {}).get("kept", false)), "status": status, "progress": progress,
		"has_previous": source.size() > 1, "has_next": source.size() > 1}
	state["gaussian"] = _is_gaussian()
	if entry.has("gaussian"):
		state["gaussian_limit"] = entry.gaussian.viewer_limit
		state["minimum"] = entry.gaussian.viewer_minimum
		state["default_limit"] = entry.gaussian.default_point_limit()
		state["available"] = int(entry.resident)
		state["point_limit"] = entry.gaussian.point_limit()
		state["fps"] = _viewer_fps()
	state["generated"] = is_instance_valid(_photo_raster)
	state["gaussian_ready"] = decor != null and not entry.is_empty() and _photo_save == null
	state["can_export_photo"] = _can_export_photo()
	state["photo_saved"] = _photo_saved
	state["photo_saving"] = _photo_save != null
	if node:
		state["scale_range"] = scale_range(float(entry.longest))
		state["scale_reset"] = _reset_scale(entry)
	state["splats"] = int(entry.get("splats", 0))
	state["drawn"] = _drawn_count(entry)
	state["animation"] = animation.snapshot()
	state["joints"] = joints.snapshot()
	state["pose_names"] = library.items.get(current, {}).get("poses", {}).keys()
	state["pose_name"] = _pose_name
	if include_shelf:
		state["shelf"] = {"recent": _shelf_rows("recent").map(_card), "items": _shelf_rows("items").map(_card), "folder": folder.map(_card)}
	return state
