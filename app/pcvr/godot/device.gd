extends RefCounted
## Read only during startup, playback changes and polling. Writes come only
## from the existing system-volume controls while the XR player has focus.
var storage: Object
var device_ok := false
var user_control := false
var request := 0

func _init() -> void:
	if not ClassDB.class_exists("PcvrStorage"): return
	storage = ClassDB.instantiate("PcvrStorage")
	device_ok = OS.has_feature("template") and not OS.get_cmdline_args().has("Dummy") and storage.has_method("speaker") and storage.speaker(-1).get("available",false)

static func battery() -> Dictionary:
	if not ClassDB.class_exists("PcvrStorage"): return {}
	var host = ClassDB.instantiate("PcvrStorage")
	if not host.has_method("power_status"): return {}
	var status: Dictionary = host.power_status()
	if status.has("percent"): status.level = status.percent
	return status

func system_media_volume() -> String:
	if not storage or not storage.has_method("speaker"): return "{}"
	return JSON.stringify(storage.speaker(-1))

func set_system_media_volume(value: float,_show: bool) -> int:
	if not device_ok or not user_control or not is_finite(value) or value<0 or value>100: return 0
	if not storage.speaker(value).get("available",false): return 0
	request += 1
	return request
