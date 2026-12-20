extends SceneTree

const Controls := preload("res://scripts/player_stick_controls.gd")
const Main := preload("res://scripts/main.gd")
var failures: Array[String] = []
var checks := 0

# This suite verifies cardinal dispatch; release/decoder behavior is covered by test_seek_feedback.
class DispatchMain extends "res://scripts/main.gd":
	func _begin_stick_seek(_hand: String, _input: String, step: int, _id: String = "") -> void:
		video.calls.append(["seek", step])

class Reader extends "res://scripts/photo_display.gd":
	var turns := []
	func navigate(direction: int) -> bool:
		turns.append(direction)
		return true

class Trace extends Node3D:
	var calls: Array = []
	var geometry := 1
	var view_zoom := 0.0
	var local_uri := "file:///stick-fixture.mp4"
	var media := {"session_id": 1}
	func space_locked_view() -> bool: return false
	func seek_relative(delta: int) -> bool:
		calls.append(["seek", delta])
		return true
	func change_volume(delta: float) -> bool:
		calls.append(["volume", delta])
		return true
	func cycle_audio_track(direction: int) -> bool:
		calls.append(["audio_track", direction])
		return true
	func toggle_mute() -> bool:
		calls.append(["mute"])
		return true
	func cycle_subtitle_track(direction: int) -> bool:
		calls.append(["subtitle", direction])
		return true
	func toggle_eye_order() -> bool:
		calls.append(["swap_eyes"])
		return true
	func zoom_view(amount: float) -> void:
		view_zoom += amount
		calls.append(["zoom", amount])

