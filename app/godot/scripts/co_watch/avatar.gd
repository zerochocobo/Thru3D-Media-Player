extends Node3D
## Another person in a co-watch room: the default figure (a rounded head with a dark visor, a body
## below it that turns with the head, and two mitten hands) in that person's colour, the name above,
## moved by the poses that arrive. Poses are shown about 100 ms late and blended between, so a
## jittery network does not make the figure jump. It fades when its head comes close to yours.

const People := preload("res://scripts/co_watch/people.gd")

const DELAY := 0.1
const KEEP := 1.0
## The body hangs below the head and follows its turn, not its nod.
const NECK := 0.14
const BODY_HEIGHT := 0.5
const TURN_RATE := 6.0

var person_name := ""
var colour := People.COLOURS[0]
## The viewer's own head, in the same frame, for the fade.
var viewer_head := Vector3(0, -100, 0)

var _poses: Array[Dictionary] = []
var _head: Node3D
var _body: Node3D
var _hands: Array[Node3D] = []
var _label: Label3D
var _materials: Array[StandardMaterial3D] = []
var _body_yaw := 0.0
var _faded := 1.0
var _speaking: MeshInstance3D


func _init(given_name := "", seat := 0) -> void:
	person_name = People.clean_name(given_name)
	colour = People.COLOURS[clampi(seat, 0, People.COLOURS.size() - 1)]
	var skin := _material(colour)
	var dark := _material(Color(0.06, 0.07, 0.09))
	var light := _material(Color(1, 1, 1))
	light.emission_enabled = true
	light.emission = Color(0.85, 0.95, 1.0)
	_head = Node3D.new()
	_head.name = "Head"
	add_child(_head)
	var skull := MeshInstance3D.new()
	var round := SphereMesh.new()
	round.radius = 0.12
	round.height = 0.25
	round.radial_segments = 20
	round.rings = 10
	skull.mesh = round
	skull.material_override = skin
	_head.add_child(skull)
	var visor := MeshInstance3D.new()
	var band := CapsuleMesh.new()
	band.radius = 0.055
	band.height = 0.2
	band.radial_segments = 16
	visor.mesh = band
	visor.material_override = dark
	visor.rotation = Vector3(0, 0, PI / 2)
	visor.position = Vector3(0, 0.01, -0.085)
	visor.scale = Vector3(1, 1, 0.7)
	_head.add_child(visor)
	for side in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var dot := SphereMesh.new()
		dot.radius = 0.014
		dot.height = 0.028
		dot.radial_segments = 8
		dot.rings = 4
		eye.mesh = dot
		eye.material_override = light
		eye.position = Vector3(side * 0.04, 0.015, -0.123)
		_head.add_child(eye)
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var torso := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.15
	capsule.height = BODY_HEIGHT
	capsule.radial_segments = 16
	capsule.rings = 6
	torso.mesh = capsule
	torso.material_override = skin
	torso.position = Vector3(0, -BODY_HEIGHT * 0.5, 0)
	torso.scale = Vector3(1.15, 1, 0.7)
	_body.add_child(torso)
	for index in 2:
		var hand := MeshInstance3D.new()
		var mitten := SphereMesh.new()
		mitten.radius = 0.045
		mitten.height = 0.1
		mitten.radial_segments = 12
		mitten.rings = 6
		hand.mesh = mitten
		hand.material_override = skin
		hand.scale = Vector3(0.8, 0.55, 1.1)
		hand.name = "LeftHand" if index == 0 else "RightHand"
		hand.visible = false
		add_child(hand)
		_hands.append(hand)
	_label = Label3D.new()
	_label.text = person_name
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.pixel_size = 0.0012
	_label.font_size = 48
	_label.outline_size = 10
	_label.modulate = Color(1, 1, 1)
	_label.outline_modulate = Color(0, 0, 0, 0.8)
	_label.no_depth_test = false
	_label.position = Vector3(0, 0.24, 0)
	_head.add_child(_label)
	# Speaking: a ring of the person's colour under the name, lit while their voice is heard.
	_speaking = MeshInstance3D.new()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.05
	ring.outer_radius = 0.06
	_speaking.mesh = ring
	var glow := _material(colour)
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_speaking.material_override = glow
	_speaking.position = Vector3(0, 0.17, 0)
	_speaking.visible = false
	_speaking.name = "Speaking"
	_head.add_child(_speaking)
	visible = false


func _material(albedo: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = albedo
	material.roughness = 0.6
	_materials.append(material)
	return material


## A pose as it arrived, at the local time it arrived (seconds).
func push(pose: Dictionary, at: float) -> void:
	if not pose.get("head") is Transform3D:
		return
	_poses.append({"at": at, "head": pose.head, "left": pose.get("left"), "right": pose.get("right")})
	while _poses.size() > 2 and at - float(_poses[0].at) > KEEP:
		_poses.pop_front()


func _process(delta: float) -> void:
	show_at(Time.get_ticks_msec() / 1000.0, delta)


## Places the figure as it was DELAY seconds before now.
func show_at(now: float, delta: float) -> void:
	if _poses.is_empty():
		visible = false
		return
	visible = true
	var when := now - DELAY
	var before: Dictionary = _poses[0]
	var after: Dictionary = _poses[0]
	for pose in _poses:
		if float(pose.at) <= when:
			before = pose
			after = pose
		else:
			after = pose
			break
	var span := float(after.at) - float(before.at)
	var weight := clampf((when - float(before.at)) / span, 0.0, 1.0) if span > 0.0 else 1.0
	var head: Transform3D = (before.head as Transform3D).interpolate_with(after.head, weight)
	_head.transform = head
	var forward := -head.basis.z
	var yaw := atan2(-forward.x, -forward.z) if Vector2(forward.x, forward.z).length() > 0.05 else _body_yaw
	_body_yaw = lerp_angle(_body_yaw, yaw, clampf(delta * TURN_RATE, 0.0, 1.0)) if delta > 0.0 else yaw
	_body.transform = Transform3D(Basis(Vector3.UP, _body_yaw), head.origin + Vector3(0, -NECK, 0))
	for index in 2:
		var key := "left" if index == 0 else "right"
		var a: Variant = before.get(key)
		var b: Variant = after.get(key)
		_hands[index].visible = a is Transform3D or b is Transform3D
		if a is Transform3D and b is Transform3D:
			_hands[index].transform = (a as Transform3D).interpolate_with(b, weight)
		elif b is Transform3D:
			_hands[index].transform = b
		elif a is Transform3D:
			_hands[index].transform = a
	_set_fade(People.fade(head.origin.distance_to(viewer_head)))


func head_position() -> Vector3:
	return _head.position


## Where this person's voice comes from.
func head_node() -> Node3D:
	return _head


func set_speaking(on: bool) -> void:
	if _speaking and _speaking.visible != on:
		_speaking.visible = on


func _set_fade(value: float) -> void:
	if is_equal_approx(value, _faded):
		return
	_faded = value
	for material in _materials:
		material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if value >= 1.0 else BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color.a = value
	_label.modulate.a = value
	_label.outline_modulate.a = 0.8 * value
