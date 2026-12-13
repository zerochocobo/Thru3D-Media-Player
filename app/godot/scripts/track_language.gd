extends RefCounted
## Preferred languages for the audio and subtitle track a newly opened video starts with
## ("Chinese first, English second"). Empty means the file's own default track.
## A choice made for one file (track memory) and a manual pick always win.
const FIRST_KEY := "track_language"
const SECOND_KEY := "track_language_second"
const LANGUAGES := ["zh", "en", "ja"]
const LABELS := {"zh": "中文", "en": "English", "ja": "日本語"}

static func normalize(value: Variant) -> String:
	return str(value) if str(value) in LANGUAGES else ""

## The preference order, without blanks or a repeated language.
static func order(first: Variant, second: Variant) -> Array[String]:
	var result: Array[String] = []
	for value in [normalize(first), normalize(second)]:
		if not value.is_empty() and not result.has(value): result.append(value)
	return result

static func choices(none_label: String) -> Array:
	var result: Array = [{"value": "", "label": none_label}]
	for language in LANGUAGES: result.append({"value": language, "label": LABELS[language]})
	return result

static func matches(language: String, wanted: String) -> bool:
	return language == wanted or language.begins_with(wanted + "_")

## The id of the first track in the earliest preferred language, or 0. `script` (zh_Hans or
## zh_Hant) picks between Chinese tracks; a track in the wrong script still beats the next language.
static func pick(tracks: Array, languages: Array, language_of: Callable, script: String = "") -> int:
	for wanted in languages:
		var found := 0
		for track in tracks:
			var language := str(language_of.call(track))
			if not matches(language, wanted): continue
			if language == script: return int(track.get("id", 0))
			if found == 0: found = int(track.get("id", 0))
		if found > 0: return found
	return 0
