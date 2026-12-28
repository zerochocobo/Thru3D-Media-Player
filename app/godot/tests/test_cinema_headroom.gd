extends SceneTree
## Room for a real head at every seat. The eye point is only the front of a head: its back is
## about 0.19 m further, and a viewer settling into the chair leans back from there. Sightline
## checks passed while every viewer sat with the head inside the headrest (2026-12-28).
## godot --headless --xr-mode off --path app/godot --script res://tests/test_cinema_headroom.gd
const HALLS := ["grand_cinema", "scope_cinema", "studio_cinema", "vhs_cinema"]
const HEAD_DEPTH := 0.19
const HEAD_RADIUS := 0.095
const LEAN := 0.15
const Placement := preload("res://scripts/seat_placement.gd")
## From the eyes down to the hips the body turns about when leaning.
const HIP := 0.62

var checks := 0
var failures := 0

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures < 20: push_error(text)

func _initialize() -> void:
	for hall in HALLS: _hall(hall)
	print("CINEMA_HEADROOM checks=%d failures=%d" % [checks, failures])
	quit(1 if failures else 0)

func _hall(hall: String) -> void:
	var folder := "res://environments/" + hall
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder + "/manifest.json"))
	var scene: Node3D = load(folder + "/cinema.glb").instantiate()
	var points: Array[PackedVector3Array] = []
	for node in scene.find_children("Seats_*", "MeshInstance3D", true, false):
		var name := str(node.name)
		if name.ends_with("_far") or name == "Seats_Props": continue
		var moved := PackedVector3Array()
		for surface in node.mesh.get_surface_count():
			for vertex: Vector3 in node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]: moved.append(node.transform * vertex)
		points.append(moved)
	scene.free()
	var least := INF
	var leaned := INF
	for seat in data.seats:
		var eye := Vector3(seat.eye_position[0], seat.eye_position[1], seat.eye_position[2])
		var behind := INF
		var touch := INF
		var tilt := asin(LEAN / HIP)
		var hip := eye + Vector3.DOWN * HIP
		var skull := hip + Basis(Vector3.RIGHT, tilt) * (eye + Vector3(0, 0, HEAD_DEPTH - HEAD_RADIUS) - hip)
		# The lower postures move the eye forward and down, towards the cushion and the row ahead.
		var low := Placement.POSTURES.map(func(value): return eye + Placement.offset(value) + Vector3(0, 0, HEAD_DEPTH - HEAD_RADIUS))
		var clear := INF
		for run in points:
			if run.is_empty() or absf(run[0].z - eye.z) > 1.0 or absf(run[0].y - eye.y) > 1.3: continue
			for point in run:
				var away := point - eye
				if absf(away.x) < .11 and away.y > -.26 and away.y < .12 and away.z > -.05: behind = minf(behind, away.z)
				touch = minf(touch, point.distance_to(skull))
				for head: Vector3 in low: clear = minf(clear, point.distance_to(head))
		check(behind >= HEAD_DEPTH + .15, "%s %s leaves %.3f m behind the eyes" % [hall, seat.id, behind])
		check(clear >= HEAD_RADIUS, "%s %s: a reclined head is %.3f m from the chair" % [hall, seat.id, clear])
		check(touch >= HEAD_RADIUS, "%s %s: leaning back %.2f m brings the head %.3f m from the chair" % [hall, seat.id, LEAN, touch])
		least = minf(least, behind); leaned = minf(leaned, touch)
	print("%s seats=%d behind_eyes=%.3f leaning_back=%.3f" % [hall, data.seats.size(), least, leaned])
