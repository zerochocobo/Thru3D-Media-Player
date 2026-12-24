extends Node
## Debug-only bench hook (operation "scene_import"): shows a user scene file in place of the
## background so import time and frame cost can be measured on a headset. Nothing here is
## reachable from the menus. It never selects a background itself (selecting one makes the
## built-in scenes save their state): the bench sets a plain background before launching.
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Unity := preload("res://scripts/scene_import/scene_import_unity.gd")
const Platform := preload("res://scripts/scene_import/scene_import_platform.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
var _host: Node
var _root: Node3D
var _busy := false

func run(host: Node, command: Dictionary) -> void:
	_host = host
	var label := str(command.get("label", "scene")).validate_filename()
	match str(command.get("action", "load")):
		"clear":
			_clear()
			_report(label, {"cleared": true})
		"cycle":
			if not _busy: _cycle(label, command)
		"library":
			_library(label, command)
		"gallery":
			_gallery(label, command)
		"prop":
			_prop(label, command)
		"gaussian_prop":
			if not _busy: _gaussian_prop(label, command)
		"gaussian_bench":
			if not _busy and OS.is_debug_build() and OS.has_feature("gaussian_bench"):
				_gaussian_bench(label, command)
		"look":
			if _root: Unity.set_look(_root, float(command.get("exposure", 1.0)), float(command.get("bake", 1.0)))
			_report(label, {"look": _root != null})
		_:
			if _busy: return
			_busy = true
			Platform.configure()
			var tier := str(command.get("tier", Budget.LOW if host.get("low_end_gpu") else Budget.HIGH))
			var loader := Loader.new()
			var started := Time.get_ticks_msec()
			loader.finished.connect(func(result: Dictionary) -> void: _loaded(result, label, tier, started))
			loader.start(str(command.get("path", "")), tier, {"use_cache": command.get("cache", true) == true})

## Drives the viewer-facing scene library the way the menu does: step = add | use | off | remove | state.
func _library(label: String, command: Dictionary) -> void:
	var scenes: Node = _host.get("scene_import")
	if scenes == null:
		_report(label, {"error": "scene library is off"})
		return
	var wanted := str(command.get("title", ""))
	var id := ""
	for row in scenes.library.rows():
		if str(row.title) == wanted: id = str(row.id)
	match str(command.get("step", "state")):
		"add": scenes.add(str(command.get("uri", "")), str(command.get("name", "")))
		"use": scenes.activate(id)
		"off": scenes.deactivate()
		"light":
			while not is_equal_approx(scenes.screen_light, float(command.get("level", 0.7))): scenes.cycle_screen_light()
		"remove": scenes.remove([id])
		"pin": scenes.set_screen_pinned(bool(command.get("on", true)))
		"size": scenes.set_size(float(command.get("value", 1.0)))
		# Stands in for a teleport: the scene moves under the viewer by `offset`.
		"shift":
			var offset: Variant = command.get("offset")
			if scenes._root and offset is Array and offset.size() == 3: scenes._root.global_position += Vector3(offset[0], offset[1], offset[2])
	# Let a copy or a load finish before reporting, within a bound.
	var deadline := Time.get_ticks_msec() + int(command.get("wait_ms", 120000))
	await get_tree().process_frame
	while (scenes.library.busy or not str(scenes.pending_id).is_empty()) and Time.get_ticks_msec() < deadline: await get_tree().process_frame
	for frame in 5: await get_tree().process_frame
	var state: Dictionary = scenes.snapshot()
	state["memory"] = _memory()
	state["background"] = str(_host.background.choice)
	state["natives"] = {"unity": not Unity.unpacker.is_null(), "etc2": not Loader.texture_encoder.is_null()}
	var video: Node = _host.get("video")
	if video:
		var screen: Transform3D = video.global_transform * video.flat_pose
		var scene: Transform3D = scenes._root.global_transform if scenes._root else Transform3D.IDENTITY
		state["screen"] = {"world": [screen.origin.x, screen.origin.y, screen.origin.z], "size": [video._flat.size.x, video._flat.size.y],
			"in_scene": var_to_str((scene.affine_inverse() * screen).origin), "pinned_now": scenes.screen_pinned()}
	_report(label, state)

## Drives the scene gallery the way its page does: step = get | cancel | state, for one `slug`.
## Reports that scene's card once the download has settled (or the wait runs out), and how long it took.
func _gallery(label: String, command: Dictionary) -> void:
	var scenes: Node = _host.get("scene_import")
	if scenes == null or scenes.get("gallery") == null:
		_report(label, {"error": "scene gallery is off"})
		return
	var slug := str(command.get("slug", ""))
	var started := Time.get_ticks_msec()
	match str(command.get("step", "state")):
		"get": scenes.gallery_get(slug)
		"cancel": scenes.gallery_cancel(slug)
	var deadline := started + int(command.get("wait_ms", 300000))
	await get_tree().process_frame
	while str(scenes.gallery.states.get(slug, {}).get("state", "")) in ["queued", "loading", "ready"] and Time.get_ticks_msec() < deadline: await get_tree().process_frame
	while (scenes.library.busy or not str(scenes.pending_id).is_empty()) and Time.get_ticks_msec() < deadline: await get_tree().process_frame
	for frame in 5: await get_tree().process_frame
	var card := {}
	for row in scenes.gallery.snapshot(scenes.library.origins()):
		if str(row.slug) == slug: card = row
	var entry: Dictionary = scenes.library.entries.get(str(card.get("id", "")), {})
	_report(label, {"card": card, "seconds": (Time.get_ticks_msec() - started) / 1000.0, "active": scenes.active_id, "scene_error": scenes.error,
		"entry": entry.get("entry"), "backdrop": entry.get("backdrop", ""), "title": entry.get("title", ""), "thumb": FileAccess.file_exists(scenes.library.thumbnail_path(str(card.get("id", ""))))})

## Things put in a scene, driven the way the menu and the hands drive them. step =
##   add (uri, name: copy a file in and put it out) | put (title) | mode (on) | take (which) |
##   remove (title) | enter (title) | menu (on: the scene menu's decorating page) |
##   raw (path, count, tier: copies straight from a file, unsaved, for load benches) | clear |
##   size (metres) | limits (any of the budget's numbers, for benches past the budget) |
##   pose (left, right: [x, y, z] in the head's space or null; ray: bool) to stand in for the
##   controllers, or pose with neither to give them back | press, release (hand) |
##   stick (left, right: [x, y], seconds) | state.
func _prop(label: String, command: Dictionary) -> void:
	var decor: Node = _host.get("scene_decor")
	if decor == null:
		_report(label, {"error": "decorating is off"})
		return
	var props: Node3D = decor.props
	var wanted := str(command.get("title", ""))
	var id := ""
	for row in decor.library.rows():
		if str(row.title) == wanted: id = str(row.id)
	var started := Time.get_ticks_msec()
	var head: Transform3D = (_host.xr_camera as Node3D).global_transform
	match str(command.get("step", "state")):
		"add": decor.add_files([{"uri": str(command.get("uri", "")), "title": str(command.get("name", "")), "bytes": int(command.get("bytes", -1))}])
		"put": decor.put(id)
		"mode": decor.set_decorating(bool(command.get("on", true)))
		"take": decor.take_back(str(command.get("which", "selected")))
		"remove": decor.remove([id])
		"enter": decor.enter(id)
		"menu":
			if bool(command.get("on", true)) != bool(_host.scenery_menu.visible): _host.scenery.open()
			if _host.scenery_menu.visible: _host.scenery_menu.show_decor()
		"raw":
			Platform.configure()
			decor.set_decorating(true)
			var tier := str(command.get("tier", decor.tier()))
			for copy in clampi(int(command.get("count", 1)), 1, 32):
				props.add(str(command.get("path", "")), tier, head)
				while props.busy: await get_tree().process_frame
				if not str(props.error).is_empty(): break
				# Copies stand in rows of four, so each can be seen and taken.
				(props.items[-1].node as Node3D).global_position += head.basis.x * 0.5 * (copy % 4 - 1.5) + Vector3.UP * 0.5 * (copy / 4) - head.basis.z * 0.4
		"clear": props.clear()
		"size":
			for item in props.items: props.resize(item, float(command.get("metres", Props.ARRIVAL_SIZE)))
		"limits":
			var limits: Dictionary = (Props.LIMITS[decor.tier()] as Dictionary).duplicate()
			for key in limits:
				if command.has(key): limits[key] = int(command[key])
			props.limit_override = limits
		"pose":
			var hands := {}
			for side in ["left", "right"]:
				var at: Variant = command.get(side)
				if at is Array and at.size() == 3: hands[side + "_hand"] = head * Transform3D(Basis.IDENTITY, Vector3(at[0], at[1], at[2]))
			var rays: bool = command.get("ray", false)
			props.pose_source = (func(hand: String) -> Variant: return hands.get(hand)) if not hands.is_empty() else Callable()
			props.ray_source = (func(hand: String) -> Variant:
				var pose: Variant = hands.get(hand)
				return [pose.origin, -pose.basis.z] if rays and pose is Transform3D else null) if not hands.is_empty() else Callable()
		"press": command["pressed"] = _host._decor_grip(str(command.get("hand", "right_hand")))
		"release": command["released"] = props.release(str(command.get("hand", "right_hand")))
		"switch": command["switched"] = decor.switch_sticks()
		"stick":
			var left: Variant = command.get("left", [0, 0])
			var right: Variant = command.get("right", [0, 0])
			var until := Time.get_ticks_msec() + int(float(command.get("seconds", 0.5)) * 1000.0)
			while Time.get_ticks_msec() < until:
				props.sticks(Vector2(left[0], left[1]), Vector2(right[0], right[1]), get_process_delta_time())
				await get_tree().process_frame
	# Let a copy and every read finish before reporting, within a bound.
	var deadline := Time.get_ticks_msec() + int(command.get("wait_ms", 120000))
	await get_tree().process_frame
	while (decor.library.busy or not decor._adds.is_empty() or not decor._queue.is_empty() or props.busy or decor._entering) and Time.get_ticks_msec() < deadline: await get_tree().process_frame
	for frame in 8: await get_tree().process_frame
	var state: Dictionary = props.snapshot()
	state["decor"] = decor.snapshot()
	state["seconds"] = (Time.get_ticks_msec() - started) / 1000.0
	state["memory"] = _memory()
	state["background"] = str(_host.background.choice)
	state["saved"] = decor.library.placed(str(decor.place))
	for key in ["pressed", "released", "switched"]:
		if command.has(key): state[key] = command[key]
	# Where the real controllers are, as the hands would be read without a stand-in.
	var tracked := {}
	var stand_in: Callable = props.pose_source
	props.pose_source = Callable()
	for hand in Props.HANDS:
		var pose: Variant = props._pose(hand)
		tracked[hand] = var_to_str((head.affine_inverse() * (pose as Transform3D)).origin) if pose is Transform3D else "untracked"
	props.pose_source = stand_in
	state["hands_from_head"] = tracked
	# Each thing as the viewer sees it: [right, up, back] of the head, then its longest side.
	var seen := []
	for item in props.items:
		var at: Vector3 = head.affine_inverse() * (item.node as Node3D).global_position
		seen.append([snappedf(at.x, 0.001), snappedf(at.y, 0.001), snappedf(at.z, 0.001), snappedf(props.size_of(item), 0.001)])
	state["from_head"] = seen
	var scenes: Node = _host.get("scene_import")
	state["scene"] = str(scenes.active_id) if scenes else ""
	_report(label, state)

## Exercise the device renderer without touching the viewer's saved room or its props.
func _gaussian_prop(label: String, command: Dictionary) -> void:
	_busy = true
	var props := Props.new()
	_host.add_child(props)
	props.setup(_host)
	var camera: Node3D = _host.xr_camera
	props.head_source = func() -> Transform3D: return camera.global_transform
	var started := Time.get_ticks_msec()
	props.add(str(command.get("path", "")), _host.scene_decor.tier(), camera.global_transform, "", "gaussian")
	while props.busy: await get_tree().process_frame
	var state := {"error": props.error, "load_ms": Time.get_ticks_msec() - started, "drawn": props.splats()}
	if not props.items.is_empty():
		state["splats"] = props.items[0].splats
		state["ready"] = await _sorted(props.items[0].gaussian)
	props.queue_free()
	_busy = false
	_report(label, state)

func _sorted(visual: MultiMeshInstance3D) -> bool:
	for frame in 120:
		if not is_instance_valid(visual): return false
		if visual.multimesh and visual.multimesh.visible_instance_count != 0: return true
		await get_tree().process_frame
	return false

## Only the dedicated diagnostic package can call this. Avoid writing a
## scene-library entry, a destination, an anchor or a background preference.
func _gaussian_bench(label: String, command: Dictionary) -> void:
	_busy = true
	var bench := preload("res://scripts/scene_import/gaussian_bench.gd").new()
	if not _host._head_tracked() or not _host._input_focused():
		_busy = false
		_report(label, {"error": "No active tracked XR view"})
		return
	var started := Time.get_ticks_msec()
	var placed := bool(command.get("placed", false))
	var active_scene := bool(command.get("active_scene", false))
	var scenes: Node = _host.get("scene_import")
	if active_scene and (placed or command.has("file") or is_instance_valid(_root)
			or not is_instance_valid(scenes) or not scenes.is_gaussian()
			or not scenes._gaussian.is_visible_in_tree()):
		_busy = false
		_report(label, {"error": "Open a Gaussian scene without a test overlay"})
		return
	if placed and (command.has("file") or is_instance_valid(_root) or not _host.get("scene_decor")):
		_busy = false
		_report(label, {"error": "Use the active decoration library without a test overlay"})
		return
	if command.has("file"):
		_clear()
		var result: Dictionary
		if command.has("copies"):
			result = await bench.load_props(_host, command)
		else:
			result = await bench.load_scene(self, command)
		if result.has("error"):
			_busy = false
			_report(label, result)
			return
		_root = result.root
		_root.transform = _host.xr_camera.global_transform
		if not _root.is_inside_tree(): _host.add_child(_root)
	var target: Node3D = _host.scene_decor.props if placed else _root
	if active_scene: target = scenes._root
	if not is_instance_valid(target) or (not target.has_node("Splats") and not target is Props):
		_busy = false
		_report(label, {"error": "No Gaussian scene"})
		return
	var setup_ms := Time.get_ticks_msec() - started
	# Live library samples must never apply the fixture pose or budget.
	var report: Dictionary = await bench.measure(target, _host.xr_camera, command, _host, placed or active_scene)
	if placed or active_scene: report["scenery_menu"] = _host.scenery_menu.visible
	if active_scene and not report.has("error"):
		if not is_instance_valid(target) or scenes._root != target or not scenes.is_gaussian() or not scenes._gaussian.is_visible_in_tree():
			_busy = false
			_report(label, {"error": "Scene changed during measurement"})
			return
		report["active_scene"] = true
		report["movement"] = scenes.motion.mode
		report["scene_size"] = scenes.size()
		report["decor_drawn"] = _host.scene_decor.props.drawn_splats() if _host.get("scene_decor") else 0
	report["setup_ms"] = setup_ms
	report["tracked"] = report.get("tracked", true) and _host._head_tracked() and _host._input_focused()
	report["background"] = _host.background.choice
	report["menu"] = _host.recent_menu.visible
	# Closing a video retains its URI for playback history.
	report["video"] = _host.video.has_active_presentation()
	report["fraction"] = _host.display.render_fraction()
	report["memory"] = _memory()
	_busy = false
	_report(label, report)

func _clear() -> void:
	if _root:
		_root.queue_free()
		_root = null
		_host._update_background()

static func _memory() -> Dictionary:
	return {"video": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)), "texture": int(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)),
		"static": OS.get_static_memory_usage(), "objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)), "resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))}

