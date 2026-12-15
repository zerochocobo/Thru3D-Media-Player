extends MultiMeshInstance3D
## Sparse, world-locked feedback. One instanced draw, no sorting or per-eye
## uploads. Each eye projects the same measured centres through its own view.
const SCAN := preload("res://scripts/toolbox/tool_scan.gd")
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;
uniform float flash = 0.0;
varying flat vec4 tint;

void vertex() {
	vec4 centre = MODELVIEW_MATRIX[3];
	float depth = max(-centre.z, 0.0);
	float sigma = length(MODELVIEW_MATRIX[0].xyz);
	float fresh = INSTANCE_CUSTOM.a * flash;
	// Bound angular size so distant points stay readable but nearby
	// surfaces remain visible between the samples.
	float radius = clamp(sigma, depth * .0037, depth * .007);
	centre.xy += VERTEX.xy * (2.0 * radius) * (1.0 + .26 * fresh);
	POSITION = PROJECTION_MATRIX * centre;
	vec3 base = mix(INSTANCE_CUSTOM.rgb, vec3(.18, .98, .85), .65);
	tint = vec4(mix(base, vec3(.85, 1.0, .94), .82 * fresh), .78 + .22 * fresh);
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float g = exp2(-5.0 * dot(q, q));
	// A dark, feathered edge against pale subjects and a luminous centre
	// against dark subjects. No additive wash over the camera image.
	vec3 rgb = mix(vec3(.015, .08, .14), tint.rgb, smoothstep(.28, .64, g));
	ALBEDO = OUTPUT_IS_SRGB ? rgb : pow(rgb, vec3(2.2));
	ALPHA = g * tint.a;
}
"""

var _flash := 0.0

func _init() -> void:
	top_level = true
	set_meta("menu_overlay_own", true)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hide()

func _ready() -> void:
	# Godot auto-enables scripts that implement _process on entering the tree.
	set_process(multimesh != null and _flash > 0.0)

func _prepare(capacity: int) -> void:
	if not material_override:
		var shader := Shader.new()
		shader.code = SHADER
		var material := ShaderMaterial.new()
		material.shader = shader
		material.render_priority = -100 # Leave the reticle and controls in front.
		material_override = material
	if multimesh and multimesh.instance_count == capacity: return
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_custom_data = true
	mesh.mesh = QuadMesh.new()
	mesh.instance_count = capacity
	multimesh = mesh

func apply_snapshot(snapshot: Dictionary, world_scale: float) -> void:
	var data: PackedFloat32Array = snapshot.get("instances", PackedFloat32Array())
	var capacity := data.size() / 16
	var count := int(snapshot.get("visible", 0))
	if count < 1 or count > capacity or capacity > SCAN.PREVIEW_LIMIT or data.size() % 16 != 0 \
			or not snapshot.get("bounds") is AABB or not is_finite(world_scale) or world_scale <= 0:
		reset()
		return
	_prepare(capacity)
	global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * world_scale), Vector3.ZERO)
	multimesh.custom_aabb = snapshot.bounds
	multimesh.buffer = data
	multimesh.visible_instance_count = count
	_flash = 1.0
	material_override.set_shader_parameter("flash", _flash)
	set_process(true)
	show()

func _process(delta: float) -> void:
	if not multimesh or not material_override:
		set_process(false)
		return
	_flash = move_toward(_flash, 0.0, delta / .70)
	material_override.set_shader_parameter("flash", _flash)
	if _flash == 0.0: set_process(false)

func reset() -> void:
	hide()
	set_process(false)
	_flash = 0.0
	multimesh = null
