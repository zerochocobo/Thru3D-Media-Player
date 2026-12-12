extends RefCounted
## Kept objects use room coordinates. A pickup leaves the saved position intact until set down.
const LIMIT := 12
const RADIUS := .14
const FLOOR := Rect2(-1.6, -3.65, 4.18, 4.26)
const RUG := Rect2(-1.63, -3.48, 3.26, 3.94)
const SECTION := "christmas_cabin"
const CATALOG := "res://environments/christmas_cabin/gifts.scn"
const SEAT := Vector3(0, 1.15, 1.82)
var room: Node3D
var catalog := {}
var stockings: Array[Node3D] = []
var shelves: Array[Node3D] = []
var config: ConfigFile
var config_path := ""
var items: Array = []
var deck: Array = []
var last_id := ""
var carrying_hand := ""
var held: MeshInstance3D
var held_id := ""
var held_index := -1
var reveal_started := -1
var stocking_mouth := Vector3.ZERO
var shadows: MultiMeshInstance3D
var _first_model: MeshInstance3D
var _ring_mesh: TorusMesh
var hints := {}
var hovered := {}

func setup(host: Node3D, models: PackedScene, settings: ConfigFile, path: String) -> void:
	room = host
	config = settings
	config_path = path
	var source := models.instantiate()
	for child in source.get_children():
		if child is MeshInstance3D and child.mesh:
			catalog[str(child.name)] = child.mesh
	source.free()
	for node in room.find_children("*", "Node3D", true, false):
		if node.is_in_group("cabin_stocking_targets"):
			stockings.append(node)
		if node.is_in_group("cabin_gift_shelves"):
			shelves.append(node)
	var previous: Variant = config.get_value(SECTION, "gifts", [])
	if previous is Array:
		for entry in previous:
			if items.size() >= LIMIT:
				break
			if not entry is Dictionary or not catalog.has(entry.get("id")):
				continue
			var point: Variant = entry.get("position")
			if not point is Vector3 or not point.is_finite() or not _on_surface(point) or not _clear(point):
				continue
			var node := _model(entry.id)
			_set_down(node, point)
			items.append({"id": entry.id, "position": point, "node": node})
	var saved: Variant = config.get_value(SECTION, "gift_deck", [])
	if saved is Array:
		for id in saved:
			if catalog.has(id) and not deck.has(id):
				deck.append(id)
	last_id = str(config.get_value(SECTION, "last_gift", ""))
	_sync_shadows()

## The catalogue shares one vertex-colour material. Draw one real instance behind
## the warm-up veil, reusing it on the first pickup without touching the draw order.
func prepare_shaders() -> void:
	if catalog.is_empty(): return
	var hint := _hint("right_hand")
	hint.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * RADIUS), SEAT + Vector3(0, -.2, -1.))
	hint.hide()
	if items.is_empty():
		_first_model = _model(catalog.keys()[0])
		_first_model.position = hint.position
		_first_model.hide()
		_sync_shadows(true)

func _model(id: String) -> MeshInstance3D:
	var node := _first_model if _first_model else MeshInstance3D.new()
	_first_model = null
	node.mesh = catalog[id]
	if room.has_method("room_material"):
		node.set_surface_override_material(0, room.room_material(node.mesh.surface_get_material(0)))
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not node.get_parent(): room.add_child(node)
	node.show()
	return node

func _set_down(node: MeshInstance3D, point: Vector3) -> void:
	node.position = point
	node.rotation.y = atan2(SEAT.x - point.x, SEAT.z - point.z)

