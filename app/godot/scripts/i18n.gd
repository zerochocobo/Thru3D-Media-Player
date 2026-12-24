extends RefCounted
## The UI's languages are listed once, in i18n/languages.json: the Android plugin, the phone page
## and the tests read the same list. The code says everything in English; i18n/ui/<id>.json holds
## another language's texts by their English, and one missing there is shown in English.
##   name     how the language is called in the picker, in itself
##   code, script, regions   the system locales that choose it
##   tag      the locale asked of outside services
##   fonts    the system fonts tried first
##   shared_widths   its controls are as wide as the longest of all the languages that share, so
##            changing between them never changes a control. The others go by their own texts.
## User media titles, server names and unknown error codes pass through unchanged.
const FOLDER := "res://i18n/"
static var languages: Array = _read("languages.json").get("languages", [])
static var _tables := {}
static var choice := "auto"
static var language := resolve_locale(OS.get_locale()):
	set(value):
		language = value
		_current = texts(value)
static var _current: Dictionary = texts(language)
## Every language's texts by id. Read one table with texts(): this reads them all.
static var translations: Dictionary:
	get:
		for id in ids(): texts(id)
		return _tables

static func _read(path: String) -> Dictionary:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(FOLDER + path))
	if parsed is Dictionary:
		return parsed
	push_error("Unable to load UI texts: " + path)
	return {}

static func _load_texts(id: String) -> Dictionary:
	return {} if id == "en" else _read("ui/%s.json" % id)

## A language's texts by their English, read when first asked for.
static func texts(id: String) -> Dictionary:
	if not _tables.has(id): _tables[id] = _load_texts(id)
	return _tables[id]

static func ids() -> Array[String]:
	var result: Array[String] = []
	for entry in languages: result.append(entry.id)
	return result

## Those with texts of their own: every one but English.
static func translated_ids() -> Array[String]:
	return ids().filter(func(id): return id != "en")

static func info(id: String = language) -> Dictionary:
	for entry in languages:
		if entry.id == id: return entry
	return {}

static func choices() -> Array[String]:
	var result: Array[String] = ["auto"]
	result.append_array(ids())
	return result

static func choice_name(value: String) -> String:
	return "System" if value == "auto" else str(info(value).get("name", value))

## The languages whose longest text sets the width of a control on show now.
static func width_ids() -> Array[String]:
	if not info().get("shared_widths", false): return [language]
	var result: Array[String] = []
	for entry in languages:
		if entry.get("shared_widths", false): result.append(entry.id)
	return result

static func resolve_locale(locale: String) -> String:
	var parts := locale.replace("-", "_").to_lower().split("_")
	var plain := ""
	var regional := ""
	for entry in languages:
		if entry.code != parts[0]: continue
		# Explicit script takes precedence over country (e.g. zh-Hans-TW).
		if entry.has("script"):
			if entry.script in parts: return entry.id
			if entry.get("regions", []).any(func(region): return region in parts): regional = entry.id
		elif plain.is_empty(): plain = entry.id
	if plain.is_empty(): return "en" if regional.is_empty() else regional
	for part in parts.slice(1):
		if part.length() == 4: return plain
	return plain if regional.is_empty() else regional

static func use(value: String) -> void:
	# Keep the existing saved "zh" preference compatible with Simplified Chinese.
	choice = value if value in ids() else "auto"
	language = resolve_locale(OS.get_locale()) if choice == "auto" else choice

static func t(text: String) -> String:
	return str(_current.get(text, text))
