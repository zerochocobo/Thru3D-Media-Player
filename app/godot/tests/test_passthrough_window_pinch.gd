extends SceneTree
## Drawing a passthrough window with a bare hand: the controller route sends the trigger to the
## window itself, but a pinch reaches main.gd as a pointer press. It must draw, finish on release and
## never take the picture; the palm-up menu gesture cancels, since a bare hand has no B.
const Main := preload("res://scripts/main.gd")
const PassthroughWindow := preload("res://scripts/passthrough_window.gd")
var checks := 0
var failures: Array[String] = []

class FakeWindow extends PassthroughWindow:
	var calls: Array = []
	func press(hand: String, _origin: Vector3, _direction: Vector3) -> bool:
		calls.append(["press", hand]); draw_hand = hand; return true
	func release(hand: String, _head: Variant) -> bool:
		calls.append(["release", hand]); draw_hand = ""; stage = "shown"; return false
	func cancel_draw() -> bool:
		calls.append(["cancel"]); stage = ""; return false

class RoutingMain extends Main:
	var grabs := 0
	func _ray(_hand: String) -> Variant: return [Vector3.ZERO, Vector3.FORWARD]
	func _begin_grab(_hand: String, _keep_controls: bool = false) -> void: grabs += 1
	func _update_background() -> void: pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var app := RoutingMain.new(); app.settings_path = "user://window_pinch_%d.cfg" % Time.get_ticks_usec()
	root.add_child(app); app.set_process(false)
	app.recent_menu.dismiss(); app.photo_menu.dismiss(); app.video_menu.dismiss()
	app.video.local_uri = "file:///clip.mp4"
	app.video.media.state = "playing"
	var window := FakeWindow.new(); app.passthrough_window = window
	window.stage = "drawing"; window.kind = "plane"
	app._on_pointer_button("trigger_click", "right_hand")
	check(window.calls == [["press", "right_hand"]] and app.grabs == 0, "A pinch while drawing starts the window, not a picture grab")
	app._on_pointer_release("trigger_click", "left_hand")
	check(window.calls.size() == 1, "The other hand letting go does not finish the window")
	app._on_pointer_release("trigger_click", "right_hand")
	check(window.calls.back() == ["release", "right_hand"] and window.shown(), "Letting the pinch go finishes the window")
	window.calls.clear(); window.stage = "drawing"
	app._on_pointer_button("menu_button", "left_hand")
	check(window.calls == [["cancel"]] and not window.drawing(), "The menu gesture cancels drawing")
	window.calls.clear()
	app._on_pointer_button("trigger_click", "right_hand")
	check(window.calls.is_empty() and app.grabs == 1, "With no window being drawn, a pinch is the picture's again")
	app.video.media.state = "closed"
	app.video.local_uri = ""
	app.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Passthrough window pinch: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
