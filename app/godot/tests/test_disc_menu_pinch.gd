extends SceneTree
## A bare-hand pinch presses a disc's menu the way a controller trigger does. The controller route
## asks the disc menu before anything else; a pinch reaches main.gd as a pointer press instead.
const Main := preload("res://scripts/main.gd")
var checks := 0
var failures: Array[String] = []

class RoutingMain extends Main:
	var disc_presses: Array = []
	var hand_source := true
	var disc_takes := true
	func _hand_ray(_hand: String) -> bool: return hand_source
	func _disc_menu_bar_press(_hand: String) -> bool: return false
	func _disc_menu_press(hand: String) -> bool:
		disc_presses.append(hand); return disc_takes
	func _try_screen_rotation(_hand: String) -> bool: return false
	func _ray(_hand: String) -> Variant: return [Vector3.ZERO, Vector3.FORWARD]
	func _begin_grab(hand: String, _keep_controls: bool = false) -> void: _grab = {"hand": hand, "moved": false}

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var app := RoutingMain.new(); app.settings_path = "user://disc_pinch_%d.cfg" % Time.get_ticks_usec()
	root.add_child(app); app.set_process(false)
	app.recent_menu.dismiss(); app.photo_menu.dismiss(); app.video_menu.dismiss()
	app._on_pointer_button("trigger_click", "left_hand")
	check(app.disc_presses == ["left_hand"] and app._grab.is_empty(),
		"A pinch on a disc menu button presses it, with either hand, and does not take the picture")
	app.disc_presses.clear(); app.disc_takes = false
	app.video.local_uri = "file:///disc.iso"
	app.video.media.state = "playing"
	app._on_pointer_button("trigger_click", "right_hand")
	check(app.disc_presses == ["right_hand"] and not app._grab.is_empty(), "A pinch off the buttons goes on to the picture")
	app._grab = {}; app.disc_presses.clear(); app.disc_takes = true; app.hand_source = false
	app._on_pointer_button("trigger_click", "right_hand")
	check(app.disc_presses.is_empty(), "A controller's trigger asked the disc menu on its own route already")
	# Off a disc button, only a live picture may be taken. The file name
	# survives closing the movie and is not evidence that it is still open.
	app._grab = {}; app.hand_source = true; app.disc_takes = false
	app.video.media.state = "closed"
	app._on_pointer_button("trigger_click", "left_hand")
	check(app._grab.is_empty() and app.recent_menu.visible, "A pinch after closing the disc reopens the library")
	app.video.local_uri = ""
	app.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Disc menu pinch: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
