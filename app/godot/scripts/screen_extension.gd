extends MeshInstance3D
## A second consumer of the display lease, like video PiP. Render after the player
## claims its pair. A decoder layer or browser instead supplies a small PixelCopy.
const Binding := preload("res://scripts/pair_texture_binding.gd")
const Surround := preload("res://scripts/screen_surround.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const SAMPLE := preload("res://shaders/screen_extension_sample.gdshaderinc")
const DISPLAY := preload("res://shaders/screen_extension.gdshader")
const RADIAL := preload("res://shaders/screen_radial.gdshader")
const COPY_SIZE := Vector2i(320, 180)
const ROWS := 16
const LAYER_PARAMS := ["swap_eyes", "viewing_eye", "mirror_axes", "stereo_offset", "video_trim"]
static var _variants := {}
var _capture: SubViewport
var _quad := QuadMesh.new()
var _radial := false
var _sample := ShaderMaterial.new()
var _display := ShaderMaterial.new()
var _band: MeshInstance3D
var _inside: ShaderMaterial
var _band_key := []
var _owner: Node
var _lease: RefCounted
var _copy: ImageTexture
var _lines: ImageTexture
var _layer_size := Vector2i.ZERO
var _new_copy := false
var _using_copy := false
var _outline := []
var _inset := Vector2.ZERO
var _candidate := Vector2(-1, -1)
var _last_frame := []
var _held := false
var _feather_span := Vector2.ZERO
var _page := false

## Look for matching dark bands, sampling across each line so a dark corner
## or a single subtitle does not move the horizon. Ignore near-black frames.
static func picture_inset(image: Image) -> Vector2:
	var size := image.get_size()
	var inset := Vector2.ZERO
	for axis in 2:
		var limit := size[axis] / 4
		for i in range(limit + 1):
			var count := 0
			for j in 16:
				var at := floori((j + .5) * size[1-axis] / 16.0)
				var other := size[axis] - 1 - i
				var a := image.get_pixel(i,at) if axis == 0 else image.get_pixel(at,i)
				var b := image.get_pixel(other,at) if axis == 0 else image.get_pixel(at,other)
				if maxf(a.v,b.v) > .075: count += 1
			if count >= 3:
				if i > 0: inset[axis] = (i + .5) / size[axis]
				break
	return inset

## The compositor owns the video texture. Read just the four full-resolution
## lines of each source eye. Keep the entire length of a line so the same
## shader can do alignment, mirroring and cropping along it as for a GPU pair.
static func layer_lines(size: Vector2i, rotation: int, stereo: bool, tb: bool, crop: Vector4, offset: Vector2) -> PackedInt32Array:
	var eye := size
	if stereo: eye /= Vector2i(1,2) if tb else Vector2i(2,1)
	var lines := PackedInt32Array()
	var lo := Vector2(crop.x, crop.y)
	var hi := Vector2.ONE - Vector2(crop.z, crop.w)
	var low := Vector2i((lo * Vector2(eye)).round())
	var high := Vector2i((hi * Vector2(eye)).round()) - Vector2i.ONE
	for index in (2 if stereo else 1):
		var start := Vector2i(0, eye.y * index) if tb else Vector2i(eye.x * index, 0)
		var shift := offset * (-.5 if index == 0 else .5)
		# OpenXR imageRect ends one pixel past the last visible sample.
		var first := Vector2i(((lo + shift) * Vector2(eye)).round()).clamp(low, high)
		var last := (Vector2i(((hi + shift) * Vector2(eye)).round()) - Vector2i.ONE).clamp(low, high)
		for p in [Vector2i(0,first.y), Vector2i(eye.x-1,first.y), Vector2i(0,last.y), Vector2i(eye.x-1,last.y),
				Vector2i(first.x,0), Vector2i(first.x,eye.y-1), Vector2i(last.x,0), Vector2i(last.x,eye.y-1)]:
			var at: Vector2i = start + p
			match posmod(rotation, 360):
				90: at = Vector2i(at.y, size.x - 1 - at.x)
				180: at = size - Vector2i.ONE - at
				270: at = Vector2i(size.y - 1 - at.y, at.x)
			lines.append(at.x)
			lines.append(at.y)
	return lines

## Shift belongs to the source eye before any user swap. The layer has
## already rotated the picture, unlike an external decoder texture.
static func layer_shift(material: ShaderMaterial) -> Vector2:
	var shift: Variant = material.get_shader_parameter("stereo_offset")
	if not shift is Vector2 or material.get_shader_parameter("viewing_eye") in [1,2]: return Vector2.ZERO
	return -shift if material.get_shader_parameter("swap_eyes") else shift

## Reuse the player's exact rotation, depth inversion, text protection and grading.
## Stop before the PiP/caption path. Nothing in the main video shader changes.
static func sampler(source: Shader) -> Shader:
	if not source: return null
	if _variants.has(source): return _variants[source]
	var code := source.code
	var end := code.find("#include \"res://shaders/video_pip_coordinates")
	var raw := code.find("vec2 raw_eye_uv(")
	var packed := code.find("vec2 packed_texel(")
	if end < 0 or raw < end or packed < raw:
		push_error("Screen extension: pair shader markers changed")
		return null
	var shader := Shader.new()
	var scale := "const vec2 color_uv_scale = vec2(1.0);\n" if source == Binding.PAIR_SHADER else ""
	shader.code = code.left(end) + scale + code.substr(raw, packed - raw) + SAMPLE.code
	_variants[source] = shader
	return shader

func _init() -> void:
	name = "PictureExtension"
	process_priority = 100
	visible = false
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_display.shader = DISPLAY
	_display.render_priority = -126
	material_override = _display

func _ready() -> void:
	# The first asynchronous copy may arrive before the first placement.
	set_process(false)

func _build() -> void:
	_capture = SubViewport.new()
	_capture.own_world_3d = true
	_capture.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_capture)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.0
	cam.position.z = 1.0
	_capture.add_child(cam)
	for sign_y in [-1.0, 1.0]:
		var quad := MeshInstance3D.new()
		quad.mesh = _quad
		quad.material_override = _sample
		quad.position.y = 0.5 * sign_y
		_capture.add_child(quad)
	_bind_strips(_display)
	if _inside: _bind_strips(_inside)

