extends RefCounted
## Plays faster only while the viewer keeps a bound key down; letting go returns to the speed
## chosen in the menu. The held speed is never saved as the viewer's own.
const ACTION := "speed_hold"
const KEY := "hold_speed"
const RATES := [1.5, 2.0, 3.0]
const DEFAULT := 2.0
## A pushed stick reports every frame. Missing for this long means it is back at the centre.
const STICK_GAP_MS := 120
const AXES := ["stick_left", "stick_right", "stick_up", "stick_down"]

var hand := ""
## The key and its modifiers; the hold lasts while every one of them is down.
var inputs: Array = []
var stick := false
var uri := ""
var base := 1.0
var rate := DEFAULT
var refreshed_ms := 0
## Hands seen with both keys of the default combination down and the stick at rest.
var _ready := {}

static func normalize(value: Variant) -> float:
	if not (value is int or value is float) or not is_finite(float(value)): return DEFAULT
	for candidate in RATES:
		if is_equal_approx(float(value), candidate): return candidate
	return DEFAULT

static func load_rate(settings: ConfigFile) -> float:
	return normalize(settings.get_value("video", KEY, DEFAULT))

static func label(value: float) -> String:
	return ("%.1f×" if not is_equal_approx(value, roundf(value)) else "%.0f×") % value

func active() -> bool: return not uri.is_empty()

## The keys down on [from] that make up this action's binding there: its modifiers and its own key.
static func held_inputs(bindings: Array, from: String, down: Dictionary) -> Array:
	var best: Array = []
	for binding in bindings:
		if binding.hand != from or not (down.has(binding.input) or binding.input in AXES): continue
		if not binding.modifiers.all(func(modifier): return down.has(modifier)): continue
		var keys: Array = binding.modifiers + [binding.input]
		# A pressed key beats a stick direction, which this cannot see; then the longer combination.
		if best.is_empty() or (best[-1] in AXES and binding.input not in AXES) \
			or ((best[-1] in AXES) == (binding.input in AXES) and keys.size() > best.size()): best = keys
	return best

static func available(video: Node3D) -> bool:
	return video != null and not video.local_uri.is_empty() and video.media.accepts(video.media.session_id) and video.requested_play \
		and video.media.state != "ended" and video.cast_allows("playback_speed") and not video.captures.status().recording and video.get("reversing") != true

## The default combination: true while [stick] is pushed up after resting with both keys down. A stick
## already pushed when the second key came was doing something else.
func pushed(from: String, up: Vector2, both_down: bool) -> bool:
	if not both_down or not up.is_finite():
		_ready.erase(from); return false
	if active() and stick and from == hand: return up.y >= 0.3
	if up.length() < 0.3:
		_ready[from] = true; return false
	if up.y < absf(up.x): _ready.erase(from)
	return _ready.has(from)

## A stick still pushed. The other hand's key changes nothing while one hand holds the speed.
func refresh(from: String, now: int) -> void:
	if from == hand: refreshed_ms = now

## `held` are the keys that started it. A film already as fast has nothing to gain.
func begin(video: Node3D, from: String, held: Array, value: float, now: int) -> bool:
	if active() or held.is_empty() or not available(video) or video.playback_speed >= value - 0.001: return false
	base = video.playback_speed
	if not video.set_playback_speed(value, false): return false
	hand = from; inputs = held.duplicate(); rate = value; uri = video.local_uri; refreshed_ms = now
	stick = held.any(func(input): return input in AXES)
	return true

## `down`: the keys that hand holds now.
func tick(video: Node3D, down: Dictionary, now: int) -> void:
	if not active(): return
	if kept(down, now) and video != null and video.local_uri == uri and video.requested_play: return
	finish(video)

## Every key that started it is still down.
func kept(down: Dictionary, now: int) -> bool:
	return inputs.all(func(input): return input in AXES or down.has(input)) and not (stick and now - refreshed_ms > STICK_GAP_MS)

func finish(video: Node3D) -> void:
	if not active(): return
	# Another film opens at the viewer's own speed, and a speed chosen meanwhile in the menu stays.
	if video != null and video.local_uri == uri and is_equal_approx(video.playback_speed, rate):
		video.set_playback_speed(base, false)
	clear()

func clear() -> void:
	hand = ""; inputs = []; stick = false; uri = ""
