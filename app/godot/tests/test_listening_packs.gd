extends "res://tests/test_live_interpretation.gd"
const Packs := preload("res://scripts/listening_packs.gd")
const Tasks := preload("res://scripts/subtitle_tasks.gd")

class Film extends Video:
	var listening: RefCounted
	var local_uri := "file:///local.webm"

func settle(item: RefCounted) -> void:
	while item.packs.busy():
		await process_frame
	check(item.poll_download(), "Download completion notified")

func run() -> void:
	var dir := OS.get_user_data_dir().path_join("pack-test-%d" % Time.get_ticks_usec())
	var video := Film.new()
	root.add_child(video)
	var item := Listening.new(video)
	video.listening = item
	item.attach_model(dir.path_join("listening_models"))
	var packs := item.packs as Packs
	# The offline fixture supplies a complete partial archive and needs only a queue target.
	packs.sites = [["example.invalid", 443, true, "/models/"]]
	var folder := packs.directory
	DirAccess.make_dir_recursive_absolute(folder)
	var languages := Listening.languages("moonshine").map(func(r): return r.value)
	check(languages == ["ja", "zh", "en", "de", "es", "ar"], "Explicit Moonshine languages")
	check(Listening.languages("sensevoice").map(func(r): return r.value) == ["ja","zh","en","ko","yue"], "SenseVoice unchanged")
	check(not item.set_option("listening_source","auto") and not item.set_option("listening_source","ko"), "Unsupported language rejected")
	check(Listening._bilingual_line("مرحبا 8.", "ar") == "\u2067مرحبا 8.\u2069", "Isolate Arabic punctuation on mixed-language labels")
	check(Listening._bilingual_line("a\nb", "de") == "a b", "Latin lines receive no direction controls")
	check(item.set_option("listening_target","zh-Hans") and item._pack_action == "", "Translated text needs no ASR download")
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
	for code in ["de", "es", "ar"]:
		menu.refresh()
		check(choose(menu, "listening_source", code) and item._pack_code == code, "Ray opens " + code + " pack")
		menu.refresh()
		check(choose(menu, "listening_source", "dismiss") and item.source == "ja", "Dismiss " + code + " download")
	menu.queue_free()
	check(item.set_option("listening_source","zh") and item.source == "ja" and item._pack_action == "confirm", "Consent before switching")
	check(item.set_option("listening_source","install") and packs.busy(), "Queued")
	check(item.set_option("listening_source","stop") and item.poll_download() and item.source == "ja", "Cancel preserves source")
	# Construct a tiny fixture and let the production downloader finish from a
	# complete partial, so this test can run offline without model weights.
	var file := folder.path_join("fixture.zip")
	var zip := ZIPPacker.new()
	zip.open(file)
	zip.start_file("LICENSE.txt")
	zip.write_file("test".to_utf8_buffer())
	zip.close_file()
	zip.start_file("model.ort")
	zip.write_file("weights".to_utf8_buffer())
	zip.close_file()
	zip.close()
	var archive := FileAccess.get_file_as_bytes(file)
	var spec := {"file":"fixture.zip", "sha256":FileAccess.get_sha256(file), "bytes":archive.size(),
		"files":{"model.ort":{"bytes":7, "sha256":"weights".sha256_text()}}}
	var original: Dictionary = Packs.catalog.de
	Packs.catalog.de = spec
	packs.row("de").tiers.all = spec
	DirAccess.rename_absolute(file, file + ".partial")
	check(item.set_option("listening_source","de") and item.set_option("listening_source","install"), "Start resumed archive")
	item.reset_source("file:///other.webm")
	await settle(item)
	check(item.source == "de" and not item.enabled and packs.installed("de") and not FileAccess.file_exists(file), "Switch after hash checks, do not enable another film")
	var cfg := ConfigFile.new()
	item.save(cfg,false)
	item.set_option("listening_source","ja")
	item.load_settings(cfg)
	check(item.source == "de" and item.preferred == "moonshine", "Model and source persisted globally")
	check(not item.set_option("listening_pack_remove","de"), "Cannot delete the selected pack")
	var tasks := Tasks.new(video)
	tasks.report = {"jobs":[{"state":"paused","language":"de","backend":"moonshine"}]}
	check(tasks.packs_in_use() == ["de"], "Paused jobs retain their model")
	video.cast_token = 17
	item.reset_source("https://example.invalid/live")
	check(item.source == "ja" and not item.set_option("listening_source","es"), "New languages stay out of casting")
	check(item.set_option("listening_source","en"), "Cast can choose an existing live language")
	video.cast_token = 0
	item.reset_source()
	check(item.source == "de", "Cast choice is session-local")
	item._installed = true
	item._select("sensevoice")
	check(item._action == "choose" and item.backend() == "moonshine", "Require an explicit language on incompatible switch")
	check(item.set_option("listening_source","ko") and item.backend() == "sensevoice" and item.source == "ko", "Confirm compatible SenseVoice selection")
	check(item.set_option("listening_pack_remove","de") and item.set_option("listening_source","erase") and not packs.has_files("de"), "Remove an idle pack")
	check(item.set_option("listening_model","moonshine") and item._action == "choose_moonshine", "Missing remembered pack still allows offline languages")
	check(item.set_option("listening_source","de") and item._pack_action == "confirm", "Require missing remembered pack")
	var target := FileAccess.open(file,FileAccess.WRITE)
	target.store_buffer(archive)
	target.close()
	spec.files["model.ort"].sha256 = "corrupt"
	item.set_option("listening_source","install")
	await settle(item)
	check(item.backend() == "sensevoice" and item.source == "ko" and not packs.installed("de"), "Bad inner digest never commits")
	spec.files["model.ort"].sha256 = "weights".sha256_text()
	item.set_option("listening_source","install")
	await settle(item)
	check(item.source == "de" and item.preferred == "moonshine", "Retry success")
	item.set_option("listening_source","en")
	packs.remove("de")
	Packs.catalog.de = original
	DirAccess.remove_absolute(folder)
	DirAccess.remove_absolute(dir)
	video.queue_free()
	print("Language packs: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
