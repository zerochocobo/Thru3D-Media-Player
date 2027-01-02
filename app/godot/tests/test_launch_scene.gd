extends SceneTree
## launch.gd: the first scene shows the logo and a progress bar while the player loads on another thread, hands
## over to it, and the player neither repeats the logo nor misses a session that already runs.
const Launch := preload("res://scripts/launch.gd")
const Display := preload("res://scripts/xr_display.gd")
const Quality := preload("res://scripts/display_quality.gd")
const LayerProviders := preload("res://scripts/layer_providers.gd")
const StartupLogo := preload("res://scripts/startup_logo.gd")
const MainLogo := preload("res://scripts/main_logo.gd")
const LogoLayer := preload("res://scripts/logo_layer.gd")
const Progress := preload("res://scripts/launch_progress.gd")
const I18n := preload("res://scripts/i18n.gd")
var failures: Array[String] = []
var checks := 0

class FakeSession extends XRInterfaceExtension:
	signal session_begun
	signal session_focussed
	signal session_visible
	var state := OpenXRInterface.SESSION_STATE_IDLE
	func _is_initialized() -> bool: return true
	func _get_capabilities() -> int: return 0
	func get_session_state() -> int: return state

class FakeApi extends RefCounted:
	var running := false
	var registered: Array = []
	func is_running() -> bool: return running
	func register_composition_layer_provider(provider: Object) -> void:
		assert(not running)
		registered.append(provider)

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("FAIL: " + label)

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	check(str(ProjectSettings.get_setting("application/run/main_scene")) == "res://scenes/launch.tscn", "the launch scene comes first")
	_board()
	_eyes()
	_layers()
	await _session()
	_progress()
	await _logo()
	await _logo_layer()
	await _progress_layer()
	await _hand_over()
	print("LAUNCH_SCENE ", checks, " checks, ", failures.size(), " failures")
	quit(1 if failures else 0)

func _board() -> void:
	for yaw in [0.0, 90.0, 200.0]:
		for pitch in [0.0, -30.0, 89.0, -89.0]:
			var head := Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad(pitch)), Vector3(0.3, 1.2, 0.4))
			var board := Launch.board_transform(head)
			var ahead := Basis(Vector3.UP, deg_to_rad(yaw)) * Vector3.FORWARD
			check((board.origin - head.origin).is_equal_approx(ahead * Launch.DISTANCE), "ahead at eye height, yaw %s pitch %s" % [yaw, pitch])
			check(board.basis.y.is_equal_approx(Vector3.UP) and board.basis.z.is_equal_approx(-ahead), "upright and facing the viewer, yaw %s pitch %s" % [yaw, pitch])

func _eyes() -> void:
	var settings := ConfigFile.new()
	for low_end in [true, false]:
		var display := Display.new()
		Quality.prepare_eyes(display, settings, low_end)
		check(display.eye_msaa == (Viewport.MSAA_2X if low_end else Viewport.MSAA_4X), "MSAA, low end %s" % low_end)
		check(is_equal_approx(display.render_scale, 1.0 if low_end else 1.1), "render scale, low end %s" % low_end)
	settings.set_value("video", "display_quality", 4)
	var display := Display.new()
	Quality.prepare_eyes(display, settings, false)
	check(is_equal_approx(display.render_scale, 1.5), "a saved scale is used from the first frame")

## Godot refuses layer providers once the session runs, and the player comes later than that.
func _layers() -> void:
	var api := FakeApi.new()
	LayerProviders.register(api)
	check(api.registered.size() == 2, "video and web layers are registered before the session")
	api.running = true
	var video: Object = LayerProviders.take_video(api)
	var web: Object = LayerProviders.take_web(api)
	check(video == api.registered[0] and web == api.registered[1], "the player takes over the registered layers")
	check(video._get_composition_layer_count() == 0 and web._get_composition_layer_count() == 0, "and they draw nothing until used")
	check(LayerProviders.take_video(api) == null and LayerProviders.take_web(api) == null, "none is made up while the session runs")
	api.running = false
	video = LayerProviders.take_video(api)
	check(video != null and api.registered.back() == video, "without the launch scene the player registers its own")

func _session() -> void:
	for row in [[OpenXRInterface.SESSION_STATE_IDLE, "initialized"], [OpenXRInterface.SESSION_STATE_VISIBLE, "session_visible"], [OpenXRInterface.SESSION_STATE_FOCUSED, "session_focussed"]]:
		var xr := FakeSession.new()
		xr.state = row[0]
		var display := Display.new()
		var view := SubViewport.new()
		root.add_child(view)
		display.configure(view, Environment.new(), xr, false)
		check(display.session_state == "initialized", "events are not replayed while the player is still being built")
		await process_frame
		check(display.session_state == row[1], "a session in state %s is joined as %s, got %s" % [row[0], row[1], display.session_state])
		view.use_xr = false
		view.queue_free()
	var late := FakeSession.new()
	late.state = OpenXRInterface.SESSION_STATE_FOCUSED
	var display := Display.new()
	var view := SubViewport.new()
	root.add_child(view)
	display.configure(view, Environment.new(), late, false)
	late.session_visible.emit()
	await process_frame
	check(display.session_state == "session_visible", "a real event wins over the joined state")
	view.use_xr = false
	view.queue_free()

