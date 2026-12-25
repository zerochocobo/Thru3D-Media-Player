extends Node
## One cached caption canvas, projected from each physical eye onto a shared video-anchored plane.
## Only cue changes redraw the canvas. Distance/pose changes update shader parameters.
const PATCH_SIZE := 700
const PROJECTION_RADIUS := 50.0
var plane_pose := Transform3D.IDENTITY
## Bumped on every canvas redraw: a compositor layer copy of the canvas knows when it is stale.
var version := 0
var anchor_basis := Basis.IDENTITY
var viewport: SubViewport
var label: Label
var backdrop: Panel
var _backdrop_style: StyleBoxFlat
var _text := ""
var _vertical := false
var _size := 1.0
var _style := ""
var _opacity := 1.0
const SubtitleStyle := preload("res://scripts/subtitle_style.gd")
const SubtitleDepth := preload("res://scripts/subtitle_depth.gd")
var vertical_text: Control
var fade: ColorRect
const VerticalText := preload("res://scripts/vertical_subtitle_text.gd")

func _ready() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(PATCH_SIZE, PATCH_SIZE)
	viewport.transparent_bg = true
	viewport.world_2d = World2D.new()
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	backdrop = Panel.new()
	backdrop.visible = false
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop_style = StyleBoxFlat.new()
	_backdrop_style.bg_color = SubtitleStyle.BACKDROP_COLOR
	backdrop.add_theme_stylebox_override("panel", _backdrop_style)
	viewport.add_child(backdrop)
	label = Label.new()
	label.size = Vector2(PATCH_SIZE, PATCH_SIZE)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 40)
	label.add_theme_constant_override("outline_size", 8)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	viewport.add_child(label)
	vertical_text = VerticalText.new()
	vertical_text.size = Vector2(PATCH_SIZE, PATCH_SIZE)
	vertical_text.visible = false
	viewport.add_child(vertical_text)
	fade = preload("res://scripts/subtitle_canvas_fade.gd").new()
	viewport.add_child(fade)

func clear(target: ShaderMaterial) -> void:
	if target: target.set_shader_parameter("subtitle_enabled", false)

func update_patch(caption: Label3D, target: ShaderMaterial, anchor: Basis, distance: float, vertical: bool = false, text_size: float = 1.0, text_style: String = SubtitleStyle.DEFAULT, surface_pose: Transform3D = Transform3D.IDENTITY, viewer_position: Vector3 = Vector3.ZERO, world_scale: float = 1.0, with_backdrop := false) -> void:
	if not viewport or not caption.visible or caption.text.is_empty():
		clear(target)
		return
	text_style = SubtitleStyle.normalize(text_style)
	if _text != caption.text or _vertical != vertical or backdrop.visible != with_backdrop or not is_equal_approx(_size, text_size) or _style != text_style or not is_equal_approx(_opacity, caption.modulate.a):
		_opacity = caption.modulate.a
		fade.set_opacity(_opacity) # Glyphs stay opaque; the finished canvas fades as one layer.
		_size = text_size
		_style = text_style
		var appearance := SubtitleStyle.colors(_style)
		# Replace a fitted line before restoring the larger font. Otherwise the
		# previous text can force a taller minimum size during the cue change.
		label.text = "" if vertical else caption.text
		if label.has_theme_constant_override("line_spacing"):
			label.remove_theme_constant_override("line_spacing")
		label.add_theme_color_override("font_color", appearance.text_color)
		label.add_theme_color_override("font_outline_color", appearance.outline_color)
		label.add_theme_font_size_override("font_size", roundi(40 * _size))
		var outline := SubtitleStyle.outline_size(appearance, _size)
		label.add_theme_constant_override("outline_size", outline)
		_text = caption.text
		_vertical = vertical
		label.visible = not vertical
		vertical_text.visible = vertical
		if vertical:
			vertical_text.set_text(_text, preload("res://scripts/ray_menu.gd").ui_font(), _size, appearance.text_color, appearance.outline_color, outline)
		elif label.get_minimum_size().y > PATCH_SIZE:
			_fit_overflow(appearance)
		backdrop.visible = with_backdrop
		if with_backdrop: _place_backdrop()
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		version += 1
	target.set_shader_parameter("subtitle_texture", viewport.get_texture())
	target.set_shader_parameter("subtitle_enabled", true)
	anchor_basis = anchor
	plane_pose = projection_plane(surface_pose, anchor, distance, viewer_position, world_scale)
	target.set_shader_parameter("subtitle_world_to_patch", plane_pose.affine_inverse())

