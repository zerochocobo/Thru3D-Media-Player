extends SceneTree
## Production pinch dispatch, stick routing, landing mesh and flight, without OpenXR.
const RIGHT := "right_hand"
const LEFT := "left_hand"
const POINT := Vector3(0.25, 1.15, -0.32)
const AIM := Vector3(0.0, -0.2, -1.0)
var checks := 0
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/scene-hand-motion")

class App extends "res://scripts/main.gd":
	var focused := true
	func _input_focused() -> bool: return focused
	func _head_tracked() -> bool: return true

var app: App
var room: Node3D
var scene: Node
var hand := RIGHT
var ray := [POINT, AIM.normalized()]

func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		failures.append(reason)
		printerr("FAIL: ", reason)

func _initialize() -> void: run.call_deferred()

func sample(edge: String, point: Variant = POINT, delta := .016, valid := true, palm: Variant = null) -> void:
	var down := edge != "released"
	var pointer: RefCounted = app.hand_pointers[hand]
	pointer.source = "hand"
	pointer.ray = ray
	pointer.down = down
	var input := {"source": "hand", "position": point, "tracked": true, "sample_valid": valid,
		"down": down, "pressed": edge == "pressed", "released": not down, "reference_position": palm}
	app._dispatch_hand_input({hand:input}, delta)
	app._process_sticks(Vector2.ZERO, Vector2.ZERO, delta)

