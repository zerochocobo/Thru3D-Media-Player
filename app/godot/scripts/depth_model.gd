extends RefCounted
## Thru3D depth is the default. ZipDepth is available for landscapes and interiors.
## One preference for videos, web pages, animated pictures and the PC desktop, on the GPU or the CPU
## (depth_backend.gd), shown in the library, playback and web settings. Still pictures have their own models.
const KEY := "depth_model"
const OWN := "thru3d"
const ZIP := "zipdepth"
const TITLE := "Depth model"
const OWN_HINT := "Our own depth model: people look rounder, and it runs faster."
const ZIP_HINT := "The model used before. Slightly better at near and far in landscapes and rooms."
const INFO := "Thru3D: our own depth model. People look rounder, and it runs faster. ZipDepth: the model used before, slightly better at near and far in landscapes and rooms. Applies to videos and web pages."

## The own model unless ZipDepth was chosen.
static func normalize(value: Variant) -> String:
	return ZIP if value is String and value == ZIP else OWN

static func load_value(settings: ConfigFile) -> String:
	return normalize(settings.get_value("video", KEY, OWN))

static func choice(value: String) -> Dictionary:
	return {"key": KEY, "value": normalize(value), "choices": [
		{"value": OWN, "label": "Thru3D", "hint": OWN_HINT}, {"value": ZIP, "label": "ZipDepth", "hint": ZIP_HINT}]}

static func caption(value: String) -> String:
	return "ZipDepth" if normalize(value) == ZIP else "Thru3D"
