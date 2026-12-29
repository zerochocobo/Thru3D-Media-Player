extends SceneTree
## Holding the delete button in the real player: a controller, a bare hand, the eyes and a mouse each
## have to be seen as still pressing, over the library by itself and over the one beside a film.
const Actions := preload("res://scripts/library_file_actions.gd")
const Platform := preload("res://tests/render_bulk_delete.gd").Platform
const Player := preload("res://tests/pressing_app.gd")
const HAND := Player.HAND
var checks := 0
var failures: Array[String] = []
var app: Node3D
var menu: Node3D
var platform: Platform

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: run.call_deferred()

func hold(way: String, seconds: float) -> void:
	app.press(way)
	while seconds > 0.0:
		app._update_menu_pointer(HAND)
		if menu._hold: menu._hold.tick(0.1)
		seconds -= 0.1

func ask() -> void:
	var actions: RefCounted = menu.file_actions
	actions.pending = 0; actions.mover.pending = 0; actions.batch_running = false; actions.uncertain = false
	actions.reset(); actions.set_enabled(true)
	menu.section = menu.Section.LOCAL; menu.view_mode = "list"; menu._local_all_files = true; menu.status = ""; menu.scroll = 0
	menu._local_stack = [{"id": "/storage/emulated/0/Movies", "title": "Movies"}]
	menu._local_entries = []
	for i in 6: menu._local_entries.append({"title": "%d.mp4" % i, "uri": "file:///storage/emulated/0/Movies/%d.mp4" % i, "size": 1000, "modified": 100, "kind": "video", "can_delete": true, "can_rename": true})
	menu.visible = true; menu.refresh()
	actions.toggle(menu.rows[0]); actions.action(Actions.SELECT_ALL); actions.action(Actions.DELETE_FILE)

func run() -> void:
	app = Player.start(self, "bulk_delete_app")
	menu = app.recent_menu
	platform = Platform.new(); menu.platform = platform
	menu.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2))
	for beside in [false, true]:
		if beside:
			menu.reparent(app.player_menu, false); app.player_menu.visible = true
			app.player_menu.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2))
			app.player_menu.expanded_library = menu
		menu.compact = beside
		for way in Player.WAYS:
			var where := "%s, %s" % [way, "beside a film" if beside else "library"]
			ask(); await process_frame
			var sent := platform.calls
			check(menu.file_actions.modal == "delete" and app.aim_at(menu, Actions.TRASH), "%s: the question is open" % where)
			app._update_menu_pointer(HAND)
			hold(way, 1.0)
			check(menu.holding() and platform.calls == sent, "%s: the press is held" % where)
			app.let_go(way); app._update_menu_pointer(HAND)
			check(not menu.holding(), "%s: letting go ends it" % where)
			hold(way, 1.5); check(platform.calls == sent, "%s: two short holds do not add up" % where)
			hold_on(0.8)
			check(platform.calls == sent + 1 and platform.last.operation == "trash", "%s: two seconds start it" % where)
			app.let_go(way)
			check(menu.file_actions.batch_running and menu.visible, "%s: and letting go changes nothing" % where)
	app.queue_free(); await process_frame; platform.free()
	print("Bulk delete in the player: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func hold_on(seconds: float) -> void:
	while seconds > 0.0:
		app._update_menu_pointer(HAND)
		menu._hold.tick(0.1); seconds -= 0.1