## Loads and frees one scene repeatedly to see which load path gives memory back.
## mode: "import" (worker, no cache), "async" (cached, engine loader), "sync" (cached, main thread).
func _cycle(label: String, command: Dictionary) -> void:
	_busy = true
	_clear()
	var path := str(command.get("path", ""))
	var tier := str(command.get("tier", Budget.HIGH))
	var mode := str(command.get("mode", "async"))
	var rows := [{"phase": "start", "memory": _memory()}]
	for round in clampi(int(command.get("rounds", 4)), 1, 12):
		var result: Dictionary
		if mode == "sync":
			result = Loader.new().load_scene(path, tier, {})
		else:
			var loader := Loader.new()
			loader.start(path, tier, {"use_cache": mode == "async"})
			result = await loader.finished
		if result.has("error"):
			rows.append({"phase": "error", "error": result.error})
			break
		var scene: Node3D = result.root
		var cached: bool = result.cached
		result = {}
		_host.add_child(scene)
		for frame in 5: await get_tree().process_frame
		var held := _memory()
		scene.queue_free()
		scene = null
		for frame in 10: await get_tree().process_frame
		rows.append({"phase": "round %d" % round, "cached": cached, "held": held, "freed": _memory()})
	_busy = false
	_report(label, {"mode": mode, "rows": rows})

