extends SceneTree
## The QIYU sharp display: on unless turned off, its start, and the crash marker, which outlives only a
## process that died in its first seconds; two such deaths in a row turn it off. And its passthrough.
const Trial := preload("res://scripts/qiyu_sxr_trial.gd")
const Sxr := preload("res://scripts/qiyu_sxr.gd")
const Qiyu := preload("res://scripts/qiyu_controller.gd")
const Page := preload("res://scripts/web_browser_page.gd")
const PATH := "user://test_qiyu_sxr.cfg"
var failures: Array[String] = []

class Platform extends RefCounted:
	var recognised := true
	func has_java_method(method: String) -> bool: return method == "qiyu_sxr_supported"
	func qiyu_sxr_supported() -> bool: return recognised

class Xr extends RefCounted:
	var render_target_size_multiplier := 1.0

class Display extends RefCounted:
	var render_scale := 1.0
	var xr := Xr.new()
	var room: Node

class Headset extends XRInterfaceExtension:
	func _is_initialized() -> bool: return true

## The app around a running sharp display, and what the plugin answers.
class App extends Node:
	var updates := 0
	func _update_background() -> void: updates += 1

func expect(ok: bool, label: String) -> void:
	if not ok: failures.append(label)

func started(settings: ConfigFile, platform: Platform, choice := -1) -> Display:
	Qiyu.sharp = false
	Qiyu.sharp_supported = false
	var display := Display.new()
	Sxr.start(root, platform, display, settings, PATH, choice, true)
	return display

func node() -> Node: return root.get_node_or_null("QiyuSxr")

func drop() -> void:
	if node(): node().free()

func check_room() -> void:
	var display := XrDisplay.new()
	display.viewport = root
	display.environment = Environment.new()
	display.xr = Headset.new()
	display.preview = false
	expect(not display.supports_passthrough() and not display.set_passthrough(true) and not display.applied_passthrough,
		"a runtime without passthrough has none")
	var app := App.new()
	root.add_child(app)
	var sxr := Sxr.new()
	sxr.display = display
	app.add_child(sxr)
	display.room = sxr
	expect(display.supports_passthrough() and display.set_passthrough(true) and display.applied_passthrough and sxr._room and root.transparent_bg,
		"the cameras show the room behind a transparent picture")
	display._on_session_event("session_focussed")
	expect(sxr._room, "still after the headset was taken off")
	expect(display.set_passthrough(false) and not sxr._room and not display.applied_passthrough and not root.transparent_bg, "and stop")
	display.set_passthrough(true)
	sxr._lose_room("test")
	expect(app.updates == 1 and not display.supports_passthrough() and not sxr._room, "no passthrough without a picture from the cameras")
	expect(display.set_passthrough(false) and not display.applied_passthrough, "leaving it still works")
	app.free()

func check_color() -> void:
	DirAccess.remove_absolute(Sxr.color_marker())
	var sxr := Sxr.new()
	sxr.choose_color("iQIYI-A7-B")
	expect(not sxr._color, "the Dream Pro has no colour cameras")
	sxr.choose_color("A081")
	expect(sxr._color, "the MIX has")
	sxr._color_trial.begin()
	sxr.show_room(false)
	sxr.choose_color("A081")
	expect(sxr._color, "still after they were turned off")
	sxr._color_trial.begin()
	sxr.choose_color("A081")
	expect(not sxr._color, "no colour after they took the player down")
	sxr.choose_color("A081")
	expect(not sxr._color, "for good")
	DirAccess.remove_absolute(Sxr.color_marker())
	sxr.free()

func _initialize() -> void:
	check_color()
	DirAccess.remove_absolute(Trial.MARKER)
	DirAccess.remove_absolute(Trial.STRIKE)
	var run := Trial.new()
	run.begin()
	run.frame()
	expect(FileAccess.file_exists(Trial.MARKER), "marked while on trial")
	expect(Trial.take_failure() == 1 and Trial.take_failure() == 0, "a run that died is reported once")
	run = Trial.new()
	run.begin()
	expect(Trial.take_failure() == 2 and Trial.take_failure() == 0, "the second in a row")
	run = Trial.new()
	run.begin()
	expect(Trial.take_failure() == 1, "and the count starts again")
	run = Trial.new()
	run.begin()
	run.end()
	expect(Trial.take_failure() == 0 and FileAccess.file_exists(Trial.STRIKE), "stopped normally, and the first death not forgotten")
	run.begin()
	for i in Trial.PROVEN_FRAMES: run.frame()
	run.begin()
	expect(Trial.take_failure() == 0 and not FileAccess.file_exists(Trial.STRIKE), "proven for the rest of the run, which forgets it")
	var color := Trial.new("user://test_qiyu_sxr_color")
	Trial.new().begin()
	Trial.take_failure()
	color.begin()
	for i in Trial.PROVEN_FRAMES: color.frame()
	expect(FileAccess.file_exists(Trial.STRIKE), "the colour cameras' trial leaves it alone")
	DirAccess.remove_absolute(Trial.STRIKE)

	expect(not Qiyu.sharp, "off by itself")
	var settings := ConfigFile.new()
	var platform := Platform.new()
	platform.recognised = false
	var display := started(settings, platform)
	expect(not Qiyu.sharp and not Qiyu.sharp_supported and node() == null and display.render_scale == 1.0, "an unknown SXR keeps everything as it was")
	platform.recognised = true
	display = started(settings, platform)
	expect(node() != null and display.room == node(), "passthrough comes with it")
	expect(Qiyu.sharp and node() != null and is_equal_approx(display.render_scale, 1.25)
		and is_equal_approx(display.xr.render_target_size_multiplier, 1.25), "sharp at the raised scale without being asked")
	expect(Page.layerless(1), "web pages, whose layers would not show, are drawn in the eye buffer")
	drop()
	settings.set_value("video", Qiyu.SHARP_KEY, false)
	display = started(settings, platform)
	expect(not Qiyu.sharp and Qiyu.sharp_supported and node() == null and display.room == null and display.xr.render_target_size_multiplier == 1.0, "stays off once turned off")
	expect(Page.layerless(0) and not Page.layerless(1), "web pages keep their layers where there are any")
	settings.set_value("video", Qiyu.SHARP_KEY, true)
	display = started(settings, platform, 0)
	expect(Qiyu.sharp and is_equal_approx(display.xr.render_target_size_multiplier, 1.0), "a chosen render scale stays")
	drop()
	run = Trial.new()
	run.begin()
	started(settings, platform)
	expect(Qiyu.sharp and node() != null and bool(settings.get_value("video", Qiyu.SHARP_KEY)), "still on after one run that died")
	drop()
	run = Trial.new()
	run.begin()
	started(settings, platform)
	expect(not Qiyu.sharp and node() == null and not bool(settings.get_value("video", Qiyu.SHARP_KEY)), "off after two in a row")
	started(settings, platform)
	expect(not Qiyu.sharp, "stays off at the start after that")
	DirAccess.remove_absolute(PATH)
	check_room()
	Qiyu.sharp = false
	Qiyu.sharp_supported = false
	print("qiyu_sxr: ", "ok" if failures.is_empty() else str(failures))
	quit(0 if failures.is_empty() else 1)
