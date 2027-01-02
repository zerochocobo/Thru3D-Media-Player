extends "res://scripts/model_packs.gd"
## The two downloads of the reading voice: one reads subtitles, books and comics aloud with the preset
## and saved voices, the other is only needed to clone a new voice. Drawn as DownloadCards under the key
## "narration_model" wherever reading aloud or cloning starts, and in Settings > Video.
const I18n := preload("res://scripts/i18n.gd")
const KEY := "narration_model"
const READING := "narration"
const CLONING := "clone"
const TITLES := {READING: "Read aloud", CLONING: "Clone voice"}
const HINTS := {READING: "Reads subtitles, books and comics aloud", CLONING: "Only needed to add cloned voices"}
static var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/narration_packs.json"))
## Whether something is reading aloud now: its model stays.
var reading: Callable
var _erasing := ""
var _shown := ""
var _loading := ""

func _init(root: String) -> void: _setup(root, catalog, "MOSS-TTS-Nano_ONNX_INT8")

func card(code: String) -> Dictionary:
	var value := view(code)
	var idle: bool = code != READING or not reading.is_valid() or not reading.call()
	value.merge({"title": I18n.t(TITLES[code]), "hint": I18n.t(HINTS[code]), "removable": value.state == READY and idle,
		"problem": ("Not enough storage" if value.error == "Not enough storage" else "Download failed") if value.state == FAILED else ""})
	if value.state == READY and _erasing == code: value.state = "remove"
	return value

func cards() -> Dictionary: return {READING: card(READING), CLONING: card(CLONING)}

func choose(value: Variant) -> bool:
	var id := str(value)
	match id:
		"stop":
			if _loading.is_empty(): return false
			cancel(_loading)
		"keep", "dismiss": _erasing = ""
		"erase":
			if _erasing.is_empty() or not card(_erasing).removable or not remove(_erasing): return false
			_erasing = ""
		"remove_" + READING, "remove_" + CLONING:
			id = id.trim_prefix("remove_")
			if not card(id).removable: return false
			_erasing = id
		READING, CLONING:
			if installed(id) or not start(id): return false
			_erasing = ""; _loading = id
		_: return false
	return true

## What changed since the last call: "" nothing, "progress", or the name of a pack that has just arrived.
func poll() -> String:
	var now := ""
	for code: String in specs:
		var known: Dictionary = states.get(code, {})
		now += "%s%s%d " % [code, known.get("state", ""), percent(code) if known.get("state") == LOADING else 0]
	if now == _shown: return ""
	_shown = now
	if _loading.is_empty() or busy(): return "progress"
	var done := _loading
	_loading = ""
	return done if installed(done) else "progress"

## The cards still standing between the viewer and [needed]; none where the models came with the app.
static func missing(state: Dictionary, needed: Array) -> Array:
	var known: Dictionary = state.get("narration_models", {})
	return needed.filter(func(code): return known.has(code) and known[code].state not in ["ready", "remove"]).map(func(code): return known[code])
