extends Node
## Device integration test for the isolated Debug APK. A private, one-shot
## marker is provisioned with run-as. The test never reads a user's drawing.
const MARKER := "user://test_doodle"
const FIXED := "user://test_doodle_fixed"
const HAND := "right_hand"
var app: Node
var drawing: Node
var tip := Transform3D.IDENTITY
var wrist := Transform3D.IDENTITY
var kind := "controller"
var failures := 0
var checks := 0

func _check(ok: bool, name: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("DoodleProbe FAIL ", name)

func _ready() -> void:
	if not OS.is_debug_build() or not FileAccess.file_exists(MARKER):
		queue_free()
		return
	if DirAccess.remove_absolute(ProjectSettings.globalize_path(MARKER)) != OK:
		queue_free()
		return
	app = get_parent()
	drawing = app.doodle
	_run.call_deferred()

func _sample(hand: String) -> Dictionary:
	return {"source":kind, "pose":tip if hand == HAND else wrist}

func _menu_press(target: int) -> bool:
	var panel: Node3D = drawing.panel
	for item in panel._buttons:
		if item.target != target: continue
		var hand: String = drawing.pen
		var at := tip.origin if hand == HAND else wrist.origin
		var direction: Vector3 = at.direction_to(item.node.global_position)
		if not panel.press_pointer(hand, at, direction, true): return false
		panel.update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
		return true
	return false

func _run() -> void:
	print("DoodleProbe boot")
	var tree := get_tree()
	var until := Time.get_ticks_msec() + 90000
	var fixed := FileAccess.file_exists(FIXED) and DirAccess.remove_absolute(ProjectSettings.globalize_path(FIXED)) == OK
	while not app._input_focused() or (not fixed and app._head_pose() == null):
		if Time.get_ticks_msec() >= until:
			print("DoodleProbe no XR focus or head pose")
			return
		await tree.process_frame
	for i in 90: await tree.process_frame
	if not drawing.store.read().is_empty() or not app.scene_decor.library.items.is_empty():
		print("DoodleProbe skipped nonempty profile")
		return
	var audio: Node = app.background_audio
	_check(audio.play_playlist("calm"),"music playback request")
	# A separate explicit marker is required for a bench run without a wearer.
	# Only this tool receives the test pose. XR and normal input stay untouched.
	if fixed:
		drawing.head_provider = func(): return Transform3D(Basis.IDENTITY, Vector3(0,1.6,0))
	print("DoodleProbe fixed_view=", fixed, " head_tracked=", app._head_tracked())
	app.temporary_passthrough = false
	app.background.choice = "dark"
	app._update_background()
	app._open_toolbox("doodle")
	drawing.sample_source = _sample
	await tree.process_frame
	var deadline := Time.get_ticks_msec() + 30000
	while drawing.active and not drawing.panel.visible and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	var head: Variant = drawing.head_provider.call()
	if not drawing.active or not drawing.panel.visible or head == null or not drawing.space.ready:
		print("DoodleProbe no drawing space")
		drawing.sample_source = Callable()
		drawing.head_provider = app._head_pose
		return
	_check(not app.gaze_pinch.active(), "eye control off")
	_check(not app.toolbox.visible and not app.toolbox.capture, "no camera")
	wrist = head.translated_local(Vector3(-.22,-.23,-.44))
	tip = head.translated_local(Vector3(.22,-.23,-.44))
	for i in 20: await tree.process_frame
	var layers: Dictionary = app.menu_composition.snapshot()
	print("DoodleProbe wrist ",JSON.stringify(layers))
	if OS.has_feature("android"):
		_check(layers.native and layers.layers == 1 and app.menu_composition.active == drawing.panel, "one XR quad")
	_check(_menu_press(drawing.panel.SWAP) and drawing.pen == "left_hand", "right ray switches wrist")
	for i in 12: await tree.process_frame
	_check(_menu_press(drawing.panel.SWAP) and drawing.pen == HAND, "left ray switches back")
	for i in 12: await tree.process_frame
	var near: Transform3D = head.translated_local(Vector3(0,.06,-.62))
	var times := PackedFloat32Array()
	for brush in [0,1,2,3,5,6]:
		kind = "hand" if brush % 2 else "controller"
		tip = head.translated_local(Vector3(.22,-.23,-.44))
		for i in 18: await tree.process_frame
		_check(_menu_press(drawing.panel.BRUSH + brush) and drawing.canvas.brush == drawing.panel.BRUSHES[brush], "brush ray " + str(brush))
		for step in 73:
			var t := TAU * step / 72.0
			var radius: float = [.15,.15,.24,.285,0.,.18,.32][brush]
			var p := Vector3(cos(t),sin(t),0) * radius
			if brush == 1: p = p.rotated(Vector3.UP, 1.2)
			elif brush == 5: p = p.rotated(Vector3.RIGHT, .64)
			elif brush == 6: p = p.rotated(Vector3.FORWARD, -.45)
			elif brush >= 2: p = p.rotated(Vector3.RIGHT, 1.24).rotated(Vector3.FORWARD,.35)
			tip = near.translated_local(p)
			var before := Time.get_ticks_usec()
			if step == 0: drawing.press(HAND,kind == "hand")
			await tree.process_frame
			times.append((Time.get_ticks_usec()-before)*.001)
			if step == 0:
				print("DoodleProbe first frame ", drawing.canvas.brush, " ms=", times[-1])
			if step == 7:
				_check(not drawing.panel.presented() and not app.menu_composition.snapshot().active, "no menu while drawing")
		drawing.release(HAND)
		_check(drawing.canvas.snapshot().strokes.size() == (brush+1 if brush < 4 else brush), "stroke " + str(brush))
		if brush == 1:
			drawing.panel._activate(drawing.panel.MUSIC)
			await tree.process_frame
			_check(drawing.music_open and app.music_menu.visible, "music page")
			drawing.back()
		_check(drawing.active and not drawing.music_open, "canvas active")
	times.sort()
	var music: Dictionary = audio.snapshot()
	_check(music.audio_active and music.audio_position > 0,"music advancing")
	var count: int = drawing.canvas.triangles()
	print("DoodleProbe ink triangles=",count," music=",music.audio_active," seconds=", music.audio_position, " frame_ms_p50=",times[times.size()/2]," p95=",times[int(times.size()*.95)])
	_check(drawing.store.flush(), "draft on disk")
	drawing.panel.request_close()
	app._open_toolbox("doodle")
	drawing.panel._activate(drawing.panel.RESUME)
	_check(drawing.canvas.triangles() == count and count > 0,"resume draft")
	drawing.panel._activate(drawing.panel.FINISH)
	for command in [drawing.panel.EXPORT, drawing.panel.PLACE]:
		drawing.panel._activate(command)
		deadline = Time.get_ticks_msec() + 30000
		while drawing.output.busy and Time.get_ticks_msec() < deadline: await tree.process_frame
		print("DoodleProbe output ", command, " status=",drawing._status, " active=",drawing.active)
		if command == drawing.panel.EXPORT:
			_check(drawing._status == "Saved to Download/Thru3D/Drawings","public GLB")
		else:
			_check(not drawing.active and app.scene_decor.library.placed("dark").size() == 1,"placed at original position")
			if app.scene_props.items.size() == 1:
				var passes: Array = app.scene_props.items[0].get("drawing_effects", [])
				print("DoodleProbe placed shaders=", passes.size())
				_check(passes.size() == 12, "placed brush shaders")
			else: _check(false, "placed instance")
	var library: Node = app.scene_decor.library
	if library.items.size() == 1:
		var path: String = library.source_path(library.items.keys()[0])
		print("DoodleProbe model sha256=",FileAccess.get_sha256(path)," bytes=",FileAccess.get_size(path))
	else:
		_check(false,"unique model")
	drawing.sample_source = Callable()
	drawing.head_provider = app._head_pose
	if not audio.paused: audio.toggle_pause()
	print("DoodleProbe finished checks=",checks," failures=",failures)
	queue_free()
