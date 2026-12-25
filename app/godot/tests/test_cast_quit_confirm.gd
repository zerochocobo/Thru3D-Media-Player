extends SceneTree
## Leaving the app takes two presses. A cast without a declared length (live, or converted on the phone)
## grows while it plays, and the bar redrew itself for that every second: the popup went away before the
## second press. Args: modern.
const HostTest := preload("res://tests/test_player_menu.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")
const Actions := preload("res://scripts/app_actions.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/cast-quit")
var checks := 0
var failures: Array[String] = []
var main: Node3D
var bridge: Bridge
var now := 10000

class Bridge extends HostTest.Host:
	var state := {"active_token": 0, "pending_token": 0, "events": [], "name": "Thru3D"}
	func dlna_receiver_enable(_value: bool) -> bool: return true
	func dlna_receiver_poll() -> String: return JSON.stringify(state)
	func dlna_receiver_publish(_value: String) -> void: pass
	func dlna_receiver_finish(_token: int) -> void: pass
	func dlna_receiver_detach() -> void: pass

class InputMain extends "res://scripts/main.gd":
	var operations: Array = []
	func _ray(_hand: String) -> Variant: return null
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _on_app_action(operation: String, _menu: Node3D) -> void: operations.append(operation)

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func shown(target: int) -> bool:
	return main.video_menu._buttons.any(func(item): return item.target == target)

func press(target: int) -> void:
	var menu: Node3D = main.video_menu
	for item in menu._buttons:
		if item.target != target: continue
		var origin: Vector3 = item.node.global_position + menu.global_basis.z * 0.3
		menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
		menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
		return
	failures.append("Button %d is gone" % target)

func play(cast: bool) -> void:
	var video: Node3D = main.video
	main.video_menu.dismiss()
	video.local_uri = "http://phone/live.ts" if cast else "file:///clip.mp4"
	video.media.begin(video.media.session_id + 1); video.media.state = "playing"
	video.media.format.width = 1920; video.media.format.height = 1080
	video._apply_geometry(); video._waiting_first = false; video.requested_play = true
	video.control.duration_ms = 9000
	video.cast_token = 5 if cast else 0
	main.cast_session.token = video.cast_token; main.cast_session.enabled = cast
	bridge.state.active_token = video.cast_token
	main._show_player_menu(); main.video_menu._reset_navigation()
	step(0)
	main.video_menu.refresh()

## One second of playback: the receiver's poll and the bar's own value pass.
func step(grow_ms: int = 1000) -> void:
	main.video.control.duration_ms += grow_ms
	main.cast_session._next_poll = 0; main.cast_session.tick()
	main.video_menu.refresh_values()

func quit_twice(name: String) -> void:
	var actions: Node = main.video_menu.app_actions
	main.operations.clear()
	press(Actions.STATUS); press(Actions.QUIT)
	check(actions.armed == "quit_app", name + ": the first press asks to confirm")
	for second in 3: step()
	check(actions.armed == "quit_app" and shown(Actions.QUIT), name + ": playback leaves the question on screen")
	press(Actions.QUIT)
	check(main.operations == ["quit_app"], name + ": the second press leaves the app")
	step()
	check(actions.busy == "quit_app" and shown(Actions.QUIT), name + ": the popup stays while the app closes")
	actions.reset()

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var modern := "modern" in OS.get_cmdline_user_args()
	var config := ConfigFile.new()
	config.set_value("ui", "layout", "modern" if modern else "classic")
	config.set_value("appearance", "background", "dark"); config.set_value("ui", "language", "en")
	config.save(output.path_join("settings.cfg"))
	var viewport := SubViewport.new(); viewport.size = Vector2i(1280, 800); viewport.own_world_3d = true
	root.add_child(viewport)
	main = InputMain.new(); main.settings_path = output.path_join("settings.cfg")
	viewport.add_child(main)
	main.set_process(false); main.video.set_process(false); main.photo.set_process(false); main.report_timer.stop()
	main.video.history_enabled = false; main.photo.history_enabled = false
	main.video.mode_memory = Memory.new(output.path_join("modes.cfg"))
	main.video.recent_files = Catalog.new(output.path_join("recent.cfg"))
	bridge = Bridge.new(); main.video.platform = bridge; main.cast_session.bind(main, bridge)
	var menu: Node3D = main.video_menu
	menu.set_process(false)
	menu.app_actions.now_provider = func(): return now
	check(menu.ui_prefs.modern() == modern, "The requested layout is the one under test")

	play(false); quit_twice("Film")
	play(true); quit_twice("Growing cast")

	# Without the popup a growing length moves the bar's labels and redraws nothing.
	play(true)
	var drawn: int = menu.redraws
	var before: String = menu._duration.text
	for second in 3: step()
	check(menu.redraws == drawn, "A growing cast does not redraw the bar every second")
	check(menu._duration.text != before, "The growing length is still shown")

	# What really changes the bar waits for the popup, and only for that.
	press(Actions.STATUS); press(Actions.QUIT)
	drawn = menu.redraws
	bridge.state.has_next = true
	step()
	check(menu.redraws == drawn and menu.app_actions.armed == "quit_app", "A new Next button waits for the question")
	now += Actions.CONFIRM_MS; menu.app_actions.tick(now)
	check(not menu.app_actions.in_use(), "The question expires")
	step(0)
	check(menu.redraws == drawn + 1, "The bar catches up once the popup is gone")

	# Marks along the bar are placed by the length, so there it still counts.
	play(false)
	menu._state.bookmarks = []; menu._state.bookmark_loops = []; menu._state.timeline_points = []; menu._state.duration_ms = 5000
	var plain: Array = menu.bookmarks.key(); menu._state.duration_ms = 6000
	check(menu.bookmarks.key() == plain, "No marks: the length is not part of the drawn bar")
	menu._state.timeline_points = [{"id": "a", "position_ms": 1000}]
	var marked: Array = menu.bookmarks.key(); menu._state.duration_ms = 7000
	check(menu.bookmarks.key() != marked, "Marks move with the length")

	print("cast quit: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL ", failure)
	quit(1 if failures else 0)
