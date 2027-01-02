extends "res://scripts/portrait_model.gd"
## The model that turns 360 panoramas to 3D, fetched when one is first converted. A headset takes only the
## graph of its own GPU runtime. The plugin checks the file again before loading it (PanoramaModel).
static var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/panorama_models.json"))
var platform: Object
## The picture that asked for it: it is converted once the model is here, unless another is shown by then.
var waiting := 0

func _init() -> void:
	directory = "user://panorama_models"
	repository = "DA360_MNN"

## This headset's file, or empty until the plugin knows its GPU, and where the model came with the app (PC).
func spec() -> Dictionary:
	return catalog.get(str(platform.panorama_3d_backend()), {}) if available(platform) else {}

func available(device: Object) -> bool: return Methods.supports(device, "panorama_3d_backend")

func file_path() -> String: return ProjectSettings.globalize_path(directory).path_join(str(spec().get("file", "")))

func state() -> String:
	if not available(platform): return READY
	var file := spec()
	var known := str(states.get(ID, {}).get("state", ""))
	if known in [LOADING, QUEUED]: return LOADING
	if not file.is_empty() and FileAccess.file_exists(file_path()) and FileAccess.get_size(file_path()) == int(file.bytes): return READY
	return FAILED if known in [FAILED, WITHDRAWN] else ""

func start() -> bool:
	if spec().is_empty(): return false
	rows = [{"slug": ID, "tiers": {"all": spec()}}]
	return super.start()

func ask(request: int) -> bool:
	if not start(): return false
	waiting = request
	return true

func stop() -> void:
	if waiting: cancel(ID)
	waiting = 0

## What the photo menu shows of it, empty where there is nothing to fetch.
func shown() -> Dictionary:
	if not available(platform): return {}
	return {"state": state(), "size": ceili(int(spec().get("bytes", 0)) / 1000000.0), "percent": percent() if waiting else 0}
