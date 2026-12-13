extends Node
## A cropped, pixel-aligned capture of the existing Label3D layout. Like menu_composition,
## an orthographic camera renders only on content changes, independently of the eye buffers.
## Label3D ignores Font.oversampling (Godot 4.7), so the copy is laid out RASTER_SCALE times larger
## and drawn that much smaller: the same layout, with the glyphs rasterised at the canvas resolution.
const Style := preload("res://scripts/subtitle_style.gd")
const RASTER_SCALE := 2.0
const MAX_SIZE := Vector2i(4096, 2048)
const MAX_PIXELS := 4 * 1024 * 1024
const FIELDS := [&"text", &"font_size", &"outline_size", &"width", &"line_spacing", &"offset",
	&"horizontal_alignment", &"vertical_alignment", &"autowrap_mode", &"autowrap_trim_flags",
	&"justification_flags", &"text_direction", &"language", &"structured_text_bidi_override",
	&"structured_text_bidi_override_options", &"uppercase", &"modulate", &"outline_modulate"]
var viewport: SubViewport
var label: Label3D
var camera: Camera3D
var fade: ColorRect
var rect := Rect2() # Logical glyph pixels, in the original Label3D's local XY coordinates.
var version := 0
var _signature: Array = []
var _source_font: Font
var _draw_after := -1
var _limit := MAX_SIZE
var _canvas_required := false
var _backdrop_enabled := false
var _backdrop: MeshInstance3D
var _content := Rect2()
var _next: Dictionary = {} # The label values waiting for their glyphs.
var _warmed := 0 # The version whose glyphs were last sent to the worker.
var _task := -1 # Rasterising those glyphs off the main thread.

func _ready() -> void:
	set_process(false)
	viewport = SubViewport.new()
	viewport.size = Vector2i(16, 16)
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	label = Label3D.new()
	label.pixel_size = 1.0 / RASTER_SCALE
	label.no_depth_test = true
	label.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	viewport.add_child(label)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.near = 0.05; camera.far = 2.0
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color(0, 0, 0, 0)
	viewport.add_child(camera)
	fade = preload("res://scripts/subtitle_canvas_fade.gd").new()
	viewport.add_child(fade)

func signature(caption: Label3D) -> Array:
	var result: Array = [caption.font if caption.font else ThemeDB.fallback_font]
	for field in FIELDS:
		# Physical screen scaling cancels out of logical width, apart from float32 noise.
		result.append(snappedf(caption.width, 0.001) if field == &"width" else caption.get(field))
	return result

func matches(caption: Label3D, with_backdrop := false) -> bool:
	return _backdrop_enabled == with_backdrop and _signature == signature(caption)

## Single-eye and backed text need the canvas even when the compositor cannot accept it.
## Keep one capture for both paths, checking the XR size only at submission.
func request_layer(caption: Label3D, image_limit: Vector2i, eye: int, with_backdrop := false) -> bool:
	if not request(caption, image_limit, eye, with_backdrop): return false
	return image_limit.x <= 0 or image_limit.y <= 0 or viewport.size.min(image_limit) == viewport.size

func request(caption: Label3D, image_limit := Vector2i.ZERO, eye := 0, with_backdrop := false) -> bool:
	var required := eye != 0 or with_backdrop
	var limit := image_limit.min(MAX_SIZE) if not required and image_limit.x > 0 and image_limit.y > 0 else MAX_SIZE
	var key := signature(caption)
	var retry := required and not _canvas_required and not rect.has_area()
	_canvas_required = required
	if key != _signature or limit != _limit or retry or _backdrop_enabled != with_backdrop:
		_backdrop_enabled = with_backdrop
		_signature = key; _limit = limit
		version += 1
		_draw_after = -1; rect = Rect2()
		var font: Font = key[0]
		if font != _source_font:
			_source_font = font
			label.font = font.duplicate(true)
			_plain_glyphs(label.font)
		for field in FIELDS: _next[field] = caption.get(field)
		for field in [&"font_size", &"outline_size"]: _next[field] = roundi(_next[field] * RASTER_SCALE)
		for field in [&"width", &"line_spacing", &"offset"]: _next[field] *= RASTER_SCALE
		# Glyphs are captured opaque and the finished canvas fades as one layer.
		_next[&"modulate"].a = 1.0; _next[&"outline_modulate"].a = 1.0
		fade.set_opacity(caption.modulate.a)
		_advance()
	return _draw_after >= 0 and Engine.get_frames_drawn() > _draw_after and rect.has_area()

func _process(_delta: float) -> void:
	_advance()

## A glyph's first use at this size is slow (desktop: 15 ms for 8 new CJK glyphs, 3 ms once cached).
## A worker rasterises them into the font's own cache; only then does the label change to the cue.
func _advance() -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task): return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if _warmed == version:
			for field in _next: label.set(field, _next[field])
			# Label3D shapes its mesh deferred; fit only after those queued updates.
			call_deferred("_fit", version)
	if _warmed != version:
		_warmed = version
		var line := TextLine.new()
		line.add_string(_next.text, label.font, _next.font_size)
		var glyphs := TextServerManager.get_primary_interface().shaped_text_get_glyphs(line.get_rid())
		_task = WorkerThreadPool.add_task(_rasterise.bind(glyphs, int(_next.font_size), int(_next.outline_size)))
	set_process(_task >= 0)

