extends SceneTree
## A held pinch's own travel while the eyes point (pinch_reach.gd): toward or away from the head it
## pushes what the pinch holds, across the view it drags, and two held pinches scale the picture.
const Reach := preload("res://scripts/pinch_reach.gd")
const Gaze := preload("res://scripts/gaze_pinch.gd")
const EYE := Vector3(0, 1.6, 0)
const HEAD := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
var checks := 0
var failures: Array[String] = []

class App extends "res://scripts/main.gd":
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	var aim: Array = [Vector3(0, 1.6, 0), Vector3.FORWARD]
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _head_pose() -> Variant: return head
	func _ray(hand: String) -> Variant:
		_head_rays[hand] = true
		return aim

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: run.call_deferred()

func hand(point: Variant, pressed := false) -> Dictionary:
	return {"down": true, "pressed": pressed, "source": "hand", "tracked": true, "position": point}

func run() -> void:
	var all := func(_hand: String) -> bool: return true
	var lap := Vector3(0.15, 1.2, -0.3)
	var out: Vector3 = (lap - EYE).normalized()
	var across: Vector3 = out.cross(Vector3.UP).normalized()
	var reach := Reach.new()
	reach.update({"right_hand": hand(lap, true)}, HEAD, 1.0, all)
	reach.update({"right_hand": hand(lap + out * 0.02)}, HEAD, 1.0, all)
	check(reach.axis("right_hand") == "" and reach.pushed("right_hand") == 0.0, "Two centimetres decide nothing")
	reach.update({"right_hand": hand(lap + out * 0.04 + across * 0.01)}, HEAD, 1.0, all)
	check(reach.axis("right_hand") == "depth" and reach.pushed("right_hand") == 0.0, "Past three, mostly away from the head, the pinch is a push; it starts from here")
	reach.update({"right_hand": hand(lap + out * 0.09 + across * 0.08)}, HEAD, 1.0, all)
	check(reach.axis("right_hand") == "depth" and reach.pushed("right_hand") > 0.03, "and stays one however the hand wanders (%s)" % reach.pushed("right_hand"))
	reach.update({"right_hand": hand(null)}, HEAD, 1.0, all)
	check(reach.pushed("right_hand") == 0.0 and reach.axis("right_hand") == "depth", "A frame without joints steps nothing")
	reach.update({"right_hand": hand(lap + out * 0.05 + across * 0.08)}, HEAD, 1.0, all)
	check(reach.pushed("right_hand") < -0.02, "Back toward the head is negative")
	reach.update({"right_hand": {"down": false, "source": "hand"}}, HEAD, 1.0, all)
	check(reach.axis("right_hand") == "" and reach.hands.is_empty(), "Opening the pinch forgets it")
	reach.update({"right_hand": hand(lap, true)}, HEAD, 1.0, all)
	reach.update({"right_hand": hand(lap + across * 0.05 + out * 0.01)}, HEAD, 1.0, all)
	reach.update({"right_hand": hand(lap + across * 0.05 + out * 0.2)}, HEAD, 1.0, all)
	check(reach.axis("right_hand") == "side" and reach.pushed("right_hand") == 0.0, "Across the view first: a drag that pushes nothing")
	# A turn of the head leaves the hand's distance as it was.
	reach.cancel()
	reach.update({"right_hand": hand(lap, true)}, HEAD, 1.0, all)
	reach.update({"right_hand": hand(lap)}, Transform3D(Basis(Vector3.UP, 0.8), EYE), 1.0, all)
	check(reach.axis("right_hand") == "", "A turn of the head is no push")
	reach.cancel()
	reach.update({"right_hand": hand(lap, true)}, HEAD, 1.0, func(_hand: String) -> bool: return false)
	check(reach.hands.is_empty(), "A hand that points by itself is left alone")
	# Two hands.
	var left := Vector3(-0.15, 1.2, -0.3)
	reach.update({"right_hand": hand(lap, true), "left_hand": {"down": false, "source": "hand"}}, HEAD, 1.0, all)
	check(not reach.scaling(), "One pinch scales nothing")
	reach.update({"right_hand": hand(lap), "left_hand": hand(left, true)}, HEAD, 1.0, all)
	check(reach.scaling() and reach.spread() == 1.0, "The second pinch starts the scale at the span it finds")
	reach.update({"right_hand": hand(lap + Vector3(0.15, 0, 0)), "left_hand": hand(left)}, HEAD, 1.0, all)
	check(is_equal_approx(reach.spread(), 1.5), "Hands half as far apart again: 1.5 (%s)" % reach.spread())
	reach.update({"right_hand": hand(lap + Vector3(0.15, 0, 0)), "left_hand": {"down": false, "source": "hand"}}, HEAD, 1.0, all)
	check(reach.scaling() and reach.spread() == 1.0, "One hand lets go: still not a single pinch, and nothing scales")
	reach.update({"right_hand": hand(lap), "left_hand": hand(left, true)}, HEAD, 1.0, all)
	check(reach.spread() == 1.0, "nor when it closes again")
	reach.update({}, HEAD, 1.0, all)
	check(not reach.scaling(), "Both open ends it")

	# In the player.
	var app := App.new(); app.settings_path = "user://pinch_reach_%d.cfg" % Time.get_ticks_usec()
	root.add_child(app); app.set_process(false)
	if app.input_visuals: app.input_visuals.free(); app.input_visuals = null
	app.recent_menu.dismiss(); app.photo_menu.dismiss(); app.video_menu.dismiss()
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, EYE)
	app.gaze_pinch.state = Gaze.ON; app.gaze_pinch._gaze_reported = true
	app.gaze_pinch._driving = {"left_hand": true, "right_hand": true}
	app.gaze_pinch._minute = Gaze._fresh_minute()
	await process_frame
	var video: Node3D = app.video
	video.local_uri = "file:///reach.mp4"
	video.media.state = "playing"
	# Flat: one hand pushes the screen away, two make it larger.
	var distance: float = app._surface_distance(video)
	app._grab = {"hand": "right_hand", "start": Vector2.ZERO, "last": Vector2.ZERO, "moved": false, "start_direction": Vector3.FORWARD, "last_direction": Vector3.FORWARD}
	app.hand_pointers["right_hand"].down = true
	app.pinch_reach.update({"right_hand": hand(lap, true)}, HEAD, 1.0, all)
	app.pinch_reach.update({"right_hand": hand(lap + out * 0.04)}, HEAD, 1.0, all)
	app.pinch_reach.update({"right_hand": hand(lap + out * 0.14)}, HEAD, 1.0, all)
	app._update_grab()
	check(app._surface_distance(video) > distance + 0.5 and app._grab.moved, "A hand pushed 10 cm sends the flat screen away (%s -> %s)" % [distance, app._surface_distance(video)])
	var yaw: Vector3 = (video.global_transform * video.flat_pose).origin - EYE
	check(absf(yaw.normalized().x) < 0.01, "and turns it nowhere")
	app._grab = {}
	var scale: float = video.screen_scale
	app._dispatch_hand_input({"right_hand": hand(lap, true), "left_hand": {"down": false, "source": "hand"}})
	app._dispatch_hand_input({"right_hand": hand(lap), "left_hand": hand(left, true)})
	check(app._pinch_scaling == "on" and app._grab.is_empty(), "Two pinches off any panel scale the picture; the first one's drag is dropped")
	app._dispatch_hand_input({"right_hand": hand(lap + Vector3(0.15, 0, 0)), "left_hand": hand(left)})
	check(is_equal_approx(video.screen_scale, minf(scale * 1.5, video.SCALE_LIMITS.y)) or video.screen_scale > scale * 1.2, "Hands apart: the flat screen grows (%s -> %s)" % [scale, video.screen_scale])
	app._dispatch_hand_input({})
	check(app._pinch_scaling == "" and app._grab.is_empty(), "Opening both ends it with no tap")
	# Immersive: the same gestures change depth / zoom.
	video.geometry = 1
	var zoom: float = video.view_zoom
	app._grab = {"hand": "right_hand", "start": Vector2.ZERO, "last": Vector2.ZERO, "moved": false, "start_direction": Vector3.FORWARD, "last_direction": Vector3.FORWARD}
	app.pinch_reach.update({"right_hand": hand(lap, true)}, HEAD, 1.0, all)
	app.pinch_reach.update({"right_hand": hand(lap + out * 0.04)}, HEAD, 1.0, all)
	app.pinch_reach.update({"right_hand": hand(lap + out * 0.14)}, HEAD, 1.0, all)
	app._update_grab()
	check(video.view_zoom > zoom + 0.2, "Pushed 10 cm the immersive view goes further (%s -> %s)" % [zoom, video.view_zoom])
	app._grab = {}
	zoom = video.view_zoom
	app._dispatch_hand_input({"right_hand": hand(lap, true), "left_hand": hand(left, true)})
	app._dispatch_hand_input({"right_hand": hand(lap + Vector3(0.15, 0, 0)), "left_hand": hand(left)})
	check(app._pinch_scaling == "on" and video.view_zoom < zoom - 0.2, "Hands apart bring it nearer, as larger (%s -> %s)" % [zoom, video.view_zoom])
	app._dispatch_hand_input({})
	# On a panel two pinches are two pinches.
	var library: Node3D = app.recent_menu
	library.visible = true; library.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2)); library.refresh()
	await process_frame
	app.pinch_reach.cancel()
	app.pinch_reach.update({"right_hand": hand(lap, true), "left_hand": hand(left, true)}, HEAD, 1.0, all)
	check(not app._pinch_scale({"right_hand": hand(lap, true), "left_hand": hand(left, true)}) and app._pinch_scaling == "off", "With the library open nothing scales")
	app.pinch_reach.cancel(); app._pinch_scale({})
	# The dot under the panel: the hand toward the head brings the panel nearer.
	app._update_eye_move_handle()
	var dot: Node3D = app.eye_move_handle
	app.aim = [EYE, (dot.global_position - EYE).normalized()]
	app._update_eye_move_handle()
	app.hand_pointers["right_hand"].down = true; app.hand_pointers["right_hand"].ray = app.aim
	app._dispatch_hand_input({"right_hand": hand(lap, true)})
	check(app.interface_move.capture.get("eye_handle", false), "The dot is held")
	var far: float = library.global_position.distance_to(EYE)
	var where: Vector3 = (dot.global_position - EYE).normalized()
	app._dispatch_hand_input({"right_hand": hand(lap - out * 0.04)}); app._update_interface_move()
	app._dispatch_hand_input({"right_hand": hand(lap - out * 0.14)}); app._update_interface_move()
	check(library.global_position.distance_to(EYE) < far - 0.3, "Hand 10 cm toward the head: the panel comes nearer (%s -> %s)" % [far, library.global_position.distance_to(EYE)])
	check(rad_to_deg(where.angle_to((library.to_global(dot.local) - EYE).normalized())) < 1.0, "along the line of sight to the dot")
	video.media.state = "closed"
	video.local_uri = ""
	app.queue_free()
	await process_frame
	print("Pinch reach: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(1 if failures.size() else 0)
