extends RefCounted
## The picture keeps its original geometry and input coordinates. A style is local to the
## video, browser or PC. The active source owns its own lighting profile.
const Surround := preload("res://scripts/screen_surround.gd")
const SECTION := "screen_style"
const TV := ["modern", "silver", "retro", "wood"]
const BORDERS := ["plain", "round", "feather", "line", "neon"]
const PALETTE := Surround.PALETTE
# Legacy storage uses 20 units for each percent of the short side.
const FEATHER_UNITS := 20.0
const DEFAULT_FEATHER := 15.0 * FEATHER_UNITS
const DEFAULTS := {
	"frame": "plain", "radius": 5.0, "feather": DEFAULT_FEATHER, "feather_strength": 100.0, "line_width": 1.0, "line_color": 7,
	"stand": "none", "back": "off", "back_color": 0, "extent": 40.0, "opacity": 70.0
}
const Mood := preload("res://scripts/passthrough_relight_model.gd")
const SOURCES := ["video", "web", "pc"]
const LIGHT := {"light_style": "off", "ambient_range": Mood.PERCENT_DEFAULTS.ambient_range,
	"ambient_brightness": Mood.PERCENT_DEFAULTS.ambient_brightness, "light_mode": "follow", "light_color": 2, "gentle": false,
	"floor": true, "tint": true, "extension_range": 55.0, "extension_brightness": 100.0,
	"glow_wrap": 0.0, "extension_wrap": 0.0}
const OPTIONS := {
	"frame": BORDERS + TV,
	"stand": ["none", "feet", "base"], "back": ["off", "shade", "board"],
	"light_mode": ["follow", "fixed", "breathing"], "light_style": ["off", "glow", "extend", "radial"]
}
const RANGES := {
	"glow_wrap": Vector3(0, 180, 5), "extension_wrap": Vector3(0, 180, 5),
	"extension_range": Vector3(5, 100, 5), "extension_brightness": Vector3(10, 100, 5),
	"radius": Vector3(0, 25, 1), "feather": Vector3(0, 600, 5), "feather_strength": Vector3(0, 100, 5),
	"line_width": Vector3(.25, 4, .25),
	"extent": Vector3(5, 100, 5), "opacity": Vector3(5, 100, 5)
}
const PRESETS := {
	"original":{"label":"Reset style", "values":{"frame":"plain", "back":"off"}},
	"soft":{"label":"Soft blend", "values":{"frame":"feather", "radius":6.0, "feather":DEFAULT_FEATHER, "feather_strength":100.0, "back":"off"}},
	"cinema":{"label":"Theater", "values":{"frame":"round", "radius":3.0, "back":"shade", "extent":80.0, "opacity":90.0}},
	"glow":{"label":"Neon", "values":{"frame":"neon", "line_color":7, "line_width":1.0, "back":"shade", "extent":35.0, "opacity":60.0}}
}

static func preset_of(profile: Dictionary) -> String:
	for id in PRESETS:
		var options: Dictionary = PRESETS[id].values
		var same := true
		for key in options:
			if profile[key] != options[key]:
				same = false
				break
		if same: return id
	return ""

var video := DEFAULTS.duplicate()
var web := DEFAULTS.duplicate()
var pc := DEFAULTS.duplicate()
var lights := {"video":LIGHT.duplicate(), "web":LIGHT.duplicate(), "pc":LIGHT.duplicate()}
var _video_used := false
var _web_used := false

static func _safe(key: String, value: Variant, fallback: Variant) -> Variant:
	if OPTIONS.has(key):
		return value if value is String and value in OPTIONS[key] else fallback
	if fallback is bool:
		return value if value is bool else fallback
	if not (value is int or value is float) or not is_finite(float(value)): return fallback
	if key.ends_with("_color"):
		return int(value) if value >= (1 if key == "light_color" else 0) and value < PALETTE.size() else fallback
	if Mood.PERCENT_LIMITS.has(key):
		var range_limits: Vector2 = Mood.PERCENT_LIMITS[key]
		return clampf(float(value), range_limits.x, range_limits.y)
	var bounds: Vector3 = RANGES[key]
	return clampf(float(value), bounds.x, bounds.y)

