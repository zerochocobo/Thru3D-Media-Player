extends SceneTree

const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Overlay := preload("res://scripts/playback_status_overlay.gd")
const Fps := preload("res://scripts/fps_overlay.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []
class ListeningPlatform extends RefCounted:
	func set_mpv_listening(_id: int, _value: String) -> bool: return true
	func set_layer_picture_quality(_enabled: bool) -> void: pass

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void: call_deferred("run")

func run() -> void:
	I18n.use("en")
	var main := Main.new()
	var video := Video.new()
	root.add_child(video); video.set_process(false)
	main.video = video
	var menu := Menu.new()
	menu.state_provider = main._menu_state
	root.add_child(menu); menu.set_process(false)
	main.video_menu = menu; main.player_menu = menu
	var fps := Fps.new()
	root.add_child(fps); fps.set_shown(false); fps.set_process(false)
	main.fps_overlay = fps
	var overlay := Overlay.new()
	overlay.source = main._playback_status_sample
	root.add_child(overlay); overlay.set_process(false)
	main.playback_status_overlay = overlay
	video.changed.connect(main._on_video_changed)
	video.media.begin(7); video.media.state = "playing"
	video.local_uri = "smb://fixture/Share/movie.mp4"
	video.requested_play = true; video._waiting_first = false
	video._loading_status = {"remote": true, "phase": "reading", "bytes_per_second": 2300000}
	video.changed.emit()
	check(not overlay.visible and not menu.visible, "Uninterrupted playback has no status or transport")
	var previous_platform = video.platform
	video.platform = ListeningPlatform.new()
	video.media.playback = {"details": {"audio_tracks": [{"id": 1}]}}
	video.listening.enabled = true
	video.listening.report = {"state": "preparing", "phase": "models", "model_progress": 25}
	main._show_player_menu(); menu.refresh_values()
	check(menu._status.visible and menu._status.text.ends_with("25%"), "ASR preparation progress is visible on the playback control bar")
	var status_label := menu._status
	video.listening.report = {"state": "preparing", "phase": "recognition", "buffer_progress": 75}
	menu.refresh_values()
	# Recognition shows its stage, not the audio buffer as a percentage (2026-11-04).
	var recognizing := I18n.t("Recognizing speech…")
	check(menu._status == status_label and menu._status.text == recognizing, "Recognition progress updates without rebuilding the controls")
	check(video.requested_play and video.media.state == "playing", "Preparation feedback preserves video playback and never opens a modal")
	menu.state_provider = func():
		var sample: Dictionary = main._menu_state()
		sample.seek_feedback = {"phase": "done", "alpha": 0.05, "origin_ms": 0, "target_ms": 1000, "delta_ms": 1000}
		return sample
	menu.refresh_values()
	check(menu._status.text.ends_with(recognizing) and is_equal_approx(menu._status.modulate.a, 1.0), "Seek feedback fading never hides active ASR preparation progress")
	menu.state_provider = main._menu_state
	video.listening.set_option("listening_enabled", false); menu.refresh_values()
	check(not menu._status.visible, "Closing listening in its menu immediately clears preparation feedback")
	video.platform = previous_platform; video.media.playback = {}; menu.dismiss()
	for language in I18n.ids():
		I18n.use(language)
		for uri in ["smb://fixture/Share/movie.mp4", "http://127.0.0.1/dlna/movie", "cloud://fixture/movie.mp4", "medialib://fixture/movie"]:
			video.local_uri = uri
			video.media.playback = {"details": {"paused_for_cache": "yes"}}
			video.changed.emit()
			check(not menu.visible and overlay.visible and overlay.text.contains(I18n.t("Buffering…")), "Spontaneous buffering has passive feedback without opening controls: " + language + uri)
			check(overlay.text.contains("2.3 MB/s") and not fps.visible, "Real transfer rate remains visible with FPS disabled")
			video.media.playback = {}; video.changed.emit()
			check(not overlay.visible and overlay.text.is_empty() and not menu.visible, "Recovery clears feedback and preserves hidden controls")
	for language in I18n.ids():
		I18n.use(language)
		video.media.playback = {"narration": {"startup_hold": true}}
		video.changed.emit()
		if Menu.NarrationSettings.FEATURE_ENABLED:
			check(overlay.visible and overlay.text == I18n.t("Preparing narration…") and not menu.visible, "Opening narration preparation has localized passive feedback: " + language)
		else:
			check(not overlay.visible and overlay.text.is_empty(), "Withheld narration never shows a stale preparation status: " + language)
		video.requested_play = false; video.changed.emit()
		check(not overlay.visible, "A user pause hides automatic narration preparation feedback")
		video.requested_play = true
		video.media.playback = {"narration": {"startup_hold": false}}
		video.changed.emit()
		check(not overlay.visible and overlay.text.is_empty(), "Narration readiness or cancellation clears feedback")
	I18n.use("en")
	video.media.playback = {"details": {"paused_for_cache": "yes"}}
	main._show_player_menu(); video.changed.emit()
	check(menu.visible and menu._status.visible and menu._status.text.contains("Buffering") and not overlay.visible, "Visible controls exclusively own loading feedback")
	menu.dismiss(); overlay._process(Overlay.UPDATE_SECONDS)
	check(not menu.visible and overlay.visible, "Dismissing controls during buffering transfers feedback to the overlay")
	fps.set_shown(true); overlay.refresh()
	check(overlay.visible and overlay.position.y < fps.position.y - 0.02, "Status and FPS occupy separate lines")
	fps.set_shown(false); overlay.refresh()
	check(overlay.visible and is_equal_approx(overlay.position.y, fps.position.y), "Status uses the FPS position when FPS is hidden")
	main._show_player_menu(); overlay._process(Overlay.UPDATE_SECONDS)
	# Frame-driven refreshes of the controls are spaced out; let the interval pass.
	main._player_values_due = 0
	video.media.playback = {}; video.changed.emit()
	check(menu.visible and not menu._status.visible and not overlay.visible, "Recovery removes text without dismissing manually opened controls")
	menu.dismiss(); video.media.playback = {"details": {"paused_for_cache": "yes"}}
	video.requested_play = false; video.changed.emit()
	check(not overlay.visible, "User pause is not buffering")
	video.requested_play = true; video.changed.emit()
	check(overlay.visible, "Resuming a starved stream restores feedback")
	main.photo_active = true; overlay._process(Overlay.UPDATE_SECONDS)
	check(not overlay.visible, "Photo viewing hides old video feedback")
	main.photo_active = false
	video.media.begin(8); video.media.state = "playing"; video.changed.emit()
	check(not overlay.visible and overlay.text.is_empty(), "A new session cannot inherit old buffering text")
	video.media.playback = {"details": {"paused_for_cache": "yes"}}
	video.changed.emit(); video.media.state = "failed"; video.media.error = "Network failure"; video.changed.emit()
	check(not overlay.visible, "A real failure replaces the passive loading indicator")
	video.media.begin(9); video._waiting_first = true; video.changed.emit()
	check(overlay.visible and not menu.visible, "Initial network loading also respects hidden controls")
	video.media.close(); video.changed.emit()
	check(not overlay.visible and overlay.text.is_empty(), "Closing playback clears feedback")
	video.media.begin(10); video.media.state = "playing"; video._waiting_first = false; video.requested_play = true
	video.video_layer = preload("res://scripts/video_layer.gd").new(null)
	video.platform = ListeningPlatform.new()
	video.video_layer.bound = true
	video.video_layer._flip = true
	video.video_layer.picture_quality = true
	video.video_layer.copy_cadence = true
	video.picture_quality = true; video.picture_interpolation = true; video._quality_requested = true
	var copy := {"quality": true, "interpolating": true, "output_frames": 100, "between": 60, "sample_ms": 1250}
	video.media.playback = {"details": {"container_fps": "24"}, "layer_copy": copy}
	main._show_player_menu()
	main._next_interpolation_sample = 0; overlay.refresh()
	copy.merge({"output_frames": 172, "between": 108, "sample_ms": 2250}, true)
	main._next_interpolation_sample = 0; overlay.refresh()
	var rate := "Interpolation · Source 24 → Output 72 FPS"
	check(not overlay.visible and main._menu_state().interpolation_caption == rate, "Measured copy output belongs to the open menu")
	video.media.format = {"width":1920, "height":1080}
	copy.merge({"output_width":3840, "output_height":2160, "enlarged":true})
	video._layer_session = true
	menu.refresh_values()
	check(menu._status.text == "1920×1080  24 fps   →   3840×2160  72 fps · Super resolution", "Measured interpolation and what enlarged the film are visible without the FPS overlay")
	var chapter := "A chapter title long enough"
	menu.state_provider = func(): return main._menu_state().merged({"timeline_points": [{"position_ms": 0, "title": chapter}]}, true)
	var room: float = menu.BAR_SEEK
	while menu.text_width(chapter + "     ·     " + menu._video_caption, menu.TEXT_AUX) <= room: chapter += " and on"
	menu.refresh_values()
	if menu.text_width(chapter + "     ·     " + menu._video_sizes, menu.TEXT_AUX) <= room:
		check(menu._status.text.begins_with(chapter) and menu._status.text.ends_with("72 fps"), "Beside a long chapter only the name goes: " + menu._status.text)
	else: check(false, "The chapter fixture leaves no room for the sizes")
	menu.state_provider = main._menu_state
	video._layer_session = false
	menu.dismiss(); overlay.refresh()
	check(overlay.text == rate and overlay.position == Fps.HUD_POSITION and not fps.visible, "Dismissing the player shows the preview at the FPS anchor with the preference off")
	video.panel.visible = true
	fps.set_shown(true); fps.source = main._fps_sample; overlay.refresh(); fps._process(Fps.WINDOW)
	check(not overlay.visible and fps.text.contains(rate) and fps.text.contains("XR "), "Permanent FPS includes the same measurement in one overlay")
	fps.set_shown(false); overlay.refresh()
	check(not overlay.visible, "Switching off constant FPS does not replay the preview")
	video.picture_upscale = Video.Upscale.MAXIMUM
	video.upscale_overloaded = true
	var stopped := "Super resolution stopped"
	main._show_player_menu(); overlay.refresh()
	check(not overlay.visible, "The stop waits behind an open menu")
	menu.dismiss(); overlay.refresh()
	check(overlay.visible and overlay.text == stopped and overlay.position == Fps.HUD_POSITION, "and shows where the interpolation notice does")
	fps.set_shown(true); overlay.refresh()
	check(overlay.text == stopped and overlay.position.y < fps.position.y - 0.02, "beneath the constant FPS readout, which does not name it")
	fps.set_shown(false)
	main.settings.set_value("ui", "show_status_info", false); overlay.refresh()
	check(not overlay.visible, "Status information off hides it")
	main.settings.set_value("ui", "show_status_info", true); overlay.refresh()
	check(overlay.text == stopped, "Status information on returns the rest of it")
	for language in I18n.translated_ids():
		I18n.use(language); overlay.refresh()
		check(overlay.text != stopped and not overlay.text.is_empty(), "The notice is translated: " + language)
	I18n.use("en")
	main.upscale_notice._remaining = 1; OS.delay_msec(5); overlay.refresh()
	check(not overlay.visible, "It goes after its three seconds")
	video.upscale_overloaded = false; video.picture_upscale = Video.Upscale.OFF
	_output_rate(video, main.interpolation_feedback)
	video.platform = previous_platform
	video.changed.disconnect(main._on_video_changed)
	main.free(); overlay.free(); fps.free(); menu.free(); video.free()
	for failure in failures: push_error(failure)
	print("Playback status overlay checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _output_rate(video: Video, feedback: Video.InterpolationFeedback) -> void:
	var now := Time.get_ticks_msec()
	video.control.sequence += 1
	check(video.menu_output_fps(feedback, now) == 0, "Seek invalidates the previous interpolation before the next HUD poll")
	video.picture_interpolation = false
	video.media.playback = {}
	video.media.frame_counter = 10
	check(video.menu_output_fps(feedback, now) == 0, "First observation starts a new window")
	video.media.frame_counter += 24
	check(video.menu_output_fps(feedback, now + 1000) == 24, "Eye buffer counts presented pairs")
	video.media.frame_counter += 2
	check(video.menu_output_fps(feedback, now + 1100) == 24, "Repeated menu refresh reuses the last measurement")
	video.picture_quality = false
	check(video.menu_output_fps(feedback, now + 1110) == 0, "Quality off stops sampling")
	video.picture_quality = true
	check(video.menu_output_fps(feedback, now + 1120) == 0, "Quality on starts a new sample")
	video.media.state = "paused"
	check(video.menu_output_fps(feedback, now + 1200) == 0, "Pause removes the current output rate")
	video.media.state = "playing"
	check(video.menu_output_fps(feedback, now + 1400) == 0, "Resume starts over")
	video._binding.layer = true
	var copy := {"output_frames":100, "drawn":190, "sample_ms":22000}
	video.media.playback = {"layer_copy":copy}
	check(video.menu_output_fps(feedback, now + 2400) == 0, "Changing the output path does not mix counters")
	copy.merge({"output_frames":130, "drawn":262, "sample_ms":23000}, true)
	check(video.menu_output_fps(feedback, now + 3500) == 30, "Native clock and distinct picture count, excluding repeated swaps")
	check(video.menu_output_fps(feedback, now + 5500) == 0, "A frozen snapshot expires")
	var details := {"estimated_frame_number":"321", "vo_frame_drop_count":"3", "observed_monotonic_ns":12000000000}
	video.media.playback = {"details":details}
	check(video.menu_output_fps(feedback, now + 6500) == 0, "Direct surface gets its own window")
	details.merge({"estimated_frame_number":"381", "vo_frame_drop_count":"5", "observed_monotonic_ns":13000000000}, true)
	check(video.menu_output_fps(feedback, now + 7500) == 58, "Direct surface excludes dropped frames")
	video.server_playback.seek_serial += 1
	details.merge({"estimated_frame_number":"900", "observed_monotonic_ns":14000000000}, true)
	check(video.menu_output_fps(feedback, now + 8500) == 0, "A changed seek serial rejects a discontinuity")
	details.paused_for_cache = "yes"
	check(video.menu_output_fps(feedback, now + 9500) == 0, "Buffering does not count")
	video._binding.layer = false
