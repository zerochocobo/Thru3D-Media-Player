extends SceneTree
## Super resolution the headset cannot carry stops for the video (PICO 4): the slow seconds
## it takes, what resets them, what the copy is then told, the retry and the menu row.
const Grade := preload("res://scripts/color_grade.gd")
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const I18n := preload("res://scripts/i18n.gd")
var failures: Array[String] = []
class NoticePlatform extends RefCounted:
	func set_layer_picture_quality(_enabled: bool) -> void: pass
func check(value: bool, message: String) -> void:
	if not value: failures.append(message)
func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	_load()
	_lock_for_all()
	_press()
	_menu()
	print("upscale overload tests: %d failures" % failures.size())
	for failure in failures: print("  " + failure)
	quit(1 if not failures.is_empty() else 0)

## A 1080 x 1920 file enlarged by the layer copy, playing.
func _enlarging() -> Node:
	var video := Video.new()
	video.local_uri = "file:///portrait.mp4"
	video.media.begin(1)
	video.requested_play = true; video.media.state = "playing"
	video.picture_quality = true; video.picture_upscale = Video.Upscale.MAXIMUM
	video._layer_session = true
	video.media.format = {"width": 1080, "height": 1920}
	video.media.playback = {"layer_copy": {"quality": true, "output_width": 1728, "output_height": 3840, "enlarged": true}}
	return video

func _seconds(video: Node, from_ms: int, count: int, fps: float) -> void:
	for second in count: video.check_upscale_load(from_ms + 1000 * second, 72.0, fps)

func _load() -> void:
	var video := _enlarging()
	check(video._picture_values()[13] == float(Video.Upscale.MAXIMUM), "The copy is asked to enlarge")
	_seconds(video, 1000, Video.UPSCALE_SLOW_SECONDS - 1, 20.0)
	check(not video.upscale_overloaded, "A few slow seconds (a seek, a menu opening) leave it on")
	video.check_upscale_load(1000 * (Video.UPSCALE_SLOW_SECONDS - 1) + 500, 72.0, 20.0)
	check(not video.upscale_overloaded, "It looks once a second, not every frame")
	video.check_upscale_load(1000 * Video.UPSCALE_SLOW_SECONDS + 1000, 72.0, 20.0)
	check(video.upscale_overloaded and video.picture_upscale_blocker() == "load", "Slow seconds in a row stop it")
	var layer: Variant = video.video_layer
	video.platform = NoticePlatform.new()
	video.video_layer = preload("res://scripts/video_layer.gd").new(null)
	video.video_layer.bound = true; video.video_layer._flip = true; video.video_layer.picture_quality = true
	check(video.picture_quality_available() and video.upscale_stopped(), "The stop is there to be told")
	video.picture_quality = false
	check(not video.upscale_stopped(), "but not with the mode off")
	video.picture_quality = true; video.picture_upscale = Video.Upscale.OFF
	check(not video.upscale_stopped(), "nor with super resolution turned off")
	video.picture_upscale = Video.Upscale.MAXIMUM
	video.video_layer = layer; video.platform = null
	check(video._picture_values()[13] == 0.0, "The copy then shows the picture at its own size")
	check(video.picture_upscale == Video.Upscale.MAXIMUM, "The level chosen stays as it was, for the next video")
	check(video.picture_diagnostic().begins_with("on up2:load"), "The exported log says it stopped")
	video.set_upscale_lock(true)
	check(video.picture_upscale_locked and not video.upscale_overloaded and video._picture_values()[13] == 2.0, "Lock resumes the stopped level")
	check(not video.picture_snapshot().has("picture_upscale_locked"), "A film's look does not carry the lock")
	_seconds(video, 10000, 10, 20.0)
	check(not video.upscale_overloaded, "Lock tolerates sustained dropped frames")
	video.set_upscale_lock(false)
	_seconds(video, 20000, Video.UPSCALE_SLOW_SECONDS, 20.0)
	check(video.upscale_overloaded, "Protection resumes after unlocking")
	video.retry_upscale()
	check(not video.upscale_overloaded and video._picture_values()[13] == float(Video.Upscale.MAXIMUM), "Choosing a level again tries once more")
	video.free()

	video = _enlarging()
	_seconds(video, 1000, Video.UPSCALE_SLOW_SECONDS - 1, 20.0)
	video.check_upscale_load(1000 * Video.UPSCALE_SLOW_SECONDS, 72.0, 70.0)
	_seconds(video, 1000 * Video.UPSCALE_SLOW_SECONDS + 1000, Video.UPSCALE_SLOW_SECONDS - 1, 20.0)
	check(not video.upscale_overloaded, "A second at full rate starts the count again")
	_seconds(video, 20000, Video.UPSCALE_SLOW_SECONDS * 2, 70.0)
	check(not video.upscale_overloaded, "A headset that keeps up keeps it")
	_seconds(video, 40000, Video.UPSCALE_SLOW_SECONDS * 2, 54.5)
	check(not video.upscale_overloaded, "Three quarters of the refresh rate counts as keeping up")
	video.media.state = "paused"
	_seconds(video, 60000, Video.UPSCALE_SLOW_SECONDS * 2, 20.0)
	check(not video.upscale_overloaded, "A paused picture is not judged")
	video.media.state = "playing"
	video.media.playback = {"layer_copy": {"quality": true, "output_width": 1080, "output_height": 1920, "enlarged": false}}
	_seconds(video, 80000, Video.UPSCALE_SLOW_SECONDS * 2, 20.0)
	check(not video.upscale_overloaded, "Nor one super resolution does not enlarge: the load is something else's")
	video.media.playback = {"layer_copy": {"quality": true, "output_width": 1728, "output_height": 3840, "enlarged": true}}
	video.picture_upscale = Video.Upscale.OFF
	_seconds(video, 100000, Video.UPSCALE_SLOW_SECONDS * 2, 20.0)
	check(not video.upscale_overloaded, "Nor with super resolution off")
	video.free()