## A single draw contains the small contact shadows. Only picking up, putting down or
## cancelling rewrites the transforms, so the shelf and rug have no shadow-map pass.
func _sync_shadows(prepare_empty := false) -> void:
	if items.is_empty() and not shadows and not prepare_empty:
		return
	if not shadows:
		var material := ShaderMaterial.new()
		material.shader = load("res://environments/christmas_cabin/gift_shadow.gdshader")
		var disk := PlaneMesh.new()
		disk.size = Vector2.ONE
		disk.material = material
		var instances := MultiMesh.new()
		instances.transform_format = MultiMesh.TRANSFORM_3D
		instances.mesh = disk
		instances.instance_count = LIMIT
		instances.visible_instance_count = 0
		# Warmup temporarily exposes the hidden MultiMesh. Zero transforms draw no fragments.
		if prepare_empty:
			instances.set_instance_transform(0, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * .22), _first_model.position))
		shadows = MultiMeshInstance3D.new()
		shadows.name = "GiftContactShadows"
		shadows.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shadows.multimesh = instances
		room.add_child(shadows)
	var shown := 0
	for i in items.size():
		if i == held_index:
			continue
		var node: MeshInstance3D = items[i].node
		var bounds := node.mesh.get_aabb().size
		var scale := Vector3(clampf(bounds.x * .92, .08, .27), 1, clampf(bounds.z * .92, .08, .27))
		var pose := Transform3D(node.basis.scaled_local(scale), node.position + Vector3.UP * .002)
		shadows.multimesh.set_instance_transform(shown, pose)
		shown += 1
	shadows.multimesh.visible_instance_count = shown
	shadows.visible = shown > 0

func _save() -> void:
	var saved: Array = []
	for entry in items:
		saved.append({"id": entry.id, "position": entry.position})
	config.set_value(SECTION, "gifts", saved)
	config.set_value(SECTION, "gift_deck", deck.duplicate())
	config.set_value(SECTION, "last_gift", last_id)
	if not config_path.is_empty() and config.save(config_path) != OK:
		push_warning("Could not save Christmas cabin gifts")

func _draw_id() -> String:
	if deck.is_empty():
		deck = catalog.keys()
		deck.shuffle()
		if deck.size() > 1 and deck.back() == last_id:
			deck.push_front(deck.pop_back())
	last_id = deck.pop_back()
	return last_id

func _clear(point: Vector3) -> bool:
	for i in items.size():
		if i != held_index and point.distance_squared_to(items[i].position) < 4.0 * RADIUS * RADIUS:
			return false
	return true

func _floor_height(point: Vector3) -> float:
	return .013 if RUG.grow(RADIUS).has_point(Vector2(point.x, point.z)) else .001

func _floor_contains(point: Vector3) -> bool:
	return FLOOR.grow(-RADIUS).has_point(Vector2(point.x, point.z))

func _on_shelf(point: Vector3, shelf: Node3D) -> bool:
	var local := shelf.to_local(room.to_global(point))
	var half: Vector2 = shelf.get_meta("half_size", Vector2.ZERO)
	return absf(local.y) < .004 and absf(local.x) <= half.x - RADIUS and absf(local.z) <= half.y - RADIUS

func _on_surface(point: Vector3) -> bool:
	if _floor_contains(point) and absf(point.y - _floor_height(point)) < .004:
		return true
	for shelf in shelves:
		if _on_shelf(point, shelf):
			return true
	return false

func _sphere(origin: Vector3, direction: Vector3, center: Vector3, radius: float) -> float:
	var offset := center - origin
	var ahead := offset.dot(direction)
	var disc := radius * radius - (offset - direction * ahead).length_squared()
	if disc < 0.0 or ahead <= 0.0:
		return INF
	return maxf(.001, ahead - sqrt(disc))

