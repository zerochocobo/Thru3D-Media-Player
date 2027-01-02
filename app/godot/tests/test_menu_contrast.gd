extends "res://tests/test_second_ui.gd"
## Every panel of both layouts in every palette, at rest and under the ray: no word or icon may vanish into
## its surface once the headset paints translucent plates solid. Arguments: palettes to walk, all without.
const Contrast := preload("res://tests/menu_contrast.gd")
const NameHost := preload("res://tests/capture_name_host.gd")
const CUSTOM := {"dark": {"background": "310d0d", "accent": "d9b4d7", "text": "auto"}, "light": {"background": "e8dcd0", "accent": "9a4f7c", "text": "auto"}}
var seen := {}
var walked := 0
var palettes: Array = []

func _note(menu: Node3D, name: String) -> void:
	for palette: String in palettes:
		if CUSTOM.has(palette): Colors.set_custom(CUSTOM[palette]); Colors.use(Colors.CUSTOM, false)
		elif CUSTOM.has(palette.trim_suffix("+glass")): Colors.set_custom(CUSTOM[palette.trim_suffix("+glass")]); Colors.use(Colors.CUSTOM, true)
		else: Colors.use(palette.trim_suffix("+glass"), palette.ends_with("+glass"))
		menu.refresh()
		for hovered in [false, true]:
			walked += 1
			for fault in Contrast.faults(menu, hovered):
				var key := "%s|%s|%s|%s|%s|%s" % [palette, menu.ui_prefs.layout if "ui_prefs" in menu else "-", fault.ink.to_html(), fault.plate.to_html(), hovered, fault.icon]
				if seen.has(key): seen[key].count += 1; continue
				seen[key] = {"count": 1, "text": "%s %s %s%s: \"%s\" %.2f, #%s on #%s%s at (%.2f, %.2f)" % [palette, menu.ui_prefs.layout if "ui_prefs" in menu else "-", name, " hovered" if hovered else "",
					fault.what, fault.ratio, fault.ink.to_html(), fault.plate.to_html(false), " disabled" if fault.off else "", fault.at.x, fault.at.y]}

