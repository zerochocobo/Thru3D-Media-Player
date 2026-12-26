extends SceneTree
## Reading aloud and cloning as downloads: the cards, what they wait for, and where they stand.
const Models := preload("res://scripts/narration_models.gd")
const Packs := preload("res://tests/test_listening_packs.gd")
const PlayerMenu := preload("res://scripts/modern_ui/player.gd")
const PhotoMenu := preload("res://scripts/modern_ui/photo.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const ClonePanel := preload("res://scripts/narration_clone_panel.gd")
var checks := 0
var failures := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures += 1; push_error(message)

func values(menu: Node3D) -> Array:
	return menu.choices.targets.values().filter(func(item): return item.key == Models.KEY).map(func(item): return str(item.value))

func card(code: String, state: String, percent := 0) -> Dictionary:
	return {"id": code, "state": state, "bytes": 142951280, "percent": percent, "title": code, "hint": "", "problem": "Download failed" if state == "failed" else "", "removable": state == "ready"}

func _initialize() -> void: run.call_deferred()
func run() -> void:
	await downloads()
	await menus()
	print("Narration models: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

func downloads() -> void:
	check(Models.catalog.keys() == ["narration", "clone"], "Two downloads")
	for code in Models.catalog:
		check(str(Models.catalog[code].directory).begins_with("moss-nano-") and Models.catalog[code].files.keys().all(Models._safe), "Pinned files of " + code)
	var folder := OS.get_user_data_dir().path_join("narration-test-%d/narration" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(folder.path_join("voices"))
	FileAccess.open(folder.path_join("voices/mine.json"), FileAccess.WRITE).store_string("{}")
	var original := Models.catalog
	var archive := folder.path_join("fixture.zip")
	Packs.pack(archive, {"LICENSE.txt": "test".to_utf8_buffer(), "TTS/model.onnx": "voice".to_utf8_buffer()})
	var spec := Packs.describe(archive, {"TTS/model.onnx": "voice".to_utf8_buffer()})
	spec.directory = "engine"
	var other := spec.duplicate(true); other.directory = "encoder"; other.file = "absent.zip"
	Models.catalog = {"narration": spec, "clone": other}
	var models := Models.new(folder)
	# The complete archive is local. Public builds have no default download queue target.
	models.sites = [["example.invalid", 443, true, "/models/"]]
	root.add_child(models)
	var busy := [false]
	models.reading = func(): return busy[0]
	check(models.cards().narration.state == "missing" and Models.missing({"narration_models": models.cards()}, ["narration", "clone"]).size() == 2, "Both are missing")
	check(Models.missing({}, ["narration"]).is_empty() and Models.missing({"narration_models": {}}, ["narration"]).is_empty(), "Nothing is missing where the models came with the app")
	models.poll()
	check(models.poll() == "" and not models.choose("remove_narration") and not models.choose("nonsense") and not models.choose("stop"), "Nothing to remove or stop")
	check(models.choose("narration") and not models.choose("clone"), "One press fetches, one at a time")
	var news := []
	while models.busy(): news.append(models.poll()); await process_frame
	news.append(models.poll())
	check(news.back() == "narration" and models.poll() == "" and models.card("narration").state == "ready", "The arrival is told once")
	busy[0] = true
	check(not models.card("narration").removable and not models.choose("remove_narration"), "Not removed while it reads")
	busy[0] = false
	check(models.choose("remove_narration") and models.card("narration").state == "remove" and models.choose("keep") and models.card("narration").state == "ready", "Removing asks first")
	models.choose("remove_narration")
	check(models.choose("erase") and models.card("narration").state == "missing" and FileAccess.file_exists(folder.path_join("voices/mine.json")), "Removed; the saved voices stay")
	models.free()
	Models.catalog = original
	Packs.erase(folder.get_base_dir())

func menus() -> void:
	# The player's panel: the switch, and the download in place of the voice choices.
	var state := {"has_video": true, "duration_ms": 60000, "source_uri": "file:///a.mkv", "narration_configurable": true, "narration_available": true, "narration_enabled": true,
		"subtitle_options": [{"id": 1, "title": "English", "codec": "subrip"}], "subtitle_track": 1, "narration_status": "model_missing", "narration_voice_kind": "custom",
		"narration_clone_supported": true, "narration_resolved_language": "en", "narration_personal_voices": [{"id": "custom:00000000-0000-0000-0000-000000000001", "name": "Mine"}],
		"narration_models": {"narration": card("narration", "missing"), "clone": card("clone", "missing")}}
	for layout in ["classic", "modern"]:
		var menu := PlayerMenu.new(); menu.ui_prefs.layout = layout
		menu.state_provider = func(): return state
		var asked := []
		menu.setting_requested.connect(func(key, value): asked.append([key, value]))
		root.add_child(menu); menu.set_process(false); menu.toggle()
		menu._subtitle_open = true; menu._set_subtitle_detail("narration"); menu.refresh()
		check(values(menu) == ["narration"] and not menu.choices.targets.values().any(func(item): return item.key == "narration_volume"), "The download stands under the switch: " + layout)
		check(not menu._buttons.any(func(button): return button.target == menu.NARRATION_RETRY), "No retry for a model that is not here")
		for target in menu.choices.targets:
			if menu.choices.targets[target].key == Models.KEY: menu._activate(target); break
		check(asked == [[Models.KEY, "narration"]], "Pressing it asks for the download")
		state.narration_models.narration = card("narration", "loading", 40); menu.refresh()
		check("stop" in values(menu), "It can be stopped")
		state.narration_models.narration = card("narration", "ready"); menu.refresh()
		check(values(menu).is_empty() and menu.choices.targets.values().any(func(item): return item.key == "narration_volume"), "Then the voices are there")
		# Cloning needs the second one.
		menu.clone_panel.open(); menu.refresh()
		check(values(menu) == ["clone"] and menu.clone_panel.needed().size() == 1, "Cloning shows its own download")
		menu.clone_panel.close()
		menu.clone_panel.open(true); menu.refresh()
		check(values(menu).is_empty(), "The saved voices need none")
		menu.clone_panel.close()
		state.narration_models.narration = card("narration", "missing")
		menu.free()
	# Comics.
	var photo := PhotoMenu.new(); photo.state_provider = func(): return {"has_photo": true, "comic_supported": true, "comic_enabled": true, "narration_models": state.narration_models}
	root.add_child(photo); photo.set_process(false); photo.toggle()
	photo._adjustment = "comic_voice"; photo.refresh()
	check(values(photo) == ["narration"] and not photo.choices.targets.values().any(func(item): return str(item.key).begins_with("comic_") and item.key != "comic_enabled"), "Comics show the switch and the download")
	photo.free()
	# Settings: both, with their removal, and the question before adding a voice.
	var library := Library.new()
	var manager := {"global_voice_manager": true, "source_uri": "global-voice-manager", "narration_clone_supported": true, "narration_models": {"narration": card("narration", "ready"), "clone": card("clone", "missing")}, "narration_clone_state": {"revision": 1}}
	library.settings_provider = func(): return {"voice_manager": manager}
	var changed := []
	library.setting_changed.connect(func(key, value): changed.append([key, value]))
	root.add_child(library); library.set_process(false); library.toggle()
	library._activate(Library.NAV_BASE + Library.Section.SETTINGS); library.tab = Library.VIDEO_TAB; library.refresh()
	check(library.rows.any(func(row): return row.get("settings_page") == "voices"), "Settings lead to the downloads")
	library.settings_page = "voices"; library.refresh()
	check(values(library) == ["narration", "remove_narration", "clone"], "Both cards, the one here can be removed")
	library.navigate_back()
	check(changed.back() == [Models.KEY, "dismiss"], "Leaving withdraws a removal")
	library._state = manager; library.voice_manager.open(true); library.refresh()
	var picked := []
	for id in library.voice_manager.actions:
		if library.voice_manager.actions[id].operation == "add_sample": library.voice_manager.activate(id); break
	check(library.voice_manager.asking and values(library) == ["clone"] and not library.voice_picker_mode, "Adding a voice shows the download before the file picker")
	library.voice_manager.back(); library.refresh()
	check(not library.voice_manager.asking and library.voice_manager.opened and values(library).is_empty(), "Back to the saved voices")
	library.queue_free()
	await process_frame
