extends Node
## First entry into a 3D scene compiles its shaders in the frame the scene is first drawn. The GL
## compatibility renderer compiles synchronously, so the whole app stops until every material is
## built: entering the beach froze PICO 4 for about 10 s with no feedback (2026-12-05), and every
## scene on every headset pays the same on its first entry after an install or update.
##
## A covered scene stays out of every camera and shadow pass until it is visible. Then a veil in
## the eye buffer (the runtime keeps showing it, steady in the room, while the app stalls) covers
## the view while the scene's materials are drawn a few groups per frame, each group with culling
## widened so nothing out of view is left for later. It says nothing: viewers found the words about
## shaders worse than a moment of black (2027-01-02). A long one gets a ring, and at launch the logo
## stays in front of it (startup_logo.gd). Most scenes reuse a build/GPU signature.
## Scenes with dynamic materials can request a fresh draw on each new scene instance.

const BusyRing := preload("res://scripts/ui_busy_ring.gd")
const LaunchProgress := preload("res://scripts/launch_progress.gd")
const SECTION := "shader_warm"
## Each step's frame is timed; a step without compiles costs one ordinary frame, so the batch grows
## while steps stay cheap and falls back to one group after a compile.
const QUICK_MS := 40.0
const SLOW_MS := 120.0
const MAX_BATCH := 64
const WIDE_MARGIN := 16384.0
const FADE_SECONDS := .18
## A scene that still stops the picture once it is ready has something the warm-up missed: its log says so.
const AFTER_MS := 4000
const AFTER_SLOW_MS := 150
## The veil sits inside every scene: drawn last, without depth, over all eye-buffer content.
const VEIL_RADIUS := 1.2
const VEIL_PRIORITY := 126
## A veil that is soon gone stays plain black.
const RING_AFTER_MS := 1000
const RING_COLOR := Color(1, 1, 1, .85)

static var instance = null

var settings: ConfigFile
var settings_path := ""
var camera: Node3D
## Debug A/B: steps stay one group each so every group's compile time is measured on its own.
var probe := false

## Returns a node with the player's own first-use materials. They compile behind the veil of the first scene that needs
## one, so the first 2D to 3D or AI passthrough does not stop the picture. A headset without such a scene is left alone.
var playback_samples := Callable()
const PLAYBACK_KEY := "playback"
const ROOM_SHARE := 0.7

var _sessions: Array[Dictionary] = []
var _step: Dictionary = {}
var _veil: MeshInstance3D
var _veil_material: StandardMaterial3D
var _ring: MeshInstance3D
var _ring_shown := false
var _covered_ms := 0
## The startup logo is in front, with a ring of its own. The view stays black from its first frame until it
## leaves, so nobody sees the room being put together.
var behind_logo := false:
	set(value):
		if behind_logo == value: return
		behind_logo = value
		if value: _fade(1.0, FADE_SECONDS)
		set_process(true)
var _alpha := 0.0
var _after := {}
var _primed := 0

## always_draw also primes one-shot child render targets such as the beach's two shadow maps.
static func cover(root: Node3D, key: String, always_draw := false) -> void:
	if instance != null and is_instance_valid(root): instance._cover(root, key, always_draw)

## True while root's own warm-up still holds some of its geometry back.
static func covering(root: Node3D) -> bool:
	return instance != null and instance._session_of(root) >= 0

func setup(view_camera: Node3D, config: ConfigFile, path: String) -> void:
	camera = view_camera; settings = config; settings_path = path
	_forget_stale()
	_build_veil()

## Scenes warmed by an older build or GPU driver warm again; their records are dropped.
func _forget_stale() -> void:
	if settings == null or not settings.has_section(SECTION): return
	var current := signature()
	for key in settings.get_section_keys(SECTION):
		if str(settings.get_value(SECTION, key, "")) != current: settings.erase_section_key(SECTION, key)

func _enter_tree() -> void:
	instance = self
	get_tree().node_added.connect(_on_node_added)

func _exit_tree() -> void:
	if instance == self: instance = null
	if get_tree().node_added.is_connected(_on_node_added): get_tree().node_added.disconnect(_on_node_added)
	for session in _sessions: _release(session, true)
	_sessions.clear()

## What the engine's shader cache depends on: a new build or GPU driver may compile everything again.
static func signature() -> String:
	return LaunchProgress.build()

func warmed(key: String) -> bool:
	return settings != null and str(settings.get_value(SECTION, key, "")) == signature()

## Frames are being spent on compiles: the veil is up or a step is drawing.
func busy() -> bool:
	return not _step.is_empty() or _alpha > 0.0

## A scene on show still has shaders to compile.
func pending() -> bool:
	return not _step.is_empty() or _changing_hall or not _visible_session().is_empty()