func _loaded(result: Dictionary, label: String, tier: String, started: int) -> void:
	_busy = false
	var load_ms := Time.get_ticks_msec() - started
	if result.has("error"):
		_report(label, {"error": result.error, "load_ms": load_ms, "tier": tier})
		return
	_clear()
	var attach := Time.get_ticks_msec()
	var info: Dictionary = result.info
	_root = result.root
	# The viewer's floor origin lands on the scene's spawn point, and whatever the spawn faces
	# is turned to where the headset points now (it may be lying on a desk).
	var origin := (_host.xr_origin as Node3D).global_transform
	var head := (_host.xr_camera as Node3D).global_transform
	var ahead := -head.basis.z
	ahead.y = 0.0
	var eye := head.origin if info.get("source") == "gaussian" else Vector3(head.origin.x, origin.origin.y, head.origin.z)
	var facing := Transform3D(Basis.looking_at(ahead.normalized()) if ahead.length() > 0.2 else Basis.IDENTITY, eye)
	_root.transform = facing * (info.layout.spawn as Transform3D).orthonormalized().affine_inverse()
	_host.add_child(_root)
	if info.get("sky") is Sky: _host.display.set_scenery(info.sky, 0.0)
	for frame in 3: await get_tree().process_frame
	var probe := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var stats: Dictionary = info.stats
	var report := {"tier": tier, "cached": result.cached, "source": info.get("source", ""), "load_ms": load_ms,
		"attach_ms": Time.get_ticks_msec() - attach, "meshes": stats.meshes, "triangles": stats.triangles, "batches": stats.batches,
		"texture_bytes": stats.texture_bytes, "textures": stats.textures, "largest_texture": stats.largest_texture,
		"actions": info.actions, "over_budget": info.over_budget, "layout": info.layout.source, "warnings": info.get("warnings", []),
		"video_memory": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
		"texture_memory": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED),
		"static_memory": OS.get_static_memory_usage(),
		# Whether decoded glTF textures could be GPU-compressed on this device at import time.
		"etc2_compress": error_string(probe.compress(Image.COMPRESS_ETC2))}
	if stats.has("splats") and is_instance_valid(_root):
		report.merge({"splats": stats.splats, "drawn": stats.drawn, "ready": await _sorted(_root.get_node("Splats"))})
	_report(label, report)

func _report(label: String, report: Dictionary) -> void:
	report.label = label
	print("[SCENE_IMPORT] ", JSON.stringify(report))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://diagnostics"))
	var file := FileAccess.open("user://diagnostics/scene_import_%s.json" % label, FileAccess.WRITE)
	if file: file.store_string(JSON.stringify(report))
