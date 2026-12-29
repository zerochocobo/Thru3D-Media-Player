extends "res://scripts/file_mode_memory.gd"
## The chosen video look. Source capabilities affect rendering, never the saved values.
const Grade := preload("res://scripts/color_grade.gd")
const SHARPNESS_DEFAULT := 0.5
const SHARPNESS_MAX := 2.0
const ANIME4K_TIER_DEFAULT := 1 # M
const MONO_GRAIN_DEFAULT := 1 # low

func _bank_path(bank: int) -> String:
	return directory.path_join("video_pictures_%d.json" % bank)

func _value_field() -> String: return "video_picture"

func _valid_value(value: Variant) -> bool:
	if not value is Dictionary or not value.get("picture_quality") is bool: return false
	for key in ["picture_sharpness", "picture_upscale", "picture_denoise"]:
		if not (value.get(key) is int or value.get(key) is float) or not is_finite(float(value[key])): return false
	# Absent in what versions before frame interpolation saved: off.
	if value.has("picture_interpolation") and not value.picture_interpolation is bool: return false
	if value.has("picture_interpolation_limit") and not value.picture_interpolation_limit is bool: return false
	if value.has("picture_perspective") and not value.picture_perspective is bool: return false
	# Absent before the plugins tab: Anime4K off, mode A, at its default tier. Its first test build kept the
	# mode in picture_anime4k (0 off, 1 to 3 the mode): read as on in that mode.
	if value.has("picture_anime4k") and not (value.picture_anime4k is bool or value.picture_anime4k is int or value.picture_anime4k is float): return false
	for key in ["picture_anime4k_mode", "picture_anime4k_tier"]:
		if value.has(key) and not (value[key] is int or value[key] is float): return false
	# Absent before monochrome film: off, the standard style, low grain.
	if value.has("picture_mono") and not value.picture_mono is bool: return false
	for key in ["picture_mono_style", "picture_mono_grain"]:
		if value.has(key) and not (value[key] is int or value[key] is float): return false
	var grade: Variant = value.get("color_grade")
	return grade is Dictionary and grade.get("preset") in Grade.PRESETS and grade.get("custom") is Dictionary

func _normalize_value(value: Dictionary) -> Dictionary:
	var grade := Grade.new()
	grade.restore(value.color_grade)
	var result := {"picture_quality": value.picture_quality,
		"picture_sharpness": clampf(float(value.picture_sharpness), 0.0, SHARPNESS_MAX),
		"picture_upscale": clampi(int(value.picture_upscale), 0, 2),
		"picture_denoise": clampi(int(value.picture_denoise), 0, 3),
		"picture_interpolation": bool(value.get("picture_interpolation", false)),
		"picture_interpolation_limit": bool(value.get("picture_interpolation_limit", true)),
		"picture_perspective": bool(value.get("picture_perspective", false)),
		"picture_anime4k": bool(value.get("picture_anime4k", false)),
		"picture_anime4k_mode": clampi(int(value.get("picture_anime4k_mode", _first_build_mode(value))), 1, 3),
		"picture_anime4k_tier": clampi(int(value.get("picture_anime4k_tier", ANIME4K_TIER_DEFAULT)), 0, 3),
		"picture_mono": bool(value.get("picture_mono", false)),
		"picture_mono_style": clampi(int(value.get("picture_mono_style", 0)), 0, 2),
		"picture_mono_grain": clampi(int(value.get("picture_mono_grain", MONO_GRAIN_DEFAULT)), 0, 3),
		"color_grade": grade.snapshot()}
	# 0.20.12 and 0.20.13 kept the super resolution lock with each film. It is one switch for every video now
	# (mpv_video_display.gd): a lock saved then is read to turn that on, and goes when the look is saved again.
	if value.get("picture_upscale_locked") is bool and value.picture_upscale_locked: result["picture_upscale_locked"] = true
	return result

## Anime4K's mode as its first test build saved it (picture_anime4k 1 to 3), or A.
static func _first_build_mode(value: Dictionary) -> int:
	var old: Variant = value.get("picture_anime4k")
	return int(old) if (old is int or old is float) and int(old) > 0 else 1

## A stored look, checked; anything malformed reads as none.
func clean(value: Variant) -> Dictionary:
	return _normalize_value(value) if _valid_value(value) else {}

func load_defaults(settings: ConfigFile) -> Dictionary:
	var grade := Grade.new()
	grade.restore(settings.get_value("video", "color_grade", {}))
	var sharpness := float(settings.get_value("video", "picture_sharpness", SHARPNESS_DEFAULT))
	var upscale: Variant = settings.get_value("video", "picture_upscale", 0)
	return _normalize_value({"picture_quality": bool(settings.get_value("video", "picture_quality", grade.uses_curves())),
		"picture_sharpness": sharpness if is_finite(sharpness) else SHARPNESS_DEFAULT,
		"picture_upscale": (2 if upscale else 0) if upscale is bool else int(upscale),
		"picture_denoise": int(settings.get_value("video", "picture_denoise", 0)), "color_grade": grade.snapshot()})

static func is_adjustment(key: String) -> bool:
	return key in ["picture_sharpness", "picture_quality", "picture_upscale", "picture_denoise", "picture_interpolation", "picture_interpolation_limit", "picture_perspective",
		"picture_anime4k", "picture_anime4k_mode", "picture_anime4k_tier", "picture_mono", "picture_mono_style", "picture_mono_grain",
		"grade_preset", "grade_reset", "grade_reset_page"] or Grade.DEFAULTS.has(key)

func edited(picture: Dictionary, key: String, value: Variant) -> Dictionary:
	var result := picture.duplicate(true)
	match key:
		"picture_perspective":
			# Only a deliberate opt-in starts the copy. Loading a saved plugin
			# preference must respect a later manual switch back to direct playback.
			result.picture_perspective = bool(value)
			if result.picture_perspective: result.picture_quality = true
		"picture_quality", "picture_interpolation", "picture_interpolation_limit", "picture_anime4k", "picture_mono": result[key] = bool(value)
		"picture_sharpness":
			if not is_finite(float(value)): return picture
			result[key] = float(value) / 100.0
		"picture_upscale", "picture_denoise", "picture_anime4k_mode", "picture_anime4k_tier", "picture_mono_style", "picture_mono_grain": result[key] = int(value)
		_:
			var grade := Grade.new()
			grade.restore(result.color_grade)
			match key:
				"grade_preset": grade.select(str(value))
				"grade_reset": grade.reset_custom()
				"grade_reset_page":
					if not grade.reset_page(int(value)): return picture
				_:
					if not Grade.DEFAULTS.has(key): return picture
					var clean := Grade.clean(key, value)
					if is_equal_approx(clean, float(grade.values(true)[key])): return picture
					grade.adjust(key, clean)
			result.color_grade = grade.snapshot()
	return _normalize_value(result)

func clear_picture(uri: String) -> bool:
	if not Privacy.settings_allowed(uri): return false
	return forget_key(entry_key(uri))
