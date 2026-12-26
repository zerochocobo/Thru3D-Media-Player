extends RefCounted
## Isolated controller and on-demand eye-buffer consumer material for ChromaKey passthrough.
## Keeps pair_texture_binding.gd, video.material and file_mode_memory.gd completely unmodified.

const Memory := preload("res://scripts/file_chroma_key_memory.gd")
const PairBinding := preload("res://scripts/pair_texture_binding.gd")
const SurfaceFacing := preload("res://scripts/surface_facing.gd")

const RGBA_SHADER_PATH := "res://shaders/video_chroma.gdshader"
const OES_SHADER_PATH := "res://shaders/video_chroma_oes.gdshader"
const SUBTITLE_UNIFORMS := [
	"subtitle_texture",
	"subtitle_enabled",
	"subtitle_world_to_patch",
	"subtitle_patch_half_extent",
	"bitmap_subtitle_texture",
	"bitmap_subtitle_enabled",
	"bitmap_subtitle_rect",
	"separate_subtitles",
]

var requested := false
var active := false
var preset := Memory.DEFAULT_PRESET
var similarity := Memory.DEFAULT_SIMILARITY
var smoothness := Memory.DEFAULT_SMOOTHNESS
var despill := Memory.DEFAULT_DESPILL

var bound_uri := ""
var bound_session_id := 0
var dirty_preview := false
var user_changed := false
var suspended_session := {}
## The colour and values last set by the user: where a film without its own starts.
var start := {}

var _chroma_material: ShaderMaterial
var _rgba_shader: Shader
var _oes_shader: Shader
var _overlay_shaders := {}
var _surface_front_only := false

func wanted() -> bool:
	return requested

func is_active() -> bool:
	return requested and active

func preset_index() -> int:
	return 1 if preset == "blue" else 0

func snapshot() -> Dictionary:
	return {
		"preset": preset,
		"similarity": similarity,
		"smoothness": smoothness,
		"despill": despill,
	}

func reset_parameters() -> void:
	var from: Dictionary = start if not start.is_empty() else Memory.defaults()
	preset = from.preset
	similarity = from.similarity
	smoothness = from.smoothness
	despill = from.despill

## True when that is news to keep.
func keep_start() -> bool:
	var now := snapshot()
	if now == start: return false
	start = now
	return true

func apply_saved(entry: Dictionary) -> void:
	if entry.is_empty():
		requested = false
		active = false
		reset_parameters()
		return
	preset = str(entry.get("preset", Memory.DEFAULT_PRESET))
	if not preset in Memory.PRESETS:
		preset = Memory.DEFAULT_PRESET
	similarity = clampf(float(entry.get("similarity", Memory.DEFAULT_SIMILARITY)), Memory.SIMILARITY_LIMITS.x, Memory.SIMILARITY_LIMITS.y)
	smoothness = clampf(float(entry.get("smoothness", Memory.DEFAULT_SMOOTHNESS)), Memory.SMOOTHNESS_LIMITS.x, Memory.SMOOTHNESS_LIMITS.y)
	despill = clampf(float(entry.get("despill", Memory.DEFAULT_DESPILL)), Memory.DESPILL_LIMITS.x, Memory.DESPILL_LIMITS.y)
	requested = true
	active = false

func bind_session(uri: String, session_id: int) -> void:
	bound_uri = uri
	bound_session_id = session_id
	if session_id <= 0 or uri.is_empty():
		active = false

func accepts_frame(uri: String, session_id: int) -> bool:
	return requested and not uri.is_empty() and uri == bound_uri and session_id > 0 and session_id == bound_session_id

func set_preset(value: String) -> bool:
	if not value in Memory.PRESETS:
		return false
	if preset == value:
		return false
	preset = value
	user_changed = true
	return true

func set_parameter(key: String, value: float) -> bool:
	if not is_finite(value):
		return false
	var limits: Vector2
	match key:
		"chroma_similarity", "similarity":
			limits = Memory.SIMILARITY_LIMITS
			var clamped := clampf(snappedf(value, 0.005), limits.x, limits.y)
			if is_equal_approx(similarity, clamped): return false
			similarity = clamped
		"chroma_smoothness", "smoothness":
			limits = Memory.SMOOTHNESS_LIMITS
			var clamped := clampf(snappedf(value, 0.005), limits.x, limits.y)
			if is_equal_approx(smoothness, clamped): return false
			smoothness = clamped
		"chroma_despill", "despill":
			limits = Memory.DESPILL_LIMITS
			var clamped := clampf(snappedf(value, 0.005), limits.x, limits.y)
			if is_equal_approx(despill, clamped): return false
			despill = clamped
		_:
			return false
	dirty_preview = true
	user_changed = true
	return true

