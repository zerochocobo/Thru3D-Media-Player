extends RefCounted
## Playback mode from the file name, then from the frame's shape. Markers follow
## PTMediaServer utils/vr_naming.py (DeoVR / SKYBOX / HereSphere conventions): any case, any
## order, separated by _ - space . or brackets. YouTube EAC is a video-only projection.

const Geometry := preload("res://scripts/video_geometry.gd")
const _EDGE := "(?:^|[_\\-\\s.\\[\\]()])"
const _END := "(?=$|[_\\-\\s.\\[\\]()])"
const _SBS := "full[-_ ]?sbs|lrf?|sbsf?|hsbs|3dhf?|3d|half[-_ ]?sbs|left[-_ ]*(?:by[-_ ]*)?right|(?:half[-_ ]*)?side[-_ ]*by[-_ ]*side"
const _RL := "rlf?"
const _TB := "full[-_ ]?(?:tb|ou)|tbf?|ouf?|3dvf?|hou|htb|top[-_ ]*(?:by[-_ ]*)?bottom|(?:half[-_ ]*)?over[-_ ]*under|half[-_ ]?(?:ou|tb)"
const _HALF_SBS := "hsbs|3dh|half[-_ ]?sbs|half[-_ ]*side[-_ ]*by[-_ ]*side"
const _HALF_TB := "hou|htb|3dv|half[-_ ]?(?:ou|tb)|half[-_ ]*over[-_ ]*under"
const _FULL_PACK := "lrf|rlf|sbsf|tbf|btf|ouf|3dhf|3dvf|full[-_ ]?(?:sbs|tb|ou)"
const _BT := "btf?"
## Frame-sequential 3D: the eyes alternate frame by frame in one ordinary track.
const _FS3D := "fs3d|frame[-_ ]*seq(?:uential)?(?:[-_ ]*3d)?"
const _MONO := "2d|mono"
const _HALF := "180|vr180|180x180"
const _FULL := "360|vr360"
const _FISHEYE := "fisheye(?:\\d{3})?|f180|180f|rf52|mkx200|mkx220|mkx22|vrca220"
## Lens field of view each marker stands for (PTMediaServer _FISHEYE_FOV_BY_MARKER); the frame
## cannot tell 180, 190 and 200 degree circles apart.
const _LENS := {"rf52": 190, "mkx200": 200, "mkx220": 220, "mkx22": 220, "vrca220": 220}
const FOVS := [180, 190, 200, 220]
const _ALPHA := "alpha|passthrough"
const _FLAT := "flat|screen"
static var _patterns := {}

static func _has(name: String, alternatives: String) -> bool:
	if not _patterns.has(alternatives):
		_patterns[alternatives] = RegEx.create_from_string("(?i)" + _EDGE + "(?:" + alternatives + ")" + _END)
	return _patterns[alternatives].search(name) != null

## Insta360 originals (.insv), the camera's preview of them (.lrv) and DJI's originals (.osv): the backend stitches both lenses
## into one 360 picture (native/mpv/insv).
static func insta360(file_name: String) -> bool:
	return file_name.get_slice("?", 0).get_extension().to_lower() in ["insv", "lrv", "osv"]

## What the name states. Keys appear only when stated: geometry, stereo, top_bottom, swap,
## stereo_half, fisheye_fov, alpha, packed, frame_sequential.
## packed: an alpha-packed fisheye output (mask in the frame's corners, PTMediaServer
## "_LR_180_FISHEYE_F180_alpha"); other alpha names ask for live matting.
static func from_name(file_name: String) -> Dictionary:
	if insta360(file_name): return {"geometry": Geometry.Geometry.EQUIRECT_360, "stereo": false}
	var name := file_name.get_file()
	if name.get_extension().length() in range(2, 5):
		name = name.get_basename()
	var result := {}
	if _has(name, _FISHEYE):
		result.geometry = Geometry.Geometry.FISHEYE
		result.fisheye_fov = _lens_fov(name)
	elif _has(name, _FULL):
		result.geometry = Geometry.Geometry.EQUIRECT_360
	elif _has(name, _HALF):
		result.geometry = Geometry.Geometry.HALF_EQUIRECT
	elif _has(name, _FLAT):
		result.geometry = Geometry.Geometry.FLAT
	if _has(name, _FS3D):
		# The backend pairs the alternating frames into full side by side; RL puts the right eye first.
		result.frame_sequential = true
		result.stereo = true
		result.top_bottom = false
		result.stereo_half = false
		if _has(name, _RL): result.swap = true
		if not result.has("geometry"): result.geometry = Geometry.Geometry.FLAT
	elif _has(name, _TB) or _has(name, _BT):
		result.stereo = true
		result.top_bottom = true
		if _has(name, _BT):
			result.swap = true
	elif _has(name, _RL):
		result.stereo = true
		result.swap = true
	elif _has(name, _SBS):
		result.stereo = true
	elif _has(name, _MONO):
		result.stereo = false
	if result.has("frame_sequential"):
		pass
	elif _has(name, _HALF_SBS) or _has(name, _HALF_TB):
		result.stereo_half = true
	elif _has(name, _FULL_PACK):
		result.stereo_half = false
	if _has(name, _ALPHA):
		result.alpha = true
		result.packed = result.get("geometry", -1) == Geometry.Geometry.FISHEYE and result.get("stereo", true) \
			and not result.get("top_bottom", false)
	return result

