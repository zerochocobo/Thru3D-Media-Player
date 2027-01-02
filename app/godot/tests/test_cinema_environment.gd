extends SceneTree

const CinemaEnvironment := preload("res://scripts/environments/cinema_environment.gd")
const Locomotion := preload("res://scripts/environments/cinema_locomotion.gd")
var checks := 0
var failures: Array[String] = []

class Fixture extends "res://scripts/environments/cinema_environment.gd":
	func _begin_loading() -> void:
		_manifest = {
			"default_seat": "A1", "screen": {"position": [0, 3, -4], "width": 8, "height": 5},
			"seats": [{"id": "A1", "eye_position": [0, 1.2, 1], "yaw": 0, "exit_position": [0, 0, 1.7]},
				{"id": "A2", "eye_position": [2, 1.2, 1], "yaw": 0, "exit_position": [2, 0, 1.7]}],
			"walkable": [{"id": "floor", "min": [-5, 0, -5], "max": [5, 0, 5], "height": 0}],
			"colliders": [{"id": "seat_A1_back", "min": [-0.35, 0, 0.6], "max": [0.35, 1.05, 1.3]},
				{"id": "seat_A2_back", "min": [1.65, 0, 0.6], "max": [2.35, 1.05, 1.3]}],
		}
		_movement = Locomotion.new()
		_movement.configure(_manifest)
		_model = Node3D.new()
		_model.name = "GrandCinema"
		add_child(_model)
		is_ready = true
		loading = false


func _inside_chair(point: Vector3) -> bool:
	# Chair A2 footprint grown by the standing body radius.
	var inside_x := point.x > 1.65 - Locomotion.BODY_RADIUS and point.x < 2.35 + Locomotion.BODY_RADIUS
	return inside_x and point.z > 0.6 - Locomotion.BODY_RADIUS and point.z < 1.3 + Locomotion.BODY_RADIUS


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)


func _initialize() -> void:
	call_deferred("run")

func _test_view_tilt(hall: Node3D, camera: Camera3D, original_rig: Transform3D) -> void:
	var rig: Node3D = camera.get_parent()
	var tracked := camera.transform
	var eye := camera.global_position
	var level := rig.global_basis
	# Keep tracking fixed throughout each sweep. The tilt of the rig must
	# stay identical regardless of where the viewer is actually looking.
	for head_pitch in [0, -25, 45, 65, 90]:
		camera.basis = Basis(Vector3.UP, .2) * Basis(Vector3.RIGHT, deg_to_rad(head_pitch))
		var fixed := camera.transform
		for requested in [0, 30, 90, 91, 45, 1, -1]:
			hall.set_view_tilt(requested)
			var offset := clampi(requested, 0, 90)
			check(hall.view_tilt_degrees == offset, "Tilt stays within 0 to 90 degrees")
			var pitch := Basis(Vector3.RIGHT, -deg_to_rad(offset))
			check(rig.global_basis.is_equal_approx(pitch * level) and camera.transform == fixed,
				"Fixed offset %d with head pitch %d" % [offset, head_pitch])
			check(camera.global_position.is_equal_approx(eye), "Fixed tilt preserves eye position")
			if head_pitch == offset:
				check(camera.global_basis.is_equal_approx(Basis.IDENTITY), "Matching tilt restores a seated view at %d degrees" % head_pitch)
			if head_pitch == 0 and offset == 90:
				check((-camera.global_basis.z).is_equal_approx(Vector3.DOWN), "Full compensation pitches a level gaze down")
	camera.basis = Basis(Vector3.UP, .2)
	hall.set_view_tilt(30)
	var compensation := Basis(Vector3.RIGHT, -deg_to_rad(30))
	var pitched := rig.global_transform
	camera.rotate_object_local(Vector3.UP, .5)
	hall._watch_tracking()
	check(rig.global_transform == pitched and camera.global_basis.is_equal_approx(compensation * Basis(Vector3.UP, .5)), "Looking around never steers the tilted room")
	camera.basis = Basis(Vector3.UP, -.5)
	camera.position += Vector3(.6, .1, -.4)
	hall._watch_tracking()
	check(camera.global_basis.is_equal_approx(compensation) and camera.global_position.is_equal_approx(eye), "A tracking jump preserves recline compensation")
	hall._movement._seats.A1.yaw = .35
	var facing := Basis(Vector3.UP, .35)
	var view := facing * compensation
	hall.take_seat("A1")
	check(camera.global_basis.is_equal_approx(view), "Off-axis seat uses its own right axis")
	hall.apply_seat_posture("recline", false)
	var shifted: Vector3 = Vector3(0, 1.2, 1) + facing * hall.SeatPlacement.offset("recline")
	check(camera.global_position.is_equal_approx(shifted) and camera.global_basis.is_equal_approx(view), "Posture only changes position in seat coordinates")
	for repeat in 5: hall.recenter_view()
	check(camera.global_basis.is_equal_approx(view) and camera.global_position.is_equal_approx(shifted), "Repeated recenter never compounds pitch")
	hall.set_interaction("move")
	check(rig.global_basis.y.is_equal_approx(Vector3.UP), "Walking restores gravity")
	hall.set_view_tilt(0)
	check(hall.return_to_seat() and camera.global_basis.is_equal_approx(view), "Returning restores the chosen seat tilt")
	hall.set_presented(false)
	check(rig.global_transform.is_equal_approx(original_rig), "No tilt leaks to immersive media")
	hall.set_presented(true)
	check(camera.global_basis.is_equal_approx(view), "Returning from immersive media reapplies the angle once")
	hall.apply_seat_posture("sit", false)
	hall._movement._seats.A1.yaw = 0.0
	camera.transform = tracked
	hall.take_seat("A2")
	hall.set_view_tilt(0)
	check(rig.global_basis.is_equal_approx(level) and camera.global_position.is_equal_approx(eye), "Zero restores original level seating")