## One switch for every video: another film's look, saved or not, leaves it as the user set it.
func _lock_for_all() -> void:
	var memory := Video.PictureMemory.new()
	var video := _enlarging()
	var told := []
	video.upscale_lock_changed.connect(func(locked: bool) -> void: told.append(locked))
	var settings := ConfigFile.new()
	video.load_picture_preferences(settings)
	check(not video.picture_upscale_locked, "Off until the user turns it on")
	var look := memory.clean(_enlarging_look(video))
	video.set_upscale_lock(true)
	check(told == [true], "The settings are told to keep it: %s" % [told])
	var films := [look, video.picture_defaults, look]
	for index in films.size():
		video.local_uri = "file:///film-%d.mp4" % index
		video._apply_picture(films[index])
		check(video.picture_upscale_locked, "Another film keeps the lock")
	video.requested_play = true
	_seconds(video, 10000, Video.UPSCALE_SLOW_SECONDS * 3, 20.0)
	check(not video.upscale_overloaded and video._picture_values()[13] == 2.0, "and its super resolution stays through dropped frames")
	video.free()

	# After a restart, from the settings.
	settings.set_value("video", Video.UPSCALE_LOCK_KEY, true)
	video = _enlarging()
	video.load_picture_preferences(settings)
	check(video.picture_upscale_locked, "Kept over a restart")
	video.free()

	# 0.20.12 and 0.20.13 saved the lock with the film.
	var old := look.duplicate(true)
	old["picture_upscale_locked"] = true
	check(memory.clean(old).get("picture_upscale_locked", false), "A film's own lock from before is still read")
	old["picture_upscale_locked"] = "yes"
	check(not memory.clean(old).is_empty() and not memory.clean(old).has("picture_upscale_locked"), "A malformed one costs only itself")
	old["picture_upscale_locked"] = false
	check(not memory.clean(old).has("picture_upscale_locked"), "An unlocked one says nothing")
	old["picture_upscale_locked"] = true
	video = _enlarging()
	told = []
	video.upscale_lock_changed.connect(func(locked: bool) -> void: told.append(locked))
	video.load_picture_preferences(ConfigFile.new())
	video._apply_picture(memory.clean(old))
	video._apply_picture(memory.clean(old))
	check(video.picture_upscale_locked and told == [true], "It turns the lock on for every video, once: %s" % [told])
	video.set_upscale_lock(false)
	video._apply_picture(memory.clean(old))
	check(not video.picture_upscale_locked, "but not again once the user has turned that off")
	video.free()
	settings.set_value("video", Video.UPSCALE_LOCK_KEY, false)
	video = _enlarging()
	video.load_picture_preferences(settings)
	video._apply_picture(memory.clean(old))
	check(not video.picture_upscale_locked, "nor after a restart")
	video.free()

