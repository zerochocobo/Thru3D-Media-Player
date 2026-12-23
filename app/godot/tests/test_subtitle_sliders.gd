extends SceneTree
const Depth := preload("res://scripts/subtitle_depth.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Style := preload("res://scripts/subtitle_style.gd")
var failures: Array[String] = []
var state := {"has_video": true, "geometry": 1, "subtitle_distance": 5.0, "subtitle_vertical_position": 0.0}
var saves: Array = []
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

## The pages behind the appearance tab are reached from its first one.
func open_section(menu: Node3D, section: int) -> void:
	if menu._subtitle_section not in [Menu.SUBTITLE_COMMON, section]: menu._activate(menu._subtitle_section)
	if menu._subtitle_section != section: menu._activate(section)

func _run() -> void:
	var settings := ConfigFile.new()
	check(Depth.restore_position(settings) == 0, "New settings default to centre")
	for index in 5:
		settings.set_value("subtitles", "position", index)
		check(is_equal_approx(Depth.elevation(Depth.restore_position(settings)), [0.488, 0.244, 0.0, -0.244, -0.488][index]), "Legacy position retains its angle")
	settings.set_value("subtitles", "elevation_degrees", 45.0)
	check(Depth.restore_position(settings) == 45, "New angle overrides legacy index")
	var restored := ConfigFile.new()
	restored.parse(settings.encode_to_text())
	check(Depth.restore_position(restored) == 45, "Angle persists across reload")
	check(Depth.position(INF) == 0 and Depth.position(-100) == -60 and Depth.position(100) == 60, "Angle validation")
	for angle in [-60.0, 0.0, 60.0]:
		var direction := Basis(Vector3.RIGHT, Depth.elevation(angle)) * Vector3.FORWARD
		check(is_equal_approx(direction.y, sin(deg_to_rad(angle))), "Positive angle points up, negative down")
	check(Depth.distance(15) == 5 and is_equal_approx(Depth.distance(0.1), 0.1), "Distance bounds are 0.1m to 5m")
	for old_distance in [-1.0, 0.0, 0.1]:
		check(is_equal_approx(Depth.distance(old_distance), 0.1) and Depth.slider_fraction(old_distance) == 0, "Values below 0.1m clamp to the lower endpoint")
	for near_distance in [0.5, 0.99]:
		check(Depth.distance(near_distance) == near_distance and Depth.slider_fraction(near_distance) > 0, "Submeter distances remain available for projection tests")
	check(Depth.distance(INF) == Depth.DEFAULT and Depth.distance(NAN) == Depth.DEFAULT, "Non-finite distances restore the default")
	check(is_equal_approx(Depth.slider_distance(0), 0.1) and Depth.slider_distance(1) == 5 and is_equal_approx(Depth.slider_distance(-1), 0.1), "Distance rail spans 0.1m to 5m")
	var distance_row := Depth.slider_row("subtitle_distance", 0.1)
	check(distance_row.span == Vector3(0.1, 5, 0.1) and is_equal_approx(distance_row.value, 0.1), "Shared menu distance row allows the nearest test distance")
	var menu := Menu.new()
	menu.state_provider = func(): return state
	menu.adjustment_requested.connect(func(key, value): state[key] = value.value if value is Dictionary else value)
	menu.setting_requested.connect(func(key, value): state[key] = value.value if value is Dictionary else value; saves.append([key, value]))
	root.add_child(menu)
	menu.toggle()
	menu._activate(110)
	# Subtitles open on their details (2026-11-04); with no other group that is the appearance.
	check(menu._subtitle_detail_group() == "appearance", "CC opens on its appearance details")
	var rails := []
	for section in [Menu.SUBTITLE_COMMON, Menu.SUBTITLE_COLORS, Menu.SUBTITLE_PLACEMENT]:
		open_section(menu, section)
		check(menu.choices.opened.is_empty(), "Changing sections does not open a chooser")
		for id in menu.choices.sliders: rails.append(menu.choices.targets[id].key)
		for target in menu.choices.sliders.keys():
			var slider: Dictionary = menu.choices.sliders[target]
			var key: String = menu.choices.targets[target].key
			var centre: Vector3 = menu.to_local(slider.node.global_position)
			var start := Vector3(centre.x + slider.left, centre.y, 1)
			var end := Vector3(start.x + slider.width, start.y, 1)
			var before := saves.size()
			check(menu.press_pointer("right", menu.to_global(start), -menu.global_basis.z, true), "Ray captures rail")
			check(is_equal_approx(state[key], slider.span.x) and saves.size() == before and menu.has_pointer_capture(), "Press previews lower endpoint without saving")
			menu.update_pointer("left", menu.to_global(end), -menu.global_basis.z, true)
			check(is_equal_approx(state[key], slider.span.x), "Other hand cannot change captured slider")
			menu.refresh_values()
			menu.update_pointer("right", menu.to_global(end), -menu.global_basis.z, true)
			check(is_equal_approx(state[key], slider.span.y), "Drag survives menu redraw and reaches upper endpoint")
			menu.release_pointer("left", Vector3.ZERO, Vector3.ZERO, false)
			check(menu.has_pointer_capture(), "Other hand cannot release captured rail")
			menu.release_pointer("right", Vector3.ZERO, Vector3.ZERO, false)
			check(saves.size() == before + 1 and not menu.has_pointer_capture(), "Tracking loss commits last preview once")
	check(rails == ["subtitle_delay", "subtitle_size", "subtitle_transparency", "subtitle_horizontal_position", "subtitle_vertical_position", "subtitle_distance"], "Every immersive slider is reachable in exactly one section")
	# Closing an active drag also saves once.
	var target: int = menu.choices.sliders.keys().filter(func(id): return menu.choices.targets[id].key == "subtitle_vertical_position")[0]
	var slider: Dictionary = menu.choices.sliders[target]
	var centre: Vector3 = menu.to_local(slider.node.global_position)
	var point := Vector3(centre.x + slider.left + slider.width / 2, centre.y, 1)
	menu.press_pointer("right", menu.to_global(point), -menu.global_basis.z, true)
	check(state.subtitle_vertical_position == 0, "Angle midpoint returns to centre")
	var before := saves.size()
	menu.dismiss()
	check(saves.size() == before + 1 and not menu.has_pointer_capture(), "Dismiss saves and clears slider capture")
	state.geometry = 0
	state.source_uri = "file:///movie.mkv"
	state.subtitle_track = 1
	state.subtitle_options = []
	for index in 8: state.subtitle_options.append({"id": index + 1, "title": "Track %d" % index, "codec": "hdmv_pgs_subtitle"})
	menu.subtitle_requested.connect(func(id): state.subtitle_track = id)
	menu.toggle(); menu._activate(110)
	if menu._subtitle_detail_group() != "appearance": menu._activate(Menu.SUBTITLE_APPEARANCE)
	check(menu._subtitle_section == Menu.SUBTITLE_COMMON and menu.choices.sliders.size() == 2, "A new movie opens with sync and size")
	open_section(menu, Menu.SUBTITLE_PLACEMENT)
	check(menu.choices.sliders.size() == 1, "PGS vertical position is adjustable")
	open_section(menu, Menu.SUBTITLE_COLORS)
	check(menu.choices.sliders.size() == 1 and not menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_style"), "PGS has transparency and no text-only style")
	var pgs_targets := menu.choices.targets.keys().filter(func(id): return menu.choices.targets[id].get("key") == "subtitle_pgs_tint")
	check(pgs_targets.size() == 5 and menu.choices.opened.is_empty(), "PGS has original and four inline tint swatches")
	for target_id in pgs_targets:
		var item: Dictionary = menu.choices.targets[target_id]
		var button: Dictionary = menu._buttons.filter(func(entry): return entry.target == target_id)[0]
		var label: Label3D = button.node.get_child(0)
		check((not label.text.is_empty()) == (item.value == "original"), "Only Original uses a text button")
		if item.value != "original":
			check(is_equal_approx(button.rect.size.x, button.rect.size.y), "Tint hit surface is square around its circular swatch")
	var tint_target: int = pgs_targets.filter(func(id): return menu.choices.targets[id].value == "yellow")[0]
	var tint_button: Dictionary = menu._buttons.filter(func(entry): return entry.target == tint_target)[0]
	var tint_ray: Vector3 = tint_button.node.to_global(Vector3(0, 0, 1))
	menu.press_pointer("right", tint_ray, -menu.global_basis.z, true)
	check(not state.has("subtitle_pgs_tint"), "PGS color does not commit before trigger release")
	menu.release_pointer("right", tint_ray, -menu.global_basis.z, true)
	check(state.get("subtitle_pgs_tint") == "yellow" and saves.back() == ["subtitle_pgs_tint", "yellow"] and menu._subtitle_appearance_open, "Ray release saves tint and retains appearance panel")
	check(Style.normalize_pgs("invalid") == "original" and Style.normalize_pgs(null) == "original", "Invalid saved colors restore Original")
	state.subtitle_options[0].codec = "subrip"
	menu.refresh()
	check(menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_style") and not menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_pgs_tint"), "Switching to text restores text styles")
	check(state.subtitle_pgs_tint == "yellow", "Text track does not overwrite PGS preference")
	state.subtitle_options[0].codec = "hdmv_pgs_subtitle"
	menu.refresh()
	var blocker: Dictionary = menu._ray_blockers[0]
	var top: float = blocker.node.position.y + blocker.rect.size.y / 2.0
	var left_x: float = menu._subtitle_main_bounds.get_center().x
	for point_local in [Vector3(menu._subtitle_main_bounds.position.x + 0.015, top - 0.35, 1), Vector3(left_x, top - 0.012, 1), Vector3(left_x, 0.30, 1)]:
		var origin := menu.to_global(point_local)
		var hit := menu.ray_hit(origin, -menu.global_basis.z)
		check(not hit.is_empty() and not hit.enabled and hit.target == menu.NONE, "The panel's margin stops the ray")
		check(menu.press_pointer("right", origin, -menu.global_basis.z, true) and menu._subtitle_open and menu.visible, "Blank press is consumed without dismissing subtitles")
	var row: Dictionary = menu._buttons.filter(func(button): return button.target == Menu.SUBTITLE_ROW + 2)[0]
	var row_origin: Vector3 = row.node.to_global(Vector3(0, 0, 1))
	check(menu.ray_hit(row_origin, -menu.global_basis.z).target == row.target, "Track in front of the surface stays selectable")
	menu.press_pointer("right", row_origin, -menu.global_basis.z, true)
	menu.release_pointer("right", row_origin, -menu.global_basis.z, true)
	check(state.subtitle_track == 2 and menu._subtitle_open and menu._subtitle_appearance_open, "Selecting a track retains the adjustment panel")
	menu.stick_scroll(-1, 0.5)
	check(menu._subtitle_offset > 0 and not menu.allows_playback_sticks(), "Many-track list scrolls while playback shortcuts remain isolated")
	menu._activate(Menu.SUBTITLE_AUTO)
	check(state.subtitle_auto_load == false and menu._subtitle_open, "Automatic loading switch changes only its setting and stays open")
	menu._activate(Menu.SUBTITLE_CLOSE)
	check(not menu._subtitle_open and menu.visible and menu.allows_playback_sticks(), "Explicit close returns to the normal transport bar")
	menu.free()
	_persist_tint()
	for failure in failures: push_error(failure)
	print("Subtitle slider checks=", checks, " failures=", failures.size())
	quit(0 if failures.is_empty() else 1)

func _persist_tint() -> void:
	var main := preload("res://scripts/main.gd").new()
	main.video = preload("res://scripts/mpv_video_display.gd").new()
	var directory := ProjectSettings.globalize_path("res://../../build/output/pgs-tint")
	DirAccess.make_dir_recursive_absolute(directory)
	main.settings_path = directory.path_join("preference-fixture.cfg")
	main._on_player_setting("subtitle_style", "cyan_black")
	main._on_player_setting("subtitle_pgs_tint", "pink")
	var saved := ConfigFile.new()
	check(saved.load(main.settings_path) == OK and saved.get_value("subtitles", "pgs_tint") == "pink", "Production action routing saves PGS tint to settings")
	main.settings = saved
	main.video.subtitle_pgs_tint = "original"; main.video.subtitle_style = "white_black"
	main._restore_subtitle_settings()
	check(main.video.subtitle_pgs_tint == "pink" and main.video.subtitle_style == "cyan_black", "Production restart restore retains independent text and PGS colors")
	main._on_player_setting("subtitle_pgs_tint", "original")
	check(main.video.subtitle_style == "cyan_black" and main.settings.get_value("subtitles", "pgs_tint") == "original", "Restoring Original preserves the text style")
	main.settings = ConfigFile.new(); main._restore_subtitle_settings()
	check(main.video.subtitle_pgs_tint == "original", "New and legacy settings preserve authored PGS colors")
	main.video.free(); main.free()
