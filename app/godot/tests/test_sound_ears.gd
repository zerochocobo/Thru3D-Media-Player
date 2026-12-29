extends SceneTree
## Whose ears surround sound is made for: what the player is told and when, the page for comparing them and for
## finding out by pointing, pressed with real rays in both layouts, and that nothing else is heard meanwhile.
const Video := preload("res://scripts/mpv_video_display.gd")
const Main := preload("res://scripts/main.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const Music := preload("res://scripts/background_audio.gd")
const SoundEars := preload("res://scripts/sound_ears.gd")
const EarsTest := preload("res://scripts/sound_ears_test.gd")
const Page := preload("res://scripts/sound_ears_page.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var told: Array = []
	var prepared: Array = []
	var slow := false
	func set_mpv_surround(_id: int, _place: String) -> int: return 1
	func set_music_surround(_place: String) -> void: pass
	func set_sound_turn(_music: bool, _x: float, _y: float, _z: float, _w: float) -> void: pass
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func set_sound_ears(whose: int) -> void: told.append(whose)
	func prepare_sound_ears(whose: int) -> void: prepared.append(whose)
	func take_sound_ears(whose: int) -> PackedByteArray: # Every knock says whose and from where.
		var sound := PackedByteArray()
		if slow or whose not in prepared: return sound
		prepared.erase(whose)
		sound.resize(24 * 8192 * 4)
		for step in 24: sound[step * 8192 * 4] = whose * 24 + step
		return sound

class Old extends RefCounted:
	func set_mpv_surround(_id: int, _place: String) -> int: return 1

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/sound-field/ears-%d" % Time.get_ticks_usec()); DirAccess.make_dir_recursive_absolute(directory)
	# "-- classic", "-- modern" or "-- rest" is a part of it, to run them side by side.
	var parts := ["rest", "classic", "modern"].filter(func(part): return part in OS.get_cmdline_user_args()); var spoken := I18n.language
	I18n.use("en")
	if parts.is_empty() or "rest" in parts: chosen_and_remembered(directory); quiet_meanwhile(directory); rules()
	for modern in [false, true]:
		if parts.is_empty() or ("modern" if modern else "classic") in parts: await page(modern)
	I18n.use(spoken)
	for language in I18n.translated_ids():
		for text in [SoundEars.TITLE, SoundEars.HINT, "Standard", "Ears %d", "Find the right ears for me", "Stop for now"]:
			check(I18n.texts(language).has(text), "Translated: %s / %s" % [language, text])
	print("Sound ears: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func chosen_and_remembered(directory: String) -> void:
	var host := Host.new(); var video := Video.new(); root.add_child(video); video.set_process(false); video.platform = host
	var camera := Camera3D.new(); root.add_child(camera); video.view_camera = camera
	var make := func() -> Node:
		var main := Main.new(); main.video = video; main.settings_path = directory.path_join("settings.cfg"); main.display.preview = true
		main.settings.load(main.settings_path); main._restore_audio_preferences(); return main
	var main: Node = make.call()
	check(main.sound_ears.ears == "standard", "Ordinary ears to begin with")
	main._turn_sound(); video.media.session_id = 4; video.film_sound.send(host, 4); main._turn_sound()
	check(host.told.is_empty(), "Nobody is told about ordinary ears")
	main._on_setting_changed(SoundEars.KEY, "h14"); check(host.told == [4] and main.sound_ears.ears == "h14", "Someone else's")
	main._turn_sound(); main._on_setting_changed(SoundEars.KEY, "h14"); check(host.told == [4], "Told once")
	# Remembered: the next start tells the player as soon as something surrounds, and not before.
	var next: Node = make.call(); check(next.sound_ears.ears == "h14" and host.told.size() == 1, "Remembered, nothing said yet")
	video.media.session_id = 0; next._turn_sound(); check(host.told.size() == 1, "nor without surround sound")
	video.media.session_id = 5; video.film_sound.send(host, 5); next._turn_sound(); next._turn_sound(); check(host.told == [4, 4], "but with it, once")
	next._on_setting_changed(SoundEars.KEY, "standard"); check(host.told.back() == 0, "Back to ordinary ones")
	for wrong in ["", "small", null, 3]: check(SoundEars.normalize(wrong) == "standard", "Unknown: %s" % wrong)
	# An older player cannot do it: no row, nothing told.
	video.platform = Old.new(); check(not SoundEars.supported(video.platform), "Not offered")
	next._on_setting_changed(SoundEars.KEY, "h11"); next._turn_sound()
	var library := Library.new()
	for value in [null, "h11"]:
		var found: Array = library._track_language_rows({SoundEars.KEY: value}).filter(func(row): return row.get("settings_page") == Page.PAGE)
		check(found.size() == (0 if value == null else 1) and (value == null or found[0].detail == "Ears 1"), "The row follows support")
	library.free(); video.media.session_id = 0
	main.free(); next.free(); video.free(); camera.free()

func quiet_meanwhile(directory: String) -> void:
	var video := Video.new(); root.add_child(video); video.set_process(false); video.platform = Host.new()
	var main := Main.new(); main.video = video; main.settings_path = directory.path_join("quiet.cfg"); main.display.preview = true
	var music := Music.new(); music.directory = directory.path_join("music"); root.add_child(music); music.importer.platform = Host.new(); main.background_audio = music
	music.paused = false; music.focused = true
	video.media.session_id = 7; video.media.state = "playing"; video.requested_play = true
	main._on_setting_changed(Page.KEY, true); check(not video.requested_play and music.blocked(), "The film and the songs stop")
	main._on_setting_changed(Page.KEY, false); check(video.requested_play and not music.blocked(), "and go on")
	video.requested_play = false
	main._on_setting_changed(Page.KEY, true); main._on_setting_changed(Page.KEY, false); check(not video.requested_play, "A paused film stays paused")
	video.requested_play = true; main._on_setting_changed(Page.KEY, true); video.media.session_id = 8
	main._on_setting_changed(Page.KEY, false); check(not video.requested_play, "Another film is left alone")
	video.requested_play = true; video.media.state = "ended"
	main._on_setting_changed(Page.KEY, true); main._on_setting_changed(Page.KEY, false); check(main._ears_over == 0, "One that is over does not start again")
	music.paused = true; check(music.allows_scene_music(), "A scene may play its own"); music.set_hushed(true); check(not music.allows_scene_music(), "but not now")
	check(not FileAccess.file_exists(main.settings_path) or not FileAccess.get_file_as_string(main.settings_path).contains(Page.KEY), "Nothing of it is saved")
	video.media.session_id = 0; main.background_audio = null; main.free(); music.free(); video.free()

func rules() -> void:
	check(EarsTest.total() == 28, "28 questions")
	for step in [0, 2, 22]: check(EarsTest.half(step) == "front", "In front: %d" % step)
	for step in [10, 12, 14]: check(EarsTest.half(step) == "behind", "Behind: %d" % step)
	# Someone who hears right with one set only.
	for good in SoundEars.EARS:
		var test := EarsTest.new(); test.start(5); var asked := {}; var fronts := {}; var steps := {}; var last := ""; var runs := 0; var longest := 0
		while test.running() and test.asked < 100:
			var now: Dictionary = test.question.duplicate(); var half := EarsTest.half(now.step)
			asked[now.ears] = asked.get(now.ears, 0) + 1; fronts[now.ears] = fronts.get(now.ears, 0) + int(half == "front"); steps[now.step] = true
			runs = runs + 1 if now.ears == last else 1; longest = maxi(longest, runs); last = now.ears
			check(test.left() == 28 - test.asked, "It knows how many are left")
			test.answer(half if now.ears == good else "behind" if half == "front" else "front")
		check(test.asked == 28 and not test.running() and test.left() == 0, "Asked %d" % test.asked)
		check(test.best == good and test.right("standard") == (8 if good == "standard" else 0) and test.answers("standard") == 8, "Found %s for %s" % [test.best, good])
		check(good == "standard" or (test.rival == good and test.right(good) == 8 and test.ahead()), "The rival is the good one")
		check(asked["standard"] == 8 and asked[test.rival] == 8 and SoundEars.EARS.all(func(each): return fronts[each] * 2 == asked[each]), "Each half the time in front")
		check(steps.keys().all(func(at): return at in [0, 2, 22, 10, 12, 14]) and longest < 8, "Mixed")
	# How clear it has to be: three more right of eight.
	for spec in [[4, 7, true], [5, 7, false], [4, 6, false], [5, 8, true], [6, 8, false], [7, 4, false]]:
		var test := EarsTest.new(); test.start(3); var right := {}
		while test.running():
			var now: Dictionary = test.question; var half := EarsTest.half(now.step); var final: bool = test.asked >= 20
			var wanted: int = spec[0] if now.ears == "standard" else spec[1] if now.ears == "h13" else 0
			var hit: bool = right.get(now.ears, 0) < wanted; right[now.ears] = right.get(now.ears, 0) + int(hit)
			test.answer(half if hit else "unsure" if final else "behind" if half == "front" else "front")
		check(test.rival == "h13" and test.right("standard") == spec[0] and test.right("h13") == spec[1], "Counted: %d and %d" % [test.right("standard"), test.right("h13")])
		check((test.best == "h13") == spec[2] and test.ahead() == (spec[1] > spec[0]), "%d against %d" % [spec[1], spec[0]])
	# Nobody is preferred when all are alike.
	var rivals := {}
	for turn in 60:
		var same := EarsTest.new(); same.start(turn)
		while same.running(): same.answer(EarsTest.half(same.question.step))
		rivals[same.rival] = rivals.get(same.rival, 0) + 1; check(same.best == "standard" and not same.ahead(), "No difference")
	check(rivals.size() == 4 and rivals.values().min() >= 5, "Any of the four may come second: %s" % [rivals])
	# Whoever cannot tell is let go early, and it leaves nothing behind.
	var lost := EarsTest.new(); lost.start(1)
	while lost.running(): lost.answer("unsure")
	check(lost.asked == 12 and lost.lost and lost.best == "standard" and lost.answers("standard") == 0, "Let go after 12")
	lost.start(2); check(not lost.lost and lost.running(), "and may try again")
	var few := EarsTest.new(); few.start(1)
	while few.running(): few.answer("unsure" if few.asked < 8 else "front")
	check(few.asked == 28 and not few.lost, "Eight times is not too often")
	# Again: both count.
	var twice := EarsTest.new()
	for turn in 2:
		twice.start(turn)
		while twice.running(): twice.answer(EarsTest.half(twice.question.step) if twice.question.ears == "h11" else "front")
		check(twice.best == "h11" and twice.answers("standard") == 8 * (turn + 1) and twice.answers("h11") == 8 * (turn + 1) and twice.right("standard") == 4 * (turn + 1) and twice.rounds == turn + 1, "Go %d counts on" % turn)
	twice.clear(); check(twice.answers("h11") == 0 and twice.rounds == 0 and not twice.running(), "Forgotten for someone else")

var library: Node3D
var chosen := "standard"
var field := "surround"
var opened: Array = []

func button(value: Variant) -> Dictionary:
	for each in library._buttons:
		var item: Dictionary = library.choices.targets.get(each.target, {})
		if item.get("key") == Page.KEY and typeof(item.value) == typeof(value) and item.value == value: return each
	return {}

func press(found: Dictionary, what: String) -> bool:
	check(not found.is_empty(), "There is " + what)
	if found.is_empty(): return false
	var from: Vector3 = found.node.to_global(Vector3(0, 0, 0.4)); var way: Vector3 = -found.node.global_basis.z.normalized()
	if library.ray_hit(from, way).get("target") != found.target: return false
	library.update_pointer("right_hand", from, way, true)
	library.press_pointer("right_hand", from, way, true); library.release_pointer("right_hand", from, way, true)
	return true

func knock() -> int: # Whose and from where: the last one heard.
	var speaker: AudioStreamPlayer = library.ears_page._player
	return (speaker.stream as AudioStreamWAV).data[0] if speaker.stream else -1

func wait(seconds: float) -> Array:
	var heard: Array = []
	for at in ceili(seconds / 0.02):
		library.ears_page._player.stream = null
		library.ears_page.tick(0.02)
		if library.ears_page._player.stream: heard.append(knock())
	return heard

func words() -> String: return " | ".join(library.find_children("*", "Label3D", true, false).filter(func(label): return not label.is_queued_for_deletion() and label.is_visible_in_tree()).map(func(label): return label.text))
func lit() -> Array: # What the page shows as chosen or just pressed.
	var pressed := Color(load("res://scripts/ui_theme.gd").color("text"), 1.0)
	return library._buttons.filter(func(each): return library.choices.targets.get(each.target, {}).get("key") == Page.KEY and each.base_color in [library.SELECTED, pressed]).map(func(each): return library.choices.targets[each.target].value)

func page(modern: bool) -> void:
	var name := "modern " if modern else "classic "
	var host := Host.new(); chosen = "standard"; opened = []; var saved: Array = []
	library = Library.new(); library.platform = host; library.settings_provider = func(): return {"sound_ears": chosen, "sound_stays": true, "sound_field": field}
	library.setting_changed.connect(func(key, value):
		if key == SoundEars.KEY: chosen = value; saved.append(value)
		elif key == Page.KEY: opened.append(value)
		elif key == "sound_field": field = value)
	root.add_child(library); library.ui_prefs.layout = "modern" if modern else "classic"; library.toggle(); library.set_process(false)
	library.section = Library.Section.SETTINGS; library.tab = Library.VIDEO_TAB; library.settings_page = "subtitles"; library.refresh()
	var page: RefCounted = library.ears_page
	page.tick(0.02); check(opened.is_empty() and host.prepared.is_empty(), name + "Nothing is worked out before the page is open")
	var row := func() -> Dictionary: return library._buttons.filter(func(each): return each.target - 100 in range(library.rows.size()) and library.rows[each.target - 100].get("settings_page") == Page.PAGE).front()
	press(row.call(), "the row"); check(library.settings_page == Page.PAGE and page.shown(), name + "A row opens the page")
	host.slow = true; page.tick(0.02); press(button("h14"), "a second press on the row"); check(chosen == "standard" and page.mode == Page.HOME, name + "Pressing the row twice does not change the ears")
	check(opened == [true] and host.prepared == [0, 1, 2, 3, 4], name + "All of them are prepared")
	check(wait(1.0).is_empty(), name + "Silent until they are ready"); host.slow = false
	check(wait(3.0).is_empty() and page.mode == Page.HOME, name + "and silent until something is pressed")
	for text in ["Everyone's ears are different", "Find the right ears for me", "Ears of four real people", "Standard", "Ears 1", "Ears 4", "In use"]: check(words().contains(text), name + "It says: " + text)
	check(lit() == ["standard"], name + "The ordinary ones are in use")

	# Choosing for oneself.
	press(button("h12"), "a card"); check(chosen == "h12" and lit() == ["h12"] and words().contains("Now using: Ears 2"), name + "A card is used at once")
	var heard := wait(4.0); check(heard.size() == 12 and heard.slice(0, 12) == [48, 48, 48, 54, 54, 54, 60, 60, 60, 66, 66, 66], name + "In front, right, behind, left: %s" % [heard])
	check(page._dot.visible and page._dot.position.x < library._row_x(), name + "The dot goes with it")
	press(button("h13"), "another card"); heard = wait(0.9); check(chosen == "h13" and heard == [72, 72, 72], name + "Another one starts in front again: %s" % [heard])
	heard = wait(9.0); check(heard.size() == 21 and not page.playing and words().contains("Could you tell front from behind?"), name + "Twice round, then it asks: %d" % heard.size())
	check(wait(5.0).is_empty(), name + "and is silent")
	press(button("h13"), "the same card"); check(wait(0.9).size() == 3 and saved.size() == 2, name + "The same one is heard again and not saved again")
	press(button("replay"), "again"); check(page.playing and wait(0.9).size() == 3 and saved.size() == 2, name + "There is a button for it as well")
	press(button("standard"), "the ordinary ones"); check(chosen == "standard", name + "Back to the ordinary ones")
	press(button("done"), "keep them"); page.tick(0.02); check(library.settings_page == "subtitles" and chosen == "standard", name + "Kept, and back to the settings")
	press(row.call(), "the row"); wait(0.7); opened = [true]

	# The questions.
	press(button("find"), "the main button"); check(page.mode == Page.ASK and page.test.running() and button("h13").is_empty() and page._dot == null, name + "Questions, and nothing tells whose")
	check(not library._buttons.any(func(each): return each.target in [Library.RESTART_APP, Library.QUIT_APP]), name + "Close app does not stand here")
	press(button("front"), "too early"); wait(0.3); check(page._said.is_empty() and page.test.asked == 0, name + "No answer before the first knock"); page._go(Page.ASK)
	for kind in ["front", "behind", "unsure", "again", "stop"]: check(not button(kind).is_empty(), name + "There is " + kind)
	heard = wait(3.0); var right: int = SoundEars.EARS.find(page.test.question.ears) * 24 + page.test.question.step
	check(heard.size() == 6 and heard.all(func(at): return at == right), name + "Three knocks, and again: %s for %d" % [heard, right])
	check(not words().contains("Not sure yet?"), name + "No hint yet"); check(wait(20.0).size() == 12 and words().contains("Not sure yet?"), name + "Then it waits in silence, with a hint")
	press(button("again"), "again"); check(wait(1.2).size() == 3, name + "until asked for more")
	press(button("front"), "an answer"); check(lit() == ["front"] and page.test.asked == 0, name + "The answer lights up")
	press(button("behind"), "another answer"); press(button("again"), "again"); check(lit() == ["front"] and wait(0.2).is_empty(), name + "One answer each")
	wait(0.2); check(page.test.asked == 1 and lit().is_empty() and page.mode == Page.ASK, name + "The next one"); check(words().contains("2 of 28"), name + "It is counted")
	wait(0.3); press(button("unsure"), "can't tell"); wait(0.4); check(page.test.asked == 2, name + "Can't tell is an answer")
	var texts := words(); check(not ["Ears 1", "Ears 2", "Ears 3", "Ears 4", "Standard"].any(func(text): return texts.contains(text)), name + "Nothing tells whose ears")
	# Stopped, in three ways: nothing changes, and it goes on where it was.
	var back := func() -> Dictionary: return library._buttons.filter(func(each): return each.target == Library.BACK).front()
	press(button("stop"), "stop"); check(page.mode == Page.HOME and chosen == "standard" and words().contains("Continue (26 left)"), name + "Stopped: " + words())
	press(button("h14"), "a second press of Stop"); check(chosen == "standard" and page.mode == Page.HOME, name + "Pressing Stop twice does not change the ears"); check(wait(2.0).is_empty(), name + "Silent")
	press(button("find"), "go on"); wait(0.5); press(button("front"), "an answer"); press(back.call(), "back"); wait(0.7); check(words().contains("Continue (25 left)"), name + "An answer just given is not lost")
	press(button("afresh"), "from the beginning"); check(page.mode == Page.ASK and page.test.asked == 0 and page.test.left() == 28, name + "Someone else begins anew")
	for at in 2: wait(0.5); press(button("front"), "an answer"); wait(0.35)
	press(button("stop"), "stop"); wait(0.7)
	press(button("find"), "go on"); press(back.call(), "back"); check(page.mode == Page.HOME and library.settings_page == Page.PAGE, name + "Back is back to the page"); wait(0.7)
	press(button("find"), "go on"); check(library.navigate_back() and page.mode == Page.HOME and library.settings_page == Page.PAGE, name + "and so is the B button"); wait(0.7)
	press(back.call(), "back"); check(library.settings_page == "subtitles", name + "Then to the settings"); page.tick(0.02)
	check(opened == [true, false] and not page._player.playing and page._sounds.is_empty(), name + "Quiet again, and nothing kept in memory")
	press(row.call(), "the row"); page.tick(0.02); check(words().contains("Continue (26 left)"), name + "Opened again, it still knows"); wait(0.7)

	# To the end, for each outcome.
	var answer := func(good: String, start := "find") -> void:
		press(button(start), "go on"); var guard := 0
		while page.mode == Page.ASK and guard < 40:
			guard += 1; wait(0.5); var now: Dictionary = page.test.question; var half: String = EarsTest.half(now.step)
			var hit: bool = now.ears == good or good == "all"
			press(button(half if hit else "unsure" if good == "none" else "behind" if half == "front" else "front"), "an answer"); wait(0.35)
	page.test = EarsTest.new(); answer.call("h13")
	check(page.mode == Page.RESULT and chosen == "h13" and page.test.best == "h13" and lit() == ["h13"] and words().contains("This time you heard better with Ears 3") and words().contains("8 of 8 right") and words().contains("0 of 8 right") and words().contains("Ears 3 · test pick"), name + "Better ones are used and told: " + words())
	press(button("h11"), "one press too many"); check(chosen == "h13" and page.mode == Page.RESULT, name + "The outcome is not missed by pressing once too often")
	check(wait(3.0).is_empty(), name + "without a sound")
	press(button("undo"), "undo"); check(chosen == "standard" and page.mode == Page.HOME and lit() == ["standard"], name + "Undone")
	# Again, with the answers of both: what the test had taken it takes back, and says so.
	answer.call("h13"); wait(0.7); check(chosen == "h13" and page.test.answers("standard") == 8, name + "From the start page it begins anew")
	answer.call("standard", "more"); check(page.test.answers("standard") == 16 and page.test.best == "standard" and chosen == "standard" and words().contains("Changed back to Standard") and words().contains("Over all tests together, Ears 3"), name + "Taken back: " + words())
	wait(0.7); press(button("undo"), "undo"); check(chosen == "h13", name + "or not")
	press(button("h11"), "a card"); page.test = EarsTest.new(); answer.call("all")
	check(chosen == "h11" and page.test.best == "standard" and page.test.rival == "h11" and words().contains("None is clearly better than Standard") and words().contains("You are using Ears 1 and can keep them.") and words().contains("Done, use Ears 1"), name + "What was chosen by hand stays: " + words())
	wait(0.7); press(button("undo"), "switch"); check(chosen == "standard" and page.mode == Page.HOME, name + "Switched on request")
	page.test = EarsTest.new(); answer.call("none"); check(page.test.lost and page.test.asked == 12 and chosen == "standard" and words().contains("That's common") and words().contains("turn up the volume") and button("undo").is_empty(), name + "Someone who cannot tell")
	wait(0.7); press(button("h13"), "a card"); page.test = EarsTest.new(); var changes := saved.size(); answer.call("h13")
	check(chosen == "h13" and saved.size() == changes and words().contains("You are using them already") and button("undo").is_empty(), name + "Already in use")
	wait(0.7); press(button("done"), "done"); page.tick(0.02); check(library.settings_page == "subtitles" and opened.back() == false and chosen == "h13", name + "Done leads back")
	# What a test had put in place of a choice made by hand gives way to that choice, not to the ordinary ones.
	press(row.call(), "the row"); wait(0.7); press(button("h11"), "a card"); answer.call("h14"); check(chosen == "h14", name + "Better than the chosen ones")
	wait(0.7); answer.call("standard", "more"); check(chosen == "h11" and words().contains("Changed back to Ears 1") and not words().contains("can keep them"), name + "Back to what it had replaced: " + words())
	# A test that did not get as far as judging them leaves them alone.
	page.test = EarsTest.new(); page._by_test = "h11"; page._instead = "standard"; wait(0.7); press(button("done"), "done"); page.tick(0.02); press(row.call(), "the row"); wait(0.7)
	answer.call("h12"); check(chosen == "h12", name + "Another one is better"); wait(0.7)
	# Left in the moment after the last answer: told when the page is opened again.
	press(button("undo"), "undo"); page.test = EarsTest.new(); press(button("find"), "begin")
	while page.test.left() > 1: wait(0.5); press(button(EarsTest.half(page.test.question.step) if page.test.question.ears == "h13" else "unsure" if page.test.asked >= 12 else "front"), "an answer"); wait(0.35)
	wait(0.5); press(button("unsure"), "the last answer"); library.toggle(); page.tick(0.02); var now := chosen
	check(page.test.best == "h13" and now != "h13", name + "Nothing is changed unseen")
	library.toggle(); library.section = Library.Section.SETTINGS; library.settings_page = Page.PAGE; library.refresh(); page.tick(0.02)
	check(chosen == "h13" and page.mode == Page.RESULT and words().contains("This time you heard better with Ears 3"), name + "but told on return: " + words())
	wait(0.7); press(button("done"), "done"); page.tick(0.02)
	# Where the choice does nothing, it says so.
	field = "stereo"; press(row.call(), "the row"); wait(0.7); check(words().contains("“Stereo only” is on now") and button("find").is_empty(), name + "Nothing to gain in stereo")
	press(button("surround"), "what helps"); check(field == "surround" and not button("find").is_empty(), name + "One press puts that right"); check(not words().contains("“Stereo only” is on now"), name + "Otherwise not"); press(back.call(), "back"); page.tick(0.02)
	# Closing the menu ends it, whatever is on.
	press(row.call(), "the row"); wait(0.7); press(button("h11"), "a card"); wait(0.5); library.toggle(); page.tick(0.02)
	check(opened.back() == false and not page.playing and not page._player.playing, name + "Closing the menu ends it too")
	await process_frame
	library.free()