func _bind_strips(mat: ShaderMaterial) -> void:
	mat.shader = RADIAL if _radial else DISPLAY
	if not _radial: mat.set_shader_parameter("strip_rows", float(ROWS))
	if _capture: mat.set_shader_parameter("strips", _capture.get_texture())
	mat.set_shader_parameter("display_decode", QiyuController.runtime and QiyuController.page_decode)

## A sharp edge needs just one row per side and eye. Keep enough columns
## for the longer axis of one view, even after a quarter turn.
func _size_strips(size: Vector2, stereo: bool, tb: bool) -> void:
	if stereo: size *= Vector2(1, .5) if tb else Vector2(.5, 1)
	var target := Vector2i(clampi(ceili(maxf(size.x, size.y)), 2, 8192), 8) if _radial else Vector2i(384, ROWS * 8)
	if target == _capture.size: return
	_capture.size = target
	_quad.size = Vector2(2.0 * target.x / target.y, 1.0)

## Preserve the old response through the default. Above it give the flat
## surround enough length to cover peripheral vision without bending it.
static func distance_for_range(amount: float, extend: bool) -> float:
	var extra := maxf(0.0, (amount - 0.55) / 0.45) if extend else 0.0
	return 0.05 + 1.15 * amount + 2.8 * extra * extra