func _player(layout: String) -> void:
	var state: Dictionary = Demo.video_state().merged(Demo.extra_actions(), true)
	state.merge({"picture_quality_supported": true, "picture_quality": true, "picture_quality_available": true, "picture_anime4k": true, "picture_anime4k_tiers": [true, true, true, true], "picture_mono": true,
		"picture_clear_available": true, "picture_inherit_available": true, "picture_interpolation": true, "picture_source": "file", "screen_curve_modes_available": true, "screen_curve_available": true, "can_mirror": true,
		"spatial_fov_available": true, "depth_available": true, "depth_requested": true, "alpha_available": true, "portrait_requested": true, "flat_passthrough_requested": true, "hdr_tone_map": true, "depth_render": "stretch",
		"screen_dimensions": Vector2(3.2, 1.8), "audio_options": range(1, 7).map(func(i): return {"value": i, "label": "Audio %d" % i}),
		"audio_track_id": 1, "narration_available": true, "narration_enabled": true, "listening_available": true, "listening_model_available": true, "listening_source": "ja", "listening_target": "zh-Hans", "subtitle_task_supported": true,
		"subtitle_options": range(1, 7).map(func(i): return {"id": i, "title": "Subtitle %d" % i, "selected": i == 2}), "subtitle_track": 2, "hand_lock_available": true,
		"video_width_px": 3840, "media_format": {"width": 3840, "height": 2160}, "spatial_video": true, "spatial_metadata": {"horizontal_fov_degrees": 60, "horizontal_disparity": 0.02}, "listening_model": "tinyasr"}, true)
	var menu := Player.new()
	menu.state_provider = func(): return state
	root.add_child(menu)
	menu.set_process(false); menu._layout_eye = Vector3(0, 0.5, 1.6)
	menu.toggle(); menu.ui_prefs.layout = layout
	_note(menu, "bar")
	for shape in ["flat", "vr", "flat 3D"]:
		state.geometry = int(shape == "vr"); state.stereo = shape != "flat"; state.screen_cinema = false
		for page in ["playback", "depth", "alpha", "info", "stereo 0", "stereo 1", "stereo 2"]:
			if page.begins_with("stereo") and shape == "flat": continue
			menu._reset_navigation(); menu._activate(11); menu._depth_expanded = page == "depth"; menu._alpha_expanded = page == "alpha"
			if page == "info": menu._activate(12)
			if page.begins_with("stereo"): menu._adjustment = "stereo_view"; state.stereo_focus_mode = int(page.right(1))
			_note(menu, shape + " " + page)
		menu._reset_navigation(); menu._activate(11); menu._activate(menu.SCREEN_SETTINGS)
		for group in [menu.VR_VIEW_GROUP, menu.VR_ORIENTATION_GROUP, menu.VR_RECENTER_GROUP] if shape == "vr" else [menu.SCREEN_PLACEMENT_GROUP, menu.SCREEN_SHAPE_GROUP, menu.SCREEN_ROTATION_GROUP, menu.SCREEN_RECENTER_GROUP]:
			menu._expanded_screen_group = group; _note(menu, shape + " screen %d" % group)
		menu._reset_navigation(); menu._activate(110); _note(menu, shape + " subtitles")
		for detail in ["listening", "narration", "appearance", "common", "search"]:
			menu._set_subtitle_detail(detail); _note(menu, shape + " subtitles " + detail)
			if detail == "appearance":
				for part in [menu.SUBTITLE_PLACEMENT, menu.SUBTITLE_COLORS, menu.SUBTITLE_COMMON]: menu._subtitle_section = part; _note(menu, shape + " subtitles look %s" % part)
	state.geometry = 0; state.stereo = false
	menu._reset_navigation(); menu._activate(110)
	for change in [{"listening_enabled": true, "subtitle_options": []}, {"listening_enabled": false, "subtitle_options": [], "subtitle_track": 0}, {"narration_enabled": false, "listening_model_available": false}]:
		var kept := state.duplicate(); state.merge(change, true)
		for detail in ["listening", "narration", "common"]: menu._set_subtitle_detail(detail); _note(menu, "subtitles %s %s" % [detail, change.keys()[0]])
		state.merge(kept, true)
	var lists := {}
	for tab in [menu.PLAYBACK_SETTINGS, menu.SCREEN_SETTINGS]:
		menu._reset_navigation(); menu._activate(11); menu._activate(tab); menu.refresh()
		for key in menu.choices.targets.keys():
			var item: Dictionary = menu.choices.targets[key]
			if item.get("kind") != "open" or lists.has(item.key): continue
			lists[item.key] = true; menu._activate(key); _note(menu, "list " + str(item.key)); menu._activate(key); break
	menu._reset_navigation(); menu._audio_open = true; menu._audio_source = str(state.source_uri); _note(menu, "audio")
	menu._reset_navigation(); menu.bookmarks.opened = true; _note(menu, "bookmarks")
	for geometry in 4: menu._reset_navigation(); menu._mode_open = true; state.geometry = geometry; _note(menu, "modes %d" % geometry)
	state.geometry = 0
	menu._reset_navigation(); menu._open_picture_controls()
	for tab in 3:
		for more in [false, true]:
			for page in 3: menu._picture_tab = tab; menu._picture_advanced = more; menu._grade_page = page; _note(menu, "picture %d %d" % [tab, page])
	for outside in 3:
		state.danmaku = {"available": true, "enabled": true, "density": 1, "mode": int(outside == 2), "cover_screen": outside == 0, "outside_available": true, "status": ""}
		menu._reset_navigation(); menu._activate(menu.DANMAKU_OPEN); _note(menu, "danmaku %d" % outside)
	menu._reset_navigation(); menu._activate(100); _note(menu, "volume")
	menu._reset_navigation(); menu._activate(menu.MORE); _note(menu, "more")
	menu._activate(menu.EDIT); _note(menu, "toolbar editor")
	menu._reset_navigation(); menu.show_playback_error(); _note(menu, "error")
	menu.free()

