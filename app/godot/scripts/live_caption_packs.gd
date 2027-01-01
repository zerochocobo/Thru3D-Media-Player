extends "res://scripts/model_packs.gd"
## The recognizers of screen mirroring, one archive per language. They keep up with speech that
## cannot be read ahead; films keep the languages of listening_packs.gd.
static var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/live_caption_packs.json"))

func _init(root: String) -> void:
	_setup(root, catalog)
