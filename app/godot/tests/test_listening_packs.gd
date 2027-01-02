extends "res://tests/test_live_interpretation.gd"
## Models that come after the install: the archives, and the language and version they serve.
const Packs := preload("res://scripts/listening_packs.gd")
const Downloads := preload("res://scripts/model_packs.gd")
const Tasks := preload("res://scripts/subtitle_tasks.gd")
const I18n := preload("res://scripts/i18n.gd")

class Film extends Video:
	var listening: RefCounted
	var local_uri := "file:///local.webm"

class Store extends Downloads:
	func _init(folder: String, packs: Dictionary) -> void: _setup(folder, packs)

func settle(item: RefCounted) -> void:
	while item.packs.busy(): await process_frame
	check(item.poll_download(), "Download completion notified")

func wait(store: Node) -> void:
	while store.busy(): await process_frame

## Only ever this test's own folder.
static func erase(path: String) -> void:
	for name in DirAccess.get_directories_at(path): erase(path.path_join(name))
	for name in DirAccess.get_files_at(path): DirAccess.remove_absolute(path.path_join(name))
	DirAccess.remove_absolute(path)

## Casts and screen mirroring use the same downloads as films, and never the large file.
func check_mirror(item: RefCounted, video: Node, archive: PackedByteArray, spec: Dictionary) -> void:
	var packs: Packs = item.packs
	var card := func() -> Dictionary: return item.speech_state().versions[0]
	var original := {}
	for code in Packs.catalog:
		original[code] = Packs.catalog[code]
		Packs.catalog[code] = spec.duplicate(true)
		Packs.catalog[code].directory = original[code].directory
		packs.row(code).tiers.all = Packs.catalog[code]
	for code in ["ja", "de"]: packs.remove(code) # What the films' part of this test fetched.
	item._versions.clear(); item._refresh_packs(); item.set_option("listening_source", "ja")
	item._spoken = "ja"
	for cast in [["https://example.invalid/film.mp4", 21], ["airplayvideo://22", 22]]:
		video.cast_token = cast[1]
		item.reset_source(cast[0])
		check(item.backend() == "tinyasr" and item.source == "ja" and item._missing(), "A cast asks for the small one: " + cast[0])
		var speech: Dictionary = item.speech_state()
		check(speech.cast and speech.languages.size() == 74 and speech.languages.all(func(row): return not row.ready) and speech.versions.size() == 1, "Every language, one version")
		check(card.call().id == "tinyasr" and card.call().state == "missing" and not card.call().removable, "And nothing of it is here yet")
		check(not item.set_option("listening_model", "sensevoice"), "The large one is not offered")
	check(Listening.speech_label({"listening_source": "ja", "listening_model_available": true, "listening_model": "tinyasr", "listening_speech": {"cast": true}}) == Listening.language_name("ja"), "Its button names the language alone")
	FileAccess.open(packs.directory.path_join("fixture.zip"), FileAccess.WRITE).store_buffer(archive)
	check(item.set_option("listening_model", "tinyasr") and packs.busy() and item.downloading(), "One press fetches it")
	await settle(item)
	check(packs.installed("ja") and not item._missing() and card.call().state == "current" and not item.enabled, "Ready to use, captions still off")
	check(item._versions.get("ja") == null, "A film's choice is not made by a cast")
	check(item.set_option("listening_source", "en") and item.source == "ja" and item.speech_state().language == "en" and card.call().state == "missing", "Another language is another download")
	item.set_option("listening_model", "dismiss")
	check(item.set_option("listening_source", "pl") and item.speech_state().language == "pl" and not item.set_option("listening_source", "xx"), "None without a model")
	item.set_option("listening_model", "dismiss")
	FileAccess.open(packs.directory.path_join("fixture.zip"), FileAccess.WRITE).store_buffer(archive)
	item.set_option("listening_source", "ru"); item.set_option("listening_model", "tinyasr")
	check(card.call().state == "loading" and item.set_option("listening_source", "uk") and card.call().state == "loading", "A language of the model being fetched shows the same download")
	item.set_option("listening_source", "ru")
	await settle(item)
	check(item.source == "ru" and item.speech_state().languages.filter(func(row): return row.ready).map(func(row): return row.value) == ["ja", "en", "ru", "uk"], "One download serves every language of its model")
	item.enabled = true
	check(item.set_option("listening_source", "en") and item.source == "en" and card.call().state == "current" and not card.call().removable, "Changing between them fetches nothing")
	item._failed_packs[Packs.model_of("uk")] = true; item._refresh_packs()
	check(not item.ready("uk", "tinyasr") and item.ready("ja", "tinyasr"), "A damaged model is damaged for all of them")
	item._failed_packs.clear(); item._refresh_packs()
	item.enabled = false
	check(item.set_option("listening_model", "remove_tinyasr") and item.set_option("listening_model", "erase") and not packs.has_files("ru") and not packs.has_files("uk"), "And it is removed for all")
	item.set_option("listening_source", "ja")
	check(item.preferred == "tinyasr" and not card.call().removable and not item.set_option("listening_model", "remove_tinyasr"), "Not removed while films use it")
	item._installed = true
	check(item.preferred == "sensevoice" and card.call().removable, "Films on the large one leave it free")
	item.enabled = true
	check(not card.call().removable and not item.set_option("listening_model", "remove_tinyasr"), "Not removed while it is listening")
	item.enabled = false
	check(item.set_option("listening_model", "remove_tinyasr") and card.call().state == "remove", "Removing asks first")
	check(item.set_option("listening_model", "erase") and not packs.has_files("ja") and card.call().state == "missing", "Removed")
	item._installed = false
	video.cast_token = 0
	item.reset_source()
	check(item.speech_state().versions.map(func(v): return v.id) == ["sensevoice", "tinyasr"], "Films have both again")
	for code in original: Packs.catalog[code] = original[code]

