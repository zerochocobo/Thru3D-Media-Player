extends RefCounted
## The intermediate viewports update only when the decoder presents a new
## image or a setting changes. Never sample across a stereo boundary.
const Kernels := preload("res://pcvr/picture_glsl.gd")
var passes := []
var recipe := []
var presented := -1
var pair_serial := -1
var output := Vector2i.ZERO
var shaders := {}

func clear(video: Node) -> void:
	if not recipe.is_empty() and video.material:
		video.material.set_shader_parameter("color_texture",(video.vision.pair.output if video._binding.warped else video._desktop_texture))
		video.material.set_shader_parameter("sharpness",video.sharpness)
	for entry in passes:
		entry.filter.set_shader_parameter("pc_frame",null)
		entry.port.render_target_update_mode = SubViewport.UPDATE_DISABLED
		entry.port.queue_free()
	passes.clear()
	recipe.clear()
	output = Vector2i.ZERO
	presented = -1

func _stage(video: Node,code: String,frame: Texture2D,size: Vector2i,eyes: Vector2,setting: Vector2) -> Texture2D:
	if not shaders.has(code):
		var shader := Shader.new()
		shader.code = code
		shaders[code] = shader
	var filter := ShaderMaterial.new()
	filter.shader = shaders[code]
	filter.set_shader_parameter("source",Vector2(frame.get_size()))
	filter.set_shader_parameter("eyes",eyes)
	filter.set_shader_parameter("pc_frame",frame)
	filter.set_shader_parameter("setting",setting)
	var port := SubViewport.new()
	port.size = size
	port.disable_3d = true
	port.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var quad := ColorRect.new()
	quad.size = size
	quad.material = filter
	port.add_child(quad)
	# Nest the previous pass beneath its consumer to order all draws in one frame.
	video.add_child(port)
	if not passes.is_empty(): passes.back().port.reparent(port,false)
	passes.append({"port":port,"filter":filter})
	return port.get_texture()

func tick(video: Node,pts: int) -> void:
	if not video.picture_quality or not video.picture_quality_available():
		if not recipe.is_empty(): clear(video)
		return
	var frame: Texture2D = (video.vision.pair.output if video._binding.warped else video._desktop_texture)
	var size := Vector2i(frame.get_size())
	var stereo: bool = video.stereo_sbs or video._binding.warped
	var eyes := Vector2(2 if stereo and not video.top_bottom else 1,2 if stereo and video.top_bottom else 1)
	var level: int = 0 if video.upscale_overloaded else video.picture_upscale
	var sharpen: float = video.sharpen_strength(video.picture_sharpness)
	var smooth: Vector2 = video.DENOISE[video.picture_denoise]
	var next := [frame.get_rid(),size,eyes,level,sharpen,smooth,video.geometry]
	if next!=recipe:
		clear(video)
		recipe = next
		var sizes: Dictionary = video.picture_upscale_sizes()
		output = sizes.maximum if level==2 else (sizes.moderate if level==1 else size)
		if video._binding.warped: output = size
		if output.x<=0 or output.y<=0 or output.x*output.y>16777216: output = size
		if smooth.y>0:
			frame = _stage(video,Kernels.DENOISE,frame,size,eyes,smooth)
		if output!=size:
			frame = _stage(video,Kernels.EASU,frame,output,eyes,Vector2.ZERO)
		if sharpen>0:
			frame = _stage(video,Kernels.RCAS,frame,output,eyes,Vector2(minf(sharpen,1),maxf(0,sharpen-1)))
		video.material.set_shader_parameter("color_texture",frame)
		video.material.set_shader_parameter("sharpness",0.0)
	if pts!=presented or pair_serial!=video.vision.pair.serial:
		pair_serial = video.vision.pair.serial
		for entry in passes: entry.port.render_target_update_mode = SubViewport.UPDATE_ONCE
		presented = pts
