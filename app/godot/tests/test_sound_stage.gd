extends SceneTree
## Sound that stays where it is while the head turns: which way each kind of picture and room faces, what the
## player is told in a frame, and the switch for it.
const Video := preload("res://scripts/mpv_video_display.gd")
const Main := preload("res://scripts/main.gd")
const Library := preload("res://scripts/library_menu.gd")
const Music := preload("res://scripts/background_audio.gd")
const SoundStage := preload("res://scripts/sound_stage.gd")
const SoundField := preload("res://scripts/sound_field.gd")
const SceneSound := preload("res://scripts/scene_sound.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var turns: Array = []
	func set_mpv_surround(_id: int, _place: String) -> int: return 1
	func set_music_surround(_place: String) -> void: pass
	func set_sound_turn(music: bool, x: float, y: float, z: float, w: float) -> void: turns.append([music, Quaternion(x, y, z, w)])

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

## Where a voice from the middle of the picture is heard, in degrees to the right of the nose and above it.
func voice(turn: Quaternion) -> Vector2:
	var at := turn * Vector3.FORWARD
	return Vector2(rad_to_deg(atan2(at.x, -at.z)), rad_to_deg(asin(clampf(at.y, -1.0, 1.0))))

func near(a: Vector2, b: Vector2) -> bool: return a.distance_to(b) < 0.3

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/sound-field/stage-%d" % Time.get_ticks_usec())
	var host := Host.new()
	var video := Video.new(); root.add_child(video); video.set_process(false); video.platform = host
	var camera := Camera3D.new(); root.add_child(camera); video.view_camera = camera
	var main := Main.new(); main.video = video; main.settings_path = directory.path_join("settings.cfg"); DirAccess.make_dir_recursive_absolute(directory)
	main.display.preview = true
	main._restore_audio_preferences()
	var look := func(left: float, up := 0.0) -> Vector2:
		camera.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(left)) * Basis(Vector3.RIGHT, deg_to_rad(up)), Vector3(0, 1.6, 0))
		main._turn_sound()
		return voice(host.turns.back()[1])

	# A flat picture straight ahead, a little high.
	video.geometry = Geometry.Geometry.FLAT
	video.panel.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6 + 3.0 * tan(deg_to_rad(10)), -3))
	main._turn_sound(); check(host.turns.is_empty(), "Nothing to turn before a film has surround sound")
	video.media.session_id = 4; video.film_sound.send(host, 4)
	check(near(look.call(0.0), Vector2(0, 10)), "Facing the screen: the voice is at the screen")
	check(near(look.call(30.0), Vector2(30, 10)), "Turned left: it stays, now to the right of the nose")
	check(look.call(-50.0).x < -45, "and the other way round")
	check(near(look.call(0.0, 40.0), Vector2(0, -30)), "Looking up leaves it below")
	var sent := host.turns.size(); main._turn_sound(); main._turn_sound()
	check(host.turns.size() == sent, "A head that is still is told once")
	video.panel.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(90)), Vector3(-3, 1.6, 0))
	check(near(look.call(90.0), Vector2.ZERO) and near(look.call(0.0), Vector2(-90, 0)), "Moved to the left: the voices move with the screen")
	video.panel.global_basis *= Basis(Vector3.FORWARD, deg_to_rad(90)); video.screen_rotation = 90.0
	check(near(look.call(90.0), Vector2.ZERO) and (host.turns.back()[1] as Quaternion).angle_to(Quaternion.IDENTITY) < 0.01, "A picture turned on its side does not tip the speakers over")
	video.screen_rotation = 0.0
	# Lying down with the screen on the ceiling: the ring lies around the face, not around the feet.
	video.panel.global_transform = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(90)), Vector3(0, 4.6, 0))
	check(look.call(0.0, 90.0).length() < 0.3 and (host.turns.back()[1] as Quaternion).angle_to(Quaternion.IDENTITY) < 0.01, "Lying down it is the same as sitting up")

	# In a scene the speakers stand upright, whatever the height of the screen.
	video.film_sound.scene = SceneSound.BEACH; video.film_sound.choice = SoundField.SCENE; video.film_sound.send(host, 4)
	video.panel.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 4.6, -3))
	check(near(look.call(20.0), Vector2(20, 0)), "The room does not tilt with the screen")
	# Pictures all around: straight ahead is the middle of the film, not of the room.
	video.film_sound.choice = SoundField.SURROUND; video.film_sound.send(host, 4)
	video.geometry = Geometry.Geometry.HALF_EQUIRECT
	video.panel.global_basis = Basis(Vector3.UP, deg_to_rad(-60))
	check(near(look.call(0.0), Vector2(60, 0)) and near(look.call(-60.0), Vector2.ZERO), "180 and 360 degree films")

	# The switch: the sound goes with the head again, at once and after a restart.
	main._on_setting_changed(SoundStage.KEY, false)
	check(near(look.call(70.0), Vector2.ZERO) and main.settings.get_value("audio", SoundStage.KEY) == false, "Turned off, the sound turns with the head")
	var saved := ConfigFile.new(); saved.load(main.settings_path)
	check(not SoundStage.preference(saved) and SoundStage.preference(ConfigFile.new()), "Remembered, on by default")
	main._on_setting_changed(SoundStage.KEY, true); check(near(look.call(-60.0), Vector2.ZERO) and near(look.call(0.0), Vector2(60, 0)), "and on again")
	video.film_sound.choice = SoundField.STEREO; video.film_sound.send(host, 4); sent = host.turns.size(); camera.rotate_y(1.0); main._turn_sound()
	check(host.turns.size() == sent, "Plain stereo needs nothing")

	# Songs: the attic turns around the viewer, in the other scenes the viewer is moved.
	var music := Music.new(); music.directory = directory; root.add_child(music); music.set_process(false); music.importer.platform = host
	main.background_audio = music; music.sound_field = SoundField.SCENE
	music._native_token = 1; music.paused = false
	main._place_sound("galaxy_concert"); check(near(look.call(25.0), Vector2(25, 0)) and host.turns.back()[0], "Songs at the concert come from its stage")
	music.scene = SceneSound.scene("cinema", "grand_cinema", Vector3(-9.9, 4.73, 5.4))
	check(near(look.call(0.0), Vector2(46.484, 0)), "From the far left of the first row songs come from the screen, to the right")
	var cottage := Node3D.new(); root.add_child(cottage); cottage.global_basis = Basis(Vector3.UP, deg_to_rad(120)); main.cottage = cottage
	main._place_sound("magic_cottage"); check(near(look.call(120.0), Vector2.ZERO), "and in the attic from its own front")
	music.paused = true; sent = host.turns.size(); camera.rotate_y(1.0); main._turn_sound()
	check(host.turns.size() == sent, "A song that is paused needs nothing")
	main.background_audio = null; main.cottage = null

	# One row in the app settings, and only where the player can do it.
	var library := Library.new()
	for value in [null, true]:
		var rows: Array = library._track_language_rows({SoundStage.KEY: value}).filter(func(row): return row.get("key") == SoundStage.KEY)
		check(rows.size() == (0 if value == null else 1) and (value == null or rows[0].value == true), "The row follows support")
	library.free()
	for language in I18n.translated_ids():
		for text in [SoundStage.TITLE, SoundStage.HINT]: check(I18n.texts(language).has(text), "Translated: %s / %s" % [language, text])
	video.media.session_id = 0; music._native_token = 0
	cottage.free(); music.free(); video.free(); camera.free(); main.free()
	print("Sound stage: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
