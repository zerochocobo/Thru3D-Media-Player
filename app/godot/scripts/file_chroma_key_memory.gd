extends "res://scripts/file_mode_memory.gd"
## Per-file ChromaKey passthrough preference.
## Stores enabled files only; turning ChromaKey off deletes the entry so AI/Packed-Alpha/2D->3D stay untouched.

const PRESETS := ["green", "blue"]
const DEFAULT_PRESET := "green"
const SIMILARITY_LIMITS := Vector2(0.05, 0.90)
const DEFAULT_SIMILARITY := 0.55
const SMOOTHNESS_LIMITS := Vector2(0.01, 0.35)
const DEFAULT_SMOOTHNESS := 0.10
const DESPILL_LIMITS := Vector2(0.0, 1.0)
const DEFAULT_DESPILL := 0.55

static func defaults() -> Dictionary:
	return {
		"preset": DEFAULT_PRESET,
		"similarity": DEFAULT_SIMILARITY,
		"smoothness": DEFAULT_SMOOTHNESS,
		"despill": DEFAULT_DESPILL,
	}

func _bank_path(bank: int) -> String:
	return directory.path_join("file_chroma_key_%d.json" % bank)

func _value_field() -> String:
	return "chroma_key"

func _valid_value(value: Variant) -> bool:
	if not value is Dictionary or not value.get("preset") in PRESETS:
		return false
	for key in ["similarity", "smoothness", "despill"]:
		var v: Variant = value.get(key)
		if not (v is int or v is float) or not is_finite(float(v)):
			return false
	return true

func _normalize_value(value: Dictionary) -> Dictionary:
	return {
		"preset": str(value.get("preset", DEFAULT_PRESET)) if value.get("preset") in PRESETS else DEFAULT_PRESET,
		"similarity": clampf(snappedf(float(value.get("similarity", DEFAULT_SIMILARITY)), 0.005), SIMILARITY_LIMITS.x, SIMILARITY_LIMITS.y),
		"smoothness": clampf(snappedf(float(value.get("smoothness", DEFAULT_SMOOTHNESS)), 0.005), SMOOTHNESS_LIMITS.x, SMOOTHNESS_LIMITS.y),
		"despill": clampf(snappedf(float(value.get("despill", DEFAULT_DESPILL)), 0.005), DESPILL_LIMITS.x, DESPILL_LIMITS.y),
	}

func clean(value: Variant) -> Dictionary:
	return _normalize_value(value) if _valid_value(value) else {}

func forget(uri: String) -> bool:
	if not Privacy.settings_allowed(uri):
		return false
	if Privacy.protected_uri(uri):
		return Privacy.private_remember(uri, directory.get_file() + "/" + _value_field(), {})
	var key := entry_key(uri)
	if key.is_empty() or not entries.has(key):
		return true
	if active_bank >= 0:
		return purge_keys([key])
	entries.erase(key)
	if entries.is_empty():
		dirty = false
	return true
