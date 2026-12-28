extends RefCounted
## A VR picture larger than the viewer decodes, at its own resolution on the compositor. The plugin
## (PhotoDetail.kt) compresses the original in the background into one to four pictures. This decides
## when it may, hands them to the GPU a little per frame, and tells the layer how they lie.
## The decoded picture stays in its own slot: it shows until all parts are there and whenever they cannot.
## A fisheye photo is drawn in the eye buffers, the compositor having no shape for its lens circles. Its
## parts are the eyes turned into equirect ones, so they depend on the lens and the layout chosen.
const Geometry := preload("res://scripts/video_geometry.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const DWELL_MS := 700 # leafing through pictures starts nothing
const POLL_MS := 200
const UPLOAD_US := 1500
const GAIN := 1.15 # PhotoDetail.GAIN: less than this more is not worth the memory
var platform: Object
var layer: RefCounted # video_layer.gd
## {"across", "down", "part": Vector2i} once every part can be shown, else empty.
var layout := {}
var _token := 0
var _request := 0
var _refused := 0 # the displayed picture that cannot have it: never asked twice
var _session := 0 # a new XR session has destroyed the parts
var _lens := Vector3i.ZERO # degrees, eyes across and down; zero for any other projection
var _refused_lens := Vector3i.ZERO
var _since_ms := 0
var _poll_ms := 0
var _uploading := false

## Pixels of the picture on show.
func size() -> Vector2i:
	return Vector2i(int(layout.across), int(layout.down)) * layout.part if not layout.is_empty() else Vector2i.ZERO

func busy() -> bool: return _token > 0 and layout.is_empty()

static func lens(photo: Node3D) -> Vector3i:
	if photo.geometry != Geometry.Geometry.FISHEYE: return Vector3i.ZERO
	return Vector3i(photo.fisheye_fov, 2 if photo.stereo_sbs and not photo.top_bottom else 1, 2 if photo.stereo_sbs and photo.top_bottom else 1)

## The original has more than the picture on show, and nothing of ours changes its pixels.
func wanted(photo: Node3D) -> bool:
	var fisheye: bool = photo.geometry == Geometry.Geometry.FISHEYE
	if photo.loading or photo._display_request <= 0 or (photo._full_image == null and not fisheye) or photo._size.x < 1.0 \
		or photo.geometry not in [Geometry.Geometry.HALF_EQUIRECT, Geometry.Geometry.EQUIRECT_360, Geometry.Geometry.FISHEYE]: return false
	if photo.depth_requested or photo.depth_enabled or photo.portrait_requested or photo.spatial_requested or photo.animation.available() \
		or photo.autoplay.enabled or photo.active_mirror() != Vector2i.ZERO: return false
	# A whole mono panorama already has its own detail in the eye buffers.
	if photo.geometry == Geometry.Geometry.EQUIRECT_360 and not photo.stereo_sbs and not photo.panorama_tiles.source.is_empty(): return false
	var info: Dictionary = photo._metadata
	var width: Variant = info.get("width", 0)
	return (width is int or width is float) and width >= photo._size.x * GAIN and int(info.get("orientation", 1)) == 1 \
		and Methods.supports(platform, "photo_detail_open_lens" if fisheye else "photo_detail_open")

## Every frame, before the layer: gives the parts up as soon as the picture changes.
func follow(photo: Node3D, session: int) -> void:
	if _token > 0 and (_request != photo._display_request or _session != session or _lens != lens(photo) or not wanted(photo)): close()

## Every frame the decoded picture could be shown on the layer ([shown]).
func advance(photo: Node3D, shown: bool, session: int) -> void:
	var now := Time.get_ticks_msec()
	if _token == 0:
		if not shown or (_refused == photo._display_request and _refused_lens == lens(photo)) or not wanted(photo): _since_ms = 0; return
		if _since_ms == 0: _since_ms = now
		if now - _since_ms < DWELL_MS: return
		_request = photo._display_request; _session = session; _since_ms = 0; _lens = lens(photo)
		var width := int(photo._size.x)
		_token = int(platform.photo_detail_open(_request, width) if _lens == Vector3i.ZERO else platform.photo_detail_open_lens(_request, width, _lens.x, _lens.y, _lens.z))
		if _token <= 0: _refuse({"reason": "unavailable"})
		return
	if not layout.is_empty(): return
	if not _uploading:
		if now < _poll_ms: return
		_poll_ms = now + POLL_MS
		var status: Dictionary = _status()
		match str(status.get("state", "")):
			"preparing": return
			"prepared": _uploading = true
			_: _refuse(status)
		return
	var progress := int(platform.photo_detail_upload(_token, UPLOAD_US))
	if progress < 0: _refuse(_status())
	elif progress >= 1000:
		var status := _status()
		layout = {"across": int(status.get("across", 0)), "down": int(status.get("down", 0)), "part": Vector2i(int(status.get("part_width", 0)), int(status.get("part_height", 0)))}
		if size().x <= 0 or size().y <= 0: _refuse(status); return
		DiagnosticLog.record("photo_detail", status.merged({"request": _request, "lens": _lens.x}))
		photo.changed.emit()

func _status() -> Dictionary:
	var status: Variant = JSON.parse_string(str(platform.photo_detail_status(_token)))
	return status if status is Dictionary else {}

func _refuse(status: Dictionary) -> void:
	DiagnosticLog.record("photo_detail", status.merged({"request": _request, "lens": _lens.x, "state": "refused"}, true))
	_refused = _request; _refused_lens = _lens
	close()

## The layer would not take the parts: the decoded picture is what this one gets.
func reject() -> void:
	if _token > 0: _refuse({"reason": "layer"})

func close() -> void:
	if _token > 0: platform.photo_detail_close(_token)
	if not layout.is_empty() and layer: layer.invalidate() # the parts were in the submitted layers
	_token = 0; _request = 0; _since_ms = 0; _poll_ms = 0; _uploading = false; _lens = Vector3i.ZERO; layout = {}
