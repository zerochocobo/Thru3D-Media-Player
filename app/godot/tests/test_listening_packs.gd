extends "res://tests/test_live_interpretation.gd"
## Models that come after the install: the archives, and the language and version they serve.
const Packs := preload("res://scripts/listening_packs.gd")
const LivePacks := preload("res://scripts/live_caption_packs.gd")
const Downloads := preload("res://scripts/model_packs.gd")
const Tasks := preload("res://scripts/subtitle_tasks.gd")

class Film extends Video:
	var listening: RefCounted
	var local_uri := "file:///local.webm"

class Store extends Downloads:
	func _init(folder: String, packs: Dictionary) -> void: _setup(folder, packs)

func settle(item: RefCounted) -> void:
	while item.packs.busy() or item.live_packs.busy(): await process_frame
	check(item.poll_download(), "Download completion notified")

func wait(store: Node) -> void:
	while store.busy(): await process_frame

## Only ever this test's own folder.
static func erase(path: String) -> void:
	for name in DirAccess.get_directories_at(path): erase(path.path_join(name))
	for name in DirAccess.get_files_at(path): DirAccess.remove_absolute(path.path_join(name))
	DirAccess.remove_absolute(path)

## Screen mirroring fetches, uses and removes recognizers of its own.
func check_mirror(item: RefCounted, video: Node, archive: PackedByteArray, spec: Dictionary) -> void:
	var live: LivePacks = item.live_packs
	# Use the local archive with a non-routable queue target, as for film packs.
	live.sites = [["example.invalid", 443, true, "/models/"]]
	var card := func() -> Dictionary: return item.speech_state().versions[0]
	check(LivePacks.catalog.keys() == ["en", "ja", "zh"] and LivePacks.catalog.values().all(func(row): return row.files.size() == 1 and row.bytes > 30000000), "One file for each mirrored language")
	check(live.directory.get_file() == "listening_live" and live.directory.get_base_dir() == item.packs.directory.get_base_dir(), "Beside the film languages, not among them")
	var original := {}
	for code in LivePacks.catalog:
		original[code] = LivePacks.catalog[code]
		LivePacks.catalog[code] = spec.duplicate(true); live.row(code).tiers.all = LivePacks.catalog[code]
	DirAccess.make_dir_recursive_absolute(live.directory)
	item._versions.erase("ja"); item.set_option("listening_source", "ja")
	video.cast_token = 21
	item.reset_source("https://example.invalid/live")
	check(item.backend() == "moonshine", "A cast that can be read ahead keeps the films' recognizer")
	video.cast_token = 22
	item.reset_source("airplayvideo://22")
	check(item.backend() == "tinyasr" and item.source == "ja" and item._missing(), "Mirroring asks for its own, whatever films have")
	var speech: Dictionary = item.speech_state()
	check(speech.languages.map(func(row): return [row.value, row.ready]) == [["ja", false], ["en", false], ["zh", false]] and speech.versions.size() == 1, "Three languages, one version")
	check(card.call().id == "tinyasr" and card.call().state == "missing" and not card.call().removable, "And nothing of it is here yet")
	check(not item.set_option("listening_model", "moonshine") and not item.set_option("listening_model", "sensevoice"), "The films' versions are not offered")
	check(Listening.speech_label({"listening_source": "ja", "listening_model_available": true, "listening_model": "tinyasr"}) == Listening.language_name("ja"), "Its button names the language alone")
	FileAccess.open(live.directory.path_join("fixture.zip"), FileAccess.WRITE).store_buffer(archive)
	check(item.set_option("listening_model", "tinyasr") and live.busy() and not item.packs.busy() and item.downloading(), "One press fetches it")
	await settle(item)
	check(live.installed("ja") and not item._missing() and card.call().state == "current" and not item.enabled, "Ready to use, captions still off")
	check(item._versions.get("ja") == null and not item.supports_language("tinyasr", "ja"), "Films do not learn of it")
	check(item.set_option("listening_source", "en") and item.source == "ja" and item.speech_state().language == "en" and card.call().state == "missing", "Another language is another download")
	item.set_option("listening_model", "dismiss")
	item.enabled = true
	check(not card.call().removable and not item.set_option("listening_model", "remove_tinyasr"), "Not removed while it is listening")
	item.enabled = false
	check(card.call().removable and item.set_option("listening_model", "remove_tinyasr") and card.call().state == "remove", "Removing asks first")
	check(item.set_option("listening_model", "erase") and not live.has_files("ja") and card.call().state == "missing", "Removed")
	item._failed_packs["tinyasrja"] = true
	check(item.packs.installed("ja") == item._downloaded.has("ja"), "A damaged one says nothing about the films' file")
	item._failed_packs.clear()
	video.cast_token = 0
	item.reset_source()
	check(item.backend() != "tinyasr" and item.speech_state().versions.all(func(v): return v.id != "tinyasr"), "Films never see it")
	for code in original: LivePacks.catalog[code] = original[code]