func _hit(ray: Array) -> Dictionary:
	if ray.size() != 2 or not ray[0] is Vector3 or not ray[1] is Vector3:
		return {}
	var inv := room.global_transform.affine_inverse()
	var origin: Vector3 = inv * ray[0]
	var direction: Vector3 = (inv.basis * Vector3(ray[1])).normalized()
	if not origin.is_finite() or not direction.is_finite() or direction.is_zero_approx():
		return {}
	var hit := {"kind": "air", "point": origin + direction * .65 + Vector3.DOWN * .13, "eye": origin}
	var nearest := INF
	if direction.y < -.001:
		var ground := origin + direction * (-origin.y / direction.y)
		var distance := (_floor_height(ground) - origin.y) / direction.y
		var point := origin + direction * distance
		if distance > 0.0 and _floor_contains(point):
			nearest = distance
			point.y = _floor_height(point)
			hit.merge({"kind": "surface", "point": point}, true)
		for shelf in shelves:
			distance = (room.to_local(shelf.global_position).y - origin.y) / direction.y
			point = origin + direction * distance
			if distance > 0.0 and distance < nearest and _on_shelf(point, shelf):
				nearest = distance
				hit.merge({"kind": "surface", "point": point}, true)
	for target in stockings:
		var center := room.to_local(target.global_position)
		var radius := float(target.get_meta("radius", .23))
		var distance := _sphere(origin, direction, center, radius)
		if distance < nearest:
			nearest = distance
			hit.merge({"kind": "stocking", "point": center, "target": target.get_instance_id(), "radius": radius}, true)
	for i in items.size():
		if i == held_index:
			continue
		var center: Vector3 = items[i].position + Vector3.UP * .12
		var distance := _sphere(origin, direction, center, RADIUS * 1.12)
		if distance < nearest:
			nearest = distance
			hit.merge({"kind": "gift", "point": center, "target": i, "radius": RADIUS}, true)
	if hit.kind != "stocking" and hit.kind != "gift":
		for shelf in shelves:
			var lip := _shelf_lip(origin, direction, shelf)
			if not lip.is_empty() and float(lip.distance) < nearest:
				nearest = lip.distance
				hit.merge(lip, true)
	return hit

## From a low controller the shelf top is almost edge-on. Its front lip also accepts
## the pointer, with the gift resting fully on the board. Aiming at the lip beneath an
## existing gift picks up that gift. A direct hit on a stocking or toy keeps priority.
func _shelf_lip(origin: Vector3, direction: Vector3, shelf: Node3D) -> Dictionary:
	var frame := room.global_transform.affine_inverse() * shelf.global_transform
	var inverse := frame.affine_inverse()
	var eye := inverse * origin
	var aim := inverse.basis * direction
	if aim.z >= -.01:
		return {}
	var half: Vector2 = shelf.get_meta("half_size", Vector2.ZERO)
	var distance := (half.y - eye.z) / aim.z
	var front := eye + aim * distance
	if distance <= 0.0 or absf(front.x) > half.x or front.y < -.20 or front.y > .035:
		return {}
	var x := clampf(front.x, -half.x + RADIUS, half.x - RADIUS)
	var point := frame * Vector3(x, 0, 0)
	if carrying_hand.is_empty() or (held_index < 0 and items.size() >= LIMIT):
		for i in items.size():
			var base: Vector3 = inverse * Vector3(items[i].position)
			if absf(base.y) < .004 and absf(base.z) <= half.y and absf(base.x - front.x) <= RADIUS:
				return {"kind": "gift", "point": Vector3(items[i].position) + Vector3.UP * .12, "target": i, "radius": RADIUS, "distance": distance}
	return {"kind": "surface", "point": point, "distance": distance}

func _hint(hand: String) -> MeshInstance3D:
	if hints.has(hand):
		return hints[hand]
	if not _ring_mesh:
		_ring_mesh = TorusMesh.new()
		_ring_mesh.inner_radius = .92
		_ring_mesh.outer_radius = 1.
		_ring_mesh.rings = 32
		_ring_mesh.ring_segments = 5
		var color := StandardMaterial3D.new()
		color.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		color.albedo_color = Color(1., .79, .35)
		_ring_mesh.material = color
	var node := MeshInstance3D.new()
	node.mesh = _ring_mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(node)
	hints[hand] = node
	return node

func _hide_hint(hand: String) -> void:
	hovered.erase(hand)
	if hints.has(hand):
		hints[hand].hide()

