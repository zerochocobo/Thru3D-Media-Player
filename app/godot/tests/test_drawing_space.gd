extends "res://tests/test_scene_import_library.gd"
## GLB room import, locomotion, GLB writer, loader, and scene layouts.
## The shell supplies tracking poses and forwards motion without any menus.
const Decor := preload("res://scripts/scene_import/scene_decor.gd")
const Space := preload("res://scripts/toolbox/doodle_space.gd")
const Writer := preload("res://scripts/toolbox/doodle_glb.gd")
const BASE := "res://../../build/output/doodle-space"
const HAND := "right_hand"
var work := ProjectSettings.globalize_path(BASE).simplify_path().path_join("%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
var center: Vector3
var points: PackedVector3Array
var placement: Transform3D
var asset: String
var results := []

class Backgrounds extends Scenery:
	var pending := false
	func global_background_pending() -> bool: return pending

## Only the reference nodes for the built-in sets. No artwork or renderer.
class Hall extends Node3D:
	var active := true
	var hall_id := "grand_cinema"
	var _position_applied := false
	func cover_prints(_occupied: Dictionary) -> void: pass
	func print_brightness() -> float: return .5

class Attic extends Node3D:
	var aligned := false
	var style := 1
	var room := Node3D.new()
	func _init() -> void: add_child(room)

class DrawingApp extends App:
	var scene_decor: Decor
	var cinema_environment: Hall
	var grand_cinema_environment: Hall
	var beach_environment: Hall
	var cottage: Attic
	var christmas_cabin: Node3D
	var _cottage_presented := false
	var _cabin_presented := false
	var _cabin_aligned := false
	var room_scene_locked := false
	var left_controller := Vector2.ZERO
	var right_controller := Vector2.ZERO
	func room_scene_allows() -> bool: return not room_scene_locked
	func _cinema_scene_active() -> bool: return cinema_environment != null and cinema_environment.active
	func _move_host() -> Object: return scene_import if scene_import.movable() else null
	func _stick(value: Vector2) -> Vector2: return value
	func _suspend_cinema_move_stick() -> void: pass
	func _process_cinema_move_stick(left: Vector2, right: Vector2, delta: float) -> void:
		scene_import.poll_sticks(left, right, delta)
	func _update_background() -> void:
		super._update_background()
		if scene_decor: scene_decor.present(false, false)

## A vertical quad has no walkable top face, even at the edge.
func _wall(path: String) -> void:
	var scene := Node3D.new()
	var wall := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(6, 4)
	wall.mesh = quad
	scene.add_child(wall)
	wall.owner = scene
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	_check(doc.append_from_scene(scene, state) == OK and doc.write_to_filesystem(state, path) == OK, "Write the wall GLB")
	scene.free()

func _loaded(scene: Controller) -> bool:
	var end := Time.get_ticks_msec() + 10000
	await process_frame
	while scene.library.busy or not scene.pending_id.is_empty():
		if Time.get_ticks_msec() > end: return false
		await process_frame
	return not scene.active_id.is_empty() and not scene.is_gaussian() and scene.movable()

func _walk_ready(scene: Controller) -> bool:
	scene.set_stance("walk")
	var end := Time.get_ticks_msec() + 10000
	while not scene.motion.prepared:
		if Time.get_ticks_msec() > end: return false
		await process_frame
	return scene.stance() == "walk"

func _boot() -> DrawingApp:
	var app := DrawingApp.new()
	app.scenery.free()
	app.scenery = Backgrounds.new()
	app.scenery.host = app
	app.add_child(app.scenery)
	var store := work.path_join("scene")
	app.settings_path = store.path_join("settings.cfg")
	if app.settings.load(app.settings_path) != OK:
		app.settings.set_value(Controller.SECTION, Controller.BODY_HEIGHT_KEY, 180.0)
	app.background.choice = "dark"
	root.add_child(app)
	app.xr_origin.position = Vector3(4, .2, -1)
	app.xr_camera.transform = Transform3D(Basis(Vector3.UP, .83), Vector3(.2, 1.33, -.7))
	var controller := Controller.new()
	controller.library.directory = store
	app.scene_import = controller
	app.add_child(controller)
	controller.setup(app)
	var decor := Decor.new()
	decor.library.directory = work.path_join("items")
	decor.props.cache_dir = work.path_join("cache")
	app.scene_decor = decor
	app.add_child(decor)
	decor.setup(app)
	decor.placement_finished.connect(func(id, success, message): results.append([id, success, message]))
	decor.present(false, false)
	return app

func _wait_decor(d: Decor) -> bool:
	var end := Time.get_ticks_msec() + 10000
	while d.props.busy or not d._queue.is_empty():
		if Time.get_ticks_msec() > end: return false
		await process_frame
	await process_frame
	return d.props.items.size() == 1 and d.props.items[0].id == asset

func _verify(canvas: Space, stage: String) -> void:
	await process_frame
	await process_frame
	var app := canvas.app as DrawingApp
	var scene := app.scene_import as Controller
	var d := app.scene_decor
	var item: Node3D = d.props.items[0].node
	var relative := scene._root.global_transform.affine_inverse() * item.global_transform
	_check(canvas.sync() == d.place and canvas.can_place(), stage + " shares the drawing space")
	_check(relative.origin.distance_to(placement.origin) < .0001 and relative.basis.is_equal_approx(placement.basis),
		stage + " keeps the saved local transform")
	_check(canvas.world().translated_local(center).is_equal_approx(item.global_transform), stage + " aligns preview and GLB")
	var meshes := item.find_children("*", "MeshInstance3D", true, false)
	var found := 0
	for part: MeshInstance3D in meshes:
		var vertices: PackedVector3Array = part.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		# This straight neon stroke has a vertex at the centre of each end cap.
		for point in points:
			for vertex in vertices:
				if (canvas.world() * point).distance_to(part.to_global(vertex)) < .0001:
					found += 1
					break
	_check(found == 2, stage + " keeps both loaded cap centres within 0.1 mm of the painted endpoints")
	var effects: Array = d.props.items[0].get("drawing_effects", [])
	_check(not effects.is_empty() and effects[0] is ShaderMaterial and effects[0].next_pass is ShaderMaterial,
		stage + " restores moving neon and its glow after placement or cache reload")
	if not effects.is_empty():
		d.props.set_dim(.35)
		_check(is_equal_approx(effects[0].get_shader_parameter("level"), .35) and is_equal_approx(effects[0].next_pass.get_shader_parameter("level"), .35), stage + " dims both neon passes")
		d.props.set_dim(1.)
	var location := d.locate_drawing(item.get_instance_id())
	var distance := item.global_position.distance_to(app.xr_camera.global_position) / XRServer.world_scale
	_check(absf(location.distance - distance) < .0001, stage + " reports the current eye distance")

func _paint(app: DrawingApp, canvas: Space) -> Transform3D:
	var head := app.xr_camera.global_transform
	var tip := head * Vector3(.1, -.05, -.65)
	canvas.start(head, tip)
	_check(canvas.world().origin.is_equal_approx(tip), "First sample stays at the brush tip")
	var end := head * Vector3(.3, .12, -.72)
	points = PackedVector3Array([Vector3.ZERO, canvas.world().affine_inverse() * end])
	var data := {"version":1, "strokes":[{"id":1, "brush":"neon", "color":Color.SKY_BLUE, "diameter":.012, "points":points}]}
	var shelf := app.scene_decor.library
	var path := shelf._sources().path_join("drawing-test.glb")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var result := Writer.write(data, path, false)
	_check(result.has("center") and result.center.length() > .1, "GLB writer returns a nonzero centre")
	center = result.center
	asset = shelf.adopt_generated_glb(path, "Flight")
	_check(not asset.is_empty(), "Keep the generated model")
	placement = canvas.local.translated_local(center)
	var world := canvas.world().translated_local(center)
	_check((world * (points[0] - center)).is_equal_approx(tip) and (world * (points[1] - center)).is_equal_approx(end),
		"Recentering the model keeps both stroke endpoints")
	return world

func _adjust(app: DrawingApp, canvas: Space) -> void:
	var head := app.xr_camera.global_transform
	canvas.bring(head, center)
	var position := canvas.world() * center
	_check(position.is_equal_approx(head.origin - head.basis.z * (.6 * XRServer.world_scale)), "Bring to eye level")
	canvas.resize(center, 2)
	_check((canvas.world() * center).is_equal_approx(position) and is_equal_approx(canvas.world().basis.get_scale().x, 2 * XRServer.world_scale),
		"Resize around the artwork centre in metres")
	canvas.grip(head)
	var shift := Vector3(.2, .4, -.1)
	canvas.drag(head.translated(shift))
	_check((canvas.world() * center).is_equal_approx(position + shift), "Drag works in a turned and scaled scene")
	app.left_controller = Vector2.RIGHT
	_check(not canvas.sticks("", head, center, .03), "A held stick must return to neutral")
	app.left_controller = Vector2.ZERO
	canvas.sticks("", head, center, .03)
	app.left_controller = Vector2(0, 1)
	_check(canvas.sticks("", head, center, .03) and (canvas.world() * center).is_equal_approx(position + shift - head.basis.z * (.03 * XRServer.world_scale)),
		"Depth adjustment follows the eye axis")
	app.left_controller = Vector2.ZERO

func _fly_only(app: DrawingApp, canvas: Space) -> void:
	var scene := app.scene_import as Controller
	var d := app.scene_decor
	var previous := canvas.key
	scene.deactivate()
	var path := work.path_join("wall.glb")
	_wall(path)
	scene.add(path, path.get_file(), FileAccess.get_size(path))
	if not await _loaded(scene) or not await _walk_ready(scene):
		_check(false, "Open the GLB without a floor and prepare its triangles")
		return
	# Mesh scenes offer walking even without a floor. Check the actual hit
	# and release before choosing flight, rather than relying on a scan flag.
	var at := scene._root.to_global(Vector3(0, 0, 1))
	var forward := -scene._root.global_basis.z.normalized()
	var before := scene._root.global_transform
	_check(scene.motion.ray_hit(at, forward).get("kind") == "blocked", "The imported wall blocks a landing")
	_check(scene.motion.ray_hit(at, Vector3.DOWN).get("kind") == "miss" and scene.pointer_press(HAND, at, Vector3.DOWN)
		and scene.pointer_release(HAND, at, Vector3.DOWN, true) and not scene.motion.landed and scene._root.global_transform == before,
		"A wall-only GLB has no ground to land on")
	scene.set_stance("fly")
	_check(scene.stance() == "fly", "Choose flight in a wall-only scene")
	_check(canvas.sync() != previous and not canvas.ready and not d.put_at(previous, asset, placement),
		"A different imported scene cannot receive the old placement")
	canvas.reset()
	_check(scene.set_size(.5) and canvas.sync() == d.place and canvas.can_place(), "Start afresh in a scaled room")
	var world := _paint(app, canvas)
	_check(is_equal_approx(world.basis.get_scale().x, XRServer.world_scale), "Fresh drawing uses metres even in a half-size room")
	_check(d.put_at(canvas.key, asset, placement), "Place a drawing with no ground below")
	if not await _wait_decor(d):
		_check(false, "Load a model in a room without ground")
		return
	await _verify(canvas, "No ground")
	_check(canvas.start_motion() and canvas.fly(), "Fly in a room without ground")
	before = scene._root.global_transform
	canvas.move(.1, false)
	canvas.move(.25, true)
	canvas.stop_motion()
	_check(scene._root.global_position.distance_to(before.origin) > .1, "Flight moves through the wall-only room")
	await _verify(canvas, "Flew in a half-size room")
	scene.home()
	await _verify(canvas, "Returned to a flying entry")

func _sets(app: DrawingApp, canvas: Space) -> void:
	var d := app.scene_decor
	app.scene_import.deactivate()
	canvas.reset()
	_check(canvas.sync() == "dark" and canvas.can_place() and not canvas.can_move(), "Fixed dark space")
	app.xr_origin.rotate_y(.2)
	d.present(false, true)
	canvas.reset()
	_check(canvas.sync() == "passthrough" and canvas.frame == app.xr_origin.global_transform and canvas.can_place(), "Passthrough follows the rig")
	app.background.choice = "stars"
	d.present(false, false)
	canvas.reset()
	_check(canvas.sync() == "panorama:stars" and canvas.frame == app.xr_origin.global_transform and canvas.can_place(), "Panorama follows the rig")
	var cinema := Hall.new()
	app.add_child(cinema)
	app.cinema_environment = cinema
	app.grand_cinema_environment = cinema
	app.background.choice = "cinema"
	d.present(false, false)
	canvas.reset()
	_check(canvas.sync().is_empty(), "No sampling before seating")
	cinema._position_applied = true
	cinema.position = Vector3(2, 0, -3)
	_check(canvas.sync() == "hall:" + cinema.hall_id and canvas.ready and not canvas.can_place(), "Draw in a restricted hall")
	canvas.start(app.xr_camera.global_transform, app.xr_camera.to_global(Vector3(.1, 0, -.5)))
	var pose := canvas.world()
	app.xr_origin.translate(Vector3(1, 0, -2))
	canvas.sync()
	_check(canvas.world().is_equal_approx(pose), "Changing seats does not move the drawing")
	cinema.hall_id = "vhs_cinema"
	d.present(false, false)
	_check(canvas.sync() == "vhs_cinema" and not canvas.ready, "Halls have different layouts")
	canvas.reset()
	canvas.sync()
	canvas.start(app.xr_camera.global_transform, app.xr_camera.to_global(Vector3(.1, 0, -.5)))
	_check(canvas.can_place() and d.put_at(canvas.key, asset, canvas.local.translated_local(center)), "The VHS room accepts decorations")
	if await _wait_decor(d):
		app.xr_origin.rotate_y(.4)
		canvas.sync()
		_check((d.props.items[0].node as Node3D).global_transform.is_equal_approx(canvas.world().translated_local(center)),
			"VHS preview and decoration stay together after a seat change")
	else: _check(false, "Load a drawing in the VHS room")
	app.beach_environment = Hall.new()
	app.add_child(app.beach_environment)
	app.beach_environment._position_applied = true
	app.cinema_environment = app.beach_environment
	app.background.choice = "private_beach"
	d.present(false, false)
	canvas.reset()
	_check(canvas.sync() == "private_beach" and canvas.ready and not canvas.can_place() and d.props.items.is_empty(), "Only drawing on the beach")
	app.cinema_environment.active = false
	app._cottage_presented = true
	app.cottage = Attic.new()
	app.add_child(app.cottage)
	app.background.choice = "magic_cottage"
	d.present(false, false)
	canvas.reset()
	_check(canvas.sync().is_empty(), "Wait for the attic to align")
	app.cottage.aligned = true
	_check(canvas.sync() == "attic:1" and canvas.ready and not canvas.can_place(), "Only drawing in the attic")
	pose = canvas.world()
	app.cottage.room.position.y += .9
	canvas.sync()
	_check(canvas.world().is_equal_approx(pose.translated(.9 * Vector3.UP)), "The drawing rises with the attic room")
	app.cottage.style = 2
	_check(canvas.sync() == "attic:2" and not canvas.ready, "The next room style cannot inherit this draft's placement")
	app._cottage_presented = false
	app._cabin_presented = true
	app.christmas_cabin = Node3D.new()
	app.add_child(app.christmas_cabin)
	app.christmas_cabin.position = Vector3(2, 3, 4)
	app.background.choice = "christmas_cabin"
	d.present(false, false)
	canvas.reset()
	_check(canvas.sync().is_empty(), "Wait for the cabin to align")
	app._cabin_aligned = true
	_check(canvas.sync() == "christmas_cabin" and not canvas.can_place() and canvas.frame == app.christmas_cabin.global_transform,
		"Drawing follows the cabin root")

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(work)
	var path := work.path_join("room.glb")
	_glb(path, 20.0)
	var app := _boot()
	var scene := app.scene_import as Controller
	var canvas := Space.new(app)
	var d := app.scene_decor
	scene.add(path, path.get_file(), FileAccess.get_size(path))
	if not await _loaded(scene) or not scene.can_walk():
		push_error("Could not load the walkable GLB")
		quit(1)
		return
	var key := "scene:" + scene.active_id
	_check(canvas.sync() == key and canvas.can_place() and canvas.can_move(), "Imported scene permits drawing and movement")
	scene.set_stance("stand")
	_check(scene.interaction == "watch" and canvas.start_motion(), "Enter movement from a fixed viewpoint")
	canvas.stop_motion()
	_check(scene.interaction == "watch", "Resume the fixed viewpoint")
	scene.set_stance("fly")
	app.xr_camera.rotate_object_local(Vector3.RIGHT, .56)
	var before := scene._root.global_position
	_check(canvas.start_motion() and canvas.fly(), "Draw in free flight")
	canvas.move(.1, false)
	canvas.move(.23, true)
	canvas.stop_motion()
	_check(scene._root.global_position.y < before.y - .05 and scene.stance() == "fly", "Fly up and preserve the previous mode")
	canvas.sync()
	var world := _paint(app, canvas)
	var local := canvas.local
	_check(d.put_at(canvas.key, asset, placement), "Accept the scene-local placement")
	if not await _wait_decor(d):
		push_error("Could not place the drawing")
		quit(1)
		return
	_check(results == [[asset, true, ""]] and d.library.placed(key).size() == 1, "Finish once after saving the layout")
	await _verify(canvas, "Placed in flight")
	_check((d.props.items[0].node as Node3D).global_transform.is_equal_approx(world), "In-place model matches the drawn pose")
	canvas.start_motion()
	canvas.move(.1, false)
	canvas.move(.25, true)
	canvas.stop_motion()
	await _verify(canvas, "Flew on")
	_check((d.props.items[0].node as Node3D).global_position.distance_to(world.origin) > .1, "Flight changes observer-relative pose")
	_check(await _walk_ready(scene), "Walking waits for the room's collision mesh")
	var hand := scene._root.to_global(Vector3(0, 1.2, 0))
	_check(scene.pointer_press(HAND, hand, Vector3.DOWN) and scene.pointer_release(HAND, hand, Vector3.DOWN, true)
		and scene.motion.landed, "Land on a walkable surface")
	await _verify(canvas, "Landed")
	scene.poll_sticks(Vector2.ZERO, Vector2.RIGHT, .1)
	scene.set_stance("sit")
	await _verify(canvas, "Turned and sat")
	_check(scene.set_size(2.0) and scene.set_entry(), "Save the new scene scale and entry")
	await _verify(canvas, "Rescaled")
	_check(is_equal_approx((d.props.items[0].node as Node3D).global_basis.get_scale().x, 2.0), "The model follows the scene scale")
	scene.set_stance("stand")
	scene.home()
	await _verify(canvas, "Home")
	_adjust(app, canvas)
	app.free()
	app = _boot()
	scene = app.scene_import as Controller
	d = app.scene_decor
	if not await _loaded(scene) or not await _wait_decor(d):
		push_error("Missing scene or artwork after restart")
		quit(1)
		return
	canvas = Space.new(app)
	canvas.key = key
	canvas.local = local
	await _verify(canvas, "Reopened")
	_check(scene.posture == "sit" and is_equal_approx(scene.size(), 2.0), "Saved viewpoint and scale restored independently")
	var instance: int = d.props.items[0].node.get_instance_id()
	app.room_scene_locked = true
	_check(not canvas.can_move() and not canvas.can_place() and not d.change_drawing(instance, true), "A room lock prevents edits")
	app.room_scene_locked = false
	(app.scenery as Backgrounds).pending = true
	_check(canvas.sync().is_empty() and not canvas.can_place() and not d.put_at(key, asset, placement), "Pending background blocks placement")
	(app.scenery as Backgrounds).pending = false
	d.present(false, true)
	_check(canvas.sync() == "passthrough" and not canvas.ready and not canvas.can_place(), "Reject a draft from another place")
	_check(d.props.items.is_empty() and d.locate_drawing(instance).is_empty(), "No other-place instance or locator")
	d.present(false, false)
	if await _wait_decor(d):
		await _verify(canvas, "Returned")
		instance = d.props.items[0].node.get_instance_id()
		_check(d.change_drawing(instance, true) and d.library.placed(key).is_empty() and d.library.items.has(asset)
			and FileAccess.file_exists(d.library.source_path(asset)), "Put away without deleting the asset")
	else:
		_check(false, "Did not restore placement")
	await _fly_only(app, canvas)
	await _sets(app, canvas)
	app.free()
	for message in failures: push_error(message)
	print("Drawing space checks: ", checks, ", failures: ", failures.size())
	quit(0 if failures.is_empty() else 1)
