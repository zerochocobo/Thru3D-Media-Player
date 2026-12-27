extends RefCounted
## The compositor layers of the video and of web pages. Godot accepts layer providers only before the
## XR session runs, and the launch scene starts the session long before the player exists: it registers
## them here and the player picks them up (video_layer.gd, web_browser_layer.gd).

class Video extends OpenXRExtensionWrapper:
	const ORDER := -32 # beneath overlays, ordered PiP pairs, menus (-6..-3), then projection
	## Read by Godot's frame end. Android runs Godot's frame and rendering on one thread.
	var count := 0
	var addresses := PackedInt64Array()
	var orders := PackedInt32Array()
	var debug_order := 0 # debug builds: a positive order draws the layers over the eye buffers
	func _get_composition_layer_count() -> int:
		return count
	func _get_composition_layer(index: int) -> int:
		return addresses[index] if index >= 0 and index < count else 0
	func _get_composition_layer_order(index: int) -> int:
		if debug_order != 0: return debug_order
		return orders[index] if index >= 0 and index < orders.size() else ORDER

class Web extends OpenXRExtensionWrapper:
	const IMMERSIVE_ORDER := 100 # over the eye buffers and every menu
	var entries := {}
	var frame: Array = []
	## A website in VR (web_vr.gd): gives the address of its two eyes, 0 while it has none. They replace the pages.
	var immersive := Callable()
	var picture := 0
	func _get_composition_layer_count() -> int:
		picture = immersive.call() if immersive.is_valid() else 0
		frame = [[picture, IMMERSIVE_ORDER]] if picture != 0 else entries.values()
		return frame.size()
	func _get_composition_layer(index: int) -> int: return frame[index][0]
	func _get_composition_layer_order(index: int) -> int: return frame[index][1]

static var _video: Video
static var _web: Web

## Before the session begins, for a player that comes later.
static func register(api: Object) -> void:
	if not _video: _video = _registered(api, Video)
	if not _web: _web = _registered(api, Web)

## The provider registered earlier, or one registered now; null once the session runs without one.
static func take_video(api: Object) -> Video:
	var taken: Video = _video if _video else _registered(api, Video)
	_video = null
	return taken

static func take_web(api: Object) -> Web:
	var taken: Web = _web if _web else _registered(api, Web)
	_web = null
	return taken

static func _registered(api: Object, kind: GDScript) -> OpenXRExtensionWrapper:
	if api.is_running(): return null
	var provider: OpenXRExtensionWrapper = kind.new()
	api.register_composition_layer_provider(provider)
	return provider