func run() -> void:
	var rig := Node3D.new()
	root.add_child(rig)
	rig.transform = Transform3D(Basis.from_euler(Vector3(0, 0.36, 0)), Vector3(3, 2, 4))
	var camera := Camera3D.new()
	rig.add_child(camera)
	camera.transform = Transform3D(Basis.from_euler(Vector3(0.1, 0.2, 0)), Vector3(0.45, 1.4, 0.35))
	var tracked_pose := camera.transform
	var original_rig := rig.global_transform
	var environment := Fixture.new()
	root.add_child(environment)
	environment.configure(rig, camera)
	check(not environment.active and not environment.selected, "New environment starts deselected")
	environment.select(true)
	check(environment.active and environment.is_ready and environment.snapshot().ready, "Selected prepared scene becomes active")
	check(environment.get_node("GrandCinema").visible, "Active cinema geometry is visible")
	check(camera.global_position.is_equal_approx(Vector3(0, 1.2, 1)), "Default seat aligns the real tracked eye instead of the rig origin")
	check(camera.transform.is_equal_approx(tracked_pose), "Selecting a seat preserves the camera tracking transform")
	check(absf(environment._head_yaw()) < 0.001, "Seat heading cancels the tracked local yaw through the rig")
	environment.select(false); environment.saved_seat = "missing-seat"; environment.select(true)
	check(environment.snapshot().seat == "A1", "A stale saved seat safely retains the default seat")
	environment.saved_seat = ""
	check(not environment.poll_sticks(Vector2.RIGHT, Vector2.RIGHT, 0.1), "Watch mode leaves playback stick handling available")
	check(not environment.set_interaction("invalid"), "Unknown interaction mode is rejected")
	var cinema_rig := rig.global_transform
	environment.set_presented(false)
	check(not environment.active and not environment.get_node("GrandCinema").visible, "Incompatible media temporarily hides cinema and interaction")
	check(rig.global_transform.is_equal_approx(original_rig), "Temporary hiding restores ordinary rig coordinates")
	check(not environment.poll_sticks(Vector2.RIGHT, Vector2.ZERO, 0.1), "Hidden cinema consumes no controls")
	check(not environment.set_interaction("move"), "Hidden cinema cannot enter move mode")
	environment.set_presented(true)
	check(environment.active and rig.global_transform.is_equal_approx(cinema_rig), "Presenting cinema again preserves its head position")
	check(not environment.set_interaction("seat"), "Retired seat mode cannot be reactivated")
	check(environment.set_interaction("move"), "Teleport mode exits to collision-safe aisle")
	check(camera.transform.is_equal_approx(tracked_pose), "Teleport mode preserves tracking")
	var before: Vector3 = camera.global_position
	environment.poll_sticks(Vector2.ZERO, Vector2.ZERO, .016)
	environment.poll_sticks(Vector2.RIGHT, Vector2.ZERO, .1)
	check(camera.global_position.is_equal_approx(before), "Left stick never performs continuous translation")
	environment.poll_sticks(Vector2.ZERO, Vector2.RIGHT, .016)
	check(camera.global_position.is_equal_approx(before), "Snap turn pivots around head")
	check(is_equal_approx(environment._head_yaw(), -PI / 6), "Snap turn keeps 30 degree rotation")
	var floor_origin := Vector3(2, 2.5, 3)
	var hit: Dictionary = environment.ray_hit(floor_origin, Vector3.DOWN)
	check(hit.get("valid", false) and hit.points.size() > 2, "Parabolic trace resolves connected floor")
	var chair_hit: Dictionary = environment.ray_hit(Vector3(2, 2.5, 1), Vector3.DOWN)
	check(chair_hit.get("valid", false) and chair_hit.get("kind", "") == "seat" and chair_hit.get("id", "") == "A2",
		"Aiming the arc at a chair targets that seat")
	var edge_hit: Dictionary = environment.ray_hit(Vector3(4.9, 2.5, 3), Vector3.DOWN)
	check(edge_hit.get("valid", false) and edge_hit.snapped and edge_hit.position.x <= 4.78, "Floor edge snaps inward to a fully supported body footprint")
	check(environment.pointer_press("left_hand", floor_origin, Vector3.DOWN), "Owning trigger starts aiming")
	check(not environment.pointer_press("right_hand", floor_origin, Vector3.DOWN), "Second hand cannot steal aim")
	check(not environment.pointer_release("right_hand", floor_origin, Vector3.DOWN, true), "Second hand cannot commit teleport")
	environment.update_pointer("left_hand", floor_origin, Vector3.DOWN)
	var pointer: Node3D = environment.get_node("CinemaPointer_left_hand")
	check(pointer.visible and pointer.has_node("TeleportArc"), "Aiming draws arc and floor ring")
	check(camera.global_position.is_equal_approx(before), "Aiming does not move the rig")
	environment.pointer_release("left_hand", floor_origin, Vector3.DOWN, true)
	check(camera.global_position.is_equal_approx(Vector3(2, 1.65, 3)), "Release commits a safe landing")
	check(camera.transform.is_equal_approx(tracked_pose), "Landing preserves tracking")
	before = camera.global_position
	environment.pointer_press("left_hand", floor_origin, Vector3.DOWN)
	environment.pointer_release("left_hand", Vector3(2, 2.5, 1), Vector3.DOWN, true)
	check(camera.global_position.is_equal_approx(Vector3(2, 1.2, 1)) and environment.snapshot().seat == "A2",
		"Release on a chair sits there at the seated eye position")
	check(environment.interaction == "watch" and is_equal_approx(environment._head_yaw(), 0.0),
		"Sitting ends free movement and faces the screen")
	environment._watch_tracking()
	camera.position += Vector3(0.1, 0, 0.05)
	environment._watch_tracking()
	check(camera.global_position.distance_to(Vector3(2, 1.2, 1)) > 0.05, "Leaning in the seat moves the view freely")
	# Headset off and on again moves the tracking origin: the tracked head jumps.
	camera.position += Vector3(0.6, -0.1, 0.8)
	environment._watch_tracking()
	check(camera.global_position.is_equal_approx(Vector3(2, 1.2, 1)) and environment.snapshot().seat == "A2",
		"A tracking jump while seated puts the view back in the seat")
	camera.transform = tracked_pose
	check(environment.recenter_view() and camera.global_position.is_equal_approx(Vector3(2, 1.2, 1)) and absf(environment._head_yaw()) < 0.001,
		"Recentring while seated returns to the seat facing the screen")
	_test_view_tilt(environment, camera, original_rig)
	check(environment.set_interaction("move"), "Free movement resumes from the chosen seat")
	before = camera.global_position
	environment.pointer_press("left_hand", floor_origin, Vector3.DOWN)
	environment.suspend()
	environment.pointer_release("left_hand", Vector3(-2, 2.5, 3), Vector3.DOWN, true)
	check(camera.global_position.is_equal_approx(before), "Focus/menu suspension cancels pending teleport")
	check(environment.return_to_seat() and environment.interaction == "watch" and environment.snapshot().seat == "A2"
		and camera.global_position.is_equal_approx(Vector3(2, 1.2, 1)), "Return to seat leaves free movement for the last seat")
	check(not environment.return_to_seat(), "Return to seat only acts during free movement")
	environment.set_interaction("move")
	environment._movement._add_collider(AABB(Vector3(-5, 0, -.1), Vector3(10, 4, .2)))
	hit = environment.ray_hit(Vector3(0, 1.7, -2), Vector3.BACK)
	check(not hit.get("valid", false) and hit.kind == "blocked" and hit.position.z < 0, "Arc stops at front wall face, never chooses floor behind it")
	environment._movement._add_collider(AABB(Vector3(1, 1.3, 2), Vector3(2, .2, 2)))
	check(not environment.ray_hit(Vector3(2, 1.0, 3), Vector3.DOWN).get("valid", false), "Low ceiling rejects head and body clearance")
	# A visible floor across a gap must not bypass the connected-component check.
	environment._manifest.walkable.append({"id": "island", "min": [8, 0, -2], "max": [12, 0, 2], "height": 0})
	environment._movement.configure(environment._manifest)
	environment.interaction = "watch"; environment.set_interaction("move")
	check(not environment.ray_hit(Vector3(10, 2, 0), Vector3.DOWN).get("valid", false), "Disconnected platform cannot become a teleport destination")
	environment.set_lighting("auto", true); check(not environment.lights_on, "Automatic lighting darkens on playback")
	environment.set_lighting("auto", false); check(environment.lights_on, "Automatic lighting brightens when paused")
	environment.set_lighting("on", true); check(environment.lights_on, "Manual on overrides playback")
	environment.set_lighting("off", false); check(not environment.lights_on, "Manual off overrides pause")
	environment.set_lighting("auto", true)
	for level in ["low", "dim", "soft"]:
		environment.set_viewing_brightness(level); environment._process(2.0)
		check(is_equal_approx(environment._light_mix, float(CinemaEnvironment.VIEWING_LIGHT_LEVELS[level])), "Auto playback uses viewing level: " + level)
	environment.set_lighting("off", true); environment._process(2.0)
	check(environment._light_mix == 0, "Manual lights off overrides the selected viewing brightness")
	environment.set_lighting("off", false); environment._process(2.0)
	check(environment._light_mix == 0, "Manual off with no film leaves only the aisle lamps and the exits")
	var hall: String = environment.hall_id
	environment.hall_id = CinemaEnvironment.Halls.VHS; environment.set_lighting("off", false)
	check(is_equal_approx(environment._light_target, CinemaEnvironment.OFF_IDLE_LEVEL), "The lounge has no aisle lamps and keeps a little light of its own")
	environment.set_lighting("off", true); check(environment._light_target == 0, "The lounge goes dark for the film")
	environment.hall_id = hall
	environment.set_lighting("on", false); environment._process(2.0)
	environment.set_viewing_brightness("dim", true)
	check(environment._light_mix == .08, "Preview applies immediately even while manual lights are on")
	environment.set_viewing_brightness("dim", false); environment._process(2.0)
	check(environment._light_mix == 1, "Ending preview restores the manual house-light mode")
	environment.set_viewing_brightness("invalid")
	check(environment.viewing_brightness == "low", "Invalid viewing level falls back to the original darkest state")
	environment.select(false)
	check(not environment.active and not environment.selected and rig.global_transform.is_equal_approx(original_rig), "Closing cinema restores the rig from before entering the scene")
	check(camera.transform.is_equal_approx(tracked_pose), "Closing cinema leaves the camera tracking pose intact")
	environment.queue_free()
	await process_frame
	rig.queue_free()
	await process_frame

	# Exercise the real asynchronous ResourceLoader + navigation thread path once.
	rig = Node3D.new()
	root.add_child(rig)
	camera = Camera3D.new()
	rig.add_child(camera)
	camera.position = Vector3(0.3, 1.6, -0.2)
	var real_environment := CinemaEnvironment.new()
	root.add_child(real_environment)
	real_environment.configure(rig, camera)
	var started := Time.get_ticks_msec()
	real_environment.select(true)
	var selection_ms := Time.get_ticks_msec() - started
	check(selection_ms < 100 and real_environment.loading, "Selecting the bundled scene starts background loading without synchronous navigation")
	var loading_pose := rig.global_transform
	real_environment.select(false)
	var frames := 0
	while real_environment.loading and Time.get_ticks_msec() - started < 30000:
		await process_frame
		frames += 1
	check(real_environment.is_ready and real_environment.error.is_empty(), "Bundled GLB loads through its imported PackedScene and navigation worker")
	check(not real_environment.active and rig.global_transform.is_equal_approx(loading_pose), "Deselecting during loading prevents late completion from moving the player")
	real_environment.select(true)
	check(real_environment.active and real_environment.has_node("GrandCinema"), "Asynchronous completion presents the real auditorium")
	check(real_environment.snapshot().seat == "I12", "Real auditorium selects the ninth-row centre seat")
	check(real_environment._manifest.seats.size() == 322, "Expanded auditorium exposes all 14 by 23 seats")
	var ninth_row: float = float(real_environment._manifest.design.first_level) + 8 * float(real_environment._manifest.design.row_riser)
	check(camera.global_position.is_equal_approx(Vector3(0, 1.12 + ninth_row, 19.8)), "I12 is on the screen axis at the ninth-row seated eye height")
	check(frames > 1, "The main loop remains responsive while cinema navigation is prepared")
	print("Cinema environment load: select=%dms complete=%dms frames=%d" % [selection_ms, Time.get_ticks_msec() - started, frames])
	_validate_saved_seats(real_environment, camera)
	_validate_expanded_auditorium(real_environment, camera)
	real_environment.set_projecting(true); real_environment._process(1.0)
	real_environment.select(false)
	check(real_environment._projector.get_shader_parameter("projection") == 0.0 and real_environment._projection_target == 0.0,
		"Leaving cinema clears the previous film's projector light")
	real_environment.queue_free()
	rig.queue_free()
	await process_frame
	for failure in failures:
		push_error(failure)
	print("Cinema environment: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)


func _seat(manifest: Dictionary, id: String) -> Dictionary:
	for seat in manifest.seats:
		if str(seat.id) == id:
			return seat
	return {}


func _position(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])


