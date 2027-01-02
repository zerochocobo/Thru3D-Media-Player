extends RefCounted
## Browser preferences are independent of per-file player settings.
const Strength := preload("res://scripts/depth_strength.gd")
const Position := preload("res://scripts/depth_position.gd")
const Foreground := preload("res://scripts/depth_foreground.gd")
var enabled := false
var matte := false
# Per window. A 3D layer can still be ready while the portrait model is compiling.
var matte_status := ""

func preparing_matte(result: Variant) -> void:
	if not matte or not result is Dictionary or result.get("state") == "failed":
		matte_status = ""
	elif result.get("state") == "ready":
		matte_status = "extracting"
	else:
		matte_status = str(result.get("matte_warmup", ""))

func matte_caption() -> String:
	if not matte or not error.is_empty(): return ""
	if matte_status == "extracting": return "Preparing portrait"
	return preload("res://scripts/matte_model.gd").warmup_caption(matte_status)

var strength := Strength.VIDEO_DEFAULT
var _strength_chosen := false # only a chosen strength is written: another choice here must not fix the default
var position := 0.0
var foreground := 0.0
var render_mode := "stretch"
var auto_3d_hidden := false
var state := ""
var error := ""
var config_path := "user://browser_depth.cfg"

func load_preferences() -> void:
	var config := ConfigFile.new()
	if config.load(config_path) != OK: return
	auto_3d_hidden = bool(config.get_value("depth", "auto_3d_hidden", false))
	var stored: Variant = config.get_value("depth", "strength", strength)
	_strength_chosen = config.has_section_key("depth", "strength")
	if stored is float or stored is int: strength = Strength.remembered(float(stored), Strength.VIDEO_MAX, Strength.VIDEO_DEFAULT)
	position = Position.normalize(config.get_value("depth", "position", position))
	foreground = Foreground.normalize(config.get_value("depth", "foreground", foreground))
	var mode: Variant = config.get_value("depth", "render_mode", render_mode)
	if mode in ["stretch", "fill"]: render_mode = mode

func change(key: String, value: Variant) -> void:
	if key == "strength":
		strength = Strength.clamp_value(float(value), Strength.VIDEO_MAX); _strength_chosen = true
	elif key == "position": position = Position.normalize(value)
	elif key == "foreground": foreground = Foreground.normalize(value)
	elif key == "render_mode" and value in ["stretch", "fill"]: render_mode = value
	elif key == "matte": matte = bool(value)
	elif key == "auto_3d_hidden": auto_3d_hidden = bool(value)
	var config := ConfigFile.new()
	if _strength_chosen: config.set_value("depth", "strength", strength)
	config.set_value("depth", "position", position)
	config.set_value("depth", "foreground", foreground)
	config.set_value("depth", "render_mode", render_mode)
	config.set_value("depth", "auto_3d_hidden", auto_3d_hidden)
	config.save(config_path)

func rows() -> Array:
	return [{"key": "strength", "value": strength * 100.0, "slider": true,
		"span": Vector3(0, Strength.VIDEO_MAX * 100, 1), "unit": "%", "decimals": 0, "ticks": [100, 200], "reset_value": Strength.VIDEO_DEFAULT * 100}, Position.row(position, "position"), Foreground.row(foreground, "foreground"),
		{"key": "render_mode", "value": render_mode, "choices": [{"value": "stretch", "label": "Stretch edges"}, {"value": "fill", "label": "Layered fill"}]},
		{"key": "matte", "value": matte, "choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]}]