## Return the width shared by the strips and the diffuse glow, in screen heights.
func place(frame: Dictionary, distance_in_short_sides: float, opacity: float, join: Dictionary = {}, peak := 0.0, into_glow := false,
		wrap_view := Vector2.ZERO, radial := false) -> float:
	if radial != _radial:
		_radial = radial
		_last_frame.clear()
		_outline.clear()
		_band_key.clear()
		_bind_strips(_display)
		if _inside: _bind_strips(_inside)
	var size: Vector2 = frame.size
	var bend: Dictionary = frame.get("bend", {})
	var height := size.y
	var half := size / (2.0 * height)
	var radius := float(bend.get("radius", 0.0)) / height
	var angle := float(bend.get("rotation", 0.0))
	var sphere: bool = bend.get("mode", "") == "spherical"
	var short := minf(1.0, 2.0 * half.x)
	var reach := distance_in_short_sides * short
	var edge: Vector2 = join.get("edge",Vector2.ZERO) * short
	var span := Vector2.ONE * edge.y / (2.0 * half)
	if span != _feather_span:
		_feather_span = span
		_last_frame.clear() # Rebuild the strips on a paused frame too.
	var overlay: bool = join.get("overlay",false)
	var key := [half, radius, angle, sphere]
	if _band: _band.visible = edge.y > 0.
	if edge.y > 0.:
		if not _band:
			_band = MeshInstance3D.new()
			_band.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_inside = ShaderMaterial.new()
			_bind_strips(_inside)
			_band.material_override = _inside
			add_child(_band)
		if _band_key != key + [edge]:
			_band_key = key + [edge]
			_band.mesh = Surround.feather_band(half,edge,radius,angle,sphere)
			_inside.set_shader_parameter("half_size",half)
			_inside.set_shader_parameter("edge",edge)
		_inside.render_priority = frame.edge_priority if overlay else _display.render_priority
		_inside.set_shader_parameter("screen_feather_strength",join.get("strength",1.0))
		_inside.set_shader_parameter("overlay_peak",peak if overlay else 0.0)
		_inside.set_shader_parameter("reach",reach)
		_inside.set_shader_parameter("strength",opacity)
	var wrapped := wrap_view.x > 0.0
	# At the new upper end even an unbent strip is several screen heights
	# long. Use the same broad vertex samples to soften far-away streaks.
	var spread := smoothstep(1.2, 3.0, distance_in_short_sides)
	key.append_array([reach, wrapped])
	if key != _outline:
		_outline = key
		if wrapped or spread > 0.0 or _radial:
			mesh = Surround.wrap_ring(half, reach, bend, height, 0.0, not wrapped and not _radial)
		else:
			mesh = Surround.ring(half, reach, 1.0, radius, angle, sphere)
		# The wrapped mesh expands from its anchors in the vertex shader.
		extra_cull_margin = 128.0 if wrapped or _radial else 0.0
		_display.set_shader_parameter("half_size", half)
		_display.set_shader_parameter("reach", reach)
	_display.set_shader_parameter("wrap_view", wrap_view)
	_display.set_shader_parameter("surround_beyond", float(frame.get("beyond", 0.0)))
	_display.set_shader_parameter("strength", opacity)
	if not _radial:
		_display.set_shader_parameter("spread", spread)
		_display.set_shader_parameter("into_glow", into_glow)
	_display.set_shader_parameter("edge", edge)
	_display.set_shader_parameter("overlay_peak",peak if overlay else 0.0)
	global_transform = frame.transform * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * height),
		Vector3(0,0,0.0 if edge.y > 0. else frame.get("rear",0.0)))
	_owner = frame.surface
	_page = frame.get("page", false)
	_held = frame.get("held", false)
	set_process(true)
	return reach if into_glow else 0.0

func _detach() -> void:
	if _lease:
		_lease.unshare(_sample)
		_lease = null
	_last_frame.clear()

func clear() -> void:
	visible = false
	set_process(false)
	_detach()
	_owner = null
	_copy = null
	_lines = null
	_new_copy = false
	_inset = Vector2.ZERO
	_candidate = Vector2(-1, -1)
	if _capture:
		_capture.render_target_update_mode = SubViewport.UPDATE_DISABLED
		if _using_copy: _reset_material()

func _exit_tree() -> void:
	clear()

