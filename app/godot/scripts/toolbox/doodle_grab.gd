extends RefCounted
## Apply the model viewer's one-hand offset and two-hand midpoint transform
## to an editable drawing, without creating a second model in the scene.
const LEFT := "left_hand"
const RIGHT := "right_hand"
var held := {}
var _pair := {}
var _frame := Transform3D.IDENTITY

func active() -> bool:
	return not held.is_empty()

func begin(hand: String, input: String, pose: Transform3D, space: RefCounted) -> void:
	if held.has(hand): return
	if held.is_empty():
		_frame = space.frame
		space.grip(pose)
	held[hand] = {"input":input, "pose":pose}
	if held.size() == 2: _anchor(space)

func release(hand: String, space: RefCounted) -> void:
	if not held.erase(hand): return
	_pair.clear()
	# Rebase from the last accepted sample so either hand can keep moving.
	if held.size() == 1: space.grip(held.values()[0].pose)

func clear() -> void:
	held.clear()
	_pair.clear()

func _anchor(space: RefCounted) -> void:
	var left: Vector3 = held[LEFT].pose.origin
	var right: Vector3 = held[RIGHT].pose.origin
	var apart := left.distance_to(right)
	if apart < .06 * XRServer.world_scale: return
	_pair = {"middle":(left + right) * .5, "apart":apart, "axis":(right-left)/apart, "start":space.world()}

func follow(space: RefCounted, sample: Callable) -> void:
	if not space.ready or not _frame.is_equal_approx(space.frame):
		clear()
		return
	for hand in held.keys():
		var at: Variant = sample.call(hand, held[hand].input)
		if not at is Transform3D or not at.is_finite() or at.origin.distance_to(held[hand].pose.origin) > .25 * XRServer.world_scale:
			release(hand, space)
			return
		held[hand].pose = at
	if held.size() == 1:
		space.drag(held.values()[0].pose)
		return
	if _pair.is_empty():
		_anchor(space)
		return
	var left: Vector3 = held[LEFT].pose.origin
	var right: Vector3 = held[RIGHT].pose.origin
	var across := right - left
	var apart := across.length()
	if apart < .04 * XRServer.world_scale:
		_pair.clear()
		return
	var start: Transform3D = _pair.start
	var size := start.basis.get_scale().x / XRServer.world_scale
	var factor := clampf(size * apart / float(_pair.apart), .05, 20.) / size
	var turn := Basis(Quaternion(_pair.axis, across / apart))
	var pivot := (left + right) * .5
	var origin: Vector3 = pivot + turn * (start.origin - _pair.middle) * factor
	space.local = space.frame.affine_inverse() * Transform3D(turn * start.basis * factor, origin)
