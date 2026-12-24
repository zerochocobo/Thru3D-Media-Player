extends SceneTree
## Space lock (2026-12-02): the immersive sphere's centre stays put while the head moves, position
## and depth / zoom pause without being lost, the radius is frozen, and the compositor gets one
## sphere per eye about the anchor.
const Video := preload("res://scripts/mpv_video_display.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Fixtures := preload("res://tests/test_file_mode_memory.gd")
const SpaceLock := preload("res://scripts/space_lock.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Menu := preload("res://scripts/player_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []

class Dispatch extends "res://scripts/main.gd":
	pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func near(a: Vector3, b: Vector3, tolerance := 0.001) -> bool:
	return a.distance_to(b) < tolerance

func _initialize() -> void: _run.call_deferred()

func _lock_unit() -> void:
	var lock := SpaceLock.new()
	check(is_equal_approx(SpaceLock.clamp_radius(0.2), SpaceLock.MIN_RADIUS) and is_equal_approx(SpaceLock.clamp_radius(20.0), SpaceLock.MAX_RADIUS),
		"Lock distance stays within its range")
	check(is_equal_approx(lock.radius, 1.0), "People in VR video stand about a metre away: the default lock distance")
	lock.capture(Vector3(0, 1.6, 0))
	check(near(lock.centre(Vector3(0.2, 1.6, 0)), Vector3(0, 1.6, 0)), "A lean leaves the centre")
	var walked := Vector3(0, 1.6, -1.0)
	var settled: Vector3 = Vector3.ZERO
	for frame in 300: settled = lock.centre(walked)
	check(near(settled, Vector3(0, 1.6, 0)), "Walking a metre and standing there: the picture never follows")
	check(near(lock.centre(Vector3(0, 1.6, -4.0)), Vector3(0, 1.6, 0)), "Walking out through the picture leaves it where it is")
	lock.radius = 2.5; lock.release(); lock.capture(Vector3.ZERO)
	check(is_equal_approx(lock.radius, 2.5), "Recentering keeps the chosen distance")

## Every eye-buffer video shader shrinks the sphere to the lock distance: the decoder variant once
## did not, and AI passthrough on the eye buffer (Space Pro) stayed unlocked (2026-12-11).
func _shaders_follow_lock() -> void:
	for path in ["res://shaders/video_rvm_pair.gdshader", "res://shaders/video_rvm_pair_oes.gdshader", "res://shaders/video_chroma.gdshaderinc"]:
		var code := FileAccess.get_file_as_string(path)
		check(code.contains("uniform float focus_scale") and code.contains("VERTEX = VERTEX * focus_scale + focus_centre"), "Shader follows the lock distance: " + path)

## Opening AI passthrough may replace the decoder even when both pictures use a layer.
func _alpha_reopens(video: Video, head: Camera3D) -> void:
	var host := preload("res://tests/test_player_menu.gd").Host.new()
	host.revision_id = 8
	video.platform = host
	var layer := Fixtures.HeldLayer.new(null)
	layer.bound = true
	layer._flip = true
	layer._types.equirect = true
	video.video_layer = layer
	video.set_space_lock(true)
	for mask in [true, false]:
		var route := "layer mask" if mask else "eye buffer"
		layer.alpha_blend = mask
		video._layer_alpha_allowed = mask
		head.position += Vector3(0.1, 0.05, 0.0)
		var name := "locked_%d_180_LR.mp4" % int(mask)
		check(video.open_local("file:///" + name, name) and video.geometry == 1 and video._layer_requested, "Open VR180 on a layer for " + route)
		video._apply_geometry()
		var anchor := head.global_position
		check(video.space_lock.anchor == anchor, "Changing movies captures the new head position")
		video._layer_session = true
		video.media.frame_counter = 1
		video._waiting_first = false
		video.turn_view(0.17, -0.09)
		head.position += Vector3(0.12, -0.06, 0.04)
		head.rotate_y(-0.25)
		video._center_on_view()
		var before := video.panel.global_transform
		host.calls.clear()
		video.set_alpha(true)
		check(host.calls.any(func(call): return call[0] == "open") and video.alpha_requested and video._layer_requested == mask, "AI reopens on " + route)
		check(video.space_lock.anchor == anchor and video.panel.global_transform.is_equal_approx(before), "AI keeps the locked VR180 pose on " + route)
		video._layer_session = video._layer_requested
		head.position.x += 0.08
		host.calls.clear()
		video.set_alpha(false)
		video._waiting_first = false
		video.media.frame_counter = 1
		video._thumb_after_ms = -1 # The player waits for cover capture before returning to a layer.
		video._update_layer()
		video._center_on_view()
		check(not video.alpha_requested and video._layer_requested and (mask or host.calls.any(func(call): return call[0] == "open")),
			"Disabling AI returns to the original layer from " + route)
		check(video.space_lock.anchor == anchor and video.panel.global_transform.is_equal_approx(before), "Returning from " + route + " keeps the locked VR180 pose")
		video._reopen_after_context_loss(video.local_uri, name, 0, true)
		check(video.space_lock.anchor == anchor and video.panel.global_transform.is_equal_approx(before), "Graphics recovery keeps the locked pose")
		video.reset_view()
		check(video.space_lock.anchor == head.global_position, "Manual recenter still moves the lock after " + route)

func _run() -> void:
	_lock_unit()
	_shaders_follow_lock()
	Privacy.configure(Privacy.NONE); Privacy.configure_file_settings(Privacy.ALL)
	var path := ProjectSettings.globalize_path("res://../../build/output/space-lock/memory-" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(path)
	var video := Video.new(); root.add_child(video); video.set_process(false)
	video.platform = Fixtures.Host.new(); video.history_enabled = false
	video.mode_memory = Memory.new(path); video.recent_files.directory = path.path_join("recent")
	video.bookmark_store.directory = path.path_join("bookmarks")
	var head := Camera3D.new(); root.add_child(head); head.position = Vector3(2, 1.6, -1)
	video.view_camera = head
	var main := Dispatch.new(); main.video = video; main.display.preview = true
	main.immersive_adjustment_overlay = preload("res://scripts/immersive_adjustment_overlay.gd").new()
	main.immersive_adjustment_overlay.source = main._immersive_adjustment_sample
	root.add_child(main.immersive_adjustment_overlay); main.immersive_adjustment_overlay.set_process(false)
	main.settings_path = path.path_join("settings.cfg")
	check(video.open_local("file:///fixed_180_LR.mp4", "fixed_180_LR.mp4"), "Open VR180 stereo video")
	check(video.geometry != 0 and video.stereo_sbs, "Fixture uses immersive projection")
	check(not main._menu_state().get("space_lock", true), "Space lock starts off")
	video.set_immersive_adjustment("view_zoom", 0.4)
	video.set_immersive_adjustment("view_horizontal", 0.1)
	var saved := Vector3(video.view_horizontal, video.view_vertical, video.view_zoom)
	video._center_on_view()
	var free_centre: Vector3 = video.panel.global_position
	check(not near(free_centre, head.global_position), "Unlocked, position and zoom move the sphere off the head")

	main._on_player_setting("space_lock", true)
	check(video.space_locked_view() and bool(main.settings.get_value("video", "space_lock", false)), "Setting turns the lock on and is saved")
	check(main._menu_state().get("space_lock", false), "Menu state reports the lock")
	video._center_on_view()
	var anchor: Vector3 = head.global_position
	check(near(video.panel.global_position, anchor), "Locked, the sphere's centre is the head's place: offsets suspended")
	check(Vector3(video.view_horizontal, video.view_vertical, video.view_zoom) == saved, "Suspended offsets are kept, not cleared")
	head.position += Vector3(0.2, -0.1, 0.15)
	video._center_on_view()
	check(near(video.panel.global_position, anchor), "Head movement inside the soft range leaves the sphere")
	check(not video.set_immersive_adjustment("view_zoom", 1.0) and is_equal_approx(video.view_zoom, saved.z), "Depth / zoom is refused while locked")
	video.zoom_view(0.5)
	check(is_equal_approx(video.view_zoom, saved.z), "Stick zoom is refused while locked")
	var shape: Vector2 = video.stereo_focus_shape()
	check(is_equal_approx(shape.x, SpaceLock.DEFAULT_RADIUS) and shape.y > 0.0, "Focus off: the default radius, one sphere per eye")
	var focus_before := shape
	video.set_stereo_focus_mode(video.Focus.MANUAL)
	check(video.stereo_focus_shape() == focus_before, "Changing focus while locked keeps the locked radius")
	video.set_stereo_focus_mode(video.Focus.OFF)
	var scale := float(video.material.get_shader_parameter("focus_scale"))
	check(is_equal_approx(scale, SpaceLock.DEFAULT_RADIUS / video.SPHERE_RADIUS), "Eye buffer: the shared sphere shrinks to the lock distance")
	main._on_playback_adjustment("space_lock_distance", 2.5)
	check(is_equal_approx(video.stereo_focus_shape().x, 2.5) and is_equal_approx(float(main.settings.get_value("video", "space_lock_distance", 0.0)), 2.5),
		"The lock distance slider sets the radius at once and is saved")
	check(is_equal_approx(float(main._menu_state().get("space_lock_distance", 0.0)), 2.5), "Menu state reports the lock distance")
	check(is_equal_approx(float(video.material.get_shader_parameter("focus_scale")), 2.5 / video.SPHERE_RADIUS), "Eye buffer follows the new distance")
	video._center_on_view()
	check(near(video.panel.global_position, anchor), "A new distance keeps the anchor")
	main._on_playback_adjustment("space_lock_distance", SpaceLock.DEFAULT_RADIUS)

	# Gauge says locked instead of a value that does not move.
	main._show_immersive_adjustment("view_zoom")
	var sample: Array = main.immersive_sticks.feedback.values()
	check(not sample.is_empty() and sample[0].get("locked", false), "The stick gauge shows the lock")

	# Compositor layers: one per eye about the anchor, at the locked radius, for stereo and mono.
	var origin := Node3D.new(); root.add_child(origin)
	var layer := VideoLayer.new(null)
	for stereo in [true, false]:
		video.stereo_sbs = stereo
		video._center_on_view()
		var values := layer.layer_values(video, origin)
		check(values.size() == 2 * VideoLayer.STRIDE, "Locked %s video: a layer per eye" % ("stereo" if stereo else "mono"))
		if values.size() < 2 * VideoLayer.STRIDE: continue
		var left := Vector3(values[2], values[3], values[4])
		var right := Vector3(values[VideoLayer.STRIDE + 2], values[VideoLayer.STRIDE + 3], values[VideoLayer.STRIDE + 4])
		check(absf(values[13] - SpaceLock.DEFAULT_RADIUS) < 0.001 and absf(values[VideoLayer.STRIDE + 13] - SpaceLock.DEFAULT_RADIUS) < 0.001,
			"Locked layers use the locked radius")
		check(near((left + right) * 0.5, anchor, 0.002) and left.distance_to(right) > 0.03, "Eye spheres sit either side of the anchor")
	video.stereo_sbs = true

	# Recentering re-anchors at the head without clearing the suspended offsets.
	video.reset_view(true)
	video._center_on_view()
	check(near(video.panel.global_position, head.global_position), "Recenter re-anchors where the head is")
	check(Vector3(video.view_horizontal, video.view_vertical, video.view_zoom) == saved, "Recenter keeps the suspended offsets")

	main._on_player_setting("space_lock", false)
	video._center_on_view()
	check(not video.space_locked_view() and not near(video.panel.global_position, head.global_position), "Unlocking restores position and zoom")
	check(video.stereo_focus_shape() == Vector2.ZERO, "Unlocked with focus off: the shared infinite sphere again")
	var unlocked := layer.layer_values(video, origin)
	check(absf(unlocked[13] - video.SPHERE_RADIUS) < 0.001, "Unlocked layers return to the 50 m sphere")
	video.stereo_sbs = false
	check(layer.layer_values(video, origin).size() == VideoLayer.STRIDE, "Unlocked mono returns to one layer")
	video.stereo_sbs = true

	# Bindable toggle: no default key, immersive video only, the status line names the new state.
	var keys: RefCounted = main.controller_bindings
	var action: Dictionary = keys.definition("space_lock_toggle")
	check(action.get("scope", "") == "video_immersive" and keys.bindings("space_lock_toggle").is_empty(), "The toggle starts without a key and belongs to immersive video")
	check(keys.place("space_lock_toggle", keys.bind("left_hand", "ax_button", keys.MODIFIERS), "video_immersive").get("ok", false), "A grip + trigger combination can take the toggle")
	check(main._shortcut_block_reason("space_lock_toggle") == "", "An immersive video accepts the toggle")
	main._execute_shortcut("space_lock_toggle")
	check(video.space_locked_view() and bool(main.settings.get_value("video", "space_lock", false)), "The key turns the lock on and saves it")
	check(main._playback_status_caption().get("caption", "") == I18n.t("Space lock") + "  " + I18n.t("On"), "The status line says the lock is on")
	main._execute_shortcut("space_lock_toggle")
	check(not video.space_lock.enabled and main._playback_status_caption().get("caption", "").ends_with(I18n.t("Off")), "Pressed again, it turns off and says so")
	var projection: int = video.geometry
	video.geometry = 0
	check(main._shortcut_block_reason("space_lock_toggle") != "", "A flat video refuses the toggle")
	main._execute_shortcut("space_lock_toggle")
	check(not video.space_lock.enabled, "Even when executed directly, flat video stays unlocked")
	video.geometry = projection

	# Menu: the row exists on the VR screen page, and the three sliders pause while locked.
	var state := {"has_video": true, "stereo": true, "geometry": 1, "viewing_eye": 0, "space_lock": true,
		"view_horizontal": 10.0, "view_vertical": 0.0, "view_zoom": 40.0, "stereo_horizontal": 0.0, "screen_rotation": 0.0}
	var menu := Menu.new(); menu.state_provider = func(): return state
	root.add_child(menu)
	menu.toggle(); menu.section = 1; menu._adjustment = "screen"; menu.refresh()
	var heading: Dictionary = menu._buttons.filter(func(item): return item.target == Menu.VR_SPACE_LOCK_OFF)[0]
	for target in [Menu.VR_HORIZONTAL, Menu.VR_VERTICAL, Menu.VR_ZOOM]:
		check(menu._adjust_rows.has(target) and not menu._adjust_rows[target].button.enabled, "Locked slider %d is paused" % target)
		var row: Dictionary = menu._adjust_rows[target]
		check(is_instance_valid(row.get("lock_icon")) and row.label.text.is_empty() and not row.knob.visible and not row.fill.visible,
			"Locked slider %d shows a lock beside its name, its value and knob gone" % target)
	var buzzed: Array[String] = []
	menu.space_lock_blocked.connect(func(hand: String): buzzed.append(hand))
	menu._activate(Menu.VR_ZOOM)
	check(buzzed == [""] and heading.base_color == Menu.SELECTED, "Touching a paused slider lights up the space lock switch")
	check(menu._adjust_rows.has(Menu.VR_SPACE_LOCK_DISTANCE) and menu._adjust_rows[Menu.VR_SPACE_LOCK_DISTANCE].button.enabled, "The lock distance is beside its switch and stays adjustable")
	menu.setting_requested.connect(func(key, value): state[key] = value)
	menu._activate(Menu.VR_SPACE_LOCK_OFF)
	check(menu._buttons.any(func(item): return item.target == Menu.VR_SPACE_LOCK_ON), "Unlocked, the switch offers the lock")
	check(menu._adjust_rows[Menu.VR_ZOOM].button.enabled and not menu._adjust_rows[Menu.VR_ZOOM].label.text.is_empty(), "Unlocked, the slider shows its value again")
	menu._activate(Menu.VR_ZOOM)
	check(buzzed.size() == 1, "Unlocked rows do not report the lock")

	# Gauges turned off: a stick push on a paused control still answers with the lock.
	main.settings.set_value("ui", "immersive_adjustment_gauges", false)
	main._on_player_setting("space_lock", true)
	main._show_immersive_adjustment("view_zoom")
	var shown: Array = main._immersive_adjustment_sample()
	check(shown.size() == 1 and shown[0].get("locked", false), "The locked gauge shows even with gauges off")
	main._on_player_setting("space_lock", false)
	main._show_immersive_adjustment("view_zoom")
	check(main._immersive_adjustment_sample().is_empty(), "Unlocked with gauges off, nothing shows")
	main.settings.set_value("ui", "immersive_adjustment_gauges", true)

	_alpha_reopens(video, head)
	main.free()
	for failure in failures: push_error(failure)
	print("space lock: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if failures.size() > 0 else 0)
