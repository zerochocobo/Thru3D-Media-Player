extends "res://scripts/listening_packs.gd"
## Three models come with the PC version, flat beside its programs. The others are downloaded as on a headset.
const BUNDLED := ["en-ru-uk","ja","zh"]
const FOLDER := "listening_live"
## What the recognizer before this one left in the player's data.
const EARLIER_LANGUAGES := ["de","es","ar"]
var _programs: String

func _init(data: String, programs: String) -> void:
	_programs = programs
	super(data.path_join(FOLDER))

static func bundled(code: String) -> bool: return model_of(code) in BUNDLED

func _tidy() -> void:
	var data := directory.get_base_dir()
	for code: String in EARLIER_LANGUAGES:
		for name: String in EARLIER_FILES:
			for end in ["",".installing"]: _drop(data.path_join("moon-"+code+"-"+name+end))
	for name in DirAccess.get_files_at(data):
		if name.begins_with("moonshine-") and (name.ends_with(".zip") or name.ends_with(".zip.partial")): _drop(data.path_join(name))

static func _drop(path: String) -> void:
	if FileAccess.file_exists(path): DirAccess.remove_absolute(path)

func installed(code: String) -> bool:
	if not specs.has(code) or not bundled(code): return super(code)
	var files: Dictionary = specs[code].files
	for name: String in files:
		var path := _programs.path_join("asr-"+model_of(code)+"-"+name)
		if not FileAccess.file_exists(path) or FileAccess.get_size(path)!=int(files[name].bytes): return false
	return true

func start(code: String) -> bool: return not bundled(code) and super(code)
func has_files(code: String) -> bool: return not bundled(code) and super(code)
func remove(code: String) -> bool: return not bundled(code) and super(code)

## Checked again by whoever starts the recognizer: {path: SHA-256} of what one language reads, nothing for what came with the player.
static func downloads(data: String, code: String) -> Dictionary:
	var found := {}
	if bundled(code): return found
	var spec: Dictionary = catalog[code]
	for name: String in ["encoder.onnx","decoder.onnx","joiner."+str(spec.code)+".onnx"]:
		found[data.path_join(FOLDER).path_join(model_of(code)).path_join(name)] = spec.files[name].sha256
	return found
