extends "res://scripts/photo_display.gd"
## Sample a single small frame, then use the original photo shader's depth
## texture path. An in-flight result belongs only to the displayed image.
var _pc_depth := preload("res://pcvr/vision.gd").new()
var _pc_fine := preload("res://pcvr/vision.gd").new()
var _pc_model_size := Vector2i(512,512)
var _pc_content := Vector4(0,0,1,1)
var _pc_quality := false
var _pc_result_cpu := false
var _pc_refine_at := 0
var _pc_id := 0
var _pc_idle := 0
var regions := preload("res://pcvr/panorama.gd").new()
var motion := preload("res://pcvr/motion.gd").new(self) # photo_animation.gd asks this instead of the plugin

var _pc_pano := preload("res://pcvr/panorama_depth.gd").new(self)
var splat := preload("res://pcvr/photo_splat.gd").new(self) # photo_portrait_splat.gd asks this instead of the plugin

func can_photo_splat() -> bool:
	return _pc_depth.Inference.available() and not _native_portrait_source() and not animation.available() and _selected_for_conversion() \
		and (not portrait_requested or portrait_enabled)

func panorama_depth() -> bool:
	if _texture==null or not _display_request or geometry!=Geometry.Geometry.EQUIRECT_360 or stereo_sbs or magazine.active() \
			or _metadata.get("native_stereo",false) or animation.available(): return false
	if _size.y<=0 or absf(_size.x/_size.y-2.0)>0.1 or not Info.panorama_rect(_metadata).is_equal_approx(Vector4(0,0,1,1)): return false
	return _pc_pano.available()

func _apply_geometry() -> void:
	super._apply_geometry()
	if _pc_pano: _pc_pano.apply(self)

func _pc_can_convert() -> bool:
	return _texture!=null and _display_request!=0 and geometry==Geometry.Geometry.FLAT and not stereo_sbs \
		and not _metadata.get("magazine_unregistered",false) and not _metadata.get("native_stereo",false) \
		and not animation.available() and not spatial_requested and _pc_depth.Inference.available()

func snapshot() -> Dictionary:
	var info := super.snapshot()
	info.depth_available = _pc_can_convert() or animation.supports_depth() or panorama_depth()
	return info

# One small pending depth map, scoped to the actual shared colour-cache
# entry. Do not enumerate or reopen source paths, or start another worker.
var _pc_next := {}
var _pc_prefetch_hits := 0
var pc_cpu_notice_until := 0

func _pump_depth_prefetch() -> void:
	if _pc_id or _pc_refine_at or not depth_enabled or not auto_depth or not _pc_can_convert() \
			or _background_work_suspended or _thread or _depth_busy or _prefetch_request or _transition_active \
			or not _cache_supported() or reading_render.active(): return
	var neighbors := _neighbors(index)
	if neighbors.is_empty(): return
	var at := neighbors[0]
	var entry: Dictionary = _prefetched.get(at,{})
	var image: Image = entry.get("result",{}).get("image")
	if not entry.get("decoded",false) or not image or not entry.has("info") or image.is_empty() \
			or image.get_data_size()>CACHE_IMAGE_BYTES or entry.info.get("animated",false) \
			or entry.info.get("native_stereo",false) or entry.info.get("magazine_unregistered",false): return
	if _pc_next.get("image_id")==image.get_instance_id(): return
	if _pc_next.get("pending",false): return
	var mode := _resolved_mode(at,entry.info)
	if mode.geometry!=Geometry.Geometry.FLAT or mode.stereo_sbs: return
	var quality := _conversion_mode()=="quality"
	var runner := _pc_fine if quality else _pc_depth
	if runner.worker.busy() or runner.scheduled: return
	var tex: Texture2D = entry.result.get("ready_texture")
	if not tex or tex.get_size()!=Vector2(image.get_size()):
		# Keep speculative texture transfers bounded even for a large album.
		if image.get_data_size()>16*1024*1024: return
		tex = ImageTexture.create_from_image(image)
	if not tex: return
	runner.active = "photo-quality" if quality else "photo-fast"
	runner.depth_flags = 4
	runner.failed = false
	_pc_next = {"pending":true,"image_id":image.get_instance_id(),"id":entry.id,
		"uri":queue[at].uri,"quality":quality,"cpu":runner.worker.force_cpu}
	runner.sample_texture(self,tex,Vector2i.ONE*(518 if quality else 512),0,int(entry.id))
	_pc_next.rect = runner.content

