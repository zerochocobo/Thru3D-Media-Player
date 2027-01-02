extends SceneTree
## late_start.gd: on a headset the library comes up before the toolbox, reading mode, scenes, model
## viewer, drawing and puzzles exist. Nothing may trip over a part that is still missing, every way
## into one builds it on the spot, and none of them is compiled along with main.gd again.
const LateStart := preload("res://scripts/late_start.gd")
const Late := {
	"concert_environment": "res://scripts/environments/galaxy_concert/concert.gd", "terrace_environment": "res://scripts/environments/aegean_terrace.gd",
	"toolbox": "res://scripts/toolbox/tool_session.gd", "pc_desktop": "res://scripts/toolbox/pc_desktop.gd",
	"book": "res://scripts/book_reader.gd", "beach_environment": "res://scripts/environments/private_beach_interaction.gd",
	"scenery_menu": "res://scripts/scenery_menu.gd", "scenery": "res://scripts/scenery_controller.gd",
	"scene_import": "res://scripts/scene_import/scene_import_controller.gd", "scene_decor": "res://scripts/scene_import/scene_decor.gd",
	"model_viewer": "res://scripts/model_viewer/model_viewer.gd", "doodle": "res://scripts/toolbox/doodle_session.gd",
	"puzzle_game": "res://scripts/puzzle/puzzle_host.gd"}
const ACTIONS := ["trigger_click", "grip_click", "ax_button", "by_button", "primary_click", "menu_button"]
var failures: Array[String] = []
var checks := 0
var folder := "user://late_start_test"

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("FAIL: " + label)

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	_order()
	load("res://scenes/main.tscn")
	for part in Late: check(not ResourceLoader.has_cached(Late[part]), "main.gd does not compile " + Late[part])
	check(not ResourceLoader.has_cached("res://environments/magic_cottage/workshop.gd"), "nor the attic")
	check(not ResourceLoader.has_cached("res://environments/galaxy_concert/venue.gd"), "nor the stadium")
	await _arrives()
	await _asked_early()
	await _starts_in_a_scene()
	await _speed()
	await _at_once()
	print("test_late_start: %d checks, %d failed %s" % [checks, failures.size(), failures])
	quit(1 if failures else 0)

func _order() -> void:
	var built := []
	var late := LateStart.new()
	late.add("a", [], func(): built.append("a"))
	check(built == ["a"] and not late.waiting(), "unstaged parts are built where they are named")
	late = LateStart.new()
	late.staged = true
	built.clear()
	late.need("c")
	late.add("a", [], func(): built.append("a"))
	late.add("b", [], func(): late.need("a"); built.append("b"))
	late.add("c", [], func(): built.append("c"))
	late.add("d", [], func(): built.append("d"), true)
	check(built == ["c", "d"], "asked for before it was named, or on show at once")
	late.need("b"); late.need("b")
	check(built == ["c", "d", "a", "b"] and not late.waiting(), "a part brings what it stands on, once")

func _player(name: String, values := {}, staged := true) -> Node3D:
	var main: Node3D = load("res://scenes/main.tscn").instantiate()
	main.settings_path = folder.path_join(name + ".cfg")
	var saved := ConfigFile.new()
	for section in values:
		for key in values[section]: saved.set_value(section, key, values[section][key])
	saved.save(main.settings_path)
	main._late.staged = staged
	root.add_child(main)
	return main

func _leave(main: Node) -> void:
	main.queue_free()
	for tick in 3: await process_frame

## Every button in every hand, with nothing but the library's own parts there.
func _press_everything(main: Node) -> void:
	for hand in ["left_hand", "right_hand"]:
		for action in ACTIONS:
			main._on_controller_button(action, hand)
			main._on_controller_release(action, hand)
	await process_frame

