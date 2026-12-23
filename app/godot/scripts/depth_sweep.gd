extends RefCounted
## Whether a 2D to 3D switch made by hand sweeps the 3D picture in from the left (video_mode_transition.gd,
## photo_display.gd). One preference for videos and photos, on by default; off, the 3D picture simply takes over.
const KEY := "depth_sweep"
const DEFAULT := true
const TITLE := "3D sweep-in"
const HINT := "When you switch 2D to 3D on, the 3D picture sweeps in from left to right. For videos and pictures."

static func load_enabled(settings: ConfigFile) -> bool:
	var value: Variant = settings.get_value("video", KEY, DEFAULT)
	return value if value is bool else DEFAULT

static func choice(enabled: bool) -> Dictionary:
	return {"key": KEY, "value": enabled, "choices": [
		{"value": false, "label": "Off", "hint": HINT}, {"value": true, "label": "On", "hint": HINT}]}
