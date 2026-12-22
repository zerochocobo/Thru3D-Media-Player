extends RefCounted
## A small one-shot render target samples the decoder's texture. In particular,
## never call get_image() on the decoder texture (up to 8192 x 4096).
const Inference := preload("res://pcvr/inference.gd")
var worker := Inference.new()
var target: SubViewport
var sampler: TextureRect
var preview: ImageTexture
var active := ""
var fallback_shown := false
var depth_flags := 0 # 4: still photo, 8: web surface
var pair := preload("res://pcvr/depth_pair.gd").new()
var raw := PackedByteArray()
var fill := false
var fade := false
var full_size := false
var matte_interval := 33
var content := Vector4(0,0,1,1)
var mask_worker: RefCounted
var mask_only := false
var matte_model := "matte"
var matte_cpu := false
var depth_cpu := false
var layout := -1
var scheduled := false
var generation := 0
var next := 0
var last := -1
var shown := -1
var completed := 0
var failed := false

func _setup(owner: Node) -> void:
	if target: return
	target = SubViewport.new()
	target.disable_3d = true
	target.render_target_update_mode = SubViewport.UPDATE_DISABLED
	target.transparent_bg = false
	sampler = TextureRect.new()
	sampler.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	sampler.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var shader := Shader.new()
	shader.code = """
shader_type canvas_item;
render_mode unshaded;
uniform bool stacked = false;
uniform vec4 content_rect = vec4(0.,0.,1.,1.);
void fragment() {
	vec2 p = clamp((UV-content_rect.xy)/content_rect.zw,vec2(0.),vec2(1.));
	if (stacked) {
		p.x = fract(UV.x * 2.0);
		p.y = (UV.y + floor(UV.x * 2.0)) * 0.5;
	}
	COLOR = vec4(texture(TEXTURE, p).rgb, 1.0);
}
"""
	var sample_material := ShaderMaterial.new()
	sample_material.shader = shader
	sampler.material = sample_material
	target.add_child(sampler)
	owner.add_child(target)

# A jump leaves the last complete picture and its depth on screen until the
# new place has its own. Clearing both would flash flat or opaque.
const HOLD_MS := 500
var held := false
var stale_at := 0

func hold(owner: Node) -> void:
	if shown<0 or failed:
		clear(owner)
		return
	if mask_worker: mask_worker.hold(owner)
	generation += 1
	scheduled = false
	last = -1
	next = 0
	if not held: stale_at = 0 # dragging the timeline shares one limit
	held = true
	if target: target.render_target_update_mode = SubViewport.UPDATE_DISABLED
	worker.invalidate()

func cancel_sample() -> void:
	held = false
	stale_at = 0
	generation += 1
	scheduled = false
	last = -1
	shown = -1
	next = 0
	layout = -1
	failed = false
	preview = null
	if target:
		target.render_target_update_mode = SubViewport.UPDATE_DISABLED
		sampler.texture = null

func reset_matte(owner: Node) -> void:
	# Toggling the cutout on a paused stereo picture should not invalidate
	# its depth, its GPU targets or its outstanding inference.
	if mask_worker:
		mask_worker.clear(owner,true)
		mask_worker = null
	if owner.material:
		owner.material.set_shader_parameter("alpha_texture",null)
		owner.material.set_shader_parameter("alpha_enabled",false)
		owner.material.set_shader_parameter("pc_warped_matte",false)
	owner.alpha_enabled = false

