extends SceneTree
const Gifts := preload("res://environments/christmas_cabin/gift_play.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)

func ray(room: Node3D, to: Vector3) -> Array:
	var eye := Vector3(0, 1.15, 1.82)
	return [room.to_global(eye), room.global_basis * eye.direction_to(to)]

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var room := Node3D.new()
	root.add_child(room)
	room.transform = Transform3D(Basis(Vector3.UP, .47), Vector3(3, .6, -2))
	var sock := Marker3D.new()
	sock.position = Vector3(1.9, 1.1, -.6)
	sock.add_to_group("cabin_stocking_targets")
	room.add_child(sock)
	var shelf := Marker3D.new()
	shelf.position = Vector3(-2.1, .8, -.48)
	shelf.rotation.y = .7
	shelf.add_to_group("cabin_gift_shelves")
	shelf.set_meta("half_size", Vector2(.545, .19))
	room.add_child(shelf)
	var config := ConfigFile.new()
	var path := "user://cabin_gifts_%d.cfg" % Time.get_ticks_usec()
	var models := load(Gifts.CATALOG) as PackedScene
	check(models != null, "Bundled present models load")
	if not models:
		finish()
		return
	var play := Gifts.new()
	play.setup(room, models, config, path)
	var stock := ray(room, sock.position)
	check(play.catalog.size() >= 8, "Varied present models")
	var paints := {}
	for mesh: Mesh in play.catalog.values():
		for i in mesh.get_surface_count():
			paints[mesh.surface_get_material(i)] = true
	check(paints.size() == 1 and not paints.has(null), "One warm-up model covers the entire gift catalogue")
	check(play.update_aim("r", stock) and not play.update_aim("r", stock), "Hover feedback once on entry")
	check(play.press("r", stock), "Right hand chooses a stocking")
	var first := play.held_id
	check(not play.press("l", stock), "Second hand cannot take the carried present")
	var spot := Vector3(.4, .013, -1.1)
	check(play.press("r", ray(room, spot)) and play.items.size() == 1, "Place on rug")
	if play.items.is_empty():
		finish()
		return
	check(play.shadows.multimesh.visible_instance_count == 1, "One batched contact shadow under the placed gift")
	var original: Vector3 = play.items[0].position
	check(original.distance_to(spot) < .004, "Placement survives room rotation and translation")
	check(play.press("l", ray(room, original + Vector3.UP * .12)), "Either hand can pick a placed gift")
	play.update_aim("l", ray(room, Vector3(-3.7, 0, -2)))
	check(play.shadows.multimesh.visible_instance_count == 0, "Pickup lifts its shadow off the rug")
	play.cancel()
	check(play.items.size() == 1 and play.items[0].node.position == original and play.items[0].node.visible, "Cancel restores original gift position")
	play.press("r", ray(room, original + Vector3.UP * .12))
	var low_eye := shelf.to_global(Vector3(0, -.35, .85))
	var lip := shelf.to_global(Vector3(0, -.10, .19))
	var low_ray := [low_eye, low_eye.direction_to(lip)]
	check(play.press("r", low_ray) and play.items.size() == 1 and play.items[0].position.distance_to(shelf.position) < .002, "Low controller places onto the shelf via its front lip")
	check(play.press("r", low_ray) and play.held_index == 0, "Point below the gift to pick it from the shelf")
	play.cancel()
	check(play.press("r", stock) and play.held_id != first, "Next present differs")
	play.press("r", ray(room, Vector3(3.5, 0, -3)))
	check(play.carrying_hand == "r" and play.items.size() == 1, "Out-of-bounds destination keeps gift in hand")
	play.press("r", stock)
	check(play.carrying_hand.is_empty() and play.items.size() == 1, "Surprise goes back to stocking")
	var disk := ConfigFile.new()
	check(disk.load(path) == OK, "Saved to disk")
	var restored := Gifts.new()
	restored.setup(room, models, disk, "")
	check(restored.items.size() == 1 and restored.items[0].id == first and restored.items[0].position.is_equal_approx(shelf.position), "Restore shelf gift")
	var unique := {}
	restored.deck.clear()
	for i in restored.catalog.size():
		restored.press("r", stock)
		unique[restored.held_id] = true
		restored.press("r", stock)
	check(unique.size() == restored.catalog.size(), "Shuffled bag has no repeated designs")
	restored.press("r", ray(room, shelf.position + Vector3.UP * .12))
	restored.press("r", stock)
	check(restored.items.is_empty(), "Placed gift can be returned")
	for i in restored.LIMIT:
		var place := Vector3(-1.1 + (i % 4) * .68, .013, -2.9 + floori(i / 4.) * .7)
		restored.press("r", stock)
		restored.press("r", ray(room, place))
	check(restored.items.size() == restored.LIMIT, "Twelve toys can be placed")
	if restored.items.size() != restored.LIMIT:
		finish()
		return
	restored.press("r", stock)
	restored.press("r", ray(room, Vector3(1.9, 0, 0)))
	check(restored.items.size() == restored.LIMIT and restored.carrying_hand == "r", "Full room preserves the arrangement")
	var replace_at: Vector3 = restored.items.back().position
	var replace_id := restored.held_id
	restored.press("r", ray(room, replace_at + Vector3.UP * .12))
	check(restored.items.size() == restored.LIMIT and restored.carrying_hand.is_empty() and restored.items.back().id == replace_id, "Explicit exchange at capacity")
	disk.set_value(restored.SECTION, "gifts", [{"id":"unknown", "position":spot}, {"id":first, "position":Vector3(INF, 0, 1)}, {"id":first, "position":Vector3(33, 0, 5)}])
	var repaired := Gifts.new()
	repaired.setup(room, models, disk, "")
	check(repaired.items.is_empty(), "Invalid saved entries ignored")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	room.queue_free()
	await process_frame
	finish()

func finish() -> void:
	for failure in failures:
		push_error(failure)
	print("Cabin gifts: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