func _pc_receive_next() -> void:
	var runner := _pc_fine if _pc_next.quality else _pc_depth
	if runner.scheduled: return
	var reply := runner.worker.poll()
	if runner.worker.busy(): return
	_pc_next.pending = false
	runner.cancel_sample()
	var edge := 518 if _pc_next.quality else 512
	if reply.get("pts") == _pc_next.id and reply.get("data",[]).size()==2*edge*edge:
		_pc_next.raw = reply.data

func _pc_begin(quality: bool) -> void:
	var cached := _pc_next
	_pc_cancel()
	_pc_quality = quality
	var image: Image = _display_result.get("image")
	if image and cached.has("raw") and cached.image_id==image.get_instance_id() and local_uri==cached.uri \
			and cached.quality==quality and cached.cpu==_pc_depth.worker.force_cpu:
		_pc_prefetch_hits += 1
		_pc_accept_depth(cached.raw,Vector2i.ONE*(518 if quality else 512),cached.rect,cached.cpu)
		return
	_pc_id = _display_request
	_depth_busy = not depth_enabled
	var runner := _pc_fine if quality else _pc_depth
	runner.active = "photo-quality" if quality else "photo-fast"
	runner.depth_flags = 4
	if not runner.worker.busy():
		runner.sample_texture(self,_texture,Vector2i.ONE*(518 if quality else 512),0,_pc_id)

func set_pc_cpu(cpu: bool) -> void:
	if _pc_depth.worker.force_cpu==cpu: return
	_pc_depth.worker.force_cpu = cpu
	_pc_fine.worker.force_cpu = cpu
	if depth_requested and _pc_can_convert():
		_pc_begin(_conversion_mode()=="quality")

func set_depth_mode(value: String) -> bool:
	if not super.set_depth_mode(value): return false
	if depth_requested and _pc_can_convert():
		var quality := _conversion_mode()=="quality"
		if _pc_raw_id==_display_request and _pc_model_size.x==518 and value=="progressive" and _pc_result_cpu==_pc_depth.worker.force_cpu:
			_pc_cancel()
		else: _pc_begin(quality)
	return true

func _pc_cancel() -> void:
	_pc_next = {}
	_pc_refine_at = 0
	_pc_fine.cancel_sample()
	_pc_fine.worker.invalidate()
	_pc_id = 0
	_pc_depth.cancel_sample()
	_pc_depth.worker.invalidate()
	_depth_busy = false

func set_depth(enabled: bool) -> bool:
	if animation.available() and not portrait_requested and not spatial_requested: return animation.set_depth(enabled)
	if panorama_depth():
		if enabled!=depth_requested: _unlock_mode()
		if enabled and not _pc_pano.request(): return false
		if not enabled:
			_pc_pano.cancel()
			_suspend_conversion()
		_apply_geometry()
		changed.emit()
		return true
	if enabled and not _pc_can_convert(): return false
	if enabled!=depth_requested: _unlock_mode()
	if geometry==Geometry.Geometry.FLAT: auto_depth = enabled
	depth_error = ""
	if not enabled:
		_pc_cancel()
		pc_cpu_notice_until = 0
		_suspend_conversion()
	else:
		depth_requested = true
		depth_enabled = _depth_texture!=null and _pc_raw_id==_display_request and not _pc_depth.raw.is_empty()
		var conversion := _conversion_mode()
		var matching := conversion=="progressive" or (conversion=="quality")==(_pc_model_size.x==518)
		if depth_enabled and matching and _pc_result_cpu==_pc_depth.worker.force_cpu:
			_pc_depth.pair.revision += 1
			_pc_render()
			if _conversion_mode()=="progressive" and _pc_model_size.x!=518 and not _pc_id:
				_pc_refine_at = Time.get_ticks_msec()+REFINE_DWELL_MS
		elif _pc_id!=_display_request:
			_pc_begin(conversion=="quality")
	_apply_geometry()
	changed.emit()
	return true

