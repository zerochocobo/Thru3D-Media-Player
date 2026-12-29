extends SceneTree
## The atmosphere controller inside the running player: settings, the scene menu's row, a
## picture's folder and its keep-out rectangle.
const Main := preload("res://scripts/main.gd")
const Memory := preload("res://scripts/atmosphere/atmosphere_memory.gd")

## Stands in for the plugin: a book asked for opens as request 7.
class Platform extends Object:
	signal book_ready(id: int, payload: String)
	signal book_page(id: int, page: int, path: String)
	func book_open(_uri: String, _style: String) -> int: return 7
	func book_close(_session: int) -> void: pass
	func book_render(_session: int, _page: int, _edge: int) -> bool: return true

var checks := 0
var failures: Array = []

func check(value: bool, message: String, detail: Variant = null) -> void:
	checks += 1
	if not value: failures.append(message); printerr(message + ("" if detail == null else ": " + str(detail)))

func _initialize() -> void: _run.call_deferred()

func settle(seconds: float) -> void:
	await create_timer(seconds).timeout

func _run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/atmosphere/integration-") + str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	var config := ConfigFile.new(); config.set_value("appearance", "background", "dark"); config.set_value("ui", "language", "zh")
	config.set_value("atmosphere", "theme", "rain"); config.set_value("atmosphere", "amount", 2)
	var settings_path := directory.path_join("settings.cfg"); config.save(settings_path)
	var main := Main.new(); main.settings_path = settings_path; root.add_child(main)
	await process_frame
	var air: Node = main.atmosphere
	air.memory = Memory.new(directory.path_join("memory")); air.memory.load_saved()
	check(air.theme_global == "rain" and air.amount == 2 and air.sound_on and air.theme_photo == "", "Saved choices are restored")
	await settle(0.4)
	check(air.field.theme == "rain" and air.field.particle_count() == 1120 and air.field.opacity > 0.0, "The library shows the global theme", [air.field.theme, air.field.particle_count(), air.field.opacity])
	check(air.last.keep == "" and air.field.layers[0].material.get_shader_parameter("screen_half") == Vector2.ZERO, "Nothing to keep clear without a picture")
	var browser: RefCounted = main.recent_menu.web_browser
	browser.opened = true
	browser.data = {"active": true, "playing": true}
	air._process(2.0)
	check(air.last.shown and air.last.keep == "" and not air.last.audible and air.sound.player.stream_paused, "Web playback quiets the rain while particles stay visible")
	browser.data.playing = false
	air._process(2.0)
	check(air.last.audible and not air.sound.player.stream_paused, "Pausing the page brings back rain audio")
	browser.close()

	# The scene menu's row.
	main.scenery.open(main.recent_menu)
	var menu: Node3D = main.scenery_menu
	check(menu._state.get("atmosphere", {}).get("theme", "") == "rain", "Menu reads the global theme", menu._state.get("atmosphere"))
	check(menu._buttons.any(func(item): return item.target == menu.ENTRY_ATMOSPHERE), "The scene page shows the way in to the themes")
	# Two buttons sharing a number open whichever is tested first: the themes once opened the attic's screen page.
	var numbers := {}
	var constants: Dictionary = menu.get_script().get_script_constant_map()
	for constant in constants:
		var number = constants[constant]
		if typeof(number) != TYPE_INT or number < 10100 or number >= 10400: continue
		check(not numbers.has(number), "Every scene menu button has its own number", [constant, numbers.get(number)])
		numbers[number] = constant
	if menu._state.has("mood_light"):
		var lit: bool = menu._state.mood_light.on
		menu._activate(menu.ENTRY_MOOD)
		check(menu.view == "mood" and menu._state.mood_light.on == lit, "The mood light entry opens its page and leaves the light as it was")
		menu.navigate_back()
	menu._activate(menu.ENTRY_ATMOSPHERE)
	check(menu.view == "atmosphere" and menu._buttons.any(func(item): return item.target == menu.ATMOSPHERE + 2), "Its page draws the theme row")
	menu._activate(menu.ATMOSPHERE + 2)
	check(air.theme_global == "snow" and menu._state.atmosphere.theme == "snow", "Choosing a theme applies and redraws")
	menu._activate(menu.ATMOSPHERE_AMOUNT); menu._activate(menu.ATMOSPHERE_SOUND)
	check(air.amount == 0 and not air.sound_on, "Amount cycles and sound toggles", [air.amount, air.sound_on])
	var saved := ConfigFile.new(); saved.load(settings_path)
	check(saved.get_value("atmosphere", "theme", "") == "snow" and saved.get_value("atmosphere", "amount", -1) == 0 and saved.get_value("atmosphere", "sound", true) == false, "Choices are saved")
	main.scenery_menu.dismiss()
	await settle(2.2)
	check(air.field.theme == "snow" and air.field.particle_count() == 350 and air.field.opacity > 0.0, "The old theme fades out before the new one is built", [air.field.theme, air.field.particle_count()])

	# A flat picture: the picture default applies, the picture is kept clear, its folder remembers.
	var folder := directory.path_join("trip"); DirAccess.make_dir_recursive_absolute(folder)
	var source := folder.path_join("flat.png")
	var image := Image.create(320, 180, false, Image.FORMAT_RGB8); image.fill(Color(.3, .4, .2)); image.save_png(source)
	main.photo.open_image("file://" + source, "Flat")
	main.photo_active = true; main.player_menu = main.photo_menu
	var deadline := Time.get_ticks_msec() + 20000
	while main.photo.loading and Time.get_ticks_msec() < deadline: await process_frame
	await settle(2.0)
	check(air.last.theme == "" and air.field.opacity == 0.0, "Pictures start without a theme", air.last)
	main.scenery.open(main.photo_menu)
	check(menu.mode == "global" and menu._state.atmosphere.folder == true and menu._state.atmosphere.theme == "", "Shared scenes keep the picture folder's own atmosphere", menu._state.atmosphere)
	menu._activate(menu.ATMOSPHERE + 3)
	check(air.theme_photo == "" and air.theme_global == "snow", "A folder's choice leaves the defaults alone")
	check(air.memory.lookup("file://" + folder) == {"theme": "leaves"}, "The folder remembers", air.memory.lookup("file://" + folder))
	main.scenery_menu.dismiss()
	await settle(0.5)
	check(air.field.theme == "leaves" and air.last.keep == "photo", "The folder's theme shows around the picture", air.last)
	var half: Vector2 = air.field.layers[0].material.get_shader_parameter("screen_half")
	check(half.x > 0.0 and is_equal_approx(half.x / half.y, 16.0 / 9.0), "The picture's rectangle reaches the shader", half)
	check(not air.last.audible, "Sound stays off when switched off")
	air.command("image", "sound", true)
	await settle(0.3)
	check(air.last.audible and air.sound.theme == "leaves" and air.sound.player.playing, "The recording plays with the picture", [air.last, air.sound.theme])

	# Clearing per-file settings forgets the folder.
	main._clear_file_settings(false)
	check(air.memory.lookup("file://" + folder).is_empty(), "Clearing settings forgets folders")
	await settle(2.0)
	check(air.field.opacity == 0.0 and air.last.theme == "", "The picture returns to its default", air.last)

	# A puzzle of the picture: the theme stays, and the board is what is kept clear.
	air.command("image", "theme", "snow")
	var host: Node = main.puzzle_game
	host.store = load("res://scripts/puzzle/puzzle_store.gd").new(directory.path_join("puzzles"))
	check(host.start(), "A puzzle starts from the picture")
	deadline = Time.get_ticks_msec() + 8000
	while host.active and host.panel.preparing and Time.get_ticks_msec() < deadline: await create_timer(0.01).timeout
	await settle(0.5)
	check(host.session != null and not host.session.spherical and air.last.keep == "puzzle" and air.last.theme == "snow", "The puzzle shows the picture's theme", air.last)
	check(air.field.layers[0].material.get_shader_parameter("screen_half") == host.session.frame_size() * 0.5, "The puzzle board is kept clear",
		air.field.layers[0].material.get_shader_parameter("screen_half") if not air.field.layers.is_empty() else null)

	# A book or a comic: its open pages are kept clear, in metres, wherever and however large it hangs.
	host.finish()
	air.command("global", "theme", "snow")
	var platform := Platform.new()
	var plugin: Object = main.platform_plugin
	main.platform_plugin = platform
	main._open_book("file:///comic.epub", "comic.epub")
	var book: Node3D = main.book
	for single in [false, true]:
		book.single = single; book._layout()
		for size_step in [0, book.SIZES.size() - 1]:
			book.set_size_step(size_step)
			book._arrive = 1.0; book._pose()
			air._process(0.1)
			var material: ShaderMaterial = air.field.layers[0].material if not air.field.layers.is_empty() else null
			check(air.last.keep == "book" and air.last.theme == "snow" and material != null, "A theme shows around the open book", air.last)
			if material == null: continue
			var inverse: Transform3D = Transform3D(material.get_shader_parameter("screen_inverse") as Projection)
			var reach: Vector2 = material.get_shader_parameter("screen_half")
			check(is_equal_approx(inverse.basis.get_scale().x, 1.0), "The margin round the book is in metres", inverse.basis.get_scale())
			for corner in [Vector2(-1, -0.5), Vector2(1, -0.5), Vector2(-1, 0.5), Vector2(1, 0.5)]:
				var page: Vector3 = book.model.to_global(Vector3(corner.x * book.model.page_size.x, corner.y * book.model.page_size.y, 0))
				var seen: Vector3 = inverse * page
				check(absf(absf(seen.x) - reach.x) < 0.001 and absf(absf(seen.y) - reach.y) < 0.001 and absf(seen.z) < 0.001,
					"The corners of the open pages are the corners kept clear", [seen, reach])
	main._close_book_quietly()
	air._process(0.1)
	check(air.last.keep == "", "Nothing is kept clear once the book is closed", air.last)
	main.platform_plugin = plugin; book.platform = plugin; platform.free()

	print("Atmosphere integration: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