func _logo() -> void:
	for row in [[0.0, false], [0.5, false], [StartupLogo.HOLD_SECONDS, true]]:
		var logo := StartupLogo.new(row[0])
		var done := [false]
		var shown := [false]
		logo.finished.connect(func(): done[0] = true; shown[0] = logo.visible)
		root.add_child(logo)
		check(logo.visible, "logo after %s s in the launch scene" % row[0])
		await process_frame
		await process_frame
		check(done[0] == row[1], "logo ends at once only when it was seen, %s s" % row[0])
		check(shown[0] == row[1], "the logo stays while the menu is built, %s s" % row[0])
		if is_instance_valid(logo): logo.queue_free()
	# A room that is not ready keeps the logo, seen or not, and the bar of the launch scene stays with it.
	for seen in [0.0, StartupLogo.HOLD_SECONDS]:
		var logo := StartupLogo.new(seen)
		var done := [false]
		var waiting := [true]
		logo.preparing = func(): return waiting[0]
		logo.finished.connect(func(): done[0] = true)
		root.add_child(logo)
		await create_timer(StartupLogo.HOLD_SECONDS + StartupLogo.FADE_SECONDS + 0.3).timeout
		check(not done[0] and logo._progress != null and logo._progress.is_visible_in_tree(), "the logo and its bar wait for the room, %s s" % seen)
		check(logo._progress._words.text == I18n.t("Loading scene"), "saying what it waits for, %s s" % seen)
		check(Progress.shown > 0.0 and Progress.shown < 1.0, "the bar is on its way, %s s" % seen)
		check(is_equal_approx(logo.material_override.albedo_color.a, 1.0), "without fading, %s s" % seen)
		waiting[0] = false
		await create_timer(StartupLogo.FADE_SECONDS + 0.2).timeout
		check(done[0], "then the library opens, %s s" % seen)
		check(Progress.shown > 0.9, "behind a full bar, %s s: %.2f" % [seen, Progress.shown])
		if is_instance_valid(logo): logo.queue_free()
	# The first library takes long to build: that happens in front of the logo, not in the dark after it.
	for seen in [0.0, StartupLogo.HOLD_SECONDS]:
		var logo := StartupLogo.new(seen)
		var waiting := [true]
		var open := [false]
		var opened := []
		var finished := [0]
		logo.preparing = func(): return waiting[0]
		logo.interrupted = func(): return open[0]
		logo.opening = func(): open[0] = true; opened.append(logo.visible and is_equal_approx(logo.material_override.albedo_color.a, 1.0))
		logo.finished.connect(func(): finished[0] += 1)
		root.add_child(logo)
		await create_timer(StartupLogo.HOLD_SECONDS + 0.2).timeout
		check(opened.is_empty(), "nothing opens before the room is ready, %s s" % seen)
		waiting[0] = false
		await process_frame
		await process_frame
		check(opened == [true] and finished[0] == 0, "the library opens behind the full logo, %s s: %s" % [seen, opened])
		await create_timer(StartupLogo.FADE_SECONDS + 0.2).timeout
		check(opened.size() == 1 and finished[0] == 1, "once, and the logo leaves after it, %s s" % seen)
		if is_instance_valid(logo): logo.queue_free()
	var stuck := StartupLogo.new(StartupLogo.HOLD_SECONDS)
	var gone := [false]
	stuck.preparing = func(): return true
	stuck.finished.connect(func(): gone[0] = true)
	root.add_child(stuck)
	await process_frame
	await process_frame
	check(not gone[0], "a room that never gets ready holds the logo")
	stuck._waiting_since -= StartupLogo.PREPARE_LIMIT_MS
	await create_timer(StartupLogo.FADE_SECONDS + 0.3).timeout
	await process_frame
	check(gone[0], "but not for ever")