func clear(owner: Node, release := false) -> void:
	cancel_sample()
	if mask_worker:
		mask_worker.clear(owner,true)
		mask_worker = null
	if not mask_only:
		raw.clear()
		if release: pair.clear()
		else: pair.invalidate()
		if owner._binding.warped and owner.material:
			owner.material.set_shader_parameter("color_texture",owner._desktop_texture)
			owner.material.set_shader_parameter("stereo_sbs",owner.stereo_sbs)
		owner._binding.warped = false
		owner._binding.ticket = {}
		if owner.material: owner.material.set_shader_parameter("pc_depth_map",null)
	if owner.material:
		owner.material.set_shader_parameter("pc_warped_matte",false)
		owner.material.set_shader_parameter("alpha_texture", null)
		owner.material.set_shader_parameter("alpha_enabled", false)
		if not mask_only: owner.material.set_shader_parameter("depth_enabled", false)
	owner.alpha_enabled = false
	if not mask_only: owner.depth_enabled = false
	if release:
		if is_instance_valid(target): target.queue_free()
		target = null
		sampler = null
		worker.stop()
		active = ""
	else: worker.invalidate()

func _sampled(token: int, pts: int) -> void:
	if token != generation: return
	scheduled = false
	if not is_instance_valid(target): return
	var sample := target.get_texture().get_image()
	if not sample or sample.is_empty() or sample.get_size() != target.size:
		failed = true
		return
	sample.convert(Image.FORMAT_RGBA8)
	var step := clampi(roundi(float(pts-last)/16.667),1,60) if last>=0 else 1
	if not worker.send(active,sample.get_data(),(step<<8) | (2 if layout>0 else 0) | depth_flags,pts):
		failed = true
	last = pts

func _depth_frame(owner: Node, pts: int, size: Vector2i) -> void:
	if raw.is_empty(): return
	var params := pair.options(owner._desktop_texture,owner.DEPTH_SHIFT*owner.depth_strength,
		owner.DepthPosition.convergence(owner.depth_position),owner.depth_view_turns(),content,
		fill and not owner.pip.active(),4096 if full_size else 2048)
	var matte: Texture2D = mask_worker.preview if mask_worker and owner.alpha_requested and owner.alpha_enabled else null
	if matte and params.layered:
		params.matte = RenderingServer.texture_get_native_handle(matte.get_rid())
		params.mask_serial = mask_worker.completed
		if not params.matte: params.layered = false
	params.foreground = owner.DepthForeground.scale(owner.depth_foreground)
	params.fade = fade
	params.trim = owner.BlackBars.turned(owner.BlackBars.mirrored(owner._trim,owner.active_mirror()),
		int(owner.media.last_pair.get("rotation_degrees",0)))
	if not pair.render(owner._desktop_texture,raw,params,pts): return
	var warped := pair.output!=null
	owner.material.set_shader_parameter("pc_warped_matte",warped and matte!=null)
	if matte: owner.material.set_shader_parameter("alpha_texture",pair.output if warped else matte)
	if not warped:
		var mask := Image.create_from_data(size.x*2,size.y,false,Image.FORMAT_R8,pair.limited)
		if preview: preview.update(mask)
		else: preview = ImageTexture.create_from_image(mask)
		owner.material.set_shader_parameter("pc_depth_map",preview)
		owner.material.set_shader_parameter("depth_shift",params.shift)
	if warped!=owner._binding.warped or owner.pc_picture.recipe.is_empty():
		owner.material.set_shader_parameter("color_texture",pair.output if warped else owner._desktop_texture)
	# Shared quality controls read both the source and actual per-eye budget.
	owner._binding.ticket = {"width":params.size.x,"height":params.size.y,
		"warp_width":params.eye.x*2,"warp_height":params.eye.y} if warped else {}
	owner._binding.warped = warped
	owner.material.set_shader_parameter("stereo_sbs",warped or owner.stereo_sbs)
	owner.material.set_shader_parameter("depth_enabled",not warped)
	owner.depth_enabled = true

