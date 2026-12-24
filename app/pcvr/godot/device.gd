extends RefCounted
## Read only during startup, playback changes and polling. Writes come only
## from the existing system-volume controls while the XR player has focus.
var storage: Object
var device_ok := false
var user_control := false
var request := 0
# Windows takes up to 6 ms to find the speaker, half of a headset frame. A worker asks,
# and the player reads what it heard last.
const READ_MS := 300
var _state := {}
var _heard := []
var _task := -1
var _wanted := -1.0
var _read_at := 0

func _init() -> void:
	if not ClassDB.class_exists("PcvrStorage"): return
	storage = ClassDB.instantiate("PcvrStorage")
	if not storage.has_method("speaker"): return
	_state = storage.speaker(-1)
	device_ok = OS.has_feature("template") and not OS.get_cmdline_args().has("Dummy") and _state.get("available",false)

func _notification(what: int) -> void:
	if what==NOTIFICATION_PREDELETE and _task>=0: WorkerThreadPool.wait_for_task_completion(_task)

static func _ask(from: Object,value: float,heard: Array) -> void: heard.append(from.speaker(value))

func _tick() -> void:
	if _task>=0:
		if not WorkerThreadPool.is_task_completed(_task): return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if _wanted<0: _state = _heard[0] # Else it is older than the level just chosen.
	var now := Time.get_ticks_msec()
	if _wanted<0 and now<_read_at: return
	_read_at = now+READ_MS
	_heard = []
	_task = WorkerThreadPool.add_task(_ask.bind(storage,_wanted,_heard),true,"System volume")
	_wanted = -1.0

static func battery() -> Dictionary:
	if not ClassDB.class_exists("PcvrStorage"): return {}
	var host = ClassDB.instantiate("PcvrStorage")
	if not host.has_method("power_status"): return {}
	var status: Dictionary = host.power_status()
	if status.has("percent"): status.level = status.percent
	return status

func system_media_volume() -> String:
	if not storage or not storage.has_method("speaker"): return "{}"
	_tick()
	return JSON.stringify(_state)

func set_system_media_volume(value: float,_show: bool) -> int:
	if not device_ok or not user_control or not is_finite(value) or value<0 or value>100: return 0
	if not _state.get("available",false): return 0
	_wanted = value
	_state = _state.merged({"muted":value==0} if value==0 else {"percent":value,"muted":false},true)
	_tick()
	request += 1
	return request