## Where the bar stands. Only its last stage is counted; the others go by the last launch's times.
func _progress() -> void:
	Progress.times_path = "user://launch_times_test.cfg"
	DirAccess.remove_absolute(Progress.times_path)
	Progress.restart()
	check(Progress.first and Progress.shown == 0.0, "without times of this build it is a first launch")
	Progress.enter(Progress.PROGRAM)
	var line := Progress.new()
	line.refresh()
	check(line._words.text == I18n.t("Starting up") and not line._note.text.is_empty(), "which says that it takes longer")
	var last := 0.0
	for tick in 400:
		Progress._began -= 250
		Progress.advance(0.1)
		check(Progress.shown >= last and Progress.shown < Progress._to, "the bar goes forward and waits before the end of its stage") if tick % 50 == 0 else null
		last = Progress.shown
	check(last > Progress._to * 0.95, "close to it in the end")
	Progress.enter(Progress.BUILD)
	Progress.enter(Progress.SCENE)
	check(Progress.shown == last and Progress._from == last and Progress._to < 1.0, "the next stage starts where the bar stands")
	Progress.enter(Progress.PROGRAM)
	check(Progress.stage == Progress.SCENE, "stages do not go back")
	line.refresh()
	check(line._words.text == I18n.t("Loading scene"), "the room has words of its own")
	Progress.enter(Progress.SHADERS)
	for tick in 20: Progress.advance(0.1, 0.5)
	check(is_equal_approx(Progress.shown, lerpf(Progress._from, 1.0, 0.5)), "shaders are counted")
	Progress.took = {Progress.PROGRAM: 12.0, Progress.BUILD: 4.0, Progress.SCENE: 500.0}
	Progress._began = Time.get_ticks_msec() - 2000
	Progress.finish(true)
	Progress.advance(0.1); Progress.advance(0.1); Progress.advance(0.1)
	check(Progress.shown == 1.0, "a launch that is over has a full bar")
	line.free()
	line = Progress.new()
	line.refresh()
	check(not Progress.first and Progress.shown == 0.0 and line._note.text.is_empty(), "the next launch is an ordinary one")
	check(is_equal_approx(Progress._expected[Progress.PROGRAM], 12.0) and absf(Progress._expected[Progress.SHADERS] - 2.0) < 0.2, "and expects the times of this one")
	check(is_equal_approx(Progress._expected[Progress.SCENE], Progress.FIRST[Progress.SCENE]), "but not those of a headset on the table")
	line.free()
	# QIYU has no launch scene: the whole bar belongs to the stages it has.
	Progress.enter(Progress.SCENE)
	check(Progress._from == 0.0 and Progress._to > 0.5, "skipped stages leave no gap")
	Progress.finish(false)
	var saved := ConfigFile.new()
	saved.load(Progress.times_path)
	check(is_equal_approx(float(saved.get_value("launch", "0", 0.0)), 12.0), "a launch cut short is no measure")
	saved.set_value("launch", "build", "older"); saved.save(Progress.times_path)
	Progress.restart()
	check(Progress.first, "after an update it is a first launch again")

## The logo is drawn by the compositor, at its full sharpness, and by the eye buffers wherever that fails.
func _logo_layer() -> void:
	var origin := XROrigin3D.new()
	var board := Node3D.new()
	var logo := MainLogo.new()
	root.add_child(origin)
	root.add_child(board)
	board.add_child(logo)
	origin.position = Vector3(3, 0, 1)
	board.position = Vector3(0, 1.6, -1.8)
	check(LogoLayer.over(logo, origin, MainLogo.TEXTURE, true) == null and logo.layers == 1 and origin.get_child_count() == 0, "no layer unless the launch scene asked for it (QIYU)")
	LogoLayer.wanted = true
	check(LogoLayer.over(logo, origin, MainLogo.TEXTURE) == null and logo.layers == 1 and origin.get_child_count() == 0, "without quad layers the logo stays in the eye buffers")
	var layer := LogoLayer.over(logo, origin, MainLogo.TEXTURE, true)
	check(layer != null and layer.get_parent() == origin and logo.layers == 1 and layer.layer_viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED, "the eye buffers draw the logo until they have been drawn once")
	check(layer.quad_size == (logo.mesh as QuadMesh).size and layer.global_transform.is_equal_approx(logo.global_transform), "same size, same place")
	board.transform = Transform3D(Basis(Vector3.UP, 1.0), Vector3(1, 1.2, 0.5))
	await process_frame
	check(layer.global_transform.is_equal_approx(logo.global_transform), "it follows the logo")
	check(not layer.drawn and logo.layers == 1, "nor does it take over without a session")
	layer.draw()
	check(layer.layer_viewport.render_target_update_mode == SubViewport.UPDATE_ONCE and logo.layers == 0, "then it is drawn once, in the logo's place")
	check(layer.layer_viewport.size * 2 == Vector2i(MainLogo.TEXTURE.get_size()), "half the picture, one whole mipmap down")
	check(layer.alpha_blend and layer.sort_order > 0 and layer.sort_order < 100, "over the eye buffers, under a website in VR")
	layer.give_back()
	await process_frame
	check(not is_instance_valid(layer) and logo.layers == 1 and origin.get_child_count() == 0, "when the session stops the eye buffers draw it again")
	board.queue_free()
	origin.queue_free()
	LogoLayer.wanted = false

