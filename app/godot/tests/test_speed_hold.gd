extends SceneTree
## Hold to speed up: a bound key or combination plays faster while it stays down and gives the
## viewer's own speed back on release, whatever path swallowed that release.
const SpeedHold := preload("res://scripts/speed_hold.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Library := preload("res://scripts/library_menu.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var speeds: Array = []
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func set_mpv_speed(_id: int, value: float) -> bool: speeds.append(value); return true

## Free movement in a scene: the sticks walk, a trigger in the open calls the controls.
class Walk extends RefCounted:
	var interaction := "move"
	var pushes := 0
	func suspend() -> void: pass
	func cancel_pointer(_hand: String) -> void: pass
	func poll_sticks(left: Vector2, right: Vector2, _delta: float) -> void:
		if left != Vector2.ZERO or right != Vector2.ZERO: pushes += 1

class InputMain extends "res://scripts/main.gd":
	var focused := true
	var walk: Walk
	func _move_host() -> Object: return walk
	func _move_pose(_hand: String) -> Variant: return Transform3D(Basis.IDENTITY, Vector3(0, 1.5, -0.5))
	func _ray(_hand: String) -> Variant: return [Vector3(0, 1.6, 0), Vector3(3, 0, -1).normalized()]
	func _head_pose() -> Variant: return Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	func _input_focused() -> bool: return focused

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func near(a: float, b: float) -> bool: return absf(a - b) < 0.001

func _initialize() -> void: call_deferred("run")

func push(main: Node3D, hand: String, stick: Vector2, frames: int = 1) -> void:
	for frame in frames:
		main._process_sticks(stick if hand == "left_hand" else Vector2.ZERO, stick if hand == "right_hand" else Vector2.ZERO, 0.02)
		main._tick_speed_hold()

func let_go(main: Node3D, hand: String) -> void:
	for input in ["trigger_click", "grip_click"]: main._on_controller_release(input, hand)
	push(main, hand, Vector2.ZERO)

## The default combination works without any key of the viewer's own, and leaves grip and trigger alone.
func stock_combination(main: Node3D, video: Node3D, menu: Node3D) -> void:
	var keys: RefCounted = main.controller_bindings
	var up := Vector2(0.1, 0.95)
	video.set_playback_speed(1.25)
	for custom in [false, true]:
		keys.restore_all()
		if custom: keys.assign("add_bookmark", Bindings.bind("left_hand", "ax_button", Bindings.MODIFIERS), true)
		check(keys.overrides.is_empty() != custom, "With and without keys of the viewer's own")
		for geometry in [0, 1]:
			video.geometry = geometry; video._apply_geometry()
			for hand in Bindings.HANDS:
				for order in [["grip_click", "trigger_click"], ["trigger_click", "grip_click"]]:
					var place := "%s %s geometry %d custom %s" % [hand, order[0], geometry, custom]
					push(main, hand, Vector2.ZERO)
					var volume: float = video.audio_volume; var zoom: float = video.view_zoom
					for input in order: main._on_controller_button(input, hand)
					push(main, hand, Vector2.ZERO)
					check(not main.speed_hold.active(), "Both keys alone change nothing: " + place)
					push(main, hand, up, 5)
					check(near(video.playback_speed, 2.0) and near(video.preferred_playback_speed, 1.25), "Pushed up: twice the speed: " + place)
					check(near(video.audio_volume, volume) and near(video.view_zoom, zoom), "Neither volume nor zoom moves with it: " + place)
					push(main, hand, Vector2(0.5, 0.6), 3)
					check(near(video.playback_speed, 2.0), "The thumb may wander: " + place)
					main.speed_hold.refreshed_ms -= SpeedHold.STICK_GAP_MS + 50; push(main, hand, Vector2.ZERO)
					check(near(video.playback_speed, 1.25), "Stick released: the viewer's own speed: " + place)
					push(main, hand, up, 2)
					check(near(video.playback_speed, 2.0), "And again without letting the keys go: " + place)
					main._on_controller_release(order[1], hand); push(main, hand, up, 3)
					check(near(video.playback_speed, 1.25) and near(video.audio_volume, volume) and near(video.view_zoom, zoom), "One key released ends it, and the stick waits for its centre: " + place)
					main._on_controller_release(order[0], hand); push(main, hand, Vector2.ZERO)
					check(not menu.visible, "The controls stay away: " + place)
				check(near(video.playback_speed, 1.25) and keys.is_modifier(hand, "grip_click", "video_flat") == (custom and hand == "left_hand"), "Only a combination of the viewer's own reserves the grip: " + hand)
	keys.restore_all(); video.geometry = 0; video._apply_geometry()
	# A stick already pushed was doing something else; other directions are not this combination.
	for input in Bindings.MODIFIERS: main._on_controller_button(input, "right_hand")
	push(main, "right_hand", up, 3)
	check(not main.speed_hold.active(), "The stick has to rest once with both keys down")
	push(main, "right_hand", Vector2.ZERO)
	for away in [Vector2(0.95, 0.1), Vector2(-0.95, 0.1), Vector2(0, -0.95)]:
		push(main, "right_hand", away); check(not main.speed_hold.active(), "Only up: " + str(away))
		push(main, "right_hand", Vector2.ZERO)
	let_go(main, "right_hand")
	# Trigger touched while the grip carries the picture: the move goes on, as before.
	main._on_controller_button("grip_click", "right_hand")
	var carried: bool = not main.interface_move.capture.is_empty()
	if carried: main.interface_move.capture.moved = true
	main._on_controller_button("trigger_click", "right_hand"); push(main, "right_hand", Vector2.ZERO)
	check(main.interface_move.capture.is_empty() != carried, "The trigger does not end a move")
	push(main, "right_hand", up)
	check(main.speed_hold.active() and main.interface_move.capture.is_empty(), "Pushing the stick does, and speeds up")
	let_go(main, "right_hand")
	check(near(video.playback_speed, 1.25) and not menu.visible, "Released: old speed, no controls")
	# Walking in a scene: the push speeds up instead of walking, and no controls come up.
	main.walk = Walk.new()
	push(main, "right_hand", Vector2.ZERO, 2)
	for input in Bindings.MODIFIERS: main._on_controller_button(input, "right_hand")
	push(main, "right_hand", Vector2.ZERO)
	check(not menu.visible, "Walking: the second key does not call the controls yet")
	push(main, "right_hand", up, 4)
	check(near(video.playback_speed, 2.0) and main.walk.pushes == 0, "Walking: faster, on the same spot")
	main._on_controller_release("trigger_click", "right_hand"); main._on_controller_release("grip_click", "right_hand")
	push(main, "right_hand", up, 3)
	check(near(video.playback_speed, 1.25) and main.walk.pushes == 0 and not menu.visible, "Released with the stick still up: no step, no controls")
	push(main, "right_hand", Vector2.ZERO, 2)
	for input in Bindings.MODIFIERS: main._on_controller_button(input, "right_hand")
	let_go(main, "right_hand")
	check(menu.visible, "Walking: both keys without a push call the controls on release")
	menu.dismiss(); main._on_controller_button("trigger_click", "right_hand")
	check(menu.visible, "Walking: the trigger alone calls them at once, as before")
	let_go(main, "right_hand"); main.walk = null
	# With the playback bar up the combination works beside it.
	push(main, "right_hand", Vector2.ZERO)
	main._on_controller_button("grip_click", "right_hand"); main._on_controller_button("trigger_click", "right_hand")
	push(main, "right_hand", Vector2.ZERO); push(main, "right_hand", up, 2)
	check(near(video.playback_speed, 2.0), "Beside the playback controls too")
	let_go(main, "right_hand"); menu.dismiss()
	check(near(video.playback_speed, 1.25), "And ends there as well")
	# A paused film has nothing to speed up, and photos have their own keys.
	video.toggle_play()
	check(not main._stock_combination("right_hand"), "Paused: the sticks keep their usual work")
	video.toggle_play()
	main.photo_active = true
	check(not main._stock_combination("right_hand"), "Not in photos")
	main.photo_active = false
	# Another action on that key, or none, ends the default for that hand only.
	check(keys.place("mute", Bindings.bind("right_hand", "stick_up", Bindings.MODIFIERS), "video_flat").ok, "The combination may be given to something else")
	check(not main._stock_combination("right_hand") and main._stock_combination("left_hand") and main.controller_bindings.is_modifier("right_hand", "grip_click", "video_flat"), "The other hand keeps the hold")
	keys.restore_all(); keys.clear(SpeedHold.ACTION, true)
	var saved := Bindings.new(); saved.restore(keys.snapshot())
	check(saved.bindings(SpeedHold.ACTION).is_empty() and not main._stock_combination("left_hand"), "Emptied keys stay empty after a restart")
	keys.restore_all(); video.set_playback_speed(1.0)

## Keys saved before the default existed are kept whole.
func saved_keys() -> void:
	var mark := Bindings.bind("left_hand", "ax_button", Bindings.MODIFIERS)
	for owner in ["turn_180_video", "mirror_video", "file_volume_up"]:
		for hand in Bindings.HANDS:
			var own := Bindings.bind(hand, "stick_up", Bindings.MODIFIERS)
			var old := {"version": 1, "bindings": {owner: [own], "add_bookmark": [mark]}}
			var keys := Bindings.new(); keys.restore(old)
			check(keys.bindings(owner) == [own] and keys.bindings("add_bookmark") == [mark], "Old keys survive: %s %s" % [owner, hand])
			check(keys.bindings(SpeedHold.ACTION).size() == 1 and keys.bindings(SpeedHold.ACTION)[0].hand != hand, "The default takes only the free hand: %s %s" % [owner, hand])
			var again := Bindings.new(); again.restore(keys.snapshot())
			check(again.bindings(owner) == [own] and again.bindings(SpeedHold.ACTION) == keys.bindings(SpeedHold.ACTION), "And the same after another restart: %s %s" % [owner, hand])
	var moved := Bindings.new()
	moved.restore({"version": 1, "bindings": {SpeedHold.ACTION: [mark], "subtitles": []}})
	check(moved.bindings(SpeedHold.ACTION) == [mark], "A key already chosen for the hold stays the only one")

func run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	check(near(SpeedHold.normalize("x"), 2.0) and near(SpeedHold.normalize(NAN), 2.0) and near(SpeedHold.normalize(9), 2.0) and near(SpeedHold.normalize(3), 3.0), "Only the offered speeds are read back")
	check(SpeedHold.label(1.5) == "1.5×" and SpeedHold.label(2.0) == "2×", "Speeds are named briefly")
	var chord := [Bindings.bind("right_hand", "stick_right", Bindings.MODIFIERS), Bindings.bind("right_hand", "ax_button"), Bindings.bind("left_hand", "ax_button")]
	check(SpeedHold.held_inputs(chord, "right_hand", {}).is_empty() and SpeedHold.held_inputs(chord, "right_hand", {"ax_button": 1}) == ["ax_button"], "The hold watches the key that started it")
	check(SpeedHold.held_inputs(chord, "right_hand", {"grip_click": 1, "trigger_click": 2}) == Bindings.MODIFIERS + ["stick_right"], "A stick binding watches its modifiers")
	var directory := ProjectSettings.globalize_path("res://../../build/output/speed-hold/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(directory)
	var video := Video.new()
	root.add_child(video); video.set_process(false)
	var host := Host.new(); video.platform = host
	video.local_uri = "file:///fast.mp4"; video.media.begin(7); video.media.state = "playing"; video.requested_play = true
	var main := InputMain.new(); main.video = video; main.settings_path = directory.path_join("settings.cfg")
	var menu := preload("res://scripts/player_menu.gd").new(); menu.state_provider = main._menu_state
	root.add_child(menu); menu.set_process(false); menu.dismiss(); main.player_menu = menu; main.video_menu = menu
	var library := Library.new()
	root.add_child(library); library.set_process(false); library.dismiss(); main.recent_menu = library
	var keys: RefCounted = main.controller_bindings
	check(keys.bindings(SpeedHold.ACTION) == Bindings.HANDS.map(func(hand): return Bindings.bind(hand, "stick_up", Bindings.MODIFIERS))
		and keys.definition(SpeedHold.ACTION).scope == "video", "Grip + trigger + stick up on either hand, in every video projection")
	stock_combination(main, video, menu)
	saved_keys()
	var page := preload("res://scripts/controls_page.gd").new(library)
	for layer in ["single", "chord"]:
		page.scene = 0; page.layer = layer
		check(page.options("right_hand", "ax_button").any(func(option): return option.value == SpeedHold.ACTION), "Offered for a plain key and for a combination: " + layer)
	for hand in Bindings.HANDS:
		keys.restore_all()
		check(keys.place(SpeedHold.ACTION, Bindings.bind(hand, "ax_button", Bindings.MODIFIERS), "video_flat").ok, "A combination can hold the speed: " + hand)
		var saved := Bindings.new(); saved.restore(keys.snapshot())
		check(saved.bindings(SpeedHold.ACTION) == keys.bindings(SpeedHold.ACTION), "The key survives a restart")
		video.set_playback_speed(1.25)
		for released in ["ax_button", "grip_click", "trigger_click"]:
			for input in ["grip_click", "trigger_click", "ax_button"]: main._on_controller_button(input, hand)
			check(near(video.playback_speed, 2.0) and near(video.preferred_playback_speed, 1.25), "Held: twice the speed, while the viewer's own speed is kept")
			check(main._playback_status_caption().get("caption", "") == "▶▶  2×", "The status line names the held speed")
			main._tick_speed_hold()
			check(near(video.playback_speed, 2.0), "It lasts as long as the keys stay down")
			main._on_controller_release(released, hand); main._tick_speed_hold()
			check(near(video.playback_speed, 1.25) and not main.speed_hold.active(), "Letting go of any of its keys gives the old speed back: " + released)
			for input in ["ax_button", "trigger_click", "grip_click"]: main._on_controller_release(input, hand)
	keys.restore_all()
	check(keys.place(SpeedHold.ACTION, Bindings.bind("right_hand", "ax_button"), "video_flat").ok, "A plain key can hold it too")
	main._on_controller_button("ax_button", "right_hand")
	check(near(video.playback_speed, 2.0), "Plain key: faster at once")
	main.focused = false; main._tick_speed_hold()
	check(near(video.playback_speed, 1.25), "A system menu ends the hold")
	main.focused = true; main._on_controller_release("ax_button", "right_hand")
	main._on_controller_button("ax_button", "right_hand")
	video.set_playback_speed(0.75); main._on_controller_release("ax_button", "right_hand"); main._tick_speed_hold()
	check(near(video.playback_speed, 0.75), "A speed chosen in the menu meanwhile stays")
	main._on_controller_button("ax_button", "right_hand"); video.toggle_play(); main._tick_speed_hold()
	check(near(video.playback_speed, 0.75) and not main.speed_hold.active(), "Pausing ends the hold")
	main._on_controller_release("ax_button", "right_hand")
	check(main._shortcut_block_reason(SpeedHold.ACTION) == "speed_unavailable", "A paused film has nothing to speed up")
	video.toggle_play()
	main._on_controller_button("ax_button", "right_hand")
	video.local_uri = "file:///next.mp4"; video.playback_speed = video.preferred_playback_speed
	host.speeds.clear(); main._on_controller_release("ax_button", "right_hand"); main._tick_speed_hold()
	check(host.speeds.is_empty() and not main.speed_hold.active(), "The next film opened meanwhile is left alone")
	video.captures.recording = {"start_us": 0, "end_us": 1000}
	main._on_controller_button("ax_button", "right_hand")
	check(near(video.playback_speed, 0.75) and not video.captures.recording.is_empty(), "Recording needs normal speed: the key does not cut it short")
	video.captures.recording = {}; main._on_controller_release("ax_button", "right_hand")
	# A stick direction: held as long as it stays pushed.
	keys.restore_all()
	check(keys.place(SpeedHold.ACTION, Bindings.bind("right_hand", "stick_right", Bindings.MODIFIERS), "video_flat").ok, "A combination with the stick can hold it")
	for input in Bindings.MODIFIERS: main._on_controller_button(input, "right_hand")
	for step in 3:
		main._apply_stick_actions(main.stick_controls.poll_mapped(Vector2.ZERO, Vector2(0.95, 0.0), main._axis_binding), 1.0 / 72.0)
		if step == 0 and not main.speed_hold.active():
			main._apply_stick_actions(main.stick_controls.poll_mapped(Vector2.ZERO, Vector2.ZERO, main._axis_binding), 1.0 / 72.0)
		main._tick_speed_hold()
	check(near(video.playback_speed, 2.0), "Pushed stick: faster")
	main.speed_hold.refreshed_ms -= SpeedHold.STICK_GAP_MS + 50; main._tick_speed_hold()
	check(near(video.playback_speed, 0.75), "Stick back at the centre: the old speed")
	for input in Bindings.MODIFIERS: main._on_controller_release(input, "right_hand")
	# The held speed is one setting.
	library.settings_provider = main._library_settings if main.has_method("_library_settings") else Callable()
	main._on_setting_changed(SpeedHold.KEY, 3.0)
	check(near(SpeedHold.load_rate(main.settings), 3.0), "The held speed is saved")
	keys.restore_all(); keys.place(SpeedHold.ACTION, Bindings.bind("right_hand", "ax_button"), "video_flat")
	main._on_controller_button("ax_button", "right_hand")
	check(near(video.playback_speed, 3.0) and main._playback_status_caption().get("caption", "") == "▶▶  3×", "And used by the next hold")
	main._on_controller_release("ax_button", "right_hand"); main._tick_speed_hold()
	library.visible = true; library.section = library.Section.SETTINGS; library.tab = library.VIDEO_TAB; library.refresh()
	check(library.rows.any(func(row): return row.get("key") == SpeedHold.KEY and row.choices.size() == 3 and not str(row.get("info", "")).is_empty()), "Settings > Video offers the held speed and says where its key is chosen")
	print("SPEED HOLD checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(1 if not failures.is_empty() else 0)