func restore(settings: ConfigFile) -> void:
	for scope in SOURCES:
		var profile: Dictionary = get(scope)
		var saved: Variant = settings.get_value(SECTION, scope, {})
		for key in DEFAULTS:
			profile[key] = _safe(key, saved.get(key), DEFAULTS[key]) if saved is Dictionary else DEFAULTS[key]
		var stored: Variant = settings.get_value(SECTION, scope + "_light", {})
		# The old explicit video setting survives upgrades. New sources start off.
		if scope == "video" and not settings.has_section_key(SECTION, "video_light"):
			var old: Variant = settings.get_value(SECTION, "light", {})
			stored = old.duplicate() if old is Dictionary else {}
			stored.light_style = stored.get("light_style","glow") if settings.get_value("video","ambient_light",false) else "off"
			for key in Mood.PERCENT_DEFAULTS:
				stored[key] = settings.get_value("video", key, LIGHT[key])
		for key in LIGHT:
			lights[scope][key] = _safe(key, stored.get(key), LIGHT[key]) if stored is Dictionary else LIGHT[key]

func lit(scope: String) -> bool:
	return lights[scope].light_style != "off"

func change(settings: ConfigFile, scope: String, key: String, value: Variant) -> bool:
	if scope not in SOURCES: return false
	var lighting := LIGHT.has(key)
	var profile: Dictionary = lights[scope] if lighting else get(scope)
	if key == "preset" and value is String and PRESETS.has(value):
		profile.merge(PRESETS[value].values, true)
	else:
		if not profile.has(key): return false
		var next: Variant = _safe(key, value, profile[key])
		if next == profile[key]: return false
		profile[key] = next
	settings.set_value(SECTION, scope + "_light" if lighting else scope, profile.duplicate())
	return true

static func active(profile: Dictionary) -> bool:
	return profile.frame != "plain" or profile.back != "off"

static func edge(profile: Dictionary) -> Vector2:
	var radius := float(profile.radius) * .01 if profile.frame in ["round", "feather"] else 0.0
	var enabled: bool = profile.frame == "feather" and float(profile.get("feather_strength", 100)) > 0.0
	return Vector2(radius, float(profile.feather) / FEATHER_UNITS * .01 if enabled else 0.0)

static func _surround(parent: Node3D, profile: Dictionary, size: Vector2, bend: Dictionary) -> void:
	if not is_instance_valid(parent): return
	var node: Node3D = parent.get_node_or_null("ScreenSurround")
	var needed: bool = not profile.is_empty() and size.x > 0 and size.y > 0 and (
		profile.frame in ["line", "neon"] or profile.back != "off" or (profile.frame in TV and bend.is_empty()))
	if not needed:
		if node:
			parent.remove_child(node)
			node.queue_free()
		return
	if not node:
		node = Surround.new()
		node.name = "ScreenSurround"
		parent.add_child(node)
	node.configure(profile, size, bend)

func video_needs_update() -> bool:
	return _video_used or active(video)

## A matte removes the screen regardless of whether the room or scenery is behind it.
## Include both the requested mask and the last one still on display during a transition.
static func video_cutout(player: Node) -> bool:
	return player != null and (player.alpha_wanted() or player.alpha_enabled or player.chroma_wanted())

func sync_video(player: Node, allowed: bool, passthrough: bool) -> void:
	if not player or not video_needs_update(): return
	var show := allowed and active(video) and not video_cutout(player)
	player.set_screen_style(edge(video) if show else Vector2.ZERO, passthrough, video.feather_strength * .01)
	var bend := {}
	if show and player.screen_curve > 0.0:
		bend = {"mode": player.effective_curve_mode(), "radius": player._curve_radius(), "rotation": player._curve_rotation()}
	_surround(player.panel, video if show else {}, player._flat.size, bend)
	_video_used = show

func sync_windows(windows: Dictionary, passthrough: bool) -> void:
	if not (active(web) or _web_used): return
	for window in windows.values():
		if not is_instance_valid(window) or not is_instance_valid(window.surface): continue
		var show: bool = active(web) and window.visible and not window.toolbar_shown and not window.selecting \
			and not window.picking and not window.page_input_blocked() and not window.on_screen()
		window.surface.set_screen_style(edge(web) if show else Vector2.ZERO, passthrough, web.feather_strength * .01)
		var size: Vector2 = window.page_layout().size if show else Vector2.ZERO
		_surround(window.surface.hole, web if show else {}, size, window.page_shape(size) if show else {})
	_web_used = active(web)
