extends SceneTree
## Holding − or + in the real player keeps stepping for a controller, a bare hand, the eyes and a
## mouse alike, stops when they let go, and saves once.
const Player := preload("res://tests/pressing_app.gd")
const Menu := preload("res://scripts/player_menu.gd")
const HAND := Player.HAND
var checks := 0
var failures: Array[String] = []
var steps := 0
var commits := 0
var app: Node3D
var menu: Node3D
var state := {"has_video": true, "title": "Fixture", "geometry": 0, "source_uri": "file:///fixture.mp4", "duration_ms": 120000,
	"position_ms": 60000, "playing": true, "screen_distance": 3.0, "screen_scale": 100.0}

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: run.call_deferred()

func row_for(key: String) -> Dictionary:
	for row in menu._adjust_rows.values():
		if row.key == key: return row
	return {}

func pass_time(ms: int) -> void:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		app._update_menu_pointer(HAND)
		await process_frame

func run() -> void:
	app = Player.start(self, "slider_nudge_app")
	menu = app.player_menu
	for pair in [[menu.adjustment_requested, app._on_playback_adjustment], [menu.adjustment_committed, app._on_player_adjustment_committed]]:
		check(pair[0].is_connected(pair[1]), "The player listens"); pair[0].disconnect(pair[1])
	menu.state_provider = func(): return state.duplicate(true)
	menu.adjustment_requested.connect(func(key, value): state[key] = value; steps += 1)
	menu.adjustment_committed.connect(func(): commits += 1)
	menu.visible = true; menu.section = 1; menu._adjustment = "screen"; menu.refresh()
	await app.settle(menu)
	menu.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2))
	if row_for("screen_distance").is_empty(): menu._activate(Menu.SCREEN_PLACEMENT_GROUP)
	for way in Player.WAYS:
		for case in [["screen_distance", 1], ["screen_scale", 0]]:
			var where := "%s, %s" % [way, case[0]]
			var row := row_for(case[0])
			check(row.has("nudges") and app.aim_at(menu, int(row.nudges[case[1]].target)), "%s: the button is there" % where)
			app._update_menu_pointer(HAND)
			var before: float = state[case[0]]
			steps = 0; commits = 0
			app.press(way)
			check(steps == 1, "%s: the press moves one step" % where)
			await pass_time(900)
			check(steps >= 3 and steps <= 6 and commits == 0, "%s: held, it keeps stepping (%d, %d saves)" % [where, steps, commits])
			app.let_go(way)
			var after := steps
			check(commits == 1 and menu._nudge.is_empty(), "%s: letting go saves once (%d)" % [where, commits])
			await pass_time(300)
			check(steps == after and commits == 1, "%s: and nothing moves afterwards" % where)
			check((state[case[0]] > before) == (case[1] == 1), "%s: the right way" % where)
	app.queue_free(); await process_frame
	print("Slider nudge in the player: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
