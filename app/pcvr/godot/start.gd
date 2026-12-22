extends Node
## Do not run the player, or start audio, without a two-view XR runtime.
const Text := preload("res://scripts/i18n.gd")
var _failed := false

func _ready() -> void:
	if not OS.has_feature("editor"):
		if not preload("res://pcvr/portable.gd").valid_launch(OS.get_executable_path(), OS.get_user_data_dir()):
			push_error("Launch Thru3D-PCVR.exe")
			if DisplayServer.get_name()!="headless":
				OS.alert(Text.t("Start Thru3D-PCVR.exe"),"Thru3D PCVR")
			get_tree().quit(3)
			return
	var xr := XRServer.find_interface("OpenXR")
	if not xr or (not xr.is_initialized() and not xr.initialize()):
		_fail("XR_INITIALIZATION_FAILED")
		return
	if xr.get_view_count() != 2:
		_fail("XR_VIEW_COUNT")
		return
	var player := preload("res://pcvr/main.gd").new()
	player.xr_failed.connect(_fail)
	add_child(player)
	print("PCVR_OPENXR ", xr.get_system_info(), " views=", xr.get_view_count())

func _fail(reason: String) -> void:
	if _failed: return
	_failed = true
	print("PCVR_UNAVAILABLE ", reason)
	get_viewport().use_xr = false
	# A failed XR startup must have enough room for the desktop error message.
	if get_window().mode == Window.MODE_WINDOWED and get_window().size.x < 720:
		get_window().size = Vector2i(720,405)
	var layer := CanvasLayer.new()
	add_child(layer)
	var label := Label.new()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.text = Text.t("Connect your headset and start the OpenXR runtime.\nEsc to exit") + "\n" + reason
	layer.add_child(label)
	get_tree().create_timer(8.0).timeout.connect(func(): get_tree().quit(2))

func _input(event: InputEvent) -> void:
	if _failed and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		get_tree().quit(2)
