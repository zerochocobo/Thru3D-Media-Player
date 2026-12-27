extends SceneTree

const Menu := preload("res://scripts/player_menu.gd")
var state := {"has_video": true, "geometry": 1, "playing": true, "playback_state": "playing", "alpha_requested": true,
	"has_previous_video": true, "has_next_video": true,
	"alpha_enabled": false, "stereo": true, "swap_eyes": false, "projection": "Fisheye", "profile": "512x512",
	"volume": 90, "muted": false, "audio_available": true, "audio_tracks": 2, "audio_track": 2,
	"text_subtitle_tracks": 2, "subtitle_track": 3, "capabilities_available": true,
	"subtitle_options": [{"id": 1, "codec": "subrip", "title": "旅行记录.zh-CN.srt"},
		{"id": 3, "codec": "ass", "title": "旅行记录.双语.ass"}, {"id": 8, "codec": "webvtt", "title": "Travel.journal.en.vtt"},
		{"id": 11, "codec": "subrip", "title": "旅行记录.导演评论.srt"}],
	"title": "中文字幕 😀 旅行记录 " + "界".repeat(40), "source_size": "3840 x 1920", "codec": "hevc",
	"position_ms": 123456, "duration_ms": 600000, "xr_state": "focused", "layer_available": true, "grade_on_layer": true, "error": "PERMISSION_LOST: Please select the video again."}

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	# English unless a language preview is asked for (QUEST_UI_LANGUAGE=zh).
	preload("res://scripts/i18n.gd").use(OS.get_environment("QUEST_UI_LANGUAGE") if OS.has_environment("QUEST_UI_LANGUAGE") else "en")
	var output := OS.get_environment("QUEST_PLAYER_MENU_PREVIEW_DIR")
	if output.is_empty():
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 900)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 60
	viewport.add_child(camera)
	var menu := Menu.new()
	menu.state_provider = func(): return state
	camera.add_child(menu)
	menu.position.y = -0.45
	menu.toggle()
	var snapshots: Dictionary = {}
	var overflow_pixels: Dictionary = {}
	var failures: Array[String] = []
	for section in Menu.TABS.size():
		menu.section = section
		menu.refresh()
		var hover_rect: Rect2 = menu._buttons[mini(5, menu._buttons.size() - 1)].rect
		var hover_centre := hover_rect.get_center()
		menu.update_pointer("left_hand", menu.to_global(Vector3(hover_centre.x, hover_centre.y, 0.1)), -menu.global_basis.z, true)
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := viewport.get_texture().get_image()
		var top_left := camera.unproject_position(menu.to_global(Vector3(-0.775, 1.3, 0)))
		var bottom_right := camera.unproject_position(menu.to_global(Vector3(0.775, -0.54, 0)))
		# The battery and clock pill sits under the panel on purpose.
		var pill: Node3D = menu.device_status
		var half: Vector2 = pill._pill.mesh.size / 2
		var pill_min := camera.unproject_position(pill.to_global(Vector3(-half.x, half.y, 0)))
		var pill_max := camera.unproject_position(pill.to_global(Vector3(half.x, -half.y, 0)))
		var footer_bounds: Array[Rect2] = []
		for button in menu._buttons:
			if button.target not in [menu.FOLLOW, menu.TEMP_PASSTHROUGH]: continue
			var rect: Rect2 = button.rect
			var start := camera.unproject_position(menu.to_global(Vector3(rect.position.x,rect.end.y,0)))
			var end := camera.unproject_position(menu.to_global(Vector3(rect.end.x,rect.position.y,0)))
			footer_bounds.append(Rect2(start,end-start))
		if menu._tooltip and menu._tooltip.visible:
			var tip_half: Vector2 = menu._tooltip.mesh.size / 2
			var start := camera.unproject_position(menu._tooltip.to_global(Vector3(-tip_half.x,tip_half.y,0)))
			var end := camera.unproject_position(menu._tooltip.to_global(Vector3(tip_half.x,-tip_half.y,0)))
			footer_bounds.append(Rect2(start,end-start))
		var overflow := 0
		for y in image.get_height():
			for x in image.get_width():
				if x >= top_left.x and x <= bottom_right.x and y >= top_left.y and y <= bottom_right.y:
					continue
				if x >= pill_min.x and x <= pill_max.x and y >= pill_min.y and y <= pill_max.y:
					continue
				if footer_bounds.any(func(rect): return rect.has_point(Vector2(x,y))): continue
				var pixel := image.get_pixel(x, y)
				if minf(pixel.r, minf(pixel.g, pixel.b)) > 0.8: overflow += 1
		overflow_pixels[str(section)] = overflow
		if overflow != 0: failures.append("Text outside backdrop at section %d: %d" % [section, overflow])
		if image.save_png(output.path_join("section_%d.png" % section)) != OK:
			quit(1)
			return
		snapshots[str(section)] = menu.text_snapshot()
	menu.section = 1
	state.geometry = 0
	state.stereo = false
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("settings-flat.png"))
	for detail in ["screen", "color_grade"]:
		state.geometry = 1 if detail == "subtitle_distance" else 0
		menu._adjustment = "picture" if detail == "color_grade" else detail
		menu._picture_tab = 1; menu._picture_advanced = detail == "color_grade"
		for page in (3 if detail == "color_grade" else 1):
			menu._grade_page = page
			menu.refresh()
			await process_frame
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_png(output.path_join("%s_%d.png" % [detail, page]))
	# The plugins tab: each plugin's switch alone while off, its two rows beneath it while on.
	state.merge({"picture_quality_supported": true, "picture_quality_available": true, "picture_quality": true,
		"picture_anime4k_mode": 1, "picture_anime4k_tier": 1, "picture_anime4k_blocker": "", "picture_anime4k_tiers": [true, true, true, false],
		"picture_mono_style": 1, "picture_mono_grain": 1})
	menu._adjustment = "picture"; menu._picture_advanced = false; menu._picture_tab = 2
	for plugins in [[false, false], [true, false], [false, true], [true, true]]:
		state.picture_anime4k = plugins[0]
		state.picture_mono = plugins[1]
		menu.refresh()
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join("plugins_%s%s.png" % ["on" if plugins[0] else "off", "_mono" if plugins[1] else ""]))
	state.picture_anime4k = false
	state.picture_mono = false
	menu._adjustment = ""
	state.geometry = 1
	state.stereo = true
	state.error = ""
	state.title = "Travel journal · VR180"
	state.alpha_enabled = true
	menu.section = 0
	menu.refresh()
	menu.update_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, false)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("playback.png"))
	# Flat 2D source: depth is a first-level control beside Alpha, with the picker closed.
	state.title = "Travel journal · 2D"
	state.geometry = 0
	state.stereo = false
	state.alpha_requested = false
	state.alpha_enabled = false
	state["depth_requested"] = true
	state["depth_enabled"] = true
	menu.refresh()
	var depth_rect: Rect2 = menu._buttons.filter(func(b): return b.target == 112)[0].rect
	menu.update_pointer("left_hand", menu.to_global(Vector3(depth_rect.get_center().x, depth_rect.get_center().y, 0.1)), -menu.global_basis.z, true)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("playback_depth.png"))
	# Requested but not running yet (cold model compile): the 3D icon carries a spinning ring.
	state["depth_enabled"] = false
	menu.update_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, false)
	menu.refresh()
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if not menu._depth_busy or not menu._depth_busy.visible: push_error("Preparing 3D must show the busy ring")
	viewport.get_texture().get_image().save_png(output.path_join("playback_depth_preparing.png"))
	state.title = "Travel journal · VR180"
	state.geometry = 1
	state.stereo = true
	state.alpha_requested = true
	state.alpha_enabled = true
	state["depth_requested"] = false
	state["depth_enabled"] = false
	# Video mode grid open, a ray resting on the Alpha button: its name shows above it.
	menu._mode_open = true
	menu.refresh()
	var alpha_rect: Rect2 = menu._buttons.filter(func(b): return b.target == 104)[0].rect
	menu.update_pointer("left_hand", menu.to_global(Vector3(alpha_rect.get_center().x, alpha_rect.get_center().y, 0.1)), -menu.global_basis.z, true)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("playback_modes.png"))
	if not menu._tooltip or not menu._tooltip.visible or menu._tooltip.get_child(0).text != preload("res://scripts/i18n.gd").t("AI portrait passthrough"):
		failures.append("Hovered bar icon shows its name")
	# Fisheye: lens angles under the layouts; a top-bottom source lit.
	state["geometry"] = 2
	state["stereo"] = true
	state["top_bottom"] = true
	state["fisheye_fov"] = 200
	state["mode_lock"] = {"geometry": 2, "layout": 2, "depth": false, "fisheye_fov": 200} # lock marks on Fisheye and 3D TB
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("playback_modes_fisheye.png"))
	if menu._buttons.filter(func(b): return b.target >= menu.MODE_LENS and b.target < menu.MODE_LENS + 4).size() != 4:
		failures.append("Fisheye shows four lens angles")
	# The independent source-mask switch beside projection choices; the bar's AI greys out.
	state["top_bottom"] = false; state["mode_lock"] = {}; state["packed_mask_available"] = true; state["packed_mask"] = true
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("playback_modes_fisheye_mask.png"))
	if not menu._buttons.any(func(b): return b.target == Menu.MODE_PACKED and b.base_color == Menu.SELECTED): failures.append("The built-in mask switch is shown on")
	if menu._buttons.any(func(b): return b.target == 104 and b.enabled): failures.append("The bar passthrough is greyed out with the built-in mask")
	state["packed_mask"] = false; state["packed_mask_available"] = false; state["top_bottom"] = true
	state["stereo_half"] = true
	state["mode_lock"] = {"geometry": 2, "layout": 4, "depth": false, "fisheye_fov": 200}
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("playback_modes_half_tb.png"))
	if not menu._lit_modes.has(menu.MODE_STEREO + 6): failures.append("Half TB tile is selected")
	if menu._buttons.any(func(b): return b.target in [Menu.MODE_STEREO + 2, Menu.MODE_STEREO + 3]): failures.append("Video modes contain removed auxiliary row")
	var order := menu._buttons.filter(func(b): return b.target >= Menu.MODE_PROJECTION and b.target <= Menu.MODE_EAC).map(func(b): return b.target)
	if order != [Menu.MODE_PROJECTION, Menu.MODE_PROJECTION + 1, Menu.MODE_PROJECTION + 3, Menu.MODE_PROJECTION + 2, Menu.MODE_EAC]: failures.append("Incorrect projection order")
	if preload("res://scripts/i18n.gd").language == "zh" and not menu.text_snapshot().contains("3D上下"): failures.append("Chinese TB label is missing")
	for a in menu._buttons:
		if a.target < Menu.MODE_PROJECTION or a.target >= Menu.MODE_LENS + 4: continue
		for corner in [a.rect.position, a.rect.end]:
			var pixel := camera.unproject_position(menu.to_global(Vector3(corner.x, corner.y, 0)))
			if not Rect2(Vector2.ZERO, Vector2(viewport.size)).has_point(pixel): failures.append("Mode tile clipped: %d" % a.target)
		for b in menu._buttons:
			if b.target <= a.target or b.target < Menu.MODE_PROJECTION or b.target >= Menu.MODE_LENS + 4: continue
			if a.rect.intersects(b.rect): failures.append("Mode tiles overlap: %d %d" % [a.target, b.target])
	state["stereo_half"] = false
	var prior := state.duplicate()
	state["geometry"] = 3; state["youtube_eac"] = true; state["mode_lock"] = {}; state["top_bottom"] = false
	state["projection"] = "YouTube EAC"; state["title"] = "Travel journal · 3D EAC"
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("youtube-eac.png"))
	if not menu._lit_modes.has(Menu.MODE_EAC) or menu._lit_modes.has(Menu.MODE_PROJECTION + 3): failures.append("EAC projection selection")
	var modern := preload("res://scripts/modern_ui/player.gd").new()
	modern.ui_prefs.layout = "modern"
	modern.state_provider = func(): return state
	camera.add_child(modern)
	modern.position = menu.position
	menu.visible = false
	modern.toggle(); modern._mode_open = true; modern.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("youtube-eac-modern.png"))
	if not modern._lit_modes.has(Menu.MODE_EAC): failures.append("Modern EAC projection selection")
	modern.free()
	menu.visible = true
	state = prior
	menu._mode_open = false
	# Volume slider raised from the sound icon.
	state["volume"] = 35
	menu._volume_open = true
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("playback_volume.png"))
	if menu._buttons.filter(func(b): return b.target == menu.VOLUME).size() != 1:
		failures.append("Sound icon raises the volume slider")
	menu._volume_open = false
	# Match Main's below-eye transport pose; the enlarged subtitle popup extends above the bar.
	menu.transform = Transform3D(Basis.IDENTITY, Vector3(0, -0.45, -1.4))
	camera.fov = 60
	menu._activate(110)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var popup: MeshInstance3D
	for item in menu._decorations:
		if item is MeshInstance3D and item.mesh is QuadMesh and is_equal_approx(item.mesh.size.x, 1.10): popup = item
	if popup:
		var upper := camera.unproject_position(popup.to_global(Vector3(0, popup.mesh.size.y / 2, 0)))
		if upper.y < 10: failures.append("Upright subtitle popup is clipped at the top")
	viewport.get_texture().get_image().save_png(output.path_join("subtitles-selected.png"))
	menu._activate(Menu.SUBTITLE_PLACEMENT)
	state.subtitle_direction = 1
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("subtitles-vertical.png"))
	state.subtitle_direction = 0
	menu.refresh()
	if menu._subtitle_ids.values() != [0, 3, 1, 8]: failures.append("Subtitle picker must show Off, the selected track, then the remaining IDs")
	if menu._subtitle_detail_group() != "appearance" or menu.choices.sliders.size() != 3:
		failures.append("Selected authored subtitles open the appearance detail by default")
	menu._activate(Menu.SUBTITLE_APPEARANCE)
	if menu._subtitle_detail_group() != "appearance" or menu.choices.sliders.is_empty(): failures.append("Pressing the open tab keeps its controls")
	menu._activate(Menu.SUBTITLE_APPEARANCE)
	# Capture the complete expanded list, including its header and close control.
	camera.fov = 75
	if menu.choices.sliders.size() != 3:
		failures.append("Expanded VR placement must show both axes and distance")
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("subtitles-distance-popup.png"))
	var saved_subtitle_options: Array = state.subtitle_options.duplicate(true)
	state.subtitle_options = saved_subtitle_options.slice(0, 3)
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("subtitles-no-scroll.png"))
	if menu._buttons.any(func(b): return b.target in [Menu.SUBTITLE_UP, Menu.SUBTITLE_DOWN]):
		failures.append("Short subtitle lists must hide scroll controls")
	state.subtitle_options = saved_subtitle_options
	menu.choices.reset()
	menu.refresh()
	state.subtitle_track = 0
	menu.refresh_values()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("subtitles-off.png"))
	menu._activate(110)
	menu.section = 1
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("settings-simplified.png"))
	menu._activate(Menu.SCREEN_SETTINGS)
	state.geometry = 1
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("screen-vr.png"))
	state.geometry = 0
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("screen-flat.png"))
	menu._activate(Menu.SETTINGS_CLOSE)
	menu._activate(110)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("subtitles-flat.png"))
	state.subtitle_options.append({"id": 14, "codec": "hdmv_pgs_subtitle", "title": "Chinese PGS"})
	state.subtitle_track = 14
	menu._subtitle_offset = maxi(0, state.subtitle_options.size() - Menu.SUBTITLE_ROWS)
	menu.refresh()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("subtitles-pgs.png"))
	if menu._subtitle_detail_group() != "appearance": menu._activate(Menu.SUBTITLE_APPEARANCE)
	# The pages behind the tab are reached from its first one.
	if menu._subtitle_section not in [Menu.SUBTITLE_COMMON, Menu.SUBTITLE_COLORS]: menu._activate(menu._subtitle_section)
	if menu._subtitle_section != Menu.SUBTITLE_COLORS: menu._activate(Menu.SUBTITLE_COLORS)
	if menu.choices.sliders.size() != 1 or not menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_pgs_tint") or menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_style"):
		failures.append("PGS must offer tint and transparency without text color controls")
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join("subtitles-pgs-adjustments.png"))
	camera.fov = 60
	# Default and changed values must retain the row geometry while reset visibility changes.
	for sample in [{"name": "screen-default", "geometry": 0, "scale": 100, "rotation": 0, "speed": 1, "tab": Menu.SCREEN_SETTINGS},
		{"name": "screen-changed", "geometry": 0, "scale": 300, "rotation": 45, "speed": 1, "tab": Menu.SCREEN_SETTINGS},
		{"name": "screen-vr-changed", "geometry": 1, "scale": 300, "rotation": -90, "speed": 1, "tab": Menu.SCREEN_SETTINGS},
		{"name": "playback-default", "geometry": 0, "scale": 100, "rotation": 0, "speed": 1, "tab": Menu.PLAYBACK_SETTINGS},
		{"name": "playback-changed", "geometry": 0, "scale": 100, "rotation": 0, "speed": 2, "tab": Menu.PLAYBACK_SETTINGS}]:
		state.geometry = sample.geometry
		state["screen_scale"] = sample.scale
		state["screen_rotation"] = sample.rotation
		state["playback_speed"] = sample.speed
		menu._activate(sample.tab)
		menu.refresh()
		if sample.tab == Menu.SCREEN_SETTINGS:
			var group := Menu.VR_ORIENTATION_GROUP if sample.geometry else Menu.SCREEN_ROTATION_GROUP
			if menu._expanded_screen_group != group: menu._activate(group)
			if not menu._adjust_rows.has(452): failures.append("Rotation slider missing")
		for button in menu._buttons:
			if not button.has("reset_key"): continue
			var expected: bool = sample.rotation != 0 if button.target == Menu.ROTATION_RESET else sample.speed != 1
			if button.node.visible != expected or button.enabled != expected: failures.append("Reset visibility mismatch")
			if button.node.visible:
				var label: Label3D = button.node.get_child(0)
				if menu.FONT.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x * label.pixel_size > button.rect.size.x - 0.01:
					failures.append("Inline reset text overflow")
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join(sample.name + ".png"))
	FileAccess.open(output.path_join("verification.json"), FileAccess.WRITE).store_string(JSON.stringify({
		"state": "passed" if failures.is_empty() else "failed", "snapshots": snapshots,
		"overflow_white_pixels": overflow_pixels, "failures": failures,
		"scope": "Production player menu desktop OpenGL rendering with supplied state; Quest pixels and physical input unverified"}, "\t"))
	for failure in failures: push_error(failure)
	viewport.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
