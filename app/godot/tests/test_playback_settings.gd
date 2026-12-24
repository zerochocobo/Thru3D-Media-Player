extends SceneTree
const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Library := preload("res://scripts/library_menu.gd")
const Style := preload("res://scripts/subtitle_style.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var sequence := 0
	var cue_text := "第一行\nSecond line"
	func get_mpv_subtitles(_id: int, after: int) -> String:
		sequence = maxi(sequence, after) + 1
		return JSON.stringify({"session_id": 7, "sequence": sequence, "generation": 3, "source_epoch": 2,
			"mpv_source_handle": 55, "command_id": 1, "required_command_id": 1, "track_id": "1",
			"timeline_valid": true, "age_ms": 0, "start_seconds": "1", "end_seconds": "3",
			"position_seconds": "2", "text": cue_text})
	var rates: Array = []
	var alpha_fps: Array = []
	func set_mpv_alpha_fps(fps: int) -> bool:
		alpha_fps.append(fps)
		return true
	var accept := true
	func set_mpv_speed(id: int, rate: float) -> bool:
		if not accept: return false
		rates.append([id, rate])
		return true
	func close_mpv_video(_id: int) -> void: pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func click(menu: Node3D, target: int) -> bool:
	for button in menu._buttons:
		if button.target == target and button.enabled:
			var origin: Vector3 = button.node.to_global(Vector3(0, 0, 1))
			var direction: Vector3 = -button.node.global_basis.z
			menu.press_pointer("right", origin, direction, true)
			menu.release_pointer("right", origin, direction, true)
			return true
	return false

func drag(menu: Node3D, target: int, fraction: float) -> void:
	var button: Dictionary = menu._buttons.filter(func(row): return row.target == target)[0]
	var surface: Node3D = menu._input_surface(target)
	var row: Dictionary = menu._adjust_rows[target]
	var point := Vector3(row.left + row.width * fraction, button.rect.get_center().y, 1)
	menu.press_pointer("right", surface.to_global(point), -surface.global_basis.z, true)
	menu.release_pointer("right", surface.to_global(point), -surface.global_basis.z, true)

func button(menu: Node3D, target: int) -> Dictionary:
	return menu._buttons.filter(func(row): return row.target == target)[0]

func reset_shown(menu: Node3D, target: int) -> bool:
	var reset := button(menu, target)
	return reset.enabled and reset.node.visible

## Opens a page of the screen tab, first leaving the one that is open.
func page(menu: Node3D, target: int) -> bool:
	if menu._expanded_screen_group in menu._group_headers and menu._expanded_screen_group != target and not click(menu, menu._expanded_screen_group): return false
	return target == menu.SCREEN_PLACEMENT_GROUP or click(menu, target)

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var main := Main.new()
	main.settings_path = ProjectSettings.globalize_path("res://../../build/output/playback-settings/settings.cfg")
	DirAccess.make_dir_recursive_absolute(main.settings_path.get_base_dir())
	var video := Video.new()
	root.add_child(video)
	video.set_process(false)
	main.video = video
	var host := Host.new()
	video.platform = host
	video.local_uri = "file:///movie.mp4"
	video.media.begin(7)
	video.media.format = {"width": 1920, "height": 1080}
	video.media.playback = {"details": {"pgs_supported": true, "subtitle_tracks": [{"id": 1, "codec": "subrip"}, {"id": 2, "codec": "hdmv_pgs_subtitle"}]}}
	video.flat_pose = Transform3D(Basis(), Vector3(0, 1.6, -2))
	video._apply_geometry()
	video.panel.visible = true
	var menu := Menu.new()
	menu.state_provider = main._menu_state
	menu.adjustment_requested.connect(main._on_playback_adjustment)
	menu.adjustment_committed.connect(main._save_playback_adjustments)
	menu.setting_requested.connect(main._on_player_setting)
	root.add_child(menu)
	menu.set_process(false)
	main.player_menu = menu
	var camera := Camera3D.new()
	camera.position = Vector3(0, 1.6, 0)
	root.add_child(camera)
	video.view_camera = camera
	main._place_menu(menu)
	var centre: Vector3 = menu.to_global(menu.panel_centre())
	check(menu.global_basis.z.normalized().dot((camera.global_position - centre).normalized()) > 0.99999, "Below-eye menu faces the eye")
	check(centre.is_equal_approx(camera.global_position + Vector3(0, -0.475, -1.4)), "Tilting preserves the transport's default centre")
	menu.toggle()
	check(click(menu, 11) and menu.section == 1 and menu._adjustment.is_empty() and click(menu, Menu.SCREEN_SETTINGS) and menu._adjustment == "screen", "Settings opens Playback; Screen is the second tab")
	check(menu._buttons.any(func(b): return b.target == 102), "The bar stays under the settings popup")
	check(menu._adjust_rows.size() == 2 and menu._adjust_rows[450].key == "screen_distance" and menu._adjust_rows[451].key == "screen_scale" and menu.text_snapshot().contains("Screen size"), "Screen opens on distance and size")
	check(not menu.text_snapshot().contains("Audio track") and not menu.text_snapshot().contains("Subtitles") and not menu.text_snapshot().contains("3D depth"), "Screen panel contains no duplicate controls")
	check(click(menu, Menu.SCREEN_SHAPE_GROUP) and menu._adjust_rows.size() == 2 and menu._adjust_rows[Menu.VIDEO_ASPECT_FACTOR].key == "video_aspect_factor" and menu._adjust_rows[Menu.SCREEN_CURVE_SLIDER].key == "screen_curve", "Shape replaces placement with ratio and curve")
	check(page(menu, Menu.SCREEN_ROTATION_GROUP) and menu._adjust_rows.size() == 1 and menu._adjust_rows.has(452), "Rotation replaces shape")
	check(not reset_shown(menu, Menu.ROTATION_RESET) and not click(menu, Menu.ROTATION_RESET), "Zero rotation hides and disables reset")
	# One switch row: it carries the way out of its present state.
	var grip_row: Rect2 = button(menu, Menu.GRIP_ROTATION_ON).rect
	check(not menu._buttons.any(func(row): return row.target == Menu.GRIP_ROTATION_OFF), "Wrist rotation defaults off")
	check(grip_row.end.y < button(menu, Menu.ROTATION_PRESET).rect.position.y and grip_row.position.y > button(menu, Menu.MIRROR_RESET).rect.end.y, "Wrist rotation sits between the presets and flip controls")
	for language in preload("res://scripts/i18n.gd").ids():
		Menu.I18n.use(language); menu.refresh()
		var title := Menu.I18n.t(Menu.GRIP_ROTATION_TITLE)
		check(menu.text_snapshot().contains(title) and menu.text_width(title, Menu.TEXT_BODY) < button(menu, Menu.GRIP_ROTATION_ON).rect.size.x - 0.14, "Wrist title clears the switch in " + language)
		check(menu.text_width(Menu.I18n.t("Screen rotation"), Menu.TEXT_BODY) < menu._adjust_rows[452].left + 0.51, "Screen rotation title clears its track in " + language)
		check(menu._adjust_rows[452].label.position.x < button(menu, Menu.ROTATION_RESET).rect.position.x, "Fine rotation clears Straighten in " + language)
	check(click(menu, Menu.GRIP_ROTATION_ON) and main._menu_state().grip_rotation and not button(menu, Menu.GRIP_ROTATION_OFF).is_empty(), "Enabling wrist rotation turns its switch at once")
	var grip_saved := ConfigFile.new()
	check(grip_saved.load(main.settings_path) == OK and grip_saved.get_value("ui", "grip_rotation", false), "Wrist rotation is saved as a shared preference")
	video.set_wrist_tilt(-0.26)
	menu.refresh_values()
	check(menu._adjust_rows[452].label.text == "-0.3°" and is_equal_approx(video.screen_rotation, -0.26), "Only the rotation caption rounds to tenths")
	check(click(menu, Menu.GRIP_ROTATION_OFF) and not main._menu_state().grip_rotation, "Wrist rotation can be disabled from the same row")
	video.set_screen_rotation(0)
	menu.refresh_values()
	# Screen size spans 5-3000% on the presets' slider scale.
	check(page(menu, Menu.SCREEN_PLACEMENT_GROUP), "Return to placement to adjust screen size")
	var lowest: float = Video.SCALE_LIMITS.x * 100
	var highest: float = Video.SCALE_LIMITS.y * 100
	for scale in [Video.SCALE_LIMITS.x, 1.5, 3.0, Video.SCALE_LIMITS.y]:
		video.set_screen_scale(scale)
		menu.refresh_values()
		var row: Dictionary = menu._adjust_rows[451]
		var percent: float = scale * 100
		check(is_equal_approx(main._menu_state().screen_scale, percent) and row.label.text == "%d%%" % roundi(percent), "Physical scale, menu state and percentage agree")
		var fraction: float = preload("res://scripts/screen_presets.gd").slider_fraction(percent, Vector3(lowest, highest, 5))
		check(is_equal_approx(row.knob.position.x, row.left + fraction * row.width), "Screen size thumb matches displayed percentage")
	drag(menu, 451, 0)
	check(is_equal_approx(video.screen_scale, Video.SCALE_LIMITS.x) and video.screen_distance == 2, "Minimum screen size changes no distance")
	var size_row: Dictionary = menu._adjust_rows[451]
	check(size_row.label.text == "%d%%" % roundi(lowest) and is_equal_approx(size_row.knob.position.x, size_row.left), "Minimum drag displays the lowest size at the start")
	drag(menu, 451, 1)
	check(is_equal_approx(video.screen_scale, Video.SCALE_LIMITS.y) and is_equal_approx(video._flat.size.x / video._flat.size.y, 16.0 / 9), "Maximum screen size preserves aspect")
	size_row = menu._adjust_rows[451]
	check(size_row.label.text == "%d%%" % roundi(highest) and is_equal_approx(size_row.knob.position.x, size_row.left + size_row.width), "Maximum drag displays the highest size at the end")
	check(page(menu, Menu.SCREEN_ROTATION_GROUP), "Return to rotation to adjust the picture")
	drag(menu, 452, 0.75)
	check(video.screen_rotation == 90 and absf(video.panel.global_basis.x.y) > 0.99, "Rotation slider reaches clockwise 90 degrees")
	check(menu._adjust_rows[452].label.text == "+90°", "Whole-degree labels retain their compact format")
	check(reset_shown(menu, Menu.ROTATION_RESET) and is_equal_approx(button(menu, Menu.ROTATION_RESET).rect.get_center().y, button(menu, 452).rect.get_center().y), "Rotation reset appears on its slider row")
	check(not button(menu, Menu.ROTATION_RESET).rect.intersects(button(menu, 452).rect), "Rotation reset does not overlap slider hit area")
	video.caption.text = "第一行字幕\nSecond subtitle line"
	video.caption.visible = true
	video._place_caption()
	check(video.caption.global_basis.is_equal_approx(Basis.IDENTITY), "Flat subtitle remains horizontal at 90 degrees")
	main._push_screen(1.0)
	check(video.screen_rotation == 90 and video.subtitle_transform().basis.is_equal_approx(Basis.IDENTITY), "Changing distance does not bake or double rotation")
	main._push_screen(-1.0)
	var bottom := video.caption.global_position.y
	main._on_playback_adjustment("subtitle_flat_position", 100)
	video._place_caption()
	check(video.caption.global_position.y > bottom and video.subtitle_position == 0, "Flat position rises without changing VR angle")
	main._on_playback_adjustment("subtitle_size", 200)
	video._place_caption()
	check(video.caption.font_size == 80 and video.caption.outline_size == 16, "Font and outline grow together")
	check(is_equal_approx(video.caption.pixel_size, 0.0016 * video.screen_scale), "Flat text scales with the screen")
	main._save_playback_adjustments()
	var saved := ConfigFile.new()
	check(saved.load(main.settings_path) == OK and saved.get_value("subtitles", "size") == 2 and saved.get_value("subtitles", "flat_position") == 1, "Text size and flat position persist")
	check(click(menu, Menu.ROTATION_RESET) and video.screen_rotation == 0 and is_equal_approx(video.screen_scale, Video.SCALE_LIMITS.y) and video.screen_distance == 2, "Straighten changes only rotation")
	check(not reset_shown(menu, Menu.ROTATION_RESET) and not menu.text_snapshot().contains("Straighten"), "Rotation reset disappears immediately after restoration")
	for geometry in [1, 2, 3]:
		video.geometry = geometry
		video._apply_geometry()
		menu.refresh()
		if not menu._adjust_rows.has(452):
			check(click(menu, Menu.VR_ORIENTATION_GROUP), "Open immersive rotation")
		var immersive_keys: Array = menu._adjust_rows.values().map(func(row): return row.key)
		check(menu._buttons.all(func(b): return b.target not in [Menu.GRIP_ROTATION_ON, Menu.GRIP_ROTATION_OFF]), "Immersive playback omits wrist rotation")
		check(immersive_keys.has("screen_rotation") and not immersive_keys.any(func(key): return key in ["screen_distance", "screen_scale", "video_aspect_factor", "screen_curve"]), "Immersive mode offers rotation and hides flat controls")
		video.turn_view(0.2, 0.1)
		video.zoom_view(0.1)
		var yaw: float = video.view_yaw
		var pitch: float = video.view_pitch
		var zoom: float = video.view_zoom
		video.screen_rotation = 0
		video._apply_geometry()
		video._place_caption()
		var plane: Transform3D = video.material.get_shader_parameter("subtitle_world_to_patch")
		var pose := plane.affine_inverse()
		video.set_screen_rotation(-90)
		menu.refresh_values()
		video._place_caption()
		video._sync_subtitle_surface()
		check(video._subtitle_surface.visible and video._subtitle_surface.global_transform.is_equal_approx(pose), "VR captions keep their pose while the picture rolls")
		check(video._subtitle_surface.mesh is QuadMesh, "VR captions draw only their projection plane, not the whole sphere")
		check(click(menu, Menu.ROTATION_RESET) and video.view_yaw == yaw and video.view_pitch == pitch and video.view_zoom == zoom, "VR straighten preserves direction and zoom")
	video.geometry = 0
	video._apply_geometry()
	menu.refresh()
	check(click(menu, Menu.PLAYBACK_SETTINGS) and not menu.text_snapshot().contains("Eye order"), "Mono playback settings hide eye order")
	check(not menu._adjust_rows.has(454), "Flat video has no Alpha frame rate")
	check(not reset_shown(menu, Menu.SPEED_RESET) and not click(menu, Menu.SPEED_RESET), "Default playback rate hides and disables reset")
	for fraction in [0.0, 1.0]:
		drag(menu, 453, fraction)
		check(is_equal_approx(video.playback_speed, (0.25 if fraction == 0 else 3.0)) and host.rates.back() == [7, video.playback_speed], "Speed slider changes actual bridge rate at endpoint")
		check(reset_shown(menu, Menu.SPEED_RESET), "Non-default rate shows reset while dragging")
	check(is_equal_approx(button(menu, Menu.SPEED_RESET).rect.get_center().y, button(menu, 453).rect.get_center().y) and not button(menu, Menu.SPEED_RESET).rect.intersects(button(menu, 453).rect), "Speed reset shares its row without overlapping the rail")
	check(click(menu, Menu.SPEED_RESET) and video.playback_speed == 1.0 and host.rates.back() == [7, 1.0], "Restore 1x reaches bridge")
	check(not reset_shown(menu, Menu.SPEED_RESET) and not menu.text_snapshot().contains("Restore 1×"), "Speed reset disappears immediately at 1x")
	check(not video.set_playback_speed(NAN) and not video.set_playback_speed(0) and not video.set_playback_speed(3.1), "Invalid rates are rejected")
	host.accept = false
	check(not video.set_playback_speed(2) and video.playback_speed == 1, "Rejected native change leaves displayed rate unchanged")
	main.platform_plugin = host
	video.geometry = 1
	video._apply_geometry()
	menu.refresh()
	check(not menu._adjust_rows.has(454) and menu._buttons.any(func(button): return button.target == menu.ALPHA_GROUP), "Alpha settings have a tab of their own")
	menu._activate(menu.ALPHA_GROUP)
	check(menu._adjust_rows.has(455) and menu._adjust_rows.has(456), "The Alpha tab opens on feather and edge shrink")
	check(click(menu, menu.ALPHA_TUNING) and menu._adjust_rows.has(454) and menu._adjust_rows[454].label.text == "40 FPS", "Its frame rate is one page further")
	drag(menu, 454, 1.0)
	check(host.alpha_fps.back() == 60 and main._menu_state().alpha_fps == 60 and menu._adjust_rows[454].label.text == "60 FPS", "Alpha frame rate reaches the bridge while dragging")
	drag(menu, 454, 0.0)
	var stored := ConfigFile.new()
	check(host.alpha_fps.back() == 10 and stored.load(main.settings_path) == OK and stored.get_value("video", "alpha_fps") == 10, "Alpha frame rate persists on release at the 10 FPS minimum")
	main._apply_alpha_fps(500)
	check(host.alpha_fps.back() == 60, "Alpha frame rate is clamped to 60")
	video.geometry = 0
	video._apply_geometry()
	video.stereo_sbs = true
	menu.refresh()
	check(click(menu, Menu.ALPHA_TUNING) and click(menu, Menu.PLAYBACK_SETTINGS), "The frame-rate page leads back to the tabs")
	check(click(menu, Menu.SETTINGS_TILE + Menu.OPERATIONS[1].find("stereo_view")) and menu._adjustment == "stereo_view"
		and menu._buttons.any(func(b): return b.target == Menu.EYE_SWAP and b.enabled), "Flat native stereo retains accessible eye-order control")
	check(click(menu, 400) and menu._adjustment.is_empty(), "Eye-order panel returns to video settings")
	video.stereo_sbs = false
	click(menu, Menu.SETTINGS_CLOSE)
	# A selected track opens subtitles on its appearance group (preconfiguration).
	check(click(menu, 110) and menu._subtitle_open and menu._subtitle_appearance_open, "Selected subtitles open on their appearance")
	check(menu.choices.sliders.size() == 2 and menu.text_snapshot().contains("Auto-load subtitles"), "Flat CC opens on sync and size with automatic loading")
	check(click(menu, Menu.SUBTITLE_PLACEMENT) and menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_flat_position"), "Flat position is reachable by ray")
	check(click(menu, Menu.SUBTITLE_PLACEMENT) and click(menu, Menu.SUBTITLE_COLORS) and menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_transparency"), "Color section provides transparency")
	video.subtitles.select(2)
	menu.refresh()
	check(menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_pgs_tint") and not menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_style"), "PGS replaces text samples with tint controls")
	video.subtitles.select(1)
	menu.refresh()
	check(menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_style"), "Text controls return despite PGS also being listed")
	var saved_size: float = video.subtitle_size
	check(click(menu, Menu.SUBTITLE_COLORS) and menu._subtitle_section == Menu.SUBTITLE_COMMON and not menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_style") and video.subtitle_size == saved_size, "Leaving the page resets nothing")
	check(click(menu, Menu.SUBTITLE_COLORS) and menu._subtitle_appearance_open and menu._subtitle_section == Menu.SUBTITLE_COLORS and menu.choices.sliders.size() == 1, "Colors open again on their own page")
	check(click(menu, 110) and click(menu, 110) and menu._subtitle_appearance_open and menu._subtitle_section == Menu.SUBTITLE_COLORS and menu.choices.sliders.size() == 1, "Reopening subtitles restores the last detail group")
	check(click(menu, Menu.SUBTITLE_AUTO) and not video.subtitle_auto_load and menu._subtitle_open, "Automatic-loading switch is wired to the player")
	stored.load(main.settings_path)
	check(stored.get_value("subtitles", "auto_load") == false and main._menu_state().subtitle_auto_load == false, "Automatic-loading preference persists and refreshes menu state")
	video.subtitle_auto_load = true; main._restore_subtitle_settings()
	check(not video.subtitle_auto_load, "Automatic-loading preference survives settings reload")
	main._on_player_setting("subtitle_auto_load", true)
	main._on_setting_changed("subtitle_auto_load", false)
	check(not main._menu_state().subtitle_auto_load and not main._library_settings().subtitle_auto_load, "The global and player auto-load switches share state")
	main._on_setting_changed("subtitle_auto_load", true)
	main._on_setting_changed("audio_language", "original")
	main._on_setting_changed("subtitle_language", "zh")
	main._on_setting_changed("subtitle_language_second", "ko")
	main.settings.load(main.settings_path); video.track_preferences = {}; main._apply_track_languages()
	check(main._library_settings().audio_language == "original" and video.track_preferences.subtitle_language == "zh"
		and video.track_preferences.subtitle_language_second == "ko", "Independent startup preferences survive a settings reload")
	# The global and playback panels share the same saved appearance and live renderer.
	var library := Library.new()
	library.settings_provider = main._library_settings
	library.setting_changed.connect(main._on_setting_changed)
	library.setting_previewed.connect(main._on_playback_adjustment)
	root.add_child(library)
	library.toggle(); library.section = Library.Section.SETTINGS; library.tab = Library.VIDEO_TAB; library.refresh()
	library.open_settings_page("subtitles")
	check(library.rows.filter(func(row): return row.get("key", "") == "subtitle_size")[0].value == video.subtitle_size * 100, "Expanded global size reflects playback's current value")
	main._on_setting_changed("subtitle_size", 125)
	main._on_setting_changed("subtitle_eye", 1)
	main._on_player_setting("subtitle_pop_out", 30.0)
	check(main._menu_state().subtitle_eye == 1 and main._library_settings().subtitle_pop_out == 30.0, "Playback and global menus share stereo settings")
	main._on_playback_adjustment("subtitle_pop_out", 45.0)
	check(video.subtitle_pop_out == 45 and main.settings.get_value("subtitles", "pop_out_percent") == 30.0, "A drag previews without saving")
	main._restore_subtitle_settings()
	check(video.subtitle_pop_out == 30.0, "The previous maximum restores unchanged")
	main._on_setting_changed("subtitle_pop_out", 60.0)
	main._on_player_setting("subtitle_eye", 2)
	check(video.subtitle_size == 1.25 and main._menu_state().subtitle_size == 125 and main._library_settings().subtitle_size == 125, "Global and playback size agree")
	library._set_scroll(library.rows.find_custom(func(row): return row.get("key") == "subtitle_style"))
	for preset in Style.PRESETS:
		library.refresh()
		var target := -1
		for id in library.choices.targets:
			if library.choices.targets[id].get("key") == "subtitle_style" and library.choices.targets[id].get("value") == preset.value: target = id
		check(click(library, target) and video.subtitle_style == preset.value, "Ray selects visual style " + preset.value)
		video.caption.visible = true # A shown cue; polling hides it while no playback is ready.
		video._place_caption()
		check(video.caption.modulate == preset.text_color and video.caption.outline_modulate == preset.outline_color and video.caption.outline_size == Style.outline_size(preset, 1.25), "Flat subtitle receives fill and outline " + preset.value)
		for direction in [0, 1]:
			video.geometry = 1; video.subtitle_direction = direction; video._apply_geometry(); video._place_caption()
			check(video.projected_subtitles._style == preset.value and video.projected_subtitles._size == 1.25, "Same immersive cue updates style and size")
			if direction == 0:
				check(video.projected_subtitles.label.get_theme_color("font_color") == preset.text_color and video.projected_subtitles.label.get_theme_color("font_outline_color") == preset.outline_color, "Horizontal projected colors")
			else:
				check(video.projected_subtitles.vertical_text.text_color == preset.text_color and video.projected_subtitles.vertical_text.outline_color == preset.outline_color, "Vertical projected colors")
		video.geometry = 0; video._apply_geometry()
	main._on_player_setting("subtitle_style", "cyan_black")
	# Both real ray menus control one display preference without changing narration.
	video.narration.line = 1
	library.refresh()
	var line_target := -1
	for id in library.choices.targets:
		if library.choices.targets[id].get("key") == "subtitle_line" and library.choices.targets[id].get("value") == 2: line_target = id
	check(click(library, line_target) and video.subtitle_line == 2 and main._menu_state().subtitle_line == 2, "Global ray chooses second display line")
	check(video.narration.line == 1, "Display line selection leaves narration independent")
	menu.refresh()
	if not menu._subtitle_appearance_open: click(menu, Menu.SUBTITLE_APPEARANCE)
	check((menu._subtitle_section == Menu.SUBTITLE_COMMON or click(menu, menu._subtitle_section)), "Return to common subtitle adjustments")
	line_target = -1
	for id in menu.choices.targets.keys():
		if menu.choices.targets[id].get("key") == "subtitle_line" and menu.choices.targets[id].kind == "open": click(menu, id); break
	for id in menu.choices.targets:
		if menu.choices.targets[id].get("key") == "subtitle_line" and menu.choices.targets[id].get("value") == 1: line_target = id
	check(click(menu, line_target) and video.subtitle_line == 1 and main._library_settings().subtitle_line == 1, "Playback ray chooses first display line and updates global state")
	video.media.last_pair = {"session_id": 7, "generation": 3, "source_epoch": 2, "mpv_source_handle": 55}
	for geometry in [0, 1, 2, 3]:
		video.geometry = geometry; video._apply_geometry()
		for direction in [0, 1]:
			video.subtitle_direction = direction
			for line in [0, 1, 2]:
				main._on_player_setting("subtitle_line", line)
				host.cue_text = "第一行\nSecond line"
				video._subtitle_poll_ms = 0; video._poll_subtitles()
				check(video.caption.visible and video.caption.text == [host.cue_text, "第一行", "Second line"][line], "Renderer selects authored line in geometry %d direction %d line %d" % [geometry, direction, line])
				check(video.subtitles.text == host.cue_text, "Display filtering preserves the source cue")
				host.cue_text = "仅有一行 😀"
				video._subtitle_poll_ms = 0; video._poll_subtitles()
				check(video.caption.visible and video.caption.text == host.cue_text, "Single line stays visible for every display selection")
				host.cue_text = ""
				video._subtitle_poll_ms = 0; video._poll_subtitles()
				check(not video.caption.visible, "Cue gap clears the selected line")
	main._on_player_setting("subtitle_line", 2)
	main._save_playback_adjustments()
	var appearance_saved := ConfigFile.new()
	check(appearance_saved.load(main.settings_path) == OK and appearance_saved.get_value("subtitles", "style") == "cyan_black" and appearance_saved.get_value("subtitles", "size") == 1.25, "Style and size persist together")
	video.subtitle_size = 1.0; video.subtitle_style = Style.DEFAULT; video.subtitle_line = 0
	video.subtitle_eye = 0; video.subtitle_pop_out = 0
	main.settings = appearance_saved; main._restore_subtitle_settings()
	check(video.subtitle_eye == 2 and video.subtitle_pop_out == 60.0, "The stereo preferences survive a restart")
	check(video.subtitle_line == 2 and appearance_saved.get_value("subtitles", "line") == 2, "Display line persists and restores")
	check(video.subtitle_size == 1.25 and video.subtitle_style == "cyan_black", "Startup restores the actual saved appearance")
	for old_distance in [10.0, 0.5, 0.1]:
		main.settings.set_value("subtitles", "distance", old_distance)
		main._restore_subtitle_settings()
		var expected_distance: float = minf(old_distance, 5.0)
		check(is_equal_approx(video.subtitle_distance, expected_distance) and is_equal_approx(main._menu_state().subtitle_distance, expected_distance) and is_equal_approx(main._library_settings().subtitle_distance, expected_distance), "Startup and both menus honor 0.1m to 5m test limits")
	main._save_playback_adjustments()
	var distance_saved := ConfigFile.new()
	check(distance_saved.load(main.settings_path) == OK and is_equal_approx(float(distance_saved.get_value("subtitles", "distance")), 0.1), "Nearest test distance persists on save")
	main.settings = distance_saved
	main._restore_subtitle_settings()
	check(is_equal_approx(video.subtitle_distance, 0.1), "Nearest test distance survives reload")
	main.settings.set_value("subtitles", "pop_out_percent", 15.0)
	main._restore_subtitle_settings()
	check(video.subtitle_pop_out == 15.0, "An explicitly saved former default is preserved")
	main.settings.erase_section_key("subtitles", "pop_out_percent")
	main._restore_subtitle_settings()
	check(video.subtitle_pop_out == 30.0, "Missing pop-out preference uses the new default")
	main.settings.set_value("subtitles", "style", {"bad": true}); main.settings.set_value("subtitles", "size", INF)
	main.settings.set_value("subtitles", "line", 99)
	main.settings.set_value("subtitles", "eye", "left"); main.settings.set_value("subtitles", "pop_out_percent", NAN)
	main._restore_subtitle_settings()
	check(video.subtitle_eye == 0 and video.subtitle_pop_out == 30.0, "Invalid stereo settings restore both eyes and default depth")
	check(video.subtitle_line == 0, "Malformed saved display line restores all lines")
	check(video.subtitle_style == Style.DEFAULT and video.subtitle_size == 1.0, "Malformed style and non-finite size return to readable defaults")
	main._on_setting_changed("subtitle_size", 10)
	check(video.subtitle_size == 0.5, "Global size clamps the minimum")
	main._on_setting_changed("subtitle_size", 400)
	check(video.subtitle_size == 2, "Global size clamps the maximum")
	library.free()
	menu.free()
	video.free()
	main.free()
	camera.free()
	for failure in failures: push_error(failure)
	print("Playback settings: %s (%d)" % ["passed" if failures.is_empty() else "failed", checks])
	quit(0 if failures.is_empty() else 1)
