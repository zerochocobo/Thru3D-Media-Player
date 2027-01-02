extends Node3D
## Bundled cinema host. Geometry is an imported PackedScene so exported builds
## do not depend on opening the source GLB through FileAccess.

signal changed
signal view_relocated(previous: Transform3D, current: Transform3D)
signal seat_hovered(hand: String)

const Locomotion := preload("res://scripts/environments/cinema_locomotion.gd")
const ShaderWarmup := preload("res://scripts/shader_warmup.gd")
const Feature := preload("res://scripts/environments/cinema_feature.gd")
const Description := preload("res://scripts/environments/cinema_loader.gd")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const MODEL_PATH := "res://environments/grand_cinema/cinema.glb"
const MANIFEST_PATH := "res://environments/grand_cinema/manifest.json"
const MAX_RAY_DISTANCE := 100.0
const CHAIR_LANDING_TRIES := 24
const SeatTargets := preload("res://scripts/environments/cinema_seat_targets.gd")
const VIEWING_LIGHT_LEVELS := Description.VIEWING_LIGHT_LEVELS
## Manual "off" with no film, in the cassette lounge only: it has no aisle lamps, and a blank
## screen throws no light, so a little of its own keeps it from going pitch black.
const OFF_IDLE_LEVEL := 0.12
## How much of the film the room returns to the cloth beside the picture.
const SCREEN_GLOW := 0.0012
## A head cannot travel this far between two frames. A jump this size while seated
## is the tracking origin moving (system recenter, headset taken off and put back on).
const TRACKING_JUMP := 0.25

var hall_id := Halls.GRAND
var wall_art := 1
var decor_base_triangles := 0
var _fallback_hall := ""
var _fallback_seat := ""
var _model_path := MODEL_PATH
var _light_path := Description.LIGHT_PATH
var _off_path := Description.LIGHT_OFF_PATH
var _screen_path := Description.SCREEN_LIGHT_PATH
var _detail_path := ""
const NearSeats := preload("res://scripts/environments/cinema_near_seats.gd")
## Finely built chair, room reflections and surface grain; empty where they are not used.
var _near_paths: Array[String] = []
var _near_seats: Node3D
var is_ready := false
var loading := false
var error := ""
const SeatPlacement := preload("res://scripts/seat_placement.gd")
var seat_posture := "sit"
## One angle for this viewer across halls. Only applied while seated.
var view_tilt_degrees := 0
var _level_rig_basis: Variant = null
var interaction := "watch"
var selected := false
var active := false
## Global last seated location, independent of the current movie and roaming.
var saved_seat := ""

var _rig: Node3D
var _camera: Camera3D
var _manifest: Dictionary = {}
var _model: Node3D
var _movement: RefCounted
var _thread: Thread
var _requested_model := false
var _presented := true
var _has_original_rig := false
var _original_rig := Transform3D.IDENTITY
var _position_applied := false
var _capture: Dictionary = {}
var _capture_hand := ""
var _pointer_visuals: Dictionary = {}
var _sticks_waiting_for_neutral := true
var light_mode := "auto"
var lights_on := true
var _playing := false
var viewing_brightness := "low"
var _viewing_preview := false
const FILM_UNIFORMS := ["film_left", "film_center", "film_right"]
const LIGHT_SCALE := 8.0 # light_scale of cinema_baked_surface.gdshader
# The film's stray light on every surface, at a film map range of 1 (cinema_baked_surface.gdshader).
const ROOM_GLOW := 0.18
## The same light on a lamp shade in the lounge, whose own bulb is out during the film.
const SHADE_WASH := 0.48
## Of the baked film light. In the lounge, white things on the table would otherwise outshine the
## picture itself; the giant screen lit its front walls brighter than the house lamps do.
const FILM_SHARE := {Halls.VHS: 0.42, Halls.GRAND: 0.62}
var screen_light := 1.0
var film_light: Array = [Color.BLACK, Color.BLACK, Color.BLACK]
var _light_mix := 1.0
var _light_target := 1.0
var _light_materials: Array[Dictionary] = []
var _prints: Array[StandardMaterial3D] = []
var _covered_prints := {}
var _projector: ShaderMaterial
var _vhs_counter: ShaderMaterial
var _counter_seconds := 0
var _projection := 0.0:
	set(value):
		_projection = value
		if _projector: _projector.set_shader_parameter("projection", value)
var _projection_target := 0.0
const IDLE_SCREEN_SHADER := preload("res://shaders/cinema_idle_screen.gdshader")
## The screen's cloth: what is seen with no picture open, and around one that does not fill it.
var _idle_screen: MeshInstance3D
## Set by the host while the XR session is not focused (headset off, system menu):
## that pose is not the viewer's, so it is neither followed nor compared.
var tracking_paused := false
## Tracked head (rig space) and the view in the world on the last watched frame.
var _last_head := Vector3.INF
var _last_view := Transform3D.IDENTITY


func _ready() -> void:
	set_process(loading)


func configure(rig: Node3D, camera: Camera3D) -> void:
	_restore_original_rig()
	_rig = rig
	_camera = camera
	_update_active()


func select(enabled: bool) -> void:
	enabled = enabled and Feature.enabled()
	if selected == enabled:
		return
	selected = enabled
	if enabled and is_ready: _restore_saved_seat()
	if enabled and not is_ready and not loading:
		_begin_loading()
	if not enabled:
		suspend()
		interaction = "watch"
		_restore_original_rig()
	_update_active()
	changed.emit()

func prepare() -> void:
	if Feature.enabled() and not is_ready and not loading: _begin_loading()


func set_presented(enabled: bool) -> void:
	if _presented == enabled:
		return
	_presented = enabled
	suspend()
	_update_active()
	changed.emit()


func set_interaction(value: String) -> bool:
	if value not in ["watch", "move"] or not active or not _movement:
		return false
	if interaction == value:
		return true
	suspend()
	if value == "move":
		if not _movement.set_moving(true):
			return false
		var previous := _rig.global_transform
		_align_head(_movement.eye_position, _movement.yaw)
		_report_carried(previous)
	else:
		_movement.set_moving(false)
	interaction = value
	changed.emit()
	return true


func home() -> bool:
	return take_seat(str(_manifest.get("default_seat", "")))

## Only requested when the seating chart opens. Keep the full manifest out
## of the scene menu's polling and comparison of settings during playback.
func seating_plan() -> Dictionary:
	if not active or not _movement: return {}
	return {"screen": _manifest.screen, "seats": _manifest.seats, "default": _manifest.default_seat,
		"current": _movement.selected_seat, "last": _saved_seat_id()}

func take_seat(id: String) -> bool:
	if not active or not _movement: return false
	# The seat already taken, once more, is a recentre: the head goes back and the surroundings stay.
	var elsewhere: bool = not _seated() or str(_movement.selected_seat) != id
	if not _movement.select_seat(id): return false
	saved_seat = str(_movement.selected_seat)
	interaction = "watch"
	suspend()
	var previous := _rig.global_transform
	_align_seat(_movement.eye_position, _movement.yaw)
	_watch_seat()
	if elsewhere: _report_carried(previous)
	changed.emit()
	return true