func _arrives() -> void:
	var main := _player("arrives", {"appearance": {"background": "dark"}})
	for part in Late: check(main.get(part) == null, part + " is missing at first")
	for tick in 4: await process_frame
	check(main._late.waiting() and main.toolbox == null, "nothing is added behind the logo")
	main._on_system_recentered()
	main._update_background()
	for operation in ["recenter", "scene_walk", "decor_exit", "cinema_move_toggle"]: main._on_session_control(operation)
	main._on_chinese_keyboard_opened()
	main._show_recent_menu()
	await _press_everything(main)
	main._show_recent_menu()
	var arrived := []
	var most := 0
	var until := Time.get_ticks_msec() + 120000
	while main._late.waiting() and Time.get_ticks_msec() < until:
		var before := arrived.size()
		await process_frame
		for part in Late:
			if main.get(part) != null and part not in arrived: arrived.append(part)
		most = maxi(most, arrived.size() - before)
	check(not main._late.waiting() and arrived.size() == Late.size(), "all of them arrive: %s" % [arrived])
	check(most <= 2, "one part to a frame")
	check(main.recent_menu.visible, "the library stays up meanwhile")
	check(main.model_viewer_bar != null and main.scene_props == main.scene_decor.props, "the model viewer and the hands are joined up")
	for menu in [main.scenery_menu, main.toolbox, main.pc_desktop, main.book.bar, main.doodle.panel, main.model_viewer_bar]:
		check(main.menu_composition.menus.has(menu), "%s gets its layer" % menu.name)
	check(main.book.catalog == main.video.recent_files, "the reader shares the history")
	main._open_scenery(main.recent_menu)
	await process_frame
	check(main.scenery_menu.visible, "the scene menu opens")
	await _leave(main)

## Each way in, chosen before anything has arrived.
func _asked_early() -> void:
	var main := _player("early", {"appearance": {"background": "dark"}})
	main._late._rest = 1 << 30
	main._show_recent_menu()
	await process_frame
	var kept: Array = main._late._parts.keys()
	main._open_puzzle_hub()
	check(main.puzzle_game != null and main.puzzle_game.active and main.toolbox == null, "the puzzle opens and brings nothing else")
	await process_frame
	main.puzzle_game.finish()
	main._open_toolbox("ruler")
	check(main.toolbox != null and main.toolbox.visible and main.pc_desktop == null, "a tool opens")
	await process_frame
	main._navigate_back()
	await process_frame
	main._show_recent_menu()
	main._open_toolbox("pc")
	check(main.pc_desktop != null and main.pc_desktop.screen.is_inside_tree() and main.recent_menu.pc_setup == main.pc_desktop, "the PC page opens")
	for tick in 3: await process_frame
	main._navigate_back()
	main._open_toolbox("doodle")
	check(main.doodle != null and main.doodle.active and main.scene_decor != null, "drawing opens, with the scene's props")
	for tick in 3: await process_frame
	main._navigate_back()
	await process_frame
	var text := folder.path_join("early.txt")
	var file := FileAccess.open(text, FileAccess.WRITE)
	file.store_string("One line.\nAnother line.\n")
	file.close()
	main._open_book(ProjectSettings.globalize_path(text), "early.txt")
	check(main.book != null, "a book opens")
	for tick in 3: await process_frame
	if main.book.active: main._close_book_quietly()
	main._show_recent_menu()
	main._open_scenery(main.recent_menu)
	check(main.scenery != null and main.scene_decor != null and main.scenery_menu.visible, "the scene menu opens with its decorating page")
	for tick in 3: await process_frame
	main.scenery_menu.dismiss()
	check(main.beach_environment == null, "the beach is still missing")
	main.scenery.select("global", "private_beach")
	var until := Time.get_ticks_msec() + 60000
	while main.background.choice != "private_beach" and Time.get_ticks_msec() < until: await process_frame
	main._update_background()
	check(main.background.choice == "private_beach", "the beach is chosen: %s, waiting for %s, %s" % [main.background.choice, main.scenery._pending.keys(), main.scenery._error])
	check(main.beach_environment != null and main.cinema_environment == main.beach_environment, "choosing the beach brings it")
	main.scenery.select("global", "dark")
	for tick in 3: await process_frame
	main.recent_menu.model_file_chosen.emit(ProjectSettings.globalize_path(folder.path_join("none.glb")), "none.glb", 10)
	check(main.model_viewer != null, "a chosen model brings the viewer")
	check(main.recent_menu.model_file_chosen.get_connections().size() == 1, "and is offered once")
	for tick in 3: await process_frame
	check(main._late._parts.size() < kept.size(), "asked parts are no longer waiting")
	await _leave(main)
	# Clearing what is kept per file covers the reader's marks although no book was opened.
	main = _player("clears", {"appearance": {"background": "dark"}})
	main._late._rest = 1 << 30
	main._clear_file_settings(false)
	check(main.book != null, "clearing per-file settings reaches the bookmarks of books")
	main._on_display_debug_command(0, "{}")
	check(not main._late.waiting() and main.puzzle_game != null, "a debug command finds every part")
	await _leave(main)

