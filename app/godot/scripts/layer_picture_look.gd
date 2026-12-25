extends RefCounted
## For the exported log: whether the picture handed to a compositor layer was black.
##
## The system never says what became of a layer. When a viewer reports black pages or videos, a bright
## picture here means the application did its part and the display did not show it; a black one points back
## at the page or the decoder. A few looks at a tiny copy of the producer's last frame, taken off the frame
## thread, each written as two numbers; nothing of the picture itself is kept.
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
## Milliseconds of showing at which to look. A look that saw a picture is the last one: films open in black.
const AT_MS := [3000, 15000, 60000]
const SIZE := 8
const TIMEOUT_MS := 2000
## The brightest channel of a picture that is not black; HDMI-range black and noise stay below.
const BLACK := 24

## A page or sign-in page: the Surface it draws into. [owner] is the node whose [layer] is on show.
class Page extends RefCounted:
	static var _copier: JavaClass
	var owner: Node
	func _init(node: Node) -> void: owner = node
	func ask() -> int:
		if OS.get_name() != "Android": return 0
		if _copier == null:
			_copier = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.LayerThumbnail")
			if JavaClassWrapper.get_exception(): _copier = null
		var layer: RefCounted = owner.layer
		var surface: Object = layer.input_surface() if _copier and layer and layer.has_method("input_surface") else null
		if surface == null: return 0
		var request := int(_copier.lookSurface(surface, layer.pixels.x, layer.pixels.y, SIZE, SIZE))
		return 0 if JavaClassWrapper.get_exception() else request
	func state(request: int) -> String: return str(_copier.surfaceState(request))
	func take(request: int) -> PackedByteArray: return _copier.takeSurface(request)
	func cancel(request: int) -> void: _copier.cancelSurface(request)

## A video the decoder writes straight onto the layer.
class Film extends RefCounted:
	var platform: Object
	var pair := {}
	func ask() -> int:
		if not PlatformMethods.supports(platform, "request_mpv_layer_thumbnail") or pair.is_empty(): return 0
		return platform.request_mpv_layer_thumbnail(int(pair.get("session_id", 0)), int(pair.get("width", 0)), int(pair.get("height", 0)), 0,
			PackedFloat32Array([0, 0, 1, 1]), SIZE, SIZE, true)
	func state(request: int) -> String: return str(platform.get_mpv_layer_thumbnail_state(request))
	func take(request: int) -> PackedByteArray: return platform.take_mpv_layer_thumbnail(request)
	func cancel(request: int) -> void: platform.cancel_mpv_layer_snapshot(request)

var what := ""
var _key: Variant = null
var _shown_ms := 0
var _last_ms := -1
var _looks := 0
var _request := 0
var _asked_ms := 0
var _source: RefCounted

func _init(name: String) -> void: what = name

## Every frame. [key] names what is on show (a page's layer, a film's session): another one starts over.
## [shown] is whether its layer is submitted; only that time counts.
func tick(now_ms: int, key: Variant, shown: bool, source: RefCounted) -> void:
	if key != _key:
		stop()
		_key = key; _shown_ms = 0; _looks = 0; _last_ms = -1
	if _request != 0: _poll(now_ms)
	if not shown:
		_last_ms = -1
		return
	# A sleep or a long hitch is not time on show.
	if _last_ms >= 0: _shown_ms += mini(now_ms - _last_ms, 250)
	_last_ms = now_ms
	if _request != 0 or _looks >= AT_MS.size() or _shown_ms < AT_MS[_looks]: return
	_looks += 1
	_source = source
	_request = source.ask()
	_asked_ms = now_ms
	if _request <= 0:
		_request = 0
		_write("not_asked")

## The Surface is about to go: give up on the look under way.
func stop() -> void:
	if _request != 0 and _source: _source.cancel(_request)
	_request = 0
	_source = null

func _poll(now_ms: int) -> void:
	var state: String = _source.state(_request)
	if state == "pending":
		if now_ms - _asked_ms < TIMEOUT_MS: return
		stop()
		_write("timeout")
		return
	var pixels: PackedByteArray = _source.take(_request) if state == "ready" else PackedByteArray()
	_request = 0
	_source = null
	if state != "ready" or pixels.size() != SIZE * SIZE * 4:
		_write(state if state != "ready" else "size")
		return
	var light := brightness(pixels)
	if light.y >= BLACK: _looks = AT_MS.size()
	_write("ready mean=%d max=%d %s" % [light.x, light.y, "picture" if light.y >= BLACK else "black"])

## Mean and highest value over the colour channels of RGBA8 [pixels].
static func brightness(pixels: PackedByteArray) -> Vector2i:
	var total := 0
	var highest := 0
	for i in range(0, pixels.size(), 4):
		for channel in 3:
			total += pixels[i + channel]
			highest = maxi(highest, pixels[i + channel])
	return Vector2i(roundi(total / maxf(1.0, pixels.size() * 0.75)), highest)

func _write(result: String) -> void:
	DiagnosticLog.trail("layer.picture", "%s at=%ds %s" % [what, _shown_ms / 1000, result])