func update_aim(hand: String, ray: Variant) -> bool:
	if not ray is Array or (not carrying_hand.is_empty() and carrying_hand != hand):
		_hide_hint(hand)
		if hand == carrying_hand and held:
			held.hide()
		return false
	var hit := _hit(ray)
	if hit.is_empty():
		_hide_hint(hand)
		return false
	var carrying := carrying_hand == hand
	var trade: bool = carrying and held_index < 0 and items.size() >= LIMIT and hit.kind == "gift"
	var target: bool = hit.kind == "stocking" or (not carrying and hit.kind == "gift") or trade
	var stand: bool = carrying and (held_index >= 0 or items.size() < LIMIT) and hit.kind == "surface" and _clear(hit.point)
	if carrying:
		held.show()
		if stand:
			_set_down(held, hit.point)
		else:
			var direction: Vector3 = (room.global_transform.basis.inverse() * Vector3(ray[1])).normalized()
			_set_down(held, Vector3(hit.eye) + direction * .65 + Vector3.DOWN * .13)
		if reveal_started >= 0:
			var elapsed := (Time.get_ticks_msec() - reveal_started) / 440.0
			if elapsed >= 1.0:
				reveal_started = -1
			else:
				var progress := 1.0 - pow(1.0 - elapsed, 3)
				held.position = stocking_mouth.lerp(held.position, progress) + Vector3.UP * (.20 * sin(PI * progress))
				held.rotation.y -= .28 * (1.0 - progress)
	if not target and not stand:
		_hide_hint(hand)
		return false
	var ring := _hint(hand)
	var point: Vector3 = hit.point
	var radius := RADIUS * 1.10 if stand else float(hit.radius)
	var basis := Basis.IDENTITY
	if stand:
		point.y += .006
	else:
		var toward_eye := point.direction_to(hit.eye)
		point += toward_eye * .10
		basis = Basis.looking_at(toward_eye, Vector3.RIGHT if absf(toward_eye.y) > .99 else Vector3.UP) * Basis(Vector3.RIGHT, PI / 2.)
	ring.transform = Transform3D(basis.scaled(Vector3.ONE * radius), point)
	ring.show()
	var key := str(hit.kind) + str(hit.get("target", ""))
	var entered: bool = target and hovered.get(hand, "") != key
	hovered[hand] = key
	return entered

func press(hand: String, ray: Array) -> bool:
	if not carrying_hand.is_empty() and carrying_hand != hand:
		return false
	var hit := _hit(ray)
	if hit.is_empty():
		return false
	if not carrying_hand.is_empty():
		if hit.kind == "stocking":
			if held_index >= 0:
				items.remove_at(held_index)
			held.queue_free()
		elif held_index < 0 and items.size() >= LIMIT and hit.kind == "gift":
			var old: Dictionary = items[int(hit.target)]
			old.node.queue_free()
			_set_down(held, old.position)
			held.show()
			items[int(hit.target)] = {"id": held_id, "position": old.position, "node": held}
		elif hit.kind == "surface" and (held_index >= 0 or items.size() < LIMIT) and _clear(hit.point):
			_set_down(held, hit.point)
			held.show()
			if held_index >= 0:
				items[held_index].position = hit.point
			else:
				items.append({"id": held_id, "position": hit.point, "node": held})
		else:
			return true
		_finish()
		_save()
		return true
	if hit.kind == "stocking":
		if catalog.is_empty():
			return false
		held_id = _draw_id()
		held = _model(held_id)
		_save()
		stocking_mouth = Vector3(hit.point) + Vector3.UP * float(hit.radius) * .85
		reveal_started = Time.get_ticks_msec()
	elif hit.kind == "gift":
		held_index = int(hit.target)
		held = items[held_index].node
		held_id = items[held_index].id
	else:
		return false
	carrying_hand = hand
	if held_index >= 0:
		_sync_shadows()
	update_aim(hand, ray)
	return true

func _finish() -> void:
	_hide_hint(carrying_hand)
	carrying_hand = ""
	held_id = ""
	held_index = -1
	reveal_started = -1
	held = null
	_sync_shadows()

func cancel() -> void:
	if not held and hovered.is_empty():
		return
	if held:
		if held_index >= 0:
			_set_down(held, items[held_index].position)
			held.show()
		else:
			held.queue_free()
	_finish()
	for hand in hints:
		_hide_hint(hand)
