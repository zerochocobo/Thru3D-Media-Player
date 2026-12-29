extends SceneTree
## Holding a picture control in the real player clears the menu off the picture for a controller, a
## bare hand, the eyes and a mouse alike, tips included, and letting go brings it back.
const Player := preload("res://tests/pressing_app.gd")
const Menu := preload("res://scripts/player_menu.gd")
const HAND := Player.HAND
var checks := 0
var failures: Array[String] = []
var chosen: Array = []
var commits := 0
var app: Node3D
var menu: Node3D
var state := {"has_video": true, "title": "Fixture", "geometry": 0, "source_uri": "file:///fixture.mp4", "duration_ms": 120000,
	"position_ms": 60000, "playing": true, "screen_distance": 3.0, "screen_scale": 100.0,
	"picture_quality_supported": true, "picture_quality_available": true, "picture_quality": true, "picture_denoise": 0}

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: run.call_deferred()

func pass_time(ms: int) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		app._update_menu_pointer(HAND)
		await process_frame

func cleared() -> bool: return not menu._backdrop.visible
func tip_up() -> bool: return is_instance_valid(menu._tooltip) and menu._tooltip.is_visible_in_tree()

## What each kind of control is on the page now showing.
func target_of(kind: String) -> int:
	match kind:
		"slider":
			for target in menu._adjust_rows:
				if menu._adjust_rows[target].key == "exposure": return target
		"preset":
			for button in menu._buttons:
				if menu._grade_preset_target(int(button.target)): return int(button.target)
		"option":
			for button in menu._buttons:
				var item: Dictionary = menu.choices.targets.get(int(button.target), {})
				if item.get("key", "") == "picture_denoise" and int(item.get("value", 0)) == 2: return int(button.target)
	return -1

func run() -> void:
	app = Player.start(self, "slider_hold_app")
	menu = app.player_menu
	for pair in [[menu.adjustment_requested, app._on_playback_adjustment], [menu.adjustment_committed, app._on_player_adjustment_committed], [menu.setting_requested, app._on_player_setting]]:
		check(pair[0].is_connected(pair[1]), "The player listens"); pair[0].disconnect(pair[1])
	menu.state_provider = func(): return state.duplicate(true)
	menu.adjustment_requested.connect(func(key, value): state[key] = value)
	menu.adjustment_committed.connect(func(): commits += 1)
	menu.setting_requested.connect(func(key, value): chosen.append([key, value]))
	menu.visible = true; menu.section = 1; menu.refresh()
	await app.settle(menu)
	menu.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2))
	menu._activate(Menu.SETTINGS_TILE + Menu.OPERATIONS[1].find("color_grade"))
	for kind in ["option", "slider", "preset"]:
		menu._activate(Menu.PICTURE_QUALITY_TAB + (0 if kind == "option" else 1))
		for way in Player.WAYS:
			var where := "%s, %s" % [way, kind]
			var target := target_of(kind)
			check(target >= 0 and app.aim_at(menu, target), "%s: the control is there" % where)
			menu._tips[target] = "About this control"
			chosen.clear(); commits = 0
			app._update_menu_pointer(HAND)
			await pass_time(850) # Long enough for the eyes' tip as well.
			check(tip_up() and not cleared(), "%s: resting on it shows its tip" % where)
			app.press(way); await pass_time(100)
			check(not cleared(), "%s: a tap leaves the menu" % where)
			await pass_time(500)
			check(cleared(), "%s: held, the menu leaves the picture" % where)
			check(not tip_up(), "%s: and so does the tip" % where)
			if kind == "option": check(chosen == [["picture_denoise", 2]], "%s: the held option applies once (%s)" % [where, chosen])
			app.let_go(way); await pass_time(60)
			check(not cleared(), "%s: letting go brings the menu back" % where)
			if kind == "slider": check(commits == 1, "%s: and saves once (%d)" % [where, commits])
			if kind == "option": check(chosen.size() == 1, "%s: and does not apply it again" % where)
	app.queue_free(); await process_frame
	print("Slider hold in the player: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
