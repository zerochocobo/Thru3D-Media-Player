extends SceneTree
## The whole app: from the player's danmaku panel to the service's address and back, and clearing
## what is remembered about films. Run it with a user folder of its own: it saves settings.
const Panel_ := preload("res://scripts/danmaku_panel.gd")
const Form := preload("res://scripts/danmaku_form.gd")
var errors := 0

func check(ok: bool, message: String) -> void:
	if ok: return
	push_error(message)
	errors += 1

func _initialize() -> void: run.call_deferred()

func run() -> void:
	var main: Node3D = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var logo: MeshInstance3D = main.xr_camera.get_node_or_null("StartupLogo")
	if logo:
		logo.ready_to_present = func(): return true
		await logo.finished
	await process_frame
	var host: Node = main.video.danmaku
	var api: Node = host.api
	api.store = "user://test_danmaku_main.cfg"
	api._preferences.clear()
	api.address = ""; api.automatic = false
	var menu = main.recent_menu
	check(menu.danmaku_form.player == host and main.player_menu.danmaku_panel.player == host, "Both menus know the player's danmaku")
	var shared: Dictionary = main._library_settings()
	check(shared.has("danmaku_enabled") and shared.danmaku_api_host == "", "Settings carry the danmaku choices without a film")
	menu.settings_provider.call()
	menu._activate(menu.NAV_BASE + menu.Section.SETTINGS)
	menu.open_settings_page("danmaku")
	check(menu.settings_page == "danmaku" and menu.rows.size() >= 8, "Settings > Video > Danmaku")
	menu.setting_changed.emit("danmaku_density", 0)
	check(host.density == 0 and main.settings.get_value("danmaku", "density") == 0, "A choice there reaches the player")
	menu.setting_changed.emit("danmaku_density", 1)
	# From the player.
	host.eligible = true
	api.begin({"name": "Show.S01E02.mkv"}, "smb://nas/Show.S01E02.mkv")
	menu._leave_settings_page()
	main.player_menu.danmaku_panel.activate(Panel_.ACT)
	await process_frame
	check(menu.visible and menu.settings_page == Form.PAGE and menu.danmaku_form.shown(), "The panel leads to the address")
	menu.setting_changed.emit("danmaku_api", {"url": "http://192.168.1.5:9321/tok", "on": true})
	check(api.address == "http://192.168.1.5:9321/tok" and api.automatic and main._library_settings().danmaku_api_host == "192.168.1.5:9321", "Saved through the app")
	check(not "tok" in str(main._library_settings().get("danmaku_api_host")) and not "9321/tok" in str(host.snapshot()), "What follows the host stays out of the menus' state")
	main._navigate_back()
	check(menu.settings_page == "danmaku", "Back goes one page up")
	main.player_menu.danmaku_panel.activate(Panel_.ENTRY)
	check(menu.settings_page == "danmaku", "The API row leads to the page")
	# Clearing per-film settings.
	api.set_offset(4)
	check(api._preferences.has_section("files"), "A delay is remembered")
	main._clear_file_settings(false)
	check(not api._preferences.has_section("files") and api.address != "", "Clearing per-film settings forgets it and keeps the service")
	api.configure("", false)
	print("Danmaku in the app: %d failures" % errors)
	main.queue_free()
	await process_frame
	quit(int(errors != 0))