func hold(point: Variant = POINT) -> void:
	sample("pressed", point)
	for i in 4: sample("held", point, .08)

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	var modern := OS.get_cmdline_user_args().has("modern")
	config.set_value("appearance", "background", "dark")
	config.set_value("ui", "language", "en")
	config.set_value("ui", "layout", "modern" if modern else "classic")
	app = App.new()
	app.settings_path = output.path_join("settings.cfg")
	config.save(app.settings_path)
	root.add_child(app)
	app.set_process(false)
	app.video.set_process(false)
	app.photo.set_process(false)
	app.report_timer.stop()
	app.recent_menu.dismiss()
	app.video_menu.dismiss()
	app.photo_menu.dismiss()
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, Vector3.UP * 1.6)
	check(app.ui_prefs.modern() == modern, "Fixture layout")
	scene = app.scene_import
	scene.set_process(false)
	room = Node3D.new()
	scene.add_child(room)
	var floor_mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(26, 1, 26)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	floor_mesh.mesh = mesh
	floor_mesh.position.y = -0.5
	room.add_child(floor_mesh)
	scene._root = room
	scene._shown = true
	scene.motion.attach(room, floor_mesh.get_aabb())
	scene.set_stance("walk")
	var deadline := Time.get_ticks_msec() + 5000
	while not scene.motion.prepared and Time.get_ticks_msec() < deadline: await process_frame
	check(scene.motion.prepared, "Test floor preparation completed")
	app._scene_move_hint_until = Time.get_ticks_msec() + 6000
	app._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.016)
	walk()
	fly()
	if DisplayServer.get_name() != "headless":
		await render_feedback()
	app.queue_free()
	await process_frame
	await process_frame
	print("Scene hand motion: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func walk() -> void:
	hand = LEFT
	hold()
	check(scene.motion.capture_hand() == LEFT, "Left hand can aim by default")
	sample("released")
	check(not room.position.is_zero_approx() and not app.video_menu.visible, "Left hand can land by default")
	scene.home()
	app.controller_bindings.pinch_hand = RIGHT
	hold()
	check(app._scene_pinch.hand.is_empty() and app._active_menu() == null, "Non-picture hand cannot move")
	sample("released")
	app.controller_bindings.restore_all()
	hand = RIGHT
	sample("pressed")
	check(not app.video_menu.visible and not app._scene_pinch.aiming, "No menu or arc on pinch down")
	check(app._scene_move_caption().contains("Hold a pinch"), "Hand hint instead of stick hint")
	sample("released", POINT, .12)
	check(app.video_menu.visible and room.position.is_zero_approx(), "Short pinch opens controls without moving")
	var scenery: Dictionary = app.video_menu._buttons.filter(func(button): return button.target == app.video_menu.SCENERY)[0]
	ray = [POINT, POINT.direction_to(scenery.node.global_position)]
	hold()
	check(app.scenery_menu.visible and app._scene_pinch.hand.is_empty() and scene.motion.capture_hand().is_empty(), "Scene button opens its panel without starting movement")
	sample("released")
	app.scenery_menu.dismiss()
	app.video_menu.dismiss()
	ray = [POINT, AIM.normalized()]
	sample("pressed")
	check(app._scene_pinch.hand == RIGHT, "New pinch after closing controls belongs to movement")
	for i in 4: sample("held", POINT, .08)
	check(app._scene_pinch.aiming and scene.motion.capture_hand() == RIGHT, "Long pinch takes the arc")
	app._dispatch_hand_input({RIGHT:{"down":true, "source":"hand", "tracked":true, "sample_valid":true, "position":POINT},
		LEFT:{"pressed":true, "down":true, "source":"hand", "tracked":true, "sample_valid":true, "position":-POINT}})
	check(app._scene_pinch.hand == RIGHT and not app.pinch_reach.scaling(), "Second pinch cannot steal the arc or scale the screen")
	app._update_controller_feedback(.016)
	check(scene.motion.capture_hand() == RIGHT and scene.motion._visuals[RIGHT].root.visible, "Arc survives feedback without controller pose")
	var initial: Vector3 = scene.motion.ray_hit(ray[0], ray[1]).position
	ray = [POINT, Vector3(.3, -.3, -1).normalized()]
	sample("held")
	var end: Vector3 = scene.motion.ray_hit(ray[0], ray[1]).position
	check(not initial.is_equal_approx(end) and room.position.is_zero_approx(), "Changing aim only previews")
	sample("released")
	check(room.position.is_equal_approx(-end) and not app.video_menu.visible, "Release uses the latest target without a menu click")
	scene.home()
	hold()
	ray = [POINT, -POINT.normalized()]
	sample("held")
	check(scene.motion.capture_hand().is_empty(), "Aim at feet cancels preview")
	sample("released")
	check(room.position.is_zero_approx(), "No landing at feet")
	ray = [Vector3(18, 1, 0), AIM.normalized()]
	hold()
	sample("released")
	check(room.position.is_zero_approx(), "Invalid target never lands")
	ray = [POINT, AIM.normalized()]
	hold()
	sample("held", POINT, .016, false)
	sample("held")
	sample("released")
	check(room.position.is_zero_approx() and not app.video_menu.visible, "Cached ray after tracking gap cannot land or tap")
	hold()
	app.focused = false
	sample("held")
	app.focused = true
	sample("released")
	check(room.position.is_zero_approx() and scene.motion.capture_hand().is_empty(), "No commit after focus loss")
	hold()
	app.hand_pointers[hand].space_aim = "held"
	sample("released")
	app.hand_pointers[hand].space_aim = ""
	check(room.position.is_zero_approx(), "A briefly retained native aim is not a live release")
	eye_walk()

func eye_walk() -> void:
	var eye := app.xr_camera.global_position
	app.gaze_pinch._driving[hand] = true
	# The hand's ordinary drag ray stays locked on the first spot throughout.
	ray = [eye, Vector3(0, -1.6, -4).normalized()]
	app.gaze_pinch.ray = ray
	hold()
	var ring: Node3D = scene.motion._visuals[hand].ring
	check(absf(ring.global_position.z + 4.0) < .05, "Gaze starts at the looked-at floor point")
	app.gaze_pinch.ray = [eye, Vector3(1.5, -1.6, -3).normalized()]
	sample("held")
	var preview := ring.global_position
	check(absf(preview.x - 1.5) < .05 and absf(preview.z + 3.0) < .05 and room.position.is_zero_approx(),
		"Moving the eyes alone updates the preview, never the viewer")
	sample("held", POINT + Vector3.LEFT * .2)
	sample("held", null)
	check(app._scene_pinch.aiming and ring.global_position.is_equal_approx(preview),
		"A valid system pinch still aims when the hand shifts or drops into the lap")
	sample("released", null)
	check(room.position.distance_to(Vector3(-1.5, 0, 3)) < .05, "Release lands at the new gaze target, not the locked ray")
	scene.home()
	hold(null)
	app.gaze_pinch.ray = [eye, Vector3.DOWN]
	sample("held", null)
	check(scene.motion.capture_hand().is_empty(), "Looking at the feet removes the old landing ring")
	sample("released", null)
	check(room.position.is_zero_approx() and not app.video_menu.visible, "The cancelled target cannot land or open controls")
	app.gaze_pinch.ray = ray
	hold()
	app.gaze_pinch._gaze_gap = .05
	sample("held")
	check(app._scene_pinch.aiming, "A blink does not discard a held pinch")
	sample("released")
	check(room.position.is_zero_approx(), "Releasing during a blink never lands on a cached gaze")
	app.gaze_pinch._gaze_gap = 0.0
	hold()
	app.gaze_pinch.ray = null
	sample("held")
	app.gaze_pinch.ray = ray
	sample("released")
	check(room.position.is_zero_approx() and not app._scene_pinch.aiming, "No fallback to hand aim after eye tracking expires")
	scene.home()
	scene.set_stance("sit")
	scene.set_stance("walk")
	app.gaze_pinch.ray = [eye, Vector3(0, -scene.eye_height(), -3).normalized()]
	hold()
	sample("released")
	check(absf(room.position.z - 3.0) < .05, "Eye aiming follows the raised floor of a seated viewer")
	scene.set_stance("stand")
	scene.set_stance("walk")
	app.gaze_pinch._driving.clear()
	app.gaze_pinch.ray = null
	scene.home()
	ray = [POINT, AIM.normalized()]

func fly() -> void:
	scene.set_stance("fly")
	app.controller_bindings.pinch_hand = LEFT
	hand = LEFT
	app.gaze_pinch._driving[hand] = true
	app.gaze_pinch.ray = [app.xr_camera.global_position, Vector3.DOWN]
	hold()
	check(app._scene_pinch.flying and app._scene_pinch._indicator.visible, "Left-hand preference and visible flight indicator")
	app.gaze_pinch.ray = [app.xr_camera.global_position, Vector3.LEFT]
	sample("held", POINT + Vector3.FORWARD * .039)
	check(room.position.is_zero_approx(), "Resting pinch and four-centimetre dead zone")
	sample("held", POINT + Vector3.FORWARD * .095, .1)
	var speed: float = scene.motion.fly_speed
	check(room.position.is_equal_approx(Vector3.BACK * speed * .05), "Looking left still flies along the head at half speed")
	app.gaze_pinch.ray = null
	var before := room.position
	sample("held", POINT + Vector3(.22, 0, -.2), .1)
	check(room.basis.is_equal_approx(Basis.IDENTITY) and is_equal_approx(room.position.z - before.z, speed * .1), "Full speed is capped and lateral drift cannot turn")
	before = room.position
	sample("held")
	check(before.is_equal_approx(room.position), "Neutral stops immediately")
	app.xr_camera.rotation.x = .4
	sample("held", POINT + Vector3.BACK * .15, .1)
	check(room.position.y > before.y and room.position.z < before.z, "Pulling reverses along the new head pitch")
	app.xr_camera.rotation.x = 0.0
	before = room.position
	sample("released")
	check(room.position == before and not app._scene_pinch._indicator.visible and not app.video_menu.visible, "Release stops and hides feedback")
	app.gaze_pinch._driving.clear()
	scene.home()
	hold()
	for i in 4: sample("held", POINT + Vector3.RIGHT * .12)
	sample("held", POINT + Vector3.FORWARD * .18)
	check(is_equal_approx(room.rotation.y, PI / 6.0) and room.position.is_zero_approx(), "One 30 degree snap per pinch, no travel after a turn")
	sample("released")
	hold()
	sample("held", POINT + Vector3.LEFT * .12)
	sample("released")
	check(room.basis.is_equal_approx(Basis.IDENTITY), "New pinch turns back")
	hold()
	sample("held", POINT + Vector3.FORWARD * .12)
	before = room.position
	sample("held", null)
	sample("held", POINT + Vector3.FORWARD * .12)
	sample("released")
	check(before == room.position and app._scene_pinch.hand.is_empty(), "Lost hand position stops flight until a new pinch")
	hold(null)
	sample("held", POINT + Vector3.FORWARD * .12)
	sample("released")
	check(before == room.position, "Eye-only pinch never invents a hand position")
	sample("pressed", POINT, .01, true, POINT)
	sample("held", null, .31, true, POINT)
	sample("held", null, .1, true, POINT + Vector3.FORWARD * .15)
	check(room.position.z > before.z, "Tracked palm drives flight even when fingertips overlap")
	before = room.position
	app._show_player_menu()
	sample("released")
	check(before == room.position and not app._scene_pinch._indicator.visible, "Menu interrupts flight")
	app.video_menu.dismiss()
	hold()
	scene.set_stance("walk")
	sample("held")
	sample("released")
	check(before == room.position and not app._scene_pinch.aiming, "Switching modes cannot turn flight into a landing")

func render_feedback() -> void:
	scene.home()
	scene.set_stance("fly")
	app._scene_move_hint_until = 0
	app.xr_camera.current = true
	var start := Vector3(-.12, 1.4, -.45)
	hold(start)
	for item in [["hover", Vector3.ZERO], ["forward", Vector3.FORWARD * .15]]:
		sample("held", start + item[1])
		await process_frame
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		check(frame.save_png(output.path_join("flight-%s.png" % item[0])) == OK, "Rendered flight feedback")
	sample("released")