## How much of the scene on show is compiled, 0 to 1; -1 while none is.
func progress() -> float:
	var session := _visible_session()
	if session.is_empty(): return -1.0
	var part := float(session.done) / maxi(1, session.order.size())
	# The player's own materials follow behind the same veil, few but slow ones.
	if session.key == PLAYBACK_KEY: return lerpf(ROOM_SHARE, 1.0, part)
	return part * (ROOM_SHARE if _playback_due() else 1.0)

func forget_all() -> void:
	if settings != null and settings.has_section(SECTION):
		settings.erase_section(SECTION)
		if not settings_path.is_empty(): settings.save(settings_path)

func _cover(root: Node3D, key: String, always_draw := false) -> void:
	if not always_draw and warmed(key): return
	var index := _session_of(root)
	var session: Dictionary
	if index >= 0:
		session = _sessions[index]
	else:
		session = {"root": root, "key": key, "groups": {}, "order": [], "done": 0, "batch": 1, "saved": {}, "always_draw":always_draw,
			"times": [], "started_us": 0, "elapsed_us": 0, "unseen": [],
			# Off-screen pictures the scene draws itself (the attic's book pages): it is asked each step.
			"extra": root.has_method("shader_warm_step")}
		_sessions.append(session)
	for node in root.find_children("*", "GeometryInstance3D", true, false):
		_hold(session, node)
	_hold(session, root)
	set_process(true)

func _session_of(root: Node) -> int:
	for i in _sessions.size():
		if _sessions[i].root == root: return i
	return -1

## Geometry added under a covered scene while it warms (props, skins, plants) is held as well.
func _on_node_added(node: Node) -> void:
	if _sessions.is_empty() or not node is GeometryInstance3D: return
	for session in _sessions:
		if is_instance_valid(session.root) and session.root.is_ancestor_of(node):
			_hold(session, node); return

func _hold(session: Dictionary, node: Node) -> void:
	var item := node as GeometryInstance3D
	if item == null or session.saved.has(item): return
	session.saved[item] = {"layers": item.layers, "shadow": item.cast_shadow, "margin": item.extra_cull_margin,
		"range_begin": item.visibility_range_begin, "range_end": item.visibility_range_end, "visible": item.visible}
	item.layers = 0
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var group := _group_key(item)
	if not session.groups.has(group):
		session.groups[group] = []
		session.order.append(group)
	session.groups[group].append(item)

## Instances sharing their materials compile together: one group per distinct material set.
static func _group_key(item: GeometryInstance3D) -> String:
	var parts := PackedStringArray()
	for material in _materials(item):
		if material is ShaderMaterial and material.shader:
			parts.append("s%d" % material.shader.get_instance_id())
		elif material: parts.append("m%d" % material.get_instance_id())
	if parts.is_empty(): parts.append(item.get_class())
	parts.sort()
	return ",".join(parts)

static func _materials(item: GeometryInstance3D) -> Array[Material]:
	var found: Array[Material] = []
	if item.material_override: found.append(item.material_override)
	if item.material_overlay: found.append(item.material_overlay)
	var mesh: Mesh = null
	var single := item as MeshInstance3D
	var multi := item as MultiMeshInstance3D
	if single: mesh = single.mesh
	elif multi and multi.multimesh: mesh = multi.multimesh.mesh
	if mesh != null and item.material_override == null:
		for surface in mesh.get_surface_count():
			var material: Material = single.get_surface_override_material(surface) if single else null
			if material == null: material = mesh.surface_get_material(surface)
			if material: found.append(material)
	return found

## Hold the existing veil across an auditorium swap, including the interval
## when the previous room is freed and the next one is still on disk.
var _changing_hall := false

func changing_hall(value: bool) -> void:
	if _changing_hall == value: return
	_changing_hall = value
	if value: _fade(1.0, FADE_SECONDS)
	set_process(true)

func _process(delta: float) -> void:
	if not _after.is_empty(): _watch_after()
	if _primed > 0:
		_primed -= 1
		if _primed == 0 and _alpha <= 0.0: _veil.visible = false
	_show_ring()
	if not _step.is_empty(): _finish_step()
	var session: Dictionary = _visible_session()
	if not session.is_empty() and session.order.is_empty() and not session.extra:
		_complete(session)
		return
	if session.is_empty():
		if _changing_hall or behind_logo: return
		_fade(0.0, minf(delta, .05)) # a long frame, such as the first library, does not swallow the fade
		if _sessions.is_empty() and _alpha <= 0.0 and _primed == 0 and _after.is_empty(): set_process(false)
		return
	if _alpha < 1.0:
		_fade(1.0, delta)
		return
	if session.done >= session.order.size() and not session.extra:
		_complete(session)
		return
	_begin_step(session)

