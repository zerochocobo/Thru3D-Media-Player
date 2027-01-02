extends SceneTree
## Real catalogue, prop geometry, shader bindings and room gathering. Only the native
## producer is substituted, so stale replies and bad files can be delivered on demand.
const Fixtures := preload("res://tests/test_scene_decor.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
const Decor := preload("res://scripts/scene_import/scene_decor.gd")
const Room := preload("res://scripts/co_watch/scene_room.gd")
const Frames := preload("res://scripts/environments/vhs_pictures.gd")
var folder := ProjectSettings.globalize_path("res://../../build/decor-pictures/test-%d" % Time.get_ticks_usec())
var checks := 0
var failures: Array[String] = []

class Producer extends RefCounted:
	signal decor_stereo_ready(token: int, payload: String)
	var calls: Array = []
	var cancelled: Array = []
	var removed: Array = []
	func request_decor_stereo(token: int, path: String, id: String, edge: int, strength: float) -> bool:
		calls.append({"token": token, "path": path, "id": id, "edge": edge, "strength": strength})
		return true
	func cancel_decor_stereo(token: int) -> void: cancelled.append(token)
	func forget_decor_stereo(id: String) -> void: removed.append(id)
	func send(request: Dictionary, file: String) -> void:
		decor_stereo_ready.emit(request.token, JSON.stringify({"width": 32, "height": 8, "path": file}))

class Host extends Node:
	var scene_decor: Node
	var background := {"choice": "dark", "yaw": 0.0}
	var settings := ConfigFile.new()

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		printerr("FAIL ", what)
		failures.append(what)

func _initialize() -> void:
	_run.call_deferred()

func settle(decor: Node) -> void:
	for i in 500:
		await process_frame
		if i > 3 and not decor.props.busy and decor._queue.is_empty() and not decor.library.busy and decor._adds.is_empty(): return

func loaded(item: Dictionary) -> void:
	for i in 300:
		await process_frame
		if item.stereo_status != "working": return

func _run() -> void:
	var app := Fixtures.FakeApp.new()
	app.add_child(app.xr_origin)
	app.add_child(app.xr_camera)
	root.add_child(app)
	var decor := Decor.new()
	decor.library.directory = folder.path_join("props")
	app.add_child(decor)
	decor.setup(app)
	var producer := Producer.new()
	decor.set_picture_platform(producer)
	decor.present(false, false)
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("original.png")
	var pair_path := folder.path_join("pair.rgba")
	var source := Image.create(32, 16, false, Image.FORMAT_RGB8)
	source.fill(Color.BLUE)
	source.save_png(path)
	var pair := Image.create(32, 8, false, Image.FORMAT_RGBA8)
	pair.fill(Color.RED)
	pair.fill_rect(Rect2i(16, 0, 16, 8), Color.GREEN)
	var file := FileAccess.open(pair_path, FileAccess.WRITE)
	file.store_buffer(pair.get_data())
	file.close()
	decor.add_files([{"uri": path, "title": "original.png"}])
	await settle(decor)
	check(decor.props.items.size() == 1, "imported an image")
	var item: Dictionary = decor.props.items[0]
	var id: String = item.id
	var pose: Transform3D = item.node.global_transform
	var moved := pose.translated_local(Vector3(0.25, 0, 0))
	var cut := Rect2(0.5, 0, 0.5, 1)
	check(item.stereo_supported and item.picture == Picture.DEFAULT, "old and newly placed pictures start flat and whole")
	check(decor.edit_picture(item, {"crop": cut, "feather": 0.12}, moved, false), "preview")
	check(item.extent == Vector3(0.5, 0.5, 0.02) and item.longest == 0.5 and item.picture_quad.size == Vector2(0.5, 0.5), "size and grip bounds follow crop")
	var before: Dictionary = decor.props.layout(decor.library.pack)[0]
	check(not before.has("picture") and decor.library.unpack(before.at).is_equal_approx(pose), "other saves during a drag keep committed geometry")
	check(item.picture_quad.material.get_shader_parameter("feather").is_equal_approx(Vector2.ONE * 0.12), "feather uses visible short edge")
	decor.let_go()
	check(item.picture == Picture.DEFAULT and item.node.global_transform.is_equal_approx(pose) and item.picture_quad.material == item.surface, "interruption rolls back preview")
	check(decor.edit_picture(item, {"crop": cut, "stereo": true, "feather": 0.12}, moved, true), "commit")
	check(producer.calls.size() == 1 and producer.calls[0].edge == 1280 and is_equal_approx(producer.calls[0].strength, 0.3), "strength follows the selected width")
	producer.send(producer.calls[0], pair_path)
	await loaded(item)
	check(item.stereo_status == "ready" and item.eyes[0].get_width() == 16, "raw side-by-side file split by eye")
	check(item.picture_quad.material.get_shader_parameter("right_image") == item.eyes[1], "second eye is bound separately")
	decor.props.set_dim(0.4)
	check(item.picture_quad.material.get_shader_parameter("tint") == Color(0.4, 0.4, 0.4), "soft picture dims with scenery")
	check(decor.put(id), "another copy")
	await settle(decor)
	var other: Dictionary = decor.props.items[1]
	check(other.picture == Picture.DEFAULT and other.surface.albedo_texture == item.surface.albedo_texture and other.surface != item.surface, "independent placement sharing source pixels")
	var host := Host.new()
	host.scene_decor = decor
	var room := Room.gather(host)
	check(room.paths.is_empty() and room.manifest.decor.rows.is_empty(), "cropped original never sent via a second full placement")
	check(decor.edit_picture(other, {"stereo": true, "strength": 0.3}, pose, true), "second stereo placement")
	check(producer.calls.size() == 1 and other.eyes[0] == item.eyes[0], "same effective strength reuses a pair")
	decor.back()
	check(item.stereo_status == "ready" and item.picture.stereo and not decor.decorating, "persists after leaving edit mode")
	decor.present(true, false)
	decor.present(false, false)
	check(producer.calls.size() == 1 and item.stereo_status == "ready", "temporary hiding retains prepared textures")
	decor.reload()
	decor.library.load_catalog()
	decor.present(false, false)
	await settle(decor)
	item = decor.props.items[0]
	other = decor.props.items[1]
	check(item.picture.crop == cut and is_equal_approx(item.picture.feather, 0.12) and item.node.transform.is_equal_approx(moved), "catalogue restores cropped pose and feather")
	check(other.picture.crop == Picture.FULL and other.picture.stereo and producer.calls.size() == 2, "restored copies queued together")
	decor.present(false, true)
	check(producer.cancelled.has(producer.calls[1].token), "changing places cancels a pending read")
	producer.send(producer.calls[1], pair_path)
	await settle(decor)
	check(decor.props.items.is_empty(), "late response cannot install in another place")
	decor.present(false, false)
	await settle(decor)
	item = decor.props.items[0]
	other = decor.props.items[1]
	producer.send(producer.calls.back(), path)
	await loaded(item)
	check(item.stereo_status == "error" and item.picture.stereo and not item.has("eyes"), "truncated cache falls back to original without losing settings")
	decor.set_decorating(true)
	decor.edit_picture(item, {"stereo": false, "feather": 0.0}, moved, true)
	check(item.surface.uv1_offset.x == 0.5 and item.surface.uv1_scale.x == 0.5, "opaque 2D uses the same crop")
	decor.edit_picture(item, {"crop": Picture.FULL, "feather": 0.1}, pose, true)
	room = Room.gather(host)
	check(room.paths.size() == 1 and room.manifest.decor.rows.size() == 2 and room.manifest.decor.rows[0].picture == {"feather": 0.1}, "restored image shares normally, with feather")
	host.free()
	# Android may serve a cached picture before an earlier model request.
	decor._stereo.setup(producer, true, true)
	decor.edit_picture(item, {"stereo": true, "strength": 0.9}, pose, true)
	var first: Dictionary = producer.calls[-2]
	var second: Dictionary = producer.calls[-1]
	check(first.token != second.token and first.edge == 768 and second.edge == 768, "two distinct jobs offered to queuing provider")
	producer.send(second, pair_path)
	await loaded(other)
	check(other.stereo_status == "ready" and item.stereo_status == "working", "cache hit passes a deferred conversion")
	decor.edit_picture(item, {"strength": 0.5}, pose, true)
	check(producer.cancelled.has(first.token), "superseded strength cancelled")
	producer.send(first, path)
	producer.send(producer.calls.back(), pair_path)
	await loaded(item)
	check(item.stereo_status == "ready" and item.pair_key.ends_with("0.50-0"), "only latest strength installs")
	# The eye that moves (depth_eyes.gd) is everyone's choice: the picture is made again, then goes back with it.
	const DepthEyes := preload("res://scripts/depth_eyes.gd")
	DepthEyes.current = "left"
	decor._sync_pictures()
	check(item.stereo_status == "working", "another eye's pair is asked for")
	for call in producer.calls.slice(-2): producer.send(call, pair_path)
	await loaded(item)
	await loaded(other)
	check(item.stereo_status == "ready" and item.pair_key.ends_with("0.50-1"), "the left eye's pair installs")
	DepthEyes.current = "both"
	decor._sync_pictures()
	for call in producer.calls.slice(-2): producer.send(call, pair_path)
	await loaded(item)
	await loaded(other)
	var centre: Vector3 = Frames.FRAMES.ArtLeft + Frames.MOUNT
	var mounted := Transform3D(Basis.IDENTITY, centre)
	Frames.refit(item, mounted, decor.props.items)
	check(item.node.position.is_equal_approx(centre) and is_equal_approx(item.node.scale.x, 0.56), "VHS picture remains in its mat")
	var transparent := Image.create(32, 16, false, Image.FORMAT_RGBA8)
	transparent.fill(Color(1, 0, 0, 0.5))
	var png := folder.path_join("alpha.png")
	transparent.save_png(png)
	decor.add_files([{"uri": png, "title": "alpha.png"}])
	await settle(decor)
	var alpha: Dictionary = decor.props.items.back()
	check(not alpha.stereo_supported and not decor.edit_picture(alpha, {"stereo": true}, pose, true), "transparent silhouettes cannot lose their alpha to inference")
	check(decor.edit_picture(alpha, {"feather": 0.13, "crop": cut}, moved, true), "transparent source still supports feather and crop")
	var invalid := Picture.config({"strength": NAN, "feather": INF, "stereo": "false", "crop": [1, 2, 3, "x"]})
	check(invalid == Picture.DEFAULT, "invalid saved settings are ignored")
	var bounded := Picture.config({"crop": [4, -1, 0.01, 5], "feather": -5, "strength": 100})
	check(bounded.crop.is_equal_approx(Rect2(0.8, 0, 0.2, 1)) and bounded.feather == 0.0 and bounded.strength == 2.0, "loaded crop and strength cannot go out of bounds")
	check(Picture.config({"strength": 0.0}).strength == 0.1 and Picture.config({"strength": 1.0}).strength == 1.0, "lower bound and saved 100% remain unchanged")
	check(decor._stereo._strength(Picture.config({"crop": cut, "strength": 2.0})) == 1.0, "half-width crop scales disparity once at 200%")
	decor.remove([id])
	check(producer.removed == [id] and FileAccess.file_exists(path), "removal clears generated cache and leaves the picked source alone")
	app.queue_free()
	await process_frame
	print("Scene pictures: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
