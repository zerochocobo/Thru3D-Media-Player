extends RefCounted
## A drawing is in metres. Only the instance, never the model, has a place.
var app: Node
var key := ""
var frame := Transform3D.IDENTITY
var local := Transform3D.IDENTITY
var ready := false
var moving := false
var adjusting := false
var _host: Object
var _previous := ""
var _grip := Transform3D.IDENTITY
var _offset := Transform3D.IDENTITY
var _neutral := true

func _init(owner: Node) -> void:
	app = owner

func reset() -> void:
	stop_motion()
	key = ""
	local = Transform3D.IDENTITY
	ready = false
	adjusting = false

func _place() -> String:
	var decor: Variant = app.scene_decor
	var scenes: Variant = app.scene_import
	if scenes and not scenes.pending_id.is_empty(): return ""
	if app.scenery.global_background_pending(): return ""
	var place: String = decor.place if decor else ""
	if place.begins_with("scene:"):
		var root: Variant = scenes.space() if scenes else null
		if not root is Transform3D or place != "scene:" + scenes.active_id: return ""
		frame = root
		return place
	if app._cinema_scene_active():
		var env: Variant = app.cinema_environment
		if not env._position_applied: return ""
		frame = env.global_transform
		if env == app.beach_environment: return "private_beach"
		return "vhs_cinema" if env.hall_id == "vhs_cinema" else "hall:" + env.hall_id
	if app._cottage_presented:
		if not app.cottage or not app.cottage.aligned or not app.cottage.visible: return ""
		frame = app.cottage.room.global_transform
		return "attic:" + str(app.cottage.style)
	if app._cabin_presented:
		if not app._cabin_aligned or not app.christmas_cabin: return ""
		frame = app.christmas_cabin.global_transform
		return "christmas_cabin"
	if place == "?" or place == "vhs_cinema": return ""
	frame = app.xr_origin.global_transform
	return place

func sync() -> String:
	var current := _place()
	ready = not current.is_empty() and frame.is_finite() and frame.basis.determinant() > 0
	if not ready: return ""
	if key.is_empty(): key = current
	ready = key == current
	return current

func can_place() -> bool:
	return ready and app.scene_decor != null and app.scene_decor.place == key and app.get("room_scene_locked") != true and app.room_scene_allows()

func world() -> Transform3D:
	return frame * local

func start(head: Transform3D, tip: Vector3) -> void:
	local = frame.affine_inverse() * Transform3D(head.basis.orthonormalized().scaled(Vector3.ONE * XRServer.world_scale), tip)

func bring(head: Transform3D, center: Vector3) -> void:
	start(head, head.origin - head.basis.z * (.6 * XRServer.world_scale))
	local = local.translated_local(-center)

func resize(center: Vector3, factor: float) -> void:
	var at := local * center
	var scale := world().basis.get_scale().x / XRServer.world_scale
	var change := clampf(scale * factor, .05, 20.0) / scale
	local.basis = local.basis.scaled(Vector3.ONE * change)
	local.origin = at - local.basis * center

func grip(pose: Transform3D) -> void:
	_grip = pose
	_offset = pose.affine_inverse() * world()

func drag(pose: Transform3D) -> void:
	_grip = pose
	local = frame.affine_inverse() * pose * _offset

func sticks(hand: String, head: Transform3D, center: Vector3, delta: float) -> bool:
	var left: Vector2 = app._stick(app.left_controller)
	var right: Vector2 = app._stick(app.right_controller)
	if not left.is_finite() or not right.is_finite(): return false
	var stick := left if left.length_squared() > right.length_squared() else right
	if stick.length() < .18: _neutral = false
	if _neutral or stick.length() < .22: return false
	if absf(stick.y) > absf(stick.x):
		var shift := -head.basis.z * (stick.y * minf(delta, .05) * XRServer.world_scale)
		local.origin += frame.basis.inverse() * shift
	else:
		resize(center, exp(stick.x * minf(delta, .05)))
	if not hand.is_empty(): grip(_grip)
	return true

func can_move() -> bool:
	return ready and app._move_host() != null and app.room_scene_allows()

func start_motion() -> bool:
	if not can_move(): return false
	var host: Object = app._move_host()
	var before: String = host.interaction
	if not host.set_interaction("move"): return false
	_host = host
	_previous = before
	moving = true
	adjusting = false
	pause()
	return true

func pause() -> void:
	_neutral = true
	app._suspend_cinema_move_stick()
	if is_instance_valid(_host): _host.suspend()

func stop_motion() -> void:
	pause()
	# Getting up in a hall clears the selected seat. Switching to watch here
	# would freeze the viewer in the aisle and remove the return-to-seat action.
	# The beach also needs move to preserve its original lounger / watch spot.
	# Drawing already gates all locomotion through allows_motion().
	if is_instance_valid(_host) and _host == app.scene_import and _host == app._move_host() \
			and _previous != "move" and _host.interaction == "move":
		_host.set_interaction(_previous)
	moving = false
	_host = null

func fly() -> bool:
	return moving and _host == app.scene_import and _host.motion.mode == "fly"

func move(delta: float, held: bool) -> void:
	if not can_move() or _host != app._move_host() or _host.interaction != "move":
		stop_motion()
		return
	var left: Vector2 = app._stick(app.left_controller)
	if held and fly(): left = Vector2(0, 1)
	app._process_cinema_move_stick(left, app._stick(app.right_controller), delta)
	# Imported locomotion moves the room itself. Use that frame for this draw.
	sync()