func _visible_session() -> Dictionary:
	for i in range(_sessions.size() - 1, -1, -1):
		var session: Dictionary = _sessions[i]
		if not is_instance_valid(session.root):
			_sessions.remove_at(i)
			continue
		if session.root.is_visible_in_tree(): return session
	return {}

func _begin_step(session: Dictionary) -> void:
	if session.started_us == 0: session.started_us = Time.get_ticks_usec()
	var count: int = mini(1 if probe else int(session.batch), session.order.size() - int(session.done))
	var groups: Array = session.order.slice(session.done, session.done + count)
	var items: Array = []
	var parents: Array = []
	var multis: Dictionary = {}
	for group in groups:
		for item in session.groups[group]:
			if not is_instance_valid(item): continue
			_release_item(session, item, true)
			items.append(item)
			# Parts kept under a hidden parent (night lights, fireworks, closed props) are shown with
			# it for this frame, or their shaders would compile the first time the user sees them.
			var parent := item.get_parent() as Node3D
			while parent != null and parent != session.root and session.root.is_ancestor_of(parent):
				if not parent.visible:
					parent.visible = true; parents.append(parent)
				parent = parent.get_parent() as Node3D
			var multi := item as MultiMeshInstance3D
			if multi and multi.multimesh and multi.multimesh.visible_instance_count == 0 and multi.multimesh.instance_count > 0:
				# One instance compiles the same instanced shader as the whole pool.
				# Idle spell pools can reserve hundreds of overlapping sprites.
				multis[multi.multimesh] = 0
				multi.multimesh.visible_instance_count = 1
			if session.always_draw:
				var view := item.get_viewport() as SubViewport
				if view and session.root.is_ancestor_of(view) and view.render_target_update_mode==SubViewport.UPDATE_DISABLED:
					view.render_target_update_mode=SubViewport.UPDATE_ONCE
			if not item.is_visible_in_tree() or _empty(item):
				if session.unseen.size() < 16: session.unseen.append(str(item.name))
	session.done += count
	var offscreen := false
	if session.extra:
		session.extra = bool(session.root.call("shader_warm_step"))
		offscreen = session.extra
	_step = {"offscreen": offscreen, "session": session, "groups": groups, "items": items, "parents": parents, "multis": multis, "start_us": Time.get_ticks_usec()}

## The step's frame has been drawn (with its compiles): put culling back and size the next step.
func _finish_step() -> void:
	var session: Dictionary = _step.session
	var ms := (Time.get_ticks_usec() - int(_step.start_us)) / 1000.0
	for item in _step.items:
		if is_instance_valid(item) and session.saved.has(item): _restore_culling(item, session.saved[item])
		session.saved.erase(item)
	for parent in _step.parents:
		if is_instance_valid(parent) and parent.visible: parent.visible = false
	for multimesh in _step.multis:
		if is_instance_valid(multimesh) and multimesh.visible_instance_count == 1:
			multimesh.visible_instance_count = _step.multis[multimesh]
	if ms >= SLOW_MS: session.batch = 1
	elif ms <= QUICK_MS: session.batch = mini(MAX_BATCH, int(session.batch) * 2)
	var names := _names(_step.items)
	if _step.offscreen: names = "offscreen" if names.is_empty() else names + ",offscreen"
	session.times.append({"groups": _step.groups.size(), "ms": snappedf(ms, .1), "names": names})
	_step = {}

func _complete(session: Dictionary) -> void:
	# Geometry that joined an already warmed group is still held back.
	_release(session, true)
	var total := (Time.get_ticks_usec() - int(session.started_us)) / 1000.0
	if settings != null:
		settings.set_value(SECTION, session.key, signature())
		if not settings_path.is_empty(): settings.save(settings_path)
	var slow: Array = session.times.duplicate()
	slow.sort_custom(func(a, b): return a.ms > b.ms)
	DiagnosticLog.record("shader_warm", {"key": session.key, "ms": snappedf(total, 1.0), "groups": session.order.size(),
		"steps": session.times.size(), "probe": probe, "slowest": slow.slice(0, 16), "unseen": session.unseen})
	_sessions.erase(session)
	# The player's materials follow a room behind the same veil: what comes after them is still that room's.
	var shown: String = _after.key if session.key == PLAYBACK_KEY and not _after.is_empty() else session.key
	_after = {"key": shown, "from": Time.get_ticks_msec(), "last": Time.get_ticks_msec(), "slow": []}
	if session.key == PLAYBACK_KEY: session.root.queue_free()
	elif _playback_due(): _cover_playback()

## Long frames in the first seconds of a finished scene: when each ended and how long it took.
func _watch_after() -> void:
	var now := Time.get_ticks_msec()
	var ms := now - int(_after.last)
	_after.last = now
	if ms >= AFTER_SLOW_MS and _step.is_empty() and _after.slow.size() < 16: _after.slow.append([now - int(_after.from), ms])
	if now - int(_after.from) < AFTER_MS: return
	if not _after.slow.is_empty(): DiagnosticLog.record("shader_warm_after", {"key": _after.key, "slow": _after.slow})
	_after = {}

