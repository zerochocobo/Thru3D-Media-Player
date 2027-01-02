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
var matte_size := 320
var _side := 0 # of the picture the model has in hand
var _portrait_width := 0 # Only send the visible pixels. The worker handles margins for tall mono video.
var _portrait_pixels := PackedByteArray()
var _held_picture: ImageTexture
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
# The decoder hands out small copies of pictures that are still to come. Their depth or mask waits here
# for its picture, instead of following the picture that it was made from by a tenth of a second.
var ready: Array[Dictionary] = []
var lead := 80.0
var _source: Texture2D
var _asked := 0
var _run := 0.0 # milliseconds, as seen from here
var _plain_until := 0 # Nothing could be had early. The picture on the screen serves until then.
var _plain_ms := 1000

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
const ASK_MS := 36
# A second request waits out the first. That pays while the model is quick. A slow one would only make
# older answers of it, and past the queue of decoded pictures there is nothing to have early.
const PAIR_MS := 70.0
const AHEAD_MS := 180.0
var held := false
var stale_at := 0

# A graphics card takes seconds to get a model ready, and a minute when the computer is busy. The processor
# stands in from the third second, so the effect does not wait for it.
const STANDIN_MS := 3000
# Switching the effect off and on, or the next film, finds the model still loaded.
const REST_MS := 180000
const SEEN := "user://pcvr-models.cfg"
var standin: RefCounted
var settled := false # something has been shown since the effect was switched on
var _standin_failed := false
var _told := 0
var _rest_until := 0

func _live() -> RefCounted: return standin if standin else worker

static func _graphics() -> String:
	return RenderingServer.get_video_adapter_name()+" "+RenderingServer.get_video_adapter_api_version()

## The driver keeps what it compiled. Only the first start on this card and driver takes long.
static func seen(model: String) -> bool:
	var file := ConfigFile.new()
	return file.load(SEEN)==OK and str(file.get_value("ready",Inference.ready_name(model),""))==_graphics()

func _dismiss() -> void:
	if standin: standin.stop()
	standin = null
	worker.patient = false
	_run = 0.0

func _answer() -> Dictionary:
	var result: Dictionary = worker.poll()
	var pid := int(worker.child.get("pid",0))
	if worker.verified and pid!=_told:
		_told = pid
		preload("res://scripts/diagnostic_log.gd").record("pcvr_model_ready",{"model":worker.mode,"backend":str(worker.backend).to_lower(),
			"wait_ms":Time.get_ticks_msec()-worker.started,"stand_in":standin!=null})
		if worker.backend=="DirectML" and not seen(worker.mode):
			var file := ConfigFile.new()
			file.load(SEEN)
			file.set_value("ready",Inference.ready_name(worker.mode),_graphics())
			file.save(SEEN)
	if not standin:
		if mask_only or _standin_failed or worker.verified or worker.cpu or not worker.busy() \
				or Time.get_ticks_msec()-worker.submitted<STANDIN_MS: return result
		standin = Inference.new()
		standin.force_cpu = true
		worker.patient = true
		last = -1
		return {}
	if worker.verified: # What it just answered is about a picture of seconds ago.
		_dismiss()
		last = -1
		return {}
	if worker.cpu:
		var given_up := worker
		worker = standin
		standin = null
		worker.take_over()
		given_up.stop()
		return worker.poll()
	result = standin.poll()
	if result.has("error"):
		_dismiss()
		worker.patient = false
		_standin_failed = true
		return {}
	return result

## Every frame. Without the effect the model stays loaded for a while, then its process goes.
func rest(wanted: bool) -> void:
	if wanted or worker.child.is_empty():
		_rest_until = 0
		if not wanted and not worker.mode.is_empty(): worker.stop() # The graphics card gets another try next time.
		return
	var now := Time.get_ticks_msec()
	if _rest_until==0: _rest_until = now+REST_MS
	if worker.busy(): worker.poll()
	elif now>=_rest_until: worker.stop()

func stop() -> void:
	_dismiss()
	worker.stop()

# The processor's answers come later than a graphics card's. A relief from a second ago beats none.
# An outline that old no longer fits the person.
func _late() -> int: return 400 if _live().backend!="CPU" else 1200 if active=="depth" else 600
func _stale() -> int: return 500 if _live().backend!="CPU" else _late()+800

func _forget_ahead() -> void:
	ready.clear()
	_asked = 0
	if not is_instance_valid(_source): return
	_source.remove_meta("pcvr_ahead_%d"%int(mask_only))
	_source.remove_meta("pcvr_want_%d"%int(mask_only))