## What earlier builds fetched is cleared away; nothing else is.
func check_earlier(dir: String) -> void:
	var root := dir.path_join("earlier")
	for name in ["listening_live/ja/ja.tzf", "listening_live/ja/encoder.onnx", "listening_live/en/en-ru-uk.tzf", "listening/de/encoder.ort", "listening/de/tokenizer.bin",
			"listening/es.installing/encoder.ort", "listening/ja/adapter.ort", "listening/ja/mine.txt", "listening/moonshine-de-0a346669bcd6.zip.partial"]:
		DirAccess.make_dir_recursive_absolute(root.path_join(name).get_base_dir())
		FileAccess.open(root.path_join(name), FileAccess.WRITE).store_string("x")
	Packs.new(root.path_join("listening_live")).free()
	check(Array(DirAccess.get_files_at(root.path_join("listening_live/ja"))) == ["encoder.onnx"] and not DirAccess.dir_exists_absolute(root.path_join("listening_live/en")), "The files of the recognizer before are cleared away")
	check(Array(DirAccess.get_directories_at(root.path_join("listening"))) == ["ja"] and DirAccess.get_files_at(root.path_join("listening")).is_empty() and Array(DirAccess.get_files_at(root.path_join("listening/ja"))) == ["mine.txt"], "So are the films' old ones, and only those")
	erase(root)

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
	check_earlier(dir)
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
	check(Listening.offered().size() == 74 and Listening.offered().slice(0, 7) == ["ja", "en", "zh", "ko", "yue", "es", "fr"] and Packs.catalog.keys().all(func(code): return Listening.supports_language("tinyasr", code)), "Every language of the list has a small model")
	check(Packs.catalog.values().all(func(row): return row.bytes > 30000000 and row.files.has_all(["encoder.onnx", "decoder.onnx", "joiner.%s.onnx" % row.code])), "Each is a download with its own last part")
	check(Listening.offered().filter(func(code): return Listening.supports_language("sensevoice", code)) == ["ja", "en", "zh", "ko", "yue"], "Languages of the large one")
	check(Packs.together("ru") == ["en", "ru", "uk"] and Packs.together("de") == ["fr", "de"] and Packs.together("it") == ["es", "it", "pt"] and Packs.together("ja") == ["ja"] and Packs.together("sv") == ["nl", "sv", "nb", "da", "is", "af"], "Some share one")
	for language in I18n.ids():
		I18n.use(language)
		for code in Packs.catalog: check(Listening.language_name(code) != code and (language == "en" or I18n.texts(language).has(Listening.Spoken.english(code))), "Its language has a name: %s %s" % [language, code])
		check(Listening.offered().size() == 74, "The same languages in every interface: " + language)
	I18n.use("en")
	check(not item.set_option("listening_source", "auto") and not item.set_option("listening_source", "xx"), "Unknown language rejected")
	check(Listening._bilingual_line("مرحبا 8.", "ar") == "\u2067مرحبا 8.\u2069", "Isolate Arabic punctuation on mixed-language labels")
	check(Listening._bilingual_line("a\nb", "de") == "a b", "Latin lines receive no direction controls")
	check(Listening._bilingual_line("שלום.", "he") == "\u2067שלום.\u2069" and Listening._bilingual_line("سلام", "fa").begins_with("\u2067"), "Every language written from the right is isolated")
	# Nothing is here after a fresh install.
	var speech := item.speech_state()
	check(speech.language == "ja" and speech.versions.map(func(v): return v.id) == ["sensevoice", "tinyasr"] and speech.versions.all(func(v): return v.state == "missing"), "Japanese offers both versions")
	check(speech.versions[0].recommended and not speech.versions[1].recommended and speech.languages.all(func(row): return not row.ready), "The large one is recommended for Japanese")
	for row in [["zh", ["sensevoice", "tinyasr"], [true, false]], ["en", ["tinyasr", "sensevoice"], [false, false]], ["ko", ["sensevoice", "tinyasr"], [false, false]], ["pl", ["tinyasr"], [false]]]:
		item.set_option("listening_source", row[0])
		speech = item.speech_state()
		check(speech.language == row[0] and speech.versions.map(func(v): return v.id) == row[1] and speech.versions.map(func(v): return v.recommended) == row[2], "Order and mark of the versions: " + row[0])
	check(item.version_of("zh") == "sensevoice" and item.version_of("en") == "tinyasr", "Mandarin starts with the large one, English with the small one")
	item._downloaded = ["zh"]
	check(item.version_of("zh") == "tinyasr", "A small Mandarin one already here goes on working")
	item._installed = true
	check(item.version_of("zh") == "sensevoice", "With both here and no choice, the recommended one is used")
	item._versions["zh"] = "tinyasr"
	check(item.version_of("zh") == "tinyasr", "A chosen small Mandarin one is kept")
	item._versions.clear(); item._downloaded = []; item._installed = false
	item.set_option("listening_source", "ja")
	check(item.set_option("listening_enabled", true) and not item.enabled and item.speech_state().needed and not packs.busy(), "Captions without a model ask for one and fetch nothing")
	item.auto_start = "always"; item._auto_mode = "always"; item.try_auto_start()
	check(not item.enabled and item._auto_mode == "off" and not packs.busy(), "Automatic captions never fetch")
	check(item.set_option("listening_source", "de") and item.source == "ja" and item.speech_state().language == "de", "Looking at a language does not switch to it")
	check(item.speech_state().versions.size() == 1 and item.speech_state().versions[0].id == "tinyasr", "A language with one version shows one")
	check(item.set_option("listening_model", "tinyasr") and packs.busy() and item.speech_state().versions[0].state == "loading", "One press fetches")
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
		Packs.catalog[code] = spec.merged({"directory": original[code].directory}).duplicate(true); packs.row(code).tiers.all = Packs.catalog[code]
	DirAccess.rename_absolute(file, file + ".partial")
	check(item.set_option("listening_model", "tinyasr"), "Start resumed archive")
	item.reset_source("file:///other.webm")
	item.set_option("listening_source", "de")
	await settle(item)
	check(item.source == "de" and not item.enabled and packs.installed("de") and not FileAccess.file_exists(file), "In use after the hash checks; captions of another film stay off")
	var cfg := ConfigFile.new()
	item.save(cfg, false)
	var again := Listening.new(video)
	again.model = item.model; again.packs = packs; again._refresh_packs()
	again.load_settings(cfg)
	check(again.source == "de" and again.preferred == "tinyasr", "Language and version persist")
	check(not item.set_option("listening_model", "remove_tinyasr"), "The version in use cannot be removed")
	cfg.set_value(Listening.SECTION, "versions", {"ja": "moonshine", "zh": "sensevoice", "fr": "sensevoice"})
	again.load_settings(cfg)
	check(again._versions == {"ja": "tinyasr", "zh": "sensevoice"}, "The small one chosen in an earlier build stays chosen")
	# Japanese in its small version: used while it is the only one here, and kept when chosen.
	FileAccess.open(file, FileAccess.WRITE).store_buffer(archive)
	item.set_option("listening_source", "ja")
	check(item.set_option("listening_model", "tinyasr"), "The small Japanese one")
	await settle(item)
	check(item.source == "ja" and item.preferred == "tinyasr", "Fetched and used")
	item._installed = true
	check(item.preferred == "tinyasr" and item.speech_state().versions[0].state == "ready", "A second version does not take over a choice")
	item._versions.clear()
	check(item.preferred == "sensevoice", "Without a choice the recommended one is used")
	check(item.set_option("listening_source", "ko") and item.source == "ko" and item.backend() == "sensevoice", "One download serves Korean too")
	item._installed = false
	check(item.set_option("listening_source", "ja") and item.source == "ja" and item.preferred == "tinyasr", "Back on what is here")
	# Whole-film tasks and casts.
	var tasks := Tasks.new(video)
	item.held = tasks.holds
	tasks.report = {"jobs": [{"state": "paused", "language": "de", "backend": "tinyasr"}, {"state": "complete", "language": "es", "backend": "tinyasr"}]}
	check(tasks.holds("de", "tinyasr") and not tasks.holds("es", "tinyasr") and not tasks.holds("de", "sensevoice"), "Paused tasks hold their model")
	item._look = "de"
	check(not item.set_option("listening_model", "remove_tinyasr"), "A held model cannot be removed")
	tasks.report = {}
	check(item.set_option("listening_model", "remove_tinyasr") and item.speech_state().versions[0].state == "remove" and packs.installed("de"), "Removing asks first")
	check(item.set_option("listening_model", "keep") and item.speech_state().versions[0].state == "ready", "And can be declined")
	item.set_option("listening_model", "remove_tinyasr")
	check(item.set_option("listening_model", "erase") and not packs.has_files("de") and item.speech_state().versions[0].state == "missing", "Removed")
	video.cast_token = 17
	item.reset_source("https://example.invalid/live")
	check(item.source == "ja" and item.set_option("listening_source", "es") and item.source == "ja" and item.speech_state().language == "es", "A cast has every language, each to be fetched")
	check(item.set_option("listening_source", "en") and item.source == "ja" and item.speech_state().versions.map(func(v): return v.id) == ["tinyasr"], "And only the small models")
	video.cast_token = 0
	item.reset_source()
	check(item.source == "ja" and item.speech_state().language == "ja", "Casts leave the choice alone")
	# A damaged file inside the archive never gets into use.
	item.set_option("listening_source", "de")
	Packs.catalog.de.files["model.ort"].sha256 = "corrupt"
	FileAccess.open(file, FileAccess.WRITE).store_buffer(archive)
	item.set_option("listening_model", "tinyasr")
	await settle(item)
	check(item.source == "ja" and not packs.installed("de") and item.speech_state().versions[0].state == "failed" and item.speech_state().versions[0].problem == "Download failed", "Damaged contents are refused and said so")
	Packs.catalog.de.files["model.ort"].sha256 = spec.files["model.ort"].sha256
	item.set_option("listening_model", "tinyasr")
	await settle(item)
	check(item.source == "de", "Retry succeeds")
	await check_mirror(item, video, archive, spec)
	for code in original: Packs.catalog[code] = original[code]
	erase(dir)
	video.queue_free()
	print("Language packs: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
