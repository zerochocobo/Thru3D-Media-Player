extends RefCounted
## Startup preferences. Explicit and remembered track selections are handled by the player first.
const NarrationLanguages := preload("res://scripts/narration_languages.gd")
const I18n := preload("res://scripts/i18n.gd")
const AUDIO := "audio_language"
const AUDIO_SECOND := "audio_language_second"
const SUBTITLE := "subtitle_language"
const SUBTITLE_SECOND := "subtitle_language_second"
const AUTO := "auto"
const SYSTEM := "system"
const ORIGINAL := "original"
# Keep the most frequently used languages near the top of the controller dropdown.
const LANGUAGES := ["zh", "en", "ja", "ko", "yue", "fr", "de", "es", "it", "pt", "ru", "th", "vi",
	"hi", "id", "ms", "ar", "tr", "nl", "pl", "uk", "cs", "sv", "da", "el", "hu", "fa"]
const EXTRA_NAMES := {"yue": "Cantonese", "th": "Thai", "vi": "Vietnamese", "hi": "Hindi",
	"id": "Indonesian", "ms": "Malay", "nl": "Dutch", "uk": "Ukrainian"}
const EXTRA_CODES := {"tha": "th", "vie": "vi", "hin": "hi", "ind": "id", "in": "id",
	"msa": "ms", "may": "ms", "nld": "nl", "dut": "nl", "ukr": "uk", "jp": "ja"}

# Some media servers supply the language name as the entire track title instead of a tag.
static var _names := _language_names()

static func _language_names() -> Dictionary:
	var names := {}
	var labels := NarrationLanguages.NAMES.merged(EXTRA_NAMES)
	for code in labels: names[str(labels[code]).to_lower()] = code
	return names

static func language(value: Variant) -> String:
	return value if value is String and value in LANGUAGES else ""

static func normalize(key: String, value: Variant) -> String:
	if key == AUDIO and value is String and value in [SYSTEM, ORIGINAL]: return value
	var code := language(value)
	return AUTO if key == SUBTITLE and code.is_empty() else code

## Older installations shared one order. Import it independently until the user edits each pair.
static func preferences(settings: ConfigFile) -> Dictionary:
	var result := {}
	for first in [AUDIO, SUBTITLE]:
		var second: String = AUDIO_SECOND if first == AUDIO else SUBTITLE_SECOND
		var legacy := not settings.has_section_key("video", first)
		var primary := normalize(first, settings.get_value("video", "track_language" if legacy else first, ""))
		var fallback := language(settings.get_value("video", "track_language_second" if legacy else second, ""))
		result[first] = primary
		result[second] = "" if primary == fallback or primary in ["", ORIGINAL] else fallback
	return result

static func store(settings: ConfigFile, key: String, value: Variant) -> void:
	var pair := preferences(settings)
	var first := AUDIO if key in [AUDIO, AUDIO_SECOND] else SUBTITLE
	var second := AUDIO_SECOND if first == AUDIO else SUBTITLE_SECOND
	pair[key] = normalize(key, value)
	if pair[first] == pair[second] or pair[first] in ["", ORIGINAL]: pair[second] = ""
	settings.set_value("video", first, pair[first])
	settings.set_value("video", second, pair[second])

static func choices(key: String, exclude := "") -> Array:
	var result := []
	if key == AUDIO:
		result.append_array([{"value": "", "label": "Video default"}, {"value": ORIGINAL, "label": "Prefer original audio"},
			{"value": SYSTEM, "label": "System"}])
	elif key == SUBTITLE:
		result.append({"value": AUTO, "label": "Automatic"})
	else:
		result.append({"value": "", "label": "No second language"})
	for code in LANGUAGES:
		if code != exclude:
			result.append({"value": code, "label": NarrationLanguages.NAMES.get(code, EXTRA_NAMES.get(code))})
	return result

static func canonical(tag: String) -> String:
	var full := tag.strip_edges().to_lower().replace("_", "-")
	if full in _names: return _names[full]
	if full == "zh-yue" or full.begins_with("zh-yue-"): return "yue"
	var base := full.get_slice("-", 0)
	if base in EXTRA_NAMES: return base
	if base in EXTRA_CODES: return EXTRA_CODES[base]
	return NarrationLanguages.canonical(base)

static func order(first: String, second: String) -> Array[String]:
	var result: Array[String] = []
	for code in [first, second]:
		if code in LANGUAGES and not result.has(code): result.append(code)
	return result

## Resolve each new movie against the real OS locale, not the UI's English translation fallback.
static func resolve(prefs: Dictionary, ui: String, locale: String) -> Dictionary:
	var audio := str(prefs.get(AUDIO, ""))
	var subtitle := str(prefs.get(SUBTITLE, AUTO))
	var reading := locale if ui == AUTO else ui
	var script := I18n.resolve_locale(reading)
	if script == "zh": script = "zh_Hans"
	var audio_order: Array[String] = []
	if audio == ORIGINAL:
		audio_order.append(ORIGINAL)
	elif not audio.is_empty():
		audio_order = order(canonical(locale) if audio == SYSTEM else audio, prefs.get(AUDIO_SECOND, ""))
	return {"audio": audio_order, "subtitle": order(canonical(reading) if subtitle == AUTO else subtitle,
		prefs.get(SUBTITLE_SECOND, "")), "script": script}

## Only trust explicit original-audio metadata on a main programme track.
static func pick_audio(tracks: Array, languages: Array, language_of: Callable) -> int:
	var main := tracks.filter(func(t): return not t.get("commentary", false) and not t.get("visual_impaired", false))
	if ORIGINAL in languages:
		for track in main:
			if track.get("original", false): return int(track.id)
		return 0
	return pick(main, languages, language_of)

## Resolve all preferred languages in one pass. For Chinese, matching script wins over
## unspecified Chinese, then the other script. Preserve file order for equal ranks.
static func pick(tracks: Array, languages: Array, language_of: Callable, script: String = "") -> int:
	var best := 0
	var best_rank := languages.size() * 3
	for track in tracks:
		var code := str(language_of.call(track))
		var index := languages.find(code.get_slice("_", 0))
		if index < 0: continue
		var rank := index * 3
		if code.begins_with("zh") and script in ["zh_Hans", "zh_Hant"] and code != script:
			rank += 1 if code == "zh" else 2
		if rank < best_rank:
			best = int(track.get("id", 0))
			best_rank = rank
			if rank == 0: break
	return best
