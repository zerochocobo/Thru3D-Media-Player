extends RefCounted
## What saved screenshots, recordings and loop clips are called, as the viewer wants it: which parts, in which order,
## what stands between them, and words of their own. The names themselves are made in CaptureName.kt.
const I18n := preload("res://scripts/i18n.gd")
const KEY := "capture_name"
const TEXT := "text"
const PARTS := ["name", "title", "time", "date", "clock", "kind", "layout", TEXT]
const LABELS := {"name": "Original file name", "title": "Film title", "time": "Time in the film", "date": "Date saved",
	"clock": "Time saved", "kind": "Capture type", "layout": "Picture format", TEXT: "Your own text"}
const GAPS := ["_", "-", " "]
const LETTERS := 40
const USUAL := ["name", "time"]
const PRESETS := [USUAL, ["date", "name", "time"], ["title", "time"], ["kind", "date", "clock"]]

## Empty for the usual name, which is not saved.
static func normalize(value: Variant) -> Dictionary:
	if not value is Dictionary or not value.get("parts") is Array: return {}
	var text := str(value.get("text", "")).strip_edges().left(LETTERS)
	var parts := []
	for part in value.parts:
		if part in PARTS and part not in parts and (part != TEXT or not text.is_empty()): parts.append(part)
	var gap: String = value.gap if value.get("gap") in GAPS else GAPS[0]
	if parts.is_empty() or (parts == USUAL and gap == GAPS[0]): return {}
	return {"parts": parts, "gap": gap, "text": text}

static func load_value(settings: ConfigFile) -> Dictionary:
	return normalize(settings.get_value("video", KEY, {}))

static func store(settings: ConfigFile, rule: Dictionary) -> void:
	settings.set_value("video", KEY, rule if not rule.is_empty() else null)

static func words(parts: Array) -> String:
	return " + ".join(parts.map(func(part): return I18n.t(LABELS[part])))

static func summary(rule: Dictionary) -> String:
	return words(rule.get("parts", USUAL))