func _enlarging_look(video: Node) -> Dictionary:
	var look: Dictionary = video.picture_snapshot()
	look.picture_quality = true; look.picture_upscale = Video.Upscale.MAXIMUM
	return look

## The row pressed with the ray, through the app into the settings file, and read back by the next start.
func _press() -> void:
	const PATH := "user://test_upscale_lock.cfg"
	I18n.use("zh")
	var main := Main.new()
	main.settings_path = PATH
	var video := _enlarging()
	main.video = video
	video.upscale_lock_changed.connect(main._on_upscale_lock_changed)
	var menu := Menu.new()
	main.player_menu = menu
	menu.state_provider = func(): return {"has_video": true, "picture_quality_supported": true, "picture_quality_available": true,
		"picture_quality": true, "picture_upscale": video.picture_upscale, "picture_upscale_available": true,
		"picture_upscale_locked": video.picture_upscale_locked, "picture_upscale_blocker": video.picture_upscale_blocker(),
		"picture_upscale_sizes": {"source": Vector2i(1080, 1920), "moderate": Vector2i(1728, 3840), "maximum": Vector2i(1728, 3840), "vr": false}}
	menu.setting_requested.connect(main._on_player_setting)
	root.add_child(menu)
	menu.toggle()
	menu._open_picture_controls()
	var press := func() -> void:
		var button: Dictionary = menu._buttons.filter(func(b): return menu.choices.targets.get(b.target, {}).get("key") == "picture_upscale_locked")[0]
		check("所有视频" in menu._tips[button.target], "The hint says it is for every video: " + menu._tips[button.target])
		var origin: Vector3 = button.node.global_position + menu.global_basis.z * 0.2
		menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
		menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
		menu.refresh_values()
	for expected in [true, false, true]:
		press.call()
		var stored := ConfigFile.new()
		stored.load(PATH)
		check(video.picture_upscale_locked == expected and stored.get_value("video", Video.UPSCALE_LOCK_KEY, null) == expected,
			"One press switches it to %s and saves that" % expected)
		var next := Video.new()
		next.load_picture_preferences(stored)
		check(next.picture_upscale_locked == expected, "The next start reads it back")
		next.free()
	DirAccess.remove_absolute(PATH)
	I18n.use("en")
	menu.free()
	video.free()
	main.free()

func _menu() -> void:
	I18n.use("en")
	var menu := Menu.new()
	var state := {"has_video": true, "layer_available": true, "grade_on_layer": true,
		"picture_quality_supported": true, "picture_quality_available": true, "picture_quality": true, "picture_sharpness": 50.0,
		"grade_curves_locked": false, "grade_values": Grade.DEFAULTS.duplicate(), "color_grade": {"preset": "Custom"},
		"picture_upscale": 2, "picture_upscale_available": true, "picture_upscale_blocker": "",
		"picture_upscale_sizes": {"source": Vector2i(1080, 1920), "moderate": Vector2i(1728, 3840), "maximum": Vector2i(1728, 3840), "vr": false},
		"picture_interpolation": false, "picture_interpolation_blocker": ""}
	menu.state_provider = func(): return state
	root.add_child(menu)
	menu.toggle()
	menu._open_picture_controls()
	var option := func(value: int) -> Dictionary:
		return menu._buttons.filter(func(button): var target: Dictionary = menu.choices.targets.get(button.target, {}); return target.get("key", "") == "picture_upscale" and int(target.get("value", -1)) == value)[0]
	var chosen := func(value: int) -> bool: return option.call(value).base_color == menu.SELECTED
	check(chosen.call(2), "The level chosen shows while it runs")
	state.picture_upscale_blocker = "load"
	menu.refresh()
	check(chosen.call(0) and not chosen.call(2), "Stopped for the load, the row shows off")
	check(option.call(2).enabled and menu._tips[option.call(2).target] == Menu.PICTURE_UPSCALE_STOPPED, "and stays open to try again, saying why")
	var locks := menu._buttons.filter(func(b): return menu.choices.targets.get(b.target, {}).get("key") == "picture_upscale_locked")
	check(locks.size() == 1 and locks[0].enabled, "Lock is available even after an automatic stop")
	for language in I18n.translated_ids():
		I18n.use(language)
		check(I18n.t(Menu.PICTURE_UPSCALE_STOPPED) != Menu.PICTURE_UPSCALE_STOPPED, language + " has the stopped hint")
	I18n.use("en")
	menu.queue_free()
