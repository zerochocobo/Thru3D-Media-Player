extends SceneTree
## The sound of imported scenes: how much room there is around the viewer, felt out from what the import keeps,
## and which sound the player is given for it.
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Room := preload("res://scripts/scene_import/scene_import_room.gd")
const Sound := preload("res://scripts/scene_import/scene_import_sound.gd")
const Layout := preload("res://scripts/scene_import/scene_import_layout.gd")
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Controller := preload("res://scripts/scene_import/scene_import_controller.gd")
const SceneSound := preload("res://scripts/scene_sound.gd")
const SoundField := preload("res://scripts/sound_field.gd")
const Main := preload("res://scripts/main.gd")
var checks := 0
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/scene-import/room-%d" % Time.get_ticks_usec())

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

func slab(scene: Node3D, at: Vector3, size: Vector3, cut := false) -> void:
	var box := BoxMesh.new(); box.size = size
	var material := StandardMaterial3D.new()
	if cut: material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	box.material = material
	var made := ArrayMesh.new(); made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays()); made.surface_set_material(0, material)
	var node := MeshInstance3D.new(); node.mesh = made; node.position = at; node.name = "Part%d" % scene.get_child_count()
	scene.add_child(node)

## Walls, floor and, if there is one, a ceiling of 0.2 m around this much air, its floor in the middle at `at`.
func room(scene: Node3D, at: Vector3, size: Vector3, ceiling := true, door := 0.0) -> void:
	var half := size / 2.0
	slab(scene, at + Vector3(0, -.1, 0), Vector3(size.x + .4, .2, size.z + .4))
	if ceiling: slab(scene, at + Vector3(0, size.y + .1, 0), Vector3(size.x + .4, .2, size.z + .4))
	for side in [-1, 1]:
		slab(scene, at + Vector3(0, half.y, side * (half.z + .1)), Vector3(size.x + .4, size.y, .2))
		if side > 0 and door > 0.0:
			var rest := (size.z - door) / 2.0
			for part in [-1, 1]: slab(scene, at + Vector3(half.x + .1, half.y, part * (door + rest) / 2.0), Vector3(.2, size.y, rest))
		else: slab(scene, at + Vector3(side * (half.x + .1), half.y, 0), Vector3(.2, size.y, size.z))

func felt(scene: Node3D, eye: Vector3) -> Dictionary:
	var stats: Dictionary = Loader.Audit.audit(scene)
	var core := Layout.core_of(Loader.Audit.drawables(scene), stats.bounds)
	return Room.around(Room.solid(scene, eye - Vector3(0, 1.6, 0), core), eye)

func like(found: Dictionary, wanted: String, message: String, size := 1.0) -> void:
	var got := SceneSound.surroundings(found, size)
	check(got == wanted, "%s: %s from %s, not %s" % [message, got, found, wanted])

