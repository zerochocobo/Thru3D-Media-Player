extends RefCounted
## A changed PGS cue uploads one occupied RGBA crop; native pixels are premultiplied.
var texture: ImageTexture
var image: Image # the cue's pixels, kept for the compositor layer's copy
var version := 0
var source := 0
var tint := 0xffffff
var _opacity := 1.0

func clear(material: ShaderMaterial) -> void:
	if material:
		material.set_shader_parameter("bitmap_subtitle_enabled", false)
	texture = null
	image = null
	version = 0
	source = 0
	tint = 0xffffff
	_opacity = 1.0

func needs_pixels(bitmap: Dictionary, source_handle: int, rgb: int = 0xffffff, opacity: float = 1.0) -> bool:
	return not texture or version != int(bitmap.get("version", 0)) or source != source_handle or tint != rgb or not is_equal_approx(_opacity, opacity)

func apply(material: ShaderMaterial, bitmap: Dictionary, source_handle: int, pixels: PackedByteArray, size: float = 1.0, position: float = 0.0, rgb: int = 0xffffff, opacity: float = 1.0) -> bool:
	if not material or bitmap.is_empty():
		clear(material)
		return false
	if needs_pixels(bitmap, source_handle, rgb, opacity):
		var w := int(bitmap.get("width", 0))
		var h := int(bitmap.get("height", 0))
		if w <= 0 or h <= 0 or pixels.size() != w * h * 4:
			clear(material)
			return false
		image = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, pixels)
		texture = ImageTexture.create_from_image(image)
		version = int(bitmap.version)
		source = source_handle
		tint = rgb
		_opacity = opacity # Decoder supplies tinted/faded premultiplied pixels, once per change.
	var rect := adjusted_rect(bitmap, size, position, _visible_part(material))
	material.set_shader_parameter("bitmap_subtitle_texture", texture)
	material.set_shader_parameter("bitmap_subtitle_rect", rect)
	material.set_shader_parameter("bitmap_subtitle_enabled", true)
	return true

## The part of the picture left on screen after removing black bars, along the file's own axes.
static func _visible_part(material: ShaderMaterial) -> Vector2:
	var trim: Variant = material.get_shader_parameter("video_trim")
	if not trim is Vector4 or trim == Vector4.ZERO: return Vector2.ONE
	var part := Vector2(1.0 - trim.x - trim.z, 1.0 - trim.y - trim.w)
	return Vector2(part.y, part.x) if material.get_shader_parameter("rotation_degrees") in [90, 270] else part

## Scale around the cue centre/baseline. Position 0 preserves authored placement;
## positive values lift the baseline toward the top, matching the text slider.
## The result is in fractions of the screen, which shows only the [visible] part of the picture:
## the letters keep their size there, and the cue keeps its relative place.
static func adjusted_rect(bitmap: Dictionary, size: float, position: float, visible := Vector2.ONE) -> Vector4:
	var canvas := Vector2(float(bitmap.canvas_width), float(bitmap.canvas_height))
	var scale := clampf(size, 0.5, 2.0) if is_finite(size) else 1.0
	var lift := clampf(position, 0.0, 1.0) if is_finite(position) else 0.0
	var whole := Vector2(float(bitmap.width), float(bitmap.height)) / canvas * scale
	var extent := whole / visible
	# One image may hold a sign above and dialogue below: shrink it evenly rather than lose a line.
	var limit := whole.max(Vector2.ONE)
	extent *= minf(1.0, minf(limit.x / extent.x, limit.y / extent.y))
	var centre := (float(bitmap.x) + float(bitmap.width) / 2.0) / canvas.x
	var baseline := (float(bitmap.y) + float(bitmap.height)) / canvas.y
	# What the full picture showed whole stays whole on the trimmed one.
	var left := maxf(centre - extent.x / 2.0, minf(0.0, centre - whole.x / 2.0))
	left = minf(left, maxf(1.0, centre + whole.x / 2.0) - extent.x)
	var top := maxf(baseline - extent.y, minf(0.0, baseline - whole.y))
	return Vector4(left, lerpf(top, 0.0, lift), extent.x, extent.y)