func _starts_in_a_scene() -> void:
	var main := _player("beach", {"appearance": {"background": "private_beach"}})
	check(main.beach_environment != null and main.toolbox == null, "starting on the beach builds the beach")
	for tick in 5: await process_frame
	check(main.cinema_environment == main.beach_environment, "and shows it")
	await _leave(main)
	main = _player("own", {"appearance": {"background": "dark"}, "scene_import": {"active": "someone's room"}})
	check(main.scene_import != null and main.model_viewer == null, "a scene of one's own is there from the start")
	await _leave(main)
	main = _player("attic", {"appearance": {"background": "magic_cottage"}})
	main._late._rest = 1 << 30
	var until := Time.get_ticks_msec() + 60000
	while main.cottage == null and Time.get_ticks_msec() < until: await process_frame
	check(main.cottage != null, "the attic loads on its own")
	for tick in 5: await process_frame
	await _leave(main)
	# The library and its room come up together: no black veil once the library is there.
	main = _player("attic_logo", {"appearance": {"background": "magic_cottage"}})
	main._late._rest = 1 << 30
	var logo: Node = main.xr_camera.get_node("StartupLogo")
	logo.ready_to_present = func(): return true
	var early := false
	var black := true
	var over_logo := false
	until = Time.get_ticks_msec() + 60000
	while is_instance_valid(logo) and logo.is_processing() and Time.get_ticks_msec() < until:
		if main.recent_menu.visible:
			if main._startup_scene_pending(): early = true
			if logo.visible: over_logo = true
		elif main.shader_warmup._alpha < 1.0: black = false
		await process_frame
	check(main.cottage != null and main.cottage.visible and not main.ShaderWarmup.covering(main.cottage), "the logo leaves once the attic is built and compiled")
	check(main.recent_menu.visible and not early, "and the library opens then, not before")
	check(over_logo, "it is built while the logo is still there, not in the dark after it")
	check(black, "behind the logo the view stays black")
	for tick in 60: await process_frame
	check(not main.shader_warmup.busy(), "the room fades in with the library")
	await _leave(main)

## The processor stays fast while somebody waits for the room or a part, and not for ever.
func _speed() -> void:
	var main := _player("speed", {"appearance": {"background": "dark"}})
	main._late._rest = 1 << 30
	check(main._getting_ready(1000), "missing parts keep the speed up")
	check(main._getting_ready(1000 + main.GETTING_READY_MS - 1) and not main._getting_ready(1000 + main.GETTING_READY_MS), "something that never arrives does not")
	main._late.finish()
	for tick in 5: await process_frame
	check(not main._getting_ready(200000), "with everything there it is let go")
	main.shader_warmup.changing_hall(true)
	check(main._getting_ready(300000), "the next room asks for it again")
	main.shader_warmup.changing_hall(false)
	await _leave(main)

func _at_once() -> void:
	var main := _player("at_once", {"appearance": {"background": "dark"}}, false)
	for part in Late: check(main.get(part) != null, part + " is there at once without stages")
	check(not main._late.waiting(), "nothing waits")
	check(main.recent_menu.model_file_chosen.get_connections().size() == 1, "a chosen model is offered once")
	await _leave(main)
