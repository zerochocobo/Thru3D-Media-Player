extends RefCounted
## Video 2D to 3D "4K full resolution" (user request, 2026-12-06). The native stereo pair (edge stretching
## on Adreno 7xx+ or PICO/QUEST 650 with CPU depth, and layered fill) is normally capped at 2560x2160 an eye, so a 4K
## source shows 2560x1440 an eye; on, the pair is drawn up to 3840 wide (MpvVideoBridge.depthFullSize).
## Quest 3, 4K60 edge stretching: about 52 instead of 57 video fps (docs/WARP_4K_PICTURE_LAYER_20261119_CN.md).
## One preference shared by the library and playback settings; a playing video follows from its next frame.
const KEY := "depth_full_size"
const DEFAULT := false
const TITLE := "4K full resolution"
const HINT := "4K videos keep their full detail in 2D to 3D: each eye 3840 wide instead of 2560. Uses more GPU, so playback may drop frames."
## Sources wider than this are drawn smaller without the setting; it changes nothing for the rest.
const LIMITED_WIDTH := 2560
const FULL_WIDTH := 3840

## Default to full size only on Adreno 7xx and newer. Only a manual choice is saved.
static func load_enabled(settings: ConfigFile, gpu_default: bool) -> bool:
	return bool(settings.get_value("video", KEY, gpu_default))

static func choice(enabled: bool) -> Dictionary:
	return {"key": KEY, "value": enabled, "choices": [
		{"value": false, "label": "Off", "hint": HINT}, {"value": true, "label": "On", "hint": HINT}]}

## The playback menu offers it only for a source the limit makes smaller (unknown sizes: not yet).
static func applies(format: Variant) -> bool:
	return format is Dictionary and int(format.get("width", 0)) > LIMITED_WIDTH
