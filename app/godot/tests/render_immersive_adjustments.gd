extends SceneTree
const Menu := preload("res://scripts/player_menu.gd")
const Library := preload("res://scripts/library_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Controls := preload("res://scripts/immersive_adjustments.gd")
const Overlay := preload("res://scripts/immersive_adjustment_overlay.gd")
var feedback: Array[Dictionary] = []
var checks := 0
var failures: Array[String] = []

func _initialize() -> void: _run.call_deferred()
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/immersive-adjustments/render")
	DirAccess.make_dir_recursive_absolute(output)
	var view := SubViewport.new(); view.size = Vector2i(1600, 1200); view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(view)
	var camera := Camera3D.new(); camera.fov = 60; view.add_child(camera)
	var overlay := Overlay.new(); overlay.source = func(): return feedback
	camera.add_child(overlay); overlay.set_process(false)
	var state := {"has_video": true, "stereo": true, "geometry": 1, "viewing_eye": 0,
		"view_horizontal": 12.5, "view_vertical": -6.4, "view_zoom": 15.0, "stereo_horizontal": .75, "screen_rotation": 0.0}
	var menu := Menu.new(); menu.state_provider = func(): return state
	camera.add_child(menu); menu.position = Vector3(0, -.35, -1.8)
	menu.toggle(); menu.section = 1; menu._adjustment = "screen"
	var library := Library.new(); camera.add_child(library)
	library.settings_provider = func(): return {}
	library.toggle(); library.section = Library.Section.SETTINGS; library.tab = Library.CONTROLS_TAB
	library.position = Vector3(0, 0, -1.8); library.visible = false
	for language in ["en", "zh", "zh_Hant", "ja"]:
		I18n.use(language); menu.visible = true; library.visible = false
		for stereo in [true, false]:
			state.stereo = stereo; menu._expanded_screen_group = Menu.VR_VIEW_GROUP; menu.refresh()
			await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			check(view.get_texture().get_image().save_png(output.path_join("settings_%s_%s.png" % [language, "stereo" if stereo else "mono"])) == OK, "Render VR settings " + language)
			var shown: Array = menu._adjust_rows.keys(); shown.sort()
			var expected := [Menu.VR_HORIZONTAL, Menu.VR_VERTICAL, Menu.VR_ZOOM, Menu.VR_SPACE_LOCK_DISTANCE]; expected.sort()
			check(shown == expected, "Only the lock distance, position and zoom sliders visible " + language)
			for target in [Menu.VR_HORIZONTAL, Menu.VR_VERTICAL, Menu.VR_ZOOM]:
				var row: Dictionary = menu._adjust_rows[target]
				check(row.button.enabled and row.label.text.contains("%"), "Usable slider with value " + language)
			var reset: Dictionary = menu._buttons.filter(func(button): return button.target == Menu.VR_RESET)[0]
			var label: Label3D = reset.node.get_child(0)
			check(menu.ui_font().get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x * label.pixel_size < reset.rect.size.x - .02, "Reset caption fits " + language)
			check(menu.text_width(I18n.t("Show adjustment guides"), menu.TEXT_BODY) < .33, "Adjustment guide caption fits before the switch " + language)
			for target in [Menu.VR_GAUGES_ON, Menu.VR_GAUGES_OFF, Menu.VR_HORIZONTAL, Menu.VR_VERTICAL, Menu.VR_ZOOM, 452] + ([Menu.ALIGNMENT_HORIZONTAL] if stereo else []):
				# The switch is one target, the state it changes to.
				if target in [Menu.VR_GAUGES_ON, Menu.VR_GAUGES_OFF] and not menu._buttons.any(func(button): return button.target == target): continue
				if target == 452:
					menu._activate(Menu.VR_ORIENTATION_GROUP)
					check(menu._adjust_rows.size() == (2 if stereo else 1), "Rotation and applicable alignment sliders visible " + language)
				menu._hover = {"right": target}; menu._update_tooltip()
				check(menu._tooltip.visible and menu._tooltip.get_child(0).text == menu._tips[target], "Localized tooltip appears " + language + str(target))
			menu._hover.clear(); menu._update_tooltip()
			menu._activate(Menu.VR_VIEW_GROUP)
		state.immersive_adjustment_gauges = false; state.stereo = true; menu.refresh()
		await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		check(view.get_texture().get_image().save_png(output.path_join("settings_%s_gauges_off.png" % language)) == OK, "Render disabled gauge preference " + language)
		state.space_lock = true; menu.refresh()
		check(menu._adjust_rows.has(Menu.VR_SPACE_LOCK_DISTANCE), "The lock distance is beside the switch " + language)
		await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		check(view.get_texture().get_image().save_png(output.path_join("settings_%s_space_lock.png" % language)) == OK, "Render space lock " + language)
		check(menu.text_width(I18n.t("Space lock"), menu.TEXT_BODY) < .33, "Space lock caption fits before the switch " + language)
		menu._activate(Menu.VR_VIEW_GROUP)
		for target in [Menu.VR_HORIZONTAL, Menu.VR_VERTICAL, Menu.VR_ZOOM]:
			check(not menu._adjust_rows[target].button.enabled, "Space lock pauses slider " + language + str(target))
		state.stereo_focus_mode = 2; menu._adjustment = "stereo_view"; menu.refresh()
		await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		check(not menu._adjust_rows[Menu.STEREO_FOCUS].knob.visible, "Space lock pauses the focus distance " + language)
		check(view.get_texture().get_image().save_png(output.path_join("stereo_%s_space_lock.png" % language)) == OK, "Render locked focus " + language)
		state.erase("stereo_focus_mode"); menu._adjustment = "screen"; menu.refresh()
		var lock_meter := Controls.new(); lock_meter.show_feedback("view_zoom", .4, "movie", 1000, true)
		feedback = lock_meter.feedback_snapshot("movie", 1000); overlay.visible = true; menu.visible = false; overlay.refresh()
		await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		check(overlay.rows[0].clock.text.contains(I18n.t("Space lock")) and not overlay.rows[0].thumb.visible, "Locked gauge names the lock " + language)
		check(view.get_texture().get_image().save_png(output.path_join("gauge_%s_space_lock.png" % language)) == OK, "Render locked gauge " + language)
		feedback = []; overlay.refresh(); menu.visible = true; state.space_lock = false; menu.refresh()
		state.viewing_eye = 1; menu._activate(Menu.VR_ORIENTATION_GROUP)
		menu._hover = {"right": Menu.ALIGNMENT_HORIZONTAL}; menu._update_tooltip()
		check(not menu._adjust_rows[Menu.ALIGNMENT_HORIZONTAL].button.enabled and menu._tooltip.visible, "Unavailable alignment still explains its requirements " + language)
		await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		check(view.get_texture().get_image().save_png(output.path_join("settings_%s_alignment_tooltip.png" % language)) == OK, "Render controller tooltip " + language)
		menu._hover.clear(); menu._update_tooltip(); state.viewing_eye = 0; state.immersive_adjustment_gauges = true
		menu.visible = false; library.visible = true; library.controls_page.mode = 0; library.controls_page.scene = 1; library.controls_page.layer = "grip"; library.refresh()
		await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		check(view.get_texture().get_image().save_png(output.path_join("instructions_%s.png" % language)) == OK, "Render fixed instructions " + language)
		var shown := "\n".join(library.find_children("*", "Label3D", true, false).filter(func(label): return label.is_visible_in_tree()).map(func(label): return label.text))
		for title in ["Horizontal position", "Vertical position", "Depth / zoom", "Stereo size −", "Stereo size +", "Reset VR adjustments"]:
			check(shown.contains(I18n.t(title)), "Fixed instruction visible " + language + " " + title)
		var Page := Library.ControlsPage
		var rows: Array = library._buttons.filter(func(button): return button.target >= Page.SLOT and button.target < Page.SLOT + 2 * Page.SLOT_SPAN)
		check(rows.size() == 19 and rows.all(func(button):
			var input: String = Page.INPUTS[(button.target - Page.SLOT) % Page.SLOT_SPAN]
			return button.enabled == Page.Bindings.AXES.has(input)), "Instructions fit one page with only stick roles editable " + language)
		library.visible = false; menu.visible = false
		for key in Controls.TITLES:
			var meter := Controls.new()
			meter.show_feedback(key, -12.0 if key == "stereo_size" else (-7.75 if key == "stereo_horizontal" else -.125), "movie", 1000)
			feedback = meter.feedback_snapshot("movie", 1000); overlay.refresh()
			await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			var gauge: Node3D = overlay.rows[0]
			check(overlay.visible and gauge.clock.text.contains(I18n.t(Controls.TITLES[key])) and gauge.clock.text.contains("%") == (key != "stereo_size"), "Gauge identifies active metric and value " + language + key)
			if key == "stereo_size":
				check(gauge.clock.text.ends_with("-12") and gauge.minimum.text == "-50" and gauge.maximum.text == "+50", "Size uses signed steps without percent signs " + language)
			check(gauge.clock.get_aabb().size.x <= gauge.WIDTH + .01, "Localized gauge caption fits " + language + key)
			check(gauge.thumb.position.x < gauge.origin.position.x and gauge.fill.visible, "Negative adjustment fills left of zero")
			check(view.get_texture().get_image().save_png(output.path_join("gauge_%s_%s.png" % [language, key])) == OK, "Render live gauge " + language + key)
		var paired := Controls.new()
		paired.show_feedback("view_vertical", .18, "movie", 1000); paired.show_feedback("stereo_horizontal", 10.0, "movie", 1000)
		feedback = paired.feedback_snapshot("movie", 1000); overlay.refresh()
		await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		check(overlay.rows[0].visible and overlay.rows[1].visible and overlay.rows[0].position.y - overlay.rows[1].position.y > .135, "Two gauges stay separate " + language)
		check(overlay.rows[1].maximum.text == "+10%" and overlay.rows[1].minimum.text == "-10%", "Horizontal gauge endpoints show new limits")
		check(view.get_texture().get_image().save_png(output.path_join("gauge_%s_paired.png" % language)) == OK, "Render simultaneous hands " + language)
		feedback = paired.feedback_snapshot("movie", 2025); overlay.refresh()
		check(is_equal_approx(overlay.rows[0].clock.modulate.a, .5), "Gauge text fades with its plate")
		feedback = []; overlay.refresh()
		check(not overlay.visible and not overlay.rows[0].visible and not overlay.rows[1].visible, "Expired feedback leaves no visible primitives")
	view.free()
	for failure in failures: push_error(failure)
	print("Immersive adjustments render: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
