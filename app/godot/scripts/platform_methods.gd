extends RefCounted

## yvr_openxr.inc selects this map before startup for both loader paths in the shared OpenXR APK.
static func yvr_openxr() -> bool:
	return ProjectSettings.get_setting("xr/openxr/default_action_map") == "res://addons/quest_player/bin/yvr_input.tres"

## Android JNISingleton registers Java methods separately from Object's method list.
static func supports(platform: Object, method: String) -> bool:
	if not is_instance_valid(platform): return false
	if platform.has_method("has_java_method"):
		return bool(platform.call("has_java_method", method))
	return platform.has_method(method)