func accept_copy(picture: Image, lines: Image = null, size := Vector2i.ZERO) -> void:
	_layer_size = size
	if not lines:
		_lines = null
	elif not _lines or _lines.get_size() != Vector2(lines.get_size()):
		_lines = ImageTexture.create_from_image(lines)
	else:
		_lines.update(lines)
	if not _copy or _copy.get_size() != Vector2(picture.get_size()):
		_copy = ImageTexture.create_from_image(picture)
	else:
		_copy.update(picture)
	_new_copy = true

func set_inset(inset: Vector2) -> void:
	# First sample is sufficient for a paused picture. Later changes must
	# survive the next sample so a single dark frame cannot shift the edges.
	var stable := _candidate.x < 0 or inset == _candidate
	_candidate = inset
	if not stable or inset == _inset: return
	_inset = inset
	_last_frame.clear()

func _process(_delta: float) -> void:
	if not is_instance_valid(_owner):
		clear()
		return
	if _held:
		# The viewport owns the last rendered strips. No decoder lease is needed.
		if _lease: _detach()
		return
	if not _capture: _build()
	var binding: RefCounted = null if _page else _owner._binding
	if binding and not binding.layer:
		if binding.ticket.is_empty() or not binding.material or not binding.shown_texture().is_valid():
			visible = false
			_detach()
			return
		var shader := sampler(Binding.source_shader(binding.material.shader))
		if not shader:
			visible = false
			return
		if _lease != binding:
			_detach()
			_lease = binding
			if _using_copy: _reset_material()
		var params: Dictionary = binding.shared_parameters()
		# The depth variant folds these uniforms into constants. Always replace
		# both values, including when a stereo file just preceded a mono file.
		params.stereo_sbs = _owner.stereo_sbs or binding.warped
		params.depth_enabled = _owner.depth_enabled and not binding.warped
		var key := [binding.ticket.get("slot_token"), binding.ticket.get("frame_id"), binding.warp_revision, binding.shown_texture(), binding.alpha_rid, shader, params]
		if key == _last_frame: return
		_last_frame = key
		_size_strips(params.get("source_size", Vector2(1920,1080)), params.stereo_sbs, params.get("top_bottom") == true)
		binding.share_with(_sample, params, false, shader)
	else:
		if _lease: _detach()
		if not _copy:
			visible = false
			return
		var stereo: bool = not _page and _owner.stereo_sbs
		var tb: bool = stereo and _owner.top_bottom
		var key := [_page, stereo, tb]
		if not _page:
			for param in LAYER_PARAMS:
				key.append(_owner.material.get_shader_parameter(param))
		if not _new_copy and key == _last_frame: return
		_new_copy = false
		_last_frame = key
		# Clear any decoder-specific parameters left by a previous display lease.
		if not _using_copy:
			_reset_material()
			_sample.shader = sampler(Binding.PAIR_SHADER)
			_using_copy = true
		var from_lines := _radial and _lines != null
		var size := Vector2(_layer_size) if from_lines else _copy.get_size()
		_size_strips(size, stereo, tb)
		_sample.set_shader_parameter("source_size", size)
		_sample.set_shader_parameter("layer_lines", from_lines)
		_sample.set_shader_parameter("color_texture", _lines if from_lines else _copy)
		_sample.set_shader_parameter("stereo_sbs", stereo)
		_sample.set_shader_parameter("top_bottom", tb)
		for param in LAYER_PARAMS:
			_sample.set_shader_parameter(param, null if _page else _owner.material.get_shader_parameter(param))
	_sample.set_shader_parameter("extension_inset", Vector2.ZERO if _radial else _inset)
	_sample.set_shader_parameter("feather_span", _feather_span)
	_sample.set_shader_parameter("strip_rows", 1.0 if _radial else float(ROWS))
	_capture.render_target_update_mode = SubViewport.UPDATE_ONCE
	visible = true

func _reset_material() -> void:
	_using_copy = false
	_sample = ShaderMaterial.new()
	for item in _capture.get_children():
		if item is MeshInstance3D: item.material_override = _sample