func check(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures.append(message)

func _initialize() -> void:
	var main := DispatchMain.new()
	var video := Trace.new()
	main.video = video
	var controls := Controls.new()
	for stick in [Vector2(.8, .6), Vector2(-.6, -.8), Vector2(.7, .7)]:
		controls.poll(Vector2.ZERO, Vector2.ZERO)
		main._apply_stick_actions(controls.poll(stick, stick))
	check(video.calls.is_empty(), "Diagonals on either stick do nothing: no eye swap, no subtitle switch")
	check(Controls.cardinal(.7, .3) and Controls.cardinal(-.65, -.2) and not Controls.cardinal(.9, .5) and not Controls.cardinal(.55, 0), "A slightly tilted firm push counts; a diagonal or a light push does not")
	controls.poll(Vector2.ZERO, Vector2.ZERO)
	main._apply_stick_actions(controls.poll(Vector2.ZERO, Vector2(-.99, 0)))
	check(video.calls.back() == ["seek", -10000], "Centered then left resumes ordinary seek")
	controls.poll(Vector2.ZERO, Vector2.ZERO)
	main._apply_stick_actions(controls.poll(Vector2(0, .99), Vector2(.99, 0)))
	check(video.calls.slice(-2) == [["volume", 10.0], ["seek", 10000]], "Two hands dispatch independently")
	for _sample in 100:
		main._apply_stick_actions(controls.poll(Vector2(0, .99), Vector2(.99, 0)))
	check(video.calls.size() == 3, "Holding both sticks cannot repeat commands every XR frame")
	var cases := [[Vector2(.99, 0), Vector2.ZERO, ["seek", 10000]],
		[Vector2(-.99, 0), Vector2.ZERO, ["seek", -10000]],
		[Vector2(0, .99), Vector2.ZERO, ["volume", 10.0]],
		[Vector2(0, -.99), Vector2.ZERO, ["volume", -10.0]],
		[Vector2.ZERO, Vector2(.99, 0), ["seek", 10000]],
		[Vector2.ZERO, Vector2(0, -.99), ["volume", -10.0]]]
	for sample in cases:
		controls.poll(Vector2.ZERO, Vector2.ZERO)
		main._apply_stick_actions(controls.poll(sample[0], sample[1]))
		check(video.calls.back() == sample[2], "Cardinal action reaches actual main controller: %s" % [sample[2]])
	controls.poll(Vector2.ZERO, Vector2.ZERO)
	check(controls.poll(Vector2(.4, .2), Vector2(.5, .1)).is_empty(), "Deadzone cannot produce an action")
	check(controls.poll(Vector2(NAN, 0), Vector2(INF, 0)).is_empty(), "Invalid tracking axes cannot control playback")
	# Immersive views: the right stick's up/down zooms every frame (no latch), sideways still seeks.
	controls = Controls.new()
	video.calls.clear()
	for _frame in 3:
		main._apply_stick_actions(controls.poll(Vector2.ZERO, Vector2(0.1, 0.9), true), 0.5)
	check(video.calls.size() == 3 and video.calls.all(func(c): return c[0] == "zoom" and c[1] > 0.0), "Right stick up zooms in continuously: %s" % [video.calls])
	main._apply_stick_actions(controls.poll(Vector2.ZERO, Vector2(0.99, 0.1), true))
	check(video.calls.back()[0] == "zoom", "Zooming stays zoom until the stick returns to center")
	controls.poll(Vector2.ZERO, Vector2.ZERO, true)
	main._apply_stick_actions(controls.poll(Vector2.ZERO, Vector2(0, -0.9), true), 0.5)
	check(video.calls.back()[0] == "zoom" and video.calls.back()[1] < 0.0, "Right stick down zooms out")
	controls.poll(Vector2.ZERO, Vector2.ZERO, true)
	main._apply_stick_actions(controls.poll(Vector2.ZERO, Vector2(0.99, 0), true))
	check(video.calls.back() == ["seek", 10000], "Sideways still seeks in immersive views")
	controls.poll(Vector2.ZERO, Vector2.ZERO)
	main._apply_stick_actions(controls.poll(Vector2(0, 0.99), Vector2.ZERO, true))
	check(video.calls.back() == ["volume", 10.0], "The left stick keeps the volume in immersive views")
	controls.poll(Vector2.ZERO, Vector2.ZERO, true)
	main._apply_stick_actions(controls.poll(Vector2(-0.99, 0), Vector2(0.99, 0), true))
	check(video.calls.slice(-2) == [["seek", -10000], ["seek", 10000]], "Immersive playback keeps the shared 10s step on both hands")
	# Mapped continuous actions must release per hand on neutral, then allow another
	# direction or a discrete action without erasing the other hand's held action.
	controls = Controls.new()
	var resolver := func(hand: String, input: String) -> Dictionary:
		return {"operation": "shortcut", "id": hand + "/" + input, "continuous": input in ["stick_up", "stick_down"]}
	for direction in [1.0, -1.0, 1.0]:
		controls.poll_mapped(Vector2.ZERO, Vector2.ZERO, resolver)
		var actions := controls.poll_mapped(Vector2(0, direction), Vector2(0, direction), resolver)
		check(actions.size() == 2 and actions.all(func(action): return signf(action.amount) == direction), "Both mapped sticks resume the new direction after recenter")
	controls.poll_mapped(Vector2.ZERO, Vector2(0, 1), resolver)
	check(not controls.mapped_continuous.has("left") and controls.mapped_continuous.has("right"), "Neutral releases only its own hand's continuous action")
	var left_seek := controls.poll_mapped(Vector2(1, 0), Vector2(0, 1), resolver)
	check(left_seek.size() == 2 and left_seek[0].id == "left_hand/stick_right" and left_seek[1].id == "right_hand/stick_up", "A centered hand can seek while the other hand keeps zooming")
	controls.suspend()
	check(controls.poll_mapped(Vector2(0, -1), Vector2(0, -1), resolver).is_empty(), "Pointer capture still blocks held mapped sticks until recenter")
	check(controls.active_hands.is_empty(), "Blocked latches cannot keep controller feedback awake")
	controls.poll_mapped(Vector2.ZERO, Vector2.ZERO, resolver)
	controls.poll_mapped(Vector2(0, 1), Vector2(0, -1), resolver)
	check(controls.active_hands.has("left") and controls.active_hands.has("right"), "Accepted mapped actions mark both physical hands active")
	controls.poll_mapped(Vector2.ZERO, Vector2(NAN, 0), resolver)
	check(controls.active_hands.is_empty(), "Neutral or invalid axes clear held activity per hand")
	controls = Controls.new()
	controls.poll(Vector2(.6, .6), Vector2(.6, .6), true)
	check(not controls.active_hands.has("left"), "An unassigned left diagonal has no activity even above the radial deadzone")
	controls.suspend(); controls.poll(Vector2.ZERO, Vector2.ZERO, true)
	controls.poll(Vector2(0, 1), Vector2(1, 0), true)
	check(controls.active_hands.has("left") and controls.active_hands.has("right"), "Fast-path volume and seek hold the correct hands active")
	controls.poll(Vector2.ZERO, Vector2.ZERO, true)
	check(controls.active_hands.is_empty(), "Recenter releases fast-path controller activity")
	main.video = null
	var reader := Reader.new()
	main.photo = reader; main.photo_active = true
	reader.gallery.mode = reader.Gallery.Layout.MAGAZINE
	for rtl in [false, true]:
		reader.magazine.right_to_left = rtl
		for mapped in [false, true]:
			reader.turns.clear()
			main.controller_bindings.overrides = {"play":[]} if mapped else {}
			for stick in [Vector2.LEFT, Vector2.RIGHT]:
				controls.poll(Vector2.ZERO, Vector2.ZERO)
				main._apply_stick_actions(controls.poll_mapped(Vector2.ZERO,stick,main._axis_binding) if mapped else controls.poll(Vector2.ZERO,stick,true))
			check(reader.turns == ([1,-1] if rtl else [-1,1]), "Default stick follows reading order, RTL=%s mapped=%s" % [rtl,mapped])
	main.controller_bindings.overrides = {"photo_next":[main.ControllerBindings.bind("left_hand","stick_right")]}
	check(main._axis_binding("left_hand","stick_right").id == "photo_next" and main._axis_binding("right_hand","stick_left").id == "photo_previous","Custom photo bindings remain literal")
	main.controller_bindings.overrides.clear()
	reader.gallery.mode = reader.Gallery.Layout.SINGLE
	check(main._axis_binding("right_hand","stick_right").id == "photo_next","Saved RTL does not reverse normal photos")
	# The off-tree reader never runs _ready() to adopt this node.
	reader.portrait_model.free()
	reader.free()
	main.free()
	video.free()
	for failure in failures:
		push_error(failure)
	print("Player stick host checks: %s (%d)" % ["passed" if failures.is_empty() else "failed", checks])
	quit(0 if failures.is_empty() else 1)