## Leaves free movement for the seat last sat in, or the default seat if that one is gone.
func return_to_seat() -> bool:
	if not active or not _movement or interaction != "move": return false
	var seat := _saved_seat_id()
	if not _movement.can_select_seat(seat): seat = str(_manifest.get("default_seat", ""))
	return take_seat(seat)

func recenter_view() -> bool:
	if not active or not _movement or not is_instance_valid(_rig) or not is_instance_valid(_camera): return false
	# Seated, recentring means back in that seat: the tracked head may have moved anywhere.
	if _reseat():
		changed.emit()
		return true
	var screen: Dictionary = _manifest.get("screen", {})
	var position: Array = screen.get("position", [])
	if position.size() < 3: return false
	var direction := Vector3(float(position[0]), _camera.global_position.y, float(position[2])) - _camera.global_position
	if not direction.is_finite() or direction.length_squared() < .000001: return false
	suspend()
	# Turn around the tracked eye, preserving its world position and the selected
	# seat. The physical screen and the camera's tracking transform stay fixed.
	var heading := atan2(-direction.x, -direction.z)
	_rotate_around_head(wrapf(heading - _head_yaw(), -PI, PI))
	_movement.yaw = _head_yaw()
	changed.emit()
	return true

## A co-watch guest sits beside the host: the selectable seat nearest `eye`, apart from the seats
## other people's heads are at. Fails when no seat is within reach of it.
func place_viewer(eye: Vector3, _heading: float, others: Array = []) -> bool:
	if not active or not _movement or not is_instance_valid(_rig) or not is_instance_valid(_camera): return false
	var best := ""
	var best_distance := 1.5
	for id: String in _movement._seats:
		var seat_eye := _vector(_movement._seats[id].get("eye_position"))
		if others.any(func(point: Vector3) -> bool: return seat_eye.distance_to(point) < 0.35): continue
		var distance := seat_eye.distance_to(eye)
		if distance < best_distance and _movement.can_select_seat(id):
			best = id
			best_distance = distance
	return not best.is_empty() and take_seat(best)

## The centred Grand Cinema layout removed the last chair in each row.
## Resolve old preferences only when restoring a seat, never for live seat picks.
func _saved_seat_id() -> String:
	if _manifest.get("id") == "grand_cinema" and saved_seat.length() == 3 and saved_seat.ends_with("24") \
			and _manifest.get("design", {}).get("seats_per_row") == 23 and not _movement._seats.has(saved_seat):
		return saved_seat.left(1) + "23"
	return saved_seat

## Where the eyes are in the viewer's seat, or in the one left last to walk about. Known while the hall loads.
func seat_eye() -> Vector3:
	for seat in _manifest.get("seats", []):
		if seat.id == saved_seat: return _vector(seat.eye_position)
	return Vector3.INF

func _restore_saved_seat() -> void:
	if _movement and not saved_seat.is_empty() and _movement.select_seat(_saved_seat_id()):
		saved_seat = str(_movement.selected_seat)
		interaction = "watch"

## Watching from a chosen seat. The beach has its own seats and opts out.
func _seated() -> bool:
	return active and interaction == "watch" and _movement != null and not str(_movement.selected_seat).is_empty()

func has_seat() -> bool:
	return _position_applied and _seated()

## Changing posture while looking at the menu should not rotate the auditorium.
func apply_seat_posture(value: String, face_screen: bool) -> void:
	if not has_seat() or not value in SeatPlacement.POSTURES: return
	seat_posture = value
	var previous := _rig.global_transform
	suspend()
	_align_seat(_movement.eye_position, _movement.yaw, face_screen)
	_last_head = _camera.position
	_report_carried(previous)

func _align_seat(eye: Vector3, heading: float, turn := true) -> void:
	var target := eye + Basis(Vector3.UP, heading) * SeatPlacement.offset(seat_posture)
	if turn:
		_align_head(target, heading)
		_pitch_seat(heading)
	else:
		_rig.global_position += target - _camera.global_position

## Pitch the rig down around the tracked eye so the whole hall appears higher
## to a reclining viewer. The angle is a fixed offset from normal tracking.
## Use the seat's right axis, never the direction of the ray operating the slider.
func set_view_tilt(degrees: int) -> void:
	if not has_seat(): return
	var value := clampi(degrees, 0, 90)
	if value == view_tilt_degrees: return
	var previous := _rig.global_transform
	view_tilt_degrees = value
	_pitch_seat(_movement.yaw)
	view_relocated.emit(previous, _rig.global_transform)

func _pitch_seat(heading: float) -> void:
	if view_tilt_degrees == 0 and _level_rig_basis == null: return
	if _level_rig_basis == null: _level_rig_basis = _rig.global_basis
	SeatPlacement.pitch_view(_rig, _camera, _level_rig_basis, Basis(Vector3.UP, heading).x, view_tilt_degrees)
	if view_tilt_degrees == 0: _level_rig_basis = null

## Puts the tracked eye back on the chosen seat, facing the screen. Tracking is untouched.
func _reseat() -> bool:
	if not _seated() or not _movement.select_seat(str(_movement.selected_seat)): return false
	suspend()
	_align_seat(_movement.eye_position, _movement.yaw)
	_last_head = _camera.position
	return true

func _watch_seat() -> void:
	_last_head = Vector3.INF
	set_process(true)

## Whether a tracking jump should be undone. The auditorium only does it seated.
func _tracks_jumps() -> bool:
	return _seated()

func _jump_seat() -> String:
	return str(_movement.selected_seat) if _movement else ""

## Undoes a tracking jump; [member _last_view] still holds the view from before it.
func _recover_from_jump() -> bool:
	return _reseat()

## Headset off and on again, or a system recenter, moves the tracking origin: the
## tracked head jumps while the rig stays, leaving the view behind or inside a chair.
func _watch_tracking() -> void:
	if not _tracks_jumps() or not is_instance_valid(_camera):
		_last_head = Vector3.INF
		return
	# While the headset is off the pose is stale; keep the last real one to compare against.
	if tracking_paused or not _head_tracked(): return
	var head := _camera.position
	if _last_head.is_finite() and head.distance_to(_last_head) > TRACKING_JUMP:
		var jump := head.distance_to(_last_head)
		if _recover_from_jump():
			DiagnosticLog.record("cinema_reseat", {"scene": name, "seat": _jump_seat(), "jump": snappedf(jump, 0.01)})
			changed.emit()
	_last_head = _camera.position
	_last_view = _camera.global_transform