func tick(owner: Node, pts: int) -> void:
	var wanted := "depth" if owner.depth_requested and not mask_only else (matte_model if owner.alpha_requested else "")
	if wanted.is_empty(): return
	var stereo := (2 if owner.top_bottom else 1) if owner.stereo_sbs else 0
	if wanted != active or stereo != layout:
		clear(owner, active!=wanted)
		fallback_shown = false
		active = wanted
		layout = stereo
	_setup(owner)
	var depth := wanted=="depth"
	if depth and owner.alpha_requested:
		if not mask_worker:
			mask_worker = get_script().new()
			mask_worker.mask_only = true
		mask_worker.matte_model = matte_model
		mask_worker.matte_cpu = matte_cpu
		mask_worker.matte_interval = matte_interval
		mask_worker.tick(owner,pts)
	worker.force_cpu = depth_cpu if depth else matte_cpu
	var size := Vector2i(512,288) if depth else Vector2i(256,256)
	var result := worker.poll()
	if result.has("data") and not fallback_shown and worker.backend=="CPU" and not worker.force_cpu:
		fallback_shown = true
		owner.pc_model_message("Using CPU")
	if failed or result.has("error") or (result.has("data") and result.data.size()!=2*size.x*size.y):
		clear(owner,true)
		if depth:
			owner.depth_requested = false
			owner.auto_depth = false
			owner.media.playback["depth_error"] = "3D unavailable"
		else:
			owner.alpha_requested = false
			owner.media.playback["alpha_error"] = "AI unavailable"
		owner.pc_model_message("3D unavailable" if depth else "AI unavailable")
		push_warning("PCVR inference unavailable, continuing video playback")
		owner.changed.emit()
		return
	if result.has("retry"): last = -1
	if result.has("data"):
		if absi(pts-int(result.pts)) <= (400 if owner.requested_play else 40):
			if depth:
				raw = result.data
				pair.revision += 1
				_depth_frame(owner,pts,size)
			else:
				var mask := Image.create_from_data(size.x*2,size.y,false,Image.FORMAT_R8,result.data)
				if preview: preview.update(mask)
				else: preview = ImageTexture.create_from_image(mask)
				owner.material.set_shader_parameter("alpha_texture",preview)
				owner.material.set_shader_parameter("model_size",Vector2(size))
				owner.material.set_shader_parameter("model_content_rect",content)
				owner.material.set_shader_parameter("alpha_enabled",true)
				owner.alpha_enabled = true
			completed += 1
			var first := shown < 0
			shown = result.pts
			held = false
			stale_at = 0
			if first: owner.changed.emit()
		else:
			worker.invalidate()
			last = -1
	var now := Time.get_ticks_msec()
	if held or (shown>=0 and pts-shown>500):
		if stale_at==0: stale_at = now
		if now-stale_at>HOLD_MS:
			clear(owner)
			layout = stereo
			return
	else: stale_at = 0
	if depth and not held: _depth_frame(owner,pts,size)
	if worker.busy() or scheduled or pts==last or now<next: return
	next = now + maxi(80 if worker.backend == "CPU" else 0,33 if depth else matte_interval)
	sample_texture(owner,owner._desktop_texture,size,stereo,pts)

func sample_texture(owner: Node, texture: Texture2D, size: Vector2i, stereo: int, pts: int) -> void:
	_setup(owner)
	var dimensions := Vector2i(size.x*(2 if stereo else 1),size.y)
	target.size = dimensions
	sampler.size = Vector2(dimensions)
	sampler.texture = texture
	if depth_flags & 4:
		var scale := minf(float(size.x)/texture.get_width(),float(size.y)/texture.get_height())
		var actual := (texture.get_size()*scale).round().clamp(Vector2.ONE,Vector2(size))
		var offset := ((Vector2(size)-actual)*0.5).floor()
		content = Vector4(offset.x/size.x,offset.y/size.y,actual.x/size.x,actual.y/size.y)
		if active.begins_with("photo-"):
			depth_flags = 4 | 16 | ((int(actual.x)-1)<<12) | ((int(actual.y)-1)<<22)
		else:
			depth_flags = 4 | 16 | ((int(actual.x)-1)<<14) | ((int(actual.y)-1)<<23)
	sampler.material.set_shader_parameter("content_rect",content)
	sampler.material.set_shader_parameter("stacked",stereo==2)
	scheduled = true
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.frame_post_draw.connect(_sampled.bind(generation,pts),CONNECT_ONE_SHOT)
