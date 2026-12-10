extends RefCounted
## Video 2D to 3D "depth interpolation" (user decision, 2026-12-10): the model makes 21-30 depth maps a second,
## so a 60 fps video has a map of its own for every other frame at best. A frame shown with another frame's
## map gets that map carried to its own picture, one of three ways the viewer chooses (how visible late depth
## is differs from person to person):
##   motion  moved with the picture (native/rvm/depth_motion.h, block matching at the model's size)
##   edge    fitted to the picture's outlines (DepthRefit there, a guided filter): the lightest
##   blend   moved, then fitted: the default
## Offline, error at the edges of moving things for maps 1-4 frames old: as it was 5.6-6.3 px, edge 3.6-4.9,
## motion 3.1-3.8, blend 2.8-3.5. One preference shared by the library and playback settings; web page
## 2D to 3D follows it (WebBrowserDepthBridge).
const KEY := "depth_motion"
const OFF := "off"
const MOTION := "motion"
const EDGE := "edge"
const BLEND := "blend"
const VALUES := [OFF, MOTION, EDGE, BLEND]
const DEFAULT := BLEND
const TITLE := "Depth interpolation"
const LABELS := {OFF: "Off", MOTION: "Follow motion", EDGE: "Fit outlines", BLEND: "Blend"}
const HINTS := {
	OFF: "A frame between two depth maps uses the latest map as it is.",
	MOTION: "Between two depth maps, the depth moves with the motion in the picture. Uses a little more of the processor.",
	EDGE: "Between two depth maps, the depth is refitted to the outlines of the current picture. The lightest; fine detail in depth looks slightly softer.",
	BLEND: "Between two depth maps, the depth moves with the motion in the picture and is then refitted to its outlines. Follows best; uses the most of the processor.",
}
const INFO := "The depth model cannot make a map for every frame of a fast video. This chooses how the frames in between get their depth, so the 3D effect keeps up with motion. Follow motion: the depth moves with the picture. Fit outlines: the depth is refitted to the current outlines, the lightest. Blend: both."

static func normalize(value: Variant) -> String:
	if value is bool: return DEFAULT if value else OFF
	return str(value) if value is String and value in VALUES else DEFAULT

static func load_value(settings: ConfigFile) -> String:
	return normalize(settings.get_value("video", KEY, DEFAULT))

## The native side's number for a value.
static func mode(value: Variant) -> int:
	return VALUES.find(normalize(value))

static func caption(value: Variant) -> String:
	return LABELS[normalize(value)]

static func choice(value: Variant) -> Dictionary:
	return {"key": KEY, "value": normalize(value), "choices": VALUES.map(func(v: String) -> Dictionary:
		return {"value": v, "label": LABELS[v], "hint": HINTS[v]})}
