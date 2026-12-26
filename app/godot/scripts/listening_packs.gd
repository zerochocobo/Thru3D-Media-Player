extends "res://scripts/model_packs.gd"
## One archive per Moonshine language, unpacked beside the languages older packages
## extracted there, so a viewer who already has one never downloads it again.
static var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/listening_packs.json"))

func _init(root: String) -> void:
	_setup(root, catalog)
