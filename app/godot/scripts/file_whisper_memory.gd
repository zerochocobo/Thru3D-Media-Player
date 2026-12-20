extends "res://scripts/file_mode_memory.gd"
## Audio enhancement belongs to the original video identity, never global volume.

func _bank_path(bank: int) -> String:
	return directory.path_join("file_whisper_%d.json" % bank)

func _value_field() -> String: return "whisper"

func lookup(uri: String) -> Dictionary:
	var saved := super.lookup(uri)
	return _normalize_value(saved) if _valid_value(saved) else {}

# The slider has 100 equal dB intervals on either side of unity.
const LIMIT_STEP := 100
const LEGACY_STEP := -100
const WARNING_STEP := 44 # 5^(44/100) > 2

static func multiplier(step: int) -> float:
	return pow(5.0, float(step) / LIMIT_STEP)

func _limit() -> int: return 1000
func _max_bytes() -> int: return 1048576

func _valid_value(value: Variant) -> bool:
	if not value is Dictionary: return false
	if value.size() == 1 and value.has("level"): return valid_number(value.level, 2)
	if value.size() != 2 or not value.get("enabled") is bool: return false
	if value.has("boost"): return valid_number(value.boost, 50)
	return valid_number(value.get("step"), LIMIT_STEP, -LIMIT_STEP)

static func valid_number(value: Variant, maximum: int, minimum: int = 0) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floorf(float(value)) and value >= minimum and value <= maximum

func _normalize_value(value: Dictionary) -> Dictionary:
	# Old boost was only a bookmark. The old compressor could attenuate by > 20 dB.
	var enabled := int(value.level) > 0 if value.has("level") else bool(value.enabled)
	return {"enabled": enabled, "step": int(value.get("step", LEGACY_STEP if enabled else 0))}

func store_mix(uri: String, enabled: bool, step: int) -> bool:
	if not Privacy.settings_allowed(uri): return true
	if enabled or step != 0:
		return remember(uri, {"enabled": enabled, "step": step}) and save()
	var key := entry_key(uri)
	if key.is_empty(): return false
	return forget_key(key)