## The words and the bar's outline are as sharp as the logo; the bar behind them still moves.
func _progress_layer() -> void:
	Progress.times_path = "user://launch_times_test.cfg"
	DirAccess.remove_absolute(Progress.times_path)
	Progress.restart()
	Progress.enter(Progress.PROGRAM)
	var origin := XROrigin3D.new()
	var board := Node3D.new()
	var line := Progress.new()
	root.add_child(origin)
	root.add_child(board)
	board.add_child(line)
	board.position = Vector3(0.4, 1.6, -1.8)
	line.sharpen(origin, true)
	check(line._layer == null and origin.get_child_count() == 0, "no layer unless the launch scene asked for it (QIYU)")
	LogoLayer.wanted = true
	line.sharpen(origin)
	check(line._layer == null and line._words.layers == 1, "without quad layers the eye buffers draw it all")
	line.sharpen(origin, true)
	var layer: OpenXRCompositionLayerQuad = line._layer
	check(layer != null and layer.layer_viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED and line._words.layers == 1 and line._bar.scale == Vector3.ONE, "the eye buffers draw it all until they have been drawn once")
	await process_frame
	check(not layer.drawn, "nor does it take over without words or a session")
	line.refresh()
	layer.draw()
	check(layer.layer_viewport.render_target_update_mode == SubViewport.UPDATE_ONCE and line._words.layers == 0 and line._note.layers == 0, "then the words are drawn once, in their place")
	check(layer._lines[0].text == line._words.text and layer._lines[1].text == line._note.text and not line._note.text.is_empty(), "all of them")
	check(line._bar.layers == 1 and line._bar.scale.y > 1.0, "the moving bar stays, larger than the opening in front of it")
	var half: float = layer.quad_size.y * 0.5
	var logo_height := 0.9 * MainLogo.TEXTURE.get_height() / MainLogo.TEXTURE.get_width()
	var top: float = layer.global_position.y + half - line.global_position.y
	check(Progress.BAR.y * line._bar.scale.y * 0.5 < top and top < Progress.BELOW - logo_height * 0.5, "behind the plate, which ends under the logo")
	check(is_equal_approx(layer.global_position.x, 0.4) and is_equal_approx(layer.quad_size.x / layer.layer_viewport.size.x, 0.9 / LogoLayer.PIXELS.x), "in the middle and as dense as the logo")
	await process_frame
	for index in 2:
		var words: Label = layer._lines[index]
		check(words.position.y + words.get_minimum_size().y <= layer.layer_viewport.size.y and words.size.x == layer.layer_viewport.size.x, "line %d fits on the plate" % index)
	check(line._layer == layer and is_instance_valid(layer), "the same words keep the layer")
	Progress.enter(Progress.SCENE)
	line.refresh()
	await process_frame
	await process_frame
	check(not is_instance_valid(layer) and line._words.layers == 1 and line._bar.scale == Vector3.ONE, "other words are drawn by the eye buffers again")
	line.sharpen(origin, true)
	layer = line._layer
	layer.draw()
	line.fade(0.5)
	await process_frame
	check(not is_instance_valid(layer) and line._words.layers == 1 and line._note.layers == 1 and origin.get_child_count() == 0, "and so are fading ones")
	Progress.finish(false)
	board.queue_free()
	origin.queue_free()
	LogoLayer.wanted = false

func _hand_over() -> void:
	Launch.presented = 0.0
	check(change_scene_to_file("res://scenes/launch.tscn") == OK, "launch scene opens")
	await scene_changed
	var launch: Node = current_scene
	check(launch.get_script() == Launch, "launch scene is current")
	check(launch.find_children("MainLogo", "", true, false).size() == 1, "the logo is up before the player loads")
	check(launch.progress != null and launch.progress.is_visible_in_tree() and launch.progress._words.text.is_empty(), "with an empty bar; the words do not hold up the first picture")
	check(launch.camera.get_world_3d().environment.background_color == Color.BLACK, "the room is as black as the one around the system launch picture")
	var frames := 0
	var started := Time.get_ticks_msec()
	var said := ""
	while current_scene == launch and Time.get_ticks_msec() - started < 90000:
		frames += 1
		if frames == 20: said = launch.progress._words.text
		await process_frame
	check(current_scene != null and current_scene.is_node_ready(), "no frame is drawn between the logo and the player")
	await process_frame
	print("LAUNCH_SCENE frames while loading: ", frames, " in ", Time.get_ticks_msec() - started, " ms")
	check(current_scene != null and current_scene.name == "VRPassthroughPlayer", "the player takes over")
	check(frames > 20, "frames keep coming while the player loads")
	check(said == I18n.t("Starting up"), "then the words say that it is starting")
	check(Progress.stage >= Progress.SCENE and Progress.shown > 0.0, "the player goes on with the same bar")
	check(Launch.presented > 0.0, "time with the logo is counted")
