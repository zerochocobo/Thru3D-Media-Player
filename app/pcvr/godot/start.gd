extends Node
## Do not run the player, or start audio, without a two-view XR runtime.
const Text := preload("res://scripts/i18n.gd")
const XrStart := preload("res://pcvr/xr_start.gd")
var _failed := false
var _leaving := false

func _ready() -> void:
	if not OS.has_feature("editor"):
		if not preload("res://pcvr/portable.gd").valid_launch(OS.get_executable_path(), OS.get_user_data_dir()):
			push_error("Launch Thru3D-PCVR.exe")
			if DisplayServer.get_name()!="headless":
				OS.alert(Text.t("Start Thru3D-PCVR.exe"),"Thru3D PCVR")
			get_tree().quit(3)
			return
	XrStart.fit(get_window(),Vector2(320,180))
	var xr := XRServer.find_interface("OpenXR")
	if not xr or (not xr.is_initialized() and not xr.initialize()):
		_fail("XR_INITIALIZATION_FAILED")
		return
	if xr.get_view_count() != 2:
		_fail("XR_VIEW_COUNT")
		return
	# Reading the whole player takes seconds. Only now, so that a missing headset is said at once.
	var player: Node = load("res://pcvr/main.gd").new()
	player.xr_failed.connect(_fail.bind(true))
	add_child(player)
	print("PCVR_OPENXR ", xr.get_system_info(), " views=", xr.get_view_count())

## Before the player is up, the message stays until it is answered. A session that ended closes by itself:
## leaving SteamVR is how many people stop.
func _fail(reason: String,ended := false) -> void:
	if _failed: return
	_failed = true
	var runtime := XrStart.runtime_name(XrStart.manifest())
	var log := XrStart.engine_log()
	var why := "ended" if ended else XrStart.cause(log,runtime)
	var steam := XrStart.steam()
	# With OpenXR turned off on the command line there is nothing to try again.
	var off := not ended and not XrStart.tried(log)
	print("PCVR_UNAVAILABLE ",reason," cause=",why," runtime=",runtime," steamvr=",steam," off=",off)
	get_viewport().use_xr = false
	if steam=="switch" and not ended and not off:
		_leave(XrStart.TRY_STEAM)
		return
	var page := XrStart.new()
	page.retry.connect(_leave.bind(XrStart.RETRY))
	page.leave.connect(_leave.bind(2))
	add_child(page)
	page.show_failure(reason,why,runtime,steam,not ended and not off)
	if ended or off: get_tree().create_timer(8.0).timeout.connect(_leave.bind(2))

func _leave(code: int) -> void:
	if _leaving: return
	_leaving = true
	preload("res://pcvr/exit_guard.gd").arm()
	get_tree().quit(code)

func _input(event: InputEvent) -> void:
	if _failed and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_leave(2)
