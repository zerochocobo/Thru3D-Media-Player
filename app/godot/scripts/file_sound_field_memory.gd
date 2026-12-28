extends "res://scripts/file_mode_memory.gd"
## Only the videos that differ from the setting for all videos. Choosing the same again drops the entry.
const SoundField := preload("res://scripts/sound_field.gd")

func _bank_path(bank: int) -> String: return directory.path_join("file_sound_field_%d.json" % bank)
func _value_field() -> String: return "sound_field"

func _valid_value(value: Variant) -> bool:
	return value is Dictionary and value.size() == 1 and value.get("choice") is String and value.choice == SoundField.normalize(value.choice)

func _normalize_value(value: Dictionary) -> Dictionary: return {"choice": str(value.choice)}

func choice(uri: String, fallback: String) -> String:
	var saved := lookup(uri)
	return str(saved.choice) if _valid_value(saved) else SoundField.normalize(fallback)

func store(uri: String, value: String, fallback: String) -> bool:
	if not Privacy.settings_allowed(uri): return true
	if value != SoundField.normalize(fallback): return remember(uri, {"choice": SoundField.normalize(value)}) and save()
	var key := entry_key(uri)
	return not key.is_empty() and forget_key(key)
