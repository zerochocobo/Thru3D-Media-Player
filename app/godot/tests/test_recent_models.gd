extends SceneTree
## Run with a renderer to also check the actual viewer photographs and the recent cards.
const Main := preload("res://scripts/main.gd")
const Recent := preload("res://scripts/recent_files.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Cache := preload("res://scripts/thumbnail_cache.gd")
const Menu := preload("res://scripts/library_menu.gd")
const DecorView := preload("res://scripts/scene_import/scene_decor_view.gd")
var checks := 0
var failures := 0
var output := ProjectSettings.globalize_path("res://../../build/model-history")
var rendering := DisplayServer.get_name() != "headless"

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)
	return ok

func until(test: Callable) -> bool:
	var end := Time.get_ticks_msec() + 15000
	while not test.call() and Time.get_ticks_msec() < end: await process_frame
	return test.call()

func _policy(directory: String) -> void:
	var history := Recent.new(directory)
	var id := "b".repeat(32)
	var model := {"file": id + ".fbx", "title": "Box", "bytes": 932, "kept": false}
	var row := {"uri": "smb://nas/share/Box.fbx", "title": "Box.fbx"}
	Privacy.configure(Privacy.LOCAL)
	check(history.opened_model(row, id, model).is_empty(), "Local history excludes a share")
	check(history.opened_model({"id": id}, id, model).is_empty(), "A temporary copy has no independent local identity")
	Privacy.configure(Privacy.ALL)
	check(history.opened_model({"uri": "cloud://hidden115-test/Box.fbx"}, id, model).is_empty(), "Hidden files stay out of Recent")
	check(history.opened_model(row, id, model) == row.uri and history.save(), "A network model keeps its source")
	model.kept = true
	Privacy.configure(Privacy.LOCAL)
	check(history.opened_model({"id": id}, id, model).is_empty(), "Reopening from the shelf still respects the network policy")
	history.clear_all()
	var item := history.opened_model({"id": id}, id, model)
	check(item == "model://" + id and history.save(), "A saved item without an original file uses a stable local id")
	history.load_saved()
	check(history.lookup(item).get("model_format") == "FBX", "An item-only record round trips")
	var file := history.opened_model({"uri": "/Models/My Box.fbx", "title": "My Box.fbx"}, id, model)
	check(file == "file:///Models/My%20Box.fbx" and history.list_recent().size() == 1, "A source file replaces the item-only shortcut")
	Privacy.configure(Privacy.NONE)
	check(history.opened_model({"id": id}, id, model).is_empty(), "History off includes My items")
	Privacy.configure(Privacy.ALL)