static func pack(path: String, members: Dictionary) -> void:
	var zip := ZIPPacker.new()
	zip.open(path)
	for name: String in members:
		zip.start_file(name); zip.write_file(members[name]); zip.close_file()
	zip.close()

static func describe(path: String, files: Dictionary) -> Dictionary:
	var listed := {}
	for name: String in files:
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256); hash.update(files[name])
		listed[name] = {"bytes": files[name].size(), "sha256": hash.finish().hex_encode()}
	return {"file": path.get_file(), "sha256": FileAccess.get_sha256(path), "bytes": FileAccess.get_size(path), "files": listed}

func check_archives(dir: String) -> void:
	var folder := dir.path_join("narration")
	DirAccess.make_dir_recursive_absolute(folder)
	# A member over one part, in a subfolder, beside a small one.
	var large := PackedByteArray(); large.resize(Downloads.PART + 5); large[0] = 7; large[Downloads.PART + 4] = 9
	var files := {"codec/large.data": large, "voice/config.json": "{}".to_utf8_buffer()}
	var archive := folder.path_join("pack.zip")
	pack(archive, {"LICENSE.txt": "terms".to_utf8_buffer(), "codec/large.data.part000": large.slice(0, Downloads.PART),
		"codec/large.data.part001": large.slice(Downloads.PART), "voice/config.json": files["voice/config.json"]})
	var spec := describe(archive, files)
	spec.directory = "engine-1"
	var kept := FileAccess.get_file_as_bytes(archive)
	var store := Store.new(folder, {"voice": spec})
	# The complete archive is local. Public builds have no default download queue target.
	store.sites = [["example.invalid", 443, true, "/models/"]]
	root.add_child(store)
	check(store.view("voice").state == "missing" and store.view("voice").bytes == spec.bytes, "Not here yet")
	DirAccess.make_dir_recursive_absolute(folder.path_join("engine-1"))
	FileAccess.open(folder.path_join("engine-1/note.txt"), FileAccess.WRITE).store_string("mine")
	DirAccess.make_dir_recursive_absolute(folder.path_join("voices"))
	FileAccess.open(folder.path_join("voices/v.json"), FileAccess.WRITE).store_string("cloned")
	check(store.start("voice") and store.view("voice").state == "loading" and not store.start("voice"), "One at a time")
	await wait(store)
	check(store.installed("voice") and store.view("voice").state == "ready", "Subfolders and parts are put together ")
	check(FileAccess.get_file_as_bytes(folder.path_join("engine-1/codec/large.data")) == large, "Byte for byte")
	check(not FileAccess.file_exists(archive) and not DirAccess.dir_exists_absolute(folder.path_join("engine-1.installing")), "Nothing left over")
	check(store.remove("voice") and not store.has_files("voice"), "Removed")
	check(FileAccess.file_exists(folder.path_join("engine-1/note.txt")) and FileAccess.file_exists(folder.path_join("voices/v.json"))
		and not DirAccess.dir_exists_absolute(folder.path_join("engine-1/codec")), "What the pack did not bring stays")
	# An archive with something more, or a path that climbs out, is refused whole.
	for bad in ["extra", "climb"]:
		var target := FileAccess.open(archive, FileAccess.WRITE); target.store_buffer(kept); target.close()
		var broken: Dictionary = spec.duplicate(true)
		if bad == "extra": broken.files.erase("voice/config.json")
		else: broken.files["../escape"] = broken.files["voice/config.json"]
		var strict := Store.new(folder, {"voice": broken})
		root.add_child(strict)
		strict.start("voice"); await wait(strict)
		check(strict.view("voice").state == "failed" and not strict.installed("voice") and not FileAccess.file_exists(dir.path_join("escape")), "Refused: " + bad)
		strict.queue_free()
	store.queue_free()
	erase(folder)

