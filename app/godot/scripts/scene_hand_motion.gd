extends RefCounted
## One pinch owns either the menu tap, the scene's landing arc, or the flight stick.
## HandPointer remains responsible for pinch edges, including re-arming after loss.
const SeatPlacement := preload("res://scripts/seat_placement.gd")
const Indicator := preload("res://scripts/hand_lock_indicator.gd")
const Motion := preload("res://scripts/scene_import/scene_import_motion.gd")
const HOLD := 0.30
const DEAD_ZONE := 0.04
const FULL_SPEED := 0.15
const TURN_DISTANCE := 0.08
const CANCEL_RADIUS := 0.38

var hand := ""
var host: Node
var flying := false
var aiming := false
var stick := Vector2.ZERO
var _elapsed := 0.0
var gaze_aim := false
var _origin := Vector3.ZERO
var _point_key := ""
var _level := Basis.IDENTITY
var _axis := ""
var _scale := 1.0
var _indicator: Node3D
var _dot: MeshInstance3D

func begin(scene: Node, side: String, fly: bool, eyes: bool, input: Dictionary, head: Transform3D, scale: float) -> void:
	host = scene
	hand = side
	flying = fly
	gaze_aim = eyes and not fly
	_elapsed = 0.0
	_scale = scale
	_level = SeatPlacement.upright(head.basis)
	_axis = ""
	# A tracked palm is steadier than the closing fingertips. Never switch between
	# the two mid-pinch: their offset alone could start a flight.
	_point_key = "reference_position" if input.get("reference_position") is Vector3 else "position"
	var point: Variant = input.get(_point_key)
	if point is Vector3 and point.is_finite(): _origin = point
	else: _point_key = ""

func cancel() -> void:
	if aiming and is_instance_valid(host): host.cancel_pointer(hand)
	if is_instance_valid(_indicator): _indicator.hide()
	host = null
	hand = ""
	aiming = false
	gaze_aim = false
	flying = false
	stick = Vector2.ZERO

## True only for an actual tap. An invalid sample can leave HandPointer.down set
## for menu continuity, but must never continue travel or commit a landing.
func update(input: Dictionary, head: Transform3D, ray: Variant, floor_y: float, delta: float) -> bool:
	var released: bool = input.get("released", false)
	if input.get("source") != "hand" or input.get("cancelled", false) or not input.get("sample_valid", false) \
			or not input.get("tracked", false) or ray == null or not (released or input.get("down", false)):
		cancel()
		return false
	_elapsed += maxf(delta, 0.0)
	if released:
		var tap := _elapsed < HOLD
		if aiming:
			var aim := _landing_ray(ray, head, floor_y)
			if not aim.is_empty():
				aiming = false
				host.pointer_release(hand, aim[0], aim[1], true)
		cancel()
		return tap
	if flying and not _point_key.is_empty():
		var point: Variant = input.get(_point_key)
		if not point is Vector3 or not point.is_finite():
			cancel()
			return false
		if _elapsed >= HOLD: _fly(point, head)
	if not flying and _elapsed >= HOLD:
		var aim := _landing_ray(ray, head, floor_y)
		if aim.is_empty():
			if aiming: host.cancel_pointer(hand)
			aiming = false
		elif aiming:
			host.update_pointer(hand, aim[0], aim[1], true)
		else:
			aiming = host.pointer_press(hand, aim[0], aim[1])
	return false

func _landing_ray(ray: Array, head: Transform3D, floor_y: float) -> Array:
	var start: Vector3 = ray[0]
	var direction: Vector3 = ray[1]
	var feet := Vector3(head.origin.x, floor_y, head.origin.z)
	if gaze_aim and direction.y >= -0.001: return []
	if direction.y < -0.001:
		var target := start + direction * ((floor_y - start.y) / direction.y)
		if target.distance_to(feet) < CANCEL_RADIUS * _scale: return []
		if gaze_aim:
			# Aim the normal 8.5 m/s throw at the gazed point on level ground.
			# Starting below the eyes keeps the ribbon out of the near plane.
			start -= Vector3.UP * 0.25 * _scale
			var offset := target - start
			var flat := Vector3(offset.x, 0, offset.z)
			var speed2 := Motion.ARC_SPEED * Motion.ARC_SPEED
			# At and beyond maximum range keep the longest throw. Looking further
			# towards the horizon must not pull the landing back towards the viewer.
			var reach := sqrt(maxf(0.0, speed2 * (speed2 - 19.6 * offset.y))) / 9.8
			flat = flat.limit_length(reach)
			var discriminant := speed2 * speed2 - 9.8 * (9.8 * flat.length_squared() + 2.0 * offset.y * speed2)
			var rise := (speed2 - sqrt(maxf(0.0, discriminant))) / 9.8
			direction = (flat + Vector3.UP * rise).normalized()
	return [start, direction]

func _fly(point: Vector3, head: Transform3D) -> void:
	# Turning one's head steers the existing flight code, never changes throttle.
	var travel := _level.inverse() * (point - _origin) / _scale
	var side := travel.x
	var push := -travel.z
	if _axis.is_empty():
		if absf(side) > absf(push):
			if absf(side) >= TURN_DISTANCE:
				_axis = "turn"
				stick = Vector2(signf(side), 0)
		elif absf(push) > DEAD_ZONE:
			_axis = "travel"
	if _axis == "travel":
		var speed := clampf((absf(push) - DEAD_ZONE) / (FULL_SPEED - DEAD_ZONE), 0.0, 1.0)
		# SceneImportMotion will remove the physical stick's dead zone.
		stick = Vector2(0, signf(push) * lerpf(Motion.DEADZONE, 1.0, speed)) if speed > 0.0 else Vector2.ZERO
	_show_stick(point, head)

func _show_stick(point: Vector3, head: Transform3D) -> void:
	if not host.is_inside_tree(): return
	if not is_instance_valid(_indicator):
		_indicator = Node3D.new()
		_indicator.name = "HandFlightStick"
		_indicator.top_level = true
		host.add_child(_indicator)
		var ring := Indicator.make_ring(_indicator, 0.062)
		ring.material_override.set_shader_parameter("progress", 1.0)
		_dot = MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.0045
		sphere.height = 0.009
		_dot.mesh = sphere
		_dot.material_override = Indicator.flat_material(Color.WHITE)
		_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_indicator.add_child(_dot)
	_indicator.global_transform = Transform3D(head.basis.scaled(Vector3.ONE * _scale), point + head.basis.y * 0.075 * _scale)
	_dot.position = Vector3(stick.x, stick.y, 0.0) * 0.026
	_indicator.show()
