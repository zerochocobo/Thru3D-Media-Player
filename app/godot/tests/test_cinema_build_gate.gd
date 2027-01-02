extends Node
## Run the same source against real debug and release engine binaries, no export.
const Feature := preload("res://scripts/environments/cinema_feature.gd")
const Background := preload("res://scripts/app_background.gd")
const CinemaHost := preload("res://scripts/environments/cinema_environment.gd")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const Loader := preload("res://scripts/environments/cinema_loader.gd")
const Main := preload("res://scripts/main.gd")
const Library := preload("res://scripts/library_menu.gd")
const Player := preload("res://scripts/player_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []

func _ready() -> void: _run.call_deferred()
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); printerr("FAIL: " + message)

func _check_room(host: CinemaHost, id: String) -> void:
	# No new samples will arrive during the switch (e.g. a paused film).
	var held := [Color(.12,.18,.07), Color(.2,.3,.4), Color(.02,.21,.15)]
	host.set_film_light(held)
	var cover := load("res://backgrounds/previews/halls/" + id + ".jpg") as Texture2D
	check(cover != null and cover.get_size() == Vector2(512,240), "Bundled seating chart photograph " + id)
	if id != Halls.GRAND:
		var started := host.switch_hall(id, "")
		check(started, "Start loading %s using the bundled manifest and model" % id)
		if not started: return
		var deadline := Time.get_ticks_msec() + 30000
		while host.loading and Time.get_ticks_msec() < deadline: await get_tree().process_frame
	# A fallback to the previous room must never count as a successful load.
	var ready := host.is_ready and host.hall_id == id and is_instance_valid(host._model)
	check(ready, "Load %s and its navigation without fallback" % id)
	if not ready: return
	var textures := {}
	var lights := {"light_texture":"cinema_light.jpg", "light_off_texture":"cinema_light_off.jpg",
		"screen_texture":"cinema_screen_light.jpg"}
	for entry in host._light_materials:
		var mat: ShaderMaterial = entry.material
		if mat.shader not in [Loader.SURFACE_SHADER, Loader.METAL_SHADER, Loader.SEAT_SHADER, Loader.VHS_PROP_SHADER, Loader.NEAR_PROP_SHADER]: continue
		# Walls keep screen light on the hall's own finer scale; chairs and props on the common one.
		var gain: float = float(host._manifest.get("screen_light_scale", host.LIGHT_SCALE)) / host.LIGHT_SCALE if mat.shader in [Loader.SURFACE_SHADER, Loader.METAL_SHADER] else 1.0
		gain *= host.FILM_SHARE.get(id, 1.0)
		check((mat.get_shader_parameter("film_center") as Vector3).is_equal_approx(Vector3(.2,.3,.4) * gain), "Held film light on " + id)
		var scan := mat.get_shader_parameter("surroundings" if mat.shader == Loader.METAL_SHADER else "surface_texture") as Texture2D
		if scan: textures[scan.resource_path] = true
		if mat.shader not in [Loader.SURFACE_SHADER, Loader.METAL_SHADER]: continue
		for key in lights:
			var texture := mat.get_shader_parameter(key) as Texture2D
			check(texture != null and texture.resource_path == Halls.path(id, lights[key]), "%s binds its own %s" % [id, key])
	var clock := host._model.get_node_or_null("WallClock") as Timer
	check((clock != null) == (id == Halls.VHS), "Wall clock only in the VHS room: " + id)
	if id != Halls.VHS:
		check(host._projector != null, id + " has a projection port")
		check(textures.has(Halls.path(id, "cinema_seat_albedo.jpg")), id + " uses its own seating texture")
		check(textures.has(Halls.path(id, "cinema_carpet_color.jpg")), id + " has its own carpet")
		for scan in ["wall_color", "wood_color", "metal_brushed", "cloud_felt"]:
			check(textures.has(Halls.path(Halls.GRAND, "cinema_%s.jpg" % scan)), "%s uses shared %s" % [id, scan])
		var trim := Halls.path(Halls.GRAND, "cinema_velvet_black.jpg") if id == Halls.GRAND else "res://environments/cinema_materials/grille.png"
		check(textures.has(trim), "Correct surround grille on " + id)
		return
	check(clock and not clock.is_stopped(), "Clock running while presented")
	check(host._vhs_counter and host._vhs_counter.shader == Loader.VHS_COUNTER_SHADER, "VCR display loads on the deck")
	for scan in ["wall_fabric", "wood_walnut", "vhs_paper", "vhs_paint", "props_color", "furniture_color"]:
		check(textures.has(Halls.path(id, "cinema_%s.jpg" % scan)), "VHS room binds " + scan)
	for art in [1, 2]:
		host.set_wall_art(art)
		var expected := Halls.path(id, "drama.png" if art == 1 else "sci_fi.png")
		for side in ["ArtLeft", "ArtRight"]:
			var panel := host._model.find_child(side, true, false) as MeshInstance3D
			var material := panel.material_override as StandardMaterial3D if panel else null
			check(panel != null and panel.visible and material != null and material.albedo_texture != null and
				material.albedo_texture.resource_path == expected, "%s displays %s" % [side, expected])

