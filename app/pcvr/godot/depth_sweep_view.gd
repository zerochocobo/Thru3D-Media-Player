extends RefCounted
## 2D to 3D by the viewer's own switch: the flat picture leaves in a sweep while its 3D plays under it.
## The headset holds a still copy of the picture for this (video_mode_transition.gd). Here the decoder's
## own texture stays flat all the while, so the part not yet reached goes on playing.
const Geometry := preload("res://scripts/video_geometry.gd")
const SECONDS := preload("res://scripts/video_mode_transition.gd").SWEEP_SECONDS
var wanted := false # by the viewer, not as the film was last left
var _flat: MeshInstance3D
var _tween: Tween

## Before the first 3D picture goes onto the screen.
func begin(video: Node3D) -> void:
	end()
	var asked := wanted
	wanted = false
	var screen: MeshInstance3D = video.panel
	if not asked or not video.depth_sweep or video.alpha_requested or video.geometry!=Geometry.Geometry.FLAT \
			or not screen or not screen.is_visible_in_tree() or not screen.mesh: return
	var material: ShaderMaterial = video.material.duplicate()
	material.next_pass = null
	_flat = MeshInstance3D.new()
	_flat.name = "FlatPictureLeaving"
	_flat.mesh = screen.mesh
	_flat.layers = screen.layers
	_flat.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flat.sorting_offset = 0.02 # above the new picture, still under the captions
	_flat.material_override = material
	screen.add_child(_flat)
	var turned := deg_to_rad(video.screen_rotation)
	_move(0.0,material,turned)
	_tween = _flat.create_tween()
	_tween.tween_method(_move.bind(material,turned),0.0,1.0,SECONDS)
	_tween.tween_callback(end)

static func _move(done: float, material: ShaderMaterial, turned: float) -> void:
	material.set_shader_parameter("held_sweep",Vector3(cos(turned),-sin(turned),maxf(0.0001,smoothstep(0.0,1.0,done))))

func running() -> bool: return is_instance_valid(_flat)

func end() -> void:
	if _tween: _tween.kill()
	_tween = null
	if is_instance_valid(_flat): _flat.queue_free()
	_flat = null
