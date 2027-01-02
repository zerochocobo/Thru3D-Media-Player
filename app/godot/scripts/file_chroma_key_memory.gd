extends "res://scripts/file_mode_memory.gd"
## Per-file ChromaKey passthrough preference.
## Stores enabled files only; turning ChromaKey off deletes the entry so AI/Packed-Alpha/2D->3D stay untouched.

## "picked" is the eyedropper's colour, kept beside it as "color" (six hex digits).
const PRESETS := ["green", "blue", "black", "picked"]
const DEFAULT_PRESET := "green"
const SIMILARITY_LIMITS := Vector2(0.05, 0.90)
const DEFAULT_SIMILARITY := 0.55
const SMOOTHNESS_LIMITS := Vector2(0.01, 0.35)
const DEFAULT_SMOOTHNESS := 0.10
const DESPILL_LIMITS := Vector2(0.0, 1.0)
const DEFAULT_DESPILL := 0.55
## Black is told apart by brightness: 0.06 is 8 of 255, above a backdrop's compression noise and below
## dark hair (about 13). Dark hair is why it starts so narrow.
const BLACK := {"similarity": 0.06, "smoothness": 0.04, "despill": 1.0}
const KEYED_LEAST := 0.01

## Green and blue share their sliders; black and the picked colour have their own.
static func kind(preset: String) -> String:
	return preset if preset in ["black", "picked"] else "screen"

static func similarity_limits(preset: String) -> Vector2:
	return SIMILARITY_LIMITS if kind(preset) == "screen" else Vector2(KEYED_LEAST, SIMILARITY_LIMITS.y)

## Where a colour's sliders start. [color]: the picked one. A coloured backdrop is told apart by hue and
## forgives shadows; the greyer it is the more brightness counts, and the less may pass for it.
static func values_for(preset: String, color := Color.BLACK) -> Dictionary:
	match kind(preset):
		"black": return BLACK.duplicate()
		"picked":
			var grey := greyness(color)
			return {"similarity": snappedf(lerpf(0.40, 0.08, grey), 0.005), "smoothness": snappedf(lerpf(0.10, 0.05, grey), 0.005), "despill": 1.0}
	return {"similarity": DEFAULT_SIMILARITY, "smoothness": DEFAULT_SMOOTHNESS, "despill": DEFAULT_DESPILL}

## The shader's chroma_cbcr, less its offset, and key_greyness (video_chroma.gdshaderinc).
static func hue(c: Color) -> Vector2:
	return Vector2(-0.100644 * c.r - 0.338572 * c.g + 0.439216 * c.b, 0.439216 * c.r - 0.398942 * c.g - 0.040274 * c.b)

static func greyness(c: Color) -> float:
	return 1.0 - smoothstep(0.05, 0.15, hue(c).length())

static func defaults() -> Dictionary:
	return {
		"preset": DEFAULT_PRESET,
		"similarity": DEFAULT_SIMILARITY,
		"smoothness": DEFAULT_SMOOTHNESS,
		"despill": DEFAULT_DESPILL,
	}

func _bank_path(bank: int) -> String:
	return directory.path_join("file_chroma_key_%d.json" % bank)

func _value_field() -> String:
	return "chroma_key"

func _valid_value(value: Variant) -> bool:
	if not value is Dictionary or not value.get("preset") in PRESETS:
		return false
	for key in ["similarity", "smoothness", "despill"]:
		var v: Variant = value.get(key)
		if not (v is int or v is float) or not is_finite(float(v)):
			return false
	return value.preset != "picked" or (value.get("color") is String and str(value.color).length() == 6 and str(value.color).is_valid_hex_number())

func _normalize_value(value: Dictionary) -> Dictionary:
	var preset: String = str(value.get("preset", DEFAULT_PRESET)) if value.get("preset") in PRESETS else DEFAULT_PRESET
	var limits := similarity_limits(preset)
	var result := {
		"preset": preset,
		"similarity": clampf(snappedf(float(value.get("similarity", DEFAULT_SIMILARITY)), 0.005), limits.x, limits.y),
		"smoothness": clampf(snappedf(float(value.get("smoothness", DEFAULT_SMOOTHNESS)), 0.005), SMOOTHNESS_LIMITS.x, SMOOTHNESS_LIMITS.y),
		"despill": clampf(snappedf(float(value.get("despill", DEFAULT_DESPILL)), 0.005), DESPILL_LIMITS.x, DESPILL_LIMITS.y),
	}
	if preset == "picked": result["color"] = str(value.get("color", "000000")).to_lower()
	return result

func clean(value: Variant) -> Dictionary:
	return _normalize_value(value) if _valid_value(value) else {}

func forget(uri: String) -> bool:
	if not Privacy.settings_allowed(uri):
		return false
	return forget_key(entry_key(uri))
