extends Node3D
## A horizon-aligned copy of the sphere's missing-pixel grid. One R8 texture per map,
## uploaded only when a camera frame changes coverage. No photo pixels are used.
const MAP := preload("res://scripts/toolbox/tool_panorama_map.gdshader")
const Frames := preload("res://scripts/toolbox/tool_frames.gd")
const COLS := 48
const ROWS := 24
const SIZE := Vector2(.30, .15)

var _surface: ShaderMaterial
var _texture: ImageTexture
var _last := PackedByteArray()
var _forward := Vector3.ZERO
var _longitude := .5

func _init() -> void:
	visible = false
	set_meta("menu_overlay_own", true)

func reset() -> void:
	visible = false
	_last = PackedByteArray()
	_forward = Vector3.ZERO
	_longitude = .5

func _prepare() -> void:
	_surface = ShaderMaterial.new()
	_surface.shader = MAP
	_surface.render_priority = 13
	var quad := QuadMesh.new()
	quad.size = SIZE
	var plane := MeshInstance3D.new()
	plane.mesh = quad
	plane.material_override = _surface
	plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(plane)

func _upload(grid: PackedByteArray) -> void:
	_last = grid.duplicate()
	var image := Image.create_from_data(COLS, ROWS, false, Image.FORMAT_R8, grid)
	if _texture == null:
		_texture = ImageTexture.create_from_image(image)
		_surface.set_shader_parameter("missing", _texture)
	else:
		_texture.update(image)

func update_grid(grid: PackedByteArray, to_head: Basis) -> void:
	if grid.size() != COLS*ROWS or not to_head.is_finite() or to_head.determinant() < .001:
		reset()
		return
	if _surface == null: _prepare()
	visible = true
	var forward := (to_head.transposed()*Vector3.FORWARD).normalized()
	var changed := _last != grid
	if changed: _upload(grid)
	# Skip sub-pixel head jitter. A changed grid always retargets, even at rest.
	if not changed and _forward.distance_squared_to(forward) < .00001: return
	_forward = forward
	# At either pole there is no unique longitude. Hold the last heading.
	if absf(forward.y) < .9999:
		_longitude = .5 + atan2(forward.x, -forward.z)/TAU
	var gaze := Vector2(_longitude, .5 - asin(clampf(forward.y,-1,1))/PI)
	_surface.set_shader_parameter("gaze_uv", gaze)
	# Show actual pitch in white. Only the shared horizontal guidance algorithm
	# can put a target on the map, so the arrow and diamond always agree.
	_surface.set_shader_parameter("target_uv", Frames.ring_target(grid, to_head))
