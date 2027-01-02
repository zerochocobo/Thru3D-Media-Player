extends "res://scripts/model_packs.gd"
## The small recognizers of films, casts and screen mirroring. One archive per model; languages with the
## same model list the same one, so the first download is the last.
static var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/listening_packs.json"))

## What 0.20.17 fetched here for mirroring. Nothing reads it any more.
const OUTDATED := {"en": "en-ru-uk.tzf", "ja": "ja.tzf", "zh": "zh.tzf"}
## The films' recognizer before this one had a folder of its own beside this one.
const EARLIER := "listening"
const EARLIER_FILES := ["adapter.ort", "cross_kv.ort", "decoder_kv.ort", "encoder.ort", "frontend.model.ort", "frontend.weights.ort", "streaming_config.json", "tokenizer.bin"]

func _init(root: String) -> void:
	_setup(root, catalog, "TinyASR_ONNX")
	_tidy()

func _tidy() -> void:
	var root := directory
	for code: String in OUTDATED: _clear(root.path_join(code), {OUTDATED[code]: {}})
	_clear_earlier(root.get_base_dir().path_join(EARLIER))

## Only what the app itself put there: a file of any other name keeps its folder.
static func _clear_earlier(root: String) -> void:
	if not DirAccess.dir_exists_absolute(root): return
	var files := {}
	for name: String in EARLIER_FILES: files[name] = {}
	for folder in DirAccess.get_directories_at(root): _clear(root.path_join(folder), files)
	for name in DirAccess.get_files_at(root):
		if name.begins_with("moonshine-") and (name.ends_with(".zip") or name.ends_with(".zip.partial")): DirAccess.remove_absolute(root.path_join(name))
	_remove_empty(root)

static func model_of(code: String) -> String:
	return str(catalog.get(code, {}).get("directory", code))

## Every language one download serves, in the order of the list.
static func together(code: String) -> Array:
	return catalog.keys().filter(func(other): return model_of(other) == model_of(code))
