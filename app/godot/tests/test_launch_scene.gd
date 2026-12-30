extends SceneTree
## launch.gd: the first scene shows the logo and ring while the player loads on another thread, hands
## over to it, and the player neither repeats the logo nor misses a session that already runs.
const Launch := preload("res://scripts/launch.gd")
const Display := preload("res://scripts/xr_display.gd")
const Quality := preload("res://scripts/display_quality.gd")
const LayerProviders := preload("res://scripts/layer_providers.gd")
const StartupLogo := preload("res://scripts/startup_logo.gd")
const MainLogo := preload("res://scripts/main_logo.gd")
const LogoLayer := preload("res://scripts/logo_layer.gd")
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
	await _logo()
	await _logo_layer()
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

func _hand_over() -> void:
	Launch.presented = 0.0
	check(change_scene_to_file("res://scenes/launch.tscn") == OK, "launch scene opens")
	await scene_changed
	var launch: Node = current_scene
	check(launch.get_script() == Launch, "launch scene is current")
	check(launch.find_children("MainLogo", "", true, false).size() == 1, "the logo is up before the player loads")
	check(launch.camera.get_world_3d().environment.background_color == Color.BLACK, "the room is as black as the one around the system launch picture")
	var frames := 0
	var started := Time.get_ticks_msec()
	while current_scene == launch and Time.get_ticks_msec() - started < 90000:
		frames += 1
		await process_frame
	check(current_scene != null and current_scene.is_node_ready(), "no frame is drawn between the logo and the player")
	await process_frame
	print("LAUNCH_SCENE frames while loading: ", frames, " in ", Time.get_ticks_msec() - started, " ms")
	check(current_scene != null and current_scene.name == "VRPassthroughPlayer", "the player takes over")
	check(frames > 20, "frames keep coming while the player loads")
	check(Launch.presented > 0.0, "time with the logo is counted")
