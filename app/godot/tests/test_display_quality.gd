extends SceneTree
const Quality := preload("res://scripts/display_quality.gd")
const Main := preload("res://scripts/main.gd")
const I18n := preload("res://scripts/i18n.gd")
const Palette := preload("res://scripts/watch_palette.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
class HostProbe extends RefCounted:
	var requests: Array[bool] = []
	func finish_app(restart: bool) -> void: requests.append(restart)
class Neo3Display extends "res://scripts/xr_display.gd":
	var rates := [72.0, 90.0, 120.0]
	func available_refresh_rates() -> Array: return rates
	func capabilities() -> Dictionary: return {"refresh_rates": rates}
class VideoLayer extends "res://scripts/video_layer.gd":
	func supports_surface(_surface: Node3D, _projection: int = -1) -> bool: return true
var failures: Array[String] = []
func check(value: bool, message: String) -> void:
	if not value: failures.append(message)
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var settings := ConfigFile.new()
	check(Quality.load_quality(settings) == Quality.AUTO, "Default quality is auto")
	check(Quality.render_scale(Quality.AUTO, false) == 1.1 and Quality.render_scale(Quality.AUTO, true) == 1.0, "Auto quality: Enhanced, or Standard on low end")
	check(Quality.render_scale(2, true) == 1.25, "Explicit quality is respected on low end")
	check(Quality.load_sharpness(settings) == 0.2, "Photos default to gentle sharpening")
	check(Quality.load_video_sharpness(settings) == 0.0, "Video defaults to no sharpening")
	for adapter in ["Adreno (TM) 650", "Adreno (TM) 540"]:
		check(Quality.gpu_tier(adapter) == Quality.GpuTier.ADRENO_BELOW_700, "XR2 Gen1 class is low end: " + adapter)
	for adapter in ["Adreno (TM) 740", "Adreno (TM) 840", "Qualcomm Adreno 830", "adreno 700"]:
		check(Quality.gpu_tier(adapter) == Quality.GpuTier.ADRENO_700_PLUS, "Full 4K by default: " + adapter)
	for adapter in ["NVIDIA GeForce RTX 3060", "Adreno", ""]:
		check(Quality.gpu_tier(adapter) == Quality.GpuTier.OTHER, "Neither low end nor full 4K by default: " + adapter)
	check(Quality.load_sharpness(settings, true) == 0.0, "Low-end devices default to no sharpening")
	check(Quality.load_output_choice(settings) == Quality.AUTO_OUTPUT, "Output width defaults to auto")
	check(Quality.output_width(Quality.AUTO_OUTPUT, true) == 4096 and Quality.output_width(Quality.AUTO_OUTPUT, false) == 0, "Auto output follows tier")
	check(Quality.output_width(0, true) == 0 and Quality.output_width(5760, true) == 5760, "Explicit output width is respected")
	check(Quality.output_width(Quality.AUTO_OUTPUT, false, true) == 4096 and Quality.output_width(0, true, true) == 0 and Quality.output_width(5760, false, true) == 5760, "QIYU auto is 4096; 5760 and the source width stay a choice")
	check(Quality.render_scale(Quality.AUTO, true, true) == 1.25 and Quality.render_scale(4, true, true) == 1.5, "QIYU auto renders at x1.25; an explicit scale is respected")
	var saved_language := I18n.language
	I18n.language = "en"
	check(Quality.scale_hint(4, Vector2i(2592, 2400)) == "2.25× pixels · 3888 × 3600 per eye · highest GPU load"
		and Quality.scale_hint(2, Vector2i(1440, 1440)) == "1.56× pixels · 1800 × 1800 per eye"
		and Quality.scale_hint(4, Vector2i.ZERO) == "2.25× pixels · highest GPU load"
		and Quality.scale_hint(0, Vector2i(2592, 2400)) == "Headset's recommended eye-buffer size · 2592 × 2400 per eye"
		and Quality.scale_hint(1, Vector2i(2592, 2400)) == "1.21× pixels · 2851 × 2640 per eye"
		and Quality.scale_hint(Quality.AUTO, Vector2i(2592, 2400)) == "×1.0 on Quest 2 / PICO Neo3 class GPUs, ×1.1 otherwise · 2851 × 2640 per eye"
		and Quality.scale_hint(Quality.AUTO, Vector2i(1832, 1920), true) == "×1.0 on Quest 2 / PICO Neo3 class GPUs, ×1.1 otherwise · 1832 × 1920 per eye"
		and Quality.scale_hint(Quality.AUTO, Vector2i(1440, 1440), false, true) == "×1.25 per axis on QIYU · 1800 × 1800 per eye",
		"Render scale hints give this headset's per-eye size, not a fixed QIYU example (Space Pro)")
	I18n.language = "zh"
	check(Quality.scale_hint(4, Vector2i(2592, 2400)) == "像素 ×2.25 · 每眼 3888 × 3600 · GPU 负载最高", "Render scale hint is translated")
	I18n.language = saved_language
	for hint in Quality.SCALE_HINTS + [Quality.SCALE_SIZE_HINT, "Dynamic resolution", Quality.DYNAMIC_RESOLUTION_INFO,
			"Fixed foveated rendering", Quality.SCENE_FOVEATION_INFO]:
		for language in I18n.translated_ids():
			check(I18n.translations.get(language, {}).has(hint), "Render scale hint translated (%s): %s" % [language, hint])
	check(Quality.eye_buffer_base(null) == Vector2i.ZERO, "No XR session: no per-eye size")
	check(Quality.output_width(Quality.AUTO_OUTPUT, true) == 4096 and Quality.render_scale(Quality.AUTO, true) == 1.0, "Other headsets keep their auto output and scale")
	check(Quality.load_memory_choice(settings) == Quality.MEMORY_AUTO, "Memory mode defaults to auto")
	check(not Quality.memory_saver(Quality.MEMORY_AUTO, false, 7757) and not Quality.memory_saver(Quality.MEMORY_AUTO, false, 0),
		"Auto keeps standard memory on Quest 3 class RAM or when RAM is unknown")
	check(Quality.memory_saver(Quality.MEMORY_AUTO, false, 5650) and Quality.memory_saver(Quality.MEMORY_AUTO, true, 7757),
		"Auto saves memory on 6 GB headsets and XR2 Gen1 class GPUs")
	check(Quality.memory_saver(Quality.MEMORY_SAVER, false, 12000) and not Quality.memory_saver(Quality.MEMORY_STANDARD, true, 5650),
		"An explicit memory mode overrides the device")
	check(Quality.load_alpha_precision(settings) == Quality.ALPHA_PRECISION_AUTO and not Quality.alpha_fp32(Quality.ALPHA_PRECISION_AUTO)
		and not Quality.alpha_fp32(Quality.ALPHA_PRECISION_FAST) and Quality.alpha_fp32(Quality.ALPHA_PRECISION_PRECISE) == Quality.ALPHA_PRECISION_SHOWN,
		"AI precision defaults to auto (FP16); Precise runs FP32 only while the setting is shown")
	var memory_choice := ConfigFile.new()
	memory_choice.set_value("video", "memory_mode", 7)
	check(Quality.load_memory_choice(memory_choice) == Quality.MEMORY_AUTO, "Unknown memory mode falls back to auto")
	var explicit := ConfigFile.new()
	explicit.set_value("video", "output_width", 0)
	explicit.set_value("video", "sharpness", 0.4)
	check(Quality.load_output_choice(explicit) == 0 and Quality.load_sharpness(explicit, true) == 0.6, "Saved choices override tier defaults")
	explicit.set_value("video", "sharpness", 0.6)
	check(Quality.load_sharpness(explicit) == 0.6, "The former High level stays at Quality strength")
	check(Quality.load_video_sharpness(explicit) == 0.6, "A saved sharpness applies to video too")
	explicit.set_value("video", "output_width", 1234)
	check(Quality.load_output_choice(explicit) == Quality.AUTO_OUTPUT, "Unknown output width falls back to auto")
	var path := "user://quality_test_%d.cfg" % Time.get_ticks_usec()
	settings.set_value("appearance", "background", "dark")
	check(Palette.load_choice(settings) == "mint", "Old settings use the unified mint watch")
	settings.set_value("watch", "color", "blue")
	settings.save(path)
	var main := Main.new()
	main.settings_path = path
	main.gpu_adapter = "Adreno (TM) 740"
	root.add_child(main)
	check(main._library_settings().depth_full_size and main._menu_state().depth_full_size
		and not main.settings.has_section_key("video", "depth_full_size"), "Both menus default to full 4K without saving a choice on Adreno 740")
	main._on_setting_changed("depth_full_size", false)
	check(main.wrist_watch.color_choice == "blue", "Watch restores its saved color on startup")
	main.recent_menu.section = main.recent_menu.Section.SETTINGS
	main.recent_menu.tab = main.recent_menu.DISPLAY_TAB
	main.recent_menu.refresh()
	var pages: Array = main.recent_menu.rows.filter(func(row): return row.has("settings_page"))
	check(pages.map(func(row): return row.settings_page) == ["interface", "rendering"]
		and pages.all(func(row): return row.icon == "next"), "Display opens its pages below the top-level controls")
	# The transparency editor is an action row; these assertions describe choice fields.
	var watch_rows: Array = main.recent_menu.rows.filter(func(row): return row.get("key") == "watch_color")
	check(watch_rows.size() == 1 and watch_rows[0].get("swatches", false) and watch_rows[0].choices.size() == 5,
		"Display offers five inline watch color swatches")
	var watch_index: int = main.recent_menu.rows.find(watch_rows[0])
	check(main.recent_menu.rows[watch_index - 1].key == "color_theme", "Watch color follows the interface palette")
	main.recent_menu._set_scroll(0)
	for option in Palette.OPTIONS:
		var target := -1
		for id in main.recent_menu.choices.targets:
			var item: Dictionary = main.recent_menu.choices.targets[id]
			if item.get("key") == "watch_color" and item.get("value") == option.value: target = id
		check(target >= 0, "Visible watch color target: " + option.value)
		if target < 0: continue
		main.recent_menu.choices.action(target)
		settings.load(path)
		check(Palette.load_choice(settings) == option.value and main.wrist_watch.color_choice == option.value,
			"Swatch updates the live watch and persists: " + option.value)
		for material in main.wrist_watch._materials:
			check(material.get_shader_parameter("accent") == option.swatch and material.get_shader_parameter("secondary") == option.swatch,
				"All dial, control and projection materials share " + option.value)
	main.recent_menu._set_scroll(0)
	var rows: Array = []
	var orders := {}
	for page in ["interface", "output", "rendering"]:
		main.recent_menu.open_settings_page(page)
		var found: Array = main.recent_menu.rows.filter(func(row): return row.has("key"))
		orders[page] = found.map(func(row): return row.key)
		rows.append_array(found)
	check(orders.interface == ["hand_model", "playback_menu_depth", "show_status_info", "show_fps", "immersive_adjustment_gauges", "stick_seek_overlay", "grid_media", "grid_in_3d_scenes"]
		and orders.rendering == ["display_quality", "dynamic_resolution", "scene_foveation"],
		"Interface and rendering show their settings in order")
	check(["output_width", "refresh_cap", "supersampling", "sharpness"].all(func(key): return orders.output.has(key)), "What the picture costs is on one page under Video")
	var fields := {}
	for row in rows: fields[row.key] = row
	check(fields.dynamic_resolution.get("switch", false) and fields.dynamic_resolution.value and main.display.dynamic_resolution,
		"Existing settings without the new key show an enabled dynamic resolution switch")
	check(fields.scene_foveation.get("switch", false) and fields.scene_foveation.value and main.display.scene_foveation,
		"Existing settings without a scene foveation choice default to On")
	main.recent_menu._set_scroll(0)
	check(fields.display_quality.choices.size() == Quality.SCALES.size() + 1 and fields.display_quality.choices[0].value == Quality.AUTO
		and fields.refresh_cap.value == Quality.DEFAULT_REFRESH_CAP
		and fields.supersampling.choices.size() == 3 and fields.supersampling.value == 1
		and fields.sharpness.choices.size() == 3,
		"Render scale, refresh, supersampling and sharpness retain their choices and defaults")
	check(fields.playback_menu_depth.choices.size() == 3 and fields.playback_menu_depth.value == "default",
		"Experimental VR control bar depth keeps the original choices and default")
	check(fields.stick_seek_overlay.value and not fields.stick_seek_overlay.get("switch", false) and fields.stick_seek_overlay.choices.size() == 2
		and rows.find(fields.stick_seek_overlay) + 1 == rows.find(fields.grid_media),
		"Thumbstick progress visibility precedes the grid rows and defaults on")
	check(fields.grid_media.value == "video" and fields.grid_media.choices.size() == 3,
		"Screen-adjustment grid defaults to videos with off/video/video-photo choices")
	check(orders.interface.back() == "grid_in_3d_scenes" and not fields.grid_in_3d_scenes.value and fields.grid_in_3d_scenes.choices.size() == 2,
		"Grid scene scope is the final Display row and defaults to non-3D scenes")
	var refresh_values: Array = fields.refresh_cap.choices.map(func(option): return option.value)
	var expected_caps: Array = Quality.refresh_choices(main.low_end_gpu)
	check(refresh_values == expected_caps and fields.refresh_cap.choices.all(func(option): return str(option.label).contains("Hz") and not str(option.get("hint", "")).is_empty()),
		"Refresh choices name their rate in Hz and explain the trade-off")
	# A switch is its whole row; the title of any other setting explains it and does nothing.
	var explained := {}
	var hints: Array = []
	for page in ["output", "rendering"]:
		main.recent_menu.open_settings_page(page)
		hints.append_array(main.recent_menu._tips.values())
		for button in main.recent_menu._buttons:
			if not button.has("settings_row"): continue
			var tip := str(main.recent_menu._tips.get(button.target, ""))
			var row: Dictionary = main.recent_menu.rows[button.settings_row]
			for text in [Quality.SCALE_INFO, Quality.DYNAMIC_RESOLUTION_INFO, Quality.SCENE_FOVEATION_INFO, Quality.REFRESH_INFO, Quality.SUPERSAMPLING_INFO, Quality.SHARPNESS_INFO]:
				if tip.contains(I18n.t(text)) and button.enabled == row.get("switch", false): explained[text] = true
	check(explained.size() == 6, "Pointing at a title explains the setting without making its row clickable")
	check(fields.sharpness.choices.all(func(option): return not str(option.get("hint", "")).is_empty())
		and hints.has(I18n.t(Quality.SHARPNESS_HINTS[2])), "Each sharpness choice has a technical hint")
	var switches: Array = main.recent_menu.choices.targets.keys().filter(func(id):
		return main.recent_menu.choices.targets[id].get("key") == "dynamic_resolution")
	check(switches.size() == 1 and main.recent_menu.choices.action(switches[0]), "The dynamic resolution switch is clickable")
	var persisted := ConfigFile.new()
	check(not main.display.dynamic_resolution and not main._library_settings().dynamic_resolution and not main._library_settings().display_quality_pending
		and persisted.load(path) == OK and not persisted.get_value("video", "dynamic_resolution", true), "Off applies immediately and saves without a restart")
	check(main.display.scene_foveation, "Switching off dynamic resolution leaves scene foveation enabled")
	var foveation_targets: Array = main.recent_menu.choices.targets.keys().filter(func(id):
		return main.recent_menu.choices.targets[id].get("key") == "scene_foveation")
	check(foveation_targets.size() == 1 and main.recent_menu.choices.action(foveation_targets[0]), "The scene foveation switch is clickable")
	check(not main.display.scene_foveation and not main._library_settings().scene_foveation and not main._library_settings().display_quality_pending
		and persisted.load(path) == OK and not persisted.get_value("video", "scene_foveation", true), "Scene foveation applies and saves without a restart")
	main._on_setting_changed("display_quality",2)
	main._on_setting_changed("sharpness",0.6)
	main._on_setting_changed("supersampling", 0)
	main._on_setting_changed("refresh_cap", 72)
	main._on_setting_changed("refresh_cap", 75)
	settings.load(path)
	check(Quality.load_supersampling(settings) == 0, "Supersampling off persists")
	var unsaved := ConfigFile.new()
	check(Quality.load_supersampling(unsaved) == Quality.DEFAULT_SUPERSAMPLING and Quality.load_supersampling(unsaved, true) == 0, "Only low-end GPUs default to unfiltered compositor layers")
	unsaved.set_value("video", "supersampling", 2)
	check(Quality.load_supersampling(unsaved, true) == 2, "A saved supersampling choice survives the low-end default")
	check(Quality.load_refresh_cap(settings, false) == 72, "Power-saving refresh persists and unknown rates are ignored")
	var layer := preload("res://scripts/video_layer.gd").new(null)
	layer._settings = true
	for mode in 3:
		layer.supersampling = mode
		var filters := int(layer.layer_values(main.video, main.video.view_camera.get_parent())[18])
		check(filters & 3 == [0, 1, 2][mode] and filters & 8 != 0, "Layer supersampling %d is independent of sharpening" % mode)
	check(not bool(ProjectSettings.get_setting("xr/openxr/extensions/meta/dynamic_resolution", true)), "Runtime cannot silently lower chosen video/menu render quality")
	check(main.display.capabilities().meta_dynamic_resolution_enabled == false and main.display.capabilities().render_target_size_scope == "allocated_eye_buffer", "Diagnostics distinguish allocated buffers from dynamic render regions")
	check(main.display.render_scale == 1.1, "Quality keeps current XR targets until restart")
	check(main._library_settings().display_quality_pending, "Pending quality is visible")
	while main.recent_menu.close_settings_page(): pass
	main.recent_menu._activate(main.recent_menu.TAB_BASE + main.recent_menu.DISPLAY_TAB)
	var rendering_link: Dictionary = main.recent_menu.rows.filter(func(row): return row.get("settings_page") == "rendering")[0]
	check(rendering_link.get("detail") == I18n.t("Restart to apply"), "The link to the rendering page still shows the restart reminder")
	check(main.video.sharpness == 0.6 and main.photo.sharpness == 0.6, "Sharpness applies to both media types")
	check(main.photo._detail_material.get_shader_parameter("sharpness") == 0.6, "Photo magnifier matches")
	settings.load(path)
	check(Quality.load_quality(settings) == 2 and Quality.load_sharpness(settings) == 0.6, "Settings persist")
	main._on_setting_changed("sharpness",0.0)
	check(main.video.material.get_shader_parameter("sharpness") == 0.0, "Off restores neutral shader")
	var host := HostProbe.new()
	main.platform_plugin = host
	main.recent_menu._activate_hit({"target": main.recent_menu.RESTART_APP, "hand": "right_hand"})
	check(host.requests.is_empty(), "Restart waits for a separate confirming press")
	main.recent_menu.app_actions.release("right_hand")
	main.recent_menu._activate_hit({"target": main.recent_menu.RESTART_APP, "hand": "right_hand"})
	main.recent_menu.app_actions.release("right_hand")
	await process_frame; await process_frame; await process_frame
	check(host.requests == [true], "Restart button calls Android once and saves settings")
	main.platform_plugin = null
	main.recent_menu.dismiss(); main.queue_free()
	await process_frame
	main = Main.new()
	main.settings_path = path
	main.gpu_adapter = "Adreno (TM) 840"
	root.add_child(main)
	check(not main._library_settings().depth_full_size and not main._menu_state().depth_full_size, "Turning off full 4K survives restart on another 4K-capable GPU")
	check(main.display.render_scale == 1.25, "Restart applies saved quality globally")
	check(not main.display.dynamic_resolution and not main._library_settings().dynamic_resolution, "Off survives restart and a render scale change")
	main._on_setting_changed("dynamic_resolution", true)
	check(main.display.dynamic_resolution and persisted.load(path) == OK and persisted.get_value("video", "dynamic_resolution", false),
		"Turning dynamic resolution back on applies and saves")
	check(not main.display.scene_foveation and not main._library_settings().scene_foveation, "Scene foveation Off survives restart and changes to dynamic resolution")
	main._on_setting_changed("scene_foveation", true)
	check(main.display.scene_foveation and persisted.load(path) == OK and persisted.get_value("video", "scene_foveation", false),
		"Turning scene foveation back on applies and saves")
	check(main.wrist_watch.color_choice == "white", "Restart restores the last watch color selected")
	main._on_setting_changed("watch_color", "unknown")
	check(main.wrist_watch.color_choice == "mint" and main._library_settings().watch_color == "mint", "Unknown color falls back consistently")
	check(not main._library_settings().display_quality_pending, "Restart clears pending label")
	check(not main.low_end_gpu and main.video.sharpness == 0.0, "Adreno 840 keeps the saved sharpness")
	main.platform_plugin = host
	main.recent_menu.section = main.recent_menu.Section.SETTINGS
	main.recent_menu.refresh()
	main.recent_menu._activate_hit({"target": main.recent_menu.QUIT_APP, "hand": "right_hand"})
	check(host.requests == [true], "Close waits for a separate confirming press")
	main.recent_menu.app_actions.release("right_hand")
	main.recent_menu._activate_hit({"target": main.recent_menu.QUIT_APP, "hand": "right_hand"})
	main.recent_menu.app_actions.release("right_hand")
	await process_frame; await process_frame; await process_frame
	check(host.requests == [true, false], "Close button requests actual application exit")
	main.platform_plugin = null
	main.recent_menu.dismiss(); main.queue_free()
	await process_frame
	DirAccess.remove_absolute(path)
	var fresh_path := "user://quality_low_end_%d.cfg" % Time.get_ticks_usec()
	var fresh := ConfigFile.new()
	fresh.set_value("appearance", "background", "dark")
	fresh.save(fresh_path)
	main = Main.new()
	main.settings_path = fresh_path
	main.gpu_adapter = "Adreno (TM) 650"
	root.add_child(main)
	check(not main._library_settings().depth_full_size and not main._menu_state().depth_full_size, "Adreno 650 keeps full 4K off by default")
	main._on_setting_changed("depth_full_size", true)
	check(main._library_settings().depth_full_size and main._menu_state().depth_full_size, "Older GPUs still allow full 4K by choice")
	check(main.display.render_scale == 1.0 and main._library_settings().display_quality == Quality.AUTO and not main._library_settings().display_quality_pending, "Low-end tier starts at Standard through auto quality")
	check(main.low_end_gpu and main.video.sharpness == 0.0 and main.photo.sharpness == 0.0, "Low-end tier starts without sharpening")
	check(main.get_viewport().msaa_3d == Viewport.MSAA_2X, "Low-end tier takes 2x multisampling")
	check(main._library_settings().output_width == Quality.AUTO_OUTPUT and main._library_settings().sharpness == 0.0, "Menu shows auto output and sharpness off")
	main.recent_menu.section = main.recent_menu.Section.SETTINGS
	main.recent_menu.tab = main.recent_menu.VIDEO_TAB
	main.recent_menu.refresh()
	main.recent_menu.open_settings_page("output")
	var resolution: Array = main.recent_menu.rows.filter(func(row): return row.get("key", "") == "output_width")
	check(resolution.size() == 1 and resolution[0].value == Quality.AUTO_OUTPUT and resolution[0].choices[0].value == Quality.AUTO_OUTPUT, "Resolution offers auto first")
	var memory_rows: Array = main.recent_menu.rows.filter(func(row): return row.get("key", "") == "memory_mode")
	check(memory_rows.size() == 1 and main.recent_menu.rows.find(memory_rows[0]) > main.recent_menu.rows.find(resolution[0])
		and memory_rows[0].value == Quality.MEMORY_AUTO and memory_rows[0].choices.size() == 3
		and memory_rows[0].choices.all(func(option): return not str(option.get("hint", "")).is_empty()),
		"Memory follows output resolution with auto, standard and saver")
	check(main.memory_saver, "XR2 Gen1 class GPU uses the memory saver automatically")
	check(main._matte_backend() == "cpu" and main._library_settings().matte_backend == "cpu"
		and main._alpha_fps() == main.ALPHA_FPS_DEFAULT and main._alpha_profile() == main.LOW_END_ALPHA_PROFILE
		and main._library_settings().alpha_profile_default == main.LOW_END_ALPHA_PROFILE and main._library_settings().alpha_fps_default == main.ALPHA_FPS_DEFAULT,
		"XR2 Gen1 class GPU mattes on the CPU: AI passthrough starts at 30 FPS with the 256 model, marked as its defaults")
	main._on_setting_changed("matte_backend", "gpu")
	check(main._matte_backend() == "gpu" and main.settings.get_value("alpha", "matte_backend", "") == "gpu"
		and main._alpha_fps() == main.LOW_END_ALPHA_FPS and main._library_settings().alpha_fps_default == main.LOW_END_ALPHA_FPS,
		"Matting moved to that GPU by choice starts at 15 FPS, and the choice is saved")
	main._on_setting_changed("matte_backend", "cpu")
	check(main._matte_backend() == "cpu" and main._alpha_fps() == main.ALPHA_FPS_DEFAULT, "Back on the CPU the rate is 30 again")
	check(main._library_settings().matte_model == "lite" and main._menu_state().get("matte_model", "") == "lite", "Matting starts with the new model")
	main._on_setting_changed("matte_model", "fast")
	check(main.settings.get_value("alpha", "matte_model", "") == "fast" and main._library_settings().matte_model == "fast"
		and main._menu_state().get("matte_model", "") == "fast", "The standard matting model is saved and shown in both menus")
	main._on_setting_changed("matte_model", "lite")
	check(main.settings.get_value("alpha", "matte_model", "") == "lite", "And back to the new model")
	main.low_end_gpu = false
	check(main._alpha_fps_default() == 40 and main._menu_state().alpha_fps_default == 40, "Newer chips start AI passthrough at 40 FPS")
	main.low_end_gpu = true
	main._on_setting_changed("memory_mode", Quality.MEMORY_STANDARD)
	check(not main.memory_saver and Quality.load_memory_choice(main.settings) == Quality.MEMORY_STANDARD, "Standard memory overrides the device and persists")
	check(not main.recent_menu._display_rendering_rows(main._library_settings()).any(func(row): return row.get("key", "") == "qiyu_shadow_lift"), "Shadow lift is only offered on QIYU")
	var sharp_rows := func() -> Array: return main.recent_menu._display_rendering_rows(main._library_settings()).filter(func(row): return row.get("key", "") == "qiyu_sharp")
	check(sharp_rows.call().is_empty(), "Sharp display is only offered where it works")
	QiyuController.sharp_supported = true
	QiyuController.sharp = true
	check(sharp_rows.call().size() == 1 and sharp_rows.call()[0].value == true and sharp_rows.call()[0].hint == "", "Sharp display is on by default")
	var offers_dynamic := func() -> bool: return main.recent_menu._display_rendering_rows(main._library_settings()).any(func(row): return row.get("key", "") == "dynamic_resolution")
	check(not offers_dynamic.call(), "Running sharp display hides dynamic resolution")
	main._on_setting_changed("qiyu_sharp", false)
	check(sharp_rows.call()[0].value == false and sharp_rows.call()[0].hint == "Restart to apply" and QiyuController.sharp, "Sharp display waits for a restart")
	main._on_setting_changed("qiyu_sharp", true)
	QiyuController.sharp_supported = false
	QiyuController.sharp = false
	var sphere_rows := func(shown: Dictionary) -> Array: return main.recent_menu._video_output_rows(shown).filter(func(row): return row.get("key", "") == "yvr_vr_layer")
	check(sphere_rows.call(main._library_settings()).is_empty(), "Sharp VR video is only offered on YVR")
	var yvr: Dictionary = main._library_settings()
	yvr.yvr_vr_layer_supported = true
	check(sphere_rows.call(yvr).size() == 1 and sphere_rows.call(yvr)[0].value == 0 and sphere_rows.call(yvr)[0].hint == "", "and starts off there")
	yvr.yvr_vr_layer_refused = true
	check(sphere_rows.call(yvr)[0].hint == "Not supported by this headset", "A refusal is said beside it")
	var route_rows := func(shown: Dictionary) -> Array: return main.recent_menu._video_output_rows(shown).filter(func(row): return row.get("key", "") == "layer_route")
	check(route_rows.call(main._library_settings()).is_empty(), "Without layers there is no other way to show pages and videos")
	var layered: Dictionary = main._library_settings()
	layered.layer_route_supported = true
	check(route_rows.call(layered).size() == 1 and route_rows.call(layered)[0].value == 0 and route_rows.call(layered)[0].choices.size() == 2, "With them the choice is offered, on Standard")
	main._on_setting_changed("layer_route", 1)
	check(preload("res://scripts/layer_route.gd").eye_buffer and int(main.settings.get_value("video", "layer_route")) == 1, "Compatible applies at once and is kept")
	check(route_rows.call(main._library_settings())[0].value == 1, "and can always be undone")
	main._on_setting_changed("layer_route", 0)
	check(not preload("res://scripts/layer_route.gd").eye_buffer and int(main.settings.get_value("video", "layer_route")) == 0, "Standard comes back at once")
	check(offers_dynamic.call(), "Other headsets keep dynamic resolution")
	QiyuController.vr700 = true
	check(not offers_dynamic.call(), "VR700 without sharp display hides dynamic resolution")
	QiyuController.vr700 = false
	var was_runtime := QiyuController.runtime
	QiyuController.runtime = true
	check(not offers_dynamic.call(), "The QIYU factory runtime hides dynamic resolution")
	main.video.color_grade.apply(main.video.material)
	check(not QiyuController.shadow_lift and is_equal_approx(float(main.video.material.get_shader_parameter("display_gamma")), 1.0), "QIYU shadow lift starts off: decode only")
	var lift_rows: Array = main.recent_menu._display_rendering_rows(main._library_settings()).filter(func(row): return row.get("key", "") == "qiyu_shadow_lift")
	check(lift_rows.size() == 1 and lift_rows[0].value == false and lift_rows[0].choices.size() == 2, "QIYU offers shadow lift, off")
	main._on_setting_changed("qiyu_shadow_lift", true)
	check(QiyuController.shadow_lift and bool(main.settings.get_value("video", "qiyu_shadow_lift")) and is_equal_approx(float(main.video.material.get_shader_parameter("display_gamma")), QiyuController.DISPLAY_GAMMA), "Shadow lift applies at once and persists")
	QiyuController.runtime = false
	main.video.color_grade.apply(main.video.material)
	check(is_equal_approx(QiyuController.display_gamma(), 1.0) and not bool(main.video.material.get_shader_parameter("display_decode"))
		and is_equal_approx(float(main.video.material.get_shader_parameter("display_gamma")), 1.0), "A saved shadow lift never reaches other headsets")
	QiyuController.runtime = true
	main._on_setting_changed("qiyu_shadow_lift", false)
	check(is_equal_approx(float(main.video.material.get_shader_parameter("display_gamma")), 1.0), "Shadow lift turns off at once")
	var was_linear := QiyuController.linear_eye_buffer
	check(ProjectSettings.has_setting("shader_globals/qiyu_menu_decode") and int(ProjectSettings.get_setting("shader_globals/qiyu_menu_decode").value) == 0, "Menus are not decoded unless the QIYU factory runtime registers")
	QiyuController.linear_eye_buffer = false
	QiyuController.apply_menu_decode()
	check(QiyuController.menu_decode_mode() == 1, "QIYU menus take the pictures' decode")
	QiyuController.linear_eye_buffer = true
	QiyuController.apply_menu_decode()
	check(QiyuController.menu_decode_mode() == 2, "QIYU menus are dithered in a linear eye buffer")
	for shader in ["web_browser_page", "airplay_mirror"]:
		var page := ShaderMaterial.new()
		page.shader = load("res://shaders/%s.gdshader" % shader)
		QiyuController.apply_page_decode(page)
		check(bool(page.get_shader_parameter("decode_srgb")) and bool(page.get_shader_parameter("decode_dither")), "%s is dithered like video in a linear eye buffer" % shader)
		QiyuController.runtime = false
		QiyuController.apply_page_decode(page)
		check(not bool(page.get_shader_parameter("decode_srgb")) and not bool(page.get_shader_parameter("decode_dither")), "%s stays as it is on other headsets" % shader)
		QiyuController.runtime = true
	QiyuController.runtime = false
	QiyuController.apply_menu_decode()
	check(QiyuController.menu_decode_mode() == 0, "Other headsets never decode menus")
	QiyuController.linear_eye_buffer = was_linear
	QiyuController.runtime = was_runtime
	check_menu_work(main)
	check_neo3_refresh(main)
	main.recent_menu.dismiss(); main.queue_free()
	await process_frame
	DirAccess.remove_absolute(fresh_path)
	for failure in failures: push_error(failure)
	print("Global display quality: ", "passed" if failures.is_empty() else failures)
	quit(0 if failures.is_empty() else 1)

## What counts as working a menu: opening, closing, pressing, letting go, scrolling. Pointing does not.
func check_menu_work(main: Main) -> void:
	var noted := func() -> bool:
		main.display._menu_quiet_until = 0
		main._note_menu_work(main._active_menu())
		return main.display._menu_quiet_until > Time.get_ticks_usec() + 2000000
	if not main.recent_menu.visible: main._show_recent_menu()
	check(main._active_menu() != null, "A menu is open")
	noted.call()
	check(not noted.call(), "An open menu left alone is not work")
	main._update_menu_pointer("right_hand")
	check(not noted.call(), "Pointing at a menu is not work")
	main._update_menu_pointer("right_hand", true)
	check(noted.call() and not noted.call(), "A press is work, once")
	main._on_pointer_release("trigger_click", "right_hand")
	check(noted.call(), "Letting go, where buttons act, is work")
	main._process_stick_input(Vector2(0.0, 0.1), Vector2.ZERO, 0.01)
	check(not noted.call(), "A resting stick is not work")
	main._debug_sticks = {"left_hand": Vector2(0.0, 0.9)}
	main._process_stick_input(Vector2(0.0, 0.9), Vector2.ZERO, 0.01)
	main._debug_sticks = {}
	check(noted.call(), "Scrolling with a stick is work")
	main.recent_menu.dismiss()
	check(main._active_menu() != main.recent_menu and noted.call() and not noted.call(), "Closing is work, once")
	main._show_recent_menu()
	check(noted.call(), "Opening is work")

func check_neo3_refresh(main: Main) -> void:
	var panel := Neo3Display.new()
	main.display = panel
	main._pico_build = true
	var menu := main.recent_menu
	menu.tab = menu.VIDEO_TAB
	menu.refresh()
	menu.open_settings_page("output")
	var row := func() -> Dictionary:
		return menu.rows.filter(func(item): return item.get("key") == "refresh_cap")[0]
	var initial: Dictionary = row.call()
	check(main.low_end_gpu and initial.value == 72 and initial.choices.map(func(item): return item.value) == [120, 90, 72],
		"Neo 3 lists 120 Hz on Adreno 650 and defaults to power saving")
	menu._set_scroll(menu.rows.find(initial))
	var target := -1
	for id in menu.choices.targets.keys(): # Three long names are a list: open it first.
		if menu.choices.targets.get(id, {}).get("kind") == "open" and menu.choices.targets[id].get("key") == "refresh_cap": menu.choices.action(id); break
	for id in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[id]
		if item.get("key") == "refresh_cap" and item.get("kind") == "choose" and item.get("value") == 120: target = id
	check(target >= 0 and menu.choices.action(target), "The 120 Hz choice is clickable")
	var saved := ConfigFile.new()
	check(saved.load(main.settings_path) == OK and saved.get_value("video", "refresh_cap", 0) == 120 and row.call().value == 120,
		"Selecting 120 Hz on Neo 3 updates the menu and persists")
	main.video.video_layer = VideoLayer.new(null)
	main.video.layer_enabled = true
	main.video.local_uri = "file:///neo3.mp4"
	main.video.media.state = "playing"
	main.video.media.playback = {"details": {"container_fps": "60"}}
	main._sync_display_policy()
	main._refresh_since -= main.REFRESH_SETTLE_MS
	main._sync_display_policy()
	check(panel.refresh_preference == 120.0 and main._playback_diagnostic_sample().cap == 120
		and JSON.parse_string(main._diagnostic_header().trim_prefix("Player: ")).refresh_cap == 120,
		"Neo 3 matches 60 fps to 120 Hz and reports the selected cap")
	panel.rates = [72.0, 90.0]
	menu.refresh()
	main._sync_display_policy()
	check(main._refresh_wanted == 90.0 and row.call().value == 90 and row.call().choices.size() == 2
		and main._playback_diagnostic_sample().cap == 90, "Withdrawing 120 Hz updates both the menu and playback")
	panel.rates.append(120.0)
	menu.refresh()
	main._sync_display_policy()
	check(main._refresh_wanted == 120.0 and row.call().value == 120, "The experimental mode returns without losing the preference")
	var now := Time.get_ticks_msec()
	for second in 5: main.video.check_refresh_load(120.0, false, now + (second + 1) * 1000, 80.0)
	main._sync_display_policy()
	check(main.video.refresh_overloaded and main._refresh_wanted == 0.0 and row.call().value == 120,
		"Slow 120 Hz playback falls back to the menu rate for this film and keeps the preference")