func _validate_saved_seats(environment: Node3D, camera: Camera3D) -> void:
	var manifest: Dictionary = environment._manifest
	var hall_id := str(manifest.id)
	environment.select(false)
	environment.saved_seat = "N24"
	manifest.id = "other_hall"
	environment.select(true)
	check(environment.snapshot().seat == "I12" and environment.saved_seat == "N24", "Other halls leave missing seat preferences alone")
	environment.select(false)
	manifest.id = hall_id
	environment.select(true)
	check(environment.snapshot().seat == "N23" and environment.saved_seat == "N23"
		and camera.global_position.is_equal_approx(_position(_seat(manifest, "N23").eye_position)), "Legacy N24 restores the nearest chair in the same row")
	check(not environment._movement.can_select_seat("N24"), "Retired seat numbers remain unavailable to live seat selection")
	check(environment.set_interaction("move"), "The migrated seat has a standing exit")
	environment.saved_seat = "A24"
	check(environment.return_to_seat() and environment.snapshot().seat == "A23" and environment.saved_seat == "A23",
		"Returning from free movement also maps a saved front-row seat to its neighbour")
	environment.select(false)
	environment.saved_seat = "N12"
	environment.select(true)
	var screen := _position(manifest.screen.position)
	check(environment.snapshot().seat == "N12" and is_equal_approx(camera.global_position.x, screen.x)
		and is_equal_approx(camera.global_position.y, float(manifest.design.top_level) + float(manifest.design.seated_eye_height)),
		"Restoring N12 puts the tracked eye on the screen axis at the last row's seated height")
	# Nobody in the rear half should have to look up at the middle of the picture. Three degrees read as level.
	for seat in manifest.seats:
		if int(seat.row) >= CinemaBlueprint.DEFAULT_ROW:
			var eye := _position(seat.eye_position)
			check(screen.y - eye.y <= tan(deg_to_rad(3.0)) * (eye.z - screen.z), "Picture centre is level with the eyes from " + str(seat.id))