## A picture prepared ahead answers inside set_depth(), before the shared code has noted that it is to sweep in.
func set_depth_by_hand(enabled: bool) -> bool:
	_sweep_request = _display_request if depth_sweep and enabled and not depth_requested and not animation.available() and not _depth_at_hand() else 0
	return super(enabled)

func set_depth_strength(value: float) -> bool:
	if is_finite(value) and panorama_depth():
		panorama_strength = DepthStrength.clamp_value(value,DepthStrength.PHOTO_MAX)
		if panorama_strength<=0.0: return set_depth(false)
		if not depth_requested: return set_depth(true)
		if depth_enabled: _display_depth_data.strength = panorama_strength
		_apply_geometry()
		changed.emit()
		return true
	if not is_finite(value) or not (_pc_can_convert() or animation.supports_depth()): return false
	var strength := DepthStrength.clamp_value(value,DepthStrength.PHOTO_MAX)
	if strength<=0.0: return set_depth(false)
	depth_strength = strength
	render_cache.cancel()
	if not depth_requested: return set_depth_by_hand(true)
	_apply_geometry()
	changed.emit()
	return true

## The whole file of a moving picture stays with its place in the list, for the pictures nearby.
var _pc_moving := {}
var _pc_moving_at := 0

func _pc_keep_motion(at: int) -> void:
	for near in range(maxi(at-2,0),mini(at+3,queue.size())):
		var info: Variant = queue[near].get("photo_info")
		if info is Dictionary and info.has("pc_motion"): _pc_moving[near] = info
	for near: int in _pc_moving.keys():
		if absi(near-at)<=2: continue
		_pc_moving[near].erase("pc_motion")
		_pc_moving.erase(near)

func _process(delta: float) -> void:
	super._process(delta)
	if motion.id and motion.id!=_display_request: motion.stop()
	if _pc_moving_at!=_display_request:
		_pc_moving_at = _display_request
		_pc_keep_motion(index)
	_pc_cut_tick()
	_pc_pano.tick()
	splat.tick()
	if not _pc_id and _pc_next.get("pending",false):
		_pc_receive_next()
		# The neighbor owns the worker only. Keep stereo controls on the
		# current picture responsive using its already committed depth.
		if depth_requested and depth_enabled and _pc_raw_id==_display_request and _pc_can_convert():
			_pc_render()
		return
	var runner := _pc_fine if _pc_quality else _pc_depth
	var other := _pc_depth if _pc_quality else _pc_fine
	if other.worker.busy(): other.worker.poll()
	if _pc_id!=0 or depth_requested: _pc_idle = 0
	elif not _pc_depth.worker.child.is_empty() or not _pc_fine.worker.child.is_empty():
		if not _pc_idle: _pc_idle = Time.get_ticks_msec()+15000
		elif Time.get_ticks_msec()>=_pc_idle:
			if not _pc_fine.worker.busy(): _pc_fine.worker.stop()
			if not _pc_depth.worker.busy(): _pc_depth.worker.stop()
	if _pc_id==0:
		if runner.worker.busy(): runner.worker.poll()
		if depth_requested and depth_enabled and _pc_can_convert():
			_pc_render()
			if _pc_refine_at and not loading and _pc_raw_id==_display_request and Time.get_ticks_msec()>=_pc_refine_at:
				_pc_begin(true)
		if depth_requested and not depth_enabled and not _depth_texture and _pc_can_convert() and not loading:
			set_depth(true)
		return
	if _pc_id!=_display_request or not depth_requested or not _pc_can_convert():
		_pc_cancel()
		return
	var size := Vector2i.ONE*(518 if _pc_quality else 512)
	var reply := runner.worker.poll()
	if reply.has("retry") or (reply.is_empty() and not runner.scheduled and not runner.worker.busy() and not runner.failed):
		runner.sample_texture(self,_texture,size,0,_pc_id)
		return
	if runner.failed or reply.has("error") or (reply.has("data") and reply.data.size()!=2*size.x*size.y):
		_pc_cancel()
		depth_error = "3D unavailable"
		if _pc_raw_id!=_display_request or _pc_depth.raw.is_empty():
			depth_requested = false
			depth_enabled = false
		changed.emit()
		return
	if not reply.has("data") or reply.pts!=_pc_id: return
	_pc_accept_depth(reply.data,size,runner.content,runner.worker.force_cpu)

