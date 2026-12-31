extends SceneTree
## Naming saved files: what is kept of a rule, what goes with a screenshot, recording or loop, and the settings page,
## pressed with real rays in both layouts.
const Video := preload("res://scripts/mpv_video_display.gd")
const Main := preload("res://scripts/main.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const CaptureName := preload("res://scripts/capture_name.gd")
const Page := preload("res://scripts/capture_name_page.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Host := preload("res://tests/capture_name_host.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []
var library: Node3D

class Old extends RefCounted:
	func original_capture_supported() -> bool: return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var spoken := I18n.language; I18n.use("en")
	var directory := ProjectSettings.globalize_path("res://../../build/output/capture-names/test-%d" % Time.get_ticks_usec()); DirAccess.make_dir_recursive_absolute(directory)
	rules(); remembered(directory); requests()
	for modern in [false, true]: await page(modern)
	I18n.use(spoken)
	for file in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	print("Capture names: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func rules() -> void:
	for usual in [null, "x", {}, {"parts": "name"}, {"parts": []}, {"parts": ["name", "time"]}, {"parts": ["name", "time"], "gap": "?"}, {"parts": ["text"], "text": "  "}, {"parts": ["nonsense", 3]}]:
		check(CaptureName.normalize(usual).is_empty(), "The usual name: %s" % [usual])
	check(CaptureName.normalize({"parts": ["time", "name", "time", "x"], "gap": "-", "text": 5}) == {"parts": ["time", "name"], "gap": "-", "text": "5"}, "Each part once, in its order")
	check(not CaptureName.normalize({"parts": ["name", "time"], "gap": " "}).is_empty(), "Another separator is a rule")
	check(CaptureName.normalize({"parts": ["text"], "text": "x".repeat(60)}).text.length() == 40, "Not longer than its field")
	check(CaptureName.summary({}) == "Original file name + Time in the film", "It is named by its parts")
	for language in I18n.translated_ids():
		for part in CaptureName.LABELS: check(I18n.texts(language).has(CaptureName.LABELS[part]), "Translated: %s / %s" % [language, part])

func remembered(directory: String) -> void:
	var video := Video.new(); video.platform = Host.new()
	var make := func() -> Node:
		var main := Main.new(); main.video = video; main.settings_path = directory.path_join("settings.cfg"); main.settings.load(main.settings_path)
		video.captures.name_rule = CaptureName.load_value(main.settings); return main
	var main: Node = make.call(); check(video.captures.name_rule.is_empty(), "The usual name to begin with")
	main._on_setting_changed(CaptureName.KEY, {"parts": ["title", "time"], "gap": "-", "text": ""})
	check(video.captures.name_rule.parts == ["title", "time"], "Used at once")
	main.free(); main = make.call(); check(video.captures.name_rule == {"parts": ["title", "time"], "gap": "-", "text": ""}, "and by the next start")
	main._on_setting_changed(CaptureName.KEY, {}); check(video.captures.name_rule.is_empty() and not FileAccess.get_file_as_string(main.settings_path).contains(CaptureName.KEY), "The usual one leaves nothing behind")
	video.platform = Old.new(); check(not video.captures.names_supported() and video.captures.name_examples({}).is_empty(), "Not offered by an older player")
	main.free(); video.free()

func requests() -> void:
	var video := Video.new(); var host := Host.new(); video.platform = host
	var rule := {"parts": ["title", "layout"], "gap": "_", "text": ""}
	video.local_uri = "file:///sdcard/Film.mkv"; video.display_name = "Film/1"; video._bookmark_metadata = {"basename": "Film.mkv"}
	check(video.captures._naming({}) == {"source_name": "Film.mkv"}, "Without a rule only the file's name goes along")
	check(video.captures._naming(rule) == {"source_name": "Film.mkv", "name_rule": rule, "title": "Film_1"}, "With one the title too: %s" % [video.captures._naming(rule)])
	video.frame_sequential = true; check(video.captures._naming(rule).packing == "FS3D", "and how the file keeps its eyes")
	video.frame_sequential = false
	video._episode = {"uri": video.local_uri, "type": "Episode", "title": "Pilot", "series_title": "Show", "season_number": 1, "episode_number": 2}
	check(video.captures._naming(rule).title == str(video.shown_title()).replace("/", "_"), "The title is the player's own")
	video.captures.name_rule = rule
	var kept: Dictionary = video.captures._naming(video.captures.name_rule); check(kept.name_rule == rule, "The saved rule")
	video.local_uri = "cloud://hidden115-1/2"
	check(video.captures._naming(rule) == {"source_name": ""}, "No rule names a film that must not be named")
	host.asked.clear(); video.captures.name_examples(rule)
	check(host.asked[0].screenshot.source_name == "Show.S01E02.1080p.mkv" and not JSON.stringify(host.asked).contains("Film"), "nor does the page: it shows an example")
	video.free()

func button(value: Variant, key := Page.KEY) -> Dictionary:
	for each in library._buttons:
		var item: Dictionary = library.choices.targets.get(each.target, {})
		if item.get("key") == key and typeof(item.value) == typeof(value) and item.value == value: return each
	return {}
func target(id: int) -> Dictionary:
	for each in library._buttons: if each.target == id: return each
	return {}
func press(found: Dictionary, what: String) -> void:
	check(not found.is_empty(), "There is " + what)
	if found.is_empty(): return
	var from: Vector3 = found.node.to_global(Vector3(0, 0, 0.4)); var way: Vector3 = -found.node.global_basis.z.normalized()
	check(library.ray_hit(from, way).get("target") == found.target or not found.enabled, "The ray meets " + what)
	library.update_pointer("right_hand", from, way, true); library.press_pointer("right_hand", from, way, true); library.release_pointer("right_hand", from, way, true)
func words() -> String: return " | ".join(library.find_children("*", "Label3D", true, false).filter(func(label): return not label.is_queued_for_deletion() and label.is_visible_in_tree()).map(func(label): return label.text))
func example(kind: String) -> String:
	for label in library.find_children("*", "Label3D", true, false):
		if not label.is_queued_for_deletion() and label.get_meta("example", "") == kind: return label.text
	return ""

func page(modern: bool) -> void:
	var name := "modern: " if modern else "classic: "
	var video := Video.new(); video.platform = Host.new(); var saved: Array = []
	library = Library.new(); library.name_page.captures = video.captures
	library.settings_provider = func(): return {CaptureName.KEY: video.captures.name_rule}
	library.setting_changed.connect(func(key, value): if key == CaptureName.KEY: saved.append(value); video.captures.name_rule = CaptureName.normalize(value))
	root.add_child(library); library.ui_prefs.layout = "modern" if modern else "classic"; library.toggle(); library.set_process(false)
	library.section = Library.Section.SETTINGS; library.tab = Library.VIDEO_TAB; library.settings_page = ""; library.refresh()
	var row := func() -> Dictionary: return library._buttons.filter(func(each): return each.target - 100 in range(library.rows.size()) and library.rows[each.target - 100].get("settings_page") == Page.PAGE).front()
	var open := func() -> void: press(row.call(), "the row")
	check(row.call().size() > 0 and words().contains("Naming rule for screenshots and recordings"), name + "The row itself says which files it names")
	open.call(); var page: RefCounted = library.name_page
	check(library.settings_page == Page.PAGE and page.shown() and words().contains("Between the parts"), name + "The row opens the page")
	check(words().contains("Naming rule for screenshots and recordings") and words().contains("Example"), name + "It says which files it names, and that this is an example")
	check(example("screenshot") == "Show.S01E02.1080p_00-12-34.567.jpg" and example("recording") == "Show.S01E02.1080p_00-12-34.567--00-13-00.000.mkv", name + "An example of both: " + example("recording"))
	check(not button("save").enabled and not button("usual").enabled, name + "Nothing to save or take back yet")
	check(target(Library.RESTART_APP).is_empty() and target(Library.QUIT_APP).is_empty(), name + "Close app does not stand here")
	for index in 4: check(not button(index).is_empty(), name + "Four ready-made ones")

	press(button(1), "a ready-made one"); check(example("screenshot") == "20261231_Show.S01E02.1080p_00-12-34.567.jpg" and button("save").enabled, name + "It is shown at once")
	press(button("-", Page.GAP), "a separator"); check(example("screenshot") == "20261231-Show.S01E02.1080p-00-12-34.567.jpg", name + "The separator as well")
	press(button("name"), "a part that is in it"); check(page.parts == ["date", "time"], name + "It is taken out")
	press(button("layout"), "a part that is not"); press(button("name"), "another"); check(page.parts == ["date", "time", "layout", "name"], name + "They are added at the end")
	check(example("screenshot") == "20261231-00-12-34.567-2D-Show.S01E02.1080p.jpg", name + "In the order they were pressed")
	for part in ["date", "time", "layout", "name"]: press(button(part), part)
	check(page.parts.is_empty() and words().contains("Pick at least one part") and not button("save").enabled, name + "Nothing at all cannot be saved")
	press(button("save"), "Save, dimmed"); check(saved.is_empty() and page.shown(), name + "and is not")
	press(button("usual"), "the default"); check(page.parts == ["name", "time"] and page.gap == "_", name + "Back to the default")

	# Words of one's own.
	press(button("text"), "one's own words"); check(page.form_shown() and page.parts == ["name", "time"], name + "Asked for first")
	if page._context().is_empty():
		for key in [[Page.BASE + 1, "shift"], [Page.KEYS + 10, "q"], [Page.KEYS + 11, "w"], [Page.BASE + 3, "space"], [Page.KEYS, "1"], [Page.KEYS + 1, "2"], [Page.BASE + 4, "backspace"]]: press(target(key[0]), key[1])
		check(page.typed == "Qw 1", name + "Typed: " + page.typed)
	press(target(Page.TAKE), "Done"); check(not page.form_shown() and page.text == "Qw 1" and page.parts == ["name", "time", "text"], name + "Added")
	check(example("screenshot") == "Show.S01E02.1080p_00-12-34.567_Qw 1.jpg", name + "Shown: " + example("screenshot"))
	press(button("text"), "the words"); check(page.parts == ["name", "time"] and page.text == "Qw 1", name + "Taken out, not forgotten")
	press(button("text"), "the words"); check(page.parts == ["name", "time", "text"] and not page.form_shown(), name + "and back without typing")
	press(button("edit"), "the pencil"); check(page.form_shown() and page.typed == "Qw 1", name + "They can be changed")
	press(target(Page.KEYS + 2), "3"); check(library.navigate_back() and not page.form_shown() and page.shown() and page.text == "Qw 1", name + "B leaves them as they were, on the page")
	press(button("edit"), "the pencil"); for i in 4: press(target(Page.BASE + 4), "backspace")
	press(target(Page.TAKE), "Done"); check(page.text.is_empty() and page.parts == ["name", "time"], name + "Emptied, they are out")

	# Kept while the menu is closed, given up with the page, used once saved.
	press(button(2), "a ready-made one"); library.toggle(); library.toggle(); library.section = Library.Section.SETTINGS; library.settings_page = Page.PAGE; library.refresh()
	check(page.parts == ["title", "time"] and saved.is_empty(), name + "A look at the film does not lose it")
	check(library.navigate_back() and library.settings_page.is_empty() and saved.is_empty(), name + "Back saves nothing")
	open.call(); check(page.parts == ["name", "time"], name + "and the page begins with what is in use")
	press(button(3), "a ready-made one"); press(button("save"), "Save")
	check(saved == [{"parts": ["kind", "date", "clock"], "gap": "_", "text": ""}] and library.settings_page.is_empty() and words().contains("Capture type + Date saved + Time saved"), name + "Saved, and told in the row: %s" % [saved])
	open.call(); check(page.parts == ["kind", "date", "clock"] and not button("save").enabled and button("usual").enabled, name + "Opened with it")
	press(button("usual"), "the default"); press(button("save"), "Save"); check(saved.back().is_empty() and video.captures.name_rule.is_empty(), name + "And back to the default")
	# Long names keep both ends.
	open.call(); page.parts = CaptureName.PARTS.duplicate(); page.text = "holiday ".repeat(5).strip_edges(); library.refresh()
	check(example("recording").begins_with("Show") and example("recording").ends_with(".mkv"), name + "Both ends are seen: " + example("recording"))
	# A player that cannot do it has neither row nor page.
	library.settings_provider = func(): return {CaptureName.KEY: null}
	library.refresh(); check(library.settings_page.is_empty() and not library.rows.any(func(each): return each.get("settings_page") == Page.PAGE), name + "Not offered there")
	await process_frame
	library.free(); video.free()
