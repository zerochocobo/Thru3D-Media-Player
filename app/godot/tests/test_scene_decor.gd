extends SceneTree
## Decorating: the library of the viewer's things, and what stands where in each place.
const Decor := preload("res://scripts/scene_import/scene_decor.gd")
const Library := preload("res://scripts/scene_import/scene_props_library.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
var checks: Array[Dictionary] = []
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/scene-decor/test-objects")

class FakeBackground extends RefCounted:
	var choice := "dark"

class FakeSceneLibrary extends RefCounted:
	var entries := {}
	var busy := false
	var directory := ""
	var adopted: Array = []
	func adopt(path: String, title: String, origin: String, digest: String = "") -> bool:
		adopted.append([path, title, origin, FileAccess.file_exists(path), digest])
		return true

class FakeScenes extends RefCounted:
	const SECTION := "scene_import"
	var active_id := ""
	var pending_id := ""
	var shown := false
	var library := FakeSceneLibrary.new()
	var place := Transform3D.IDENTITY
	var dim := 1.0
	func movable() -> bool: return shown
	func space() -> Variant: return place if shown else null
	func dimmed() -> float: return dim

class FakeApp extends Node:
	var temporary_passthrough := false
	var settings := ConfigFile.new()
	var settings_path := ""
	var background := FakeBackground.new()
	var grand_cinema_environment: Variant = null
	var scenery: Variant = null
	var scene_import: Variant = null
	var xr_origin := Node3D.new()
	var xr_camera := Node3D.new()
	var display: Variant = null
	var low_end_gpu := false
	var left_controller: Variant = null
	var right_controller: Variant = null

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks.append({"label": label, "passed": ok})
	if not ok: failures.append(label)

func _model(path: String, size: Vector3 = Vector3(2, 1, 1)) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = StandardMaterial3D.new()
	var box := MeshInstance3D.new()
	box.mesh = mesh
	var scene := Node3D.new()
	scene.add_child(box)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	_check(document.append_from_scene(scene, state) == OK and document.write_to_filesystem(state, path) == OK, "Fixture %s exports" % path.get_file())
	scene.free()

func _wipe(folder: String) -> void:
	if not DirAccess.dir_exists_absolute(folder): return
	for name in DirAccess.get_directories_at(folder): _wipe(folder.path_join(name))
	for name in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(name))
	DirAccess.remove_absolute(folder)

func _settle(decor: Node) -> void:
	for frame in 400:
		await process_frame
		if not decor.library.busy and decor._adds.is_empty() and decor._queue.is_empty() and not decor.props.busy and frame > 3: return

func _near(a: Vector3, b: Vector3, slack: float = 0.002) -> bool:
	return a.distance_to(b) <= slack