func _photo(layout: String) -> void:
	var picture := Demo.photo_state()
	picture.merge({"layout": 0, "can_mirror": true, "fill_mode": "stretch", "native_stereo": false, "depth_mode_choice": true, "depth_requested": true}, true)
	var menu := PhotoHost.new()
	menu.state_provider = func(): return picture
	root.add_child(menu)
	menu.set_process(false); menu._layout_eye = Vector3(0, 0.5, 1.6)
	menu.toggle(); menu.ui_prefs.layout = layout
	for arrangement in [0, 2, 3, 4]:
		picture.layout = arrangement
		menu._reset_navigation(); _note(menu, "photo bar %d" % arrangement)
		menu._activate(11); _note(menu, "photo settings")
		for group in menu.PHOTO_GROUPS: menu._expanded_photo_group = group[0]; _note(menu, "photo %s" % group[1])
		for page in ["photo_view", "photo_curve", "color_grade", "comic_voice", "comic_translation"]:
			menu._reset_navigation(); menu.section = 1; menu._adjustment = page; _note(menu, "photo page " + page)
	menu.free()

func _settings(layout: String) -> void:
	var values := {"version": "0.20.7", "bar_transparency": 14.0, "alpha_profile": "320x320", "alpha_profile_default": "320x320", "refresh_rates": [72.0, 90.0, 120.0], "scene_body_height": 170.0,
		"voice_manager": {"narration_clone_supported": true}, "subtitle_defaults": {"listening_model_available": true, "listening_target": "zh-Hans"}, "display_quality": -1, "diagnostic_log": {"lines": ["W sample"]},
		"qiyu": true, "qiyu_sharp_supported": true, "yvr_vr_layer_supported": true, "layer_route_supported": true, "file_editing": true, "capture_name": {}}
	var menu := Library.new()
	menu.experience._catalog.clear()
	root.add_child(menu)
	menu.ui_prefs.layout = layout
	menu.settings_provider = func(): return values
	var platform := PickerPlatform.new()
	menu.attach_platform(platform)
	var video: Node = load("res://scripts/mpv_video_display.gd").new(); video.platform = NameHost.new(); menu.name_page.captures = video.captures
	menu.visible = true; menu.set_process(false)
	menu._activate(Library.NAV_BASE + Library.Section.SETTINGS)
	for tab in [Library.GENERAL_TAB, Library.DISPLAY_TAB, Library.VIDEO_TAB, Library.NETWORK_TAB, Library.ABOUT_TAB, Library.CONTROLS_TAB]:
		menu._activate(Library.TAB_BASE + tab); menu.refresh()
		var inner: Array = menu.rows.filter(func(row): return row.get("group_header", false) or row.has("settings_page") or row.has("about_page")).map(func(row): return str(row.title))
		_scrolled(menu, "settings %d" % tab)
		for title in inner:
			menu._activate(Library.TAB_BASE + tab); menu.refresh()
			var at: int = menu.rows.find_custom(func(row): return str(row.get("title", "")) == title)
			if at < 0: continue
			menu._choose(menu.rows[at]); menu.refresh()
			_scrolled(menu, "settings %d %s" % [tab, title])
	# Naming saved files: some parts chosen, then none, then one's own words.
	menu._activate(Library.TAB_BASE + Library.VIDEO_TAB); menu.open_settings_page("names")
	var names: RefCounted = menu.name_page
	names.choose(names.KEY, 1); _note(menu, "names")
	names.parts = []; _note(menu, "names, none")
	names.choose(names.KEY, "edit"); _note(menu, "names, words")
	menu.free(); video.free()