func poll_sticks(left: Vector2, right: Vector2, delta: float, blocked: bool = false) -> bool:
	if not active or not _movement:
		return false
	if blocked:
		suspend()
		return interaction != "watch"
	if interaction == "watch":
		return false
	if interaction != "move":
		return true
	# Both sticks must return to centre before movement gestures can resume.
	if _sticks_waiting_for_neutral:
		if left.length() <= Locomotion.AXIS_DEADZONE and right.length() <= Locomotion.AXIS_DEADZONE:
			_sticks_waiting_for_neutral = false
			_movement.step(Vector2.ZERO, right.x, delta)
		return true
	# Real tracking can move the head inside the guardian. Test locomotion from
	# its current X/Z while preserving the navigation floor beneath the avatar.
	var head_position := _camera.global_position
	_movement.eye_position.x = head_position.x
	_movement.eye_position.z = head_position.z
	var previous_eye: Vector3 = _movement.eye_position
	var previous_yaw := _head_yaw()
	_movement.yaw = previous_yaw
	var sideways := absf(right.x) > absf(right.y)
	_movement.step(Vector2.ZERO, right.x if sideways else 0.0, delta, not sideways and right.y <= -.65)
	var translation: Vector3 = _movement.eye_position - previous_eye
	var turn := wrapf(float(_movement.yaw) - previous_yaw, -PI, PI)
	var previous := _rig.global_transform
	if not is_zero_approx(turn):
		_rotate_around_head(turn)
	if not translation.is_zero_approx():
		_rig.global_position += translation
	_report_carried(previous)
	return true


func ray_hit(origin: Vector3, direction: Vector3, held_seat: String = "") -> Dictionary:
	if not active or interaction != "move" or not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.000001:
		return {}
	var points := PackedVector3Array([origin])
	var velocity := direction.normalized() * 8.5
	var previous := origin
	var candidates := {}
	var hit := {}
	for step in range(1, 41):
		var t := step * 0.075
		var point := origin + velocity * t + Vector3.DOWN * 4.9 * t * t
		hit = _arc_segment(previous, point)
		# Collect through chairs, but never through the first wall, rail or tier.
		_movement.seat_targets.collect(previous, hit.position if not hit.is_empty() else point, points.size(), candidates, held_seat)
		if not hit.is_empty():
			points.append(hit.position)
			break
		points.append(point)
		previous = point
	# Assistance must not reach across a thin wall or into an unsafe head volume.
	for id in candidates.keys():
		var marker: Vector3 = _movement.seat_targets.marker(id)
		# Aiming down at an upper row's passage must not attract the lower row's
		# backrest protruding beside it, even when its assistance volume overlaps.
		var lower_row: bool = hit.get("kind", "") in ["floor", "riser"] and marker.y - SeatTargets.CUSHION_HEIGHT < float(hit.floor_y) - .3
		if lower_row or not _movement.can_select_seat(id) or not _arc_segment(candidates[id].point, marker).is_empty():
			candidates.erase(id)
	var candidate: Dictionary = _movement.seat_targets.choose(candidates, held_seat)
	if not candidate.is_empty():
		var seat_points := points.slice(0, int(candidate.point_count))
		seat_points.append(candidate.point)
		var target := _seat_target(candidate.id, seat_points, origin)
		target["retained"] = candidate.get("retained", false)
		return target
	if not hit.is_empty():
		if hit.kind in ["floor", "riser"]:
			var seat_id: String = _movement.seat_at(hit.position)
			if not seat_id.is_empty() and _movement.can_select_seat(seat_id):
				return _seat_target(seat_id, points, origin)
		var landing := _landing_destination(hit)
		hit["valid"] = landing.is_finite()
		hit["raw_position"] = hit.position
		hit["snapped"] = landing.is_finite() and not landing.is_equal_approx(hit.position)
		if landing.is_finite():
			hit["position"] = landing
			if hit.snapped: points.append(landing)
		hit["points"] = points
		hit["distance"] = origin.distance_to(hit.position)
		return hit
	return {"kind": "miss", "position": previous, "points": points, "valid": false, "distance": origin.distance_to(previous)}

func _arc_segment(start: Vector3, end: Vector3) -> Dictionary:
	# Reuse the navigation spatial hash; never scan all chairs for every arc segment.
	var lo: Vector2i = _movement._hash_key(start.min(end) - Vector3.ONE * .035)
	var hi: Vector2i = _movement._hash_key(start.max(end) + Vector3.ONE * .035)
	var colliders := {}; var floors := {}
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.y, hi.y + 1):
			for index in _movement._collider_hash.get(Vector2i(x, z), []): colliders[index] = true
			for index in _movement._floor_hash.get(Vector2i(x, z), []): floors[index] = true
	var distance := start.distance_to(end)
	if distance < .00001: return {}
	var direction := (end - start) / distance
	var nearest := distance + .001
	var result := {}
	for index in colliders:
		# Like system teleports, the arc passes over seat backs; chairs still block bodies.
		if _movement._chair_colliders.has(index): continue
		var box: AABB = _movement._colliders[index]
		box = box.grow(.035)
		var d := _ray_box(start, direction, box.position, box.end)
		if d >= 0 and d <= distance and d < nearest:
			nearest = d; result = {"kind": "blocked", "position": start + direction * d}
	for index in floors:
		var area: Dictionary = _movement._walkable[index]
		var minimum: Vector3 = area.min; var maximum: Vector3 = area.max
		minimum.y = minf(-.3, float(area.height) - .08); maximum.y = area.height
		var d := _ray_box(start, direction, minimum, maximum)
		if d >= 0 and d <= distance and d < nearest:
			nearest = d
			var position := start + direction * d
			var top_hit := absf(position.y - float(area.height)) < .002 and direction.y < 0
			# A small stair's front face is a landing hint for its top, not a wall.
			# Tall tier sides and undersides remain blocked.
			var rise := float(area.height) - position.y
			var kind := "floor" if top_hit else "riser" if rise >= 0 and rise <= Locomotion.LANDING_SNAP_HEIGHT else "blocked"
			result = {"kind": kind, "position": position, "floor_y": float(area.height)}
	return result

## Aiming at a chair: sit there, eyes at the seat, facing the screen.
func _seat_target(seat_id: String, points: PackedVector3Array, origin: Vector3) -> Dictionary:
	var cushion: Vector3 = _movement.seat_targets.marker(seat_id)
	# End on the displayed ring, not the hidden floor underneath the chair.
	var endpoint := cushion + Vector3.UP * SeatTargets.MARKER_LIFT
	points.append(endpoint)
	return {"kind": "seat", "id": seat_id, "position": cushion, "points": points, "valid": true,
		"distance": origin.distance_to(cushion)}

