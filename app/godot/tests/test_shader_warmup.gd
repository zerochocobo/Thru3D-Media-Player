extends SceneTree
## First-entry scene preparation (scripts/shader_warmup.gd) without a headset: a covered scene stays
## out of cameras and shadows, waits while hidden, is released group by group behind the veil with
## every property put back, geometry added mid-way is held and released too, and a warmed scene is
## never covered again until the build or GPU signature changes.
const Warmup := preload("res://scripts/shader_warmup.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAILED: ", label)

func _box(material: Material, layers: int = 1) -> MeshInstance3D:
	var item := MeshInstance3D.new()
	item.mesh = BoxMesh.new()
	item.material_override = material
	item.layers = layers
	return item

class Painter extends Node3D:
	var painted := 0
	var asked := 0
	var covered_after_last := false
	func shader_warm_step() -> bool:
		asked += 1
		if painted == 3:
			covered_after_last = Warmup.covering(self)
			return false
		painted += 1
		return true

func _frames(count: int) -> void:
	for i in count: await process_frame

func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	var config := ConfigFile.new()
	var warmup: Node = Warmup.new()
	world.add_child(warmup)
	warmup.setup(camera, config, "")
	_check(Warmup.instance == warmup, "The warm-up registers itself")
	await _frames(5)

	var a := StandardMaterial3D.new()
	var b := StandardMaterial3D.new()
	var scene := Node3D.new()
	scene.visible = false
	var plain := _box(a, 5)
	var shared := _box(a)
	var hidden := _box(b)
	hidden.visible = false
	var ranged := _box(b)
	ranged.visibility_range_end = 12.0
	ranged.extra_cull_margin = 2.0
	ranged.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	for item in [plain, shared, hidden, ranged]: scene.add_child(item)
	var night := Node3D.new()
	night.visible = false
	var lamp := _box(StandardMaterial3D.new())
	night.add_child(lamp)
	scene.add_child(night)
	var sparks := MultiMeshInstance3D.new()
	sparks.multimesh = MultiMesh.new()
	sparks.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	sparks.multimesh.mesh = BoxMesh.new()
	sparks.multimesh.instance_count = 4
	sparks.multimesh.visible_instance_count = 0
	sparks.material_override = StandardMaterial3D.new()
	scene.add_child(sparks)
	world.add_child(scene)
	Warmup.cover(scene, "test_scene")
	_check(Warmup.covering(scene), "A new scene is covered")
	_check(plain.layers == 0 and ranged.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Covered geometry leaves cameras and shadows")
	await _frames(20)
	_check(Warmup.covering(scene) and plain.layers == 0, "A hidden scene waits")

	scene.visible = true
	var late := _box(StandardMaterial3D.new(), 3)
	scene.add_child(late)
	_check(late.layers == 0, "Geometry added while covered is held")
	# The imported scene's card picture adds its own camera layer while the scene is still held.
	shared.layers |= 1 << 19
	var released := false
	var saw_wide := false
	var saw_lamp := false
	var saw_sparks := false
	for frame in 300:
		await process_frame
		if ranged.extra_cull_margin > 1000.0 or hidden.visible: saw_wide = true
		if lamp.is_visible_in_tree() and lamp.layers != 0: saw_lamp = true
		if sparks.multimesh.visible_instance_count == 1: saw_sparks = true
		if not Warmup.covering(scene):
			released = true
			break
	_check(released, "The scene finishes warming")
	_check(saw_wide, "Groups are drawn with culling widened and hidden parts shown")
	_check(plain.layers == 5 and late.layers == 3, "Layers come back")
	_check(shared.layers == (1 | 1 << 19), "A layer added while held does not keep the held ones away (%d)" % shared.layers)
	_check(ranged.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED, "Shadow casting comes back")
	_check(is_equal_approx(ranged.extra_cull_margin, 2.0) and is_equal_approx(ranged.visibility_range_end, 12.0), "Culling comes back")
	_check(not hidden.visible, "Hidden parts are hidden again")
	_check(saw_lamp and not night.visible, "Parts under a hidden parent are drawn once, and the parent is hidden again")
	_check(saw_sparks and sparks.multimesh.visible_instance_count == 0, "An idle multimesh draws one instance, then shows none again")
	_check(warmup.warmed("test_scene"), "The scene is remembered as warmed")

	var again := Node3D.new()
	var fresh := _box(StandardMaterial3D.new(), 2)
	again.add_child(fresh)
	world.add_child(again)
	Warmup.cover(again, "test_scene")
	_check(not Warmup.covering(again) and fresh.layers == 2, "A warmed scene is not covered again")

	config.set_value("shader_warm", "old_scene", "older build")
	warmup._forget_stale()
	_check(not config.has_section_key("shader_warm", "old_scene") and warmup.warmed("test_scene"), "Records from another build are dropped")
	warmup.forget_all()
	_check(not warmup.warmed("test_scene"), "Forgetting clears every record")

	# A scene with off-screen pictures of its own (the attic's book pages) is asked each step and
	# stays covered until it has nothing left to draw.
	var painter := Painter.new()
	painter.add_child(_box(StandardMaterial3D.new()))
	world.add_child(painter)
	Warmup.cover(painter, "painter_scene")
	var waited := 0
	while Warmup.covering(painter) and waited < 200:
		await process_frame
		waited += 1
	_check(painter.painted == 3 and painter.asked == 4 and painter.covered_after_last, "Off-screen pictures are drawn one per step, each on a covered frame (%d painted, %d asked)" % [painter.painted, painter.asked])
	_check(warmup.warmed("painter_scene"), "A scene with off-screen pictures finishes warming")

	var gone := Node3D.new()
	gone.add_child(_box(StandardMaterial3D.new()))
	world.add_child(gone)
	Warmup.cover(gone, "gone_scene")
	gone.free()
	await _frames(30)
	_check(not warmup.is_processing() or warmup._sessions.is_empty(), "A freed scene's warm-up ends")

	# The player's own first-use shaders compile behind the first scene's veil, once per build.
	var made: Array[Node3D] = []
	warmup.playback_samples = func() -> Node3D:
		var samples := Node3D.new()
		for i in 2: samples.add_child(_box(StandardMaterial3D.new()))
		made.append(samples)
		return samples
	await _frames(40)
	_check(made.is_empty() and not warmup.busy(), "Without a scene to prepare, the player's shaders do not raise the veil")
	var home := Node3D.new()
	home.add_child(_box(StandardMaterial3D.new()))
	world.add_child(home)
	Warmup.cover(home, "home_scene")
	var veil_dropped := false
	var home_done := false
	for frame in 300:
		await process_frame
		if not home_done and not Warmup.covering(home): home_done = true
		if home_done and warmup._alpha < 1.0 and not warmup.warmed("playback"): veil_dropped = true
		if warmup.warmed("playback"): break
	_check(made.size() == 1 and warmup.warmed("home_scene") and warmup.warmed("playback"), "The player's shaders follow the scene's")
	_check(not veil_dropped, "The veil stays up from the scene to the player's shaders")
	await _frames(40)
	_check(not is_instance_valid(made[0]) and not warmup.busy(), "The samples are removed and the veil lifts")
	var next := Node3D.new()
	next.add_child(_box(StandardMaterial3D.new()))
	world.add_child(next)
	Warmup.cover(next, "next_scene")
	await _frames(60)
	_check(made.size() == 1 and warmup.warmed("next_scene"), "A later scene does not prepare them again")

	# A finished scene that still stops the picture is noted, with the time it happened.
	_check(warmup._after.get("key", "") == "next_scene" and warmup._after.slow.is_empty(), "A finished scene is watched for a moment: %s" % warmup._after)
	OS.delay_msec(Warmup.AFTER_SLOW_MS + 30)
	await _frames(3)
	_check(warmup._after.slow.size() == 1 and warmup._after.slow[0][1] >= Warmup.AFTER_SLOW_MS, "A long frame after it is noted: %s" % warmup._after)
	warmup._after.from -= Warmup.AFTER_MS
	await _frames(2)
	_check(warmup._after.is_empty() and not warmup.is_processing(), "Then the watch ends")

	# No words on the veil. A short one is plain black, a long one gets the ring.
	_check(warmup._veil.find_children("*", "Label3D", true, false).is_empty(), "The veil says nothing")
	var ring_alpha := func() -> float: return (warmup._ring.material_override.get_shader_parameter("tint") as Color).a
	warmup.changing_hall(true)
	await _frames(3)
	_check(warmup._alpha == 1.0 and ring_alpha.call() == 0.0, "A veil starts out plain black")
	await create_timer(Warmup.RING_AFTER_MS / 1000.0 + .1).timeout
	await _frames(2)
	_check(ring_alpha.call() > 0.0 and warmup._ring.material_override.render_priority > warmup.VEIL_PRIORITY, "A long one shows the ring over it")
	warmup.changing_hall(false)
	await _frames(40)
	_check(ring_alpha.call() == 0.0 and not warmup.busy(), "The ring leaves with the veil")

	# Behind the startup logo the view is black from the first frame to the last, without a second ring.
	warmup.behind_logo = true
	_check(warmup._alpha == 1.0 and not warmup.pending(), "The view goes black at once, with nothing to wait for yet")
	var opening := Node3D.new()
	opening.visible = false
	opening.add_child(_box(StandardMaterial3D.new()))
	world.add_child(opening)
	Warmup.cover(opening, "opening_scene")
	await _frames(20)
	_check(warmup._alpha == 1.0, "It stays black while the room is still being put together")
	opening.visible = true
	_check(warmup.pending(), "A room on show with shaders to compile is pending")
	var bright := false
	for frame in 200:
		await process_frame
		if warmup._alpha < 1.0 or ring_alpha.call() > 0.0: bright = true
		if not warmup.pending(): break
	await create_timer(Warmup.RING_AFTER_MS / 1000.0 + .1).timeout
	_check(warmup.warmed("opening_scene") and not warmup.pending() and not bright and warmup._alpha == 1.0 and ring_alpha.call() == 0.0,
		"It compiles behind the logo and stays black until the logo leaves")
	warmup.behind_logo = false
	await _frames(40)
	_check(not warmup.busy(), "Then the room fades in")

	var display: Node3D = load("res://scripts/mpv_video_display.gd").new()
	var samples: Node3D = display.shader_samples()
	var shaders: Array = samples.get_children().map(func(item: MeshInstance3D) -> Shader: return item.material_override.shader)
	var pair: Shader = load("res://shaders/video_rvm_pair.gdshader")
	_check(shaders.size() == 2 and shaders[0] != pair and shaders[1] == pair, "The samples are the plain and the full pair shader")
	samples.free(); display.free()

	print("shader warmup: %d checks, %d failed" % [checks, failures.size()])
	world.queue_free()
	await _frames(2)
	quit(1 if failures.size() else 0)
