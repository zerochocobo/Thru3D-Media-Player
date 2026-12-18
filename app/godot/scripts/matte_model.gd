extends RefCounted
## Standard uses recurrent RVM. New (test) uses the lightweight single-frame network.
## Video, web and photo matting share this preference.
const KEY := "matte_model"
const STANDARD := "fast"
const LITE := "lite"
const TITLE := "Matting model"
const STANDARD_HINT := "The model used so far."
const LITE_HINT := "A lighter model under test: faster, and it keeps more of each person. It may also keep some background."
const INFO := "Standard: the model used so far. New (test): a lighter model that is faster and keeps more of each person, and may also keep some background. The first use of a model takes a moment to prepare."

## Use New (test) unless Standard was selected.
static func normalize(value: Variant) -> String:
	return STANDARD if value is String and value == STANDARD else LITE

static func load_value(settings: ConfigFile) -> String:
	return normalize(settings.get_value("alpha", KEY, LITE))

## Shared by browser, video and stills. A cache hit or CPU session needs no GPU warmup.
static func warmup_caption(reason: String) -> String:
	match reason:
		"first": return "First use: warming up the portrait model"
		"updated": return "Portrait model updated. Warming up again…"
		"warming": return "Warming up the portrait model…"
	return ""

static func choice(value: String) -> Dictionary:
	return {"key": KEY, "value": normalize(value), "choices": [
		{"value": STANDARD, "label": "Standard", "hint": STANDARD_HINT}, {"value": LITE, "label": "New (test)", "hint": LITE_HINT}]}
