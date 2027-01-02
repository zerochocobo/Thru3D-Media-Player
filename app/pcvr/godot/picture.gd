extends RefCounted
## The intermediate viewports update only when the decoder presents a new
## image or a setting changes. Never sample across a stereo boundary.
const Kernels := preload("res://pcvr/picture_glsl.gd")
const Between := preload("res://pcvr/between.gd")
var passes := []
var recipe := []
var presented := -1
var pair_serial := -1
var output := Vector2i.ZERO
var shaders := {}
## The headset's own frame interpolation and Anime4K. They need Godot's WGL context.
var native: Object
var refused := false # Anime4K: this GPU cannot compile the networks
var _turned_away := 0 # pictures in a row without the memory for them
var _release_at := 0
var overloaded := "" # "between" or "anime4k", for this file
var between: RefCounted
var enhanced: ImageTexture
var enhanced_state := ""
var enhanced_mode := []

func supported() -> bool:
	if not native:
		if not ClassDB.class_exists("PcvrPicture"): return false
		native = ClassDB.instantiate("PcvrPicture")
	return native.supported()

func delay_ms() -> float: return between.delay_ms() if between else 0.0

func stop_between(reason := "") -> void:
	if between: between.clear(native)
	between = null
	if not reason.is_empty(): _overload("between",reason)

func _release_enhanced() -> void:
	if _release_at and Time.get_ticks_msec()>=_release_at:
		_release_at = 0
		native.anime4k_release()

func _stop_enhanced(reason := "") -> void:
	# Linking the networks takes seconds and cannot be broken off. The next film may want them too.
	if enhanced and native: _release_at = Time.get_ticks_msec()+20000
	_release_enhanced()
	enhanced = null
	_turned_away = 0
	enhanced_state = ""
	enhanced_mode = []
	if not reason.is_empty(): _overload("anime4k",reason)

func _overload(which: String, reason: String) -> void:
	overloaded = which
	preload("res://scripts/diagnostic_log.gd").record("pcvr_picture_stopped",{"kind":which,"reason":reason,"size":[output.x,output.y]})

func clear(video: Node) -> void:
	stop_between()
	_stop_enhanced()
	overloaded = ""
	presented = -1
	_unbind(video)

func _unbind(video: Node) -> void:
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

## One of Anime4K's modes in place of denoising and super resolution. Until its networks are
## linked, on their own thread, the picture stays as it is.
func _enhance(frame: Texture2D, size: Vector2i, mode: Vector3i, fresh: bool) -> Texture2D:
	var key := [frame.get_rid(),size,mode]
	if key!=enhanced_mode:
		enhanced_mode = key
		var large := size*(1<<mode.z)
		if not enhanced or Vector2i(enhanced.get_size())!=large:
			enhanced = ImageTexture.create_from_image(Image.create_empty(large.x,large.y,false,Image.FORMAT_RGBA8))
		fresh = true
	_release_at = 0
	if fresh or enhanced_state!="ready":
		enhanced_state = native.anime4k(RenderingServer.texture_get_native_handle(frame.get_rid()),size,
			RenderingServer.texture_get_native_handle(enhanced.get_rid()),Vector2i(enhanced.get_size()),mode)
		if enhanced_state=="failed": refused = true
		_turned_away = _turned_away+1 if enhanced_state=="refused" else 0
		if _turned_away>=60: _stop_enhanced("memory")
	return enhanced if enhanced_state=="ready" else null

func tick(video: Node,pts: int) -> void:
	if not video.picture_quality or not video.picture_quality_available():
		_release_enhanced()
		if not recipe.is_empty():
			clear(video)
			video.pc_sync_delay()
		return
	var frame: Texture2D = (video.vision.pair.output if video._binding.warped else video._desktop_texture)
	var size := Vector2i(frame.get_size())
	var stereo: bool = video.stereo_sbs or video._binding.warped
	var eyes := Vector2(2 if stereo and not video.top_bottom else 1,2 if stereo and video.top_bottom else 1)
	var level: int = 0 if video.upscale_overloaded else video.picture_upscale
	var sharpen: float = video.sharpen_strength(video.picture_sharpness)
	var smooth: Vector2 = video.DENOISE[video.picture_denoise]
	var fresh: bool = pts!=presented or pair_serial!=video.vision.pair.serial
	presented = pts
	pair_serial = video.vision.pair.serial
	if video.picture_interpolating() and not video.reverse.active:
		if not between: between = Between.new()
		fresh = between.tick(native,frame,size,int(eyes.x),pts,pair_serial,video.playback_speed,
			video.requested_play and video.media.state=="playing",video.picture_interpolation_limit)
		if between.failed or between.timeline.overloaded: stop_between("failed" if between.failed else "slow")
		else: frame = between.output
	elif between: stop_between()
	var mode: Vector3i = video.pc_anime4k_mode()
	if mode==Vector3i.ZERO: _stop_enhanced()
	else:
		var better := _enhance(frame,size,mode,fresh)
		if better:
			frame = better
			level = 0
			smooth = Vector2.ZERO
	video.pc_sync_delay()
	var next := [frame.get_rid(),size,eyes,level,sharpen,smooth,video.geometry]
	if next!=recipe:
		_unbind(video)
		recipe = next
		fresh = true
		var sizes: Dictionary = video.picture_upscale_sizes()
		output = sizes.maximum if level==2 else (sizes.moderate if level==1 else size)
		if frame==enhanced: output = Vector2i(enhanced.get_size())
		elif video._binding.warped: output = size
		if output.x<=0 or output.y<=0 or output.x*output.y>16777216: output = size
		if smooth.y>0:
			frame = _stage(video,Kernels.DENOISE,frame,size,eyes,smooth)
		if output!=Vector2i(frame.get_size()):
			frame = _stage(video,Kernels.EASU,frame,output,eyes,Vector2.ZERO)
		if sharpen>0:
			frame = _stage(video,Kernels.RCAS,frame,output,eyes,Vector2(minf(sharpen,1),maxf(0,sharpen-1)))
		video.material.set_shader_parameter("color_texture",frame)
		video.material.set_shader_parameter("sharpness",0.0)
	if fresh:
		for entry in passes: entry.port.render_target_update_mode = SubViewport.UPDATE_ONCE