func _landing_destination(hit: Dictionary) -> Vector3:
	if hit.kind not in ["floor", "riser"]: return Vector3.INF
	var point: Vector3 = hit.position
	if hit.kind == "floor" and _valid_destination(point): return point
	for candidate in _movement.landing_candidates(point, float(hit.get("floor_y", point.y))):
		if not _snap_segment_clear(point, candidate): continue
		if _valid_destination(candidate): return candidate
	# Floor under or between chairs: land in the row passage nearest the aim.
	var tries := 0
	for candidate in _movement.chair_landing_candidates(point):
		if _valid_destination(candidate): return candidate
		tries += 1
		if tries >= CHAIR_LANDING_TRIES: break
	return Vector3.INF

func _snap_segment_clear(source: Vector3, target: Vector3) -> bool:
	# A tiny adjustment may move out of a clearance margin, but never cross actual
	# chair/wall/rail geometry. Check the entire standing column along the offset.
	var low: Vector2i = _movement._hash_key(source.min(target))
	var high: Vector2i = _movement._hash_key(source.max(target))
	var checked := {}
	var direction := target - source
	var distance := direction.length()
	if distance < .00001: return true
	direction /= distance
	var height := maxf(Locomotion.EYE_HEIGHT + Locomotion.HEAD_CLEARANCE, _camera.position.y + Locomotion.HEAD_CLEARANCE)
	for x in range(low.x, high.x + 1):
		for z in range(low.y, high.y + 1):
			for index in _movement._collider_hash.get(Vector2i(x, z), []):
				if checked.has(index): continue
				checked[index] = true
				var box: AABB = _movement._colliders[index]
				var minimum := box.position - Vector3.UP * height
				var maximum := box.end - Vector3.UP * .03
				var d := _ray_box(source, direction, minimum, maximum)
				if d >= 0 and d <= distance: return false
	return true

func _valid_destination(point: Vector3) -> bool:
	var standing: Vector3 = _movement._standing_at(point, .04)
	if not standing.is_finite(): return false
	var height := maxf(Locomotion.EYE_HEIGHT + Locomotion.HEAD_CLEARANCE, _camera.position.y + Locomotion.HEAD_CLEARANCE)
	if _movement._body_blocked(standing, standing.y + .03, standing.y + height): return false
	if _manifest.has("room") and standing.y + height > float(_manifest.room.height): return false
	var source: Vector3 = _movement.eye_position - Vector3.UP * Locomotion.EYE_HEIGHT
	return _movement._reachable(source, standing)

func pointer_press(hand: String, origin: Vector3, direction: Vector3) -> bool:
	if hand.is_empty() or not _capture_hand.is_empty():
		return false
	if not active or interaction != "move": return false
	_capture_hand = hand
	_capture = {"aiming": true}
	update_pointer(hand, origin, direction)
	return true

func pointer_release(hand: String, origin: Vector3, direction: Vector3, valid: bool) -> bool:
	if _capture_hand != hand or _capture.is_empty(): return false
	var target := _pointer_target(origin, direction) if valid else {}
	_capture = {}; _capture_hand = ""
	hide_pointer(hand)
	if target.get("kind", "") == "seat":
		# Sitting ends free movement: the view settles facing the screen.
		take_seat(str(target.id))
		return true
	if target.get("valid", false) and _valid_destination(target.position):
		if _movement.teleport_floor(target.position):
			_movement.yaw = _head_yaw()
			suspend()
			var previous := _rig.global_transform
			_align_head(_movement.eye_position, _movement.yaw)
			_report_carried(previous)
			changed.emit()
	return true


func cancel_pointer(hand: String) -> void:
	hide_pointer(hand)
	if _capture_hand == hand:
		_capture = {}
		_capture_hand = ""


func update_pointer(hand: String, origin: Vector3, direction: Vector3, valid: bool = true) -> void:
	if not valid or hand.is_empty() or hand != _capture_hand:
		cancel_pointer(hand); return
	var hit := _pointer_target(origin, direction)
	if hit.is_empty(): hide_pointer(hand); return
	if hit.get("kind", "") == "seat" and _capture.get("feedback_id", "") != hit.id:
		var now := Time.get_ticks_msec()
		if now - int(_capture.get("feedback_at", -1000)) >= 180:
			_capture["feedback_at"] = now
			seat_hovered.emit(hand)
		_capture["feedback_id"] = hit.id
	var visual := _pointer_visual(hand)
	var pointer: Node3D = visual.root
	pointer.global_transform = Transform3D.IDENTITY
	var material: StandardMaterial3D = visual.material
	material.albedo_color = Color(1.0, .78, .25) if hit.kind == "seat" else Color(.35, .95, .68) if hit.valid else Color(1, .18, .12)
	visual.floor.position = Vector3(hit.position) + Vector3.UP * SeatTargets.MARKER_LIFT
	# A seat target shows a wider ring on the cushion: release to sit.
	visual.floor.scale = Vector3.ONE * (1.35 if hit.kind == "seat" else 1.0)
	visual.floor.visible = hit.kind != "miss"
	visual.seat.position = hit.position
	visual.seat.visible = hit.kind == "seat"
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var points: PackedVector3Array = hit.points
	for index in range(1, points.size()):
		var a := points[index - 1]; var b := points[index]
		var side := (b - a).cross(_camera.global_position - (a + b) * .5).normalized() * .008
		if side.length_squared() < .000001: side = Vector3.RIGHT * .008
		for vertex in [a - side, a + side, b + side, a - side, b + side, b - side]: mesh.surface_add_vertex(vertex)
	mesh.surface_end()
	visual.arc.mesh = mesh
	pointer.visible = true

func _pointer_target(origin: Vector3, direction: Vector3, now: int = -1) -> Dictionary:
	if now < 0: now = Time.get_ticks_msec()
	var held := str(_capture.get("target_id", "")) if now - int(_capture.get("confirmed_at", -1000)) <= SeatTargets.HOLD_MS else ""
	# Revalidate the current ray, including blockers, even during the brief hold.
	var hit := ray_hit(origin, direction, held)
	if hit.get("kind", "") == "seat":
		_capture["target_id"] = hit.id
		if not hit.get("retained", false): _capture["confirmed_at"] = now
	else:
		_capture.erase("target_id"); _capture.erase("confirmed_at")
	return hit

func hide_pointer(hand: String) -> void:
	if _pointer_visuals.has(hand):
		var pointer: Node3D = _pointer_visuals[hand].root
		pointer.visible = false


