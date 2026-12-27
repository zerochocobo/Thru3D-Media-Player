extends RefCounted
## Picture quality mode for a web page: the film's own denoising and sharpening, then its colours.
const Kernels := preload("res://pcvr/picture_glsl.gd")
const GRADE := """shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D pc_frame : filter_nearest,repeat_disable;
uniform vec3 gain;
uniform vec3 gamma;
uniform vec3 offset;
uniform vec2 look; // contrast, saturation
void fragment() {
	vec3 c = (texture(pc_frame, UV).rgb * gain - vec3(0.5)) * look.x + vec3(0.5) + offset;
	c = pow(max(c, vec3(0.0)), gamma);
	COLOR = vec4(clamp(mix(vec3(dot(c, vec3(0.2126, 0.7152, 0.0722))), c, look.y), vec3(0.0), vec3(1.0)), 1.0);
}"""
# The cut-out page of a stereo pair keeps its own alpha.
const ALPHA := """shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D pc_frame : filter_nearest,repeat_disable;
uniform sampler2D cut : filter_nearest,repeat_disable;
void fragment() { COLOR = vec4(texture(pc_frame, UV).rgb, texture(cut, UV).a); }"""
var passes: Array[SubViewport] = []
var recipe := []
var serial := -1
var output: Texture2D
static var _shaders := {}

func clear() -> void:
	for port in passes:
		if is_instance_valid(port): port.queue_free()
	passes.clear()
	recipe.clear()
	output = null

func _pass(owner: Node, code: String, size: Vector2i, values: Dictionary) -> void:
	if not _shaders.has(code):
		_shaders[code] = Shader.new()
		_shaders[code].code = code
	var filter := ShaderMaterial.new()
	filter.shader = _shaders[code]
	filter.set_shader_parameter("pc_frame",output)
	for key: String in values: filter.set_shader_parameter(key,values[key])
	var port := SubViewport.new()
	port.size = size
	port.disable_3d = true
	port.transparent_bg = code==ALPHA
	port.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var quad := ColorRect.new()
	quad.size = size
	quad.material = filter
	port.add_child(quad)
	owner.add_child(port)
	# A pass draws before the one that reads it.
	if not passes.is_empty(): passes.back().reparent(port,false)
	passes.append(port)
	output = port.get_texture()

## The page to show. Look: WebBrowserPanel.look_for(), empty without anything to do.
## Goal: the size super resolution makes of it, zero to keep its own.
func apply(owner: Node, frame: Texture2D, look: PackedFloat32Array, eyes: int, cut: bool, number: int, goal := Vector2i.ZERO) -> Texture2D:
	if look.is_empty():
		if not passes.is_empty(): clear()
		return frame
	var size := Vector2i(frame.get_size())
	if goal==Vector2i.ZERO: goal = size
	var next := [frame.get_rid(),size,eyes,cut,look,goal]
	if next!=recipe:
		clear()
		recipe = next
		serial = -1
		output = frame
		var shape := {"source":Vector2(size),"eyes":Vector2(eyes,1)}
		if look[14]>0.0: _pass(owner,Kernels.DENOISE,size,shape.merged({"setting":Vector2(look[13],look[14])}))
		if goal!=size:
			_pass(owner,Kernels.EASU,goal,shape.merged({"setting":Vector2.ZERO}))
			size = goal
			shape.source = Vector2(size)
		if look[0]>0.0: _pass(owner,Kernels.RCAS,size,shape.merged({"setting":Vector2(minf(look[0],1.0),maxf(0.0,look[0]-1.0))}))
		if look[1]>0.0: _pass(owner,GRADE,size,{"gain":Vector3(look[2],look[3],look[4]),"gamma":Vector3(look[5],look[6],look[7]),
			"offset":Vector3(look[8],look[9],look[10]),"look":Vector2(look[11],look[12])})
		if cut: _pass(owner,ALPHA,size,{"cut":frame})
	if number!=serial:
		serial = number
		for port in passes: port.render_target_update_mode = SubViewport.UPDATE_ONCE
	return output