func _run() -> void:
	var directory := output.path_join(str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(directory)
	_policy(directory.path_join("policy"))
	var main := Main.new()
	main.settings_path = directory.path_join("settings.cfg")
	var settings := ConfigFile.new()
	settings.set_value("appearance", "background", "dark")
	settings.set_value("ui", "language", "zh")
	settings.save(main.settings_path)
	root.add_child(main)
	await process_frame
	var menu: Menu = main.recent_menu
	var viewer: Node3D = main.model_viewer
	var props: Node = main.scene_decor.library
	props.directory = directory.path_join("props")
	props.load_catalog()
	var history := Recent.new(directory.path_join("recent"))
	main.video.recent_files = history
	menu.catalog = history
	menu.experience = Menu.Experience.new()
	menu.experience.cache_dir = output.path_join("experience")
	main._show_full_library()
	menu.section = Menu.Section.LOCAL
	menu._local_stack = [{"id": menu.Experience.FOLDER, "title": menu.experience.title("zh")}]
	menu.media_filter = Menu.MODEL_FILTER
	menu.refresh()
	var files := menu.rows.duplicate(true)
	if not check(files.size() == 3, "Experience lists the three bundled models"):
		quit(1)
		return
	for row in files: Cache.forget(row.uri)
	menu._activate(Menu.ROW_BASE)
	check(main.scenery_menu.visible and history.list_recent().is_empty(), "Choosing an action does not create history")
	main.scenery_menu._activate(DecorView.AS_VIEW)
	for i in files.size():
		var row: Dictionary = files[i]
		if i > 0: viewer.command("next", null)
		if not check(await until(func(): return not history.lookup(row.uri).is_empty()), "Displayed " + row.title + " enters Recent"):
			print("Viewer status: ", viewer.status, " source=", viewer.source)
			quit(1)
			return
		var entry := history.lookup(row.uri)
		check(entry.kind == "scene" and entry.model_id == viewer.current and entry.title == row.title, "The correct model and localized title are recorded")
		check(entry.get("location", {}).get("path") == menu.Experience.FOLDER, "Open location returns to the virtual folder")
		check(not props.items[viewer.current].kept, "A history entry does not add an item")
		if rendering:
			check(await until(func(): return Cache.has(row.uri)), "Viewer generated a thumbnail for " + row.title)
	history.load_saved()
	viewer.close()
	check(history.list_recent().size() == 3 and history.list_recent()[0].uri == files.back().uri, "Models survive reload in last-opened order")
	history.opened("file:///sample.mp4", "sample.mp4", false)
	history.save()
	menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	check(menu.video_queue().size() == 1 and menu.image_queue().is_empty(), "Models are not films or photos")
	menu._activate(Menu.FILTER_BASE + Menu.MODEL_FILTER)
	check(menu.rows.size() == 3 and menu.rows[0].icon == "cube", "Model filter and placeholder")
	if rendering: Cache.clear_memory()
	for mode in ["grid", "list"]:
		menu.view_mode = mode
		menu.refresh()
		var cards: Array = menu._buttons.filter(func(button): return button.has("thumbnail_row") and button.thumbnail_row.has("model_id"))
		check(cards.size() == 3, mode + " has three model preview frames")
		if rendering:
			check(await until(func(): return cards.all(func(card): return not card.thumbnail_placeholder.visible)), mode + " shows all three photos from disk")
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(output.path_join(mode + ".png"))
	var first: Dictionary = menu.rows[0]
	menu._activate(Menu.ROW_BASE)
	check(viewer.active and not main.scenery_menu.visible, "Recent opens the viewer directly")
	check(await until(func(): return not viewer.item().is_empty() and viewer.current == first.model_id), "Reopen the saved scan")
	check(history.list_recent().size() == 4 and history.list_recent()[0].uri == first.uri, "Reopening promotes the one existing entry")
	viewer.close()
	props.remove([first.model_id])
	menu._activate(Menu.ROW_BASE)
	check(await until(func(): return not viewer.item().is_empty() and viewer.current == first.model_id), "After eviction the original file is imported again")
	viewer.close()
	check(menu.media_filter == Menu.MODEL_FILTER, "Returning keeps the model filter and the scope of Clear")
	menu._activate(Menu.CLEAR_HISTORY)
	check(history.list_recent().size() == 1 and history.list_recent()[0].kind == "video", "Clear models leaves films untouched")
	check(not Cache.has(first.uri) and props.items.has(first.model_id), "Removal clears only the history thumbnail and record")
	menu._activate(menu.collections.UNDO)
	check(history.list_recent().size() == 4, "Undo restores the model records")
	menu._activate(Menu.ROW_BASE)
	check(await until(func(): return not viewer.item().is_empty()), "A restored model opens")
	if rendering: check(await until(func(): return Cache.has(first.uri)), "An existing shelf photo restores the missing history thumbnail")
	viewer.close()
	var serial := history.sequence
	main._open_model_viewer({"uri": "file:///missing.sog", "title": "missing.sog"}, [], "library")
	check(not viewer.status.is_empty() and history.sequence == serial, "A failed open leaves history untouched")
	viewer.close()
	main.video.history_enabled = false
	main._open_model_viewer({"id": first.model_id}, [], "decor")
	check(await until(func(): return not viewer.item().is_empty()) and history.sequence == serial, "Viewing with history disabled leaves the recorded order alone")
	viewer.close()
	print("Recent models: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