func _pointer_visual(hand: String) -> Dictionary:
	if _pointer_visuals.has(hand):
		return _pointer_visuals[hand]
	var pointer := Node3D.new()
	pointer.name = "CinemaPointer_%s" % hand.validate_node_name()
	pointer.visible = false
	add_child(pointer)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.35, 0.95, 0.68)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var arc := MeshInstance3D.new()
	arc.name = "TeleportArc"; arc.material_override = material
	arc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pointer.add_child(arc)
	var floor_ring := MeshInstance3D.new()
	floor_ring.name = "FloorRing"
	var ring := TorusMesh.new()
	ring.inner_radius = 0.18
	ring.outer_radius = 0.21
	ring.rings = 24
	ring.ring_segments = 6
	floor_ring.mesh = ring
	floor_ring.material_override = material
	floor_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pointer.add_child(floor_ring)
	# A compact chair outline distinguishes sitting from the circular floor target.
	var seat_outline := MeshInstance3D.new()
	seat_outline.name = "SeatOutline"
	var outline := ImmediateMesh.new()
	outline.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var corners := [Vector3(-.38, .04, -.30), Vector3(.38, .04, -.30), Vector3(.38, .04, .30),
		Vector3(-.38, .04, .30), Vector3(-.38, .75, .30), Vector3(.38, .75, .30)]
	for edge in [[0, 1], [1, 2], [2, 3], [3, 0], [3, 4], [4, 5], [5, 2]]:
		var a: Vector3 = corners[edge[0]]; var b: Vector3 = corners[edge[1]]
		var side := (b - a).cross(Vector3.UP if a.y == b.y and a.y < .1 else Vector3.FORWARD).normalized() * .012
		for vertex in [a - side, a + side, b + side, a - side, b + side, b - side]: outline.surface_add_vertex(vertex)
	outline.surface_end()
	seat_outline.mesh = outline; seat_outline.material_override = material
	seat_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pointer.add_child(seat_outline)
	var visual := {"root": pointer, "floor": floor_ring, "arc": arc, "seat": seat_outline, "material": material}
	_pointer_visuals[hand] = visual
	return visual


func suspend() -> void:
	_capture = {}
	_capture_hand = ""
	_sticks_waiting_for_neutral = true
	for hand in _pointer_visuals:
		hide_pointer(str(hand))
	if _movement:
		_movement.suspend()


func snapshot() -> Dictionary:
	return {"hall": hall_id, "ready": is_ready, "loading": loading, "error": error, "selected": selected, "active": active,
		"interaction": interaction, "seat": str(_movement.selected_seat) if _movement else "",
		"screen": _manifest.get("screen", {}).duplicate(true), "capture_hand": _capture_hand,
		"navigation_ms": int(_movement.navigation_prepare_ms) if _movement else 0}


## Preflight the manifest before retiring the previous hall. A failed model
## or navigation load reopens that hall without touching playback or settings.
func switch_hall(id: String, seat: String) -> bool:
	if loading or id == hall_id or (id not in Halls.PUBLIC and id != Halls.VHS): return false
	var data := Halls.manifest(id)
	if not Description.new()._validate_manifest(data).is_empty() or not Halls.ready_to_load(id): return false
	if not seat.is_empty() and not data.seats.any(func(item): return item.id == seat): return false
	if is_ready:
		_fallback_hall = hall_id
		_fallback_seat = _saved_seat_id()
	_release_hall()
	hall_id = id
	saved_seat = seat
	_load_hall(data)
	return loading

func _release_hall() -> void:
	if _thread:
		_thread.wait_to_finish()
		_thread = null
	suspend()
	is_ready = false
	_update_active()
	if is_instance_valid(_model): _model.free()
	_model = null
	_projector = null
	_vhs_counter = null
	_light_materials.clear()
	_prints.clear()
	_covered_prints.clear()
	_movement = null
	_manifest = {}
	_requested_model = false
	interaction = "watch"

func set_wall_art(index: int) -> void:
	wall_art = index if index in [0, 1, 2] else 1
	if hall_id != Halls.VHS or not _model: return
	_prints.clear()
	# Both movie posters share a single atlas. Keep a small margin at its seam.
	var texture: Texture2D
	if wall_art:
		texture = load(Halls.path(hall_id, "drama.png" if wall_art == 1 else "sci_fi.png"))
	for side in ["ArtLeft", "ArtRight"]:
		var print_node := _model.find_child(side, true, false) as MeshInstance3D
		if not print_node: continue
		print_node.visible = texture != null and not _covered_prints.has(side)
		if not texture:
			print_node.material_override = null
			continue
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_texture = texture
		mat.uv1_scale = Vector3(.49, .98, 1)
		mat.uv1_offset = Vector3(.005 if side == "ArtLeft" else .505, .01, 0)
		print_node.material_override = mat
		_prints.append(mat)
	_tint_prints()

func cover_prints(occupied: Dictionary) -> void:
	if hall_id != Halls.VHS or not _model or _covered_prints == occupied: return
	_covered_prints = occupied
	for side in ["ArtLeft", "ArtRight"]:
		var panel := _model.find_child(side, true, false) as MeshInstance3D
		if panel: panel.visible = panel.material_override != null and not occupied.has(side)

func print_brightness() -> float:
	return lerpf(.22, .85, _light_mix)

func _tint_prints() -> void:
	var level := print_brightness()
	for mat in _prints:
		mat.albedo_color = Color(.96 * level, .82 * level, .71 * level)

func _begin_loading() -> void:
	_load_hall(Halls.manifest(hall_id))

func _load_hall(data: Dictionary) -> void:
	if not Feature.enabled(): return
	loading = true
	error = ""
	var validation := Description.new()._validate_manifest(data)
	if not validation.is_empty():
		_fail(validation)
		return
	_manifest = data
	_model_path = Halls.path(hall_id, "cinema.glb")
	_light_path = Halls.path(hall_id, "cinema_light.jpg")
	_off_path = Halls.path(hall_id, "cinema_light_off.jpg")
	_screen_path = Halls.path(hall_id, "cinema_screen_light.jpg")
	_detail_path = Halls.path(hall_id, Description.SEAT_DETAIL_NAME)
	if not ResourceLoader.exists(_detail_path): _detail_path = ""
	_near_paths.clear()
	if NearSeats.suits() and not _detail_path.is_empty():
		var wanted: Array[String] = [Halls.path(hall_id, NearSeats.SURROUNDINGS), NearSeats.GRAIN]
		if hall_id == Halls.VHS: for part in Description.VHS_PROP_DETAIL.values(): wanted.append(Halls.path(hall_id, part))
		else: wanted.append(Halls.path(hall_id, NearSeats.MODEL))
		if wanted.all(func(path): return ResourceLoader.exists(path)): _near_paths = wanted
	elif hall_id == Halls.VHS:
		for part in Description.VHS_PROP_DETAIL.values(): _near_paths.append(Halls.path(hall_id, part))
	var status := ResourceLoader.load_threaded_request(_model_path, "PackedScene")
	if status != OK:
		_fail("Cinema model unavailable (%s)" % error_string(status))
		return
	_requested_model = true
	# Both independent bakes are required before presenting the room.
	ResourceLoader.load_threaded_request(_light_path, "Texture2D")
	ResourceLoader.load_threaded_request(_off_path, "Texture2D")
	ResourceLoader.load_threaded_request(_screen_path, "Texture2D")
	if not _detail_path.is_empty(): ResourceLoader.load_threaded_request(_detail_path, "Texture2D")
	for path in _near_paths: ResourceLoader.load_threaded_request(path)
	_thread = Thread.new()
	status = _thread.start(_prepare_movement.bind(_manifest.duplicate(true)))
	if status != OK:
		_thread = null
		_fail("Cinema navigation unavailable (%s)" % error_string(status))
		return
	set_process(true)


