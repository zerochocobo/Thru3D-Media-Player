extends RefCounted
## 2D to 3D "3D shift": whose picture moves. Both eyes: each moves half of the parallax, in opposite
## directions. Left or right eye: that one moves all of it and the other shows the picture as it is, clean
## to the last edge; the gaps the moving eye uncovers are then twice as wide. The depth is the same in all
## three, and so is what lies on the screen plane (quest::EyeShares, native/rvm/photo_depth.h).
## One setting for everything made 3D: films, pictures, web pages, streams, scene pictures and the window.
const KEY := "depth_eyes"
const VALUES := ["both", "left", "right"]
const DEFAULT := "both"
const TITLE := "3D shift"
const LABELS := {"both": "Both eyes", "left": "Left eye", "right": "Right eye"}
const HINTS := {
	"both": "Both eyes' pictures move, half each. The stretched strips beside people are at their narrowest.",
	"left": "Only the left eye's picture moves, and the right eye sees the original. The stretched strips are twice as wide, in the left eye only.",
	"right": "Only the right eye's picture moves, and the left eye sees the original. The stretched strips are twice as wide, in the right eye only."}
const INFO := "Which eye's picture moves to make the 3D effect. Applies to videos, pictures, web pages and streaming."

## What every display follows.
static var current := DEFAULT

static func normalize(value: Variant) -> String:
	return str(value) if str(value) in VALUES else DEFAULT

static func load_value(settings: ConfigFile) -> String:
	return normalize(settings.get_value("video", KEY, DEFAULT))

## For the native side: 0 both, 1 the picture's left eye, 2 its right one. [swapped]: a picture shown flipped
## left to right hands its eyes over, and the choice means the viewer's.
static func mode(swapped := false) -> int:
	var index := VALUES.find(current)
	return 3 - index if swapped and index > 0 else index

static func shares(swapped := false) -> Vector2:
	return [Vector2.ONE, Vector2(2, 0), Vector2(0, 2)][mode(swapped)]

static func caption(value: Variant = current) -> String:
	return LABELS[normalize(value)]

static func choice(value: Variant = current) -> Dictionary:
	return {"key": KEY, "value": normalize(value), "choices": VALUES.map(func(name: String) -> Dictionary:
		return {"value": name, "label": LABELS[name], "hint": HINTS[name]})}