func _run() -> void:
	var debug := OS.is_debug_build()
	var expected := "--expect-debug" if debug else "--expect-release"
	check(expected in OS.get_cmdline_user_args(), "The actual engine build matches the requested test variant")
	check(Feature.enabled(), "Cinema is available in Debug and Release")
	check(Feature.normalize_background("cinema") == "cinema", "Saved cinema background is safe for this build")
	for choice in ["belfast", "dark", "passthrough", "custom"]:
		check(Feature.normalize_background(choice) == choice, "Ordinary background is unchanged: " + choice)
	I18n.use("en")
	var tile := load("res://backgrounds/previews/cinema.jpg") as Texture2D
	check(tile != null and tile.get_size() == Vector2(512,288), "Bundled public cinema tile")
	var output := ProjectSettings.globalize_path("res://../../build/output/cinema-build-gate/" + ("debug" if debug else "release"))
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--gate-output="): output = argument.trim_prefix("--gate-output=")
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "cinema")
	config.set_value("ui", "language", "en")
	config.set_value("privacy", "history", "none")
	config.save(output.path_join("settings.cfg"))
	var main := Main.new()
	main.settings_path = output.path_join("settings.cfg")
	get_tree().root.add_child(main)
	main.set_process(false); main.video.set_process(false); main.photo.set_process(false)
	main.report_timer.stop()
	check(main.background.choice == "cinema", "Production startup handles a persisted debug cinema choice")
	check(main.cinema_environment != null, "Both builds create the production cinema host")
	var deadline := Time.get_ticks_msec() + 30000
	while main.cinema_environment.loading and Time.get_ticks_msec() < deadline: await get_tree().process_frame
	main._update_background()
	check(main._cinema_scene_active(), "Actual runtime loads and activates the bundled cinema")
	check(not main._cinema_request_interaction("seat"), "Retired seat-selection mode remains disabled")
	check(main._cinema_request_interaction("move"), "Both builds allow scene movement")
	check(main.cinema_environment._light_materials.size() >= 3, "Loaded scene attaches dual baked lighting materials")
	var stale := {"background": "cinema", "cinema_ready": true, "cinema_seat": "J15"}
	var library := Library.new()
	library.settings_provider = func(): return stale
	library.section = Library.Section.SETTINGS; library.tab = Library.BACKGROUND_TAB
	get_tree().root.add_child(library); library.toggle(); library.set_process(false)
	var background_row: Dictionary = library.rows[0]
	check(background_row.get("setting",[])==["scene_open",true],"Legacy tab state delegates to the scene picker")
	check(not Library.SETTING_ORDER.has(Library.BACKGROUND_TAB),"Global settings hide the obsolete Background category")
	main.scenery_menu.open("global"); main.scenery_menu.view="adjust"; main.scenery_menu.refresh()
	check(main.scenery.library.allowed("global","cinema"),"Both builds retain cinema capability")
	check(main.scenery_menu.choices.targets.values().any(func(item): return item.get("key","")=="cinema_interaction"),"Both builds expose movement in scene adjustments")
	check(main.scenery_menu._buttons.any(func(item): return item.target==main.scenery_menu.CURRENT),"Both builds expose return to start")
	main.scenery_menu.dismiss()
	var player := Player.new()
	player.session_controls_provider = func(): return {"cinema_visible": true, "cinema_moving": true, "cinema_seats": true}
	player.state_provider = func(): return {"has_video": true, "geometry": 0, "screen_scene_locked": true}
	get_tree().root.add_child(player); player.toggle(); player.section = 1; player._adjustment = "screen"; player.refresh()
	var cinema_buttons := 0
	for button in player._buttons:
		if int(button.target) in [Player.FREE_MOVEMENT, Player.CINEMA_LIGHTS, Player.CINEMA_SEATS]: cinema_buttons += 1
	check(cinema_buttons == 3 and player._buttons.any(func(item): return item.target==Player.SCENERY), "Cinema keeps three footer shortcuts alongside the shared scene entry")
	var actions: Array = []
	player.action_requested.connect(func(action): actions.append(action))
	player.session_control_requested.connect(func(operation): actions.append(operation))
	player._activate_footer(Player.CINEMA_LIGHTS)
	player._activate_footer(Player.FREE_MOVEMENT)
	player._activate_footer(Player.CINEMA_SEATS)
	check(actions == ["cinema_lights_cycle", "cinema_move_toggle", "cinema_seats"], "Cinema controls act in both builds")
	for id in [Halls.GRAND, Halls.SCOPE, Halls.STUDIO, Halls.VHS]:
		await _check_room(main.cinema_environment, id)
	player.queue_free(); library.queue_free(); main.queue_free()
	await get_tree().process_frame; await get_tree().process_frame
	var result := {"actual_debug_build": debug, "checks": checks, "failures": failures, "passed": failures.is_empty(), "scope": "Actual Windows engine binaries on current source; no export, APK, installation or device tests."}
	var file := FileAccess.open(output.path_join("summary.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(result, "\t")); file.close()
	print("CINEMA_BUILD_GATE debug=%s checks=%d failures=%d" % [debug, checks, failures.size()])
	get_tree().quit(0 if failures.is_empty() else 1)