func _pc_accept_depth(data: PackedByteArray,size: Vector2i,rect: Vector4,cpu: bool) -> void:
	var runner := _pc_fine if _pc_quality else _pc_depth
	if runner.worker.backend=="CPU" and not cpu and not runner.fallback_shown:
		runner.fallback_shown = true
		pc_cpu_notice_until = Time.get_ticks_msec()+4000
		preload("res://scripts/diagnostic_log.gd").record("pcvr_photo_cpu",{"ok":true})
	elif runner.worker.backend!="CPU" or cpu:
		pc_cpu_notice_until = 0
		runner.fallback_shown = false
	_pc_model_size = size
	_pc_result_cpu = cpu
	_pc_content = rect
	_pc_depth.raw = data
	_pc_depth.pair.revision += 1
	_pc_raw_id = _display_request
	_pc_cancel()
	var sweeping := _sweep_request==_display_request and slideshow.begin("sweep",true)
	_sweep_request = 0
	_pc_render()
	if sweeping: _show_sweep(depth_enabled)
	if not _pc_quality and _conversion_mode()=="progressive":
		_pc_refine_at = Time.get_ticks_msec()+REFINE_DWELL_MS
	changed.emit()

var _pc_raw_id := 0

func _refresh_rotated_depth() -> void:
	if not depth_requested or not _pc_can_convert():
		super._refresh_rotated_depth()
		return
	if _pc_raw_id==_display_request and not _pc_depth.raw.is_empty():
		_pc_depth.pair.revision += 1
		_pc_render()
	elif not _depth_busy:
		_depth_texture = null
		set_depth(true)

func _pc_render() -> void:
	if _pc_raw_id!=_display_request or _pc_depth.raw.is_empty(): return
	var turns := posmod(roundi(screen_rotation/90.0),4)
	var width := _texture.get_width() if turns%2==0 else _texture.get_height()
	var shift := clampf(width*0.035,2.0,96.0)*depth_strength/maxi(1,width)
	var pair := _pc_depth.pair
	var params := pair.options(_texture,shift,DepthPosition.convergence(depth_position),turns,
		_pc_content,fill_mode=="fill" and not portrait_requested,4096)
	params.model = _pc_model_size
	params.fade = edge_steady and fill_mode=="stretch"
	if not pair.render(_texture,_pc_depth.raw,params,_display_request): return
	var data := _pc_depth.raw if pair.output else pair.limited
	var map := Image.create_from_data(_pc_model_size.x*2,_pc_model_size.y,false,Image.FORMAT_R8,data).get_region(Rect2i(Vector2i.ZERO,_pc_model_size))
	_commit_depth_data({"model":"quality" if _pc_model_size.x==518 else "fast","image":map,"rect":params.rect,"strength":depth_strength,
		"convergence":params.plane,"rotation":_stereo_rotation(),"ready_stereo":pair.output,
		"ready_depth":ImageTexture.create_from_image(map),"strategy":"layered" if pair.output else "inverse_shader"})
	_apply_geometry()

