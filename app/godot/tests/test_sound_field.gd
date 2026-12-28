extends SceneTree
## Surround sound: the choice of a video, of all videos and of music, and the three places it is changed.
const Video := preload("res://scripts/mpv_video_display.gd")
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Library := preload("res://scripts/library_menu.gd")
const Music := preload("res://scripts/background_audio.gd")
const MusicMenu := preload("res://scripts/music_menu.gd")
const Memory := preload("res://scripts/file_sound_field_memory.gd")
const SoundField := preload("res://scripts/sound_field.gd")
const SceneSound := preload("res://scripts/scene_sound.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const A := "smb://server/Movies/a.mkv"
const B := "smb://server/Movies/b.mkv"
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var session := 0
	var calls: Array = []
	var serial := 0
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri: String, _start: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool, _depth: bool = false, _tb: bool = false, _exact: bool = false) -> int:
		session += 1; return session
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(id: int, play: bool) -> void: calls.append(["play", id, play])
	func set_mpv_audio(_id: int, _track: int, _volume: float, _muted: bool) -> bool: return true
	func set_mpv_surround(id: int, place: String) -> int:
		calls.append(["surround", id, place]); serial += 1; return serial
	func surround() -> Array: return calls.filter(func(call): return call[0] == "surround")

class Player extends RefCounted:
	var calls: Array = []
	func set_music_surround(place: String) -> void: calls.append(place)

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func report(video: Node, host: Host, extra: Dictionary) -> void:
	video.film_sound.observe({"surround_available": true, "surround_serial": host.serial}.merged(extra, true))

