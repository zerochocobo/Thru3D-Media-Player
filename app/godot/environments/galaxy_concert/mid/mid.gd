extends Node3D
## Guests four to fourteen metres from the viewer. The atlas, relief surfaces
## and seats are all baked offline. Only the shared show state changes per frame.
const MOTION := preload("res://environments/galaxy_concert/mid/motion.gdshader")
const HALO := preload("res://environments/galaxy_concert/mid/halo.gdshader")

var count := 0
var glow := ShaderMaterial.new()
var material := ShaderMaterial.new()
var _rows: PackedScene


## Only the standalone audience preview runs without the worker-loaded resources.
func _init(rows: PackedScene = null, bodies: Texture2D = null, arms: Texture2D = null) -> void:
	_rows = rows if rows else load("res://environments/galaxy_concert/mid/rows.scn")
	material.shader = MOTION
	material.set_shader_parameter("bodies", bodies if bodies else load("res://environments/galaxy_concert/mid/bodies.webp"))
	material.set_shader_parameter("arms", arms if arms else load("res://environments/galaxy_concert/mid/arms.webp"))


func _ready() -> void:
	glow.shader = HALO
	var rows := _rows.instantiate()
	_rows = null
	count = int(rows.get_meta("count"))
	for block: MeshInstance3D in rows.get_children():
		block.material_override = glow if block.name == &"Glow" else material
	add_child(rows)


func step(clock: float, wave: float, sync: float, color: Color, spill: Color) -> void:
	var fan := Vector3(color.r, color.g, color.b)
	var direction := clampf(wave, -1., 1.)
	var follow := clampf(sync, 0., 1.)
	_step_batch(material, clock, direction, follow, fan)
	_step_batch(glow, clock, direction, follow, fan)
	material.set_shader_parameter("screen", Vector3(spill.r, spill.g, spill.b))


func _step_batch(paint: ShaderMaterial, clock: float, wave: float, sync: float, fan: Vector3) -> void:
	paint.set_shader_parameter("clock", clock)
	paint.set_shader_parameter("wave", wave)
	paint.set_shader_parameter("follow", sync)
	paint.set_shader_parameter("fan", fan)
