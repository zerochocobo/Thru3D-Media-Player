extends "res://scripts/modern_ui/player.gd"
const Supported := preload("res://pcvr/capabilities.gd")

func _enabled(operation: String) -> bool:
	return Supported.allows(operation) and super._enabled(operation)

func _cast_allowed(operation: String) -> bool:
	return Supported.allows(operation) and super._cast_allowed(operation)

# The shared tip names the headset's Download folder.
func _failure_log() -> Dictionary:
	var entry := super._failure_log()
	if entry.get("icon")=="save" or _state.get("diagnostic_upload",{}).has("path"): entry.erase("tip")
	return entry

func _activate(target: int) -> void:
	if target==PIP and not _state.get("pip_available",false): return
	if target in [CAPTURE,CAPTURE_PICTURE,CAPTURE_RECORD] and not _state.get("capture",{}).get("available",false): return
	super._activate(target)