func run() -> void:
	var dir := OS.get_user_data_dir().path_join("pack-test-%d" % Time.get_ticks_usec())
	await check_archives(dir)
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
	check(Listening.languages("moonshine").map(func(r): return r.value) == ["ja", "en", "zh", "de", "es", "ar"], "Languages of the small models")
	check(Listening.languages("sensevoice").map(func(r): return r.value) == ["ja", "en", "zh", "ko", "yue"], "Languages of the large one")
	check(Packs.catalog.keys().all(func(code): return Listening.supports_language("moonshine", code)) and Packs.catalog.size() == 6, "Every small model is a download")
	check(not item.set_option("listening_source", "auto") and not item.set_option("listening_source", "fr"), "Unknown language rejected")
	check(Listening._bilingual_line("مرحبا 8.", "ar") == "\u2067مرحبا 8.\u2069", "Isolate Arabic punctuation on mixed-language labels")
	check(Listening._bilingual_line("a\nb", "de") == "a b", "Latin lines receive no direction controls")
	# Nothing is here after a fresh install.
	var speech := item.speech_state()
	check(speech.language == "ja" and speech.versions.map(func(v): return v.id) == ["sensevoice", "moonshine"] and speech.versions.all(func(v): return v.state == "missing"), "Japanese offers both versions")
	check(speech.versions[0].recommended and not speech.versions[1].recommended and speech.languages.all(func(row): return not row.ready), "The large one is recommended for Japanese")
	for row in [["zh", ["sensevoice", "moonshine"], [true, false]], ["en", ["moonshine", "sensevoice"], [false, false]], ["ko", ["sensevoice"], [false]]]:
		item.set_option("listening_source", row[0])
		speech = item.speech_state()
		check(speech.language == row[0] and speech.versions.map(func(v): return v.id) == row[1] and speech.versions.map(func(v): return v.recommended) == row[2], "Order and mark of the versions: " + row[0])
	check(item.version_of("zh") == "sensevoice" and item.version_of("en") == "moonshine", "Mandarin starts with the large one, English with the small one")
	item._downloaded = ["zh"]
	check(item.version_of("zh") == "moonshine", "A small Mandarin one already here goes on working")
	item._installed = true
	check(item.version_of("zh") == "sensevoice", "With both here and no choice, the recommended one is used")
	item._versions["zh"] = "moonshine"
	check(item.version_of("zh") == "moonshine", "A chosen small Mandarin one is kept")
	item._versions.clear(); item._downloaded = []; item._installed = false
	item.set_option("listening_source", "ja")
	check(item.set_option("listening_enabled", true) and not item.enabled and item.speech_state().needed and not packs.busy(), "Captions without a model ask for one and fetch nothing")
	item.auto_start = "always"; item._auto_mode = "always"; item.try_auto_start()
	check(not item.enabled and item._auto_mode == "off" and not packs.busy(), "Automatic captions never fetch")
	check(item.set_option("listening_source", "de") and item.source == "ja" and item.speech_state().language == "de", "Looking at a language does not switch to it")
	check(item.speech_state().versions.size() == 1 and item.speech_state().versions[0].id == "moonshine", "A language with one version shows one")
	check(item.set_option("listening_model", "moonshine") and packs.busy() and item.speech_state().versions[0].state == "loading", "One press fetches")
	check(not item.set_option("listening_model", "sensevoice"), "One download at a time")
	check(item.set_option("listening_model", "stop") and item.poll_download() and item.source == "ja" and item.speech_state().versions[0].state == "missing", "Cancel leaves things as they were")
	# A tiny fixture stands for the archive, so this runs without the network or weights.
	var file := folder.path_join("fixture.zip")
	pack(file, {"LICENSE.txt": "test".to_utf8_buffer(), "model.ort": "weights".to_utf8_buffer()})
	var spec := describe(file, {"model.ort": "weights".to_utf8_buffer()})
	var archive := FileAccess.get_file_as_bytes(file)
	var original := {}
	for code in ["de", "ja"]:
		original[code] = Packs.catalog[code]
		Packs.catalog[code] = spec.duplicate(true); packs.row(code).tiers.all = Packs.catalog[code]
	DirAccess.rename_absolute(file, file + ".partial")
	check(item.set_option("listening_model", "moonshine"), "Start resumed archive")
	item.reset_source("file:///other.webm")
	item.set_option("listening_source", "de")
	await settle(item)
	check(item.source == "de" and not item.enabled and packs.installed("de") and not FileAccess.file_exists(file), "In use after the hash checks; captions of another film stay off")
	var cfg := ConfigFile.new()
	item.save(cfg, false)
	var again := Listening.new(video)
	again.model = item.model; again.packs = packs; again._refresh_packs()
	again.load_settings(cfg)
	check(again.source == "de" and again.preferred == "moonshine", "Language and version persist")
	check(not item.set_option("listening_model", "remove_moonshine"), "The version in use cannot be removed")
	# Japanese in its small version: used while it is the only one here, and kept when chosen.
	FileAccess.open(file, FileAccess.WRITE).store_buffer(archive)
	item.set_option("listening_source", "ja")
	check(item.set_option("listening_model", "moonshine"), "The small Japanese one")
	await settle(item)
	check(item.source == "ja" and item.preferred == "moonshine", "Fetched and used")
	item._installed = true
	check(item.preferred == "moonshine" and item.speech_state().versions[0].state == "ready", "A second version does not take over a choice")
	item._versions.clear()
	check(item.preferred == "sensevoice", "Without a choice the recommended one is used")
	check(item.set_option("listening_source", "ko") and item.source == "ko" and item.backend() == "sensevoice", "One download serves Korean too")
	item._installed = false
	check(item.set_option("listening_source", "ja") and item.source == "ja" and item.preferred == "moonshine", "Back on what is here")
	# Whole-film tasks and casts.
	var tasks := Tasks.new(video)
	item.held = tasks.holds
	tasks.report = {"jobs": [{"state": "paused", "language": "de", "backend": "moonshine"}, {"state": "complete", "language": "es", "backend": "moonshine"}]}
	check(tasks.holds("de", "moonshine") and not tasks.holds("es", "moonshine") and not tasks.holds("de", "sensevoice"), "Paused tasks hold their model")
	item._look = "de"
	check(not item.set_option("listening_model", "remove_moonshine"), "A held model cannot be removed")
	tasks.report = {}
	check(item.set_option("listening_model", "remove_moonshine") and item.speech_state().versions[0].state == "remove" and packs.installed("de"), "Removing asks first")
	check(item.set_option("listening_model", "keep") and item.speech_state().versions[0].state == "ready", "And can be declined")
	item.set_option("listening_model", "remove_moonshine")
	check(item.set_option("listening_model", "erase") and not packs.has_files("de") and item.speech_state().versions[0].state == "missing", "Removed")
	video.cast_token = 17
	item.reset_source("https://example.invalid/live")
	check(item.source == "ja" and not item.set_option("listening_source", "es") and item.speech_state().languages.size() == 3, "A cast keeps the three verified languages")
	check(item.set_option("listening_source", "en") and item.source == "ja" and item.speech_state().versions.map(func(v): return v.id) == ["moonshine"], "And only the small models, which may have to be fetched")
	video.cast_token = 0
	item.reset_source()
	check(item.source == "ja" and item.speech_state().language == "ja", "Casts leave the choice alone")
	# A damaged file inside the archive never gets into use.
	item.set_option("listening_source", "de")
	Packs.catalog.de.files["model.ort"].sha256 = "corrupt"
	FileAccess.open(file, FileAccess.WRITE).store_buffer(archive)
	item.set_option("listening_model", "moonshine")
	await settle(item)
	check(item.source == "ja" and not packs.installed("de") and item.speech_state().versions[0].state == "failed" and item.speech_state().versions[0].problem == "Download failed", "Damaged contents are refused and said so")
	Packs.catalog.de.files["model.ort"].sha256 = spec.files["model.ort"].sha256
	item.set_option("listening_model", "moonshine")
	await settle(item)
	check(item.source == "de", "Retry succeeds")
	await check_mirror(item, video, archive, spec)
	for code in original: Packs.catalog[code] = original[code]
	erase(dir)
	video.queue_free()
	print("Language packs: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
