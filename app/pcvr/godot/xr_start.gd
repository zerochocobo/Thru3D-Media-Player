extends CanvasLayer
## Says on the desktop why no headset picture came up, and offers another try. The engine starts OpenXR
## once, so a try is a new process: the launcher (XrRuntime.cs) reads the exit codes below.
signal retry
signal leave
const Text := preload("res://scripts/i18n.gd")
const TRY_STEAM := 20
const RETRY := 21
## The launcher takes this file away when the player is started a second time.
const WAITING := "user://pcvr-waiting"
var button: Button
var _waiting := false

static func steam() -> String: return OS.get_environment("THRU3D_PCVR_STEAMVR")
static func manifest() -> String: return OS.get_environment("THRU3D_PCVR_RUNTIME")

## The name people know the software by. Empty without a readable runtime.
static func runtime_name(path: String) -> String:
	if path.is_empty() or not FileAccess.file_exists(path): return ""
	var file := path.replace("\\","/").get_file()
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var info: Variant = data.get("runtime") if data is Dictionary else null
	var title := str(info.get("name","")).strip_edges() if info is Dictionary else ""
	var known := (file+" "+title).to_lower()
	for pair in [["steamxr","SteamVR"],["steamvr","SteamVR"],["oculus","Meta Horizon Link"],["virtualdesktop","Virtual Desktop"]]:
		if known.contains(pair[0]): return pair[1]
	return (title if not title.is_empty() else file.get_basename()).left(40)

## What the engine wrote while it started OpenXR. Each start has a log of its own.
static func engine_log() -> String:
	return FileAccess.get_file_as_string("user://pcvr.log").left(65536) if FileAccess.file_exists("user://pcvr.log") else ""

## False with --xr-mode off, as automated runs use it. Every failed start leaves a line with this name.
static func tried(log: String) -> bool: return log.contains("OpenXR")

static func cause(log: String,runtime: String) -> String:
	if runtime.is_empty() or log.contains("number of extension properties"): return "no_runtime"
	if log.contains("ERROR_FORM_FACTOR"): return "no_headset"
	for step in ["Failed to create session","graphics requirements","Failed to begin session"]:
		if log.contains(step): return "no_picture"
	return "not_ready"

## The heading and what to do about it.
static func message(why: String,runtime: String,steam_state: String) -> PackedStringArray:
	if why=="ended": return [Text.t("The headset disconnected"),Text.t("Connect your headset, then try again.")]
	if steam_state=="blocked":
		return [Text.t("SteamVR is open, but this PC uses other VR software"),
			Text.t("Start Thru3D without administrator rights, or make SteamVR the OpenXR runtime in SteamVR Settings > OpenXR.")]
	if why=="no_runtime": return [Text.t("No working VR software found on this PC"),Text.t("Open SteamVR, then try again.")]
	if why=="no_picture": return [Text.t("%s could not start the headset picture")%runtime,Text.t("Restart the VR software and update the graphics driver, then try again.")]
	var title := Text.t("%s found no headset") if why=="no_headset" else Text.t("%s is not ready")
	var advice := Text.t("Connect your headset, then try again.")
	if runtime!="SteamVR": advice += "\n"+Text.t("To use SteamVR, open it first.")
	return [title%runtime,advice]

## Godot counts real pixels. Gives the window the size it has on a desktop without scaling, around the same middle.
static func fit(window: Window,size: Vector2) -> float:
	var factor := clampf(DisplayServer.screen_get_dpi(window.current_screen)/96.0,1.0,4.0)
	if window.mode!=Window.MODE_WINDOWED: return factor
	var before := window.size
	window.size = Vector2i(size*factor)
	window.position += (before-window.size)/2
	return factor

func _init() -> void: layer = 100

func show_failure(code: String,why: String,runtime: String,steam_state: String,stay: bool) -> void:
	OS.low_processor_usage_mode = true
	var window := get_window()
	# The mirror is a small window without text. Text needs room, at the size of the desktop's own.
	if window.mode==Window.MODE_WINDOWED:
		window.content_scale_factor = fit(window,Vector2(720,405))
		window.move_to_center()
	var back := ColorRect.new()
	back.color = Color("14181f")
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	var middle := CenterContainer.new()
	middle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(middle)
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = 600
	column.add_theme_constant_override("separation",18)
	middle.add_child(column)
	var words := message(why,runtime,steam_state)
	_line(column,words[0],26,Color.WHITE)
	_line(column,words[1],18,Color("c3cad6"))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation",16)
	column.add_child(row)
	button = _button(row,Text.t("Retry"),retry.emit)
	_button(row,Text.t("Exit"),leave.emit)
	# For a screenshot sent to support.
	_line(column," · ".join([code,why,runtime if not runtime.is_empty() else "-"]+(["SteamVR "+steam_state] if not steam_state.is_empty() else [])),12,Color("7d8696"))
	button.grab_focus()
	if not stay: return
	var file := FileAccess.open(WAITING,FileAccess.WRITE)
	if not file: return
	file.close()
	_waiting = true
	var watch := Timer.new()
	watch.wait_time = 0.5
	watch.timeout.connect(func():
		if _waiting and not FileAccess.file_exists(WAITING):
			_waiting = false
			retry.emit())
	add_child(watch)
	watch.start()

func _exit_tree() -> void:
	if _waiting: DirAccess.remove_absolute(ProjectSettings.globalize_path(WAITING))
	_waiting = false

func _line(parent: Control,words: String,size: int,color: Color) -> void:
	var label := Label.new()
	label.text = words
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size",size)
	label.add_theme_color_override("font_color",color)
	parent.add_child(label)

func _button(parent: Control,words: String,action: Callable) -> Button:
	var made := Button.new()
	made.text = words
	made.custom_minimum_size = Vector2(150,44)
	made.add_theme_font_size_override("font_size",18)
	for look in [["normal","2b3340"],["hover","3a4557"],["pressed","222936"]]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color(look[1])
		box.set_corner_radius_all(8)
		box.set_content_margin_all(10)
		made.add_theme_stylebox_override(look[0],box)
	var ring := StyleBoxFlat.new()
	ring.draw_center = false
	ring.border_color = Color("8fb4ff")
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(8)
	made.add_theme_stylebox_override("focus",ring)
	made.pressed.connect(action)
	parent.add_child(made)
	return made
