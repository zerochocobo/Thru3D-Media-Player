extends RefCounted
## G8PZNGBV, 6CZA84EU: "the menu shakes now and then", and nothing in the log told a head pose that jumped
## from a menu that was moved. A minute with a menu open says which of the two happened, and how far;
## a steady minute says nothing. Numbers only.

const MINUTE := 60.0
## A change of the head's own movement between two frames that no neck makes: 15 mm is over 1 m/s gained in one
## frame at 72 Hz, 2 degrees is over 140 degrees a second.
const HEAD_STEP := 0.015
const HEAD_TURN := 2.0
## A still menu does not move at all; anything the eye could see counts.
const MENU_STEP := 0.001
const MENU_TURN := 0.1

var _head: Variant = null
var _step: Variant = null
var _turn := Vector3.ZERO
var _usual := 0.0
var _menu: Node3D = null
var _place := Transform3D()
var _minute := _fresh()

static func _fresh() -> Dictionary:
	return {"seconds": 0.0, "head_jumps": 0, "max_head_mm": 0, "max_head_degrees": 0.0, "head_lost": 0,
		"menu_moves": 0, "max_menu_mm": 0, "max_menu_degrees": 0.0}

## One call per frame. menu: the open menu, or null; handled: the viewer is dragging it; following: it moves with
## the head on purpose, so its place is measured from the head. Returns the details of an unsteady minute, or {}.
func tick(delta: float, head: Variant, menu: Node3D, handled: bool, following: bool) -> Dictionary:
	if menu == null:
		_head = null; _step = null; _menu = null
		return {}
	_minute.seconds += delta
	_watch_head(delta, head)
	_watch_menu(menu, head, handled, following)
	if _minute.seconds < MINUTE: return {}
	var minute := _minute
	_minute = _fresh()
	if minute.head_jumps + minute.head_lost + minute.menu_moves == 0: return {}
	minute.erase("seconds")
	return minute

func _watch_head(delta: float, head: Variant) -> void:
	if head == null:
		if _head != null: _minute.head_lost += 1
		_head = null; _step = null
		return
	# A late frame covers two frames' movement: neither it nor the next one says anything about the head.
	var even := _usual > 0.0 and delta < _usual * 1.4 and delta > _usual * 0.6
	_usual = delta if _usual <= 0.0 else lerpf(_usual, delta, 0.05)
	var step: Variant = null
	var turn := Vector3.ZERO
	if _head != null and even:
		step = head.origin - _head.origin
		var turned := Quaternion(head.basis * _head.basis.inverse()).normalized()
		turn = turned.get_axis() * rad_to_deg(wrapf(turned.get_angle(), -PI, PI)) if turned.get_angle() > 0.00001 else Vector3.ZERO
		if _step != null:
			var moved: float = (step - _step).length()
			var swung := (turn - _turn).length()
			if moved > HEAD_STEP or swung > HEAD_TURN:
				_minute.head_jumps += 1
				_minute.max_head_mm = maxi(_minute.max_head_mm, roundi(moved * 1000.0))
				_minute.max_head_degrees = maxf(_minute.max_head_degrees, snappedf(swung, 0.1))
	_head = head; _step = step; _turn = turn

func _watch_menu(menu: Node3D, head: Variant, handled: bool, following: bool) -> void:
	if handled or (following and head == null):
		_menu = null
		return
	var place := Transform3D(menu.global_basis.orthonormalized(), menu.global_position)
	if following: place = head.affine_inverse() * place
	if menu == _menu:
		var moved := place.origin.distance_to(_place.origin)
		var swung := rad_to_deg(Quaternion(place.basis).angle_to(Quaternion(_place.basis)))
		if moved > MENU_STEP or swung > MENU_TURN:
			_minute.menu_moves += 1
			_minute.max_menu_mm = maxi(_minute.max_menu_mm, roundi(moved * 1000.0))
			_minute.max_menu_degrees = maxf(_minute.max_menu_degrees, snappedf(swung, 0.1))
	_menu = menu; _place = place
