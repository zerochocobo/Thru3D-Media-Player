extends RefCounted
## Debug builds can compare two stabilization modes for Thru3D depth.
## Release builds use the established stabilizer and hide this selector.
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const KEY := "depth_steady"
const TITLE := "Depth stability (test)"
const HINT := "New: still parts sway less, and people who come closer come further out of the screen. Old: the way used so far. Changes at once, so you can compare."

## Is there a choice here? Only a test build, on a headset whose plugin knows both.
static func offered(plugin: Object) -> bool:
	return OS.is_debug_build() and PlatformMethods.supports(plugin, "set_depth_steady")

static func load_value(settings: ConfigFile) -> bool:
	return bool(settings.get_value("video", KEY, true))

static func choice(value: bool) -> Dictionary:
	return {"key": KEY, "value": value, "choices": [
		{"value": true, "label": "New", "hint": HINT}, {"value": false, "label": "Old", "hint": HINT}]}
