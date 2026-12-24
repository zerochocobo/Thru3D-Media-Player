extends "res://scripts/disc_menu.gd"
## The shared menu, asking the disc's own reader (disc.gd) instead of a headset plugin.
var _video: WeakRef

func _init(video: Node) -> void:
	_video = weakref(video)

func _reader() -> Object:
	var video: Node = _video.get_ref()
	return video._dvd if video else null

## A choice that could not be opened does not stop the next one.
func handoff(titles: Array, now_ms: int) -> Dictionary:
	if handed_off and state.get("menu",false): handed_off = false
	return super.handoff(titles,now_ms)

func poll(_platform: Object, now_ms: int) -> bool: return super.poll(_reader(),now_ms)
func point(_platform: Object, uv: Vector2, now_ms: int) -> void: super.point(_reader(),uv,now_ms)
func top_menu(_platform: Object) -> bool: return super.top_menu(_reader())
func activate(_platform: Object, uv: Vector2) -> bool: return super.activate(_reader(),uv)