# False: the model has to take the picture on the screen. Else the next one is on its way,
# asked for just early enough to lie ready when the model comes free.
func _ask_ahead(owner: Node, size: Vector2i, now: int) -> bool:
	if _source!=owner._desktop_texture:
		_forget_ahead()
		_source = owner._desktop_texture
	if not owner.requested_play or shown<0 or held or _run>AHEAD_MS or now<_plain_until or not _source.get_meta("pcvr_gpu",false) or _source.get_meta("pcvr_dolby",false):
		_forget_ahead()
		return false
	if _asked==0 and now>=(maxi(next,_live().submitted+int(_run)) if _taken() else next)-ASK_MS:
		_asked = now
		_source.set_meta("pcvr_want_%d"%int(mask_only),Vector4i(size.x*(2 if layout>0 else 1),size.y,layout,roundi(lead)))
	return true

func _taken() -> bool: return _live().busy() if _run>PAIR_MS else _live().full()

# The decoder updates its texture in place, even on a paused seek. Retain the
# small input to the last accepted portrait mask, never a full video readback.
static func _with_portrait(_mask: PackedByteArray, rgba: PackedByteArray) -> Dictionary:
	return {"portrait_rgba":rgba}

func _hold_picture(owner: Node) -> void:
	if _held_picture or _portrait_pixels.is_empty() or not preview or not owner.material: return
	if owner.material.get_shader_parameter("color_texture")!=owner._desktop_texture: return
	var size := Vector2i(preview.get_width()/2,preview.get_height())
	if _portrait_pixels.size()!=size.x*size.y*4: return
	var image := Image.create_from_data(size.x,size.y,false,Image.FORMAT_RGBA8,_portrait_pixels)
	_held_picture = ImageTexture.create_from_image(image)
	owner.material.set_shader_parameter("color_texture",_held_picture)

func _resume_picture(owner: Node) -> void:
	if not _held_picture: return
	if owner.material and owner.material.get_shader_parameter("color_texture")==_held_picture:
		owner.material.set_shader_parameter("color_texture",owner._desktop_texture)
	_held_picture = null

func hold(owner: Node) -> void:
	_forget_ahead()
	if shown<0 or failed:
		clear(owner)
		return
	if mask_worker: mask_worker.hold(owner)
	_hold_picture(owner)
	generation += 1
	scheduled = false
	last = -1
	next = 0
	if not held: stale_at = 0 # dragging the timeline shares one limit
	held = true
	if target: target.render_target_update_mode = SubViewport.UPDATE_DISABLED
	worker.invalidate()
	if standin: standin.invalidate()

func cancel_sample() -> void:
	_forget_ahead()
	_portrait_pixels = PackedByteArray()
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

## A film that carries its own mask stays see-through while the models have nothing to show for it.
static func _keeps_own_mask(owner: Node) -> bool:
	return owner.has_method("_packed_mask_shown") and owner._packed_mask_shown()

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
	owner.alpha_enabled = _keeps_own_mask(owner)

var sweep := preload("res://pcvr/depth_sweep_view.gd").new()

func clear(owner: Node, release := false) -> void:
	_resume_picture(owner)
	cancel_sample()
	sweep.end()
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
	owner.alpha_enabled = _keeps_own_mask(owner)
	if not mask_only: owner.depth_enabled = false
	if release:
		if is_instance_valid(target): target.queue_free()
		target = null
		sampler = null
		active = ""
		settled = false
		_standin_failed = false
		_dismiss()
		if mask_only: worker.stop()
	worker.invalidate()
	if standin: standin.invalidate()

func _sampled(token: int, pts: int) -> void:
	if token != generation: return
	scheduled = false
	if not is_instance_valid(target): return
	var sample := target.get_texture().get_image()
	if not sample or sample.is_empty() or sample.get_size() != target.size:
		failed = true
		return
	sample.convert(Image.FORMAT_RGBA8)
	_send(sample.get_data(),pts)