func _run() -> void:
	_wipe(output)
	DirAccess.make_dir_recursive_absolute(output)
	var statue := output.path_join("statue.glb")
	var poster := output.path_join("poster.png")
	_model(statue)
	var drawn := Image.create(80, 40, false, Image.FORMAT_RGB8)
	drawn.fill(Color.TEAL)
	drawn.save_png(poster)

	# The library on its own.
	var library: Node = Library.new()
	library.directory = output.path_join("library")
	root.add_child(library)
	var landed := []
	library.added.connect(func(id: String, fresh: bool) -> void: landed.append([id, fresh]))
	_check(Library.kind_of("a.GLB") == "model" and Library.kind_of("b.webp") == "image" and Library.kind_of("c.unity3d").is_empty(), "Models and pictures are things to place; scene bundles are not")
	_check(not library.add("file://" + output.path_join("notes.txt"), "notes.txt") and not library.error.is_empty(), "Another kind of file is turned away (%s)" % library.error)
	_check(library.add("file://" + statue, "statue.glb") and library.busy, "A model starts copying in")
	for frame in 200:
		await process_frame
		if not library.busy: break
	_check(landed.size() == 1 and landed[0][1] and library.items.size() == 1, "and lands in the library")
	var statue_id: String = landed[0][0] if not landed.is_empty() else ""
	_check(FileAccess.file_exists(library.source_path(statue_id)) and library.source_path(statue_id) != statue and str(library.items[statue_id].kind) == "model", "as a private copy")
	library.add("file://" + statue, "again.glb")
	for frame in 200:
		await process_frame
		if not library.busy: break
	_check(landed.size() == 2 and not landed[1][1] and landed[1][0] == statue_id and library.items.size() == 1, "The same file again is the same thing")
	library.add("file://" + poster, "poster.png")
	for frame in 200:
		await process_frame
		if not library.busy: break
	var poster_id: String = landed[2][0] if landed.size() == 3 else ""
	_check(landed.size() == 3 and str(library.items.get(poster_id, {}).get("kind", "")) == "image", "A picture lands too")
	var stand := Transform3D(Basis(Vector3.UP, 0.7).scaled(Vector3.ONE * 2.5), Vector3(1, 2, -3))
	var back := Library.unpack(Library.pack(stand))
	var revision: int = library.card_revision
	_check(_near(back.origin, stand.origin) and is_equal_approx(back.basis.get_scale().x, 2.5) and back.basis.orthonormalized().is_equal_approx(stand.basis.orthonormalized()), "A place survives being written down")
	_check(library.set_placed("dark", [{"item": statue_id, "at": Library.pack(stand)}, {"item": "gone", "at": Library.pack(stand)}]) and library.placed("dark").size() == 1, "Only things in the library can stand in a place")
	_check(library.rename(statue_id, "  Bronze statue \n") and str(library.items[statue_id].title) == "Bronze statue", "A thing can be renamed")
	_check(library.card_revision > revision, "Placing and renaming invalidate the open card list")
	revision = library.card_revision
	var cards: Array = library.rows("dark")
	_check(library.card_revision == revision and cards.size() == 2, "Reading the list leaves its revision alone")
	var guest: Dictionary = library.items[statue_id].duplicate(true)
	guest.title = "Guest statue"
	library.visit(statue_id, guest, statue)
	_check(library.card_revision > revision, "Receiving a guest item invalidates the card list")
	revision = library.card_revision
	library.visit_place("dark", [library.placed("dark")[0], library.placed("dark")[0]])
	_check(library.card_revision > revision, "Receiving a room changes the placement counts")
	for card in library.rows("dark"):
		_check((card.placed == 2 and card.title == guest.title) if card.id == statue_id else card.placed == 0,
			"Multiple copies count on the right card only")
	revision = library.card_revision
	library.end_visit()
	_check(library.card_revision > revision and library.rows("dark") == cards,
		"The local cards and original counts return on leaving a room")
	var reread: Node = Library.new()
	reread.directory = library.directory
	reread.load_catalog()
	_check(reread.items.size() == 2 and reread.placed("dark").size() == 1 and str(reread.items[statue_id].title) == "Bronze statue" and reread.rows("dark")[0].has("placed"), "The catalogue reads back as written")
	reread.free()
	_check(library.remove([poster_id]) and library.items.size() == 1 and not FileAccess.file_exists(library.source_path(poster_id)), "Removing a thing deletes its copy")
	library.set_placed("dark", [])
	library.queue_free()

	# Decorating, with the app stood in for.
	var app := FakeApp.new()
	app.add_child(app.xr_origin)
	app.add_child(app.xr_camera)
	root.add_child(app)
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	var decor: Node = Decor.new()
	decor.library.directory = output.path_join("library")
	decor.props.cache_dir = output.path_join("cache")
	app.add_child(decor)
	decor.setup(app)
	_check(decor.library.items.size() == 1 and not decor.available(), "Nothing can be put anywhere before a place is on show")
	_check(decor.unavailable() == "Decoration is not available in this scene" and decor.snapshot().why == decor.unavailable(), "and the menu is told why")
	_check(not decor.put(statue_id) and not decor.error.is_empty(), "and asking says so")
	decor.present(false, false)
	var simple: Dictionary = decor.snapshot(false)
	var full: Dictionary = decor.snapshot()
	_check(simple.rows.is_empty() and full.rows.size() == 1, "Polling the live totals skips the saved item list")
	full.rows = []
	_check(simple == full, "Polling retains all non-card decoration fields")
	_check(decor.place == "dark" and decor.available() and decor.props.visible, "The dark background is a place")
	_check(decor.put(statue_id) and decor.decorating, "Putting a thing out starts decorating")
	await _settle(decor)
	_check(decor.props.items.size() == 1 and str(decor.props.items[0].id) == statue_id, "It arrives (%s)" % decor.props.error)
	if decor.props.items.is_empty(): return _finish()
	await process_frame
	await process_frame
	_check(decor.library.placed("dark").size() == 1, "and where it stands is written down")
	var node: Node3D = decor.props.items[0].node
	node.position = Vector3(0.5, 1.0, -2.0)
	decor.props.arranged.emit()
	await process_frame
	await process_frame
	_check(_near(Library.unpack(decor.library.placed("dark")[0].at).origin, Vector3(0.5, 1.0, -2.0)), "Moving it writes its new place")
	_check(decor.snapshot().out == 1 and int(decor.snapshot().rows[0].placed) == 1 and decor.snapshot().selected == "Bronze statue", "The menu sees one thing out, and which was held last")
	_check(decor.caption().size() == 3, "How to use the hands shows while decorating has just begun")
	var lines: Array = decor.caption()
	_check(decor.switch_sticks() and decor.props.stick_mode == "shape" and decor.caption()[1] != lines[1] and decor.snapshot().stick_mode == "shape", "A changes what the stick does, and the how-to says the new job")
	_check(decor.switch_sticks() and decor.props.stick_mode == "move", "and back")
	_check(decor.back() and not decor.decorating and not decor.back(), "B steps out of decorating, once")

	# Each place keeps its own arrangement.
	app.background.choice = "belfast"
	decor.present(false, false)
	_check(decor.place == "panorama:belfast" and decor.props.items.is_empty(), "A panorama is another place, empty until decorated")
	decor.present(true, false)
	_check(decor.place.is_empty() and not decor.props.visible and not decor.available(), "An immersive film hides the place")
	app.background.choice = "dark"
	decor.present(false, false)
	await _settle(decor)
	_check(decor.props.items.size() == 1 and _near((decor.props.items[0].node as Node3D).position, Vector3(0.5, 1.0, -2.0)), "Back on the dark background, the thing stands where it was left")
	var kept: Node = decor.props.items[0].node
	decor.set_decorating(true)
	decor.present(true, false)
	_check(not decor.decorating, "Out of sight, the hands are not decorating")
	decor.present(false, false)
	_check(decor.decorating and decor.caption().is_empty(), "Back in sight, decorating goes on without the how-to again")
	decor.set_decorating(false)
	_check(decor.props.items.size() == 1 and decor.props.items[0].node == kept and decor.props.visible, "Hidden for a moment, nothing is read again")
	# A film may hide the previous layout until after the new venue is loaded.
	decor.present(true, false)
	for venue in ["galaxy_concert", "aegean_terrace", "private_beach", "magic_cottage", "christmas_cabin", "cinema"]:
		app.background.choice = venue
		decor.present(false, false)
		_check(decor.place.is_empty() and decor.props.items.is_empty() and not decor.available(), venue + " releases the hidden layout")
		_check(not decor.can_place_after_viewer() and decor.unavailable().contains("Built-in") and not decor.put(statue_id)
			and decor.error == decor.unavailable(), venue + " rejects both decoration entry points")
	app.grand_cinema_environment = {"active":true, "hall_id":"vhs_cinema"}
	_check(decor._key(false) == "vhs_cinema" and decor.can_place_after_viewer(), "The small VHS room still accepts props")
	app.grand_cinema_environment = null
	decor.present(true, false)
	_check(not decor.unavailable().contains("Built-in"), "Behind a film that fills the view, the reason is not the scene")
	decor.present(false, true)
	_check(decor.place == "passthrough", "Passthrough is a place whatever the background")

	# An imported scene: its things move with it.
	var scenes := FakeScenes.new()
	scenes.library.directory = output.path_join("scenes")
	scenes.library.entries = {"abc": {}}
	scenes.active_id = "abc"
	scenes.shown = true
	scenes.place = Transform3D(Basis(Vector3.UP, 0.5), Vector3(10, 0, 5))
	app.scene_import = scenes
	app.background.choice = "dark"
	decor.present(false, false)
	_check(decor.place == "scene:abc", "A scene the viewer imported is a place of its own")
	decor.put(statue_id)
	await _settle(decor)
	await process_frame
	await process_frame
	_check(decor.props.items.size() == 1 and decor.props.global_transform.is_equal_approx(scenes.place), "Its things live in the scene's own space")
	if decor.props.items.is_empty(): return _finish()
	var local: Vector3 = (decor.props.items[0].node as Node3D).position
	var world: Vector3 = (decor.props.items[0].node as Node3D).global_position
	scenes.place = Transform3D(Basis(Vector3.UP, 0.5), Vector3(12, 0, 5))
	scenes.dim = 0.25
	await process_frame
	await process_frame
	_check(_near((decor.props.items[0].node as Node3D).global_position, world + Vector3(2, 0, 0)) and _near((decor.props.items[0].node as Node3D).position, local), "When the viewer walks, they stay put in the scene")
	_check(is_equal_approx(decor.props._dim, 0.25), "and dim with it for a film")
	scenes.shown = false
	scenes.pending_id = "abc"
	decor.present(false, false)
	_check(decor.place.is_empty(), "A scene on its way in is not the dark background")
	scenes.pending_id = ""
	scenes.shown = true
	decor.present(false, false)
	await _settle(decor)
	_check(decor.props.items.size() == 1, "The scene's arrangement comes back with it")

	# Putting away, opening as a scene, removing.
	decor.take_back("selected")
	_check(decor.props.items.size() == 1, "With nothing held since, there is no 'this one' to put away")
	decor.take_back("all")
	_check(decor.props.items.is_empty() and decor.library.placed("scene:abc").is_empty(), "Everything in a place can be put away at once")
	_check(decor.enter(statue_id), "A model can be opened as a scene")
	for frame in 200:
		await process_frame
		if not decor._entering: break
	_check(scenes.library.adopted.size() == 1 and scenes.library.adopted[0][3] and str(scenes.library.adopted[0][1]) == "Bronze statue.glb" and FileAccess.file_exists(decor.library.source_path(statue_id)), "The scene library gets its own copy; the thing stays")
	decor.library.set_placed("scene:abc", [{"item": statue_id, "at": Library.pack(stand)}])
	decor.forget_scenes(["abc"])
	_check(decor.library.placed("scene:abc").is_empty(), "A scene removed from the library takes its arrangement with it")
	scenes.shown = false
	scenes.active_id = ""
	scenes.library.entries = {}
	decor.present(false, false)
	await _settle(decor)
	_check(decor.place == "dark" and decor.props.items.size() == 1, "The dark background still has its own")
	# A model this headset cannot show: said where it is seen, with the numbers, and not left as a line at the foot.
	var tight: Dictionary = (Props.LIMITS["high"] as Dictionary).duplicate()
	tight.triangles = 4
	decor.props.limit_override = tight
	_check(decor.put(statue_id), "A thing already kept can be asked for again")
	await _settle(decor)
	var said: Dictionary = decor.snapshot().notice
	_check(decor.props.items.size() == 1 and str(said.get("title", "")) == "Bronze statue" and (said.get("args", []) as Array).size() == 2 and int(said.args[0]) > 4 and int(said.args[1]) == 4,
		"Too detailed for this headset, it says how many triangles it has and how many are allowed (%s)" % said)
	_check(not said.removed and decor.library.items.has(statue_id) and str(decor.snapshot().error).is_empty(), "One already kept stays kept, and no error is left standing")
	decor.seen_notice()
	_check(decor.snapshot().notice.is_empty(), "Once read, the notice is gone")
	var heavy := output.path_join("heavy.glb")
	_model(heavy, Vector3(1.5, 2, 1))
	decor.add_files([{"uri": "file://" + heavy, "title": "heavy.glb"}])
	await _settle(decor)
	said = decor.snapshot().notice
	_check(decor.library.items.size() == 1 and said.get("removed", false) and str(said.get("title", "")) == "heavy" and decor.props.items.size() == 1, "A new file that cannot be shown here is not kept (%s)" % said)
	decor.seen_notice()
	decor.props.limit_override = {}
	decor.remove([statue_id])
	await process_frame
	await process_frame
	_check(decor.props.items.is_empty() and decor.library.items.is_empty() and decor.library.placed("dark").is_empty(), "Removing a thing from the library takes every copy away")
	await _gaussians(decor, app)
	_finish()

