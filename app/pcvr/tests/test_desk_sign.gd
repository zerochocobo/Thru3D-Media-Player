extends SceneTree
## What the small desktop window shows while an OpenXR session runs: how to use the mouse, drawn for a few
## frames and then left alone. Needs a runtime: tests/pcvr/openxr_stand_in.py builds one without a headset.
## DESK_SIGN_WAIT=<seconds> keeps each message up for a look at the window from outside.
const I18n := preload("res://scripts/i18n.gd")

class Player extends "res://pcvr/main.gd":
	func _head_pose() -> Variant: return xr_camera.global_transform if xr_camera else null
	func _pc_present() -> bool: return true

class Bench extends "res://pcvr/desk_input.gd":
	var front := true
	func in_front() -> bool: return front
	func capture(_on: bool) -> void: pass

var checks := 0
var failed := false

func _initialize() -> void: run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST " + label)

func frames(count: int) -> void:
	for i in count: await process_frame

func hold(label: String) -> void:
	print("PCVR_DESK_SIGN showing ", label)
	var wait := OS.get_environment("DESK_SIGN_WAIT").to_float()
	if wait > 0.0: await create_timer(wait).timeout

func click(down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT; event.pressed = down; event.position = Vector2(20, 20)
	root.push_input(event)

func run() -> void:
	var xr := XRServer.find_interface("OpenXR")
	if not xr or not xr.is_initialized():
		print("PCVR_TEST no runtime"); quit(2); return
	var config := ConfigFile.new(); config.set_value("ui", "language", "zh"); config.save("user://pcvr-desk-sign.cfg")
	var app := Player.new(); app.settings_path = "user://pcvr-desk-sign.cfg"
	root.add_child(app); current_scene = app
	await process_frame
	app.desk.free()
	var desk := Bench.new(app); app.desk = desk; app.add_child(desk)
	for i in 600:
		await process_frame
		if app.display.session_state == "session_focussed" and i >= 120: break
	check(app._pc_mirror_detached, "The headset's picture is not drawn in the window")
	check(desk._sign != null and desk._signed.contains("鼠标"), "The window says how to use the mouse: " + desk._signed)
	check(desk._sign_frames == 0 and desk._sign.render_target_update_mode == SubViewport.UPDATE_DISABLED, "and nothing more is drawn in it")
	var before := desk._signed
	await hold("idle")
	click(true); click(false)
	await frames(12)
	check(desk.held and desk._signed != before and desk._signed.contains("Alt+Tab"), "While the mouse is used, how to get it back: " + desk._signed)
	check(desk._sign_frames == 0, "That too is drawn once")
	await hold("held")
	# Every language's words fit the small window the player opens with.
	root.size = Vector2i(320, 180)
	desk.front = false
	for state in 2:
		for language in I18n.ids():
			I18n.use(language)
			await frames(12)
			var words: Label = desk._sign.get_node("Words")
			var widest := 0.0
			for line in words.text.split("\n"): widest = maxf(widest, words.get_theme_font("font").get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, words.get_theme_font_size("font_size")).x)
			var height := words.get_line_count() * words.get_line_height()
			print("PCVR_DESK_WORDS %s %s lines=%d height=%d widest=%.0f" % [language, ["idle", "held"][state], words.get_line_count(), height, widest])
			check(words.get_line_count() <= 4 and height <= 170, "The words fit in " + language)
			if OS.get_environment("DESK_SIGN_ALL") == "1": await hold(language)
		desk.front = true
		click(true); click(false)
	I18n.use("zh")
	await frames(12)
	root.size = Vector2i(640, 360)
	await frames(12)
	check(desk._sign.size == Vector2i(640, 360) and desk._sign_frames == 0, "A resized window is filled again")
	await hold("large")
	desk.front = false
	await frames(12)
	check(not desk.held and not desk._signed.contains("Alt+Tab"), "Given back, the first words return")
	app._restore_pc_mirror()
	await frames(6)
	check(desk._sign_frames == 0, "A window that shows the picture again is left to it")
	print("PCVR_TEST checks=", checks, " failed=", failed)
	app.queue_free()
	await frames(5)
	quit(1 if failed else 0)