func _send(data: PackedByteArray, pts: int) -> void:
	var step := clampi(roundi(float(pts-last)/16.667),1,60) if last>=0 else 1
	var compact := (matte_size << 16) if _portrait_width>0 and (active=="matte" or active in Inference.VIDEO_SIZES) and depth_flags==0 else 0
	var service := _live()
	service.after = pair.ahead() if active=="depth" else Callable()
	if compact and not mask_only: service.after = _with_portrait.bind(data)
	if not service.send(active,data,(step<<8) | (2 if layout>0 else 0) | depth_flags | compact,pts,true):
		failed = true
	service.after = Callable()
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
	params.eyes = pair.DepthEyes.mode(owner.active_mirror().x!=0)
	params.trim = owner.BlackBars.turned(owner.BlackBars.mirrored(owner._trim,owner.active_mirror()),
		int(owner.media.last_pair.get("rotation_degrees",0)))
	if not pair.render(owner._desktop_texture,raw,params,pts): return
	if not owner.depth_enabled: sweep.begin(owner)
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
		mask_worker.matte_size = matte_size
		mask_worker.tick(owner,pts)
	worker.force_cpu = depth_cpu if depth else matte_cpu
	if not worker.keeps(wanted): stop()
	var size := Vector2i(512,288) if depth else Vector2i.ONE*matte_size
	var portrait := 0
	if stereo==0 and depth_flags==0 and (wanted=="matte" or wanted in Inference.VIDEO_SIZES) \
			and owner.geometry==preload("res://scripts/video_geometry.gd").Geometry.FLAT and owner._desktop_texture:
		var source_size: Vector2 = owner._desktop_texture.get_size()
		if source_size.x>0 and source_size.y>source_size.x:
			size.x = clampi(roundi(size.y*source_size.x/source_size.y),1,size.y)
			if size.x<size.y: portrait = size.x
	var result := _answer()
	if result.has("data"): _run = lerpf(_run,minf(result.took,400.0),0.2)
	if not depth and (_side!=matte_size or _portrait_width!=portrait):
		if scheduled:
			generation += 1 # Ignore the pending readback captured at the previous dimensions.
			scheduled = false
		_side = matte_size
		_portrait_width = portrait
		last = -1 # A paused picture gets its new mask too.
		result = {}
		_live().invalidate()
		_forget_ahead()
	if result.has("data") and not fallback_shown and worker.backend=="CPU" and not worker.force_cpu:
		fallback_shown = true
		owner.pc_model_message("Using CPU")
	if failed or result.has("error") or (result.has("data") and result.data.size()!=2*size.x*size.y):
		clear(owner,true)
		stop()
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
	if result.has("data") and shown>=0 and not held and int(result.pts)>pts:
		# Enough of a lead to be ready one screen refresh early, and no more: the queue is short.
		lead = clampf(lead+(16.0-(int(result.pts)-pts))*0.15,0.0,250.0)
		ready.append(result)
		result = {}
	elif result.has("data") and int(result.pts)<pts: lead = clampf(lead+(pts-int(result.pts)+16.0)*0.3,0.0,250.0)
	# A picture lasts longer than a refresh: what belongs to one that is due within half of it is due as well.
	while not ready.is_empty() and int(ready[0].pts)<=pts+4: result = ready.pop_front()
	if result.has("data"):
		if absi(pts-int(result.pts)) <= (_late() if owner.requested_play else 40):
			if depth:
				raw = result.data
				pair.made = result
				pair.revision += 1
				_depth_frame(owner,pts,size)
			else:
				var mask := Image.create_from_data(size.x*2,size.y,false,Image.FORMAT_R8,result.data)
				_resume_picture(owner)
				_portrait_pixels = result.get("portrait_rgba",PackedByteArray())
				if preview and Vector2i(preview.get_size())==mask.get_size(): preview.update(mask)
				else: preview = ImageTexture.create_from_image(mask)
				owner.material.set_shader_parameter("alpha_texture",preview)
				owner.material.set_shader_parameter("model_size",Vector2(size))
				owner.material.set_shader_parameter("model_content_rect",content)
				owner.material.set_shader_parameter("alpha_enabled",true)
				owner.alpha_enabled = true
			completed += 1
			var first := shown < 0
			shown = result.pts
			settled = true
			held = false
			stale_at = 0
			if first: owner.changed.emit()
		else:
			_live().invalidate()
			last = -1
	var now := Time.get_ticks_msec()
	if held or (shown>=0 and pts-shown>_stale()):
		if stale_at==0: stale_at = now
		# While paused a matching held picture cannot drift out of sync.
		# Give the CPU its usual grace period without delaying playing video.
		var limit := maxi(HOLD_MS,_stale()) if _held_picture and not owner.requested_play else HOLD_MS
		if now-stale_at>limit:
			clear(owner)
			layout = stereo
			return
	else: stale_at = 0
	if depth and not held: _depth_frame(owner,pts,size)
	var ahead := _ask_ahead(owner,size,now)
	if (_taken() if ahead else _live().busy()) or scheduled or now<next or (pts==last and not ahead): return
	var copy: Dictionary = _source.get_meta("pcvr_ahead_%d"%int(mask_only),{}) if ahead else {}
	if ahead and copy.is_empty() and now-_asked<100: return
	if ahead and copy.is_empty() and pts==last: # The film ended or waits for data, and this picture has been asked about.
		_asked = 0
		return
	if ahead and copy.is_empty():
		_plain_until = now+_plain_ms
		_plain_ms = mini(_plain_ms*2,60000)
		_forget_ahead()
	if not copy.is_empty() and copy.size!=Vector3i(size.x*(2 if layout>0 else 1),size.y,layout):
		_forget_ahead() # asked for before the size or the layout changed
		return
	_asked = 0
	var gap := maxi(80 if _live().backend == "CPU" else 0,33 if depth else matte_interval)
	next = maxi(next+gap,now+gap/2) # On average: a wait rounded up to the next refresh is made up for.
	if not copy.is_empty():
		_plain_ms = 1000
		_source.remove_meta("pcvr_ahead_%d"%int(mask_only))
		_send(copy.data,roundi(copy.pts))
		_ask_ahead(owner,size,now)
		return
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
