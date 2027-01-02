extends "res://scripts/web_browser_surface.gd"
## Same virtual page, crop, curvature, clarity and ray mapping as the headset.
## The PC renderer supplies WebView2 frames and separate small depth/matte maps.
const Vision := preload("res://pcvr/vision.gd")
## The cut-out model, where it runs, its input and its rate: the same choices as for films (main.gd).
static var mask := {"model":"matte","cpu":false,"size":320,"interval":25}
var page := ShaderMaterial.new()
var _jobs := {}
var _maps := {}
var _identity := ""
var _stand_ins := {} # what is drawn on the processor while the graphics card prepares, by effect
var _stand_in_failed := {}
var _mask_made := {}
var _newest := {} # the page picture the shown map belongs to, by effect
var _resize_due := 0
var _requested := Vector2i.ZERO
var _picture := preload("res://pcvr/page_picture.gd").new()

func _ready() -> void:
	hole = MeshInstance3D.new()
	_flat_mesh = QuadMesh.new()
	hole.mesh = _flat_mesh
	page.shader = Page.SHADER
	page.render_priority = 25
	hole.material_override = page
	hole.visible = false
	hole.set_meta("menu_eye_buffer",true)
	add_child(hole)

func _stop_stand_in(kind: String) -> void:
	if not _stand_ins.has(kind): return
	_drop(_stand_ins[kind])
	_stand_ins.erase(kind)

func _drop(job: RefCounted) -> void:
	job.cancel_sample()
	job.worker.stop()
	if is_instance_valid(job.target): job.target.queue_free()

# The worker returns raw web depth. Limit it after foreground remapping
# using the actual convergence and disparity, also on a static document.
const WEB_DEPTH := 8 | 16
var _web_pair := preload("res://pcvr/depth_pair.gd").new()
var _web_raw := PackedByteArray()
var _shift := 0.0
var _plane := 0.0
var _foreground := 0.0
var _layered := false
var _mask_serial := 0
var _packed_mask: ImageTexture

func _release_effect(kind: String) -> void:
	_stop_stand_in(kind)
	_stand_in_failed.erase(kind)
	_newest.erase(kind)
	if kind=="depth":
		_web_raw.clear()
		_web_pair.clear()
		page.set_shader_parameter("pc_desktop",false)
	else:
		_packed_mask = null
	if _jobs.has(kind):
		_drop(_jobs[kind])
		_jobs.erase(kind)
	_maps.erase(kind)
	page.set_shader_parameter("pc_depth" if kind=="depth" else "pc_mask",null)
	page.set_shader_parameter("stereo" if kind=="depth" else "matte",false)

func _clear_effects() -> void:
	for kind in _jobs.keys()+_stand_ins.keys(): _release_effect(kind)

# A slow first DirectML session should not keep the browser in "preparing".
# Use a temporary, throttled CPU preview only until the device has a map.
# The effect owns both processes and drops them on navigation or close.
func _early(kind: String, job: RefCounted, web: Object, dim: Vector2i) -> Dictionary:
	var now := Time.get_ticks_msec()
	if _stand_in_failed.has(kind) or job.worker.force_cpu or job.worker.cpu or job.worker.verified: return {}
	if not _stand_ins.has(kind):
		if not job.worker.busy() or now-job.worker.submitted<2200: return {}
		var fresh := Vision.new()
		fresh.active = job.active
		fresh.depth_flags = job.depth_flags
		fresh.worker.force_cpu = true
		_stand_ins[kind] = fresh
		job.worker.patient = true # Something is drawn meanwhile.
	var aux: RefCounted = _stand_ins[kind]
	var answer: Dictionary = aux.worker.poll()
	if aux.failed or answer.has("error"):
		_stop_stand_in(kind)
		_stand_in_failed[kind] = true
		return {}
	if not aux.scheduled and not aux.worker.busy() and aux.last!=web.frame_number and now>=aux.next:
		aux.next = now+120
		aux.sample_texture(self,web.frame,dim,0,web.frame_number)
	return answer

