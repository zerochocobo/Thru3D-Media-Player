extends Node
## Both engines start in the modern layout and keep Classic for whoever chose it, with the same settings file.
const Main := preload("res://scripts/main.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const Player := preload("res://scripts/modern_ui/player.gd")
const ThemeColors := preload("res://scripts/ui_theme.gd")
var checks := 0
var failures: Array[String] = []

func _ready() -> void:
	_run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		printerr("FAIL: " + message)

func _display(menu: Node3D, modern: bool) -> void:
	menu.visible = true
	menu.section = Library.Section.SETTINGS
	menu.tab = Library.DISPLAY_TAB
	menu.scroll = 0
	menu.refresh()
	check(menu.rows.any(func(row): return row.get("key") == ThemeColors.KEY), "Display still offers the shared palette")
	var layouts: Array = menu.rows.filter(func(row): return row.get("key") == Prefs.LayoutKey)
	check(layouts.size() == 1 and layouts[0].value == (Prefs.MODERN if modern else Prefs.CLASSIC), "Display offers the layout and shows the current one")
	check(layouts.size() == 1 and layouts[0].choices.map(func(item): return item.value) == [Prefs.CLASSIC, Prefs.MODERN]
		and layouts[0].choices.all(func(item): return "beta" not in str(item.label).to_lower()), "Both layouts are offered by plain names")
	for key in [Prefs.EditKey, Prefs.PhotoEditKey]:
		check(menu.rows.any(func(row): return row.get("setting") == [key, true]) == modern, "Editor row only in modern layout: " + key)
	check(menu.choices.targets.values().any(func(item): return item.get("key") == Prefs.LayoutKey), "The layout can be pressed")

## Starts the application on a settings file and returns it once drawn.
func _start(path: String) -> Node3D:
	var main := Main.new()
	main.settings_path = path
	get_tree().root.add_child(main)
	main.set_process(false)
	main.video.set_process(false)
	main.photo.set_process(false)
	main.report_timer.stop()
	await get_tree().process_frame
	return main

func _stop(main: Node3D) -> void:
	main.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

## Who starts in which layout: a first launch, an update from before, and an update after each choice.
func _defaults(output: String) -> void:
	for case: Array in [["first launch", null, true], ["never chose a layout", {}, true], ["chose Classic", {"layout": Prefs.CLASSIC}, false],
			["chose Modern", {"layout": Prefs.MODERN}, true], ["never chose, has a palette", {ThemeColors.KEY: ThemeColors.DEFAULT}, true]]:
		var path := output.path_join("default.cfg")
		DirAccess.remove_absolute(path)
		if case[1] != null:
			var old := ConfigFile.new()
			old.set_value("ui", "language", "en"); old.set_value("appearance", "background", "dark")
			for key: String in case[1]: old.set_value("ui", key, case[1][key])
			check(old.save(path) == OK, "Prepare profile: " + case[0])
		var main := await _start(path)
		check(main.ui_prefs.modern() == case[2], "Starting layout: " + case[0])
		check(main.recent_menu._modern_page() == case[2], "Library drawn to match: " + case[0])
		main.settings.save(path)
		var disk := ConfigFile.new()
		var chosen: bool = case[1] is Dictionary and case[1].has("layout")
		check(disk.load(path) == OK and disk.has_section_key("ui", "layout") == chosen, "Starting up never records a layout by itself: " + case[0])
		if case[1] is Dictionary and case[1].has(ThemeColors.KEY): check(ThemeColors.current == case[1][ThemeColors.KEY], "The chosen palette stays: " + case[0])
		await _stop(main)

func _run() -> void:
	var debug := OS.is_debug_build()
	var args := OS.get_cmdline_user_args()
	check(("--expect-debug" if debug else "--expect-release") in args, "Actual engine matches requested build")
	var output := "user://second-ui-build-gate"
	for arg in args:
		if arg.begins_with("--gate-output="): output = arg.trim_prefix("--gate-output=")
	DirAccess.make_dir_recursive_absolute(output)
	var path := output.path_join("settings.cfg")
	var config := ConfigFile.new()
	var prefs := Prefs.new()
	prefs.restore(config)
	check(prefs.modern(), "A profile without a choice starts in Modern")
	config.set_value("ui", "layout", Prefs.CLASSIC)
	prefs.restore_layout(config)
	check(not prefs.modern(), "Whoever chose Classic keeps it")
	for broken: Variant in [1, "", "other", null]:
		config.set_value("ui", "layout", broken)
		prefs.restore_layout(config)
		check(prefs.modern(), "An invalid preference falls back to the default")
	await _defaults(output)
	var saved := {"version":3, "slots":["video.danmaku", "", "", "", "", "", "", "video.music"]}
	config.set_value("ui", "layout", Prefs.MODERN)
	config.set_value("ui", "player_toolbar", saved)
	config.set_value("ui", ThemeColors.KEY, "ocean")
	config.set_value("ui", "language", "en")
	config.set_value("appearance", "background", "dark")
	check(config.save(path) == OK, "Prepare an existing modern profile")

	var main := await _start(path)
	var menu: Node3D = main.recent_menu
	var player: Node3D = main.video_menu
	check(main.ui_prefs.modern() and main.ui_prefs.toolbar == saved.slots, "Startup returns to the chosen layout and toolbar")
	check(ThemeColors.current == "ocean", "Explicit palette survives startup")
	check(menu.ui_prefs == player.ui_prefs and menu.ui_prefs == main.photo_menu.ui_prefs, "One choice for all hosts")
	check(is_equal_approx(main.ui_prefs.size_factor(false), 0.86), "Playback scale matches the layout")
	_display(menu, true)
	menu._on_choice_changed(Prefs.LayoutKey, Prefs.CLASSIC)
	await get_tree().process_frame
	await get_tree().process_frame
	check(not main.ui_prefs.modern(), "Classic after Classic request")
	check(main.settings.get_value("ui", "layout") == Prefs.CLASSIC, "Going back to Classic is saved")
	check(is_equal_approx(main.ui_prefs.size_factor(false), 1.0), "Classic keeps its size")
	_display(menu, false)
	menu._on_choice_changed(Prefs.EditKey, true)
	check(not menu.toolbar_editor.opened(), "Stale editor request respects the layout")
	menu._on_choice_changed(Prefs.LayoutKey, Prefs.MODERN)
	await get_tree().process_frame
	await get_tree().process_frame
	check(main.ui_prefs.modern(), "Modern after Modern request")
	main._refresh_ui_layout(true)
	check(main.ui_prefs.modern(), "Deferred settings restore keeps the choice")
	_display(menu, true)
	menu._on_choice_changed(Prefs.EditKey, true)
	check(menu.toolbar_editor.opened(), "The playback bar can be edited")
	menu.dismiss()
	player.visible = true
	player.refresh()
	check(player.get_meta("ui_rendered") == Prefs.MODERN, "Actual player drawing path")
	check(player._buttons.any(func(b): return b.target == Player.MORE), "More is on the modern bar")
	player._activate(Player.MORE)
	player._activate(Player.EDIT)
	check(player.toolbar_editor.opened(), "The player opens the same editor")
	check("\"selected\":\"modern\"" in main._diagnostic_header().replace(" ", ""), "An uploaded log names the layout in use")
	main._on_setting_changed(ThemeColors.KEY, "ocean")
	var disk := ConfigFile.new()
	check(disk.load(path) == OK and disk.get_value("ui", "layout") == Prefs.MODERN, "Stored modern choice is retained on disk")
	check(disk.get_value("ui", "player_toolbar") == saved, "Stored toolbar retained on disk")
	await _stop(main)
	var result := {"actual_debug_build":debug, "checks":checks, "passed":failures.is_empty(), "failures":failures}
	var file := FileAccess.open(output.path_join("summary.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(result, "\t"))
	file.close()
	print("SECOND_UI_BUILD_GATE debug=%s checks=%d failures=%d" % [debug, checks, failures.size()])
	get_tree().quit(0 if failures.is_empty() else 1)
