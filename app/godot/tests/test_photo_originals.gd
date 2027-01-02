extends SceneTree
## Pictures kept from servers and cloud drives: what the app tells Android before an opening, the size setting
## and its row in Storage and cache. The store itself is PhotoOriginalsTest.kt.
const Photo := preload("res://scripts/photo_display.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Main := preload("res://scripts/main.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var told := []
	var limits := []
	var original := 5_000_000_000
	var cleared := []
	func has_java_method(method: String) -> bool: return has_method(method)
	func keep_photo_original(uri: String, allowed: bool, size: int, modified: int) -> void: told.append([uri, allowed, size, modified])
	func set_photo_originals_limit(megabytes: int) -> void: limits.append(megabytes)
	func photo_cache_usage() -> String: return JSON.stringify({"files":2, "bytes":1048576, "original_files":9, "original_bytes":original})
	func clear_photo_cache() -> bool: cleared.append("all"); original = 0; return true
	func clear_photo_originals() -> bool: cleared.append("originals"); original = 0; return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)

func _initialize() -> void: run.call_deferred()

func scanned(menu: Node) -> void:
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		if menu._cache_task < 0 and menu._cache_usage is Vector2i: return
		await process_frame

func run() -> void:
	var host := Host.new()
	var photo := Photo.new(); photo.history_enabled = false; root.add_child(photo); photo.set_process(false)
	photo.platform = host
	var was: Array = [Privacy.mode]
	Privacy.mode = "all"
	photo._keep_original({"uri":"smb://nas/p/one.jpg", "size":48_000_000_000, "modified":1_700_000_000_123})
	check(host.told.back() == ["smb://nas/p/one.jpg", true, 48_000_000_000, 1_700_000_000_123], "Size and date reach Android whole: %s" % [host.told.back()])
	photo._keep_original({"uri":"medialib://server/image/1"})
	check(host.told.back() == ["medialib://server/image/1", true, 0, 0], "A server's list without them says so")
	photo._keep_original({"uri":"smb://nas/p/one.jpg", "size":null, "modified":"yesterday"})
	check(host.told.back().slice(2) == [0, 0], "Anything else counts as unknown")
	photo.ephemeral_uri = "smb://nas/p/one.jpg"; photo._keep_original({"uri":"smb://nas/p/one.jpg", "size":5, "modified":6})
	check(host.told.back()[1] == false, "A picture shown in passing is not kept")
	photo.ephemeral_uri = ""
	for mode in ["local", "none"]:
		Privacy.mode = mode; photo._keep_original({"uri":"smb://nas/p/one.jpg", "size":5, "modified":6})
		check(host.told.back()[1] == false, "History set to %s keeps no server picture" % mode)
	Privacy.mode = was[0]
	photo.queue_free()

	check(Menu.original_limit(null) == 2048 and Menu.original_limit(3) == 2048 and Menu.original_limit("x") == 2048, "Without a valid choice it is 2 GB")
	check(Menu.original_limit(0) == 0 and Menu.original_limit(20480.0) == 20480, "Off and the largest are choices")

	# Before the main scene, whose loading keeps the worker threads busy.
	var prefs := preload("res://scripts/modern_ui/preferences.gd").new()
	for layout in ["classic", "modern"]:
		var menu: Node3D = Menu.new(); root.add_child(menu)
		prefs.layout = layout; menu.layout_prefs = prefs
		check(menu._modern_finish() == (layout == "modern"), layout + " is what is tested")
		host.original = 5_000_000_000; host.cleared.clear()
		menu.platform = host; menu.settings_provider = func() -> Dictionary: return {"photo_originals_mb": 0}
		menu.toggle(); menu.section = Menu.Section.SETTINGS; menu.tab = menu.GENERAL_TAB
		menu.open_settings_page("storage")
		await scanned(menu); menu.refresh()
		var find := func(key: String, value: String) -> Dictionary:
			var at: int = menu.rows.find_custom(func(r): return r.get(key) == value)
			return menu.rows[at] if at >= 0 else {}
		var row: Dictionary = find.call("key", "photo_originals_mb")
		check(not row.is_empty() and row.choices.map(func(c): return c.value) == [0, 2048, 5120, 10240, 20480] and row.value == 0, layout + ": the size is chosen on the page")
		check(str(find.call("clear_cache", "originals").detail) == menu._bytes(5_000_000_000) and menu._bytes(5_000_000_000) != menu._bytes(5_000_000_000 - (1 << 32)),
			layout + ": more than 2 GB is counted right: %s" % find.call("clear_cache", "originals").get("detail"))
		menu._choose(find.call("clear_cache", "originals")); check(host.cleared.is_empty(), layout + ": the first press only asks")
		menu._choose(find.call("clear_cache", "originals")); await scanned(menu)
		check(host.cleared == ["originals"] and int(menu._cache_result.original_bytes) == 0, layout + ": the second clears these pictures alone")
		menu.platform = null; menu._cache_usage = null; menu.refresh(); await scanned(menu); menu.refresh()
		check(find.call("key", "photo_originals_mb").is_empty() and find.call("clear_cache", "originals").is_empty(), layout + ": without the store there is nothing to set")
		menu.queue_free()

	var main := Main.new(); main.settings_path = "user://photo-originals-%d.cfg" % Time.get_ticks_usec()
	root.add_child(main); main.set_process(false)
	host.limits.clear()
	check(host.limits.is_empty() and not main.settings.has_section_key("photo", "originals_mb"), "Nothing is written for a viewer who has not chosen")
	main.video.platform = host
	main._apply_photo_originals_limit()
	check(host.limits == [2048], "The default applies at the start")
	main._on_setting_changed("photo_originals_mb", 10240)
	check(host.limits.back() == 10240 and main.settings.get_value("photo", "originals_mb") == 10240 and main._library_settings().photo_originals_mb == 10240, "A choice is saved, applied and shown")
	main._on_setting_changed("photo_originals_mb", 0)
	check(host.limits.back() == 0 and main._library_settings().photo_originals_mb == 0, "Off as well")

	main.queue_free(); await process_frame
	print("Photo originals: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