func save(scene: Node3D, name: String) -> String:
	var document := GLTFDocument.new(); var state := GLTFState.new()
	document.append_from_scene(scene, state)
	var path := output.path_join(name + ".glb")
	document.write_to_filesystem(state, path)
	return path

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var eye := Vector3(0, 1.6, 0)
	# Rooms of known size, from the middle and from a corner, straight and turned.
	for one: Array in [["room_40", Vector3(4, 2.5, 4)], ["room_110", Vector3(6, 2.8, 6)], ["room_380", Vector3(8, 3.6, 13)], ["room_1500", Vector3(14, 6, 18)],
			["room_6300", Vector3(20, 10, 32)], ["room_25000", Vector3(38, 17, 40)]]:
		var size: Vector3 = one[1]
		for turned in [0.0, 33.0]:
			var scene := Node3D.new(); root.add_child(scene)
			var body := Node3D.new(); body.rotation_degrees.y = turned; scene.add_child(body); room(body, Vector3.ZERO, size)
			for spot in [Vector3.ZERO, Vector3(size.x * .3, 0, size.z * .3)]:
				var found := felt(scene, body.basis * spot + eye)
				like(found, one[0], "A room %s turned %d, from %s" % [size, turned, spot])
				check(not found.open and absf(log(found.volume / (size.x * size.y * size.z))) < .45, "Volume of %s turned %d from %s: %.0f" % [size, turned, spot, found.get("volume", 0.0)])
			scene.free()
	# In the open: no ceiling, a roof on posts, nothing but ground.
	var garden := Node3D.new(); root.add_child(garden); room(garden, Vector3.ZERO, Vector3(12, 3, 12), false)
	like(felt(garden, eye), SceneSound.BEACH, "A walled garden"); garden.free()
	var shelter := Node3D.new(); root.add_child(shelter); slab(shelter, Vector3(0, -.1, 0), Vector3(20, .2, 20)); slab(shelter, Vector3(0, 3, 0), Vector3(8, .2, 8))
	for x in [-3.8, 3.8]: for z in [-3.8, 3.8]: slab(shelter, Vector3(x, 1.5, z), Vector3(.2, 3, .2))
	like(felt(shelter, eye), SceneSound.BEACH, "A roof on four posts"); shelter.free()
	var wood := Node3D.new(); root.add_child(wood); slab(wood, Vector3(0, -.1, 0), Vector3(30, .2, 30))
	for step in 40: slab(wood, Vector3(cos(step * 2.4), 0, sin(step * 2.4)) * (3.0 + step * .2) + Vector3(0, 3, 0), Vector3(3, 3, 3), true)
	like(felt(wood, eye), SceneSound.BEACH, "Leaves are no walls"); wood.free()
	# Wide open country with hills at its far end, higher than what is looked at.
	var country := Node3D.new(); root.add_child(country); slab(country, Vector3(0, -.1, 0), Vector3(300, .2, 300))
	for side in [-1, 1]: slab(country, Vector3(side * 140, 40, 0), Vector3(20, 80, 300)); slab(country, Vector3(0, 40, side * 140), Vector3(300, 80, 20))
	like(felt(country, eye), SceneSound.BEACH, "Open country between hills")
	slab(country, Vector3(0, 30, 0), Vector3(100, .2, 100)); check(felt(country, eye).is_empty(), "High and wide with something overhead: not known"); country.free()
	var skylight := Node3D.new(); root.add_child(skylight); room(skylight, Vector3.ZERO, Vector3(12, 4, 12), false)
	for side in [-1, 1]: slab(skylight, Vector3(side * 4, 4.1, 0), Vector3(4.4, .2, 12)); slab(skylight, Vector3(0, 4.1, side * 4), Vector3(4, .2, 4.4))
	like(felt(skylight, eye), "room_380", "A hall with a skylight"); skylight.free()
	var street := Node3D.new(); root.add_child(street); slab(street, Vector3(0, -.1, 0), Vector3(22, .2, 40))
	for side in [-1, 1]:
		slab(street, Vector3(side * 9, 5, 0), Vector3(4, 10, 40)); slab(street, Vector3(0, 5, side * 20), Vector3(22, 10, .4))
		slab(street, Vector3(side * 1.6, 4, side * 3), Vector3(2, 1.5, .3))
	like(felt(street, eye), SceneSound.BEACH, "A street with signs across it"); street.free()
	# An endless hall goes on beyond what is looked at. Furniture is not a wall, and being in a chair is nothing.
	var mall := Node3D.new(); root.add_child(mall); room(mall, Vector3.ZERO, Vector3(120, 8, 90))
	like(felt(mall, eye), "room_25000", "A hall wider than what is looked at"); mall.free()
	var parlour := Node3D.new(); root.add_child(parlour); room(parlour, Vector3.ZERO, Vector3(6, 2.8, 6))
	slab(parlour, Vector3(0, .9, .5), Vector3(.9, 1.0, .3)); slab(parlour, Vector3(1.5, .4, -1.5), Vector3(1.6, .8, .9)); slab(parlour, Vector3(-2.7, 1, 0), Vector3(.5, 2, 2))
	like(felt(parlour, eye), "room_110", "A furnished room"); parlour.free()
	check(Room.around({}, eye).is_empty() and SceneSound.surroundings({}, 1.0).is_empty() and SceneSound.surroundings({"open": false, "volume": .5}, 1.0).is_empty(), "Nothing known, no room")

	# A parlour with a door to a big hall: read as a file, entered, walked through.
	var house := Node3D.new(); house.name = "House"; root.add_child(house)
	room(house, Vector3.ZERO, Vector3(5, 2.8, 6), true, 1.0); room(house, Vector3(13.2, 0, 0), Vector3(21, 9, 26))
	var path := save(house, "house"); house.free()
	var options := {"cache_dir": output.path_join("cache"), "unit": 1.0, "entry": Vector3(0, 0, 1)}
	var began := Time.get_ticks_msec()
	var result := Loader.new().load_scene(path, "high", options)
	check(result.has("root") and result.info.has("room") and result.info.room.bits.size() < 20000, "A scene keeps what is solid around its entry")
	var block: Dictionary = result.info.room; result.root.free()
	var again := Loader.new().load_scene(path, "high", options.merged({"room": true}))
	check(again.cached and again.info.room.bits == block.bits, "and has it when it is opened again"); again.root.free()
	# One read before that: as it is for most, read anew for someone who listens for it, once.
	var key := Loader._cache_key(path, "high", options)
	var old: Node3D = Cache.restore(key, options.cache_dir); var info: Dictionary = old.get_meta(Cache.META); info.erase("room"); old.set_meta(Cache.META, info)
	Cache.store(key, old, {}, options.cache_dir); old.free()
	var plain := Loader.new().load_scene(path, "high", options); check(plain.cached and not plain.info.has("room"), "An older one opens as it is"); plain.root.free()
	for expected in [false, true]:
		var asked := Loader.new().load_scene(path, "high", options.merged({"room": true}))
		check(asked.cached == expected and asked.info.has("room"), "Read again once for its room (%s)" % expected); asked.root.free()

	var sound := Sound.new(); var changes := []
	sound.changed.connect(func() -> void: changes.append(sound.place))
	sound.enter(block, Vector3(0, 1.6, 1), 1.0)
	check(sound.place in ["room_40", "room_110"] and changes.is_empty(), "Entered: a small room (%s)" % sound.place)
	var parlour_sound := sound.place
	var stay := func(at: Vector3, size: float, looks: int) -> void:
		for look in looks:
			sound._due = 0; sound.follow(at, size)
			while sound._task >= 0 and not WorkerThreadPool.is_task_completed(sound._task): OS.delay_msec(1)
	stay.call(Vector3(.5, 1.6, 1.5), 1.0, 4); check(changes.is_empty(), "A step to the side changes nothing")
	for step in 12: stay.call(Vector3(step, 1.6, 0), 1.0, 1)
	check(changes.is_empty(), "Nor does walking, before one stands")
	stay.call(Vector3(12, 1.6, 0), 1.0, 4); check(changes == ["room_6300"], "Standing in the hall it is a hall (%s)" % [changes])
	stay.call(Vector3(0, 1.6, 1), 1.0, 4); check(changes.size() == 2 and sound.place == parlour_sound, "and back in the parlour a small room")
	stay.call(Vector3(0, 1.6, 1), 4.0, 3); check(changes.size() == 3 and sound.place in ["room_1500", "room_6300"], "Shown four times as large it is as large (%s)" % sound.place)
	stay.call(Vector3(500, 1.6, 1), 4.0, 4); check(sound.place.is_empty(), "Far from anything known there is no room")
	sound.leave(); check(sound.place.is_empty(), "Left")
	# A room on the border between two sizes stays with the one it had.
	var edge := {"open": false, "volume": sqrt(3.6 * 2.5 * 4.4 * 5.5 * 2.9 * 7.0)}
	for before in ["room_40", "room_110"]: check(SceneSound.surroundings(edge, 1.0, before) == before, "Between two sizes: stays " + before)

	# In the player: the dark background with a scene on it. Songs come from where one entered, wherever the scene is turned to.
	var main := Main.new(); var scenes := Controller.new(); main.scene_import = scenes
	var film: RefCounted = load("res://scripts/film_sound.gd").new()
	var video := Node3D.new(); video.set_script(load("res://scripts/mpv_video_display.gd")); main.video = video; film = video.film_sound
	scenes.sound.enter(block, Vector3(0, 1.6, 1), 1.0)
	main._place_sound("dark"); check(film.scene == parlour_sound, "The film plays in the room of the scene")
	film.choice = SoundField.SCENE; check(SoundField.order(film._wanted()).contains("room "), "as loudspeakers in a room")
	check(main.scene_sound_wanted(), "Listened for"); film.choice = SoundField.SURROUND; check(not main.scene_sound_wanted(), "or not")
	scenes._root = Node3D.new(); root.add_child(scenes._root); scenes._root.rotation_degrees.y = 70; scenes._spawn = Transform3D(Basis(Vector3.UP, deg_to_rad(20)), Vector3.ZERO)
	check(scenes.front().is_equal_approx(Basis(Vector3.UP, deg_to_rad(90))), "Songs keep to the scene when it is turned")
	main._place_sound("night"); check(film.scene.is_empty(), "Another background, no room"); scenes.sound.leave()
	main._place_sound("dark"); check(film.scene.is_empty(), "The plain dark background has none")
	scenes._root.free(); scenes._root = null; scenes.free(); video.free(); main.scene_import = null; main.video = null; main.free()
	print("Scene room: %d checks, %d failures, %d ms" % [checks, failures.size(), Time.get_ticks_msec() - began])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