func _effect(kind: String, enabled: bool, web: Object, cpu: bool) -> bool:
	if not enabled:
		if _jobs.has(kind): _release_effect(kind)
		return true
	var is_depth := kind=="depth"
	if not _jobs.has(kind):
		var fresh := Vision.new()
		fresh.active = kind if is_depth else mask.model
		fresh.depth_flags = WEB_DEPTH if is_depth else 0
		fresh.worker.force_cpu = cpu
		_jobs[kind] = fresh
	var job: RefCounted = _jobs[kind]
	var dim := Vector2i(512,288) if is_depth else Vector2i.ONE*int(mask.size)
	var result: Dictionary = job.worker.poll()
	if job.failed or result.has("error"): return false
	if result.has("retry"):
		job.last = -1
		if _stand_ins.has(kind):
			# The fallback is already running, so retain it as the sole worker.
			_drop(job)
			job = _stand_ins[kind]
			_jobs[kind] = job
			_stand_ins.erase(kind)
	if job.worker.verified or job.worker.cpu:
		if _stand_ins.has(kind):
			_stand_ins[kind].worker.poll()
			if not _stand_ins[kind].worker.busy(): _stop_stand_in(kind)
	elif result.is_empty():
		result = _early(kind,job,web,dim)
	if result.has("data"):
		if result.pts<int(_newest.get(kind,-1)):
			# The GPU's first map can be much older than the CPU preview.
			result = {}
			job.last = -1
		else:
			_newest[kind] = result.pts
	if result.has("data"):
		if result.data.size()!=2*dim.x*dim.y: return false
		# The parallel startup preview is not a device fallback. Announce
		# only the final active worker, once, via the shared address bar.
		if not cpu and job.worker.backend=="CPU" and not job.fallback_shown:
			job.fallback_shown = true
			preload("res://scripts/diagnostic_log.gd").record("pcvr_web_cpu",{"ok":true})
			var host := target.get_ref() as Node if target else null
			if host and host.browser.download_notice.is_empty():
				host.browser.download_notice = {"text":host.browser.I18n.t("Using CPU"),"until":Time.get_ticks_msec()+4000}
				host.browser.refresh_windows()
	var pixels: PackedByteArray = result.get("data",PackedByteArray())
	if is_depth:
		if not pixels.is_empty():
			_web_raw = pixels
			_web_pair.made = result
			_web_pair.revision += 1
		var params := _web_pair.options(web.frame,_shift,_plane,0,Vector4(0,0,1,1),_layered,4096)
		if _packed_mask and _layered:
			params.matte = RenderingServer.texture_get_native_handle(_packed_mask.get_rid())
			params.mask_serial = _mask_serial
			if not params.matte: params.layered = false
		params.foreground = _foreground
		var updated := _web_pair.render(web.frame,_web_raw,params,web.frame_number)
		if _web_pair.output:
			_maps.depth = _web_pair.output
			page.set_shader_parameter("page",_web_pair.output)
			page.set_shader_parameter("page_size",_web_pair.output.get_size())
			page.set_shader_parameter("pc_desktop",true)
			page.set_shader_parameter("stereo",true)
		pixels = _web_pair.limited if updated else PackedByteArray()
	if not pixels.is_empty():
		var pair := Image.create_from_data(dim.x*2,dim.y,false,Image.FORMAT_R8,pixels)
		var map := pair if is_depth else pair.get_region(Rect2i(Vector2i.ZERO,dim)) # depth: one for each eye
		if not is_depth:
			if _packed_mask: _packed_mask.update(pair)
			else: _packed_mask = ImageTexture.create_from_image(pair)
			_mask_serial += 1
		if _maps.has(kind) and _maps[kind].get_format()==Image.FORMAT_R8: _maps[kind].update(map)
		else:
			_maps[kind] = ImageTexture.create_from_image(map)
			page.set_shader_parameter("pc_depth" if is_depth else "pc_mask",_maps[kind])
			page.set_shader_parameter("stereo" if is_depth else "matte",true)
	if is_depth: job.pair = _web_pair # whose settings the next map is prepared for
	var now := Time.get_ticks_msec()
	if not job.worker.busy() and not job.scheduled and job.last!=web.frame_number and now>=job.next:
		if not is_depth: job.next = now+int(mask.interval)
		job.sample_texture(self,web.frame,dim,0,web.frame_number)
	return true