func _write_splat(path: String, amount: int = 128) -> void:
	var bytes := PackedByteArray()
	bytes.resize(amount * 32)
	for i in amount:
		var at := i * 32
		bytes.encode_float(at, float(i % 16) * 0.02 - 0.16)
		bytes.encode_float(at + 4, floorf(float(i) / 16.0) * 0.02 - 0.08)
		bytes.encode_float(at + 8, 2.0)
		for axis in 3:
			bytes.encode_float(at + 12 + 4 * axis, 0.015)
			bytes[at + 24 + axis] = 255 if axis == 0 else 80
			bytes[at + 29 + axis] = 128
		bytes[at + 27] = 255
		bytes[at + 28] = 255
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()

func _gaussians(decor: Node, app: FakeApp) -> void:
	var library: Node = decor.library
	var props: Node = decor.props
	var source := output.path_join("scan.splat")
	_write_splat(source)
	_check(Library.GAUSSIANS.all(func(ext: String) -> bool: return Library.viewable("scan." + ext)), "Every Gaussian viewer format is offered")
	decor.present(true, false)
	_check(decor.can_place_after_viewer(), "Closing a viewer reveals a place to decorate")
	app.background.choice = "cinema"
	_check(not decor.can_place_after_viewer(), "Built-in backgrounds remain unavailable")
	app.temporary_passthrough = true
	_check(decor.can_place_after_viewer(), "Temporary passthrough overrides the global scenery")
	app.temporary_passthrough = false
	app.background.choice = "dark"
	decor.present(false, false)
	_check(library.adopt_gaussian(source, "external").is_empty() and FileAccess.file_exists(source), "Adoption cannot move a file outside private sources")
	var copy: String = library.directory.path_join("sources").path_join("generated.splat")
	DirAccess.copy_absolute(source, copy)
	var id: String = library.adopt_gaussian(copy, "scan", false)
	_check(not id.is_empty() and not FileAccess.file_exists(copy) and library.rows().is_empty() and decor._queue.is_empty(), "A generated model is adopted without opening or placing it")
	if id.is_empty(): return
	var owned: String = library.source_path(id)
	if preload("res://scripts/scene_import/scene_import_library.gd").GAUSSIAN_SCENES:
		_check(decor.enter(id), "An unkept Gaussian model can also open as a scene")
		for frame in 200:
			await process_frame
			if not decor._entering: break
		var entered: Array = app.scene_import.library.adopted.back()
		_check(entered[1] == "scan.splat" and entered[3] and entered[4] == FileAccess.get_sha256(owned), "Scene handoff copies the Gaussian and identifies its contents")
	else:
		var before: int = app.scene_import.library.adopted.size()
		_check(not decor.enter(id) and not decor._entering and app.scene_import.library.adopted.size() == before,
			"Refuse a direct scene command even for a private Gaussian source")
	DirAccess.copy_absolute(source, copy)
	_check(library.adopt_gaussian(copy, "duplicate.splat") == id and not FileAccess.file_exists(copy) and library.rows().size() == 1, "Duplicate generated bytes promote the viewed file to My items")
	_check(library.adopt_gaussian(owned, "repeat") == id and FileAccess.file_exists(owned), "Adopting an already registered path preserves it")
	var capacity := Library.new()
	capacity.directory = output.path_join("full")
	var full := capacity.directory.path_join("sources")
	DirAccess.make_dir_recursive_absolute(full)
	var candidate := full.path_join("new.splat")
	_write_splat(candidate)
	for i in Library.MAX_ITEMS: capacity.items[str(i)] = {"file": str(i) + ".splat"}
	_check(capacity.adopt_gaussian(candidate, "new").is_empty() and capacity.error == "My items is full" and not FileAccess.file_exists(candidate), "Generated sources respect library capacity and clean up failed copies")
	capacity.free()
	var limits: Dictionary = Props.LIMITS.low.duplicate()
	limits.splats = 48
	limits.total_splats = 96
	props.limit_override = limits
	decor.add_files([{"uri": "file://" + source, "title": "scan.splat"}])
	await _settle(decor)
	_check(props.items.size() == 1 and props.items[0].kind == "gaussian" and props.splats() == 48 and props.items[0].sampled, "The normal picker places a sampled Gaussian (%s)" % decor.notice)
	if props.items.is_empty(): return
	var first: Dictionary = props.items[0]
	_check(first.splats == 128 and library.items[id].splats == 128 and props.triangles() == 0 and is_equal_approx(props.size_of(first), 0.4), "The card retains the source count and arrives hand-sized")
	if DisplayServer.get_name() != "headless":
		for frame in 100:
			if FileAccess.file_exists(library.thumbnail_path(id)): break
			await process_frame
		var thumb: Texture2D = decor.thumbnail(id)
		_check(thumb != null and thumb.get_image().get_pixel(192, 108).r > 0.3, "The first sort produces a visible thumbnail")
		if thumb: thumb.get_image().save_png(output.path_join("gaussian.png"))
	props.set_dim(0.4)
	_check(is_equal_approx(first.gaussian._brightness, 0.4), "The Gaussian dims with the scene")
	props.set_dim(1.0)
	var grip := [(first.node as Node3D).global_transform]
	props.pose_source = func(_hand: String) -> Transform3D: return grip[0]
	_check(props.press("right_hand"), "The hand takes the Gaussian holder")
	grip[0].origin += Vector3(0.3, 0, -0.2)
	props.follow()
	props.resize(first, 0.8)
	props.drop_all()
	props.pose_source = Callable()
	var local: Transform3D = first.node.transform
	_check(_near(local.origin, grip[0].origin) and is_equal_approx(props.size_of(first), 0.8), "Moving and resizing affect the actual Gaussian")
	decor.put(id)
	await _settle(decor)
	_check(props.items.size() == 2 and props.splats() == 96 and decor.snapshot().models == 2 and decor.drawn().splats == 96, "Each clone has its own placement and counts toward the aggregate budget")
	decor.put(id)
	await _settle(decor)
	_check(props.items.size() == 2 and decor.notice.get("text") == Props.GAUSSIAN_FULL and library.items.has(id), "Exceeding the total budget refuses only that placement")
	decor.seen_notice()
	decor.take_back("selected")
	await _settle(decor)
	_check(props.items.size() == 1 and library.placed("dark").size() == 1, "Putting one copy away leaves the other in place")
	decor.reload()
	library.load_catalog()
	decor.present(false, false)
	await _settle(decor)
	_check(props.items.size() == 1 and (props.items[0].node as Node3D).transform.is_equal_approx(local) and library.items[id].splats == 128, "Restoration preserves pose, scale and source point count")
	limits.total_splats = 75
	decor.put(id)
	await _settle(decor)
	_check(props.items.size() == 1 and decor.notice.get("text") == Props.GAUSSIAN_FULL and library.placed("dark").size() == 1, "A partly available slot cannot change the copy's sampled pivot")
	decor.seen_notice()
	limits.total_splats = 96
	decor.put(id)
	decor._read_next()
	decor.take_back("all")
	await _settle(decor)
	_check(props.items.is_empty() and props._gaussian_thread == null and library.placed("dark").is_empty(), "Clearing during decode joins the worker and discards its result")
	decor.put(id)
	decor._read_next()
	decor.remove([id])
	await _settle(decor)
	_check(props.items.is_empty() and props._gaussian_thread == null and not library.items.has(id) and FileAccess.file_exists(source), "Deleting a model mid-load cannot resurrect it or delete the original")
	var bad := output.path_join("damaged.splat")
	var file := FileAccess.open(bad, FileAccess.WRITE)
	file.store_8(1)
	file.close()
	decor.add_files([{"uri": "file://" + bad, "title": "damaged.splat"}])
	await _settle(decor)
	_check(decor.notice.get("removed", false) and library.items.is_empty() and not props.busy, "Unusable splats do not leave broken cards or an occupied decoder")

	# One colour byte differs outside the first, middle and last MiB.
	var records := FileAccess.get_file_as_bytes(source)
	while records.size() < 4 * 1024 * 1024: records.append_array(records.duplicate())
	var ids := []
	for red in [255, 42]:
		records[1024 * 1024 + 24] = red
		var stream := FileAccess.open(copy, FileAccess.WRITE)
		stream.store_buffer(records)
		stream.close()
		ids.append(library.adopt_gaussian(copy, "scan"))
	_check(not ids.has("") and ids[0] != ids[1] and library.items.size() == 2, "Same name and byte count do not merge different scans")

func _finish() -> void:
	for failure in failures: push_error(failure)
	print("Scene decor: %d checks, %d failures" % [checks.size(), failures.size()])
	quit(0 if failures.is_empty() else 1)
