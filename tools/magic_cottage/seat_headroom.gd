extends SceneTree
## Checks that every attic room leaves room for the floating seat (workshop.gd LIFT_MAX): nothing
## of the room over or about the raised head, and nothing in the way of the crystal balls, which
## rise beside the sitter's hand on longer stems.
##   godot_console --headless --xr-mode off --path app/godot --script tools/magic_cottage/seat_headroom.gd
## Prints one line per room and exits 1 when any room fails.
const Cottage := preload("res://environments/magic_cottage/workshop.gd")
## From the eye: the top of the head and room to look up and lean back.
const CROWN := .30
## The head reaches this far behind the eye and to each side; the walls about it keep REACH away
## (the seated head already has the rear wall a little over 0.3 m behind the eye in some rooms).
const BACK := .25
const SIDE := .25
const FRONT := .15
const REACH := .30

var space: PhysicsDirectSpaceState3D

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var ids := [""]
	ids.append_array(preload("res://environments/magic_cottage/skins/catalog.gd").SKINS.keys())
	var failed := 0
	var lift := Cottage.LIFT_MAX
	var eye := Cottage.SEAT + Vector3.UP * lift
	for id in ids:
		var path: String = "res://environments/magic_cottage/workshop.res" if id == "" else "res://environments/magic_cottage/skins/%s/room.res" % id
		var hall: Node3D = (load(path) as PackedScene).instantiate()
		root.add_child(hall)
		var bodies := []
		for node in hall.get_children():
			# The settle floats with the sitter.
			if not node is MeshInstance3D or node.mesh == null or str(node.name) == "Settle": continue
			var body := StaticBody3D.new()
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(node.mesh.get_faces())
			var holder := CollisionShape3D.new()
			holder.shape = shape
			body.add_child(holder)
			body.transform = node.transform
			body.set_meta("part", str(node.name))
			root.add_child(body)
			bodies.append(body)
		await physics_frame
		await physics_frame
		space = root.world_3d.direct_space_state
		var problems: Array[String] = []
		# Over the head: straight up from a grid across it.
		var roof := INF
		for i in 5:
			for j in 5:
				var from := eye + Vector3(lerpf(-SIDE, SIDE, i / 4.), 0, lerpf(-FRONT, BACK, j / 4.))
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.UP * 4.))
				if not hit.is_empty(): roof = minf(roof, hit.position.y - eye.y)
		if roof < CROWN: problems.append("roof %.2f m over the raised eye" % roof)
		# About the head: nothing within reach of a lean, all round.
		for k in 16:
			var dir := Vector3(cos(k * TAU / 16.), 0, sin(k * TAU / 16.))
			for up: float in [0., .15]:
				var from := eye + Vector3.UP * up
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * REACH))
				if not hit.is_empty(): problems.append("%s %.2f m from the head" % [hit.collider.get_meta("part"), from.distance_to(hit.position)])
		# The balls and their stems: a column around each, floor to raised top, kept clear.
		for at: Vector3 in [Cottage.BALL, Cottage.HOME_BALL]:
			for k in 8:
				var off := Vector3(cos(k * TAU / 8.), 0, sin(k * TAU / 8.)) * .2
				var from := Vector3(at.x, .1, at.z) + off
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, Vector3(from.x, at.y + lift + .25, from.z)))
				if not hit.is_empty(): problems.append("%s in the ball's column at %.2f m" % [hit.collider.get_meta("part"), hit.position.y])
		var name: String = "attic" if id == "" else str(id)
		print("SEAT HEADROOM %-15s roof %.2f m over the raised eye  %s" % [name, roof, "ok" if problems.is_empty() else "FAIL: " + ", ".join(problems.slice(0, 4))])
		if not problems.is_empty(): failed += 1
		for body in bodies: body.queue_free()
		hall.queue_free()
		await process_frame
	print("SEAT HEADROOM %d of %d rooms fail" % [failed, ids.size()])
	quit(1 if failed else 0)
