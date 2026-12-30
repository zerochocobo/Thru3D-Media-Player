extends SceneTree
## Exercise the scene command path, a real media surface and two independent browser windows.
const Main := preload("res://scripts/main.gd")
const Style := preload("res://scripts/screen_style.gd")
const I18n := preload("res://scripts/i18n.gd")
const Lamp := preload("res://scripts/passthrough_relight.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const Library := preload("res://scripts/library_menu.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		failures.append(reason)
		printerr(reason)

func _initialize() -> void: run.call_deferred()

func run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/screen-styles/test-" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(directory)
	var settings := ConfigFile.new()
	settings.set_value("appearance","background","dark")
	var modern := OS.get_cmdline_user_args().has("modern")
	settings.set_value("ui", "layout", "modern" if modern else "classic")
	settings.set_value("video","ambient_light",true)
	settings.set_value("video","ambient_soft_edge",true)
	settings.set_value("video","ambient_range",65.0)
	settings.set_value("video","ambient_brightness",50.0)
	var main := Main.new()
	main.settings_path = directory.path_join("player.cfg")
	settings.save(main.settings_path)
	root.add_child(main)
	await process_frame
	check(main.ui_prefs.modern() == modern, "Exercise requested screen style layout")
	main._update_passthrough_relight(.016)
	var style := main.screen_style
	var video: Node3D = main.video
	check(not Style.active(style.video) and not Style.active(style.web), "Ordinary video and web are the defaults")
	check(main.passthrough_relight.soft_edge and main.screen_style.lit("video") and is_equal_approx(main.passthrough_relight.reach,.65), "Existing light preferences survive")
	check(video.panel.get_node_or_null("ScreenSurround")==null and video._screen_edge==Vector4.ZERO, "Default allocates no border or mask")
	main.scenery.open(main.recent_menu)
	var menu: Node = main.scenery_menu
	check(menu._tips[menu.ENTRY_MOOD] != I18n.t("Screen style"), "Entry explains which built-in screens keep their own style")
	menu._activate(menu.ENTRY_MOOD)
	var ui: RefCounted = menu.styles
	check(menu.view == "mood" and ui.scope == "video" and ui.tab == 0, "Entry opens video edges")
	menu._activate(ui.CARD+2)
	check(is_equal_approx(Style.edge(style.video).y,.15) and style.video.feather_strength == 100. and style.web.feather == 300.,
		"New video and web feather defaults use a full-strength 15% fade")
	menu._choice_changed("style_radius",7.0)
	menu._choice_changed("style_feather",150.0)
	main._sync_screen_styles()
	main._update_passthrough_relight(.05)
	check(Style.edge(style.video).is_equal_approx(Vector2(.07,.075)) and video._screen_edge != Vector4.ZERO, "Feather and corners combine")
	menu._choice_changed("style_feather_radius",18.25)
	menu._choice_changed("style_feather_strength",55.)
	main._sync_screen_styles()
	check(Style.edge(style.video).is_equal_approx(Vector2(.07,.1825)) and is_equal_approx(video._feather_strength,.55), "Separate feather radius and amount")
	check(is_equal_approx(video.material.get_shader_parameter("screen_feather_strength"),.55) and style.web.feather_strength==100., "Only video receives the new strength")
	menu._choice_changed("style_feather_strength",0.)
	check(Style.edge(style.video)==Vector2(.07,0.) and style.video.feather==365., "Zero strength preserves corners and stored radius")
	menu._choice_changed("style_feather_strength",55.)
	check(not main.passthrough_relight.soft_edge, "No double fade with legacy glow")
	menu._activate(ui.TARGET+1)
	menu._activate(ui.CARD+1)
	menu._activate(ui.TAB+3)
	menu._choice_changed("style_back","board")
	menu._choice_changed("style_back_color",5)
	check(style.web.frame=="round" and style.web.back=="board" and style.video.back=="off", "Web settings stay separate")
	menu._activate(ui.TAB+2)
	check(Style.SOURCES.all(func(scope): return not Style.new().lit(scope)), "All new profiles start dark")
	check(not style.lit("web") and not style.lit("pc") and style.lit("video"), "Only video inherits an explicit old switch")
	check(menu._buttons.filter(func(b): return b.target >= ui.CARD and b.target < ui.CARD+5).size()==4, "Four preview cards")
	menu._activate(ui.CARD+3)
	menu._choice_changed("style_extension_range",35)
	menu._activate(ui.TARGET+2)
	menu._activate(ui.CARD+1)
	menu._choice_changed("style_ambient_brightness",40)
	menu._choice_changed("style_light_mode","fixed")
	check(style.lights.web.light_style=="radial" and style.lights.web.extension_range==35 and style.lights.pc.ambient_brightness==40,
		"Browser and PC have independent effect and brightness")
	menu._activate(ui.CARD)
	check(not style.lit("pc") and style.lit("web") and style.lit("video"), "Off only affects the chosen screen")
	menu._activate(ui.TARGET)
	check(style.lights.video.glow_wrap == 0.0 and style.lights.video.extension_wrap == 0.0, "Existing screens open without extra wrapping")
	menu._choice_changed("style_glow_wrap",90.)
	menu._choice_changed("style_light_mode","fixed")
	menu._choice_changed("style_floor",false)
	menu._choice_changed("style_tint",false)
	menu._choice_changed("style_ambient_brightness",75)
	check(main.mood_light_state().lights.video.ambient_brightness==75 and style.lights.video.light_mode=="fixed", "Both old and new light controls apply")
	menu._activate(ui.CARD+2)
	menu._choice_changed("style_extension_range",80)
	menu._choice_changed("style_extension_brightness",45)
	menu._choice_changed("style_extension_wrap",155.)
	main._update_passthrough_relight(.016)
	var light: Node = main.passthrough_relight
	check(light._extend and light._color_mode == "follow" and not light.soft_edge, "Extension only follows the picture")
	check(is_equal_approx(light._extend_range,.8) and is_equal_approx(light._extend_brightness,.45),"Separate extension sliders")
	check(light.wrap_angle == 155. and style.lights.video.glow_wrap == 90., "Independent extension angle")
	var stored := ConfigFile.new()
	var loaded := Style.new()
	check(stored.load(main.settings_path)==OK, "Extension settings saved")
	loaded.restore(stored)
	check(loaded.lights==style.lights and loaded.lights.video.light_style=="extend", "Extension settings restored")
	menu._activate(ui.CARD+3)
	main._update_passthrough_relight(.016)
	check(light._radial and light._extend and light._color_mode == "follow" and not light.soft_edge,
		"Radial stretch follows both eyes without the glow's soft edge")
	check(light.wrap_angle == 155. and is_equal_approx(light._extend_range,.8) and is_equal_approx(light._extend_brightness,.45),
		"Radial stretch shares the picture extension controls")
	check(stored.load(main.settings_path)==OK, "Radial style saved")
	loaded.restore(stored)
	check(loaded.lights==style.lights and loaded.lights.video.light_style=="radial", "Radial style survives restart")
	menu._activate(ui.CARD+1)
	main._update_passthrough_relight(.016)
	check(not light._radial, "Glow clears the radial mapping")
	check(not light._extend and light._color_mode=="fixed" and light.reach==.65 and light.brightness==.75, "Restores light source and previous sliders")
	check(light.wrap_angle == 90. and style.lights.video.extension_wrap == 155., "Glow restores its own angle")
	menu._choice_changed("style_glow_wrap",0.)
	menu._activate(ui.TARGET)
	menu._activate(ui.TAB+1)
	menu._activate(ui.CARD+4)
	menu._choice_changed("style_stand","base")
	main._sync_screen_styles()
	check(style.video.frame=="wood" and style.video.stand=="base" and video._screen_edge==Vector4.ZERO, "TV replaces video feather cleanly")
	var saved := ConfigFile.new()
	check(saved.load(main.settings_path)==OK, "Menu saved settings")
	var restored := Style.new()
	restored.restore(saved)
	check(restored.video==style.video and restored.web==style.web and restored.lights==style.lights, "All tabs survive restart")
	saved.set_value(Style.SECTION,"video",{"frame":"feather","feather":90.,"radius":25.})
	restored.restore(saved)
	check(Style.edge(restored.video).is_equal_approx(Vector2(.25,.045)) and restored.video.feather_strength==100., "Old settings keep exactly the original fade")
	restored.change(saved,"video","preset","soft")
	check(Style.edge(restored.video).is_equal_approx(Vector2(.06,.15)) and restored.video.feather_strength==100., "Soft preset uses a broad transition")
	check(saved.get_value("video","ambient_soft_edge",false), "Legacy dissolve remains saved")
	saved.set_value(Style.SECTION,"video",{"radius":NAN,"frame":"missing","line_color":88,"feather":-40})
	restored.restore(saved)
	check(restored.video.frame=="plain" and restored.video.radius==5.0 and restored.video.line_color==7 and restored.video.feather==0.0, "Bad preferences fail safely")
	_scene_notices(menu)
	_cutouts(main, menu)
	menu.dismiss()
	_video(main)
	_web()
	_light()
	main.queue_free()
	await process_frame
	await process_frame
	print("Screen styles: %d checks, %d failures" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)

func _scene_notices(menu: Node) -> void:
	var provider: Callable = menu.state_provider
	var state: Dictionary = menu._state.duplicate(true)
	var ui: RefCounted = menu.styles
	menu.state_provider = func(_mode): return state
	for item in menu.BUILTINS:
		var scene: String = item[0]
		state.choice = scene
		state.selected = scene
		var fixed := scene in ["cinema", "private_beach", "magic_cottage", "christmas_cabin", "galaxy_concert"]
		var cinema := scene in ["cinema", "private_beach"]
		menu.refresh()
		for target in ui.SCOPE.size():
			menu._activate(ui.TARGET + target)
			for tab in 4:
				menu._activate(ui.TAB + tab)
				var expected: bool = cinema if tab == 2 else [fixed, cinema, false][target]
				var message: String = ui.notice(menu)
				check((not message.is_empty()) == expected, "%s tab %d scope %d gives the right restriction" % [scene, tab, target])
				if expected:
					check(menu._labels.any(func(label): return label.text == message), "Visible, untruncated notice in " + scene)
				if tab == 2:
					check(menu._buttons.any(func(b): return b.target == ui.CARD) == (not cinema), "Show ordinary light cards only outside the hall and beach")
					check(menu._buttons.any(func(b): return b.target == menu.ADJUST and b.enabled) == cinema, "Offer scene adjustments in place of cards")
					if cinema:
						var sent := []
						var collect := func(op, _data): sent.append(op)
						menu.command.connect(collect)
						menu._activate(ui.CARD+1)
						menu._choice_changed("style_light_mode","breathing")
						menu.command.disconnect(collect)
						check(sent.is_empty(), "Stale light controls cannot change saved preferences")
		if cinema:
			menu._activate(ui.TAB+2)
			menu._activate(menu.ADJUST)
			check(menu.view == "adjust", "Light shortcut opens " + scene + " settings")
			menu.styles.enter(menu)
	state.choice = "cinema"
	state.scene_import = {"active":"my-room"}
	menu._activate(ui.TAB+2)
	check(ui.notice(menu).is_empty() and menu._buttons.any(func(b): return b.target == ui.CARD),
		"Imported scenes do not inherit the previous built-in screen's restriction")
	menu.state_provider = provider
	menu.refresh()

func _cutouts(main: Node, menu: Node) -> void:
	var player: Node = main.video
	var style: RefCounted = main.screen_style
	var light: Node = main.passthrough_relight
	var saved: Dictionary = style.video.duplicate()
	var disk := FileAccess.get_file_as_bytes(main.settings_path)
	player.media.format.width = 1920
	player.media.format.height = 1080
	player.set_screen_scale(1.0)
	player.media.state = "paused"
	player.media.last_pair = {"pts_us": 42}
	style.video.frame = "feather"
	style.video.back = "board"
	style.lights.video.floor = true
	style.lights.video.tint = true
	main.display.preview = false
	main.display.applied_passthrough = true
	for kind in ["AI", "remaining mask", "packed", "chroma"]:
		main._sync_screen_styles()
		main._update_passthrough_relight(.5)
		check(player._screen_edge.w > 0 and player.panel.has_node("ScreenSurround") and light._glow.visible,
			"Plain camera background keeps styles before " + kind)
		player.alpha_requested = kind == "AI"
		player.alpha_enabled = kind == "remaining mask"
		player.packed_file = kind == "packed"
		player.packed_alpha = player.packed_file
		player.chroma.requested = kind == "chroma"
		main.display.applied_passthrough = kind != "chroma"
		main._sync_screen_styles()
		main._update_passthrough_relight(.001)
		check(not player.panel.has_node("ScreenSurround") and player._screen_edge == Vector4.ZERO,
			"No surround or edge for " + kind)
		check(not light.enabled and not light._glow.visible and not light._edge.visible and not light._floor.visible \
			and light._halo_owner == null and light.scale == Color.WHITE, "Cutout clears the light immediately for " + kind)
		menu.refresh()
		check(menu.view == "scene" and not menu._state.mood_light.on and menu._buttons.any(func(b): return b.target == menu.ENTRY_MOOD and not b.enabled),
			"Scene menu disables styles for " + kind)
		menu._activate(menu.ENTRY_MOOD)
		check(menu.view == "scene" and main.screen_style.lit("video"), "No entry or preference change during " + kind)
		player.alpha_requested = false
		player.alpha_enabled = false
		player.packed_file = false
		player.packed_alpha = false
		player.chroma.requested = false
		main.display.applied_passthrough = true
		menu.refresh()
		menu._activate(menu.ENTRY_MOOD)
		check(menu.view == "mood" and menu._state.mood_light.on, "Style controls return after " + kind)
	main.passthrough_window.stage = "shown"
	main.display.keep_scenery = true
	main._sync_screen_styles()
	main._update_passthrough_relight(.5)
	check(player._screen_edge.w > 0 and light._glow.visible and not main.mood_light_state().cutout,
		"Window passthrough does not remove the screen")
	check(FileAccess.get_file_as_bytes(main.settings_path) == disk, "Transitions preserve saved preferences")
	main.passthrough_window.stage = ""
	main.display.keep_scenery = false
	style.video.frame = "plain"
	style.video.back = "off"
	main._sync_screen_styles()
	main._update_passthrough_relight(.5)
	check(light._edge.visible and not light._glow_material.get_shader_parameter("plain_camera"),
		"Soft picture edge keeps its own dissolve")
	main.settings.set_value("video", "ambient_soft_edge", false)
	main._update_passthrough_relight(.5)
	check(light._glow_material.get_shader_parameter("plain_camera") and light._glow.global_transform.is_equal_approx(player.panel.global_transform) \
		and player._hole_material.render_priority > light._glow_material.render_priority,
		"Plain passthrough aligns the light and clears it with the picture")
	player.alpha_requested = true
	main._update_passthrough_relight(.001)
	check(not light._glow.visible and player._hole_material.render_priority == -128, "Matting restores the original hole order")
	player.alpha_requested = false
	main.display.applied_passthrough = false
	main._update_passthrough_relight(.5)
	check(light._glow.visible and not light._glow_material.get_shader_parameter("plain_camera"),
		"Returning to a virtual room clears camera-only dimming")
	main.settings.set_value("video", "ambient_soft_edge", true)
	main.display.preview = true
	player.media.state = "closed"
	player.media.last_pair = {}
	style.video = saved
	style.lights.video.floor = false
	style.lights.video.tint = false

func _video(main: Node) -> void:
	var player: Node3D = main.video
	var style: RefCounted = main.screen_style
	var panel: MeshInstance3D = player.panel
	# The startup placeholder has no source dimensions. Establish the movie aspect first.
	player.media.format.width = 1920
	player.media.format.height = 1080
	player.set_screen_rotation(0.0)
	player.set_screen_scale(1.0)
	main._sync_screen_styles()
	var surround: Node3D = panel.get_node("ScreenSurround")
	var cabinet: Mesh = surround._tv.get_node("Cabinet").mesh
	for angle in [-180.0,-93.0,0.0,37.0,90.0,174.0]:
		for zoom in [.55,1.0,2.25]:
			for distance in [.7,2.0,8.0]:
				player.set_screen_rotation(angle)
				player.set_screen_scale(zoom)
				player.set_screen_distance(distance)
				player.set_flat_world_pose(Transform3D(Basis.from_euler(Vector3(.23,-.45,.08)),Vector3(.57,1.1,-distance)))
				var pose := panel.global_transform
				var size: Vector2 = player._flat.size
				main._sync_screen_styles()
				var local_corner := Vector3(.5*size.aspect(),.5,0)
				var corner := panel.to_global(Vector3(.5*size.x,.5*size.y,0))
				check(surround.to_global(local_corner).distance_to(corner)<.00002, "TV aperture tracks rotation, size and distance")
				check(panel.global_transform==pose and player._flat.size==size, "Style never modifies placement")
				check(surround._tv.get_node("Cabinet").mesh==cabinet, "Rigid moves and proportional scale reuse the TV mesh")
	style.video.back = "board"
	main._sync_screen_styles()
	check(surround._rim.position.z < surround._tv.rear_z() and Lamp._behind(panel,-.002) < surround.rear_z(), "Backdrop and glow clear the cabinet")
	player.set_screen_curve(95.0)
	main._sync_screen_styles()
	check(not surround._tv and is_equal_approx(player.screen_curve,95.0), "A curved picture keeps the curve and hides a rigid TV")
	player.set_curve_modes_available(true)
	style.video.frame = "neon"
	for mode in ["horizontal","vertical","spherical"]:
		player.set_screen_curve_mode(mode)
		for angle in [0.0,37.0,90.0]:
			player.set_screen_rotation(angle)
			main._sync_screen_styles()
			var data: Array = surround._rim.mesh.surface_get_arrays(0)
			for i in range(0, data[Mesh.ARRAY_VERTEX].size(), 2):
				var uv: Vector2 = data[Mesh.ARRAY_TEX_UV][i]
				var actual: Vector3 = data[Mesh.ARRAY_VERTEX][i] * surround.scale.x
				var expected: Vector3 = player.surface_point(Vector3(uv.x,uv.y,0) * surround.scale.x)
				check(actual.distance_to(expected)<.00005, "Rim and curved media share the seam")
	player.set_screen_curve(0)
	style.video.frame = "silver"
	main._sync_screen_styles()
	check(surround._tv != null, "Returning to flat restores the TV")
	player.alpha_requested = true
	main._sync_screen_styles()
	check(not panel.has_node("ScreenSurround"), "Portrait matting suppresses the frame")
	player.alpha_requested = false
	for id in Style.PRESETS:
		style.change(main.settings,"video","preset",id)
		main._sync_screen_styles()
		check(Style.preset_of(style.video)==id, "Preset applies "+id)
	style.change(main.settings,"video","preset","original")
	main._sync_screen_styles()
	check(not panel.has_node("ScreenSurround") and player._screen_edge==Vector4.ZERO, "Restoring removes surround and edge")

func _web() -> void:
	var menu := Library.new()
	var platform := Fixture.Platform.new()
	root.add_child(menu)
	menu.attach_platform(platform)
	menu.toggle()
	menu._activate(Library.NAV_BASE+Library.Section.WEB)
	var browser: RefCounted = menu.web_browser
	browser.open("https://example.com/a")
	browser.tick()
	browser.ensure_window(2)
	var first: Node3D = browser.windows[1]
	var other: Node3D = browser.windows[2]
	for window in [first,other]:
		# The desktop has no Android swapchain. Supply its projection mesh.
		window.surface.hole = MeshInstance3D.new()
		window.surface.add_child(window.surface.hole)
	var style := Style.new()
	style.web.frame = "feather"
	first.set_toolbar_shown(false)
	style.sync_windows(browser.windows, true)
	check(first.surface._screen_edge!=Vector2.ZERO and other.surface._screen_edge==Vector2.ZERO, "Each page checks its own toolbar")
	first.selecting = true
	style.sync_windows(browser.windows,true)
	check(first.surface._screen_edge==Vector2.ZERO, "Selection keeps page edges accessible")
	first.selecting = false
	first.depth.matte = true
	style.sync_windows(browser.windows,true)
	check(first.surface._screen_edge==Vector2.ZERO, "Browser cut-out remains frameless")
	check(browser.style_cutout(), "The web matte blocks the light")
	browser.set_scene_suspended(true)
	check(browser.style_cutout(), "Opening the scene picker keeps the web matte restriction")
	first.depth.matte = false
	check(not browser.style_cutout(), "Web styles return without a matte")
	browser.set_scene_suspended(false)
	first.set_toolbar_shown(false)
	style.web.frame = "modern"
	for zoom in [.6,1.0,2.4]:
		first.global_transform = Transform3D(Basis.from_euler(Vector3(.2,.4,-.1)).scaled(Vector3.ONE*zoom),Vector3(.23,.83,-zoom*2))
		var layout: Dictionary = first.page_layout()
		first.surface.global_transform = layout.pose
		style.sync_windows(browser.windows,false)
		var surround: Node3D = first.surface.hole.get_node("ScreenSurround")
		check(is_equal_approx(surround.scale.x,layout.size.y) and surround.global_position.is_equal_approx(layout.pose.origin), "Web TV follows actual scaled page")
		check(first.surface._screen_edge==Vector2.ZERO and not other.surface.hole.has_node("ScreenSurround"), "No inherited feather or TV on another page")
	first.set_toolbar_shown(true)
	style.sync_windows(browser.windows,false)
	check(not first.surface.hole.has_node("ScreenSurround"), "Reopening toolbar restores original page")
	browser.close()
	menu.free()
	platform.free()

func _light() -> void:
	var light := Lamp.new()
	root.add_child(light)
	light.set_enabled(true)
	light.set_color_mode("fixed", Color("ff8767"))
	light.show_floor = false
	var frame := {"transform":Transform3D(Basis.IDENTITY, Vector3(0,2,-3)), "size":Vector2(2,1), "flat":true,
		"glow_z":Lamp.VIDEO_GLOW_Z, "edge_priority":Lamp.VIDEO_EDGE_PRIORITY}
	light._step(.5,true,true,frame,0.0)
	check(light.samples==0 and light._has_frame and light._bar[0].x>light._bar[0].z and not light._floor.visible,"Fixed light works without readbacks or a floor shadow")
	light.show_floor = true
	light.set_color_mode("breathing",Color.WHITE)
	light._step(.1,true,true,frame,0.0)
	var strength: float = light._glow_material.get_shader_parameter("strength")
	var width: float = light._floor.global_basis.x.length()
	frame.transform.basis = Basis(Vector3.FORWARD,PI*.5)
	light._step(2.9,true,true,frame,0.0)
	check(light._floor.visible and is_equal_approx(light._floor.global_basis.x.length(),width*.5), "Shadow follows the projected width after 90 degrees")
	check(light._glow_material.get_shader_parameter("strength") < strength, "Breathing light dims")
	light.set_color_mode("follow",Color.WHITE)
	check(not light._has_frame and light._last_pts==-1, "Re-enabling sampling invalidates the fixed color")
	light.queue_free()