func _scrolled(menu: Node3D, name: String) -> void:
	var step := 0
	while true:
		menu._set_scroll(step); _note(menu, "%s @%d" % [name, step])
		step += 5
		if step > menu.rows.size() - 4 or step > 40: break
	menu._set_scroll(0)

func _pages(layout: String) -> void:
	var visits := {
		"recent": func(menu): menu.section = Library.Section.RECENT,
		"local": func(menu): menu.section = Library.Section.LOCAL,
		"tools": func(menu): menu.section = Library.Section.TOOLBOX,
		"image picker": func(menu): menu.begin_image_picker(),
		"film picker": func(menu): menu.begin_film_picker(),
		"subtitle picker": func(menu): menu.begin_subtitle_picker({"source": "local", "local": [{"id": "/disk", "title": "Disk"}]}),
		"smb form": func(menu): menu.section = Library.Section.SMB; menu.refresh(); menu._activate(Library.ADD),
		"dlna form": func(menu): menu.section = Library.Section.DLNA; menu.refresh(); menu._activate(Library.ADD),
		"cloud accounts": func(menu): menu.section = Library.Section.CLOUD; menu.account_panel.open("cloud"),
		"server types": func(menu): menu.section = Library.Section.MEDIA_SERVER; menu.account_panel.open("server"),
		"server form": func(menu): menu.section = Library.Section.MEDIA_SERVER; menu.account_panel.kind = "server"; menu.account_panel.start("server", "emby"),
		"cloud form": func(menu): menu.section = Library.Section.CLOUD; menu.account_panel.kind = "cloud"; menu.account_panel.start("cloud", "115"),
		"server home": func(menu): media_page(menu, "home"),
		"server films": func(menu): media_page(menu, "scenes"),
		"server search": func(menu): media_page(menu, "scenes"); menu.server_browser.keyboard = "search",
		"server settings": func(menu): media_page(menu, "home"); menu.server_browser.settings_open = true,
		"server sorting": func(menu): media_page(menu, "scenes"); menu.server_browser.action(Servers.ACTION + 4),
	}
	for name: String in visits:
		var menu := Library.new()
		menu.experience._catalog.clear()
		var platform = MediaServers.Platform.new() if name.begins_with("server") or name.begins_with("cloud") else PickerPlatform.new()
		root.add_child(menu)
		menu.ui_prefs.layout = layout
		menu.attach_platform(platform)
		menu.visible = true; menu.set_process(false)
		visits[name].call(menu)
		await process_frame
		for mode in ["grid", "list"] if name.ends_with("picker") or name in ["recent", "local"] else [""]:
			if mode != "": menu.load_view_mode(mode)
			_note(menu, "%s %s" % [name, mode])
		menu.free()
		# The account fixture is a plain Object. Match test_second_ui's ownership rule.
		if not platform is RefCounted: platform.free()

func run() -> void:
	I18n.use("en")
	var arguments := OS.get_cmdline_user_args()
	for name in ["default", "pearl", "sand", "jade", "ocean", "dusk", "smoke", "mist", "dark", "light"]:
		for look in [name, name + "+glass"]:
			if arguments.is_empty() or look in arguments: palettes.append(look)
	# Glass is the modern layout's: walking only glass leaves the classic one out.
	for layout in ["modern"] if palettes.all(func(name): return name.ends_with("+glass")) else ["classic", "modern"]:
		_player(layout); _photo(layout); _settings(layout)
		await _pages(layout)
	Colors.set_custom({}); Colors.use("default", false)
	check(walked > 400, "the walk reaches the panels")
	checks += walked
	for key in seen: check(false, "%s (%d alike)" % [seen[key].text, seen[key].count])
	for failure in failures: print("LOW ", failure)
	print("Menu contrast: %d views, %d checks, %d failures" % [walked, checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