## A name with the packing in it. A generic "3D" says nothing about how a file is packed.
static func states_side_by_side(file_name: String) -> bool:
	return _has(file_name.get_file().get_basename(), _SBS.replace("|3d|", "|"))

## Keep atlas markers out of photo detection and web page titles.
static func youtube_eac(file_name: String) -> bool:
	return _has(file_name.get_file().get_basename(), "eac")

## File formats and server metadata remain available with filename matching off.
static func from_metadata(file_name: String, metadata: Dictionary, match_filename := true) -> Dictionary:
	var stated := from_name(file_name) if match_filename or insta360(file_name) else {}
	if match_filename and not metadata.get("web_handoff", false) and youtube_eac(file_name) \
			and not insta360(file_name) and not stated.has("frame_sequential"):
		stated.geometry = Geometry.Geometry.EQUIRECT_360
		stated.youtube_eac = true
		if not stated.has("stereo"): stated.stereo = false
	var name := file_name.get_file().get_basename() if match_filename else ""
	var explicit_axis := _has(name, _SBS.replace("|3d|", "|")) or _has(name, _RL) or _has(name, _TB) or _has(name, _BT) or _has(name, _MONO)
	# A webpage title can name a 3D game without describing the video's packing.
	# Keep explicit layout markers and the actual stream/container metadata.
	if metadata.get("web_handoff", false) and not explicit_axis:
		stated.erase("stereo")
	if metadata.get("web_handoff", false) and stated.has("frame_sequential"):
		for key in ["frame_sequential", "stereo", "top_bottom", "stereo_half", "swap"]: stated.erase(key)
	var mode := str(metadata.get("video_3d_format", ""))
	if mode not in ["HalfSideBySide", "FullSideBySide", "HalfTopAndBottom", "FullTopAndBottom"]: return stated
	if not explicit_axis:
		stated.stereo = true
		stated.top_bottom = mode.ends_with("TopAndBottom")
		stated.server_stereo = true
	if not stated.has("stereo_half"): stated.stereo_half = mode.begins_with("Half")
	return stated

static func _lens_fov(name: String) -> int:
	var found := RegEx.create_from_string("(?i)" + _EDGE + "(fisheye(\\d{3})?|f180|180f|rf52|mkx200|mkx220|mkx22|vrca220)" + _END).search(name)
	if not found:
		return 180
	var fov := int(found.get_string(2)) if not found.get_string(2).is_empty() else int(_LENS.get(found.get_string(1).to_lower(), 180))
	var best := 180
	for choice in FOVS:
		if absi(choice - fov) < absi(best - fov):
			best = choice
	return best

static func vr180_shape(width: int, height: int) -> bool:
	return height > 0 and width == height * 2

## A numbered VR series and a resolution token can resolve a black opening.
## This is only a provisional hint for a matching decoded size, never a forced tag.
static func vr_series_hint(file_name: String, width: int, height: int) -> bool:
	if width < 3840 or not vr180_shape(width, height): return false
	var name := file_name.get_file().replace("@", "_")
	return _has(name, "[4-8]k") and _has(name, "(?:[a-z]{2,4}vr|vr[a-z]{2,4})[-_ ]?[0-9]{3,6}")