func _process(_delta: float) -> void:
	var menu: Node3D = target.get_ref() if target else null
	if not menu:
		queue_free()
		return
	hole.visible = false
	if not is_instance_valid(platform) or not platform.has_method("pc_web_frame"): return
	var web: RefCounted = platform.pc_windows.page(menu.window_id)
	if not web or not web.active or not shown or not menu.visible or not menu.browser.active() or not web.focused or web.hidden or web.paused:
		_clear_effects()
		_picture.clear()
		page.set_shader_parameter("page",null)
		attached = false
		return
	var logical := logical_for(menu.render_size())
	if logical!=_requested:
		_resize_due = 0 if _requested==Vector2i.ZERO else Time.get_ticks_msec()+160
		_requested = logical
	if Time.get_ticks_msec()>=_resize_due: web.set_viewport(logical,menu.browser.pixel_units)
	var frame: Texture2D = web.frame
	if not frame:
		_clear_effects()
		page.set_shader_parameter("page",null)
		return
	var layout: Dictionary = menu.page_layout()
	global_transform = layout.pose
	_quad = layout.size
	_shape_hole(layout.size,menu.page_shape(layout.size))
	var crop: Rect2 = menu.focus_crop()
	page.set_shader_parameter("pc_desktop",false)
	page.set_shader_parameter("page",frame)
	page.set_shader_parameter("page_size",frame.get_size())
	page.set_shader_parameter("crop",Vector4(crop.position.x,crop.position.y,crop.size.x,crop.size.y))
	var depth: RefCounted = menu.depth
	var key := str([web.state.get("navigation",-1),frame.get_size(),menu.browser.depth_backend,menu.browser.depth_model])
	if key!=_identity:
		_clear_effects()
		_identity = key
	var stereo: bool = depth.enabled and not menu.selecting
	var matte: bool = depth.matte and not menu.selecting
	_shift = 0.0175*clampf(depth.strength,0.0,depth.Strength.VIDEO_MAX)
	_plane = depth.Position.convergence(depth.position)
	_foreground = depth.Foreground.scale(depth.foreground)
	_layered = depth.render_mode=="fill"
	page.set_shader_parameter("pc_parallax",Vector2(_shift*0.5,_plane))
	page.set_shader_parameter("pc_eyes",_web_pair.DepthEyes.shares())
	if _mask_made!=mask:
		_release_effect("mask") # Chosen anew while the page is open.
		_mask_made = mask.duplicate()
	if not _effect("mask",matte,web,mask.cpu) or not _effect("depth",stereo,web,menu.browser.depth_backend=="cpu"):
		_clear_effects()
		depth.enabled = false
		depth.matte = false
		depth.state = "failed"
		depth.error = "3D unavailable"
		depth.matte_status = ""
		menu.refresh()
		menu.browser.effects_changed.emit()
	elif stereo or matte:
		var ready: bool = (not stereo or _maps.has("depth")) and (not matte or _maps.has("mask"))
		var phase := "ready" if ready else "preparing"
		depth.matte_status = "extracting" if matte and not _maps.has("mask") else ""
		if depth.state!=phase:
			depth.state = phase
			depth.error = ""
			menu.refresh()
			menu.browser.effects_changed.emit()
	var warped: bool = page.get_shader_parameter("pc_desktop")==true
	page.set_shader_parameter("page",_picture.apply(self,_web_pair.output if warped else frame,menu.picture_values(false),
		2 if warped else 1,warped and matte,(web.frame_number+_web_pair.serial)*2+int(warped)))
	hole.visible = true
	attached = true
	status = "ready"

func _exit_tree() -> void:
	_clear_effects()
	page.set_shader_parameter("page",null)
