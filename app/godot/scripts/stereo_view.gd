extends RefCounted
## Display-only selection, alignment and scale. Neither decoding nor XR IPD changes.
const Geometry := preload("res://scripts/video_geometry.gd")
const FIELDS := ["viewing_eye", "stereo_horizontal", "stereo_vertical", "stereo_size", "spatial_auto_disparity"]
## Signed steps of one thousandth of the current sphere radius per eye.
const SIZE := Vector3(-50, 50, 1)
const SIZE_STEP := 0.001
## Alignment offsets are total inter-eye displacement in percent of one displayed eye.
const HORIZONTAL_STEP := 0.25
const FINE_STEP := 0.05
const VERTICAL_STEP := 0.05
const HORIZONTAL := Vector3(-10.0, 10.0, HORIZONTAL_STEP)
const VERTICAL := Vector3(-5.0, 5.0, VERTICAL_STEP)
const MODES := ["Both eyes", "Left eye", "Right eye"]

static func supports_size(geometry: int) -> bool:
	return geometry == Geometry.Geometry.HALF_EQUIRECT or geometry == Geometry.Geometry.FISHEYE

static func limits(key: String) -> Vector3:
	return HORIZONTAL if key == "stereo_horizontal" else VERTICAL

static func step(key: String) -> float:
	# Keep scalar precision: Vector3 components are float32, unlike saved numbers.
	return HORIZONTAL_STEP if key == "stereo_horizontal" else VERTICAL_STEP

static func valid(value: Dictionary) -> bool:
	if value.has("stereo_size"):
		var size: Variant = value.stereo_size
		if not (size is int or size is float) or not is_finite(float(size)) or size < SIZE.x or size > SIZE.y or size != roundf(size): return false
	if value.has("spatial_auto_disparity") and not value.spatial_auto_disparity is bool: return false
	if value.has("viewing_eye"):
		var eye: Variant = value.viewing_eye
		if not (eye is int or eye is float) or not is_finite(float(eye)) or float(eye) not in [0.0, 1.0, 2.0]: return false
	for key in ["stereo_horizontal", "stereo_vertical"]:
		if not value.has(key): continue
		var offset: Variant = value[key]
		var span := limits(key)
		if not (offset is int or offset is float) or not is_finite(float(offset)) or float(offset) < span.x or float(offset) > span.y: return false
	return true