func _prepare_movement(manifest: Dictionary) -> RefCounted:
	var movement := Locomotion.new()
	movement.configure(manifest)
	return movement


func set_lighting(mode: String, playing: bool) -> void:
	light_mode = mode if mode in ["auto", "on", "off"] else "auto"
	_playing = playing
	for entry in _light_materials:
		if entry.material.shader == Description.PICTURE_TUBE_SHADER: entry.material.set_shader_parameter("picture_on", 1.0 if playing else 0.0)
	lights_on = light_mode == "on" or (light_mode == "auto" and not playing)
	_update_light_target()

## The booth follows the picture independently of the house-light switch and delay.
func set_projecting(enabled: bool) -> void:
	var target := 1.0 if enabled else 0.0
	if target == _projection_target: return
	_projection_target = target
	set_process(true)

func set_viewing_brightness(value: String, preview: bool = false) -> void:
	var normalized := value if VIEWING_LIGHT_LEVELS.has(value) else "low"
	var changed := viewing_brightness != normalized or _viewing_preview != preview
	viewing_brightness = normalized
	_viewing_preview = preview
	_update_light_target()
	# A setting click previews the actual baked lighting in the same frame,
	# including with no movie open or with a manual house-light override.
	if preview and changed:
		_light_mix = _light_target
		_apply_lighting()

func _update_light_target() -> void:
	if _viewing_preview: _light_target = float(VIEWING_LIGHT_LEVELS[viewing_brightness])
	elif lights_on: _light_target = 1.0
	elif light_mode == "auto": _light_target = float(VIEWING_LIGHT_LEVELS[viewing_brightness])
	# Off is off: the lamps under the steps and the exits are all that stays, film or no film. The lounge has neither.
	else: _light_target = OFF_IDLE_LEVEL if hall_id == Halls.VHS and not _playing else 0.0
	if not is_equal_approx(_light_mix, _light_target): set_process(true)

## The cassette lounge is one chair and its room; its own model is the finely built one.
func _lounge_surfaces(chair: Texture2D) -> Dictionary:
	if hall_id != Halls.VHS or _near_paths.is_empty() or not chair: return {}
	var parts := _near_paths.map(func(path): return ResourceLoader.load_threaded_get(path))
	if parts.any(func(part): return part == null): return {}
	var names := Description.VHS_PROP_DETAIL.keys()
	var result := {}
	for index in names.size(): result[names[index]] = parts[parts.size() - names.size() + index]
	if parts.size() == names.size(): return result
	var eye: Array = _manifest.spawn.eye_position
	result.merge({"SeatDual": chair, "surroundings": parts[0], "grain": parts[1], "eye": Vector3(eye[0], eye[1], eye[2]), "open": 1.0})
	return result

func _add_near_seats() -> void:
	_near_seats = null
	if _near_paths.is_empty() or hall_id == Halls.VHS: return
	var parts := _near_paths.map(func(path): return ResourceLoader.load_threaded_get(path))
	var light: Variant = JSON.parse_string(FileAccess.get_file_as_string(Halls.path(hall_id, NearSeats.LIGHT)))
	var ordinary: ShaderMaterial
	for node in _model.find_children("Seats_*", "MeshInstance3D", true, false):
		var material := node.get_active_material(0) as ShaderMaterial
		if material and material.shader == Description.NEAR_SEAT_SHADER: ordinary = material; break
	if parts.any(func(part): return part == null) or not light is Dictionary: return
	var seats := NearSeats.new()
	if seats.setup(_manifest, parts[2], light, ordinary, parts[0], parts[1], _camera):
		_near_seats = seats
		_model.add_child(seats)
	else: seats.free()

func _prepare_light_materials() -> void:
	_light_materials.clear()
	_projector = null
	_vhs_counter = null
	_counter_seconds = 0
	decor_base_triangles = 0
	var seen := {}
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		if hall_id == Halls.VHS:
			decor_base_triangles += preload("res://scripts/scene_import/scene_import_audit.gd").mesh_triangles(node.mesh)
		for index in node.mesh.get_surface_count():
			var material := node.get_active_material(index) as ShaderMaterial
			if material and material.shader == Description.VHS_COUNTER_SHADER:
				_vhs_counter = material
				continue
			if material and material.shader == Description.PROJECTOR_SHADER:
				_projector = material
				_projector.set_shader_parameter("projection", _projection)
				continue
			if not material or material.shader not in [Description.SURFACE_SHADER, Description.METAL_SHADER, Description.SEAT_SHADER, Description.NEAR_SEAT_SHADER, NearSeats.SHADER, Description.NEAR_PROP_SHADER, Description.FIXTURE_SHADER, Description.PICTURE_TUBE_SHADER, Description.VHS_PROP_SHADER]: continue
			if seen.has(material.get_instance_id()): continue
			seen[material.get_instance_id()] = true
			if material.shader in [Description.VHS_PROP_SHADER, Description.NEAR_PROP_SHADER]:
				_model.add_child(preload("res://scripts/environments/vhs_wall_clock.gd").new(material))
			if material.shader == Description.PICTURE_TUBE_SHADER: material.set_shader_parameter("picture_on", 1.0 if _playing else 0.0)
			_light_materials.append({"material": material})
	if _near_seats:
		for material in _near_seats.materials: _light_materials.append({"material": material})
	_hang_idle_screen()
	_apply_lighting()
	# A paused picture may never produce another colour sample after a switch.
	_apply_film_light()

func _hang_idle_screen() -> void:
	_idle_screen = null
	if hall_id == Halls.VHS: return # A set that is off is black.
	var screen: Dictionary = _manifest.screen
	var quad := QuadMesh.new(); quad.size = Vector2(screen.width, screen.height)
	var sheet := ArrayMesh.new(); sheet.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, quad.get_mesh_arrays())
	_idle_screen = MeshInstance3D.new(); _idle_screen.name = "IdleScreen"; _idle_screen.mesh = sheet
	_idle_screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new(); material.shader = IDLE_SCREEN_SHADER
	_idle_screen.material_override = material
	# Just proud of the baked backing, 6 cm behind the picture's plane.
	_idle_screen.position = Vector3(screen.position[0], screen.position[1], screen.position[2] - 0.045)
	_model.add_child(_idle_screen)

## The cloth stays while a film plays: around a picture that does not fill the screen it is the same
## cloth with the lamps down, never a sudden black.
func _apply_idle_screen() -> void:
	if is_instance_valid(_idle_screen): _idle_screen.material_override.set_shader_parameter("level", _light_mix)

## Segments A–G follow the rim clockwise from the top, then the middle bar.
const VFD_DIGITS := [0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f]

