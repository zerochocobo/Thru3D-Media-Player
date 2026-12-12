extends RefCounted
## The picture keeps its original geometry and input coordinates. A style is local to the
## video or to each floating page. The room has one light shared by both, as before.
const Surround := preload("res://scripts/screen_surround.gd")
const SECTION := "screen_style"
const TV := ["modern", "silver", "retro", "wood"]
const BORDERS := ["plain", "round", "feather", "line", "neon"]
const PALETTE := Surround.PALETTE
const DEFAULTS := {
	"frame": "plain", "radius": 5.0, "feather": 100.0, "line_width": 1.0, "line_color": 7,
	"stand": "none", "back": "off", "back_color": 0, "extent": 40.0, "opacity": 70.0
}
const LIGHT := {"light_mode": "follow", "light_color": 2, "gentle": false, "floor": true, "tint": true}
const OPTIONS := {
	"frame": BORDERS + TV,
	"stand": ["none", "feet", "base"], "back": ["off", "shade", "board"],
	"light_mode": ["follow", "fixed", "breathing"]
}
const RANGES := {
	"radius": Vector3(0, 25, 1), "feather": Vector3(0, 300, 5), "line_width": Vector3(.25, 4, .25),
	"extent": Vector3(5, 100, 5), "opacity": Vector3(5, 100, 5)
}
const PRESETS := {
	"original":{"label":"Reset style", "values":{"frame":"plain", "back":"off"}},
	"soft":{"label":"Soft blend", "values":{"frame":"feather", "radius":6.0, "feather":100.0, "back":"off"}},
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
var light := LIGHT.duplicate()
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
	var bounds: Vector3 = RANGES[key]
	return clampf(float(value), bounds.x, bounds.y)

func restore(settings: ConfigFile) -> void:
	for scope in ["video", "web", "light"]:
		var defaults := LIGHT if scope == "light" else DEFAULTS
		var profile: Dictionary = get(scope)
		var saved: Variant = settings.get_value(SECTION, scope, {})
		for key in defaults:
			profile[key] = _safe(key, saved.get(key), defaults[key]) if saved is Dictionary else defaults[key]

func change(settings: ConfigFile, scope: String, key: String, value: Variant) -> bool:
	if scope not in ["video", "web", "light"]: return false
	var profile: Dictionary = get(scope)
	if key == "preset" and scope != "light" and value is String and PRESETS.has(value):
		profile.merge(PRESETS[value].values, true)
		settings.set_value(SECTION, scope, profile.duplicate())
		return true
	if not profile.has(key): return false
	var next: Variant = _safe(key, value, profile[key])
	if next == profile[key]: return false
	profile[key] = next
	settings.set_value(SECTION, scope, profile.duplicate())
	return true

static func active(profile: Dictionary) -> bool:
	return profile.frame != "plain" or profile.back != "off"

static func edge(profile: Dictionary) -> Vector2:
	var radius := float(profile.radius) * .01 if profile.frame in ["round", "feather"] else 0.0
	# 100% fades the outer 5% of the short side, independently of distance and orientation.
	return Vector2(radius, float(profile.feather) * .0005 if profile.frame == "feather" else 0.0)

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

func sync_video(player: Node, allowed: bool, passthrough: bool) -> void:
	if not player or not video_needs_update(): return
	var show: bool = allowed and active(video) and not player.alpha_wanted() and not player.chroma_wanted()
	player.set_screen_style(edge(video) if show else Vector2.ZERO, passthrough)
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
		window.surface.set_screen_style(edge(web) if show else Vector2.ZERO, passthrough)
		var size: Vector2 = window.page_layout().size if show else Vector2.ZERO
		_surround(window.surface.hole, web if show else {}, size, window.page_shape(size) if show else {})
	_web_used = active(web)
