extends SceneTree
## − and + beside the flat screen's distance and size sliders: round steps, hold to repeat,
## one commit per press, limits and the screen lock.
const Menu := preload("res://scripts/player_menu.gd")
const Presets := preload("res://scripts/screen_presets.gd")
const Surface := preload("res://scripts/media_surface.gd")
var checks := 0
var failures: Array[String] = []
var commits := 0
var blocked := 0
var held := false
var state := {"has_video": true, "title": "Fixture", "geometry": 0, "source_uri": "file:///fixture.mp4", "duration_ms": 120000,
	"position_ms": 60000, "playing": true, "screen_distance": 3.0, "screen_scale": 100.0}
func _initialize() -> void: call_deferred("run")
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)
func near(a: float, b: float) -> bool: return absf(a - b) < 0.0001
func ray(button: Dictionary) -> Array: return [button.node.to_global(Vector3(0, 0, 1)), -button.node.global_basis.z]
func press(menu: Node3D, button: Dictionary) -> void:
	var at := ray(button)
	check(menu.ray_hit(at[0], at[1]).get("target") == button.target, "The button has its own ray target")
	held = true; menu.press_pointer("right", at[0], at[1], true)
func release(menu: Node3D, button: Dictionary) -> void:
	var at := ray(button)
	held = false; menu.release_pointer("right", at[0], at[1], true)
func row_for(menu: Node, key: String) -> Dictionary:
	for row in menu._adjust_rows.values():
		if row.key == key: return row
	return {}
func run() -> void:
	var far := Vector3(0.1, 50.0, 0.1); var wide := Vector3(5, 3000, 5)
	for case in [[3.0, true, 3.05], [3.0, false, 2.95], [3.07, true, 3.1], [3.07, false, 3.05], [1.0, false, 0.99], [1.0, true, 1.05],
			[0.99, true, 1.0], [10.0, true, 10.5], [10.0, false, 9.95], [0.1, false, 0.1], [50.0, true, 50.0], [49.8, true, 50.0]]:
		check(near(Presets.nudged(case[0], case[1], far, true), case[2]), "Distance %s %s" % [case[0], "up" if case[1] else "down"])
	for case in [[100.0, true, 101.0], [100.0, false, 99.0], [200.0, true, 205.0], [200.0, false, 199.0], [152.4, true, 153.0],
			[1000.0, true, 1025.0], [1000.0, false, 995.0], [5.0, false, 5.0], [3000.0, true, 3000.0]]:
		check(near(Presets.nudged(case[0], case[1], wide, false), case[2]), "Size %s %s" % [case[0], "up" if case[1] else "down"])
	check(near(Presets.nudged(7.31, true, Vector3(2, 7.33, 0.1), true), 7.33), "A bounded slider stops at its own limit")

	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	menu.state_provider = func(): return state.duplicate(true)
	menu.pointer_held = func(_hand): return held
	menu.adjustment_requested.connect(func(key, value): state[key] = value)
	menu.adjustment_committed.connect(func(): commits += 1)
	menu.screen_lock_blocked.connect(func(_hand): blocked += 1)
	menu.visible = true; menu.section = 1; menu._adjustment = "screen"; menu.refresh()
	if not menu._adjust_rows.values().any(func(row): return row.key == "screen_distance"): menu._activate(Menu.SCREEN_PLACEMENT_GROUP)
	var distance := row_for(menu, "screen_distance"); var size := row_for(menu, "screen_scale")
	check(distance.has("nudges") and size.has("nudges"), "Distance and size carry − and +")
	menu._activate(Menu.SCREEN_SHAPE_GROUP)
	var curve := row_for(menu, "screen_curve")
	check(not curve.has("nudges"), "Other sliders keep the full track")
	menu._activate(Menu.SCREEN_SHAPE_GROUP) # back
	distance = row_for(menu, "screen_distance"); size = row_for(menu, "screen_scale")
	for row in [distance, size]:
		var track: Rect2 = row.button.rect
		check(row.nudges[0].rect.end.x <= track.position.x and row.nudges[1].rect.position.x >= track.end.x, "Buttons sit clear of the track's hit area")
		check(row.nudges[1].rect.end.x <= row.reset.rect.position.x, "+ sits clear of the reset")
		var ends := Vector2(row.nudges[0].rect.position.x - curve.left, curve.left + curve.width - row.nudges[1].rect.end.x)
		check(near(ends.x, ends.y) and ends.x >= 0.0 and ends.x < 0.008, "The row keeps the width of the other sliders")

	press(menu, distance.nudges[1]); release(menu, distance.nudges[1])
	check(near(state.screen_distance, 3.05) and commits == 1, "One press of + moves 5 cm and commits once")
	distance = row_for(menu, "screen_distance")
	check(distance.label.text == "3.05 m", "The value shows the fine step")
	press(menu, distance.nudges[0]); release(menu, distance.nudges[0])
	press(menu, distance.nudges[0]); release(menu, distance.nudges[0])
	check(near(state.screen_distance, 2.95) and commits == 3, "− steps back down")
	size = row_for(menu, "screen_scale")
	press(menu, size.nudges[1]); release(menu, size.nudges[1])
	check(near(state.screen_scale, 101.0), "Size moves 1%")

	# Held: nothing more before the delay, then steady repeats, and none once the ray leaves.
	distance = row_for(menu, "screen_distance")
	var before := commits
	press(menu, distance.nudges[1])
	menu._repeat_nudge()
	check(near(state.screen_distance, 3.0), "A hold waits before repeating")
	for step in 3:
		menu._nudge.next_ms = 0; menu._repeat_nudge()
	check(near(state.screen_distance, 3.15) and commits == before, "A hold repeats without committing each step")
	menu.update_pointer("right", Vector3(5, 5, 1), Vector3.FORWARD, true)
	menu._nudge.next_ms = 0; menu._repeat_nudge()
	check(near(state.screen_distance, 3.15), "Off the button the hold stops repeating")
	release(menu, distance.nudges[1])
	check(commits == before + 1 and menu._nudge.is_empty(), "The release commits the hold once")
	press(menu, distance.nudges[1]); held = false; menu._repeat_nudge()
	check(menu._nudge.is_empty(), "A lost trigger ends the hold")

	state.screen_distance = Surface.DISTANCE_LIMITS.y; menu.refresh()
	distance = row_for(menu, "screen_distance")
	check(not distance.nudges[1].enabled and distance.nudges[0].enabled, "+ is disabled at the far limit")
	state.screen_distance = Surface.DISTANCE_LIMITS.x; menu.refresh()
	distance = row_for(menu, "screen_distance")
	check(distance.nudges[1].enabled and not distance.nudges[0].enabled, "− is disabled at the near limit")

	state.screen_distance = 3.0; state["screen_edit_locked"] = true; menu.refresh()
	distance = row_for(menu, "screen_distance")
	var at := ray(distance.nudges[1])
	menu.press_pointer("right", at[0], at[1], true); menu.release_pointer("right", at[0], at[1], true)
	check(near(state.screen_distance, 3.0) and blocked == 1, "The screen lock blocks the buttons and says so")

	menu.free(); await process_frame
	print("Slider nudge checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
