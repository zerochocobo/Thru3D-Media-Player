extends RefCounted
## One video-only preference shared by the library and playback settings.
const TITLE := "2D to 3D by default"
const HINT := "Automatically convert flat videos up to 4K. For higher resolutions, turn on 3D manually."

# Use the same 4K pixel budget as frame interpolation, independent of orientation and file length.
const MAX_DEFAULT_PIXELS := 4096 * 2304

static func fits_default(width: int, height: int) -> bool:
	return width > 0 and height > 0 and width * height <= MAX_DEFAULT_PIXELS

static func load_enabled(settings: ConfigFile) -> bool:
	return bool(settings.get_value("video", "auto_3d", false))

static func choice(enabled: bool) -> Dictionary:
	return {"key": "video_auto_3d", "value": enabled, "choices": [
		{"value": false, "label": "Off", "hint": HINT}, {"value": true, "label": "On", "hint": HINT}]}
