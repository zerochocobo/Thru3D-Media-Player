extends "res://tests/test_live_interpretation.gd"
const Library := preload("res://scripts/library_menu.gd")
const Tasks := preload("res://scripts/subtitle_tasks.gd")
const Model := preload("res://scripts/listening_model.gd")

class StandIn extends Model:
	var ready_to_use := false
	func installed() -> bool: return ready_to_use
	func remove() -> bool:
		ready_to_use = false
		return true

class Store extends RefCounted:
	var writes := []
	func subtitle_translation_store(json: String) -> bool:
		writes.append(JSON.parse_string(json))
		return true

class Film extends Video:
	var listening: RefCounted
	var local_uri := "file:///example.mp4"

func run() -> void:
	var cn := Model.download_sites("zh_CN", "standard")
	var mainland := Model.MAINLAND.map(func(site): return [site[0], 80, false, "/models/"])
	var world := Model.download_sites("en_US", "standard")
	check(cn == Model.download_sites("en_US", "pico_cn_store"), "China store and device locale share one CDN policy")
	check(world.all(func(site): return site[2] and site[1] == 443), "R2 and upstream retain HTTPS")
	var hubs := [Model.HUB_MAINLAND, Model.HUB].map(func(list): return list.map(func(site): return [site[0], site[1], site[2], str(site[3]) + "SenseVoiceSmall_ONNX/resolve/main/", true]))
	check(cn.filter(func(site): return not site[2]) == mainland, "Only the shared mainland CDN can use HTTP")
	check(cn.all(func(site): return not str(site[0]).contains("aliyuncs.com")), "Never bypass the CDN to access OSS")
	check(cn.slice(0, hubs[0].size()) == hubs[0] and world.slice(0, hubs[1].size()) == hubs[1], "The hub is asked first, on the mainland its mirror")
	cn = cn.slice(hubs[0].size()); world = world.slice(hubs[1].size())
	check(cn == mainland + world, "Both models use the same mainland CDN with global fallback")
	var mirrors: Array = Model.WORLD
	if not mirrors.is_empty():
		check(world[0] == [mirrors[0][0],443,true,"/models/"], "International downloads use the R2 custom domain")
	check(world.back()[0] == "huggingface.co", "Pinned upstream remains available")
	var video := Film.new()
	root.add_child(video)
	var item := Listening.new(video)
	video.listening = item
	var model := StandIn.new("user://test_unused")
	video.add_child(model)
	item.model = model
	var settings := ConfigFile.new()
	# Earlier builds kept a recognizer and a language for each.
	settings.set_value(Listening.SECTION, "source", "en"); settings.set_value(Listening.SECTION, "model", "moonshine")
	item.load_settings(settings)
	check(item.source == "en" and item.backend() == "tinyasr", "Upgrade preserves the existing original language")
	var former := ConfigFile.new()
	for row in [["source", "de"], ["sense_source", "ko"], ["model", "sensevoice"], ["model_offered", true]]: former.set_value(Listening.SECTION, row[0], row[1])
	var upgraded := Listening.new(video); upgraded.model = model; model.ready_to_use = true; upgraded._refresh_installation()
	upgraded.load_settings(former); upgraded.save(former, false)
	check(upgraded.source == "ko" and upgraded.preferred == "sensevoice" and upgraded.version_of("en") == "sensevoice", "The large model stays in use after an upgrade")
	check(former.get_value(Listening.SECTION, "source") == "de" and former.get_value(Listening.SECTION, "sense_source") == "ko" and former.get_value(Listening.SECTION, "language") == "ko", "The old keys stay for an older build")
	former.clear(); former.set_value(Listening.SECTION, "source", "ja"); former.set_value(Listening.SECTION, "model", "moonshine")
	upgraded.load_settings(former)
	check(upgraded.preferred == "tinyasr", "Someone who went back to the small model keeps it")
	model.ready_to_use = false
	var menu := Menu.new()
	menu.state_provider = func():
		return {"has_video":true, "title":"Film", "duration_ms":240000, "subtitle_options":[], "subtitle_track":0}.merged(item.snapshot())
	menu.setting_requested.connect(func(key, value): item.set_option(key, value))
	root.add_child(menu)
	menu.toggle()
	menu.set_process(false)
	menu._subtitle_open = true
	menu.refresh()
	menu._activate(menu.SUBTITLE_LISTENING)
	check(tap(menu, menu.SPEECH_OPEN) and menu._speech_page(), "The languages have a page in the panel")
	var locale_before := Listening.I18n.choice
	for locale in preload("res://scripts/i18n.gd").ids():
		Listening.I18n.use(locale)
		menu.refresh()
		var tip := ""
		for key in menu.choices.targets:
			if str(menu.choices.targets[key].get("value", "")) == "sensevoice": tip = str(menu._tips.get(key, ""))
		check(Listening.SENSE_LANGUAGES.keys().all(func(code): return tip.contains(Listening.language_name(code))) and not tip.contains(Listening.I18n.t("German")), "The large download names its five languages in " + locale)
		for button in menu._buttons:
			for child in button.node.get_children():
				if child is Label3D: check(not child.text.to_lower().contains("moonshine") and not child.text.to_lower().contains("tinyasr") and not child.text.contains("SenseVoice"), "No model names in " + locale)
	Listening.I18n.use(locale_before)
	menu.refresh()
	check(choose(menu, "listening_model", "sensevoice") and model.busy() and item._action == "loading", "A press on the card with its size starts the download")
	menu.refresh()
	check(choose(menu, "listening_model", "stop") and item.poll_download() and not model.busy(), "Cancel an unstarted download")
	check(item.backend() == "tinyasr" and not item.enabled, "Cancel keeps the active model and switch")
	model.ready_to_use = true
	item.report = {"cues":[{"text":"old"}], "cache_complete":true}
	item.translator.cache["old"] = {"text":"old"}
	menu.refresh()
	check(choose(menu, "listening_model", "sensevoice") and item.source == "en" and item.backend() == "sensevoice", "A version is chosen for the language shown")
	check(item.report.is_empty() and item.translator.cache.is_empty(), "Switch immediately drops the old cue and translation")
	menu.refresh()
	check(choose(menu, "listening_source", "yue") and item.source == "yue", "Ray selects Cantonese")
	check_pages(menu, item)
	var tasks := Tasks.new(video)
	var library := Library.new()
	var rows := library._subtitle_group_rows({"subtitle_defaults":tasks.snapshot()}, "listening")
	check(rows[0].settings_page == "speech" and rows[0].detail == Listening.I18n.t("Cantonese") + " · " + Listening.I18n.t("High accuracy"), "Settings name the language on one row")
	check(not item.set_option("listening_source","auto") and not item.set_option("listening_source","xx") and item.source == "yue", "Invalid selections preserve the last explicit language")
	menu.refresh()
	check(choose(menu, "listening_source", "ko"), "Ray selects Korean")
	item.save(settings)
	item.load_settings(settings)
	check(item.source == "ko" and item.backend() == "sensevoice", "Settings preserve language and version")
	check(item.set_option("listening_enabled",true), "Start recognition")
	video.platform.report = {"backend":"tinyasr", "language":"en", "cues":[{"text":"stale"}]}
	item.tick()
	check(item.report.is_empty() and video.platform.configurations.back().backend == "sensevoice", "Late reports from the old model are ignored")
	video.platform.report = {"backend":"sensevoice", "language":"ko", "request":item._request-1, "cues":[{"text":"old"}]}
	item._poll_at = 0
	item.tick()
	check(item.report.is_empty(), "An old request is ignored even after returning to the same model")
	# Existing jobs with language tags must still translate correctly.
	item.source = "auto"
	var mixed := [{"start":0,"end":1,"text":"同","language":"ja","translation":"A"},
		{"start":1,"end":2,"text":"同","language":"yue","translation":"B"},
		{"start":2,"end":3,"text":"同","language":"zh"}]
	item.report = {"state":"ready", "cues":mixed}
	item.target = "zh-Hans"
	Tasks.seed(mixed,item.translator,item.source,item.target)
	item.translator.observe_sentences(mixed,item.source,item.target)
	check(item.translator.entries.size() == 2 and item.translator.entries[1].source == "yue", "Per-cue language reaches the provider")
	check(item.text_at(0.5) == "A" and item.text_at(1.5) == "B", "Translation only respects the language of each cue")
	check(item.text_at(2.5) == "同" and item.translation_at(2.5) == 1 and item._due_untranslated(mixed).is_empty(), "Same-language cues need no translation")
	item.set_option("listening_translation_only", false)
	check(item.text_at(0.5) == "A\n同" and item.text_at(1.5) == "B\n同", "Identical writing in two languages keeps independent translations")
	var store := Store.new()
	var sent := {}
	for cue in mixed: cue.erase("translation")
	for i in 2: Tasks.store(store, {"cache_key":"k","cache_instance":7}, mixed, item.translator, sent)
	check(store.writes.size() == 1 and store.writes[0].rows.map(func(row): return row.language) == ["ja","yue"], "Persist both language tags, with no duplicate or same-target writes")
	item.source = "en"; item._versions.en = "sensevoice"
	video.cast_token = 10
	check(item.backend() == "tinyasr" and item.source == "en" and not item.speech_state().versions.any(func(v): return v.id == "sensevoice"), "Casting uses only the verified built-in path")
	check(not item.set_option("listening_model","sensevoice"), "Cannot enable the optional model on a cast")
	video.cast_token = 0
	check(item.source == "en" and item.backend() == "sensevoice", "Cast did not overwrite preference")
	tasks.report = {"jobs":[{"state":"queued", "media":Memory.key_for(video.local_uri),"language":"en","target":"","backend":"sensevoice"}]}
	item.set_option("listening_model","tinyasr")
	check(item.backend() == "tinyasr" and tasks.holds("en", "sensevoice") and tasks.snapshot().subtitle_task.is_empty(), "Background work from another version stays separate")
	item.held = tasks.holds
	check(not item.set_option("listening_model", "remove_sensevoice"), "Not removed while a task needs it")
	tasks.report = {}
	item._refresh_installation()
	check(item.set_option("listening_model","remove_sensevoice") and model.installed() and item.set_option("listening_model","erase") and not model.installed(), "Remove needs confirmation")
	item.set_option("listening_model","sensevoice")
	model.cancel(Model.ID)
	item.set_option("listening_enabled",false)
	var folder := ProjectSettings.globalize_path("res://../../build/output/listening-model/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(folder)
	item.memory = Memory.new(folder)
	var other := "file:///other.mp4"
	item.reset_source(video.local_uri)
	item.set_option("listening_enabled",true)
	item.save(settings)
	item.reset_source(other)
	check(not item.enabled and item.backend() == "tinyasr", "Changing films keeps the previous model until both files are ready")
	model.ready_to_use = true
	model.states[Model.ID] = {"state":Model.READY}
	check(item.poll_download() and item.backend() == "sensevoice" and not item.enabled, "A confirmed download follows the user across films without enabling recognition")
	item.save(settings, false)
	check(item.memory.lookup(other).is_empty(), "Completing the download leaves the new film untouched")
	var path := folder.path_join("settings.cfg")
	check(settings.save(path) == OK, "Global settings saved")
	var reloaded := ConfigFile.new()
	var fresh := Listening.new(video)
	fresh.model = model; fresh._refresh_installation()
	fresh.memory = Memory.new(folder)
	fresh.memory.load_saved()
	check(reloaded.load(path) == OK, "Global settings restored")
	fresh.load_settings(reloaded)
	fresh.reset_source(video.local_uri)
	check(fresh.enabled and fresh.backend() == "sensevoice" and fresh.source == "en", "Remembered activation cannot restore an old model")
	fresh.set_option("listening_model","tinyasr")
	fresh.save(reloaded, false)
	fresh.reset_source(other)
	check(not fresh.enabled and fresh.backend() == "tinyasr" and fresh.source == "en", "The other film uses the global model with its own switch")
	item.set_option("listening_model", "tinyasr")
	model.ready_to_use = false
	item._refresh_installation(); item.set_option("listening_model", "sensevoice")
	model.cancel(Model.ID)
	model.ready_to_use = true
	model.states[Model.ID] = {"state": Model.READY}
	video.cast_token = 11
	item.reset_source("https://example.invalid/cast")
	item.report = {"state":"ready"}
	check(item.poll_download() and item.backend() == "tinyasr" and item.report.get("state") == "ready", "A download ending mid-cast does not disturb its reader")
	item.save(settings, false)
	check(settings.get_value(Listening.SECTION, "versions").get("en") == "tinyasr", "Saving while casting persists the global preference")
	video.cast_token = 0
	item.reset_source(other)
	check(item.speech_state().versions.any(func(v): return v.id == "sensevoice" and v.state == "ready") and not item.enabled, "The download is there once the cast ends")
	library.free()
	menu.free()
	video.free()
	print("Listening model: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

## All the languages lie on pages behind the first few. Every way back leads to the first few before it leaves them.
func check_pages(menu: Node3D, item: RefCounted) -> void:
	var page := func(to: int) -> bool:
		menu.refresh()
		for target in menu.choices.targets:
			var row: Dictionary = menu.choices.targets[target]
			if row.get("kind", "") == "page" and row.to == to: return tap(menu, target)
		return false
	var shown := func() -> Array:
		menu.refresh()
		return menu.choices.targets.values().filter(func(row): return row.get("key", "") == "listening_source" and row.has("value")).map(func(row): return row.value)
	var few: Array = shown.call()
	check(few.size() == 7 and "yue" in few, "The first view has the chosen one among a few " + str(few))
	check(page.call(0) and shown.call().size() == 20 and shown.call()[0] == "ja", "More languages opens the page with the chosen one")
	var all := []
	for at in 4:
		if at > 0: check(page.call(at), "Next page %d" % (at + 1))
		all += shown.call()
	check(all == Listening.offered() and not page.call(4), "Four pages have every language once, and there is no fifth")
	check(menu.navigate_back() and menu._speech_page() and shown.call() == few, "Back leaves the pages first")
	check(page.call(0) and tap(menu, menu.SPEECH_BACK) and menu._speech_page() and shown.call() == few, "So does the arrow in the panel")
	check(page.call(0) and page.call(1), "To the second page")
	var second: String = shown.call()[3]
	check(choose(menu, "listening_source", second) and menu._speech_page() and second in shown.call() and shown.call().size() == 7, "A choice comes back to the first view, which now has it")
	check(item.speech_state().language == second, "It is the one shown below")
	check(choose(menu, "listening_source", "yue") and shown.call() == few and item.source == "yue", "And back again")