func _validate_expanded_auditorium(environment: Node3D, camera: Camera3D) -> void:
	var manifest: Dictionary = environment._manifest
	var movement: RefCounted = environment._movement
	var valid_seats := 0
	var valid_exits := 0
	for seat in manifest.seats:
		if movement.select_seat(str(seat.id)):
			valid_seats += 1
			if movement.set_moving(true):
				valid_exits += 1
	check(valid_seats == 322, "All 322 expanded seat eye volumes remain collision-safe")
	check(valid_exits == 322, "All 322 expanded seats preserve a full-body standing exit")
	check(environment.home(), "Expanded auditorium restores home after exhaustive seat validation")
	check(environment.set_interaction("move"), "Expanded default seat leaves into its narrower authored row aisle")
	var default_seat := _seat(manifest, "I12")
	check(camera.global_position.is_equal_approx(_position(default_seat.exit_position) + Vector3.UP * Locomotion.EYE_HEIGHT), "Expanded default exit preserves standing eye height and floor clearance")
	var front_seat := _seat(manifest, "A12")
	var front_exit := _position(front_seat.exit_position)
	var front_ray := front_exit + Vector3.UP * Locomotion.EYE_HEIGHT
	var hit: Dictionary = environment.ray_hit(front_ray, Vector3.DOWN)
	check(hit.get("kind", "") == "floor" and hit.get("valid", false), "Expanded middle-to-front row exits remain connected through the small stairs")
	if hit.get("valid", false):
		environment.pointer_press("right_hand", front_ray, Vector3.DOWN)
		environment.pointer_release("right_hand", front_ray, Vector3.DOWN, true)
		check(camera.global_position.is_equal_approx(front_exit + Vector3.UP * Locomotion.EYE_HEIGHT), "Expanded cross-row floor trigger path commits a safe destination")
	var first_step: Dictionary = {}
	for area in manifest.walkable:
		if str(area.id) == "stair_right_01_0":
			first_step = area
			break
	check(not first_step.is_empty(), "Expanded auditorium provides explicit small staircase steps")
	if first_step.is_empty():
		return
	var stair_floor := (_position(first_step.min) + _position(first_step.max)) * 0.5
	stair_floor.y = float(first_step.height)
	var stair_ray := stair_floor + Vector3.UP * Locomotion.EYE_HEIGHT
	hit = environment.ray_hit(stair_ray, Vector3.DOWN)
	check(hit.get("valid", false), "Expanded side staircase is reachable from the row aisle")
	if not hit.get("valid", false):
		return
	environment.pointer_press("right_hand", stair_ray, Vector3.DOWN)
	environment.pointer_release("right_hand", stair_ray, Vector3.DOWN, true)
	environment.poll_sticks(Vector2.ZERO, Vector2.ZERO, 1.0 / 60.0)
	var before: Vector3 = camera.global_position
	for frame in 30: environment.poll_sticks(Vector2(0, 1), Vector2.ZERO, 1.0 / 60.0)
	check(camera.global_position.is_equal_approx(before), "Continuous stair walking stays disabled in teleport mode")
	var rear := Vector3(12.4, manifest.design.top_level, 30.0)
	hit = environment.ray_hit(rear + Vector3.UP * Locomotion.EYE_HEIGHT, Vector3.DOWN)
	check(hit.get("valid", false), "Rear walkway remains a connected teleport destination")
