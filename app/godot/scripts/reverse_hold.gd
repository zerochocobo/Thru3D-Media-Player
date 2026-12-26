extends "res://scripts/speed_hold.gd"
## Plays backwards only while the viewer keeps a bound key down (reverse_playback.gd): the same rules for keys and
## sticks as holding to speed up, whose default combination is the same one pushed the other way.
const REVERSE := "reverse_hold"
## Hands whose next push of the default combination is a new one.
var _fresh := {}

static func offered(video: Node3D) -> bool:
	var reverse: Variant = video.get("reverse") if video != null else null
	return reverse != null and not reverse.active and reverse.available()

func begin_backwards(video: Node3D, from: String, held: Array, now: int) -> bool:
	if active() or held.is_empty() or not offered(video) or not video.reverse.start(true): return false
	hand = from; inputs = held.duplicate(); uri = video.local_uri; refreshed_ms = now
	stick = held.any(func(input): return input in AXES)
	return true

## True once for each push of the default combination, whether or not the film can take it.
func asked(from: String, down: Vector2, both_down: bool) -> bool:
	if not both_down or not down.is_finite():
		_fresh.erase(from); return false
	if down.length() < 0.3:
		_fresh[from] = true; return false
	return down.y >= absf(down.x) and _fresh.erase(from)

func tick(video: Node3D, down: Dictionary, now: int) -> void:
	if not active(): return
	if kept(down, now) and video != null and video.local_uri == uri and video.reverse.active: return
	finish(video)

func finish(video: Node3D) -> void:
	if not active(): return
	clear()
	if video != null: video.reverse.release()