func _fit_overflow(appearance: Dictionary) -> void:
	# Keep the original full-width, untransformed label for both eyes. Only an
	# overflowing cue needs smaller glyphs. The next cue starts at the user's size.
	var pixels := label.get_theme_font_size("font_size")
	var height := label.get_minimum_size().y
	while height > PATCH_SIZE and pixels > 1:
		# Wrapped text shrinks in both axes. Measure again for explicit line breaks.
		pixels = maxi(1, floori(pixels * sqrt(PATCH_SIZE / height)))
		label.add_theme_font_size_override("font_size", pixels)
		height = label.get_minimum_size().y
	if height > PATCH_SIZE and label.get_line_count() > 1:
		# Hundreds of explicit breaks can use more space than the glyphs themselves.
		var excess := ceili((height - PATCH_SIZE) / (label.get_line_count() - 1))
		label.add_theme_constant_override("line_spacing", label.get_theme_constant("line_spacing") - excess)
	label.add_theme_constant_override("outline_size", SubtitleStyle.outline_size(appearance, pixels / 40.0))

func _place_backdrop() -> void:
	var extent := Vector2.ZERO
	var em := float(label.get_theme_font_size("font_size"))
	if _vertical:
		extent = vertical_text.content_size
		em *= vertical_text.content_scale
	else:
		# Match the label's smart wrapping and explicit line breaks.
		var breaks := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
		extent.x = label.get_theme_font("font").get_multiline_string_size(_text, HORIZONTAL_ALIGNMENT_LEFT, label.size.x, int(em), -1, breaks).x
		for i in label.get_line_count():
			extent.y += label.get_line_height(i)
			if i > 0: extent.y += label.get_theme_constant("line_spacing")
	var canvas := Vector2(viewport.size)
	backdrop.size = (extent + SubtitleStyle.BACKDROP_PADDING * em * 2.0).ceil().min(canvas)
	backdrop.position = (canvas - backdrop.size) * 0.5
	_backdrop_style.set_corner_radius_all(roundi(SubtitleStyle.BACKDROP_RADIUS * em))

static func projection_plane(surface_pose: Transform3D, anchor: Basis, distance: float, viewer_position: Vector3, world_scale: float = 1.0) -> Transform3D:
	# Move the reference plane along its central viewing ray: preserve its video position,
	# orientation and angular size through zoom, while giving it an actual distance in metres.
	# Viewer orientation is deliberately absent; turning the head never moves the anchor.
	var reference_basis := surface_pose.basis * anchor
	var reference_center := surface_pose.origin + reference_basis * Vector3.FORWARD * PROJECTION_RADIUS
	var offset := reference_center - viewer_position
	var scale := SubtitleDepth.distance(distance) * maxf(world_scale, 0.0001) / maxf(offset.length(), 0.0001)
	return Transform3D(reference_basis.scaled(Vector3.ONE * PROJECTION_RADIUS * scale), viewer_position + offset * scale)

## The vector from the displayed left eye to the right, including head yaw and roll.
static func runtime_eye_vector(origin := Transform3D.IDENTITY) -> Vector3:
	var xr := XRServer.primary_interface
	if xr and xr.is_initialized() and xr.get_view_count() == 2:
		var left := xr.get_transform_for_view(0, origin)
		var right := xr.get_transform_for_view(1, origin)
		return right.origin - left.origin
	return Vector3.ZERO

static func runtime_ipd() -> float:
	var eyes := runtime_eye_vector()
	if not eyes.is_zero_approx(): return eyes.length() / maxf(XRServer.world_scale, 0.0001)
	return 0.063 # Desktop preview; physical XR obtains the current runtime eye positions.
