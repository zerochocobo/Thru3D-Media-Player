extends "res://scripts/main.gd"
## The real player for tests of holding a button down. press() and let_go() go in where the headset's
## input does, for each thing that can point: a pinch is no controller button, and a menu that asks
## only about the trigger takes it for released.
const EYE := Vector3(0, 1.6, 0)
const HAND := "right_hand"
const WAYS := ["controller", "hand", "eyes", "mouse"]
var head := Transform3D(Basis.IDENTITY, EYE)
var aim: Array = [EYE, Vector3.FORWARD]
func _input_focused() -> bool: return true
func _head_tracked() -> bool: return true
func _head_pose() -> Variant: return head
func _ray(_hand: String) -> Variant: return aim
func _controller_allowed(_hand: String) -> bool: return true

static func start(tree: SceneTree, name: String) -> Node3D:
	var app: Node3D = load("res://tests/pressing_app.gd").new()
	app.settings_path = "user://%s_%d.cfg" % [name, Time.get_ticks_usec()]
	# The modern menus unless the test is run with "classic".
	var saved := ConfigFile.new()
	saved.set_value("ui", "layout", "classic" if "classic" in OS.get_cmdline_user_args() else "modern")
	saved.save(app.settings_path)
	tree.root.add_child(app); app.set_process(false)
	if app.input_visuals: app.input_visuals.free(); app.input_visuals = null
	app.recent_menu.dismiss(); app.photo_menu.dismiss(); app.video_menu.dismiss()
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, EYE)
	return app

## The background seats the viewer and moves the menus once it is up: waits until this one stays put.
func settle(menu: Node3D) -> void:
	var still := 0
	var seen := Transform3D()
	while still < 30:
		await get_tree().process_frame
		still = still + 1 if menu.global_transform == seen else 0
		seen = menu.global_transform

func aim_at(menu: Node3D, id: int) -> bool:
	for button in menu._buttons:
		if button.target != id: continue
		aim = [EYE, (button.node.global_position - EYE).normalized()]
		return true
	return false

func press(way: String) -> void:
	var slot := HAND + "/trigger_click"
	match way:
		"controller": _on_controller_button("trigger_click", HAND)
		"mouse":
			mouse_pointer.owning = true
			external_input.held["mouse:1"] = slot
			_apply_external([{"slot": slot, "pressed": true}] as Array[Dictionary])
		_:
			if way == "eyes":
				gaze_pinch.state = gaze_pinch.ON; gaze_pinch._gaze_reported = true
				gaze_pinch._driving = {"left_hand": true, "right_hand": true}; gaze_pinch._minute = gaze_pinch._fresh_minute()
			hand_pointers[HAND].source = "hand"; hand_pointers[HAND].down = true; hand_pointers[HAND].ray = aim
			_dispatch_hand_input({HAND: {"pressed": true, "down": true, "source": "hand", "tracked": true}})

func let_go(way: String) -> void:
	var slot := HAND + "/trigger_click"
	match way:
		"controller": _on_controller_release("trigger_click", HAND)
		"mouse":
			external_input.held.erase("mouse:1")
			_apply_external([{"slot": slot, "pressed": false}] as Array[Dictionary])
			mouse_pointer.owning = false
		_:
			hand_pointers[HAND].down = false
			_dispatch_hand_input({HAND: {"released": true, "down": false, "source": "hand", "tracked": true}})
			hand_pointers[HAND].source = "none"
			gaze_pinch._driving = {}