func _pc_release(final := false) -> void:
	motion.stop()
	_pc_moving_at = 0
	_pc_keep_motion(-9)
	_pc_pano.clear(final)
	splat.stop()
	pc_cpu_notice_until = 0
	_pc_cancel()
	if final:
		_pc_depth.worker.stop()
		_pc_fine.worker.stop()
	_pc_depth.pair.clear()
	_pc_depth.raw.clear()
	_pc_cut_cancel()
	if final: _pc_matte.worker.stop()

func close_image(notify: bool = true, next_online_uri: String = "") -> void:
	_pc_release()
	super.close_image(notify,next_online_uri)

func _exit_tree() -> void:
	_pc_release(true)
	super._exit_tree()

var cast_source: WeakRef
var _remote_bytes := PackedByteArray()

func _page_owner() -> Object:
	return cast_source.get_ref() if cast_source else null

func _pc_open_remote(id: int,uri: String) -> void:
	var owner: Object = cast_source.get_ref() if cast_source else null
	if owner and owner.fetch_photo(uri,_pc_received.bind(id,_serial,uri))>0: return
	_on_ready(id,'{"state":"error"}')

func _pc_received(reply: Dictionary,id: int,generation: int,uri: String) -> void:
	if id!=_request or generation!=_serial or not loading: return
	_remote_bytes = reply.get("bytes",PackedByteArray())
	_on_ready(id,JSON.stringify({"state":"error" if _remote_bytes.is_empty() else "ready","path":uri,
		"error":str(reply.get("error",""))}))
	_remote_bytes = PackedByteArray()

static func _source_bytes(data: PackedByteArray) -> PackedByteArray: return data

func _start_decode_depth(job: Dictionary) -> void:
	var uri := str(job.info.get("path",""))
	if uri.get_slice("://",0) in ["smb","cloud","comic","pdfpage","dlna"]:
		job.pc_loader = _source_bytes.bind(_remote_bytes)
		return
	if uri.begins_with("pcvr-cast://"):
		var owner: Object = cast_source.get_ref() if cast_source else null
		if owner and uri=="pcvr-cast://"+str(owner._cast_token):
			job.pc_loader = _cast_bytes.bind(str(owner._cast_address))
		return
	super._start_decode_depth(job)

static func _cast_bytes(url: String) -> PackedByteArray:
	if not url.begins_with("http://") and not url.begins_with("https://"): return PackedByteArray()
	var client = ClassDB.instantiate("PcvrStorage")
	var reply: Dictionary = client.request(url,"","GET","",preload("res://pcvr/services.gd").route(url),preload("res://pcvr/network.gd").MAX_PICTURE)
	return reply.get("body",PackedByteArray()) if int(reply.get("code",0))==200 else PackedByteArray()

## Portrait passthrough. The person's mask keeps the photo's own packing and is looked up after
## the depth shift, where the picture itself is: one matte serves every strength, turn and eye.
const CUT_EDGE := 512
var _pc_matte := preload("res://pcvr/vision.gd").new()
var _pc_cut := {}
var _pc_cut_idle := 0

func can_portrait() -> bool:
	return _selected_for_conversion() and _pc_depth.Inference.available() and (_native_portrait_source() or _pc_can_convert())

func _request_portrait_mask() -> bool:
	if not portrait_requested: return true
	_portrait_native = true
	if _portrait_texture: portrait_enabled = true
	elif _portrait_sent_epoch!=_portrait_epoch:
		_portrait_sent_epoch = _portrait_epoch
		_pc_cut_begin()
	return true

## Eyes one by one, and a wide eye in up to four squares, so nobody is squeezed into a sliver.
static func _pc_cut_grid(size: Vector2,layout: int,native: bool) -> Vector2i:
	var eye := size/Vector2(2 if layout==1 else 1,2 if layout==2 else 1)
	var across := clampi(roundi(eye.x/eye.y),1,4) if native else 1
	return Vector2i(across*(2 if layout==1 else 1),2 if layout==2 else 1)

