extends RefCounted
## How many splats a model opens with: the number last set on the slider, kept for every model
## opened after it, within what this class of headset can still be used at. The number is kept as
## it was set, and only held back on opening. Nothing set means the slider's own start.
##
## The same number costs one model far more than another, so a model opened this way is watched:
## under ten frames a second for two seconds and it goes back to the start, once, until the slider
## is touched. That never changes the number kept.
##
## Where a model opens in full by itself (Windows) there is nothing to keep.
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const SECTION := "model_viewer"
const KEY := "splat_points"
## Quest 3 drew a 1.17 million splat model at actual size at 35 fps with 300 000 and at 26 with
## 587 000 (2026-12-25). The lower tier is an estimate; no headset of that class was measured.
const OPENING_MOST := {Budget.LOW: 150_000, Budget.HIGH: 300_000}
const SLOWEST_FPS := 10
const SLOW_USEC := 2_000_000
## A longer frame is a hitch (a shader, the headset taken off): it counts as this much and no more.
const LONGEST_USEC := 250_000

var app: Node
var _watched: Object
var _last := 0
var _frames := 0
var _spent := 0

func kept() -> int:
	var settings: Variant = app.get("settings") if app else null
	var value: Variant = settings.get_value(SECTION, KEY, 0) if settings is ConfigFile else 0
	return maxi(0, int(value)) if value is int or value is float else 0

## `available`: every splat of the model held in memory. Returns what it opens with; 0 for its own start.
func open(visual: Object, available: int, tier: String) -> int:
	stop()
	var start: int = visual.default_point_limit()
	var points := mini(mini(kept(), int(OPENING_MOST.get(tier, OPENING_MOST[Budget.LOW]))), available)
	if start <= 0 or points <= start: return 0
	visual.set_viewer_limit(points)
	_watched = visual
	return points

## The slider was let go at `points`, or reset (0).
func keep(visual: Object, points: int, available: int) -> void:
	stop()
	if visual.default_point_limit() >= available: return
	# The far end means all of it, which in a small model is no wish for fewer in a large one.
	var value := maxi(kept(), points) if points >= available else points
	if value == kept() or not app or not app.get("settings") is ConfigFile: return
	app.settings.set_value(SECTION, KEY, value if value > 0 else null)
	app.settings.save(app.settings_path)

## Called every frame. True once, when the model has just been put back to its start.
func lowered(now_usec: int) -> bool:
	if not is_instance_valid(_watched): return false
	var frame := now_usec - _last
	var first := _last == 0
	_last = now_usec
	if first: return false
	_frames += 1
	_spent += clampi(frame, 0, LONGEST_USEC)
	if _spent < SLOW_USEC: return false
	var slow := _frames * 1_000_000 < SLOWEST_FPS * _spent
	pause()
	if not slow: return false
	_watched.set_viewer_limit(0)
	stop()
	return true

## The headset is showing something else: these frames say nothing about the model.
func pause() -> void:
	_last = 0
	_frames = 0
	_spent = 0

func stop() -> void:
	_watched = null
	pause()