func layer_params(fisheye: bool, layout: int, half_eyes: bool, fov: float, span: Vector2, source_size: Vector2i, uv_scale: Vector2) -> PackedFloat32Array:
	return PackedFloat32Array([
		1.0 if fisheye else 0.0,
		float(layout),
		1.0 if half_eyes else 0.0,
		fov,
		span.x,
		span.y,
		float(source_size.x),
		float(source_size.y),
		uv_scale.x,
		uv_scale.y,
		float(preset_index()),
		similarity,
		smoothness,
		despill,
	])

func material_or_null() -> ShaderMaterial:
	return _chroma_material

func sync_surface_facing(front_only: bool) -> void:
	_surface_front_only = front_only
	if _chroma_material:
		SurfaceFacing.apply(_chroma_material, front_only)

func _ensure_shader(oes: bool, scene_overlay: bool) -> Shader:
	var base: Shader
	if oes:
		if not _oes_shader:
			_oes_shader = load(OES_SHADER_PATH) as Shader
		base = _oes_shader
	else:
		if not _rgba_shader:
			_rgba_shader = load(RGBA_SHADER_PATH) as Shader
		base = _rgba_shader
	if not scene_overlay or not base:
		return base
	if not _overlay_shaders.has(base):
		var overlay := Shader.new()
		overlay.code = base.code.replace("render_mode ", "render_mode depth_test_disabled, ")
		_overlay_shaders[base] = overlay
	return _overlay_shaders[base]

## Creates an isolated RGBA ShaderMaterial for standalone desktop/GPU render tests.
func create_standalone_material(scene_overlay: bool = false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = _ensure_shader(false, scene_overlay)
	apply_uniforms(mat)
	return mat

func apply_uniforms(target: ShaderMaterial) -> void:
	if not target:
		return
	target.set_shader_parameter("chroma_preset", preset_index())
	target.set_shader_parameter("chroma_similarity", similarity)
	target.set_shader_parameter("chroma_smoothness", smoothness)
	target.set_shader_parameter("chroma_despill", despill)

func sync_subtitles(base_material: ShaderMaterial) -> void:
	if not _chroma_material or not base_material:
		return
	for name in SUBTITLE_UNIFORMS:
		_chroma_material.set_shader_parameter(name, base_material.get_shader_parameter(name))

func sync_eye_buffer(panel: MeshInstance3D, binding: RefCounted, base_material: ShaderMaterial,
		geometry: int, scene_overlay: bool, cutout_priority: int) -> bool:
	if not requested or not panel or not binding or not base_material:
		return false
	if not binding.material or binding.layer or not binding.color_texture().is_valid():
		return false
	if not _chroma_material:
		_chroma_material = ShaderMaterial.new()
		SurfaceFacing.apply(_chroma_material, _surface_front_only)
	var canonical := PairBinding.source_shader(binding.material.shader)
	var oes: bool = canonical == PairBinding.DECODER_SHADER and not bool(binding.get("_enhanced"))
	var chosen := _ensure_shader(oes, scene_overlay)
	if not chosen:
		return false
	var parameters: Dictionary = binding.shared_parameters()
	for name in SUBTITLE_UNIFORMS:
		parameters[name] = base_material.get_shader_parameter(name)
	parameters["chroma_preset"] = preset_index()
	parameters["chroma_similarity"] = similarity
	parameters["chroma_smoothness"] = smoothness
	parameters["chroma_despill"] = despill
	binding.share_with(_chroma_material, parameters, false, chosen)
	_chroma_material.render_priority = cutout_priority if (scene_overlay and geometry != 0) else 0
	panel.material_override = _chroma_material
	active = true
	return true

func detach_eye_buffer(panel: MeshInstance3D, binding: RefCounted, base_material: ShaderMaterial) -> void:
	if _chroma_material:
		if binding:
			binding.unshare(_chroma_material)
		if panel and panel.material_override == _chroma_material:
			panel.material_override = base_material

func abort_and_restore(panel: MeshInstance3D, binding: RefCounted, base_material: ShaderMaterial) -> void:
	requested = false
	active = false
	dirty_preview = false
	detach_eye_buffer(panel, binding, base_material)

func reset_and_restore(panel: MeshInstance3D, binding: RefCounted, base_material: ShaderMaterial) -> void:
	abort_and_restore(panel, binding, base_material)
	bound_uri = ""
	bound_session_id = 0
	user_changed = false
	suspended_session.clear()
	reset_parameters()
