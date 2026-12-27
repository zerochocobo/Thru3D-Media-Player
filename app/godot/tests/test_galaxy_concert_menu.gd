extends "res://tests/test_scenery_builtin_pages.gd"
## Real scene menu, controller and choice fields. A controllable loader leaves enough time
## for a second choice, timeout and lost tracking. With a renderer, save both layouts.
const Controller := preload("res://scripts/scenery_controller.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const Contrast := preload("res://tests/menu_contrast.gd")
const SCENE := "galaxy_concert"

class Host extends Node3D:
	var loading := false
	var is_ready := false
	var error := ""
	var canceled := 0
	var previews: Array[String] = []
	var volume := 25.
	func preview_volume(level: float) -> void:
		volume = level
	func prepare() -> void:
		loading = true
		is_ready = false
	func cancel_prepare() -> void:
		loading = false
		canceled += 1
	func preview_color(value: String) -> void:
		previews.append(value)

class Client extends Node:
	var host := Host.new()
	var settings := ConfigFile.new()
	var settings_path := ""
	var background := preload("res://scripts/app_background.gd").new()
	var photo_menu := Node3D.new()
	var photo_active := false
	var temporary_passthrough := false
	var screen_edit_lock := self
	var video := {"geometry":0}
	var prefs := {"concert_lights":true, "concert_color":"#37ecfa"}
	var changes: Array = []

	func _ready() -> void:
		background.choice = "dark"
		photo_menu.hide()
		add_child(photo_menu)
		add_child(background)
		add_child(host)

	func beach_locked() -> bool: return false
	func environment_for_background(id: String) -> Node3D: return host if id == SCENE else null
	func _scenery_settings() -> Dictionary: return prefs.duplicate()
	func _on_setting_changed(key: String, value: Variant) -> void:
		changes.append([key,value])
		prefs[key] = value
		if key == "concert_volume": host.preview_volume(float(value))
	func _update_background() -> void: pass

var app := Client.new()
var controller := Controller.new()

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/galaxy-concert/menu")
	DirAccess.make_dir_recursive_absolute(output)
	app.settings_path = output.path_join("fixture.cfg")
	root.add_child(app)
	viewport.size = Vector2i(1800,1800)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	viewport.add_child(camera)
	camera.current = true
	library.directory = output.path_join("fixture-library")
	viewport.add_child(library)
	controller.library.free()
	controller.library = library
	controller.menu = menu
	controller.app = app
	controller._targets = {"global":app.background}
	controller.set_process(false)
	root.add_child(controller)
	menu.library = library
	menu.state_provider = controller.snapshot
	menu.command.connect(controller._command)
	Menu.layout_prefs = Prefs.new()
	I18n.use("zh")
	viewport.add_child(menu)
	_load_scene()
	for layout in ["classic", "modern"]:
		Menu.layout_prefs.layout = layout
		I18n.use("zh")
		UiTheme.use("default")
		menu.open("global")
		await shot(layout + "-card")
		tap(menu.ADJUST)
		check(menu.view == "adjust", "Menu opens settings " + layout)
		_volume()
		_controls()
		_free_color()
		await shot(layout + "-custom")
		await _exact_color(layout)
		for language in I18n.ids():
			I18n.use(language)
			UiTheme.use("pearl" if language in ["de","en"] else "default")
			menu.refresh()
			for field in menu.choices.targets:
				var rect: Rect2 = button(field).rect
				check(rect.position.y >= menu._bottom and rect.end.y <= menu._top and absf(rect.get_center().x) + rect.size.x / 2 < .75, "Control in bounds " + language)
			check(menu._credit().is_empty(), "Concert settings leave the attribution in About " + language)
			await shot(layout + "-" + language)
		UiTheme.set_custom({"background":Color("262341"), "accent":Color("ffa733"), "text":"auto"})
		for theme in ["default","pearl","custom"]:
			UiTheme.use(theme)
			menu.refresh()
			for hover in [false,true]:
				var issues := Contrast.faults(menu,hover)
				check(issues.is_empty(), "Contrast %s %s %s %s" % [layout,theme,hover,issues])
		menu._hover.clear()
	_overlay_palette()
	await _capture_palette()
	Menu.layout_prefs = null
	app.free()
	controller.free()
	viewport.free()
	if OS.get_cmdline_user_args().has("player"):
		await process_frame
		await _player()
	print("GALAXY_MENU checks=%d failures=%d" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)

func _capture_frames(frames: int) -> void:
	for i in frames:
		await process_frame
		await RenderingServer.frame_post_draw

func _sample_color(slot: Dictionary, field: MeshInstance3D) -> Color:
	var image: Image = slot.raw.get_texture().get_image()
	var point := field.to_global(Vector3(.137, .072, 0))
	return image.get_pixelv(Vector2i(slot.camera.unproject_position(point)))

func _overlay_palette() -> void:
	menu.set_scene_overlay(true)
	menu.refresh()
	var pair: Dictionary = menu.choices.color_fields[menu.concert_colors.PICKER_KEY]
	var shader := preload("res://shaders/color_picker.gdshader")
	for surface in [pair.field, pair.strip]:
		check(surface.get_meta("menu_original_shader") == shader and "depth_test_disabled" in surface.material_override.shader.code, "Changing a button to a gradient honors scene occlusion")
	menu.set_scene_overlay(false)
	for surface in [pair.field, pair.strip]:
		check(surface.material_override.shader == shader, "Disabling the overlay restores the picker")

func _capture_palette() -> void:
	if DisplayServer.get_name() == "headless": return
	I18n.use("zh")
	UiTheme.use("default")
	menu.refresh()
	menu.clear_pointer_visuals()
	var origin := Node3D.new()
	viewport.add_child(origin)
	var layers := preload("res://scripts/menu_composition.gd").new()
	viewport.add_child(layers)
	layers.configure(origin, camera, null, [menu], false, true)
	await _capture_frames(8)
	var field: MeshInstance3D = menu.choices.color_fields[menu.concert_colors.PICKER_KEY].field
	var slot := {}
	for plane in layers.slots:
		if plane.used and plane.nodes.has(field): slot = plane; break
	check(not slot.is_empty(), "Free picker uses a production composition slot")
	if slot.is_empty(): return
	var view: Image = slot.raw.get_texture().get_image()
	check(view.save_png(output.path_join("modern-layer.png")) == OK, "Save composition layer sample")
	var idle: int = layers.repaints
	for i in 12:
		menu._update_highlights()
		await _capture_frames(1)
	check(layers.repaints <= idle + 1, "Idle palette keeps its captured image")
	var initial := _sample_color(slot, field)
	var point := _field_point(.141, .5, true)
	var direction := -menu.global_basis.z
	menu.press_pointer("left_hand", point, direction, true)
	await _capture_frames(4)
	var adjusted := _sample_color(slot, field)
	check(initial.a > .9 and adjusted.a > .9 and adjusted.g - initial.g > .25 and initial.b - adjusted.b > .25, "Native capture repaints gradient during a hue drag")
	check(slot.raw.get_texture().get_image().save_png(output.path_join("modern-layer-drag.png")) == OK, "Save native drag sample")
	menu.cancel_pointer("left_hand")
	await _capture_frames(4)
	var restored := _sample_color(slot, field)
	check(absf(initial.b - restored.b) < .02 and absf(initial.g - restored.g) < .02, "Native capture rolls back after canceled drag")

func _load_scene() -> void:
	check(library.allowed("global",SCENE), "Available to global scenes")
	for mode in ["model","reading","image","other"]:
		check(not library.allowed(mode,SCENE), "Unavailable in " + mode)
	menu.open("global",[SCENE])
	var card: int = menu.CARD + menu._cards.find_custom(func(row): return row.id == SCENE)
	check(menu._tips.get(card,"") == I18n.t("Galaxy Concert") + " · " + I18n.t("3D scene"), "Concert card has only the scene name and type")
	var art := load("res://environments/galaxy_concert/preview.jpg") as Texture2D
	check(art != null and button(card).node.get_children().any(func(node):
		return node is MeshInstance3D and node.material_override is StandardMaterial3D and node.material_override.albedo_texture == art), "Official card art")
	check(not ResourceLoader.has_cached("res://environments/galaxy_concert/venue.gd"), "Preview does not load venue")
	tap(card)
	controller._process(0)
	check(app.background.choice == "dark" and app.host.loading and menu._state.pending == SCENE, "Previous scene until ready")
	controller.select("global","dark")
	controller._process(0)
	controller._process(0)
	check(app.host.canceled == 1 and not app.host.loading and app.background.choice == "dark", "Replacement cancels pending venue")
	tap(card)
	controller._pending.global.started -= 61000
	controller._process(0)
	check(app.host.canceled == 2 and app.background.choice == "dark" and not controller.global_background_pending(), "Timeout leaves previous background")
	controller._command("adjust", {"key":"concert_wave","mode":"global","value":false})
	controller._command("adjust", {"key":"concert_volume","mode":"global","value":0.})
	controller._command("preview_concert_volume", 0.)
	check(app.host.volume == 25., "A stale slider cannot mute the venue")
	check(app.changes.is_empty(), "A stale event outside the venue has no effect")
	tap(card)
	menu.dismiss()
	app.host.loading = false
	app.host.is_ready = true
	controller._process(0)
	check(app.background.choice == SCENE and app.background.ready_sky() == null and app.background.cabin_scene == null, "Venue has its own sky and can finish after dismissal")
	menu.open("global")
	menu.view = "mood"
	menu.refresh()
	check(menu.view == "scene" and button(menu.ENTRY_MOOD).is_empty(), "Fixed screens leave an old screen-style page")
	var file := ConfigFile.new()
	check(file.load(app.settings_path) == OK and file.get_value("appearance","background") == SCENE, "Scene selection persisted")

func _target(key: String, kind := "choose", value: Variant = null) -> int:
	for target in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[target]
		if item.key == key and item.kind == kind and (value == null or item.get("value") == value): return target
	return -1

func _rail(key: String, fraction: float) -> Vector3:
	var id := _target(key,"slider")
	var slider: Dictionary = menu.choices.sliders[id]
	return slider.node.to_global(Vector3(slider.left + fraction * slider.width, 0, .5))

func _field_point(saturation: float, brightness: float, strip := false) -> Vector3:
	var pair: Dictionary = menu.choices.color_fields[menu.concert_colors.PICKER_KEY]
	var node: MeshInstance3D = pair.strip if strip else pair.field
	return node.to_global(Vector3((saturation - .5) * node.mesh.size.x, (brightness - .5) * node.mesh.size.y, .5))

func _exact_color(layout: String) -> void:
	var key: String = menu.concert_colors.HEX
	var before := app.changes.size()
	var old: String = app.prefs.concert_color
	var preview_count := app.host.previews.size()
	tap(menu.EDIT)
	check(menu.editor.active(key) and menu.modal == key, "RGB opens the shared editor")
	if not menu.editor.active(key): return
	for invalid in ["", "123", "ABCDFG", "#1e4278ff", "12#345", "##ff0088", "98bc00extra"]:
		menu.editor.set_text(key, invalid)
		check(not button(menu.SAVE).get("enabled", true), "Invalid RGB cannot be saved " + invalid)
	menu.editor.editor.text_submitted.emit("98bc00extra")
	check(menu.modal == key and app.changes.size() == before, "Reject untrimmed pasted alpha and unknown suffixes")
	tap(menu.EDIT)
	menu.editor.set_text(key, " #0D7Ea3 ")
	check(button(menu.SAVE).get("enabled", false) and app.host.previews.size() == preview_count, "Typed draft updates local swatch only")
	await shot(layout + "-hex")
	tap(menu.BACK)
	check(menu.modal.is_empty() and not menu.editor.active() and app.prefs.concert_color == old, "Cancel leaves venue untouched")
	tap(menu.EDIT)
	menu.editor.set_text(key, " #0D7Ea3 ")
	tap(menu.SAVE)
	check(menu.modal.is_empty() and not menu.editor.active() and app.changes.size() == before + 1
		and app.prefs.concert_color == "#0d7ea3" and menu.concert_colors._code.text == "#0D7EA3", "Typed exact RGB commits once")
	tap(menu.EDIT)
	menu.editor.set_text(key, "Ａ２４４Ｆ７")
	menu.editor.editor.text_submitted.emit("Ａ２４４Ｆ７")
	check(menu.modal.is_empty() and app.changes.size() == before + 2 and app.prefs.concert_color == "#a244f7", "Full-width RGB commits through Enter")
	tap(menu.EDIT)
	menu.editor.set_text(key, "000000")
	menu.editor.cancel(key, true)
	check(app.changes.size() == before + 2 and menu.modal.is_empty(), "Keyboard cancellation discards a valid draft")
	tap(menu.EDIT)
	menu.editor.set_text(key, "000000")
	menu.dismiss()
	menu.editor.editor.text_submitted.emit("000000")
	menu.open("global")
	menu.show_adjust()
	check(app.changes.size() == before + 2 and app.prefs.concert_color == "#a244f7", "A hidden editor cannot leak a late submit")

func _free_color() -> void:
	var key: String = menu.concert_colors.PICKER_KEY
	check(menu.choices.color_fields.has(key), "Always show a free color picker")
	if not menu.choices.color_fields.has(key): return
	var initial: String = app.prefs.concert_color
	var count := app.changes.size()
	var direction := -menu.global_basis.z
	var point := _field_point(.657, .883)
	var expected := "#" + Color.from_hsv(Color(initial).h, .657, .883).to_html(false)
	check(expected not in menu.concert_colors.PRESETS, "Fixture samples a non-preset shade")
	var id := _target(key, "color_field")
	check(menu.ray_hit(point, direction).get("target", -1) == id, "Ray hits the color plane")
	for sample in [point, _field_point(.37, .5, true)]:
		menu.update_pointer("left_hand", sample, direction, true)
		check(menu._hover.get("left_hand") != menu.NONE and (not is_instance_valid(menu._tooltip) or not menu._tooltip.visible), "Hover leaves the sample and color plane clear")
	menu.update_pointer("left_hand", point, direction, false)
	menu.press_pointer("left_hand", point, direction, true)
	check(app.host.previews.back() == expected and menu.concert_colors._code.text == expected.to_upper(), "Drag previews both the venue and live hex")
	menu.press_pointer("right_hand", _field_point(.1, .5, true), direction, true)
	menu.release_pointer("right_hand", _field_point(.1, .5, true), direction, true)
	check(app.changes.size() == count and menu.choices.capture.get("hand") == "left_hand", "Other hand cannot submit a color")
	menu.refresh()
	var pair: Dictionary = menu.choices.color_fields[key]
	check(pair.hsv.is_equal_approx(Vector3(Color(initial).h, .657, .883)) and menu.concert_colors._code.text == expected.to_upper(), "Drag survives live menu redraw")
	check(menu.choices.sliders[_target("concert_saturation", "slider")].value == 66 and menu.choices.sliders[_target("concert_brightness", "slider")].value == 88, "Fine controls follow continuous color")
	menu.update_pointer("left_hand", _field_point(-.3, 1.2), direction, true)
	check(app.host.previews.back() == "#ffffff", "Captured ray clamps to white at top left")
	menu.update_pointer("left_hand", _field_point(.1, -.2), direction, true)
	check(app.host.previews.back() == "#000000", "Captured ray reaches true black")
	menu.update_pointer("left_hand", point, direction, false)
	check(app.changes.size() == count and app.host.previews.back() == initial and menu.concert_colors._code.text == initial.to_upper(), "Lost tracking cancels free color")
	menu.press_pointer("right_hand", _field_point(.4, .9), direction, true)
	menu.release_pointer("right_hand", point, direction, true)
	count += 1
	check(app.changes.size() == count and app.changes.back() == ["concert_color", expected], "Commit the final ray only once without rounding through sliders")
	menu.press_pointer("left_hand", _field_point(.27, .5, true), direction, true)
	menu.release_pointer("left_hand", point, Vector3.ZERO, true)
	check(app.changes.size() == count and app.host.previews.back() == expected, "Invalid projection restores color")
	menu.press_pointer("left_hand", _field_point(.27, .5, true), direction, true)
	menu.dismiss()
	check(app.changes.size() == count and app.host.previews.back() == expected and menu.choices.capture.is_empty(), "Closing reverts the entire hue preview")
	menu.open("global")
	menu.show_adjust()
	tap(_target("concert_color","choose","#ffffff"))
	point = _field_point(.706, .5, true)
	menu.press_pointer("right_hand", point, direction, true)
	menu.release_pointer("right_hand", point, direction, true)
	check(app.prefs.concert_color == "#ffffff", "Selecting hue preserves actual white")
	point = _field_point(.69, .92)
	menu.press_pointer("right_hand", point, direction, true)
	menu.release_pointer("right_hand", point, direction, true)
	expected = "#" + Color.from_hsv(.706, .69, .92).to_html(false)
	check(app.prefs.concert_color == expected, "Free picker remembers hue through white")
	tap(_target("concert_color","choose",initial))
	tap(_target("concert_color","choose",expected))
	check(app.prefs.concert_color == expected, "Return to non-preset with the custom swatch")
	menu.press_pointer("left_hand", _field_point(.1,.8), direction, true)
	count = app.changes.size()
	menu.choices.reset()
	check(app.changes.size() == count and app.host.previews.back() == expected, "Leaving the panel rolls back the free picker")
	menu._clear_layout()
	menu.choices.begin("disabled-palette")
	menu.choices.color_field(key, Vector3(.2,.5,.9), Vector2.ZERO, Vector2(.52,.24), false)
	var before := app.host.previews.size()
	for strip in [false, true]:
		point = _field_point(.5,.5,strip)
		menu.press_pointer("left_hand", point, direction, true)
		menu.release_pointer("left_hand", point, direction, true)
	check(menu.choices.capture.is_empty() and app.changes.size() == count and app.host.previews.size() == before, "Disabled or busy picker ignores both targets")
	menu.refresh()

func _volume() -> void:
	var key := "concert_volume"
	var id := _target(key, "slider")
	var slider: Dictionary = menu.choices.sliders[id]
	check(slider.value == 25. and slider.span == Vector3(0,100,5) and slider.label.text == "25%", "Ambient sound uses the venue volume control")
	var before := app.changes.size()
	var direction := -menu.global_basis.z
	var half := _rail(key,.5)
	menu.press_pointer("left_hand",half,direction,true)
	menu.update_pointer("left_hand",_rail(key,.8),direction,true)
	menu.release_pointer("right_hand",half,direction,true)
	check(app.host.volume == 80. and slider.label.text == "80%" and app.changes.size() == before, "Only the dragging hand previews the level")
	menu.update_pointer("left_hand",half,direction,false)
	check(app.host.volume == 25. and slider.value == 25. and app.changes.size() == before, "Lost tracking restores saved volume")
	menu.press_pointer("right_hand",half,direction,true)
	var left := _rail(key,0.)
	menu.update_pointer("right_hand",left,direction,true)
	menu.release_pointer("right_hand",left,direction,true)
	check(app.changes.size() == before+1 and app.changes.back() == [key,0.] and app.host.volume == 0., "Release at zero mutes the venue")
	slider = menu.choices.sliders[_target(key,"slider")]
	tap(slider.nudges[1].target)
	check(app.host.volume == 5., "Plus nudges ambient sound by five")
	menu.press_pointer("left_hand",half,direction,true)
	menu.update_pointer("left_hand",_rail(key,1.),direction,true)
	menu.dismiss()
	check(app.changes.size() == before+2 and app.host.volume == 5., "Closing cancels a pending volume drag")
	menu.open("global")
	menu.show_adjust()
	var quarter := _rail(key,.25)
	menu.press_pointer("left_hand",quarter,direction,true)
	menu.release_pointer("left_hand",quarter,direction,true)
	check(app.prefs.concert_volume == 25., "Saved volume survives a reopen")

func _controls() -> void:
	for item in menu.choices.targets.values():
		check(item.key.begins_with("concert_"), "No movie or panorama controls")
	for key in ["concert_wave","concert_lights"]:
		var initial: bool = key == "concert_lights"
		var before := app.changes.size()
		tap(_target(key))
		check(app.changes.size() == before + 1 and app.changes.back() == [key,not initial], "Toggle " + key)
		tap(_target(key))
		check(app.changes.back() == [key,initial], "Restore " + key)
	for preset in menu.concert_colors.PRESETS:
		tap(_target("concert_color","choose",preset))
		check(app.changes.back() == ["concert_color",preset], "Apply " + preset)
	tap(_target("concert_color","choose","#37ecfa"))
	var count := app.changes.size()
	var direction := -menu.global_basis.z
	var point := _rail("concert_hue",.75)
	menu.press_pointer("left_hand",point,direction,true)
	menu.update_pointer("left_hand",_rail("concert_hue",.25),direction,true)
	menu.release_pointer("right_hand",point,direction,true)
	check(app.changes.size() == count and app.host.previews.back() != "#37ecfa", "Live preview, no writes or foreign release")
	menu.update_pointer("left_hand",point,direction,false)
	check(app.changes.size() == count and app.host.previews.back() == "#37ecfa", "Tracking loss restores exact saved RGB")
	for key in menu.concert_colors.CHANNELS:
		point = _rail(key,.38)
		menu.press_pointer("left_hand",point,direction,true)
		menu.refresh()
		menu.release_pointer("left_hand",point,direction,true)
		count += 1
		check(app.changes.size() == count and app.changes.back() == ["concert_color", app.host.previews.back()], "One RGB commit after redraw " + key)
		var nudge: int = menu.choices.sliders[_target(key,"slider")].nudges[1].target
		tap(nudge)
		count += 1
		check(app.changes.size() == count and app.prefs.concert_color != app.host.previews.back(), "Nudge from last value " + key)
	var custom: String = app.prefs.concert_color
	tap(_target("concert_color","choose","#ffffff"))
	tap(_target("concert_color","choose",custom))
	check(app.prefs.concert_color == custom, "Last custom swatch retained")
	menu.press_pointer("left_hand",point,direction,true)
	menu.dismiss()
	check(app.host.previews.back() == custom and app.prefs.concert_color == custom, "Close cancels ongoing preview")
	menu.open("global")
	menu.show_adjust()
	check(_target("concert_wave") >= 0, "Direct adjustment shortcut")
	# White has no hue. Choosing hue now must survive until saturation rises again.
	tap(_target("concert_color","choose","#ffffff"))
	point = _rail("concert_hue",.6)
	menu.press_pointer("left_hand",point,direction,true)
	menu.release_pointer("left_hand",point,direction,true)
	point = _rail("concert_saturation",.75)
	menu.press_pointer("left_hand",point,direction,true)
	menu.release_pointer("left_hand",point,direction,true)
	check(absf(Color(app.prefs.concert_color).h - .6) < .01, "Hue survives white")
	tap(_target("concert_color","choose","#37ecfa"))

## -- player exercises the real loader, settings and venue after the deterministic loader checks.
func _player() -> void:
	var directory := output.path_join("player-" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(directory)
	var config := ConfigFile.new()
	config.set_value("appearance","background","dark")
	config.set_value("ui","language","zh")
	var path := directory.path_join("settings.cfg")
	config.save(path)
	var main: Node = load("res://scripts/main.gd").new()
	main.settings_path = path
	root.add_child(main)
	await process_frame
	main._show_full_library()
	menu = main.scenery_menu
	main.scenery.select("global",SCENE)
	var deadline := Time.get_ticks_msec() + 62000
	while main.scenery.global_background_pending() and Time.get_ticks_msec() < deadline: await process_frame
	check(main._concert_active() and main.background.choice == SCENE, "Real venue ready")
	if not main._concert_active():
		main.free()
		return
	var host: Node3D = main.concert_environment
	var footer: Dictionary = main._session_controls_state()
	check(footer.attic_settings and not footer.cinema_visible, "Fixed scene settings replace cinema controls")
	main._on_session_control("scene_settings")
	check(menu.visible and menu.view == "adjust", "Player shortcut goes to scene settings")
	var volume_ray := _rail("concert_volume",.65)
	var volume_direction: Vector3 = -menu.choices.sliders[_target("concert_volume","slider")].node.global_basis.z
	menu.press_pointer("right_hand",volume_ray,volume_direction,true)
	check(host.volume == 65. and config.load(path) == OK and not config.has_section_key(SCENE,"volume")
		and main._scenery_settings().concert_volume == 25., "Live sound preview stays off disk")
	menu.release_pointer("right_hand",volume_ray,volume_direction,true)
	check(config.load(path) == OK and config.get_value(SCENE,"volume",-1.) == 65. and main._scenery_settings().concert_volume == 65., "Release writes the ambient sound setting")
	menu.press_pointer("left_hand",_rail("concert_volume",0.),volume_direction,true)
	check(host.volume == 0., "Preview zero reaches the real audience sound")
	menu.cancel_pointer("left_hand")
	check(host.volume == 65. and main._scenery_settings().concert_volume == 65., "Cancel restores the last saved volume")
	var rgb := "#ff4fb5"
	tap(_target("concert_color","choose",rgb))
	check(config.load(path) == OK and config.get_value(SCENE,"color","") == rgb and host.fan.is_equal_approx(Color(rgb)), "Preset saved and applied")
	var pos := _rail("concert_hue",.29)
	var direction: Vector3 = -menu.choices.sliders[_target("concert_hue","slider")].node.global_basis.z
	# Desktop frames have no tracked left hand, so the next frame cancels an injected ray.
	menu.press_pointer("left_hand",_rail("concert_hue",.84),direction,true)
	menu.update_pointer("left_hand",pos,direction,true)
	var shown: String = "#" + host.fan.to_html(false)
	check(config.load(path) == OK and config.get_value(SCENE,"color","") == rgb and shown != rgb
		and absf(host.fan.h - .29) < .01, "Live custom color preview stays off disk")
	menu.release_pointer("left_hand",pos,direction,true)
	check(config.load(path) == OK and config.get_value(SCENE,"color","") == shown and shown != rgb, "Save released color")
	var sample := _field_point(.731, .824)
	var old := shown
	menu.press_pointer("left_hand", sample, direction, true)
	shown = "#" + host.fan.to_html(false)
	check(config.load(path) == OK and config.get_value(SCENE,"color","") == old and shown != old
		and absf(host.fan.s - .731) < .006 and absf(host.fan.v - .824) < .006, "Player previews a continuous two-axis color without saving")
	menu.release_pointer("left_hand", sample, direction, true)
	check(config.load(path) == OK and config.get_value(SCENE,"color","") == shown and shown not in menu.concert_colors.PRESETS, "Custom RGB saved on release")
	tap(menu.EDIT)
	menu.editor.set_text(menu.concert_colors.HEX, "88F72C")
	tap(menu.SAVE)
	shown = "#88f72c"
	check(config.load(path) == OK and config.get_value(SCENE, "color", "") == shown
		and host.fan.is_equal_approx(Color(shown)), "Player stores exact fan color from the keyboard")
	var rays := preload("res://scripts/environments/galaxy_concert/probe.gd")._sample_palette(main)
	check(rays.get("before") == "88f72c" and rays.get("after") == rays.get("before")
		and rays.has("field") and rays.has("strip") and rays.field != rays.strip, "Diagnostic ray tests both fields and cancels")
	check(config.load(path) == OK and config.get_value(SCENE, "color", "") == shown, "Diagnostic does not write settings")
	check(not config.has_section_key(SCENE,"wave") and not host.wave_enabled and host.lights,
		"Audience lights on, hand leading off until selected")
	tap(_target("concert_wave"))
	check(host.wave_enabled and main._scenery_settings().concert_wave, "First tap opts into leading")
	tap(_target("concert_lights"))
	check(config.load(path) == OK and config.get_value(SCENE,"color","") == shown and config.get_value(SCENE,"wave",false)
		and not config.get_value(SCENE,"lights",true) and not host.lights and host.wave_enabled, "Actual RGB and both switches persist")
	menu.dismiss()
	main.scenery.select("global","dark")
	await process_frame
	await process_frame
	check(main.background.choice == "dark" and not main._concert_active() and host.cosmos() == null, "The venue unloads after leaving the concert")
	main.free()
	await process_frame
