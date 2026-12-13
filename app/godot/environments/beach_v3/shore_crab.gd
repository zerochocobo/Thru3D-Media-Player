extends Node3D
## Two alternating groups of four legs. A held animal keeps moving without
## writing to the root transform owned by the hand or the throw simulation.
const MODELS := preload("res://environments/beach_v3/shore_models.res")
var parts: Array[MeshInstance3D] = []
var phase := 0.0
var detailed := false

func build(material: Material, held: bool) -> void:
	for shape in ["crab","feet_a","feet_b"]:
		var part := MeshInstance3D.new()
		part.name = shape
		part.material_override = material
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(part)
		parts.append(part)
	detailed = not held
	set_detail(held)
	set_process(held)

func set_detail(nearby: bool) -> void:
	if nearby == detailed: return
	detailed = nearby
	for part in parts:
		part.mesh = MODELS.get_meta(str(part.name) + ("_near" if detailed else "_far"))

func step(delta: float, effort: float) -> void:
	phase = fposmod(phase+delta*(3.0+effort*20.0),TAU)
	parts[0].position.y = sin(phase*2)*.0012*effort
	parts[0].rotation.z = cos(phase)*.055*effort
	for i in 2:
		var wave := phase+PI*i
		parts[i+1].position = Vector3(cos(wave)*.0035, maxf(0,sin(wave))*.005, 0.0)*effort

func _process(delta: float) -> void:
	step(delta, .78)