func _playback_due() -> bool:
	return playback_samples.is_valid() and camera != null and not warmed(PLAYBACK_KEY)

## The scene's veil stays up: the samples are the next visible session, a metre ahead and inside the veil.
func _cover_playback() -> void:
	for session in _sessions:
		if session.key == PLAYBACK_KEY: return
	var samples: Node3D = playback_samples.call()
	samples.position = Vector3(0, 0, -1.0)
	camera.add_child(samples)
	_cover(samples, PLAYBACK_KEY)

## A scene that went away or was freed mid-warm gives its geometry back as it was.
func _release(session: Dictionary, restore_all: bool) -> void:
	for item in session.saved.keys():
		if is_instance_valid(item): _release_item(session, item, false)
	if restore_all: session.saved.clear()

func _release_item(session: Dictionary, item: GeometryInstance3D, widen: bool) -> void:
	var saved: Dictionary = session.saved.get(item, {})
	if saved.is_empty(): return
	# Bits added while held (a thumbnail camera's layer) stay; the held ones come back.
	if item.layers & saved.layers == 0: item.layers |= saved.layers
	if item.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF: item.cast_shadow = saved.shadow
	if widen:
		item.extra_cull_margin = WIDE_MARGIN
		item.visibility_range_begin = 0.0; item.visibility_range_end = 0.0
		# Hidden parts (lights off, closed props) compile now too, behind the veil.
		if not item.visible: item.visible = true; saved["shown"] = true

static func _restore_culling(item: GeometryInstance3D, saved: Dictionary) -> void:
	if is_equal_approx(item.extra_cull_margin, WIDE_MARGIN): item.extra_cull_margin = saved.margin
	if item.visibility_range_begin == 0.0 and item.visibility_range_end == 0.0:
		item.visibility_range_begin = saved.range_begin; item.visibility_range_end = saved.range_end
	if saved.get("shown", false) and item.visible: item.visible = false

## Nothing to draw, so nothing compiles: such geometry still pays on first use.
static func _empty(item: GeometryInstance3D) -> bool:
	var single := item as MeshInstance3D
	if single: return single.mesh == null or single.mesh.get_surface_count() == 0
	var multi := item as MultiMeshInstance3D
	if multi: return multi.multimesh == null or multi.multimesh.mesh == null or multi.multimesh.instance_count == 0
	return false

static func _names(items: Array) -> String:
	var names := PackedStringArray()
	for item in items:
		if names.size() >= 3: names.append("…"); break
		if is_instance_valid(item): names.append(str(item.name))
	return ",".join(names)

# --- veil ---

func _build_veil() -> void:
	if camera == null: return
	_veil = MeshInstance3D.new()
	_veil.name = "ShaderWarmVeil"
	var sphere := SphereMesh.new()
	sphere.radius = VEIL_RADIUS; sphere.height = VEIL_RADIUS * 2.0; sphere.radial_segments = 24; sphere.rings = 12
	_veil.mesh = sphere
	_veil_material = StandardMaterial3D.new()
	_veil_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_veil_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_veil_material.no_depth_test = true
	_veil_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_veil_material.render_priority = VEIL_PRIORITY
	_veil_material.albedo_color = Color(0, 0, 0, 0)
	_veil.material_override = _veil_material
	_veil.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_veil.extra_cull_margin = WIDE_MARGIN
	_ring = BusyRing.create(_veil, .06, Color(RING_COLOR, 0.0), true)
	_ring.name = "ShaderWarmRing"
	_ring.position = Vector3(0, 0, -VEIL_RADIUS * .8)
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.show()
	camera.add_child(_veil)
	# Drawn invisibly for the first frames so the veil's own shaders are ready before they are needed.
	_veil.visible = true
	_primed = 3
	set_process(true)

func _fade(target: float, delta: float) -> void:
	if _veil == null:
		_alpha = target
		return
	_alpha = move_toward(_alpha, target, delta / FADE_SECONDS)
	_veil.visible = _alpha > 0.0 or _primed > 0
	_veil_material.albedo_color.a = _alpha

func _show_ring() -> void:
	if _ring == null: return
	if _alpha < 1.0: _covered_ms = 0
	elif _covered_ms == 0: _covered_ms = Time.get_ticks_msec()
	var shown := _covered_ms > 0 and not behind_logo and Time.get_ticks_msec() - _covered_ms >= RING_AFTER_MS
	if shown == _ring_shown: return
	_ring_shown = shown
	(_ring.material_override as ShaderMaterial).set_shader_parameter("tint", RING_COLOR if shown else Color(RING_COLOR, 0.0))
