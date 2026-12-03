extends SceneTree
## The PICO hand trial (hand_trial.gd): offered on PICO OS 6 only, one launch at a time, and a
## trial nobody can point and select in gives up by itself. The settings entry asks before restarting.
const Trial := preload("res://scripts/hand_trial.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Page := preload("res://scripts/controls_page.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
var checks := 0
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/hand-trial")

class Plugin extends RefCounted:
	var state := 0
	var arms := 0
	var armed := true
	var os6 := true
	var methods := ["arm_hand_trial", "hand_trial_state", "hand_trial_offered"]
	func has_java_method(method: String) -> bool: return method in methods
	func hand_trial_state() -> int: return state
	func hand_trial_offered() -> bool: return os6
	func arm_hand_trial() -> bool:
		arms += 1
		return armed

func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: _run.call_deferred()

func logged() -> Array:
	var events := []
	if not FileAccess.file_exists(Log.path): return events
	for line in FileAccess.get_file_as_string(Log.path).split("\n", false):
		var entry: Variant = JSON.parse_string(line)
		if entry is Dictionary and entry.event == "hand_trial": events.append(entry.details)
	return events

func trial(state: int, pico := true, os6 := true) -> RefCounted:
	if FileAccess.file_exists(Log.path): DirAccess.remove_absolute(Log.path)
	var plugin := Plugin.new()
	plugin.state = state; plugin.os6 = os6
	var result := Trial.new()
	result.start(plugin, pico)
	return result

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var saved := [Log.path, Log.rotated_path, Privacy.mode, Privacy.vault]
	Log.path = output.path_join("events.jsonl"); Log.rotated_path = output.path_join("events.1.jsonl")
	Privacy.mode = Privacy.ALL; Privacy.vault = null

	var other := trial(Trial.TRIAL, false)
	expect(not other.offered and not other.active() and not other.arm(), "Other packages never offer or arm the trial")
	var old := Trial.new()
	var bare := Plugin.new(); bare.methods = []
	old.start(bare, true)
	expect(not old.offered, "A plugin without the trial offers nothing")
	var missing := Trial.new()
	missing.start(null, true)
	expect(not missing.offered and not missing.tick(30.0, true), "No plugin, no trial")

	var pico4 := trial(Trial.COMPATIBLE, true, false)
	expect(not pico4.offered and not pico4.arm(), "PICO 4 / 4 Ultra (before OS 6) are not offered the trial")
	var older := Trial.new()
	var plain := Plugin.new(); plain.methods = ["arm_hand_trial", "hand_trial_state"]
	older.start(plain, true)
	expect(not older.offered, "A plugin that cannot tell the OS offers nothing")
	var leftover := trial(Trial.TRIAL, true, false)
	expect(leftover.offered and leftover.active(), "A trial launch still shows its entry, so it can be ended")

	var normal := trial(Trial.COMPATIBLE)
	expect(normal.offered and not normal.active() and logged().is_empty(), "A normal PICO launch is compatible and logs nothing")
	for i in 400: expect(not normal.tick(0.1, true), "A compatible launch has no guard") if i == 399 else normal.tick(0.1, true)
	normal.confirm("hand", "joints")
	expect(not normal.confirmed, "and nothing to confirm")
	expect(normal.arm() and normal._plugin.arms == 1 and logged() == [{"phase": "request", "armed": true}], "Arming asks the plugin once and is logged")
	normal._plugin.armed = false
	expect(not normal.arm() and logged().back() == {"phase": "request", "armed": false}, "A request that could not be written is logged as such")

	var unsupported := trial(Trial.UNAVAILABLE)
	expect(not unsupported.active() and logged() == [{"phase": "start", "enabled": false}], "A runtime without the extension is logged and stays compatible")
	expect(not unsupported.tick(30.0, true), "and has no guard")

	var silent := trial(Trial.TRIAL)
	expect(silent.active() and logged() == [{"phase": "start", "enabled": true}], "A trial launch is logged")
	var fired := 0
	for i in 150: fired += int(silent.tick(0.1, false))
	expect(fired == 0 and silent.snapshot().waited_ms == 0, "Time without input focus does not count")
	for i in 190: fired += int(silent.tick(0.1, true))
	expect(fired == 0, "The guard holds through nineteen focused seconds")
	fired += int(silent.tick(5.0, true))
	expect(fired == 0 and silent.snapshot().waited_ms < Trial.GUARD_MS, "A long frame counts as a tenth of a second at most")
	for i in 12: fired += int(silent.tick(0.1, true))
	expect(fired == 1 and silent.expired and logged().back() == {"phase": "timeout"}, "Then it gives up once")
	silent.confirm("hand", "hand_profile")
	expect(not silent.confirmed, "A select after giving up changes nothing")

	var used := trial(Trial.TRIAL)
	for i in 30: used.tick(0.1, true)
	used.audit("left_hand", true); used.audit("left_hand", false); used.audit("left_hand", false)
	used.confirm("hand", "hand_profile")
	used.confirm("controller", "controller")
	var events := logged()
	expect(used.confirmed and events.size() == 3 and events[1].phase == "distrusted" and events[1].hand == "left_hand",
		"A hand whose runtime select fell silent is logged once")
	expect(events[2].phase == "confirmed" and events[2].provider == "hand_profile" and int(events[2].ms) == 3000, "The first select confirms the trial")
	for i in 400: fired = int(used.tick(0.1, true))
	expect(fired == 0 and not used.expired, "A confirmed trial never restarts by itself")
	var snapshot: Dictionary = used.snapshot()
	expect(snapshot.state == "trial" and snapshot.confirmed and snapshot.distrusted == ["left_hand"] and JSON.parse_string(JSON.stringify(snapshot)) is Dictionary,
		"The snapshot is export JSON")

	# The settings entry: Gestures tab, PICO only, a second press restarts.
	var menu := Menu.new(); root.add_child(menu)
	menu.settings_provider = func(): return {"version": "0.19.7"}
	menu.toggle(); menu.section = Menu.Section.SETTINGS; menu.tab = Menu.CONTROLS_TAB
	var page: Page = menu.controls_page
	var asked := []
	menu.setting_changed.connect(func(key, value): if key == "hand_trial": asked.append(value))
	page.mode = 1; menu.refresh()
	expect(not menu._buttons.any(func(button): return button.target == Page.HAND_TRIAL), "Without a trial the Gestures tab is unchanged")
	page.hand_trial = other; menu.refresh()
	expect(not menu._buttons.any(func(button): return button.target == Page.HAND_TRIAL), "Other packages show no entry")
	page.hand_trial = trial(Trial.COMPATIBLE); menu.refresh()
	var entry: Array = menu._buttons.filter(func(button): return button.target == Page.HAND_TRIAL)
	expect(entry.size() == 1 and entry[0].enabled and not entry[0].get("selected", false), "PICO shows the entry, off")
	page.mode = 0; menu.refresh()
	expect(not menu._buttons.any(func(button): return button.target == Page.HAND_TRIAL), "Only on the Gestures tab")
	page.mode = 1; menu.refresh()
	expect(page.action(Page.HAND_TRIAL) and asked.is_empty() and page.trial_armed, "The first press only asks")
	page.action(Page.MODE + 1)
	expect(not page.trial_armed and asked.is_empty(), "Leaving the question drops it")
	page.action(Page.HAND_TRIAL); page.action(Page.HAND_TRIAL)
	expect(asked == [true] and not page.trial_armed, "The second press restarts into the trial")
	page.hand_trial = trial(Trial.TRIAL); menu.refresh()
	page.action(Page.HAND_TRIAL); page.action(Page.HAND_TRIAL)
	expect(asked == [true, false], "During a trial the entry restarts into a normal launch")
	page.hand_trial = trial(Trial.UNAVAILABLE); menu.refresh()
	entry = menu._buttons.filter(func(button): return button.target == Page.HAND_TRIAL)
	page.action(Page.HAND_TRIAL); page.action(Page.HAND_TRIAL)
	expect(entry.size() == 1 and not entry[0].enabled and asked.size() == 2, "A headset without the extension shows it disabled")

	Log.path = saved[0]; Log.rotated_path = saved[1]; Privacy.mode = saved[2]; Privacy.vault = saved[3]
	if failures.is_empty(): print("PASS hand trial: %d checks" % checks)
	else:
		for failure in failures: push_error("FAIL: " + failure)
		print("FAILED hand trial: %d of %d" % [failures.size(), checks])
	quit(0 if failures.is_empty() else 1)
