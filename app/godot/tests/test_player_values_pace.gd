extends SceneTree
## The bar's periodic value pass: once per shown second in steady playback, quick otherwise.
const Menu := preload("res://scripts/player_menu.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void:
	var menu := Menu.new()
	var steady := {"playing": true, "playback_state": "playing", "position_ms": 61300, "playback_speed": 1.0,
		"loading_caption": "", "seek_feedback": {}}
	menu._state = steady.duplicate()
	check(menu._next_values_ms(1000) == 1000 + 720, "Steady playback waits for the next shown second")
	menu._state.position_ms = 61950
	check(menu._next_values_ms(1000) == 1000 + Menu.VALUES_REFRESH_MS, "Never sooner than the quick pace")
	menu._state.position_ms = 62000
	check(menu._next_values_ms(0) == 1000, "At most a second")
	menu._state.position_ms = 61300; menu._state.playback_speed = 2.0
	check(menu._next_values_ms(0) == 370, "Faster playback reaches the next second sooner")
	for change in [{"playing": false}, {"playback_state": "paused"}, {"loading_caption": "Buffering"},
			{"seek_feedback": {"target_ms": 5000}}, {"playback_speed": 0.0}]:
		menu._state = steady.duplicate(); menu._state.merge(change, true)
		check(menu._next_values_ms(0) == Menu.VALUES_REFRESH_MS, "Quick pace while " + str(change))
	menu._state = steady.duplicate(); menu._seek_preview = 3000
	check(menu._next_values_ms(0) == Menu.VALUES_REFRESH_MS, "Quick pace during a seek preview")
	menu._seek_preview = -1; menu._favorite_notice = "Added"
	check(menu._next_values_ms(0) == Menu.VALUES_REFRESH_MS, "Quick pace while a notice shows")
	menu._favorite_notice = ""
	menu._refresh_ms = Time.get_ticks_msec() + 5000
	check(not menu.values_due(), "Not due before its time")
	menu._refresh_ms = 0
	check(menu.values_due(), "Due after its time")
	menu.free()
	print("Player values pace: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	quit(1 if failures.size() else 0)