func _pc_cut_begin() -> void:
	_pc_cut_cancel()
	var grid := _pc_cut_grid(_texture.get_size(),_native_portrait_layout(),_native_portrait_source())
	_pc_cut = {"id":_display_request,"epoch":_portrait_epoch,"grid":grid,"at":0,"seen":0,
		"mask":Image.create_empty(grid.x*CUT_EDGE,grid.y*CUT_EDGE,false,Image.FORMAT_R8)}
	if not _pc_matte.worker.busy(): _pc_cut_sample()

func _pc_cut_sample() -> void:
	var grid := Vector2(_pc_cut.grid)
	var cell := Vector2(int(_pc_cut.at)%int(grid.x),int(_pc_cut.at)/int(grid.x))
	_pc_matte.active = "photo-matte"
	_pc_matte.depth_flags = 1 # every square starts afresh
	_pc_matte.content = Vector4(-cell.x,-cell.y,grid.x,grid.y)
	_pc_matte._setup(self)
	_pc_matte.sampler.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_pc_matte.sample_texture(self,_texture,Vector2i.ONE*CUT_EDGE,0,int(_pc_cut.at)+1)

func _pc_cut_cancel() -> void:
	if _pc_cut.is_empty(): return
	_pc_cut = {}
	_pc_matte.cancel_sample()
	_pc_matte.worker.invalidate()

func _pc_cut_tick() -> void:
	var worker := _pc_matte.worker
	if not _pc_cut.is_empty() and (_pc_cut.epoch!=_portrait_epoch or _pc_cut.id!=_display_request or not portrait_requested): _pc_cut_cancel()
	if _pc_cut.is_empty():
		if worker.busy(): worker.poll()
		elif not worker.child.is_empty():
			if portrait_session_active(): _pc_cut_idle = 0
			elif not _pc_cut_idle: _pc_cut_idle = Time.get_ticks_msec()+15000
			elif Time.get_ticks_msec()>=_pc_cut_idle: worker.stop()
		return
	_pc_cut_idle = 0
	var reply := worker.poll()
	if reply.has("retry") or (reply.is_empty() and not _pc_matte.scheduled and not worker.busy() and not _pc_matte.failed):
		_pc_cut_sample()
		return
	if _pc_matte.failed or reply.has("error") or (reply.has("data") and reply.data.size()!=2*CUT_EDGE*CUT_EDGE):
		_pc_cut_end("Portrait unavailable")
		return
	if not reply.has("data") or int(reply.pts)!=int(_pc_cut.at)+1: return
	var piece := Image.create_from_data(2*CUT_EDGE,CUT_EDGE,false,Image.FORMAT_R8,reply.data)
	var at: int = _pc_cut.at
	var across: int = _pc_cut.grid.x
	_pc_cut.mask.blit_rect(piece,Rect2i(0,0,CUT_EDGE,CUT_EDGE),Vector2i(at%across,at/across)*CUT_EDGE)
	for i in range(0,reply.data.size(),14): _pc_cut.seen += int(reply.data[i]>89)
	_pc_cut.at = at+1
	if at+1<across*int(_pc_cut.grid.y):
		_pc_cut_sample()
		return
	if _pc_cut.seen<4: # a few dozen pixels of the model's square are nobody
		_pc_cut_end("No person detected")
		return
	var mask: Image = _pc_cut.mask
	_pc_cut = {}
	mask.generate_mipmaps()
	_portrait_texture = ImageTexture.create_from_image(mask)
	_portrait_strength = depth_strength
	_portrait_serial += 1
	portrait_enabled = true
	_apply_geometry()
	changed.emit()

func _pc_cut_end(reason: String) -> void:
	_pc_cut_cancel()
	set_portrait(false,true)
	portrait_error = reason
	changed.emit()