## A longer series prefix only allows an extra check. Never assign a mode from it.
static func vr_series_number(file_name: String) -> bool:
	return _has(file_name.get_file().replace("@", "_"), "(?:[a-z]{2,6}vr|vr[a-z]{2,6})[-_ ]?[0-9]{3,6}")

## Fills missing details and supplies the legacy aspect-ratio fallback. The video
## controller resolves ambiguous sources separately (see VideoLayoutMatch).
## 3.2:1 and wider is a flat full-SBS film; a large square frame (2880 px and up) is 360
## top-bottom; stated top-bottom: square is 360.
static func complete(stated: Dictionary, width: int, height: int, format: Dictionary = {}, file_name: String = "", infer_unmarked := true) -> Dictionary:
	stated = stated.duplicate()
	# Generic "3D" says nothing about the packing axis. Container metadata fills that gap;
	# an explicit filename convention (or a saved user choice, applied by the owner) wins.
	var name := file_name.get_file().get_basename()
	var explicit_axis := _has(name, _SBS.replace("|3d|", "|")) or _has(name, _RL) or _has(name, _TB) or _has(name, _BT) or _has(name, _MONO)
	var mode := str(format.get("stereo_mode", "")).to_lower()
	var sbs := mode in ["sbsl", "sbsr", "sbs2l", "sbs2r", "side_by_side", "left_right", "right_left"]
	var tb := mode in ["abl", "abr", "ab2l", "ab2r", "top_bottom", "bottom_top"]
	if (sbs or tb) and not explicit_axis and not stated.has("top_bottom"):
		stated.stereo = true
		stated.top_bottom = tb
		stated.swap = mode in ["sbsr", "sbs2r", "abr", "ab2r", "right_left", "bottom_top"]
		# MPV uses sbs2/ab2 for container SBS/TB generally; the "2" is not proof
		# of half-resolution packing. Compression is a separate user/name/shape choice.
	# A source can be unsuitable for frame analysis (e.g. non-square pixels).
	# That alone must not re-enable guesses based on its coded dimensions.
	if not infer_unmarked and not stated.has("stereo") and not stated.has("geometry") and not stated.has("alpha"):
		stated.stereo = false
	var aspect := float(width) / maxf(1.0, float(height))
	var shape_inference := not bool(stated.get("external_unknown", false))
	var square := shape_inference and absf(aspect - 1.0) <= 0.04
	var geometry := int(stated.get("geometry", -1))
	var stacked := bool(stated.get("top_bottom", false)) or (not stated.has("stereo") and square and width >= 2880 \
		and geometry in [-1, Geometry.Geometry.EQUIRECT_360])
	if geometry < 0:
		if stacked and square and not stated.get("server_stereo", false):
			geometry = Geometry.Geometry.EQUIRECT_360
		elif stacked:
			geometry = Geometry.Geometry.FLAT
		elif vr180_shape(width, height) and not stated.has("stereo"):
			geometry = Geometry.Geometry.HALF_EQUIRECT
		else:
			geometry = Geometry.Geometry.FLAT
	var stereo: bool
	if stacked:
		stereo = true
	elif stated.has("stereo"):
		stereo = stated.stereo
	elif geometry == Geometry.Geometry.HALF_EQUIRECT and square:
		stereo = false # A named 180° square contains one eye unless its layout says otherwise.
	elif geometry == Geometry.Geometry.FLAT:
		stereo = shape_inference and aspect >= 3.2
	elif geometry == Geometry.Geometry.FISHEYE:
		# Without an explicit layout, a single square lens is mono; a wide pair is SBS.
		# Compressed/stacked pairs need their filename or container layout marker.
		stereo = aspect >= 1.8
	else:
		stereo = geometry != Geometry.Geometry.EQUIRECT_360
	var compressed := false
	if stereo:
		# Flat half layouts restore the packed axis; squeezed fisheye lenses occupy the
		# whole eye rectangle instead of containing a padded pixel circle.
		compressed = bool(stated.get("stereo_half", (geometry == Geometry.Geometry.FLAT and aspect >= 1.2 and aspect < 3.2) \
			or (geometry == Geometry.Geometry.FISHEYE and ((stacked and aspect >= 1.2) or (not stacked and aspect <= 1.2)))))
	return {"geometry": geometry, "stereo": stereo, "top_bottom": stacked, "stereo_half": compressed, "swap": bool(stated.get("swap", false)) and stereo}
