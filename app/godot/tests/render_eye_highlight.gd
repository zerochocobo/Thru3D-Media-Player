extends SceneTree
## Lights every enabled control of the settings pages once under the eyes and once under a controller and
## compares the drawn pixels with the control at rest, so a control that gives the eyes no answer is
## found whatever it is made of. Needs a window (not --headless). `-- save` keeps a picture per page.
const UiTheme := preload("res://scripts/ui_theme.gd")
const I18n := preload("res://scripts/i18n.gd")
const Player := preload("res://scripts/modern_ui/player.gd")
const PhotoHost := preload("res://scripts/modern_ui/photo.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const Samples := preload("res://tests/render_second_ui.gd")
const Fake := preload("res://tests/test_library_menu.gd")
const Scenery := preload("res://scripts/scenery_menu.gd")
const Style := preload("res://scripts/screen_style.gd")
const Backgrounds := preload("res://scripts/background_library.gd")
const Music := preload("res://scripts/music_menu.gd")
const Audio := preload("res://scripts/background_audio.gd")
const Preferences := preload("res://scripts/modern_ui/preferences.gd")
## What a lit control has to show: this contrast with itself at rest, on this share of its face (a
## switch covers the middle of its own, a picture card and a swatch answer with their rim).
const LEAST := 1.15
const SHARE := 0.04
var view := SubViewport.new()
var camera := Camera3D.new()
var output := ProjectSettings.globalize_path("res://../../build/eye_highlight")
var failures := 0
var checked := 0
var saving := false
var slowest := 0

func _initialize() -> void: _run.call_deferred()

func _shot() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	return view.get_texture().get_image()

func _box(button: Dictionary) -> Rect2i:
	var half: Vector2 = button.node.mesh.size * 0.5 if button.node is MeshInstance3D else button.rect.size * 0.5
	var box := Rect2(camera.unproject_position(button.node.global_transform * Vector3(-half.x, -half.y, 0)), Vector2.ZERO)
	for corner in [Vector2(half.x, -half.y), Vector2(-half.x, half.y), half]:
		box = box.expand(camera.unproject_position(button.node.global_transform * Vector3(corner.x, corner.y, 0)))
	return Rect2i(box.grow(-1.0)).intersection(Rect2i(Vector2i.ZERO, view.size))

## The contrast between two pictures that [share] of [box] reaches.
func _step(before: Image, after: Image, box: Rect2i, share: float) -> float:
	var steps: Array[float] = []
	var pace := maxi(1, int(sqrt(box.get_area() / 900.0)))
	for y in range(box.position.y, box.end.y, pace):
		for x in range(box.position.x, box.end.x, pace):
			steps.append(UiTheme._contrast(before.get_pixel(x, y), after.get_pixel(x, y)))
	steps.sort()
	return steps[int(steps.size() * (1.0 - share))] if not steps.is_empty() else 1.0

func _light(menu: Node3D, target: int, eyes: bool) -> void:
	menu.clear_pointer_visuals(); menu._hover.clear(); menu._eye_lights.clear()
	menu.eye_pointers.clear()
	if target != menu.NONE:
		if eyes: menu.eye_pointers.right_hand = true
		menu._update_hover("right_hand", target, 1000); menu._update_hover("right_hand", target, 1400)
	menu._update_highlights()

func _lit(menu: Node3D, target: int) -> Image:
	_light(menu, target, true)
	return await _shot()

## [chosen]: what is chosen already wears the lit look, and pressing it does nothing.
func _page(menu: Node3D, title: String, chosen: Array = []) -> void:
	menu._tips.clear()
	for i in 3: await _shot()
	_light(menu, menu.NONE, false)
	var rest := await _shot()
	# The one search a control without a fill of its own needs, the first time the eyes are on it.
	for button: Dictionary in menu._buttons:
		if not button.node is MeshInstance3D or button.base_color.a >= 1.0: continue
		var from := Time.get_ticks_usec()
		menu._plate_under(button.node)
		slowest = maxi(slowest, Time.get_ticks_usec() - from)
	var seen := {}
	var weak := []
	for button: Dictionary in menu._buttons.duplicate():
		if not button.enabled or seen.has(button.target) or not is_instance_valid(button.node) or not button.node.is_visible_in_tree(): continue
		seen[button.target] = true
		if button.target in chosen or (button.get("hover_frame", false) and not button.base_color.is_equal_approx(menu.TILE)): continue
		var box := _box(button)
		if box.size.x < 6 or box.size.y < 6: continue
		_light(menu, button.target, true)
		var share := SHARE if button.get("hover_labels", []).is_empty() else 0.004 # its words alone
		var eyes := _step(rest, await _shot(), box, share)
		if eyes >= LEAST: checked += 1; continue
		_light(menu, button.target, false)
		var hand := _step(rest, await _shot(), box, share)
		checked += 1
		weak.append([button.target, eyes, hand, box])
		if saving: (await _lit(menu, button.target)).get_region(box.grow(12).intersection(Rect2i(Vector2i.ZERO, view.size))).save_png(output.path_join("%s-%d-lit.png" % [title, button.target]))
	_light(menu, menu.NONE, false)
	for row in weak:
		failures += 1
		print("  FAIL %s #%d: eyes %.2f hand %.2f %s" % [title, row[0], row[1], row[2], row[3]])
	print("%s: %d controls, %d without an answer" % [title, seen.size(), weak.size()])
	if saving: rest.save_png(output.path_join(title + ".png"))

func _player(prefix: String, layout: String) -> void:
	var p := Player.new()
	camera.add_child(p)
	var state: Dictionary = Samples.video_state()
	state.merge({"brightness": 10, "screen_scale": 1.2, "screen_distance": 4.0, "playback_speed": 1.5, "screen_curve": 0.3,
		"alpha_feather": 20, "alpha_shrink": 20, "alpha_requested": true, "alpha_enabled": true, "depth_requested": true, "depth_enabled": true,
		"depth_position": 20, "depth_foreground": 20, "color_grade": {"preset": "Custom", "exposure": 10, "contrast": 10, "saturation": 10}}, true)
	p.state_provider = func(): return state
	p.favorite_provider = func(): return {"enabled": true}
	p.set_process(false)
	p.toggle()
	p.position = Vector3(0, -0.1, -1.7)
	p.ui_prefs.layout = layout
	p._reset_navigation(); p.refresh()
	assert(p._modern_finish() == (layout == "modern"))
	await _page(p, prefix + "-bar")
	p._activate(11)
	for tab in [p.PLAYBACK_SETTINGS, p.SCREEN_SETTINGS, p.DEPTH_GROUP, p.ALPHA_GROUP]:
		p._activate(tab)
		await _page(p, prefix + "-settings-%d" % tab)
	p._reset_navigation(); p.refresh()
	p._open_picture_controls()
	await _page(p, prefix + "-picture")
	p._reset_navigation()
	p.state_provider = Samples.stereo_state
	p.section = 1; p._adjustment = "stereo_view"; p.refresh()
	await _page(p, prefix + "-stereo")
	p._reset_navigation()
	var subtitles: Dictionary = Samples.video_state().merged({"subtitle_options": [{"id": 1, "title": "English", "codec": "subrip"}],
		"subtitle_track": 1, "subtitle_delay": -6.0}, true)
	p.state_provider = func(): return subtitles
	p._subtitle_open = true
	p._set_subtitle_detail("appearance"); p.refresh()
	await _page(p, prefix + "-subtitles")
	p._reset_navigation()
	p.state_provider = Samples.danmaku_state
	p.refresh()
	if layout == "modern": p._activate(p.MORE)
	p._activate(p.DANMAKU_OPEN)
	await _page(p, prefix + "-danmaku")
	p.free()

func _photo(prefix: String, layout: String) -> void:
	var p := PhotoHost.new()
	camera.add_child(p)
	var state: Dictionary = Samples.photo_state().merged({"depth_requested": true, "depth_enabled": true, "depth_strength": 120}, true)
	p.state_provider = func(): return state
	p.favorite_provider = func(): return {"enabled": true}
	p.set_process(false)
	p.toggle()
	p.position = Vector3(0, -0.1, -1.7)
	p.ui_prefs.layout = layout
	p._reset_navigation(); p.refresh()
	await _page(p, prefix + "-photo")
	for group in [p.PHOTO_STEREO_GROUP, p.PHOTO_BROWSE_GROUP, p.PHOTO_READING_GROUP]:
		p._reset_navigation()
		p.section = 1; p._expanded_photo_group = group; p.refresh()
		await _page(p, prefix + "-photo-%d" % group)
	p._reset_navigation()
	p.section = 1; p._adjustment = "color_grade"; p.refresh()
	await _page(p, prefix + "-photo-grade")
	p.free()

func _library(prefix: String, layout: String) -> void:
	var library := Library.new()
	var platform := Fake.FakePlatform.new()
	library.catalog = Samples.Catalog.new()
	library.settings_provider = func(): return {UiTheme.KEY: UiTheme.current}
	camera.add_child(library)
	while library.experience.preparing(): await process_frame
	library.set_process(false)
	library.attach_platform(platform)
	library.toggle()
	library.ui_prefs.layout = layout
	for tab in 6:
		library.section = Library.Section.SETTINGS; library.tab = tab; library.settings_page = ""
		library.refresh()
		await _page(library, prefix + "-library-settings-%d" % tab, [Library.NAV_BASE + Library.Section.SETTINGS])
	library.settings_page = ""
	library.section = Library.Section.RECENT; library.refresh()
	for tab in [0, Library.Collections.GUIDE]:
		library.collections.switch_tab(tab)
		await _page(library, prefix + "-library-home-%d" % tab, [Library.NAV_BASE + Library.Section.RECENT])
	library._activate(Library.StartPage.OPEN)
	await _page(library, prefix + "-library-sources", [Library.NAV_BASE + library.section])
	library.section = Library.Section.LOCAL; library._load_section(); library.refresh()
	await _page(library, prefix + "-library-files", [Library.NAV_BASE + Library.Section.LOCAL])
	library.free(); platform.free()

## Scenes, screen styles and the tilt slider under the panel: menus that borrow the player's layout.
func _scenery(prefix: String, layout: String) -> void:
	var prefs := Preferences.new()
	prefs.layout = layout
	Scenery.layout_prefs = prefs
	var style := Style.new()
	var state := {"selected": "dark", "choice": "dark", "status": "", "busy": false, "mood_light": {"on": true, "ambient_range": 75.0,
		"ambient_brightness": 85.0, "ambient_soft_edge": false, "video": style.video, "web": style.web, "pc": style.pc, "lights": style.lights}}
	var backgrounds := Backgrounds.new()
	backgrounds.directory = output.path_join("backgrounds")
	view.add_child(backgrounds)
	var menu := Scenery.new()
	menu.library = backgrounds
	menu.state_provider = func(_mode): return state
	menu.session_controls_provider = func(): return {"passthrough_visible": true, "cinema_tilt": 20, "seat_posture": "seated", "cinema_visible": true}
	camera.add_child(menu)
	menu.position = Vector3(0, 0.12, -1.9)
	menu.open("global")
	menu._scene_stances_open = true
	menu.refresh_session_controls(true)
	await _page(menu, prefix + "-scenes", range(menu._cards.size()).filter(func(index): return str(menu._cards[index].id) == state.selected).map(func(index): return Scenery.CARD + index))
	menu._activate(menu.ENTRY_MOOD)
	for tab in 4:
		menu._activate(menu.styles.TAB + tab)
		menu._activate(menu.styles.CARD + 1)
		await _page(menu, prefix + "-style-%d" % tab)
	for id in ["cinema", "magic_cottage"]:
		state.merge({"selected": id, "choice": id, "cinema_free_screen": true, "cinema_seats": true, "attic_style": "starship", "attic_wand": Scenery.Wand.DEFAULT_STYLE,
			"attic_lift": 10, "seat_forward": 10, "cottage_screen": {"play_dim": 0.5}, "attic_world": preload("res://environments/magic_cottage/vistas/conditions.gd").options(null, "starship")}, true)
		menu.view = "adjust"; menu.refresh()
		await _page(menu, prefix + "-adjust-" + id)
	menu.free(); backgrounds.free()
	Scenery.layout_prefs = null

func _music(prefix: String, layout: String) -> void:
	var prefs := Preferences.new()
	prefs.layout = layout
	Music.layout_prefs = prefs
	var audio := Audio.new()
	audio.current = "yunhai"; audio.queue.assign(["yunhai", "xingmian"]); audio.queue_name = "Calm"; audio.queue_source = "calm"
	var menu := Music.new()
	menu.audio = audio
	camera.add_child(menu)
	menu.position = Vector3(0, 0, -2.2)
	menu.open(false)
	menu._volume_open = true; menu.refresh()
	await _page(menu, prefix + "-music")
	menu._open_modal("settings"); menu.refresh()
	await _page(menu, prefix + "-music-settings")
	menu.free(); audio.free()
	Music.layout_prefs = null

func _run() -> void:
	I18n.use("zh")
	saving = OS.get_cmdline_user_args().has("save")
	DirAccess.make_dir_recursive_absolute(output)
	view.size = Vector2i(1400, 1000)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(camera)
	camera.fov = 58
	for theme in ["default", "ocean", "dusk", "pearl"]:
		UiTheme.use(theme)
		for layout in ["modern", "classic"]:
			if layout == "classic" and theme not in ["default", "ocean"]: continue
			var prefix := "%s-%s" % [theme, layout]
			await _player(prefix, layout)
			await _photo(prefix, layout)
			await _library(prefix, layout)
			await _scenery(prefix, layout)
			await _music(prefix, layout)
	print("Eye highlight: %d controls, %d failed; slowest search %d us" % [checked, failures, slowest])
	view.free()
	await process_frame
	quit(1 if failures else 0)
