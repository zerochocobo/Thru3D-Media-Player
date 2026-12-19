extends SceneTree
## ray_menu.gd _nearest_hit() rules most buttons out by the circle around them. It must pick exactly
## what testing every button would, for turned, scaled, overlapping and disabled ones too.
const Menu := preload("res://scripts/ray_menu.gd")
const BUTTONS := 24
const RAYS := 4000
var failures: Array[String] = []

func _initialize() -> void: _run.call_deferred()

## Every button, no early exit.
func full(menu: Node3D, origin: Vector3, direction: Vector3) -> Dictionary:
	var best := {}
	for button in menu._buttons:
		if not button.enabled or not button.node.is_visible_in_tree(): continue
		var inverse: Transform3D = button.node.global_transform.affine_inverse()
		var start: Vector3 = inverse * origin
		var delta: Vector3 = inverse.basis * direction.normalized()
		if delta.z >= -0.00001 or start.z <= 0.0: continue
		var local := start + delta * (-start.z / delta.z)
		var half: Vector2 = button.rect.size * 0.5
		var radius := minf(float(button.get("radius", 0.012)), minf(half.x, half.y))
		var corner := Vector2(absf(local.x), absf(local.y)) - (half - Vector2.ONE * radius)
		if corner.x > radius or corner.y > radius or corner.max(Vector2.ZERO).length() > radius: continue
		var distance := origin.distance_to(button.node.global_transform * Vector3(local.x, local.y, 0))
		if distance > menu.ray_max_distance or (not best.is_empty() and distance >= float(best.distance)): continue
		best = {"target": button.target, "distance": distance}
	return best

func _run() -> void:
	seed(20261219)
	var menu: Node3D = Menu.new(); root.add_child(menu)
	menu.position = Vector3(0.1, 1.5, -1.4); menu.rotation = Vector3(0.2, -0.4, 0.1); menu.scale = Vector3.ONE * 1.3
	for index in BUTTONS:
		menu._button(index + 1, "", Vector2(randf_range(-0.7, 0.7), randf_range(-0.4, 0.4)), Vector2(randf_range(0.04, 0.5), randf_range(0.04, 0.12)), index % 7 != 3)
		var node: Node3D = menu._buttons.back().node
		node.rotation = Vector3(randf_range(-0.6, 0.6), randf_range(-0.6, 0.6), randf_range(-PI, PI))
		node.scale = Vector3(randf_range(0.6, 1.6), randf_range(0.6, 1.6), 1.0)
		node.position.z = randf_range(0.0, 0.05)
		if index % 11 == 5: node.visible = false
	menu.visible = true
	await process_frame
	var hits := 0
	for index in RAYS:
		var origin := Vector3(randf_range(-0.5, 0.5), randf_range(1.0, 1.8), randf_range(-0.3, 0.3))
		var direction := (menu.to_global(Vector3(randf_range(-0.9, 0.9), randf_range(-0.6, 0.6), 0)) - origin) * randf_range(0.2, 3.0)
		var expected := full(menu, origin, direction)
		var actual: Dictionary = menu._nearest_hit(origin, direction, menu._buttons)
		hits += int(not expected.is_empty())
		if int(expected.get("target", -1)) != int(actual.get("target", -1)) or absf(float(expected.get("distance", 0.0)) - float(actual.get("distance", 0.0))) > 0.00001:
			failures.append("Ray %d: expected %s, got %s" % [index, expected, actual])
	if hits < RAYS / 10 or hits > RAYS * 9 / 10: failures.append("The rays must both hit and miss: %d of %d hit" % [hits, RAYS])
	menu.free()
	for failure in failures.slice(0, 10): printerr("FAIL: " + failure)
	print("Menu ray reject: %d rays, %d hits, %d failures" % [RAYS, hits, failures.size()])
	quit(0 if failures.is_empty() else 1)
