extends SceneTree
## Gaze and pinch (gaze_pinch.gd): on PICO OS 6 always; the eyes aim, a pinch anywhere selects, a
## held pinch drags by the hand; the log summarises every minute.
const Gaze := preload("res://scripts/gaze_pinch.gd")
const Hand := preload("res://scripts/hand_pointer.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Page := preload("res://scripts/controls_page.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Trial := preload("res://scripts/hand_trial.gd")
var checks := 0
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/gaze-pinch")

class Plugin extends RefCounted:
	var state := 0
	func has_java_method(method: String) -> bool: return method == "gaze_pinch_state"
	func gaze_pinch_state() -> int: return state

class TrialPlugin extends Plugin:
	func has_java_method(method: String) -> bool:
		return method in ["gaze_pinch_state", "arm_hand_trial", "hand_trial_state", "hand_trial_offered"]
	func arm_hand_trial() -> bool: return true
	func hand_trial_state() -> int: return 0
	func hand_trial_offered() -> bool: return true

func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: _run.call_deferred()

func gaze(state: int, pico := true) -> RefCounted:
	var plugin := Plugin.new()
	plugin.state = state
	var result := Gaze.new()
	result.start(plugin, pico)
	return result

func logged() -> Array:
	var events := []
	if not FileAccess.file_exists(Log.path): return events
	for line in FileAccess.get_file_as_string(Log.path).split("
", false):
		var entry: Variant = JSON.parse_string(line)
		if entry is Dictionary and entry.event == "gaze_pinch": events.append(entry.details)
	return events

func eyes(direction: Vector3, confidence := XRPose.XR_TRACKING_CONFIDENCE_HIGH) -> XRPositionalTracker:
	var tracker := XRPositionalTracker.new()
	tracker.name = Gaze.TRACKER
	var transform := Transform3D(Basis.looking_at(direction), Vector3(0, 1.6, 0))
	tracker.set_pose("default", transform, Vector3.ZERO, Vector3.ZERO, confidence)
	return tracker

## A hand in the lap: thumb and index around `center`, the knuckle behind them.
func lap_hand(center: Vector3, ratio: float) -> XRHandTracker:
	var tracker := XRHandTracker.new()
	tracker.has_tracking_data = true
	tracker.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	for joint in Hand.JOINTS: tracker.set_hand_joint_flags(joint, Hand.POSITION_FLAGS)
	shape(tracker, center, ratio)
	return tracker

func shape(tracker: XRHandTracker, center: Vector3, ratio: float) -> void:
	var index := center + Vector3(0.035 * ratio, 0, 0)
	var knuckle := center + Vector3(0, 0, 0.07)
	var points := [center - Vector3(0.035 * ratio, 0, 0), index, knuckle, knuckle.lerp(index, 0.36), knuckle.lerp(index, 0.7)]
	for i in Hand.JOINTS.size(): tracker.set_hand_joint_transform(Hand.JOINTS[i], Transform3D(Basis.IDENTITY, points[i]))

## One frame of main.gd's hand input with gaze: sample, update, observe.
func frame(model: RefCounted, pointer: RefCounted, tracker: XRHandTracker, ray: Array) -> Dictionary:
	var point: Variant = Hand.pinch_position(tracker, Transform3D.IDENTITY, 1.0)
	var sample: Dictionary = model.sample("right_hand", tracker, ray, point, pointer.down, 1.0)
	var event: Dictionary = pointer.update(sample, 1.0 / 72)
	model.observe("right_hand", sample, event, pointer, point)
	return event

func frames(model: RefCounted, pointer: RefCounted, tracker: XRHandTracker, ray: Array, count: int) -> Dictionary:
	var result := {"pressed": false, "released": false, "cancelled": false}
	for i in count:
		var event := frame(model, pointer, tracker, ray)
		for key in result: result[key] = result[key] or event[key]
	return result

## Frames of main.gd's hand input with the runtime's click `pinched`.
func system_step(model: RefCounted, pointer: RefCounted, tracker: XRHandTracker, action: XRPositionalTracker, ray: Array,
		pinched: bool, count: int) -> Dictionary:
	action.set_input("trigger_click", pinched)
	var result := {"pressed": false, "released": false}
	for i in count:
		var point: Variant = Hand.pinch_position(tracker, Transform3D.IDENTITY, 1.0)
		var sample: Dictionary = model.sample("right_hand", tracker, ray, point, pointer.down, 1.0, action)
		var event: Dictionary = pointer.update(sample, 1.0 / 72)
		model.observe("right_hand", sample, event, pointer, point)
		for key in result: result[key] = result[key] or event[key]
	return result

func angle(a: Vector3, b: Vector3) -> float: return rad_to_deg(a.angle_to(b))

## One frame as main.gd runs it: track the eyes, then the hand with the runtime's click.
func tracked_step(model: RefCounted, pointer: RefCounted, tracker: XRHandTracker, action: XRPositionalTracker,
		eye: Vector3, pinched: bool) -> Dictionary:
	var ray: Variant = model.track([Vector3(0, 1.6, 0), eye.normalized()], 1.0 / 72)
	action.set_input("trigger_click", pinched)
	var point: Variant = Hand.pinch_position(tracker, Transform3D.IDENTITY, 1.0) if tracker else null
	var sample: Dictionary = model.sample("right_hand", tracker, ray, point, pointer.down, 1.0, action)
	var event: Dictionary = pointer.update(sample, 1.0 / 72)
	model.observe("right_hand", sample, event, pointer, point)
	return event

## A pinch is aimed where the eyes were when it began, not where PICO's click finds them (press_ray).
func _press_lookback() -> void:
	var a := Vector3(0, 0, -1)
	var b := Vector3(-0.35, 0, -1).normalized()  # about 19 degrees off: the next button
	var action := XRPositionalTracker.new()
	action.name = "right_hand"
	action.profile = Hand.HAND_PROFILES[0]

	# The fingers start closing while the eyes are on A; they leave for B before the click arrives.
	var model := gaze(Gaze.ON | Gaze.SYSTEM_PINCH)
	var pointer := Hand.new()
	var hand := lap_hand(Vector3(0.15, 0.85, -0.05), 0.8)
	for i in 30: tracked_step(model, pointer, hand, action, a, false)
	shape(hand, Vector3(0.15, 0.85, -0.05), 0.3)
	for i in 4: tracked_step(model, pointer, hand, action, a, false)
	for i in 4: tracked_step(model, pointer, hand, action, b, false)
	var event := tracked_step(model, pointer, hand, action, b, true)
	expect(event.pressed and angle(pointer.ray[1], a) < 1.0, "The click selects what the eyes were on when the pinch began (%.1f)" % angle(pointer.ray[1], a))
	for i in 10: tracked_step(model, pointer, hand, action, b, true)
	expect(pointer.down and angle(pointer.ray[1], a) < 1.0, "and the held pinch stays there while the eyes look on")
	var minute: Dictionary = model.snapshot().minute
	expect(minute.press_lookbacks == 1 and minute.onsets == 1 and minute.max_onset_ms >= 90 and minute.max_onset_ms <= 130
		and minute.max_press_shift > 15.0, "The minute logs the lookback, the onset and the shift (%s)" % [minute])
	tracked_step(model, pointer, hand, action, b, false)

	# The eyes were beside the button as the fingers closed and hopped onto it: it lit up, and the
	# click is its. With the earlier gaze on a control too, the earlier one still wins.
	for on_b in [true, false]:
		model = gaze(Gaze.ON | Gaze.SYSTEM_PINCH)
		model.lands = func(_hand: String, ray: Array) -> bool: return angle(ray[1], b) < 1.0 or (not on_b and angle(ray[1], a) < 1.0)
		pointer = Hand.new()
		hand = lap_hand(Vector3(0.15, 0.85, -0.05), 0.8)
		for i in 30: tracked_step(model, pointer, hand, action, a, false)
		shape(hand, Vector3(0.15, 0.85, -0.05), 0.3)
		for i in 4: tracked_step(model, pointer, hand, action, a, false)
		for i in 4: tracked_step(model, pointer, hand, action, b, false)
		event = tracked_step(model, pointer, hand, action, b, true)
		if on_b:
			expect(event.pressed and angle(pointer.ray[1], b) < 1.0, "Nothing where the eyes were, a control where they are: the click is the lit control's (%.1f)" % angle(pointer.ray[1], b))
			expect(model.snapshot().minute.press_kept == 1 and model.snapshot().minute.press_lookbacks == 0, "and the minute counts it")
		else:
			expect(event.pressed and angle(pointer.ray[1], a) < 1.0, "A control where the eyes were still takes the click")
		tracked_step(model, pointer, hand, action, b, false)

	# Eyes on B before the fingers start closing: B, as it always was.
	shape(hand, Vector3(0.15, 0.85, -0.05), 0.8)
	for i in 30: tracked_step(model, pointer, hand, action, b, false)
	shape(hand, Vector3(0.15, 0.85, -0.05), 0.3)
	for i in 8: tracked_step(model, pointer, hand, action, b, false)
	event = tracked_step(model, pointer, hand, action, b, true)
	expect(event.pressed and angle(pointer.ray[1], b) < 0.01, "A steady pinch is aimed exactly as before")
	tracked_step(model, pointer, hand, action, b, false)

	# Without joints: PRESS_LATENCY back.
	var bare := gaze(Gaze.ON | Gaze.SYSTEM_PINCH)
	var lapped := Hand.new()
	for i in 30: tracked_step(bare, lapped, null, action, a, false)
	for i in 3: tracked_step(bare, lapped, null, action, b, false)
	event = tracked_step(bare, lapped, null, action, b, true)
	expect(event.pressed and angle(lapped.ray[1], a) < 1.0 and bare.snapshot().minute.onsets_unknown == 1,
		"Without joints the click looks back PRESS_LATENCY")
	tracked_step(bare, lapped, null, action, b, false)
	for i in 12: tracked_step(bare, lapped, null, action, b, false)
	event = tracked_step(bare, lapped, null, action, b, true)
	expect(event.pressed and angle(lapped.ray[1], b) < 0.01, "but not past the eyes' arrival a while ago")

	# Onset mid-glance: the first frame the eyes settled.
	var history := [[0.0, [Vector3.ZERO, a]], [0.1, [Vector3.ZERO, a]], [0.11, [Vector3.ZERO, a.slerp(b, 0.5)]],
		[0.12, [Vector3.ZERO, b]], [0.13, [Vector3.ZERO, b]]]
	expect(angle(Gaze.history_ray(history, 0.11)[1], b) < 0.01, "Onset mid-glance: where the eyes landed")
	expect(angle(Gaze.history_ray(history, 0.1)[1], a) < 0.01, "Onset on the last frame before leaving: where they were")
	# A hop of a few degrees is eased by the smoothing: no frame steps far, the eyes are moving all the same.
	var eased := [[0.0, [Vector3.ZERO, a]], [0.1, [Vector3.ZERO, a]]]
	var near := a.rotated(Vector3.UP, deg_to_rad(4.0))
	for i in 4: eased.append([0.1 + (i + 1) / 72.0, [Vector3.ZERO, a.slerp(near, (i + 1) / 4.0)]]) 
	for i in 4: eased.append([0.1 + (i + 5) / 72.0, [Vector3.ZERO, near]])
	expect(angle(Gaze.history_ray(eased, 0.1 + 2.5 / 72.0)[1], near) < 0.01, "Onset during an eased hop: where it ended")
	expect(Gaze.history_ray(history, -0.1) == null and Gaze.history_ray([], 0.0) == null, "No history that far back: none")

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var saved := [Log.path, Log.rotated_path, Privacy.mode, Privacy.vault]
	Log.path = output.path_join("events.jsonl"); Log.rotated_path = output.path_join("events.1.jsonl")
	Privacy.mode = Privacy.ALL; Privacy.vault = null

	if FileAccess.file_exists(Log.path): DirAccess.remove_absolute(Log.path)
	var other := gaze(Gaze.ON, false)
	expect(not other.enabled() and not other.active(), "Other packages never turn it on")
	var off := gaze(Gaze.OFF)
	expect(not off.enabled() and not off.active() and logged().is_empty(), "Not PICO OS 6: off and silent")
	var missing := gaze(Gaze.UNAVAILABLE)
	expect(missing.enabled() and not missing.active(), "Requested without the extension: enabled, not active")
	var on := gaze(Gaze.ON)
	expect(on.active() and on.offered() and not on.choose(true) and not on.tick(100.0, true) and not missing.offered(), "On, with a switch that has nothing to take back; none without the extension")
	var started := logged().filter(func(entry): return entry.phase == "start")
	expect(started.size() == 2 and started.back().enabled, "Each start is logged")
	on.confirm("controller", "", false); on.confirm("hand", "joints", true)
	var first := logged().filter(func(entry): return entry.phase == "first_selection")
	expect(first.size() == 1 and first[0].source == "controller", "The first selection is logged once, with its input")

	# The eyes' ray.
	var ahead: Variant = Gaze.gaze_ray(eyes(Vector3(0, 0, -1)), Transform3D.IDENTITY, 1.0)
	expect(ahead is Array and ahead[0].is_equal_approx(Vector3(0, 1.6, 0)) and ahead[1].is_equal_approx(Vector3(0, 0, -1)), "The gaze pose is the ray")
	var moved: Variant = Gaze.gaze_ray(eyes(Vector3(0, 0, -1)), Transform3D(Basis.IDENTITY, Vector3(1, 0, 0)), 2.0)
	expect(moved is Array and moved[0].is_equal_approx(Vector3(1, 3.2, 0)), "Origin and world scale apply")
	expect(Gaze.gaze_ray(eyes(Vector3(0, 0, -1), XRPose.XR_TRACKING_CONFIDENCE_NONE), Transform3D.IDENTITY, 1.0) == null, "No confidence, no gaze")
	expect(Gaze.gaze_ray(null, Transform3D.IDENTITY, 1.0) == null and Gaze.gaze_ray(XRPositionalTracker.new(), Transform3D.IDENTITY, 1.0) == null,
		"No tracker or pose, no gaze")

	# A hand in the lap selects where the eyes look.
	var model := gaze(Gaze.ON)
	var pointer := Hand.new()
	var hand := lap_hand(Vector3(0.15, 0.85, -0.05), 0.8)
	var look: Array = [Vector3(0, 1.6, 0), Vector3(0, 0, -1)]
	var lap_ray: Dictionary = Hand.joint_sample(hand, "right_hand", Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0)), Transform3D.IDENTITY, 1.0)
	expect(not lap_ray.has("ray"), "The hand ray ignores a hand in the lap")
	frames(model, pointer, hand, look, 6)
	expect(pointer.ray != null and angle(pointer.ray[1], look[1]) < 0.5 and pointer.armed and model.drives("right_hand"), "The pointer follows the eyes")
	shape(hand, Vector3(0.15, 0.85, -0.05), 0.15)
	var pressed := frames(model, pointer, hand, look, 4)
	expect(pressed.pressed and pointer.down, "A pinch in the lap selects")
	var before: Vector3 = pointer.ray[1]
	var away: Array = [Vector3(0, 1.6, 0), Vector3(0.6, 0, -0.8).normalized()]
	frames(model, pointer, hand, away, 20)
	expect(angle(pointer.ray[1], before) < 0.5, "While held, looking away does not move the drag")
	shape(hand, Vector3(0.175, 0.86, -0.06), 0.15)
	frames(model, pointer, hand, away, 30)
	expect(angle(pointer.ray[1], before) < 0.01, "Closing the fingers moves the hand 2.5 cm: the ray stays put, so it is a click")
	shape(hand, Vector3(0.25, 0.85, -0.05), 0.15)
	frames(model, pointer, hand, away, 30)
	var turned := angle(pointer.ray[1], before)
	expect(turned > 5.0 and turned < 7.0 and pointer.ray[1].x > before.x, "10 cm of hand turns the drag about 6 degrees, the same way (%.1f)" % turned)
	shape(hand, Vector3(0.25, 0.85, -0.05), 0.8)
	var released := frames(model, pointer, hand, away, 6)
	expect(released.released and not pointer.down and angle(pointer.ray[1], away[1]) < 0.5, "Opening releases and the eyes aim again")
	expect(model._locks.is_empty(), "The drag lock is gone")
	if FileAccess.file_exists(Log.path): DirAccess.remove_absolute(Log.path)
	# Frames count at most 0.1 s each, so a minute is 600 of them: half with gaze.
	for i in 301: model.track(look, 0.1)
	for i in 301: model.track(null, 0.1)
	var minutes := logged().filter(func(entry): return entry.phase == "minute")
	expect(minutes.size() == 1 and minutes[0].gaze_percent == 50 and minutes[0].presses == 1 and minutes[0].drags == 1
		and minutes[0].max_drag_degrees > 5.0, "A minute's summary: gaze share, pinches, drags")

	# Lost joints keep the eyes but cannot select; no gaze leaves the hand ray to main.gd.
	var vague := XRHandTracker.new()
	var empty: Dictionary = model.sample("left_hand", vague, look, null, false, 1.0)
	expect(not empty.has("ray") and empty.source == "hand", "Without joints there is no pinch, so no ray")
	expect(Gaze.drag_ray({"origin": Vector3.ZERO, "direction": Vector3.FORWARD, "point": null}, Vector3.ONE, 1.0)[1] == Vector3.FORWARD,
		"A drag without a pinch point keeps the locked ray")

	# A blink keeps the last gaze ray for a second; once the eyes were seen no hand points by itself.
	var blink: RefCounted = gaze(2)
	expect(not blink.owns_hands() and blink.track(null, 0.1) == null, "Before the eyes are seen the hands keep their rays")
	expect(blink.track(look, 0.1) == look and blink.owns_hands(), "Seen once, the eyes own the hands")
	var held_rays := range(9).map(func(_i): return blink.track(null, 0.1))
	expect(held_rays.all(func(ray): return ray == look), "A blink keeps the last gaze ray")
	blink.track(null, 0.1)
	expect(blink.track(null, 0.1) == null and blink.owns_hands(), "A longer gap gives no ray, and still no hand ray")
	var lost: Dictionary = blink.sample("right_hand", lap_hand(Vector3(0.25, 0.85, -0.05), 0.8), null, null, false, 1.0)
	expect(not lost.has("ray"), "Without gaze an open hand has no pointer")
	var gap_pointer = Hand.new()
	var gap_hand := lap_hand(Vector3(0.25, 0.85, -0.05), 0.8)
	frames(blink, gap_pointer, gap_hand, look, 4)
	shape(gap_hand, Vector3(0.25, 0.85, -0.05), 0.15)
	frames(blink, gap_pointer, gap_hand, look, 6)
	var held_gap: Dictionary = blink.sample("right_hand", gap_hand, null, Hand.pinch_position(gap_hand, Transform3D.IDENTITY, 1.0), true, 1.0)
	expect(gap_pointer.down and held_gap.has("ray") and angle(held_gap.ray[1], look[1]) < 0.5, "A held pinch keeps its locked ray through a gap")
	blink.sample("left_hand", null, look, null, false, 1.0)
	expect(blink._minute.gaze_gaps == 1 and blink._minute.longest_gap_ms >= 1000 and blink._minute.joint_missing_frames == 1,
		"The minute counts gaze gaps, the longest, and hands without joints")
	# A system overlay is not an eye gap: no gap, no gazeless frames, and no stale ray afterwards.
	var overlay: RefCounted = gaze(2)
	overlay.track(look, 0.1)
	for i in 65: overlay.track(null, 0.1, false)
	var refocused: Variant = overlay.track(null, 0.1)
	expect(refocused == null and overlay._minute.gaze_gaps == 0 and overlay._minute.longest_gap_ms == 0
		and overlay._minute.frames == 2 and overlay._minute.gaze_frames == 1 and overlay._minute.unfocused_ms >= 6400,
		"Unfocused time counts apart from gaze gaps and does not hold the old ray")
	overlay.track(look, 0.1)
	overlay.track(null, 0.1)
	expect(overlay._minute.gaze_gaps == 1, "Gaps count again once the eyes are back")
	# A resting gaze shakes about a degree; the drawn dot should not (PICO's system draws none).
	var steady: RefCounted = gaze(2)
	var frame := 1.0 / 72.0
	var center := Vector3.FORWARD
	var shaken := func(i: int) -> Array:
		var tilt := deg_to_rad(0.8 if i % 2 == 0 else -0.8)
		var side := deg_to_rad(0.6 if i % 3 == 0 else -0.4)
		return [Vector3.ZERO, center.rotated(Vector3.UP, side).rotated(Vector3.RIGHT, tilt)]
	var worst := 0.0
	for i in 144:
		var out: Array = steady.track(shaken.call(i), frame)
		if i > 36: worst = maxf(worst, angle(out[1], center))
	expect(worst < 0.35, "A shaking gaze gives a steady ray (%.2f degrees from the centre)" % worst)
	expect(steady._minute.rest_frames > 100 and steady._minute.smoothed_turn < steady._minute.raw_turn * 0.2,
		"The minute logs the shake before and after smoothing")
	var glance := [Vector3.ZERO, center.rotated(Vector3.UP, deg_to_rad(15.0))]
	expect(angle(steady.track(glance, frame)[1], glance[1]) < 0.01 and steady._filter == 0.0, "A glance to another button is taken at once")
	var near := [Vector3.ZERO, glance[1].rotated(Vector3.UP, deg_to_rad(3.0))]
	var settled: Array = []
	for i in 8: settled = steady.track(near, frame)
	expect(angle(settled[1], near[1]) < 1.0, "A small move is most of the way there within about a tenth of a second (%.2f)" % angle(settled[1], near[1]))
	for i in 16: settled = steady.track(near, frame)
	expect(angle(settled[1], near[1]) < 0.3, "and arrives within a third of a second (%.2f)" % angle(settled[1], near[1]))
	# A Space Pro's tracker strays every 18th frame for a frame or a few, some degrees off, and returns.
	# The third within two seconds shows what the tracker does; from then on they do not move the ray.
	var rested := [Vector3.ZERO, center]
	for length in [1, 2, 3]:
		for degrees in [4.0, 9.0, 19.0]:
			var stray: RefCounted = gaze(2)
			var strayed := [Vector3.ZERO, center.rotated(Vector3.RIGHT, deg_to_rad(degrees))]
			var furthest := 0.0
			var on_at := -1
			for i in 360:
				var out: Array = stray.track(strayed if i % 18 >= 18 - length else rested, frame)
				if on_at < 0 and stray._filter > 0.0: on_at = i
				# The third stray was still followed; the ray is back from it within half a second.
				if i >= 90: furthest = maxf(furthest, angle(out[1], center))
			expect(on_at == 54 and furthest < 0.05 and stray._minute.strays == 19 and stray._minute.longest_stray_frames == length
				and absf(stray._minute.max_stray_degrees - degrees) < 0.2 and stray._minute.filter_seconds > 4.0,
				"%d stray frames %d degrees off: after three the ray stays, and they are counted (%.3f, %d, on at %d)" % [length, int(degrees), furthest, stray._minute.strays, on_at])
	# What a noisy tracker or a quick look could do does not turn the wait on: small ones, or too few.
	var small: RefCounted = gaze(2)
	var small_stray := [Vector3.ZERO, center.rotated(Vector3.RIGHT, deg_to_rad(2.5))]
	for i in 360: small.track(small_stray if i % 18 == 17 else rested, frame)
	expect(small._filter == 0.0 and small._minute.strays == 19 and small._minute.filter_seconds == 0.0, "Strays under 3 degrees are counted and smoothed as ever")
	var rare: RefCounted = gaze(2)
	for i in 1440: rare.track(glance if i % 90 == 89 else rested, frame)
	expect(rare._filter == 0.0 and rare._minute.strays == 15, "A stray every second and a quarter does not turn the wait on (%d)" % rare._minute.strays)
	# With the wait on: a glance comes 42 ms late and whole, and the wait lasts ten seconds past the last stray.
	var filtered := func() -> RefCounted:
		var result: RefCounted = gaze(2)
		for i in 80: result.track(glance if i % 18 == 17 else rested, frame)
		return result
	var waiting: RefCounted = filtered.call()
	var early := 0.0
	for i in 3: early = maxf(early, angle(waiting.track(glance, frame)[1], center))
	expect(waiting._filter > 9.0 and early < 0.6 and angle(waiting.track(glance, frame)[1], glance[1]) < 0.01,
		"While the tracker strays a glance to another button is taken whole after 42 ms (%.2f before)" % early)
	for i in 700: waiting.track(glance, frame)
	expect(waiting._filter > 0.0, "The wait is still on 9.7 seconds after the last stray")
	for i in 30: waiting.track(glance, frame)
	expect(waiting._filter == 0.0 and angle(waiting.track(rested, frame)[1], center) < 0.01, "and off after ten: a glance is taken at once again")
	# A stray gives its own origin too (half the eye distance to one side, the 0.19.12 recording): held
	# with the direction, or the dot steps that far across the menu.
	var sided: RefCounted = filtered.call()
	var side_stray := [Vector3(0.032, 0, 0), glance[1]]
	var stepped := 0.0
	for i in 190:
		var out: Array = sided.track(side_stray if i % 18 >= 16 else rested, frame)
		stepped = maxf(stepped, (out[0] as Vector3).length() + deg_to_rad(angle(out[1], center)))
	expect(stepped < 0.0001 and sided._minute.origin_strays == 10 and sided._minute.max_stray_origin_mm == 32,
		"A stray's origin is held with its direction (%.4f, %d strays %d mm off)" % [stepped, sided._minute.origin_strays, sided._minute.max_stray_origin_mm])
	var unwaited: RefCounted = gaze(2)
	var plain_origin := 0.0
	for i in 40: plain_origin = maxf(plain_origin, (unwaited.track(side_stray if i == 20 else rested, frame)[0] as Vector3).length())
	expect(is_equal_approx(plain_origin, 0.032) and unwaited._minute.origin_strays == 1, "and passed on as ever where the tracker does not stray")
	# The tenth of a second after a glance, with the ray still catching up, is no gap for strays.
	var beside := [Vector3.ZERO, center.rotated(Vector3.UP, deg_to_rad(4.0))]
	for wait in [true, false]:
		var chasing: RefCounted = filtered.call() if wait else gaze(2)
		var chased := 0.0
		for i in 12:
			var out: Array = chasing.track(glance if i in [6, 7] else beside, frame)
			if i >= 6: chased = maxf(chased, angle(out[1], beside[1]))
		expect(chased < 1.5 if wait else chased > 10.0, "A stray off a glance the ray is still catching up with is %s (%.2f)" % ["waited out" if wait else "followed as ever without the wait", chased])
	# The eyes moving on from there are waited on once (42 ms) and then followed.
	var onward: RefCounted = filtered.call()
	var arrived := 99.0
	for i in 11: arrived = angle(onward.track(glance if i >= 6 else beside, frame)[1], glance[1])
	expect(arrived < 0.01, "A second glance right after the first is there 42 ms later (%.2f)" % arrived)
	# A stray longer than the wait is followed, and logged when it comes back.
	var long_stray: RefCounted = filtered.call()
	for i in 20: long_stray.track(glance if i < 6 else rested, frame)
	expect(long_stray._minute.late_strays == 1, "A stray that outlasts the wait is counted (%d)" % long_stray._minute.late_strays)
	# The eyes following something moving: no stalls once under way.
	for strays in [false, true]:
		var pursuit: RefCounted = filtered.call() if strays else gaze(2)
		var pursued := 0.0
		for i in 144:
			var moving := [Vector3.ZERO, center.rotated(Vector3.UP, deg_to_rad(i * 20.0 / 72.0))]
			var lag := angle(pursuit.track(moving, frame)[1], moving[1])
			if i > 36: pursued = maxf(pursued, lag)
		expect(pursued < 2.6, "The ray keeps up with a 20 degrees a second pursuit (%.2f degrees behind, wait %s)" % [pursued, strays])
	# The head turning past what the eyes hold moves the gaze through the head steadily. The wait is for
	# jumps from rest: re-armed on every catch-up it let the ray fall 6 degrees behind 15 times a second.
	for hz in [72.0, 90.0]:
		for speed in [60.0, 90.0, 100.0, 120.0]:
			var holding: RefCounted = filtered.call()
			var behind := 0.0
			for i in int(hz):
				var held := [Vector3.ZERO, center.rotated(Vector3.UP, deg_to_rad(i * speed / hz))]
				var lag := angle(holding.track(held, 1.0 / hz)[1], held[1])
				if i > hz * 0.2: behind = maxf(behind, lag)
			expect(holding._filter > 0.0 and behind < 2.6, "The ray keeps up with the gaze crossing the head at %d degrees a second at %d Hz (%.2f behind)" % [int(speed), int(hz), behind])
	# Dropped frames double a step of that crossing: one wait at most, not one for every doubled step.
	for speed in [100.0, 150.0, 250.0]:
		var uneven: RefCounted = filtered.call()
		var crossed := 0.0
		var lag_before := 0.0
		var stalls := 0
		for i in 144:
			var uneven_step := frame * (3.0 if i % 4 == 3 else 1.0)
			crossed += speed * uneven_step
			var drift := [Vector3.ZERO, center.rotated(Vector3.UP, deg_to_rad(crossed))]
			var uneven_lag := angle(uneven.track(drift, uneven_step)[1], drift[1])
			if uneven_lag > 6.0 and lag_before <= 6.0: stalls += 1
			lag_before = uneven_lag
		expect(stalls <= 1, "A crossing at %d degrees a second with dropped frames stalls the ray once at most (%d)" % [int(speed), stalls])
	# A stray before a blink is not carried into the gaze after it; a glance a blink interrupts is followed.
	var blinking: RefCounted = filtered.call()
	blinking.track(glance, frame)
	blinking.track(null, frame)
	expect(angle(blinking.track(rested, frame)[1], center) < 0.3, "A stray before a blink leaves the ray where the eyes open")
	for i in 3: blinking.track(glance, frame)
	blinking.track(null, frame)
	expect(angle(blinking.track(glance, frame)[1], glance[1]) < 0.01, "A glance a blink interrupts is there when the eyes open")
	var turning: RefCounted = gaze(2)
	var eye := Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(5.0))
	var head_lag := 0.0
	for i in 40:
		var head := Basis(Vector3.UP, deg_to_rad(i * 1.5))
		var ray: Array = [Vector3.ZERO, (head * eye).normalized()]
		head_lag = maxf(head_lag, angle(turning.track(ray, frame, true, head)[1], ray[1]))
	expect(head_lag < 0.01, "A head turn moves the gaze ray at once (%.3f)" % head_lag)
	if FileAccess.file_exists(Log.path): DirAccess.remove_absolute(Log.path)
	for i in 4400: steady.track(shaken.call(i), frame)
	var shake_minutes := logged().filter(func(entry): return entry.phase == "minute")
	expect(shake_minutes.size() == 1 and shake_minutes[0].jitter_mdeg > 500 and shake_minutes[0].smoothed_jitter_mdeg < shake_minutes[0].jitter_mdeg / 5,
		"The summary has the shake in millidegrees (%s)" % [shake_minutes.map(func(m): return [m.jitter_mdeg, m.smoothed_jitter_mdeg])])
	var snapshot: Dictionary = model.snapshot()
	expect(snapshot.state == "on" and snapshot.driving == ["right_hand"] and JSON.parse_string(JSON.stringify(snapshot)) is Dictionary,
		"The snapshot is export JSON")

	# PICO's click decides the pinch, as everywhere else on the headset; the joints give the drag.
	if FileAccess.file_exists(Log.path): DirAccess.remove_absolute(Log.path)
	var system := gaze(Gaze.ON | Gaze.SYSTEM_PINCH)
	var opened := logged().filter(func(entry): return entry.phase == "start")
	expect(system.active() and system.system_pinch and opened.size() == 1 and opened[0].system_pinch, "With the runtime's hand interaction the start says so")
	expect(not on.system_pinch, "Without it, joints pinch")
	var action := XRPositionalTracker.new()
	action.name = "right_hand"
	action.profile = Hand.HAND_PROFILES[0]
	var runtime_pointer := Hand.new()
	var lap := lap_hand(Vector3(0.15, 0.85, -0.05), 0.8)
	system_step(system, runtime_pointer, lap, action, look, false, 3)
	expect(runtime_pointer.provider == "hand_profile" and runtime_pointer.ray != null and angle(runtime_pointer.ray[1], look[1]) < 0.5,
		"The eyes aim, PICO's click owns the pinch")
	# KDEABEGK: eight quick pinches the runtime clicked for, the fingers barely moving.
	shape(lap, Vector3(0.15, 0.85, -0.05), 0.3)
	var taps := 0
	for i in 8:
		taps += int(system_step(system, runtime_pointer, lap, action, look, true, 9).pressed)
		expect(system_step(system, runtime_pointer, lap, action, look, false, 9).released, "Each runtime release releases (%d)" % i)
	expect(taps == 8, "Eight runtime clicks are eight selects, not one long press (%d)" % taps)
	shape(lap, Vector3(0.15, 0.85, -0.05), 0.1)
	expect(not system_step(system, runtime_pointer, lap, action, look, false, 6).pressed, "Closed joints without the runtime's click press nothing")
	shape(lap, Vector3(0.15, 0.85, -0.05), 0.8)
	expect(system_step(system, runtime_pointer, lap, action, look, true, 4).pressed, "The runtime's click presses with the fingers apart too")
	system_step(system, runtime_pointer, lap, action, look, false, 4)
	# A held click drags by the joints' pinch point, as a joint pinch does.
	system_step(system, runtime_pointer, lap, action, look, true, 4)
	shape(lap, Vector3(0.25, 0.85, -0.05), 0.8)
	system_step(system, runtime_pointer, lap, action, look, true, 30)
	var dragged := angle(runtime_pointer.ray[1], look[1])
	expect(runtime_pointer.down and dragged > 5.0 and dragged < 7.0, "A held click drags by the hand (%.1f)" % dragged)
	system_step(system, runtime_pointer, lap, action, look, false, 4)
	var counted: Dictionary = system.snapshot().minute
	expect(counted.runtime_presses == 10 and counted.system_open_highs >= 4 and counted.system_frames > 100 and counted.drags == 1,
		"The minute counts runtime clicks, clicks with open fingers, and drags")
	# Without the runtime's click the joints decide, as on other headsets.
	var silent := XRPositionalTracker.new()
	silent.name = "right_hand"
	silent.profile = Hand.HAND_PROFILES[0]
	var joint_pointer := Hand.new()
	var joint_hand := lap_hand(Vector3(0.15, 0.85, -0.05), 0.8)
	var joint_sample: Dictionary = system.sample("right_hand", joint_hand, look, null, false, 1.0, silent)
	expect(joint_sample.provider == "joints" and joint_sample.has("ray"), "No runtime click: the joints pinch")
	var bare := XRPositionalTracker.new()
	bare.name = "right_hand"
	bare.profile = "/interaction_profiles/bytedance/pico4s_controller"
	expect(Gaze.system_click(bare) == null and Gaze.system_click(null) == null, "No hand profile, no runtime click")

	# A hand without joints (low in the lap): the eyes aim, the runtime's click selects, no beam.
	var lapped := Hand.new()
	var clicks := {"pressed": 0, "released": 0}
	for pinched in [false, false, true, true, false, false, true, false]:
		action.set_input("trigger_click", pinched)
		var runtime: Dictionary = system.sample("left_hand", null, look, null, lapped.down, 1.0, action)
		var event: Dictionary = lapped.update(runtime, 1.0 / 72)
		system.observe("left_hand", runtime, event, lapped, null)
		for key in clicks: clicks[key] += int(event[key])
	expect(clicks.pressed == 2 and clicks.released == 2 and lapped.provider == "hand_profile" and angle(lapped.ray[1], look[1]) < 0.5
		and system.drives("left_hand"), "Without joints each runtime click is one select along the gaze, beamless")
	expect(system.sample("left_hand", null, null, null, false, 1.0, action).is_empty(), "Without gaze no pointer")
	expect(not on.sample("left_hand", null, look, null, false, 1.0, action).has("ray"), "Without the runtime's hand interaction or joints no pointer")
	expect(system.snapshot().minute.joint_missing_frames >= 8, "The minute counts frames without joints")

	# Refused eye tracking: a hand pointing by itself still clicks with PICO's own trigger_click.
	expect(gaze(Gaze.OFF).runtime_value_pinch(true) and not system.runtime_value_pinch(true)
		and not gaze(Gaze.OFF).runtime_value_pinch(false), "Older PICO keep the value thresholds; gaze headsets and others do not")
	var saved_value: bool = Hand.runtime_value_pinch
	Hand.runtime_value_pinch = system.runtime_value_pinch(true)
	var own := XRControllerTracker.new()
	own.name = "right_hand"
	own.set_tracker_profile(Hand.HAND_PROFILES[0])
	own.set_pose("aim", Transform3D(Basis.IDENTITY, Vector3(0.2, 1.3, -0.5)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	var beam := Hand.new()
	var own_presses := 0
	# KDEABEGK's right hand: the value stays above 0.25 while PICO's click opens and closes 8 times.
	for i in 17:
		own.set_input("trigger", 0.0 if i == 0 else 0.55)
		own.set_input("trigger_click", i % 2 == 1)
		own_presses += int(beam.update(Hand.runtime_sample(own, Transform3D.IDENTITY, 1, false), 0.05).pressed)
	expect(own_presses == 8, "Without the eyes 8 PICO clicks are 8 selects, not one long press (%d)" % own_presses)
	Hand.runtime_value_pinch = saved_value

	# The native gesture trial is not offered where gaze is on.
	var trial_plugin := TrialPlugin.new()
	var trial := Trial.new()
	trial_plugin.state = Gaze.ON | Gaze.SYSTEM_PINCH
	trial.start(trial_plugin, true)
	var plain := Trial.new()
	trial_plugin.state = 0
	plain.start(trial_plugin, true)
	expect(not trial.offered and plain.offered, "No native gesture entry with gaze; still there without it")

	# The Gestures tab has the switch wherever the eyes can point; off, nothing is offered.
	var menu := Menu.new(); root.add_child(menu)
	menu.settings_provider = func(): return {"version": "0.19.7"}
	menu.toggle(); menu.section = Menu.Section.SETTINGS; menu.tab = Menu.CONTROLS_TAB
	var page: Page = menu.controls_page
	page.gaze_pinch = gaze(Gaze.OFF); page.mode = 1; menu.refresh()
	expect(not menu._buttons.any(func(button): return button.target == Page.GAZE_PINCH), "No gaze switch where the eyes are not on")
	var plain_row: float = menu._buttons.filter(func(button): return button.target == Page.PINCH_HAND)[0].rect.get_center().y
	var aside := gaze(Gaze.ON | Gaze.SYSTEM_PINCH)
	page.gaze_pinch = aside; menu.refresh()
	var switches: Array = menu._buttons.filter(func(button): return button.target in [Page.GAZE_PINCH, Page.GAZE_PINCH + 1])
	expect(switches.size() == 2 and switches[0].enabled and switches[1].enabled, "The Gestures tab has the eye row: On and Off")
	var hand_row: float = menu._buttons.filter(func(button): return button.target == Page.PINCH_HAND)[0].rect.get_center().y
	expect(is_equal_approx(switches[0].rect.get_center().y, plain_row) and is_equal_approx(switches[1].rect.get_center().y, plain_row)
		and hand_row < plain_row - 0.06, "on a row of its own, above the hand row it pushes down")
	var asked := []
	menu.setting_changed.connect(func(key, value): asked.append([key, value]))
	page.action(Page.GAZE_PINCH + 1)
	page.action(Page.GAZE_PINCH)
	expect(asked == [["gaze_pinch", false], ["gaze_pinch", true]], "Off sets the eyes aside and On takes them back, with no restart step (%s)" % [asked])

	# Set aside for the run: no gaze ray, no hand owned, PICO's click still selects.
	var forward_ray := [Vector3(0, 1.6, 0), Vector3.FORWARD]
	aside.track(forward_ray, 1.0 / 72)
	expect(aside.owns_hands() and aside.active(), "The eyes own the hands before the switch")
	expect(aside.choose(false) and aside.paused and not aside.active() and not aside.owns_hands() and aside.enabled(), "The switch sets the eyes aside at once")
	expect(not aside.choose(false), "Setting them aside twice changes nothing")
	expect(aside.track(forward_ray, 1.0 / 72) == null and not aside.drives("right_hand"), "No gaze ray while they are aside")
	expect(not aside.runtime_value_pinch(true), "The hands still select with PICO's click")
	menu.refresh()
	expect(aside.awaiting_hand() and aside.guard_left() == 20, "A hand has to select within 20 s")
	var off_text := func() -> String: return str(menu._buttons.filter(func(button): return button.target == Page.GAZE_PINCH + 1)[0].node.get_child(0).text)
	expect(off_text.call().ends_with("20") and off_text.call().length() > 3, "Off reads as the confirmation, with the seconds left (%s)" % off_text.call())
	for i in 35: aside.tick(0.1, true)
	var built: int = menu._buttons.size(); page.gaze_tick()
	expect(off_text.call().ends_with("17") and menu._buttons.size() == built, "and counts down in place (%s)" % off_text.call())
	aside._guard = 0.0
	# Unfocused time does not run the guard; 20 focused seconds without a hand give the eyes back, once.
	for i in 400: aside.tick(0.1, false)
	var returns := 0
	for i in 195: returns += int(aside.tick(0.1, true))
	expect(returns == 0 and aside.paused, "The eyes stay aside for the first 19.5 s")
	for i in 20: returns += int(aside.tick(0.1, true))
	expect(returns == 1 and not aside.paused and aside.active(), "Without a hand's selection the eyes point again (%d)" % returns)
	aside.track(forward_ray, 1.0 / 72)
	expect(aside.owns_hands(), "and own the hands again")
	# A hand's selection keeps them aside for the run.
	aside.choose(false)
	expect(aside.hand_selected("hand", "hand_profile") and not aside.hand_selected("hand", "hand_profile"), "A hand's selection confirms once")
	menu.refresh()
	expect(not off_text.call().ends_with("0") and not off_text.call().contains("1"), "Confirmed, Off is plain again (%s)" % off_text.call())
	for i in 400: returns += int(aside.tick(0.1, true))
	expect(returns == 1 and aside.paused and aside.guard_left() == 0, "Confirmed, the eyes stay aside")
	expect(aside.choose(true) and aside.active(), "The switch takes the eyes back")
	var phases: Array = logged().map(func(entry): return str(entry.get("phase", "")) + ":" + str(entry.get("reason", "")))
	expect(phases.has("paused:user") and phases.has("resumed:no_hand_selection") and phases.has("hand_confirmed:") and phases.has("resumed:user"),
		"The log tells each switch")

	# A saved choice starts the run with the eyes aside, waiting for nothing; the switch takes them back.
	var kept_plugin := Plugin.new()
	kept_plugin.state = Gaze.ON | Gaze.SYSTEM_PINCH
	var kept := Gaze.new()
	kept.start(kept_plugin, true, true)
	expect(kept.paused and not kept.active() and kept.offered() and not kept.awaiting_hand(), "A saved choice starts with the eyes aside")
	var kept_returns := 0
	for i in 400: kept_returns += int(kept.tick(0.1, true))
	expect(kept_returns == 0 and kept.paused and kept.track(forward_ray, 1.0 / 72) == null, "and no guard gives them back")
	expect(kept.choose(true) and kept.active(), "The switch takes them back")
	kept_plugin.state = Gaze.UNAVAILABLE
	var absent := Gaze.new()
	absent.start(kept_plugin, true, true)
	expect(not absent.paused and not absent.offered(), "A saved choice does nothing where the eyes cannot point")
	expect(logged().any(func(entry): return entry.get("phase") == "paused" and entry.get("reason") == "saved"), "The log tells the saved choice")

	# Aside, a raised hand points with its own joint ray and selects with PICO's click; a hand in the lap does not point.
	var raised := lap_hand(Vector3(0.2, 1.3, -0.4), 0.8)
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	var joints := Hand.joint_sample(raised, "right_hand", head, Transform3D.IDENTITY, 1.0)
	expect(joints.has("ray"), "A raised hand has a joint ray")
	var clicker := XRControllerTracker.new()
	clicker.name = "right_hand"
	clicker.set_tracker_profile(Hand.HAND_PROFILES[0])
	clicker.set_pose("aim", Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	clicker.set_input("trigger_click", false)
	var by_hand: Dictionary = aside.hand_sample(joints, clicker, true)
	expect(by_hand.get("provider") == "hand_profile" and by_hand.get("ray") == joints.ray and by_hand.get("pinched") == false and by_hand.get("smooth") == true,
		"The joint ray with PICO's click (%s)" % [by_hand])
	var own_ray := Hand.new()
	var hand_presses := 0
	for i in 17:
		clicker.set_input("trigger_click", i % 2 == 1)
		hand_presses += int(own_ray.update(aside.hand_sample(joints, clicker, true), 0.05).pressed)
	expect(hand_presses == 8, "8 PICO clicks on the joint ray are 8 selects (%d)" % hand_presses)
	expect(aside.hand_sample(joints, clicker, false) == joints and aside.hand_sample(joints, null, true) == joints, "Distrusted or without a click, the joints decide")
	var resting: Dictionary = aside.hand_sample({"source": "hand", "provider": "joints"}, clicker, true)
	expect(not resting.has("ray") and resting.get("provider") == "hand_profile", "A hand without a joint ray does not point")

	_press_lookback()

	Log.path = saved[0]; Log.rotated_path = saved[1]; Privacy.mode = saved[2]; Privacy.vault = saved[3]
	if failures.is_empty(): print("PASS gaze pinch: %d checks" % checks)
	else:
		for failure in failures: push_error("FAIL: " + failure)
		print("FAILED gaze pinch: %d of %d" % [failures.size(), checks])
	quit(0 if failures.is_empty() else 1)