static func _vfd_pair(number: int) -> int:
	@warning_ignore("integer_division")
	return VFD_DIGITS[number / 10] | (VFD_DIGITS[number % 10] << 7)

func set_vhs_position(position_ms: int) -> void:
	if not _vhs_counter: return
	@warning_ignore("integer_division")
	var seconds := clampi(position_ms / 1000, 0, 99 * 3600 + 3599)
	if seconds == _counter_seconds: return
	_counter_seconds = seconds
	@warning_ignore("integer_division")
	var digits := Vector3i(_vfd_pair(seconds / 3600), _vfd_pair(seconds / 60 % 60), _vfd_pair(seconds % 60))
	_vhs_counter.set_shader_parameter("digits", digits)

func _apply_lighting() -> void:
	_tint_prints()
	_apply_idle_screen()
	for entry in _light_materials:
		entry.material.set_shader_parameter("cinema_light_mix", _light_mix)

## Debug A/B of the hall's shading cost: 0 normal, 1 without sRGB conversions, 2 flat colour.
func set_debug_shader_probe(value: int) -> void:
	for entry in _light_materials:
		if entry.material.shader != Description.FIXTURE_SHADER: entry.material.set_shader_parameter("debug_probe", value)

## Keep the original sample so switching levels while paused never compounds the gain.
func set_screen_light(strength: float) -> void:
	screen_light = strength
	_apply_film_light()

## Film colours (linear, normalised) for the left, centre and right screen strips.
func set_film_light(colors: Array) -> void:
	if colors.size() < 3: return
	film_light = colors.duplicate()
	_apply_film_light()

func _apply_film_light() -> void:
	# The walls' film map has its own, finer range (SCREEN_LIGHT_SCALE in tools/cinema);
	# chairs and props carry theirs in the vertices at the common scale.
	var range_gain := float(_manifest.get("screen_light_scale", LIGHT_SCALE)) / LIGHT_SCALE
	var share: float = FILM_SHARE.get(hall_id, 1.0)
	var glow := Color.BLACK
	for color: Color in film_light: glow += color / 3.0
	if is_instance_valid(_idle_screen):
		_idle_screen.material_override.set_shader_parameter("film_glow", Vector3(glow.r, glow.g, glow.b) * screen_light * SCREEN_GLOW)
	for entry in _light_materials:
		if entry.material.shader == Description.FIXTURE_SHADER:
			# Lamp shades in the lounge would otherwise stand as black cut-outs before a lit wall.
			if entry.material.get_shader_parameter("shade_span") != null:
				entry.material.set_shader_parameter("film_wash", Vector3(glow.r, glow.g, glow.b) * screen_light * SHADE_WASH)
			continue
		var gain := screen_light * (range_gain if entry.material.shader in [Description.SURFACE_SHADER, Description.METAL_SHADER] else 1.0) * share
		for index in 3:
			var color: Color = film_light[index]
			entry.material.set_shader_parameter(FILM_UNIFORMS[index], Vector3(color.r, color.g, color.b) * gain)
		if entry.material.shader == Description.SURFACE_SHADER:
			# The big halls have it in their screen map, shaded (FILM_GLOW in tools/cinema/light_atlas.py).
			entry.material.set_shader_parameter("room_glow", minf(ROOM_GLOW / (range_gain * LIGHT_SCALE), 0.09) / share if hall_id == Halls.VHS else 0.0)

func _process(_delta: float) -> void:
	if _projection != _projection_target:
		_projection = move_toward(_projection, _projection_target, _delta * 3.0)
	if not is_equal_approx(_light_mix, _light_target):
		_light_mix = move_toward(_light_mix, _light_target, _delta * 0.7)
		_apply_lighting()
	if _thread and not _thread.is_alive():
		_movement = _thread.wait_to_finish()
		_thread = null
		if not _movement or not _movement.navigation_ready:
			_fail("Cinema navigation could not be prepared")
			return
	if loading and _requested_model and not is_instance_valid(_model):
		var status := ResourceLoader.load_threaded_get_status(_model_path)
		var light_status := ResourceLoader.load_threaded_get_status(_light_path)
		var off_status := ResourceLoader.load_threaded_get_status(_off_path)
		var screen_status := ResourceLoader.load_threaded_get_status(_screen_path)
		if light_status in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE] or off_status in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE]:
			_fail("Cinema lighting could not be loaded"); return
		var lights_loaded := light_status == ResourceLoader.THREAD_LOAD_LOADED and off_status == ResourceLoader.THREAD_LOAD_LOADED
		var detail_status := ResourceLoader.load_threaded_get_status(_detail_path) if not _detail_path.is_empty() else ResourceLoader.THREAD_LOAD_FAILED
		if status == ResourceLoader.THREAD_LOAD_LOADED and lights_loaded and screen_status != ResourceLoader.THREAD_LOAD_IN_PROGRESS \
				and detail_status != ResourceLoader.THREAD_LOAD_IN_PROGRESS \
				and not _near_paths.any(func(path): return ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS):
			var light := ResourceLoader.load_threaded_get(_light_path) as Texture2D
			var light_off := ResourceLoader.load_threaded_get(_off_path) as Texture2D
			# Without the screen map the hall still works, lit by its house states only.
			var screen: Texture2D = null
			if screen_status == ResourceLoader.THREAD_LOAD_LOADED:
				screen = ResourceLoader.load_threaded_get(_screen_path) as Texture2D
			var packed := ResourceLoader.load_threaded_get(_model_path) as PackedScene
			if not packed:
				_fail("Cinema model contains no scene")
				return
			_model = packed.instantiate() as Node3D
			if not _model:
				_fail("Cinema model contains no 3D root")
				return
			_model.name = hall_id.to_pascal_case()
			_normalize_vertex_materials(_model)
			Description.follow_seat_detail(_model, Description.SEAT_DETAIL_FAR if NearSeats.suits() else Description.SEAT_DETAIL_RANGE, _camera)
			Description.apply_baked_surfaces(_model, light, light_off, screen, hall_id)
			var detail: Texture2D = null
			if detail_status == ResourceLoader.THREAD_LOAD_LOADED: detail = ResourceLoader.load_threaded_get(_detail_path) as Texture2D
			Description.apply_seat_lighting(_model, hall_id, _manifest.screen, detail, _lounge_surfaces(detail))
			if hall_id == Halls.VHS: set_wall_art(wall_art)
			_add_near_seats()
			_prepare_light_materials()
			_model.visible = false
			add_child(_model)
			ShaderWarmup.cover(_model, "cinema" if hall_id == Halls.GRAND else hall_id)
		elif status in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE]:
			_fail("Cinema model could not be loaded")
	if loading and _model and _movement:
		_fallback_hall = ""
		loading = false
		is_ready = true
		_restore_saved_seat()
		_update_active()
		changed.emit()
	if active and not _position_applied:
		_update_active()
	_watch_tracking()
	if not loading and not _thread and is_equal_approx(_light_mix, _light_target) and _projection == _projection_target \
			and (_position_applied or not active) and not _seated():
		set_process(false)


