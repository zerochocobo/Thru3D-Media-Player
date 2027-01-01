extends RefCounted
## What the hands hold down of the keys a VR controller lacks: the row under the picture, and the PS5's
## two keys in the stream menu. A key is down until its trigger is let go. On the touchpad a short pull
## presses the side it points at, a longer one keeps that pressed, and a drag is a swipe: without a press,
## unless it starts from one that is kept.
const TOUCHPAD := 14
const KEY := 13 # kinds of pc_input
const FINGER := 15
const POINTS := Vector2(1919,1078)
## A finger resting this long presses.
const HOLD_MS := 300
## The squeeze of the trigger moves the ray. What it moves at first is no swipe yet, nor is less than this.
const SQUEEZE_MS := 60
const SLIP := .014
## A hand that keeps a press is not as still.
const SLIP_PRESSED := .028
## Where a swipe starts at the edge, it still has room to go on that way.
const ROOM := Rect2(.3,.3,.4,.4)
var _send: Callable
## By hand: the key, where it is ("menu", "target"), and for the touchpad how the pull goes on.
var held := {}
## Where the finger is on the touchpad, 0..1 from its upper left corner.
var finger := Vector2.INF

func _init(send: Callable) -> void:
	_send = send

func holds(hand: String) -> bool: return held.has(hand)

func press(hand: String, key: int, menu: Node3D, target: int, at := Vector2(.5,.5), now := Time.get_ticks_msec()) -> void:
	if key == TOUCHPAD and held.values().any(func(other): return other.key == TOUCHPAD): return
	release(hand)
	held[hand] = {"key":key,"menu":menu,"target":target,"from":at,"side":at,"since":now,"swipe":false,"down":key != TOUCHPAD}
	if key != TOUCHPAD: _send.call(KEY,key,1)

func _touch(at: Vector2) -> void:
	var before := Vector2i((finger*POINTS).round()) if finger.is_finite() else Vector2i(-1,-1)
	finger = at.clamp(Vector2.ZERO,Vector2.ONE)
	var point := Vector2i((finger*POINTS).round())
	if point != before: _send.call(FINGER,point.x,point.y)

func _lift() -> void:
	finger = Vector2.INF
	_send.call(FINGER,-1,0)

## Once a frame. [param aim] gives this hand's place on a button and the button's size, or an empty array
## when either is gone; then the key is let go, and a pull that has not become anything stays nothing.
func follow(aim: Callable, now := Time.get_ticks_msec()) -> void:
	for hand in held.keys():
		var key: Dictionary = held[hand]
		var place: Array = aim.call(hand,key)
		if place.is_empty():
			cancel(hand)
			continue
		if key.key != TOUCHPAD: continue
		var at: Vector2 = place[0]
		if not key.swipe and at.is_finite():
			if now-key.since < SQUEEZE_MS: key.from = at
			elif ((at-key.from)*place[1]).length() > (SLIP_PRESSED if key.down else SLIP):
				key.swipe = true
				key.start = key.side if key.down else key.from.clamp(ROOM.position,ROOM.end)
				key.from = at # the finger sets out from here, without a jump
				_touch(key.start)
		if key.swipe:
			if at.is_finite() and (key.start+at-key.from).clamp(Vector2.ZERO,Vector2.ONE) != finger: _touch(key.start+at-key.from)
		elif not key.down and now-key.since >= HOLD_MS: _press_side(key)

func _press_side(key: Dictionary) -> void:
	key.down = true
	_touch(key.side)
	_send.call(KEY,TOUCHPAD,1)

func release(hand: String) -> void:
	if not held.has(hand): return
	var key: Dictionary = held[hand]
	if not key.down and not key.swipe: _press_side(key)
	cancel(hand)

func cancel(hand: String) -> void:
	if not held.has(hand): return
	var key: Dictionary = held[hand]
	held.erase(hand)
	if key.down: _send.call(KEY,key.key,0)
	if key.key == TOUCHPAD and (key.down or key.swipe): _lift()

func clear() -> void:
	for hand in held.keys(): cancel(hand)
