extends SceneTree
## Hand-gesture evidence for exported logs (GSG7JWKE): a real joint recognizer is driven by synthetic
## pinch ratios; problem pinches, near misses and unarmed pinches are logged, clean ones only counted.
const Diagnostics := preload("res://scripts/hand_gesture_diagnostics.gd")
const Hand := preload("res://scripts/hand_pointer.gd")
const Pointer := Hand
const Log := preload("res://scripts/diagnostic_log.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
var checks := 0
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/hand-gesture-diagnostics")

var trace: RefCounted
var pointer: RefCounted
var now := 0
## What the probe reports: the menu label and the control under the ray (null for none).
var menu := "library:0:0"
var target: Variant = 5

func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: _run.call_deferred()

func probe(_hand: String, ray: Variant) -> Dictionary:
	var context := {"menu": menu, "hand_lock": false, "picture_capture": false}
	if ray == null or menu.is_empty(): return context
	context["on_menu"] = target != null
	context["_hit"] = [1, target] if target != null else null
	return context

func frame(ratio: Variant, direction := Vector3.FORWARD) -> void:
	var sample := {} if ratio == null else {"source": "hand", "provider": "joints",
		"ray": [Vector3.ZERO, direction.normalized()], "ratio": float(ratio), "scale": 1.0}
	var event: Dictionary = pointer.update(sample, 1.0 / 72.0)
	trace.observe(now, "right_hand", sample, event, pointer, probe)
	var delivered := {"right_hand": event}
	trace.dispatched(now, delivered, probe)
	now += 14

func frames(ratio: Variant, count: int, direction := Vector3.FORWARD) -> void:
	for i in count: frame(ratio, direction)

## Opens long enough first that the recognizer takes it as a new pinch (Hand.REPRESS_SECONDS).
func pinch() -> void:
	frames(0.8, 20); frames(0.1, 4); frames(0.8, 4)

func logged() -> Array:
	var events := []
	if not FileAccess.file_exists(Log.path): return events
	for line in FileAccess.get_file_as_string(Log.path).split("\n", false):
		var entry: Variant = JSON.parse_string(line)
		if entry is Dictionary and entry.event in ["hand_gesture", "hand_gesture_window"]: events.append(entry)
	return events

func reset() -> void:
	if FileAccess.file_exists(Log.path): DirAccess.remove_absolute(Log.path)
	trace = Diagnostics.new(); pointer = Hand.new()
	menu = "library:0:0"; target = 5

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var saved := [Log.path, Log.rotated_path, Privacy.mode, Privacy.vault]
	Log.path = output.path_join("events.jsonl"); Log.rotated_path = output.path_join("events.1.jsonl")
	Privacy.mode = Privacy.ALL; Privacy.vault = null

	reset()
	pinch()
	expect(trace.totals.get("pinches") == 1 and trace.totals.get("clean") == 1, "A pinch on a control is counted as clean")
	expect(logged().is_empty(), "A clean pinch writes no event of its own")
	var clean: Dictionary = trace.recent.back()
	expect(clean.outcome == "released" and clean.same_target and clean.press.on_menu and clean.press_delivered, "The clean pinch keeps its press and release")
	expect(clean.min_ratio == 0.1 and clean.close_ms > 0, "The ratio and closing time of the pinch are kept")
	expect(not clean.has("_hit") and not clean.press.has("_hit") and not clean.has("_direction"), "No hit target or ray leaves the module")

	reset()
	target = null
	pinch()
	var events := logged()
	expect(events.size() == 1 and events[0].details.kind == "pinch" and not events[0].details.press.on_menu,
		"A pinch beside every control of an open menu is logged")
	expect(trace.totals.get("off_target_presses") == 1, "It counts as an off-target press")

	reset()
	frames(0.8, 3); frames(0.1, 3)
	target = 6
	frames(0.1, 1, Vector3(0.3, 0, -1)); frames(0.8, 4, Vector3(0.3, 0, -1))
	events = logged()
	expect(events.size() == 1 and not events[0].details.same_target and events[0].details.release_on_menu,
		"A pinch that slides onto another control is logged")
	expect(float(events[0].details.travel) > 10.0 and float(events[0].details.max_travel) >= float(events[0].details.travel),
		"The ray's travel during the pinch is in degrees")
	expect(trace.totals.get("slid_off") == 1, "It counts as slid off")

	reset()
	frames(0.8, 3); frames(0.1, 4); frame(null)
	events = logged()
	expect(events.size() == 1 and events[0].details.outcome == "lost", "Losing the hand mid-pinch is logged as lost")
	expect(trace.totals.get("ray_lost") == 1, "The lost ray is counted")

	reset()
	frames(0.8, 3); frames(0.33, 5); frames(0.8, 3)
	events = logged()
	expect(events.size() == 1 and events[0].details.kind == "near_miss" and events[0].details.min_ratio == 0.33 \
		and events[0].details.closed_samples == 0 and events[0].details.ended == "opened", "A pinch short of the threshold is a near miss")
	reset()
	frames(0.8, 3); frames(0.2, 1); frames(0.8, 3)
	events = logged()
	expect(events.size() == 1 and events[0].details.kind == "near_miss" and events[0].details.closed_samples == 1,
		"A single closed sample, short of the two the recognizer needs, is a near miss")
	expect(trace.totals.get("pinches", 0) == 0, "and no pinch")

	reset()
	frames(0.1, 6); frames(0.8, 4)
	events = logged()
	expect(events.size() == 1 and events[0].details.kind == "unarmed" and events[0].details.ms > 0,
		"A hand found already pinched is logged as unarmed")

	reset()
	frames(0.8, 3); frames(0.1, 4); frames(0.35, 6); frames(0.38, 6); frames(0.8, 3)
	expect(trace.totals.get("near_misses", 0) == 0, "The slack after a release is not a near miss")

	reset()
	frames(0.8, 3); frames(0.1, 4); frames(0.35, 3); frames(0.1, 4); frames(0.8, 4)
	expect(trace.totals.get("pinches") == 1 and trace.totals.get("absorbed") == 1 and trace.totals.get("represses", 0) == 0,
		"A pinch that flickers open and closes again at once stays one pinch and is counted as absorbed")
	expect(logged().is_empty(), "With the fingers barely apart it writes nothing")
	reset()
	frames(0.8, 3); frames(0.1, 4); frames(0.8, 3); frames(0.1, 4); frames(0.8, 4)
	events = logged()
	expect(events.size() == 1 and events[0].details.kind == "absorbed" and trace.totals.get("near_misses", 0) == 0,
		"A re-close after the fingers opened wide is logged as absorbed, not as a near miss")
	reset()
	frames(0.8, 3); frames(0.1, 4); frames(0.8, 20); frames(0.1, 4); frames(0.8, 4)
	events = logged()
	expect(events.size() == 1 and int(events[0].details.get("repress_ms", -1)) > Pointer.REPRESS_SECONDS * 1000 		and trace.totals.get("represses") == 1, "A second pinch just past the window still counts as a re-press")
	reset()
	pinch(); frames(0.8, 30); pinch()
	expect(logged().is_empty() and trace.totals.get("represses", 0) == 0, "Two unhurried pinches stay clean")

	reset()
	target = null
	for i in 40: pinch()
	var pinches := logged().filter(func(entry): return entry.event == "hand_gesture")
	expect(pinches.size() == Diagnostics.EVENTS_PER_MINUTE and trace.suppressed == 40 - Diagnostics.EVENTS_PER_MINUTE,
		"Problem pinches are capped per minute")
	now += Diagnostics.SUMMARY_MS
	frame(0.8)
	var windows := logged().filter(func(entry): return entry.event == "hand_gesture_window")
	expect(windows.size() == 1 and windows[0].details.counts.pinches == 40 and windows[0].details.counts.off_target_presses == 40,
		"A window summary counts every pinch, logged or not")
	now += Diagnostics.SUMMARY_MS
	frame(0.8)
	expect(logged().filter(func(entry): return entry.event == "hand_gesture_window").size() == 1, "A quiet window writes nothing")
	expect(JSON.parse_string(JSON.stringify(trace.snapshot())) is Dictionary and trace.snapshot().recent.size() == Diagnostics.RECENT_LIMIT,
		"The snapshot is bounded export JSON")

	reset()
	Privacy.mode = Privacy.LOCAL
	target = null
	pinch()
	expect(logged().is_empty() and trace.recent.is_empty() and not trace.snapshot().recording, "Nothing is kept while history is not recorded")

	Log.path = saved[0]; Log.rotated_path = saved[1]; Privacy.mode = saved[2]; Privacy.vault = saved[3]
	if failures.is_empty(): print("PASS hand gesture diagnostics: %d checks" % checks)
	else:
		for failure in failures: push_error("FAIL: " + failure)
		print("FAILED hand gesture diagnostics: %d of %d" % [failures.size(), checks])
	quit(0 if failures.is_empty() else 1)