func _restore_original_rig() -> void:
	_level_rig_basis = null
	var previous := _rig.global_transform if is_instance_valid(_rig) else Transform3D.IDENTITY
	var moved := _has_original_rig and is_instance_valid(_rig)
	if moved: _rig.global_transform = _original_rig
	_has_original_rig = false; _position_applied = false
	if moved: _report_carried(previous)

func _update_active() -> void:
	active = Feature.enabled() and selected and _presented and is_ready and is_instance_valid(_rig) and is_instance_valid(_camera)
	if _model:
		_model.visible = active
	if not active:
		# Playback may stop outside the hall. Never show the previous lamp on re-entry.
		_projection_target = 0.0
		if _projection != 0.0: _projection = 0.0
		suspend()
		_restore_original_rig()
		return
	if not _has_original_rig:
		_original_rig = _rig.global_transform
		_has_original_rig = true
	if not _position_applied:
		# Before the headset reports a pose the camera sits at the rig origin; seating
		# it then lifts the viewer by their whole real head height once tracking starts.
		if not _head_tracked():
			set_process(true)
			return
		var previous := _rig.global_transform
		if _seated(): _align_seat(_movement.eye_position, _movement.yaw)
		else: _align_head(_movement.eye_position, _movement.yaw)
		_position_applied = true
		_watch_seat()
		_report_carried(previous)


## The scene carried the viewer: a seat, a step, a stick turn, in or out of it. Whatever they keep around
## them (pages, windows, panels) has to come along, or it stays behind at the seat they left. Not for
## recentring or a tracking jump: those put the head back where the surroundings already are.
func _report_carried(previous: Transform3D) -> void:
	if not previous.is_equal_approx(_rig.global_transform):
		view_relocated.emit(previous, _rig.global_transform)


## True on desktop and in tests (no running XR interface), or once the headset
## reports a tracked head pose.
static func _head_tracked() -> bool:
	var xr := XRServer.primary_interface
	if xr == null or not xr.is_initialized():
		return true
	var head := XRServer.get_tracker("head") as XRPositionalTracker
	if not head or not head.has_pose("default"):
		return false
	var pose := head.get_pose("default")
	return pose.has_tracking_data and pose.tracking_confidence != XRPose.XR_TRACKING_CONFIDENCE_NONE


func _fail(message: String) -> void:
	if not _fallback_hall.is_empty() or hall_id != Halls.GRAND:
		push_warning("%s: %s" % [hall_id, message])
		_release_hall()
		hall_id = _fallback_hall if not _fallback_hall.is_empty() else Halls.GRAND
		saved_seat = _fallback_seat
		_fallback_hall = ""
		_begin_loading()
		return
	error = message
	loading = false
	is_ready = false
	_update_active()
	set_process(_thread != null)
	changed.emit()


func _exit_tree() -> void:
	suspend()
	if _thread and _thread.is_started():
		_thread.wait_to_finish()
		_thread = null
	if _has_original_rig and is_instance_valid(_rig) and _rig.is_inside_tree():
		_rig.global_transform = _original_rig


func _align_head(position: Vector3, heading: float) -> void:
	if not is_instance_valid(_rig) or not is_instance_valid(_camera):
		return
	# Solve heading in the physical horizontal plane before reapplying seat
	# pitch. Walking also takes this path and keeps the level basis.
	if _level_rig_basis != null:
		_rig.global_basis = _level_rig_basis
		_level_rig_basis = null
	_rotate_around_head(wrapf(heading - _head_yaw(), -PI, PI))
	_rig.global_position += position - _camera.global_position


func _rotate_around_head(angle: float) -> void:
	var head := _camera.global_position
	var rotation := Basis(Vector3.UP, angle)
	var transform := _rig.global_transform
	transform.origin = head + rotation * (transform.origin - head)
	transform.basis = rotation * transform.basis
	_rig.global_transform = transform


func _head_yaw() -> float:
	var forward := -SeatPlacement.upright(_camera.global_basis).z
	return atan2(-forward.x, -forward.z)


func _nearest_collider(origin: Vector3, direction: Vector3) -> Dictionary:
	var closest: Dictionary = {}
	for collider in _manifest.get("colliders", []):
		if not str(_movement.selected_seat).is_empty() and str(collider.get("id", "")).begins_with("seat_%s_" % _movement.selected_seat):
			continue
		var distance := _ray_box(origin, direction, _vector(collider.min), _vector(collider.max))
		if distance >= 0 and (closest.is_empty() or distance < float(closest.distance)):
			closest = {"id": str(collider.get("id", "")), "distance": distance}
	# Stepped platforms are floor support in navigation, but their solid visual
	# risers also occlude controller rays. Otherwise an aisle ray could select a
	# chair through the floor of the next tier.
	for area in _manifest.get("walkable", []):
		var minimum := _vector(area.min)
		var maximum := _vector(area.max)
		minimum.y = minf(0.0, float(area.height) - 0.08)
		maximum.y = float(area.height)
		var distance := _ray_box(origin, direction, minimum, maximum)
		if distance >= 0 and (closest.is_empty() or distance < float(closest.distance)):
			closest = {"id": "floor_%s" % area.get("id", ""), "distance": distance}
	return closest


func _ray_box(origin: Vector3, direction: Vector3, minimum: Vector3, maximum: Vector3) -> float:
	var near := 0.0
	var far := MAX_RAY_DISTANCE
	for axis in 3:
		if absf(direction[axis]) < 0.00001:
			if origin[axis] < minimum[axis] or origin[axis] > maximum[axis]:
				return -1.0
			continue
		var first := (minimum[axis] - origin[axis]) / direction[axis]
		var last := (maximum[axis] - origin[axis]) / direction[axis]
		near = maxf(near, minf(first, last))
		far = minf(far, maxf(first, last))
		if near > far:
			return -1.0
	return near if far >= 0.0 and near <= MAX_RAY_DISTANCE else -1.0


func _normalize_vertex_materials(node: Node) -> void:
	if node is MeshInstance3D and node.mesh:
		for index in node.mesh.get_surface_count():
			var material := node.mesh.surface_get_material(index) as StandardMaterial3D
			var arrays: Array = node.mesh.surface_get_arrays(index)
			if material and not material.vertex_color_use_as_albedo and arrays[Mesh.ARRAY_COLOR] != null and not arrays[Mesh.ARRAY_COLOR].is_empty():
				var normalized := material.duplicate() as StandardMaterial3D
				normalized.vertex_color_use_as_albedo = true
				node.set_surface_override_material(index, normalized)
	for child in node.get_children():
		_normalize_vertex_materials(child)


func _vector(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	return Vector3(float(value[0]), float(value[1]), float(value[2]))
