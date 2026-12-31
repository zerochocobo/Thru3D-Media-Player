extends SceneTree
## Picture quality mode: gamma and saturation wait for the mode, and the menu shows that.
const Grade := preload("res://scripts/color_grade.gd")
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const I18n := preload("res://scripts/i18n.gd")
const Qiyu := preload("res://scripts/qiyu_controller.gd")
var failures: Array[String] = []
func check(value: bool, message: String) -> void:
	if not value: failures.append(message)
func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	_perspective_probe()
	for layout in [Menu, preload("res://scripts/modern_ui/player.gd")]:
		_perspective_controls(layout.new())
	_alpha_blockers()
	_sharp_display()
	var grade := Grade.new()
	check(not grade.uses_curves(), "A fresh grade uses no gamma or saturation")
	grade.adjust("contrast", 1.2)
	check(not grade.uses_curves() and not grade.linear_terms().is_empty(), "Contrast alone stays linear")
	grade.adjust("saturation", 1.4)
	grade.adjust("gamma", 0.8)
	check(grade.uses_curves() and grade.linear_terms().is_empty(), "Gamma and saturation are not linear")
	grade.curves_locked = true
	check(is_equal_approx(grade.values().saturation, 1.0) and is_equal_approx(grade.values().gamma, 1.0), "Locked curves have no effect")
	check(is_equal_approx(grade.values().contrast, 1.2), "Locking keeps the linear controls")
	check(is_equal_approx(grade.values(true).saturation, 1.4) and is_equal_approx(grade.values(true).gamma, 0.8), "Locked curves keep their saved values")
	check(not grade.linear_terms().is_empty(), "A locked grade fits the compositor layer")
	check(grade.uses_curves(), "The saved look still counts as using curves while locked")
	grade.curves_locked = false
	check(is_equal_approx(grade.values().saturation, 1.4), "Unlocking restores the curves")
	var saved := Grade.new()
	saved.restore(grade.snapshot())
	check(saved.uses_curves(), "A restored look reports its curves")
	saved.select("Warm")
	check(not saved.uses_curves(), "Presets use no curves")
	saved.curves_locked = true
	saved.adjust("exposure", 0.5)
	check(is_equal_approx(saved.custom.temperature, 4000.0), "The first edit while locked starts from the preset")

	const Display := Video
	check(Display.upscale_size(Vector2i(1280, 720), 0, 1, 1, Display.Upscale.MODERATE) == Vector2i(2560, 1440), "Moderate stops at twice the size")
	check(Display.upscale_size(Vector2i(4096, 2048), 1, 2, 1, Display.Upscale.MODERATE) == Vector2i(5760, 2880), "Moderate equals maximum within twice the size")
	check(Display.upscale_size(Vector2i(1280, 720), 0, 1, 1, Display.Upscale.OFF) == Vector2i(1280, 720), "Off enlarges nothing")
	for case in [
			[Vector2i(1920, 1080), 0, 1, 1, Vector2i(3840, 2160), "1080p becomes 4K"],
			[Vector2i(1280, 720), 0, 1, 1, Vector2i(3840, 2160), "720p becomes 4K"],
			[Vector2i(2560, 1080), 0, 1, 1, Vector2i(3840, 1620), "A 21:9 picture keeps its shape"],
			[Vector2i(1080, 1920), 0, 1, 1, Vector2i(2160, 3840), "A portrait picture becomes an upright 4K"],
			[Vector2i(3840, 2160), 0, 1, 1, Vector2i(3840, 2160), "4K stays"],
			[Vector2i(3840, 1080), 0, 2, 1, Vector2i(7680, 2160), "Each eye of a full side-by-side 3D picture becomes 4K"],
			[Vector2i(4096, 2048), 1, 2, 1, Vector2i(5760, 2880), "4K VR180 becomes 6K"],
			[Vector2i(5760, 2880), 1, 2, 1, Vector2i(5760, 2880), "6K VR180 stays"],
			[Vector2i(8192, 4096), 1, 2, 1, Vector2i(8192, 4096), "8K VR180 stays"],
			[Vector2i(3840, 1920), 2, 1, 1, Vector2i(5760, 2880), "A 4K 360 picture becomes 6K"],
			[Vector2i(3840, 3840), 2, 1, 2, Vector2i(5760, 5760), "Each eye of a top-bottom 360 picture becomes 6K"],
			[Vector2i(5760, 5760), 2, 1, 2, Vector2i(5760, 5760), "A 6K top-bottom 360 picture stays"],
			[Vector2i(3840, 3840), 0, 1, 1, Vector2i(3840, 3840), "The same 3840 x 3840 file played flat stays"],
			[Vector2i(3840, 3840), 0, 1, 2, Vector2i(3840, 3840), "Played as flat top-bottom 3D it stays"],
			[Vector2i(3840, 3840), 1, 1, 2, Vector2i(3840, 3840), "Played as VR180 top-bottom it stays"],
			[Vector2i(3840, 3840), 2, 1, 1, Vector2i(3840, 3840), "Played as one-eyed 360 it stays"],
			[Vector2i(0, 0), 0, 1, 1, Vector2i(0, 0), "An unknown size stays unknown"]]:
		var size: Vector2i = Display.upscale_size(case[0], case[1], case[2], case[3])
		check(size == case[4], "%s (got %s)" % [case[5], size])
	var four_three: Vector2i = Display.upscale_size(Vector2i(1440, 1080), 0, 1, 1)
	check(absf(four_three.x * four_three.y - 3840.0 * 2160.0) < 3840.0 * 2160.0 * 0.01 and four_three.x < 3840, "A 4:3 picture gets 4K's pixels, not its width")
	# The layer copy's output cap (Quest 2, memory saver): enlarged up to it, not dropped past it.
	check(Display.upscale_size(Vector2i(1920, 960), 1, 2, 1, Display.Upscale.MAXIMUM, 4096) == Vector2i(4096, 2048), "A 2K VR180 picture stops at the cap")
	check(Display.upscale_size(Vector2i(4096, 2048), 1, 2, 1, Display.Upscale.MAXIMUM, 4096) == Vector2i(4096, 2048), "4K VR180 under a 4096 cap is not enlarged")
	check(Display.upscale_size(Vector2i(3840, 1920), 1, 2, 1, Display.Upscale.MAXIMUM, 4096) == Vector2i(3840, 1920), "Less than the smallest worthwhile step under the cap is no enlargement")
	check(Display.upscale_size(Vector2i(1920, 1080), 0, 1, 1, Display.Upscale.MAXIMUM, 4096) == Vector2i(3840, 2160), "1080p reaches 4K within the cap")
	_picture_memory()
	_web_picture_memory()
	I18n.use("en")
	var menu := Menu.new()
	var state := {"has_video": true, "geometry": 1, "stereo": true, "layer_available": true, "grade_on_layer": true,
		"picture_quality_supported": true, "picture_quality_available": true, "picture_quality": false, "picture_sharpness": 50.0,
		"grade_curves_locked": true, "grade_values": Grade.DEFAULTS.duplicate(), "color_grade": {"preset": "Custom"},
		"picture_inherit_available": true}
	menu.state_provider = func(): return state
	menu.setting_requested.connect(func(key: String, value: Variant):
		if key == "reuse_last_picture": state.reuse_last_picture = value
		if key == "clear_current_picture": state.picture_clear_available = false)
	root.add_child(menu)
	menu.toggle()
	for capture_shown in [false, true]:
		for disc_shown in [false, true]:
			state.capture = {"available": capture_shown}
			state.disc_menu_available = disc_shown
			menu.refresh_values()
			var open_button: Dictionary = menu._buttons.filter(func(button): return button.target == Menu.PICTURE_OPEN)[0]
			check(is_equal_approx(open_button.rect.get_center().x, 0.42 + 0.14 * (int(capture_shown) + int(disc_shown))),
				"Picture shortcut follows capture and disc")
	state.capture = {"available": false}
	state.disc_menu_available = false
	menu.refresh()
	var shortcut: Dictionary = menu._buttons.filter(func(button): return button.target == Menu.PICTURE_OPEN)[0]
	var origin: Vector3 = shortcut.node.global_position + menu.global_basis.z * 0.2
	menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
	check(menu.editing_picture(), "Picture shortcut opens the current video's editor")
	# The settings tile opens the very same editor: there is no separate global default.
	menu._adjustment = ""; menu.section = 1; menu.refresh()
	menu._activate(Menu.SETTINGS_TILE + Menu.OPERATIONS[1].find("color_grade"))
	check(menu.editing_picture() and "Default picture" not in menu.text_snapshot(), "The settings tile opens the current video's editor")
	state.has_video = false; menu._adjustment = ""; menu.refresh()
	check(not menu._enabled("color_grade"), "Without a video the settings tile has nothing to edit")
	state.has_video = true; menu.section = 0; menu._adjustment = ""; menu.refresh()
	menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
	check(menu._adjust_rows.has(Menu.PICTURE_SHARPNESS), "The quality tab shows the sharpness slider")
	check(not menu._adjust_rows[Menu.PICTURE_SHARPNESS].button.enabled, "Sharpness is locked while the mode is off")
	check("Picture quality mode" in menu.text_snapshot(), "The picture panel names the mode")
	I18n.use("zh"); menu.refresh()
	check("画质模式" in menu.text_snapshot() and "沿用上次画面设置" in menu.text_snapshot(), "Localized panel shows the reuse control")
	var toggle: Dictionary = menu._buttons.filter(func(button):
		return menu.choices.targets.get(button.target, {}).get("key") == "reuse_last_picture")[0]
	var toggle_ray: Vector3 = toggle.node.global_position + menu.global_basis.z * 0.2
	menu.press_pointer("right_hand", toggle_ray, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", toggle_ray, -menu.global_basis.z, true)
	check(state.get("reuse_last_picture", false), "Trigger activates the reuse switch in the footer")
	state.picture_clear_available = true
	state.picture_source = "file"
	menu.refresh_values()
	check("清除本片设置" in menu.text_snapshot(), "The footer exposes Clear without a submenu")
	var clear: Dictionary = menu._buttons.filter(func(button): return button.target == Menu.PICTURE_CLEAR)[0]
	toggle = menu._buttons.filter(func(button):
		return menu.choices.targets.get(button.target, {}).get("key") == "reuse_last_picture")[0]
	check(not clear.rect.intersects(toggle.rect), "Clear and the reuse switch have distinct hit areas")
	var clear_ray: Vector3 = clear.node.global_position + menu.global_basis.z * 0.2
	menu.press_pointer("right_hand", clear_ray, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", clear_ray, -menu.global_basis.z, true)
	check(not state.picture_clear_available, "One press of Clear reaches the current-video reset action")
	I18n.use("en"); menu.refresh()
	state.picture_quality = true
	state.grade_curves_locked = false
	menu.refresh()
	check(menu._adjust_rows[Menu.PICTURE_SHARPNESS].button.enabled, "Sharpness unlocks with the mode")
	menu._set_adjustment_at(-10.0)
	var span: Vector3 = menu._adjust_rows[Menu.PICTURE_SHARPNESS].span
	check(is_equal_approx(span.x, 0.0) and is_equal_approx(span.y, 200.0), "Sharpness runs from 0% to 200%")
	check(is_zero_approx(Video.sharpen_strength(0.0)), "0% is no sharpening")
	check(is_equal_approx(Video.sharpen_strength(1.0), 1.0) and is_equal_approx(Video.sharpen_strength(2.0), 2.0), "100% is all of RCAS; above it the excess passes on")
	check(Video.sharpen_strength(0.5) > 0.7 and Video.sharpen_strength(0.5) < 0.8 and Video.sharpen_strength(0.1) > 0.3, "The lower half of the slider is evened out")
	var option := func(key: String, value: int) -> Dictionary:
		var shown := func() -> Array: return menu._buttons.filter(func(button): var target: Dictionary = menu.choices.targets.get(button.target, {}); return target.get("kind", "") == "choose" and target.get("key", "") == key and int(target.get("value", -1)) == value)
		if not menu.choices.opened.is_empty(): menu.choices.reset(); menu.refresh()
		if shown.call().is_empty():
			menu.choices.opened = key; menu.refresh()
		return shown.call()[0]
	check(option.call("picture_upscale", 2).enabled and option.call("picture_denoise", 3).enabled, "Super resolution and denoise are on offer with the mode on")
	state.picture_upscale_sizes = {"source": Vector2i(1280, 720), "moderate": Vector2i(2560, 1440), "maximum": Vector2i(3840, 2160), "vr": false}
	menu.refresh()
	check("1280×720" in menu._tips[option.call("picture_upscale", 1).target] and "2560×1440" in menu._tips[option.call("picture_upscale", 1).target], "Moderate names this video's size and twice it")
	check("3840×2160" in menu._tips[option.call("picture_upscale", 2).target], "Maximum names the size it reaches")
	state.picture_upscale_sizes = {"source": Vector2i(8192, 4096), "moderate": Vector2i(8192, 4096), "maximum": Vector2i(8192, 4096), "vr": true}
	state.picture_upscale_available = false
	menu.refresh()
	check(not option.call("picture_upscale", 2).enabled and "8192×4096" in menu._tips[option.call("picture_upscale", 2).target]
		and "6K" in menu._tips[option.call("picture_upscale", 2).target], "A VR video at full size greys super resolution out and says why")
	check(option.call("picture_denoise", 1).enabled, "Denoise stays on offer for it")
	state.picture_upscale_available = true
	state.picture_quality = false
	menu.refresh()
	check(not option.call("picture_upscale", 2).enabled and not option.call("picture_denoise", 1).enabled, "Both wait for the mode")
	state.picture_quality = true
	state.picture_quality_supported = false
	menu.refresh()
	check(not menu._adjust_rows.has(Menu.PICTURE_SHARPNESS), "Runtimes without the mode show no row for it")
	state.picture_quality_supported = true
	state.picture_quality = false
	state.grade_curves_locked = true
	menu.refresh()
	menu._activate(Menu.PICTURE_QUALITY_TAB + 1)
	check(menu._adjust_rows.size() == 3 and "Picture quality mode" in menu.text_snapshot(), "Color shows three sliders and the shared quality switch")
	menu._activate(Menu.PICTURE_ADVANCED)
	var keys: Array = Grade.PAGES[0]
	for index in keys.size():
		var locked: bool = keys[index] in Grade.CURVES
		check(menu._adjust_rows[450 + index].button.enabled != locked, "Colour page lock: " + keys[index])
	check(not menu._leaves_layer("gamma"), "Locked curves carry no eye-buffer warning")
	state.picture_quality_available = false
	state.grade_curves_locked = false
	menu.refresh()
	check(menu._adjust_rows[450 + keys.find("gamma")].button.enabled and menu._leaves_layer("gamma"), "Without the mode gamma works as before, with its warning")
	state.picture_quality_blocker = "packed"
	state.grade_curves_locked = true
	menu.refresh()
	check(not menu._adjust_rows[450 + keys.find("gamma")].button.enabled and not menu._leaves_layer("gamma")
		and menu._tips[450 + keys.find("gamma")] == "Unavailable while Native passthrough is on", "Native passthrough locks gamma and says so: %s" % menu._tips.get(450 + keys.find("gamma")))
	state.picture_quality_blocker = ""
	state.grade_curves_locked = false
	menu.refresh()
	state.source_size = "1920 x 1080"
	state.shown_picture = {"size": [3840, 2160], "upscaled": true, "reduced": false}
	check("3840×2160 · Super resolution" in str(menu._info_page()), "The info page shows the enlarged size")
	state.shown_picture = {"size": [4096, 2048], "upscaled": false, "reduced": true}
	check("4096×2048 · Reduced to the output resolution" in str(menu._info_page()), "The info page shows a picture the cap made smaller")
	state.shown_picture = {"size": [2560, 1440], "upscaled": false, "reduced": true, "for_3d": true}
	var page_3d := str(menu._info_page())
	check("2560×1440 · Reduced for 2D to 3D" in page_3d and not ("output resolution" in page_3d), "A 4K source's 2D->3D eye names its own limit")
	state.shown_picture = {"size": [0, 0], "upscaled": false, "reduced": false}
	check(not ("Shown at" in str(menu._info_page())), "Nothing shown yet: no picture row")
	const InfoPage := preload("res://scripts/media_info_page.gd")
	check("25 FPS" in str(InfoPage.video_page({"alpha_mask_fps": 25.3})) and not ("Cut-out rate" in str(InfoPage.video_page({"alpha_mask_fps": 0.0}))),
		"The information page shows the masks finished a second while AI passthrough makes them")
	# The plugins tab: Anime4K's switch first; its mode and level appear beneath it only while it is on.
	state.picture_quality_available = true
	state.picture_quality = true
	state.picture_anime4k = false
	state.picture_anime4k_mode = Video.Anime4k.A
	state.picture_anime4k_tier = 1
	state.picture_anime4k_blocker = ""
	state.picture_anime4k_tiers = [true, true, false, false]
	var targets_of := func(key: String) -> Array:
		return menu._buttons.filter(func(button): return menu.choices.targets.get(button.target, {}).get("key", "") == key)
	menu._activate(Menu.PICTURE_PLUGIN_TAB)
	check(menu._picture_tab == 2 and "Anime4K" in menu.text_snapshot(), "The third tab shows Anime4K")
	check(targets_of.call("picture_anime4k").size() == 1 and targets_of.call("picture_anime4k").front().enabled, "Off: one switch, ready to turn on")
	check(targets_of.call("picture_anime4k_mode").is_empty() and targets_of.call("picture_anime4k_tier").is_empty(), "Off: no mode or level rows")
	var off_height: float = menu._picture_panel_bounds.size.y
	state.picture_anime4k = true
	menu.refresh()
	check(not targets_of.call("picture_anime4k_mode").is_empty() and not targets_of.call("picture_anime4k_tier").is_empty(), "On: the mode and level rows appear")
	check(is_equal_approx(menu._picture_panel_bounds.size.y, off_height), "On: the panel keeps its height")
	check(option.call("picture_anime4k_mode", 3).enabled and option.call("picture_anime4k_tier", 1).enabled, "Its modes and an affordable level are on offer")
	check(not option.call("picture_anime4k_tier", 2).enabled and menu._tips[option.call("picture_anime4k_tier", 3).target] == Menu.PICTURE_ANIME4K_TOO_HEAVY,
		"Levels too heavy for this video are greyed and say why")
	state.picture_anime4k_blocker = "hdr"
	menu.refresh()
	menu.choices.reset(); menu.refresh()
	check(["picture_anime4k_mode", "picture_anime4k_tier"].all(func(key): return targets_of.call(key).all(func(button): return not button.enabled and menu._tips[button.target] == Menu.PICTURE_ANIME4K_BLOCKERS.hdr)),
		"Where it cannot run its rows are greyed with the reason")
	check(targets_of.call("picture_anime4k").front().enabled, "It can still be switched off there")
	state.picture_anime4k_blocker = ""
	menu._adjustment = ""
	menu._open_picture_controls()
	check(menu._picture_tab == 2, "With Anime4K on the panel opens on the plugins tab")
	state.picture_anime4k = false
	menu._adjustment = ""
	menu._open_picture_controls()
	check(menu._picture_tab == 0, "With it off the panel opens on picture quality")
	state.picture_anime4k = true
	menu._activate(Menu.PICTURE_QUALITY_TAB)
	check(not option.call("picture_upscale", 2).enabled and menu._tips[option.call("picture_denoise", 1).target] == Menu.PICTURE_ANIME4K_REPLACES,
		"With Anime4K on, super resolution and denoise give way to it")
	state.picture_interpolation_blocker = "anime4k"
	menu.refresh()
	check(menu._tips[option.call("picture_interpolation", 1).target] == Menu.PICTURE_INTERPOLATION_BLOCKERS.anime4k, "Interpolation says Anime4K keeps it off")
	_anime4k()
	for failure in failures: printerr("FAIL: " + failure)
	print("picture quality tests: %d failures" % failures.size())
	quit(1 if not failures.is_empty() else 0)

func _picture_memory() -> void:
	var video := Video.new()
	var privacy := Video.ModeMemory.Privacy
	var previous_policy: String = privacy.file_settings
	privacy.configure_file_settings(privacy.ALL)
	var path := ProjectSettings.globalize_path("res://../../build/picture-test-%s" % Time.get_ticks_usec())
	video.picture_memory = Video.PictureMemory.new(path)
	var a := "file:///picture-test/A.mp4"
	var b := "smb://picture-test/B.mp4"
	var c := "dlna://picture-test/C.mp4"
	var open_clip := func(uri: String, eligible := true) -> void:
		video.local_uri = uri
		video.media.begin(1)
		video._open_picture(uri, eligible)
	var presented := func() -> void:
		video._picture_pending = false
		video._remember_last_picture()
	video.set_reuse_last_picture(true)
	open_clip.call(a)
	presented.call()
	video.preview_picture("picture_perspective", true)
	check(video.picture_quality and video.picture_perspective, "Opting into perspective starts picture quality in the same edit")
	video.preview_picture("picture_upscale", 2)
	video.preview_picture("picture_sharpness", 100.0)
	video.preview_picture("grade_preset", "Warm")
	check(video.picture_memory.lookup(a).is_empty(), "Live preview does not write the file's configuration")
	video.commit_picture()
	var saved_a := video.picture_memory.lookup(a)
	check(saved_a.get("picture_perspective", false), "Perspective follows the file's picture settings")
	check(video.picture_source == "file" and saved_a.color_grade.preset == "Warm", "Commit stores the chosen settings for A")
	open_clip.call(b)
	check(video.picture_source == "last" and video.picture_snapshot() == saved_a, "B inherits the full configuration")
	presented.call()
	video.preview_picture("temperature", 4000.0)
	video.commit_picture()
	check(video.picture_memory.lookup(b).is_empty(), "A same-value edit on an inherited preset creates no record")
	open_clip.call(c)
	check(video.picture_upscale == 2 and video.picture_source == "last", "C still inherits upscaling choice from the presented B")
	open_clip.call(b)
	presented.call()
	video.preview_picture("picture_sharpness", 150.0)
	video.commit_picture()
	var saved_b := video.picture_memory.lookup(b)
	check(video.picture_source == "file" and saved_b.picture_sharpness == 1.5, "Editing B creates a separate file setting")
	open_clip.call(c)
	check(video.picture_sharpness == 1.5, "The next file inherits the explicitly edited B")
	open_clip.call(a)
	check(video.picture_source == "file" and video.picture_sharpness == 1.0, "A's saved setting wins over inheritance")
	video.clear_current_picture()
	check(not video.picture_perspective, "Clearing this video's settings turns correction off")
	check(video.picture_source == "default" and video.picture_memory.lookup(a).is_empty() and not video.picture_quality,
		"Clearing A returns it to default without reusing the previous appearance")
	open_clip.call(b, false)
	check(video.picture_source == "default", "Temporary playback starts from defaults")
	presented.call()
	video.preview_picture("picture_sharpness", 175.0)
	video.commit_picture()
	check(video.picture_source == "session" and video.picture_memory.lookup(b) == saved_b,
		"Temporary changes do not create or replace stored choices")
	video.set_reuse_last_picture(false)
	open_clip.call(c)
	check(video.picture_source == "default" and video.picture_sharpness == Video.SHARPNESS_DEFAULT,
		"After turning reuse off, an unconfigured clip opens with defaults")
	privacy.configure_file_settings(privacy.NONE)
	open_clip.call(b)
	presented.call()
	video.preview_picture("picture_sharpness", 135.0)
	video.commit_picture()
	check(video.picture_source == "session" and video.picture_memory.lookup(b).is_empty(), "Privacy prevents reads and writes")
	privacy.configure_file_settings(previous_policy)
	check(video.picture_memory.lookup(b) == saved_b, "Disabling file memory leaves existing data intact")
	var restored := Video.PictureMemory.new(path)
	restored.load_saved()
	check(restored.lookup(a).is_empty() and restored.lookup(b) == saved_b and restored.lookup(c).is_empty(),
		"Valid banks reload only explicitly saved and uncleared settings")
	# The carried look survives a restart, also with per-video memory off.
	var config := ConfigFile.new()
	video.picture_reuse_changed.connect(func(preference): preference.store(config))
	privacy.configure_file_settings(privacy.NONE)
	video.set_reuse_last_picture(true)
	open_clip.call(b)
	presented.call()
	video.preview_picture("picture_sharpness", 120.0)
	video.commit_picture()
	var stored: Dictionary = config.get_value("video", "last_picture", {})
	check(stored.get("picture", {}).get("picture_sharpness") == 1.2 and stored.get("network") == true,
		"A temporary edit is handed out for saving across restarts")
	var reopened := Video.new()
	reopened.load_picture_preferences(config)
	reopened.local_uri = c
	reopened.media.begin(1)
	reopened._open_picture(c, true)
	check(reopened.picture_source == "last" and reopened.picture_sharpness == 1.2, "After a restart the next clip carries the last look")
	reopened.clear_last_picture(true)
	reopened.local_uri = a
	reopened._open_picture(a, true)
	check(reopened.picture_source == "default", "Clearing network settings drops a look carried from a network file")
	config.set_value("video", "last_picture", {"picture": {"picture_quality": "yes"}, "network": false})
	var damaged := Video.new()
	damaged.load_picture_preferences(config)
	damaged.local_uri = a
	damaged.media.begin(1)
	damaged._open_picture(a, true)
	check(damaged.picture_source == "default", "A damaged stored look is ignored")
	privacy.configure_file_settings(previous_policy)
	reopened.free()
	damaged.free()
	video.free()

func _web_picture_memory() -> void:
	var config := ConfigFile.new()
	var video := Video.new()
	var local := video.picture_defaults.duplicate(true)
	local.picture_sharpness = 1.25
	config.set_value("video", "reuse_last_picture", true)
	config.set_value("video", "last_picture", {"picture": local, "network": false})
	config.set_value("web", "picture_quality", false)
	video.load_picture_preferences(config)
	video.picture_reuse_changed.connect(func(preference): preference.store(config))
	var open_clip := func(display: Video, uri: String, web: bool) -> void:
		display.local_uri = uri
		display._web_handoff = web
		display.media.begin(1)
		display._open_picture(uri, true)
		display._picture_pending = false
		display._remember_last_picture()
	var page := "https://www.bilibili.com/video/BVfixture/"
	open_clip.call(video, page, true)
	check(video._picture_can_inherit() and not video._picture_can_remember() and not video.reuse_last_picture
		and video.picture_source == "default", "Handoffs offer reuse, independently off by default")
	video.preview_picture("picture_quality", true)
	video.preview_picture("picture_interpolation", true)
	video.preview_picture("grade_preset", "Warm")
	video.commit_picture()
	check(not config.has_section_key("web", "last_picture"), "Web edits are temporary until reuse is enabled")
	video.set_reuse_last_picture(true)
	video.preview_picture("picture_denoise", 2)
	video.commit_picture()
	var look := video.picture_snapshot()
	check(not config.encode_to_text().contains(page) and not config.get_value("web", "picture_quality"),
		"Web reuse stores no page identity and leaves the browser's own quality setting alone")
	open_clip.call(video, "webvideo://capture/other", true)
	video.video_layer = preload("res://scripts/video_layer.gd").new(null)
	video.video_layer.copy_cadence = true
	video._quality_requested = true
	video.media.playback = {"details": {"container_fps": "60"}}
	check(video.picture_snapshot() == look and video.picture_interpolation_blocker() == "fps" and not video.picture_interpolating(),
		"A high frame rate capture inherits the switch but skips interpolation")
	open_clip.call(video, "https://another.test/watch", true)
	video.media.playback = {"details": {"container_fps": "24"}}
	check(video.picture_interpolating(), "Interpolation resumes on the next compatible web video")
	var saved := ConfigFile.new()
	check(saved.parse(config.encode_to_text()) == OK, "The two preferences reload from serialized settings")
	var reopened := Video.new()
	reopened.load_picture_preferences(saved)
	reopened.picture_reuse_changed.connect(func(preference): preference.store(saved))
	open_clip.call(reopened, "file:///local.mp4", false)
	check(reopened.picture_snapshot() == local, "Handoffs never overwrite normal playback")
	reopened.set_reuse_last_picture(false)
	open_clip.call(reopened, page, true)
	check(reopened.reuse_last_picture and reopened.picture_snapshot() == look, "Web reuse survives restart and disabling regular reuse")
	reopened.set_reuse_last_picture(false)
	open_clip.call(reopened, page, true)
	check(not reopened.reuse_last_picture and reopened.picture_source == "default" and not saved.has_section_key("web", "last_picture"),
		"Disabling web reuse removes the saved look even for the same page")
	video.clear_last_picture(true)
	check(not config.has_section_key("web", "last_picture") and config.has_section_key("video", "last_picture"),
		"Network privacy cleanup removes web reuse data but keeps a local look")
	reopened.free()
	video.free()

## Anime4K: the sizes its doublings make, the levels a video affords, its memory and where it cannot run.
func _anime4k() -> void:
	check(Video.anime4k_doublings(Vector2i(352, 240)) == 2 and Video.anime4k_doublings(Vector2i(720, 480)) == 2, "A DVD is doubled twice")
	check(Video.anime4k_doublings(Vector2i(1920, 1080)) == 1 and Video.anime4k_doublings(Vector2i(1080, 1920)) == 1, "1080p becomes 4K, upright too")
	check(Video.anime4k_doublings(Vector2i(2560, 1440)) == 0, "1440p and above are only restored")
	check(Video.anime4k_doublings(Vector2i(1920, 1080), 2048) == 0 and Video.anime4k_doublings(Vector2i(720, 480), 2048) == 1, "The output cap holds")
	var budget := Video.ANIME4K_BUDGET_MS
	check(Video.anime4k_cost(Vector2i(720, 480), Video.Anime4k.A, 3, 2) <= budget, "A DVD affords VL")
	check(Video.anime4k_cost(Vector2i(1920, 1080), Video.Anime4k.A, 1, 1) <= budget, "1080p affords M")
	check(Video.anime4k_cost(Vector2i(1920, 1080), Video.Anime4k.A, 3, 1) > budget, "1080p does not afford VL")
	check(absf(Video.anime4k_cost(Vector2i(1920, 1080), Video.Anime4k.A, 1, 1) - 16.9) < 1.0, "The estimate follows Quest 3's measured 16.9 ms")
	check(Video.anime4k_cost(Vector2i(3840, 2160), Video.Anime4k.A, 1, 0) > budget and Video.anime4k_cost(Vector2i(3840, 2160), Video.Anime4k.A, 0, 0) <= budget,
		"4K is only restored, at S")
	var memory := Video.PictureMemory.new(ProjectSettings.globalize_path("res://../../build/anime4k-test-%s" % Time.get_ticks_usec()))
	var older := memory.clean({"picture_quality": true, "picture_sharpness": 0.5, "picture_upscale": 0, "picture_denoise": 0,
		"color_grade": Grade.new().snapshot()})
	check(not older.picture_anime4k and older.picture_anime4k_mode == 1 and older.picture_anime4k_tier == 1, "A look saved before the plugins tab reads as Anime4K off, A at M")
	check(not older.picture_perspective, "Old files default to perspective correction off")
	check(memory.clean(older.merged({"picture_perspective": "false"}, true)).is_empty(), "Invalid switches do not turn correction on")
	var chosen := memory.edited(memory.edited(older, "picture_anime4k", true), "picture_anime4k_mode", 2)
	check(chosen.picture_anime4k and chosen.picture_anime4k_mode == 2 and memory.edited(chosen, "picture_anime4k_tier", 9).picture_anime4k_tier == 3, "Switch, mode and level are kept and clamped")
	check(memory.clean(chosen) == chosen, "The chosen look round-trips")
	check(memory.edited(chosen, "picture_anime4k", false).picture_anime4k_mode == 2, "Switching it off keeps the mode")
	var first_build := older.duplicate(); first_build.erase("picture_anime4k_mode"); first_build.picture_anime4k = 3
	check(memory.clean(first_build).picture_anime4k and memory.clean(first_build).picture_anime4k_mode == 3, "The first test build's saved mode reads as on in that mode")
	first_build.picture_anime4k = 0
	check(not memory.clean(first_build).picture_anime4k, "Its saved 0 reads as off")
	var video := Video.new()
	video.picture_anime4k = true
	video.stereo_sbs = true
	check(video.picture_anime4k_blocker() == "mode", "A 3D picture keeps it off")
	video.stereo_sbs = false
	check(video.picture_anime4k_blocker() == "", "Nothing shown yet: no reason")
	video.media.format = {"width": 3840, "height": 2160}
	video.picture_anime4k_mode = Video.Anime4k.C
	check(video.picture_anime4k_blocker() == "c_size", "Mode C has nothing to enlarge on 4K")
	video.picture_anime4k_mode = Video.Anime4k.A
	video.picture_anime4k_tier = 3
	check(video.picture_anime4k_blocker() == "tier" and video.anime4k_tiers() == [true, false, false, false], "4K affords only S")
	check(video._picture_values().size() == Video.MONO_AT + Video.MONO_FLOATS and video._picture_values()[20] == 0.0, "Where it does not run the copy is told mode 0")
	check(video._picture_values()[22] == Video.ANIME4K_BUDGET_MS, "The copy is told this headset's budget")
	video.media.format = {"width": 1920, "height": 1080}
	check(video.anime4k_tiers() == [true, true, false, false], "Quest 3 at 1080p: A at S and M")
	video.anime4k_low_end = true
	check(video.anime4k_tiers() == [false, false, false, false] and video._picture_values()[22] == Video.ANIME4K_LOW_END_BUDGET_MS,
		"Quest 2 at 1080p: no level of A (A S fell to 53 fps there)")
	video.picture_anime4k_mode = Video.Anime4k.C
	check(video.anime4k_tiers()[0] and not video.anime4k_tiers()[1], "Quest 2 at 1080p: C at S (72 fps there)")
	video.media.format = {"width": 720, "height": 480}
	video.picture_anime4k_mode = Video.Anime4k.A
	check(video.anime4k_tiers()[1] and not video.anime4k_tiers()[3], "Quest 2 on a DVD: A at M, not VL")
	video.free()

class CopyHost extends RefCounted:
	var last := PackedFloat32Array()
	func set_layer_copy_picture(values: PackedFloat32Array) -> void: last = values
	func set_layer_picture_quality(_enabled: bool) -> void: pass

func _perspective_controls(menu: Node3D) -> void:
	I18n.use("zh")
	var main := Main.new()
	var video := Video.new()
	main.video = video
	main.player_menu = menu
	video.platform = CopyHost.new()
	video.video_layer = Video.VideoLayer.new(null)
	video.video_layer.bound = true
	video.video_layer._flip = true
	video.video_layer.picture_quality = true
	video._layer_session = true
	video.geometry = Video.Geometry.Geometry.HALF_EQUIRECT
	video.stereo_sbs = true
	video.media.begin(1)
	video._open_picture("file:///picture-test/wall.mp4", false)
	menu.state_provider = func():
		return video.picture_snapshot().merged({"has_video": true, "geometry": 1, "stereo": true,
			"picture_open_id": video.picture_open_id, "picture_quality_supported": true,
			"picture_quality_available": video.picture_quality_available(),
			"picture_perspective_blocker": video.picture_perspective_blocker()})
	var events := []
	menu.setting_requested.connect(func(key, value): events.append([key, value]))
	menu.setting_requested.connect(main._on_player_setting)
	root.add_child(menu)
	menu.toggle()
	menu._open_picture_controls()
	var switches := func() -> Array:
		return menu._buttons.filter(func(b): return menu.choices.targets.get(b.target, {}).get("key") == "picture_perspective")
	check(switches.call().is_empty(), "Perspective is on the plugins tab only")
	menu._activate(Menu.PICTURE_PLUGIN_TAB)
	var press := func() -> void:
		var origin: Vector3 = switches.call().front().node.global_position + menu.global_basis.z * 0.2
		menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
		menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
	var button: Dictionary = switches.call().front()
	check(button.enabled and "画质模式" in menu._tips[button.target] and not video.picture_quality, "Explains that opting in will start quality mode")
	check(button.enabled and "透视校正" in menu.text_snapshot() and "门框" in menu._tips[button.target] and "边缘" in menu._tips[button.target], "VR180 tooltip explains the straight lines and the limits")
	var ray: Vector3 = button.node.global_position + menu.global_basis.z * 0.2
	menu.update_pointer("right_hand", ray, -menu.global_basis.z, true)
	check(is_instance_valid(menu._tooltip) and menu._tooltip.visible and "拉远" in menu._tooltip.get_child(0).text, "Hovering the switch shows what correction does")
	press.call()
	check(events == [["picture_perspective", true]] and video._picture_committed.picture_quality and video._picture_committed.picture_perspective, "One press commits both switches")
	menu._activate(Menu.PICTURE_QUALITY_TAB)
	check(menu._adjust_rows[Menu.PICTURE_SHARPNESS].button.enabled, "Sharpening remains independent of correction")
	var conflicts := ["picture_denoise", "picture_upscale", "picture_interpolation"]
	var choices := func(key: String) -> Array:
		return menu._buttons.filter(func(b): return menu.choices.targets.get(b.target, {}).get("key") == key)
	events.clear()
	for key in conflicts:
		var options: Array = choices.call(key)
		check(not options.is_empty(), "A visible control explains " + key)
		for option in options:
			check(not option.enabled and option.hover_disabled and "插件" in menu._tips[option.target] and "透视校正" in menu._tips[option.target], "Explains how to unlock " + key)
			var origin: Vector3 = option.node.global_position + menu.global_basis.z * 0.2
			menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
			menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
		main._on_player_setting(key, true if key == "picture_interpolation" else 1)
	check(events.is_empty() and menu.choices.opened.is_empty(), "Disabled choices cannot open or submit")
	check(video.picture_denoise == 0 and video.picture_upscale == 0 and not video.picture_interpolation, "Stale choices cannot override active correction")
	menu._open_picture_controls()
	check(menu._picture_tab == 2, "A saved VR180 plugin reopens on plugins")
	main._on_player_setting("picture_quality", false)
	video._apply_picture(video._picture_committed)
	check(not video.picture_quality and video.picture_perspective, "Restoring a dormant preference respects a manual switch to direct playback")
	video.picture_denoise = 2
	menu.refresh_values()
	button = switches.call().front()
	check(not button.enabled and button.hover_disabled and "降噪" in menu._tips[button.target], "Denoising explains the conflict even with quality off")
	events.clear()
	press.call()
	menu._activate(button.target)
	check(events.is_empty() and not video.picture_quality, "A disabled row cannot be activated by a ray or a menu command")
	video.picture_denoise = 0
	menu.refresh_values()
	press.call()
	check(video.picture_quality and video.picture_perspective, "One press reactivates a dormant preference")
	press.call()
	check(video.picture_quality and not video.picture_perspective, "Turning off correction leaves quality mode on")
	menu._activate(Menu.PICTURE_QUALITY_TAB)
	for key in conflicts:
		check(choices.call(key).any(func(b): return b.enabled), "Switching off correction releases " + key)
	menu._activate(Menu.PICTURE_PLUGIN_TAB)
	video.picture_denoise = 2
	main._on_player_setting("picture_perspective", true)
	check(not video.picture_perspective, "A new conflict before commit cancels the edit")
	video.picture_denoise = 0
	# The display choice takes the layer it needs: the row stays and says so, for this kind of film only.
	Video.LayerRoute.eye_buffer = true
	video.picture_perspective = true
	menu.refresh_values()
	button = switches.call().front()
	check(video.picture_perspective_blocker() == "compatible" and not button.enabled and button.hover_disabled, "The Compatible display rests the switch")
	check(menu._tips[button.target].begins_with(I18n.t("Not available while Web and video display is Compatible.")) and "门框" in menu._tips[button.target], "and names itself: " + menu._tips[button.target])
	events.clear()
	press.call()
	check(events.is_empty() and video.picture_perspective, "The saved choice waits there untouched")
	menu._open_picture_controls()
	check(menu._picture_tab == 2 and not menu._perspective_on(), "The panel opens where it is explained, and it does not count as running")
	video.geometry = Video.Geometry.Geometry.FLAT
	menu.refresh_values()
	check(switches.call().is_empty(), "A flat film has no such row there either")
	video.geometry = Video.Geometry.Geometry.HALF_EQUIRECT
	Video.LayerRoute.eye_buffer = false
	menu.refresh_values()
	check(video.picture_perspective_blocker().is_empty() and switches.call().front().enabled, "Back on the layers it works again")
	video.picture_perspective = true
	video.stereo_half = true
	menu.refresh_values()
	check(switches.call().is_empty(), "An ineligible video has no correction row")
	menu._open_picture_controls()
	check(menu._picture_tab == 0, "A hidden preference does not open plugins")
	menu.free()
	video.free()
	main.free()

func _perspective_probe() -> void:
	var video := Video.new()
	var host := CopyHost.new()
	video.platform = host
	video.geometry = Video.Geometry.Geometry.HALF_EQUIRECT
	video.stereo_sbs = true
	video.view_zoom = .5
	video.picture_quality = true
	video._layer_session = true
	video._quality_requested = true
	video.video_layer = Video.VideoLayer.new(null)
	video.video_layer.copy_cadence = true
	video._sync_copy_picture()
	var normal := video._picture_values()
	check(host.last == normal, "VR180 zoom defaults to correction off")
	video.picture_perspective = true
	video._sync_copy_picture()
	var enabled := normal + PackedFloat32Array([.5])
	check(host.last == enabled, "Correction follows the current VR180 zoom")
	for property in ["top_bottom", "stereo_half", "frame_sequential", "picture_interpolation", "alpha_requested", "depth_requested"]:
		video.set(property, true)
		video._sync_copy_picture()
		check(host.last == video._picture_values(), "No perspective grid with " + property)
		video.set(property, false)
		video._sync_copy_picture()
		check(host.last == enabled, "Grid restored after " + property)
	video.space_lock.enabled = true
	video._sync_copy_picture()
	check(host.last == normal and video.picture_perspective_blocker() == "lock", "Space lock suspends correction")
	video.space_lock.enabled = false
	video.view_vertical = .1
	check(video.picture_perspective_blocker() == "offset", "A shift pauses perspective correction")
	video.view_vertical = 0
	video.media.playback["layer_copy"] = {"quality": true, "enlarged": true}
	check(video.picture_perspective_blocker() == "upscale", "The fixed size grid waits for super resolution")
	video.media.playback.clear()
	video._quality_requested = false
	video.picture_upscale = Video.Upscale.MAXIMUM
	video.media.format = {"width": 4096, "height": 2048}
	check(video.picture_perspective_blocker() == "upscale", "An enlargement is checked before starting the copy")
	video.media.format = {"width": 8192, "height": 4096}
	check(video.picture_perspective_blocker() == "", "An unused upscale setting does not block native 8K")
	video.output_cap = 4096
	check(video.picture_perspective_blocker() == "mode", "Reduced output is checked before starting the copy")
	video.output_cap = 0
	video.picture_upscale = Video.Upscale.OFF
	video._quality_requested = true
	for shape in [Video.Geometry.Geometry.FLAT, Video.Geometry.Geometry.FISHEYE, Video.Geometry.Geometry.EQUIRECT_360]:
		video.geometry = shape
		check(video.picture_perspective_blocker() == "hidden", "No correction on geometry %s" % shape)
	video.geometry = Video.Geometry.Geometry.HALF_EQUIRECT
	video.view_zoom = -.2
	video._sync_copy_picture()
	check(host.last == normal, "Zooming in does not warp the image")
	video.view_zoom = 0
	video._sync_copy_picture()
	check(host.last == normal, "Zero zoom restores the ordinary copy")
	video.free()

## Each setting that keeps Alpha off the layer has its own explanation on the switch.
func _alpha_blockers() -> void:
	var texts := {}
	for key in ["alpha", "alpha_background", "alpha_flat", "alpha_memory", "alpha_fisheye", "3d", "packed", "size", "source"]:
		check(Menu.PICTURE_QUALITY_BLOCKERS.has(key), "The switch explains " + key)
		texts[Menu.PICTURE_QUALITY_BLOCKERS.get(key, "")] = true
	check(texts.size() == 9, "Each reason reads differently")

## The plugin's eye buffer draw, and no layers: what Qiyu's sharp display has.
class EyeHost extends RefCounted:
	func enhance_frame_texture() -> void: pass
	func enhance_layer_texture() -> void: pass
	func set_layer_picture_quality(_enabled: bool) -> void: pass

func _sharp_display() -> void:
	var video := Video.new()
	video.platform = EyeHost.new()
	video.geometry = Video.Geometry.Geometry.FLAT
	check(not video.picture_quality_supported(), "Elsewhere the mode still needs a layer")
	Qiyu.sharp = true
	for shape in [Video.Geometry.Geometry.FLAT, Video.Geometry.Geometry.HALF_EQUIRECT, Video.Geometry.Geometry.FISHEYE]:
		video.geometry = shape
		video._fisheye_failed = true # the remap has no layer to go to
		check(video.picture_quality_supported() and video.picture_quality_available(), "Sharp display has the mode, geometry %s" % shape)
	video.depth_requested = true
	check(video.picture_quality_available(), "and with 2D to 3D")
	video.depth_requested = false
	video.color_grade.adjust("saturation", 1.4)
	video._sync_picture_lock()
	check(not video.color_grade.curves_locked and is_equal_approx(video.color_grade.values().saturation, 1.4), "The eye buffers' shader keeps its saturation with the mode off")
	check(video.picture_interpolation_blocker() == "sharp" and video.picture_anime4k_blocker() == "sharp", "What needs a layer says why it is off")
	for texts in [Menu.PICTURE_INTERPOLATION_BLOCKERS, Menu.PICTURE_ANIME4K_BLOCKERS]:
		check(texts.has("sharp"), "and the menu has the words")
	Qiyu.sharp = false
	check(video.picture_interpolation_blocker() != "sharp" and video.picture_anime4k_blocker() != "sharp", "Other headsets never read that")
	video.free()
