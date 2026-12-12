extends SceneTree
## Compare real action surfaces after live palette changes. For cross-revision checks, run the
## same test with ui_theme_regression.py --source-pack and compare the printed SHA-256 values.
const Palette := preload("res://scripts/ui_theme.gd")
const Library := preload("res://scripts/library_menu.gd")
const Navigation := preload("res://tests/test_library_navigation_memory.gd")
const Browser := preload("res://tests/test_web_browser_windows.gd")
const Player := preload("res://scripts/player_menu.gd")

var baseline := {}
var failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func _check_layout(menu: Node3D, layout: String) -> void:
	for option in Palette.row(Palette.DEFAULT).choices:
		Palette.use(option.value)
		# Theme changes defer their redraw, as do several of the fixture menus.
		await process_frame
		await process_frame
		var rows: Array[String] = []
		var reachable := 0
		for button in menu._buttons:
			var node: Node3D = button.node
			# Read the actual nearest hit. A popup or disabled control may hide the target.
			var hit: Dictionary = menu.ray_hit(node.to_global(Vector3(0, 0, 0.4)), -node.global_basis.z.normalized())
			if hit.get("enabled", false) and hit.target == button.target: reachable += 1
			rows.append(str([button.target, button.enabled, button.get("hover_disabled", false),
				node.is_visible_in_tree(), node.global_transform, button.rect, button.get("radius", 0.012),
				hit.get("target"), hit.get("enabled")]))
		rows.sort() # Ignore draw order, including duplicate actions.
		if reachable == 0: failures.append("%s/%s has no reachable action" % [layout, option.value])
		if option.value == Palette.DEFAULT:
			baseline[layout] = rows
			print(layout, ": ", rows.size(), " targets, ", reachable, " direct hits, ", JSON.stringify(rows).sha256_text())
		elif rows != baseline[layout]:
			failures.append("%s/%s changed its action surfaces" % [layout, option.value])

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	Palette.set_custom({"background": "#f5ebee", "accent": "#954164", "text": "auto"})
	if Palette.custom_data.is_empty(): failures.append("Invalid custom palette")
	var files := Library.new()
	files.experience._catalog.clear() # No demo-file extraction or user cache in these fixtures.
	root.add_child(files)
	files.attach_platform(Navigation.Platform.new())
	files.visible = true
	files.section = Library.Section.LOCAL
	files._local_stack = [{"id": "/disk", "title": "Disk"}]
	files._load_section()
	await process_frame
	files.refresh()
	if files.rows.is_empty() or not files._grid(): failures.append("File grid missing")
	await _check_layout(files, "grid")
	files._activate(Library.VIEW_LIST)
	if files._grid(): failures.append("List did not open")
	await _check_layout(files, "list")
	files._activate(files.file_actions.SORT)
	if files.file_actions.modal != "sort": failures.append("Sort popup missing")
	await _check_layout(files, "sort")
	files.free()

	var web := Library.new()
	web.experience._catalog.clear()
	var platform := Browser.Platform.new()
	platform.browser.merge({"tab_id": 1, "loading": false, "start_page": false}, true)
	root.add_child(web)
	web.attach_platform(platform)
	web.toggle()
	web.settings_provider = func(): return {Palette.KEY: Palette.current}
	web.section = Library.Section.SETTINGS
	web.tab = Library.DISPLAY_TAB
	web.refresh()
	await _check_layout(web, "display")
	web._activate(Library.NAV_BASE + Library.Section.WEB)
	await _check_layout(web, "web-home")
	web.web_browser.open()
	web.web_browser.tick()
	await _check_layout(web.web_browser.windows[1], "web-toolbar")
	web.free()
	platform.free()

	var player := Player.new()
	player.state_provider = func(): return {"has_video": true, "playing": true, "duration_ms": 600000,
		"position_ms": 123456, "audio_available": true, "has_previous_video": true, "has_next_video": true}
	root.add_child(player)
	player.toggle()
	for section in Player.TABS.size():
		player.section = section
		player.refresh()
		await _check_layout(player, "player-" + Player.TABS[section])
	player.free()
	Palette.use(Palette.DEFAULT)
	Palette.set_custom({})
	for message in failures: print("FAIL: ", message)
	print("UI action geometry: ", baseline.size(), " layouts, SHA-256 ", JSON.stringify(baseline).sha256_text())
	quit(0 if failures.is_empty() else 1)