func pick(menu: Node3D, key: String, value: String) -> bool:
	for target in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[target]
		if item.get("key") != key or item.get("value") != value: continue
		var button: Dictionary = menu._buttons.filter(func(b): return b.target == target)[0]
		var point: Vector3 = button.node.global_position + menu.global_basis.z * 0.3
		var pressed: bool = menu.press_pointer("left_hand", point, -menu.global_basis.z, true)
		menu.release_pointer("left_hand", point, -menu.global_basis.z, true)
		return pressed and button.enabled
	return false

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/sound-field/godot-%d" % Time.get_ticks_usec())
	var video := Video.new()
	video.film_sound.memory = Memory.new(directory)
	for store in [video.whisper_memory, video.mode_memory, video.track_memory, video.recent_files, video.subtitle_timing, video.audio_timing]:
		store.directory = directory.path_join("other")
	video.bookmark_store = preload("res://scripts/bookmark_store.gd").new(directory.path_join("bookmarks"))
	root.add_child(video); video.set_process(false)
	var host := Host.new(); video.platform = host
	var main := Main.new(); main.video = video; main.settings_path = directory.path_join("settings.cfg")
	main._restore_audio_preferences()

	# Out of the box tracks with surround channels are put around the viewer; plain stereo sends nothing.
	check(video.film_sound.choice == SoundField.SURROUND and SoundField.preference(ConfigFile.new()) == SoundField.SURROUND, "Virtual surround by default")
	main._on_setting_changed(SoundField.KEY, SoundField.STEREO)
	video.open_local(A, "a.mkv"); video._set_backend_playing(video.media.session_id, true)
	check(video.film_sound.choice == SoundField.STEREO and host.surround().is_empty(), "Stereo only sends nothing")
	report(video, host, {})
	check(video.film_sound.available, "A surround track is recognised")

	# In a video: at once, for this video only, and plain stereo turns it off again.
	main._on_player_setting(SoundField.KEY, SoundField.SURROUND)
	check(host.surround() == [["surround", video.media.session_id, "surround"]], "Turned on in the video playing")
	video.film_sound.send(host, video.media.session_id)
	check(host.surround().size() == 1, "Said once")
	check(main.settings.get_value("audio", SoundField.KEY) == SoundField.STEREO, "A video's choice leaves the app setting alone")
	video.open_local(B, "b.mkv"); video._set_backend_playing(video.media.session_id, true)
	check(video.film_sound.choice == SoundField.STEREO and host.surround().size() == 1, "Another video stays stereo")
	video.open_local(A, "a.mkv"); video._set_backend_playing(video.media.session_id, true)
	check(host.calls.slice(-2) == [["surround", video.media.session_id, "surround"], ["play", video.media.session_id, true]], "Remembered, and set before the first sound")
	video._reopen_at(0, false); video._set_backend_playing(video.media.session_id, true)
	check(host.calls.slice(-2) == [["surround", video.media.session_id, "surround"], ["play", video.media.session_id, true]], "Kept when the player reopens the video by itself")
	main._on_player_setting(SoundField.KEY, SoundField.STEREO)
	check(host.calls.back() == ["surround", video.media.session_id, ""] and video.film_sound.memory.lookup(A).is_empty(), "Stereo only turns it off and forgets the exception")

	# The app setting: every video without a choice of its own, the one playing included.
	main._on_setting_changed(SoundField.KEY, SoundField.SURROUND)
	check(main.settings.get_value("audio", SoundField.KEY) == SoundField.SURROUND, "App setting saved")
	video.open_local(B, "b.mkv"); video._set_backend_playing(video.media.session_id, true)
	check(host.calls[-2] == ["surround", video.media.session_id, "surround"], "Used for a new video")
	main._on_player_setting(SoundField.KEY, SoundField.STEREO)
	check(video.film_sound.memory.lookup(B) == {"choice": SoundField.STEREO}, "Stereo only can be the exception too")
	main._on_setting_changed(SoundField.KEY, SoundField.STEREO)
	main._on_setting_changed(SoundField.KEY, SoundField.SURROUND)
	check(video.film_sound.choice == SoundField.STEREO, "A video's own choice outlasts changes of the app setting")
	var again := Memory.new(directory); again.load_saved()
	check(again.choice(B, SoundField.SURROUND) == SoundField.STEREO and again.choice(A, SoundField.SURROUND) == SoundField.SURROUND, "Survives a restart")
	check(video.film_sound.memory in main._video_file_memories(), "Cleared together with the other per-video settings")
	Privacy.configure_file_settings(Privacy.NONE)
	video.film_sound.memory.forget_key(video.film_sound.memory.entry_key(A))
	video.open_local(A, "a.mkv"); main._on_player_setting(SoundField.KEY, SoundField.STEREO)
	check(video.film_sound.choice == SoundField.STEREO, "Works with per-video memory off")
	Privacy.configure_file_settings(Privacy.ALL)
	check(video.film_sound.memory.lookup(A).is_empty(), "Nothing kept with per-video memory off")

	# Saved or damaged values, a filter that fails, a player without it.
	check(not video.film_sound.memory.remember(A, {"choice": "loud"}) and SoundField.normalize(7) == SoundField.DEFAULT and SoundField.normalize("loud") == SoundField.DEFAULT, "Unknown values fall back to the default")
	main._on_player_setting(SoundField.KEY, SoundField.SURROUND)
	report(video, host, {"surround_error": "surround_filter_unavailable"})
	check(not video.film_sound.error.is_empty() and main._menu_state().surround_error == video.film_sound.error, "A failure reaches the panel")
	main._on_player_setting(SoundField.KEY, SoundField.STEREO)
	check(video.film_sound.error.is_empty(), "and goes with the choice")
	check(main._menu_state()[SoundField.KEY] == SoundField.STEREO, "Panel shows the video's choice")
	video.platform = RefCounted.new()
	check(main._menu_state()[SoundField.KEY] == null, "No row where the player cannot do it")
	video.platform = host

	# Match the scene: the scene's own speakers, the ring where there is none, and a change of scene once.
	var place := func(choice: String) -> String: main._place_sound(choice); video.film_sound.send(host, video.media.session_id); return str(host.surround().back()[2])
	main._place_sound("private_beach"); main._on_player_setting(SoundField.KEY, SoundField.SCENE)
	check(host.surround().back()[2] == SceneSound.describe(SceneSound.BEACH) and video.film_sound.memory.choice(A, SoundField.STEREO) == SoundField.SCENE, "The beach plays from its screen")
	check(place.call("christmas_cabin") == SceneSound.describe(SceneSound.ATTIC), "The cabin follows")
	var told := host.surround().size(); place.call("magic_cottage")
	check(host.surround().size() == told, "One floor plan, nothing to change")
	check(place.call("cinema").contains("room -17") and place.call("galaxy_concert").contains("room -90"), "Cinema and concert")
	check(place.call("") == "surround" and place.call("passthrough") == "surround" and place.call("dark") == "surround", "No room: around the viewer")
	main._on_player_setting(SoundField.KEY, SoundField.SURROUND); told = host.surround().size(); place.call("cinema")
	check(host.surround().size() == told, "Scenes change nothing for the other choices")
	main._on_player_setting(SoundField.KEY, SoundField.STEREO)
	check(host.surround().back()[2] == "", "and plain stereo turns it all off")

	# The sound panel in both layouts, by ray.
	for modern in [false, true]:
		var state := {"has_video": true, "source_uri": A, "audio_available": true, "audio_track_id": -1, "surround_available": true,
			"audio_options": [{"value": -1, "label": "Auto"}, {"value": 1, "label": "English", "suffix": " · 5.1"}, {"value": 0, "label": "Off"}], SoundField.KEY: SoundField.STEREO}
		var menu: Node3D = (load("res://scripts/modern_ui/player.gd") if modern else Menu).new()
		menu.state_provider = func(): return state
		if modern: menu.ui_prefs.layout = "modern"
		var chosen: Array = []
		menu.setting_requested.connect(func(key, value): chosen.append([key, value]); state[key] = value; menu.refresh())
		root.add_child(menu); menu.toggle(); menu._audio_source = A; menu._audio_open = true; menu.refresh()
		var name := "modern" if modern else "classic"
		check(menu.cards.on() == modern, "Drawn in its own layout: " + name)
		check(pick(menu, SoundField.KEY, SoundField.SURROUND) and chosen == [[SoundField.KEY, SoundField.SURROUND]], "Virtual surround by ray: " + name)
		check(pick(menu, SoundField.KEY, SoundField.STEREO) and state[SoundField.KEY] == SoundField.STEREO, "Stereo only by ray: " + name)
		state[SoundField.KEY] = SoundField.SURROUND; state.surround_available = false; menu.refresh()
		check(not pick(menu, SoundField.KEY, SoundField.SURROUND) and chosen.size() == 2, "A stereo track refuses the ring: " + name)
		var lit: Array = menu._buttons.filter(func(b): return menu.choices.targets.get(b.target, {}).get("key") == SoundField.KEY and b.base_color == menu.SELECTED).map(func(b): return menu.choices.targets[b.target].value)
		check(lit == [SoundField.STEREO], "and shows what it plays: " + name)
		check(pick(menu, SoundField.KEY, SoundField.SCENE) and chosen.back()[1] == SoundField.SCENE, "but takes the scene: " + name)
		check(menu._tips.values().has(Menu.I18n.t(SoundField.NEEDS_SURROUND)), "and says why: " + name)
		state[SoundField.KEY] = null; menu.refresh()
		check(menu.choices.targets.values().all(func(item): return item.get("key") != SoundField.KEY), "No row without support: " + name)
		menu.free()

	# App settings: one row under the audio language, in every language.
	var library := Library.new()
	for value in [null, SoundField.SURROUND]:
		var rows: Array = library._track_language_rows({SoundField.KEY: value}).filter(func(row): return row.get("key") == SoundField.KEY)
		check(rows.size() == (0 if value == null else 1) and (value == null or rows[0].value == value), "App settings row follows support")
	library.free()
	for language in Menu.I18n.translated_ids():
		for text in [SoundField.TITLE, SoundField.INFO, SoundField.NEEDS_SURROUND, SoundField.FAILED] + SoundField.choices().map(func(o): return o.label) + SoundField.choices().map(func(o): return o.hint):
			check(Menu.I18n.texts(language).has(text), "Translated: %s / %s" % [language, text])

	# Music has its own.
	var music := Music.new(); var player := Player.new(); music.directory = directory.path_join("music")
	var saved := ConfigFile.new(); music.load_settings(saved); root.add_child(music); music.importer.platform = player
	music._send_sound_field(); music.save_settings(saved)
	check(player.calls == ["surround"] and not saved.has_section_key("audio_player", SoundField.KEY), "Virtual surround for music by default")
	var panel := MusicMenu.new(); panel.audio = music; root.add_child(panel); panel.open(false)
	panel._open_modal("settings"); panel.refresh()
	music.set_scene(SceneSound.CONCERT); check(player.calls.size() == 1, "The ring stays when the scene changes")
	check(pick(panel, SoundField.MUSIC_KEY, SoundField.SCENE) and player.calls.back() == SceneSound.describe(SceneSound.CONCERT), "Music settings by ray")
	music.set_scene(""); check(player.calls.back() == "surround", "Music leaves the scene")
	check(pick(panel, SoundField.MUSIC_KEY, SoundField.STEREO) and player.calls.back() == "", "Stereo only turns it off for music")
	music.save_settings(saved)
	var next := Music.new(); next.load_settings(saved); next.importer.platform = Player.new(); next._send_sound_field()
	check(next.sound_field == SoundField.STEREO and next.importer.platform.calls.is_empty(), "Music choice survives a restart")
	music.importer.platform = null; panel.refresh()
	check(panel.choices.targets.values().all(func(item): return item.get("key") != SoundField.MUSIC_KEY), "No music row without support")
	next.free(); panel.free(); music.free(); video.free(); main.free()
	print("Sound field: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