static func _rasterise(glyphs: Array, size: int, outline: int) -> void:
	var server := TextServerManager.get_primary_interface()
	for glyph in glyphs:
		if not (glyph.font_rid as RID).is_valid(): continue
		server.font_render_glyph(glyph.font_rid, Vector2i(size, 0), glyph.index)
		server.font_render_glyph(glyph.font_rid, Vector2i(size, outline), glyph.index)

func _exit_tree() -> void:
	if _task >= 0: WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1

func _plain_glyphs(font: Font) -> void:
	if font is FontFile or font is SystemFont: font.generate_mipmaps = false
	for fallback in font.fallbacks: _plain_glyphs(fallback)

func _place_backdrop() -> void:
	if not _backdrop_enabled:
		if _backdrop: _backdrop.visible = false
		return
	if not _backdrop:
		_backdrop = MeshInstance3D.new()
		_backdrop.mesh = QuadMesh.new()
		_backdrop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := ShaderMaterial.new()
		material.shader = preload("res://shaders/menu_surface.gdshader")
		material.render_priority = -5 # Behind both the outline and the glyphs.
		material.set_shader_parameter("surface_color", Style.BACKDROP_COLOR)
		material.set_shader_parameter("keep_opacity", true)
		_backdrop.material_override = material
		viewport.add_child(_backdrop)
	var em := label.font_size / RASTER_SCALE
	var padding := Style.BACKDROP_PADDING * em
	_content = Rect2(_content.position - padding, _content.size + padding * 2.0)
	_backdrop.visible = true
	_backdrop.position = Vector3(_content.get_center().x, _content.get_center().y, -0.01)
	_backdrop.mesh.size = _content.size
	_backdrop.material_override.set_shader_parameter("surface_size", _content.size)
	_backdrop.material_override.set_shader_parameter("corner_radius", Style.BACKDROP_RADIUS * em)

func _fit(expected_version: int) -> void:
	if expected_version != version: return
	var bounds := label.get_aabb()
	if bounds.size.x <= 0 or bounds.size.y <= 0: return
	# Preserve the original origin/baseline. Padding includes outline and the bilinear footprint.
	var margin := label.outline_size / RASTER_SCALE + 2.0
	var glyphs := Rect2(bounds.position.x, bounds.position.y, bounds.size.x, bounds.size.y)
	_content = glyphs
	_place_backdrop()
	var capture := glyphs.grow(margin).merge(_content.grow(2.0))
	var minimum := capture.position * RASTER_SCALE
	var maximum := capture.end * RASTER_SCALE
	minimum = minimum.floor(); maximum = maximum.ceil()
	var size := Vector2i(ceili((maximum.x - minimum.x) / 64) * 64, ceili((maximum.y - minimum.y) / 32) * 32)
	rect = Rect2(minimum / RASTER_SCALE, Vector2(size) / RASTER_SCALE)
	if size.x > _limit.x or size.y > _limit.y or size.x * size.y > MAX_PIXELS:
		if not _canvas_required:
			rect = Rect2()
			return
		# Very long cues cannot fall back to binocular glyphs. Keep their entire
		# logical rectangle and reduce only the render target's sample density.
		var factor := minf(float(_limit.x) / size.x, float(_limit.y) / size.y)
		factor = minf(factor, sqrt(float(MAX_PIXELS) / (size.x * size.y)))
		size = Vector2i(Vector2(size) * factor).max(Vector2i.ONE)
	viewport.size = size
	camera.size = rect.size.y
	camera.position = Vector3(rect.get_center().x, rect.get_center().y, 1.0)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_draw_after = Engine.get_frames_drawn() + 1

func pose(caption: Label3D) -> Transform3D:
	return caption.global_transform * Transform3D(Basis.IDENTITY, Vector3(rect.get_center().x, rect.get_center().y, 0) * caption.pixel_size)

func physical_size(caption: Label3D) -> Vector2:
	return rect.size * caption.pixel_size * Vector2(caption.global_basis.x.length(), caption.global_basis.y.length())

func fits_surface(caption: Label3D, surface: Transform3D, size: Vector2) -> bool:
	# The existing video hole exposes this layer. Oversized text outside it must retain
	# the original depth-independent label, rather than disappear behind the cinema scene.
	var bounds := _content
	var to_surface := surface.affine_inverse() * caption.global_transform
	var screen := Rect2(-size * 0.5, size)
	for x in [bounds.position.x, bounds.end.x]:
		for y in [bounds.position.y, bounds.end.y]:
			# Scale label coordinates before applying its translation.
			var point := to_surface * (Vector3(x, y, 0) * caption.pixel_size)
			if not screen.has_point(Vector2(point.x, point.y)): return false
	return true
