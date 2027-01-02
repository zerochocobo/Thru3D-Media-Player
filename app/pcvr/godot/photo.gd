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
var full := preload("res://pcvr/photo_full.gd").new()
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
	if not animation.depth_mode:
		# Across the picture the way the eyes separate, turned with the screen as its near maps are.
		var axis: Vector2 = [Vector2.RIGHT,Vector2.UP,Vector2.LEFT,Vector2.DOWN][posmod(roundi(screen_rotation/90.0),4)]
		for target: ShaderMaterial in [material,_detail_material]:
			if target: target.set_shader_parameter("depth_shift_axis",axis)
	var leaving: ShaderMaterial = slideshow.outgoing.material_override if is_instance_valid(slideshow.outgoing) else null
	if leaving and material:
		var old: Variant = leaving.get_shader_parameter("depth_shift_axis")
		material.set_shader_parameter("pc_old_axis",old if old is Vector2 else Vector2.RIGHT)
	if _pc_pano: _pc_pano.apply(self)

func _pc_can_convert() -> bool:
	return not spatial_requested and _pc_convertible()

func _pc_convertible() -> bool:
	return _texture!=null and _display_request!=0 and geometry==Geometry.Geometry.FLAT and not stereo_sbs \
		and not _metadata.get("magazine_unregistered",false) and not _metadata.get("native_stereo",false) \
		and not animation.available() and _pc_depth.Inference.available()

func snapshot() -> Dictionary:
	var info := super.snapshot()
	info.depth_available = _pc_can_convert() or animation.supports_depth() or panorama_depth()
	return info

# One small pending depth map, scoped to the actual shared colour-cache
# entry. Do not enumerate or reopen source paths, or start another worker.
var _pc_next := {}
var _pc_prefetch_hits := 0
var pc_cpu_notice_until := 0

var _pc_film_depth := preload("res://pcvr/film_depth.gd").new()

## One whole photo on its window, at rest. The wall, a turn and a cut-out have their own order.
func _pc_solid() -> bool:
	return _texture!=null and panel and panel.visible and geometry==Geometry.Geometry.FLAT and not loading and not _presentation_pending \
		and not _transition_active and _reveal_seconds==0.0 and not slideshow.busy() and not scene_overlay and not inspect \
		and not portrait_requested and not portrait_enabled and not spatial_requested and gallery.mode==Gallery.Layout.SINGLE \
		and layer_content_scale()==Vector2.ONE and not animation.available()

## A photo shown in space appears when its space is ready. The plain pair it is made from has another depth and
## softer edges, and showing that first looked like the background jumping forward.
## The first one may have to wait for the model to load. It is shown flat meanwhile.
const SPACE_WAIT_MS := 2500
var _pc_waiting := 0 # the request
var _pc_wait_until := 0

func _pc_waits() -> bool:
	if not auto_depth or not spatial_preferred or auto_portrait or geometry!=Geometry.Geometry.FLAT or stereo_sbs: return false
	if _metadata.get("animated",false) or _metadata.get("native_stereo",false) or _metadata.get("magazine_unregistered",false): return false
	if index<0 or index>=queue.size() or queue[index].has("retained_source") or not _pc_depth.Inference.available(): return false
	if gallery.mode in [Gallery.Layout.WALL,Gallery.Layout.FRAGMENTS] and (gallery.focus!=index or gallery.returning): return false
	_pc_waiting = _display_request
	_pc_wait_until = Time.get_ticks_msec()+SPACE_WAIT_MS
	return true

## Shown in space and at rest. The shared player prepares no neighbours then, for a headset's memory. Here they are,
## or every turn would wait for the picture, its depth and its space one after another.
func _pc_in_space() -> bool:
	return spatial_requested and is_instance_valid(_spatial) and _spatial.prepared and not loading and not _presentation_pending \
		and not _transition_active and not _metadata.get("native_stereo",false) and not _background_work_suspended

func _pc_end_wait() -> void:
	if not _pc_waiting: return
	if _pc_waiting==_display_request and _presentation_pending:
		if loading or _transition_active or slideshow.waiting or Time.get_ticks_msec()<_pc_wait_until: return
		_ensure_full_texture()
		_finish_presentation()
	_pc_waiting = 0

func _pump_depth_prefetch() -> void:
	if _pc_id or _pc_refine_at or not depth_enabled or not auto_depth or not (_pc_can_convert() or _pc_in_space()) \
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
	_pc_page_tick()
	_pc_end_wait()
	_pc_film_depth.sync(material,_pc_solid())
	if _pc_in_space():
		_pump_depth_prefetch()
		_pump_prefetch()
	if motion.id and motion.id!=_display_request: motion.stop()
	if _pc_moving_at!=_display_request:
		_pc_moving_at = _display_request
		_pc_keep_motion(index)
		if _pc_kept.has(_display_request): full.keep(_display_request,_pc_kept[_display_request])
	_pc_forget()
	_pc_cut_tick()
	_pc_pano.tick()
	splat.tick()
	full.tick(self)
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

## The pair follows the choice by itself: _process() draws it with the settings in use.
func _eyes_match(_data: Dictionary,_at := -1) -> bool: return true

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
	# Looked up at full size, the still moves by depth_strength itself: no upper limit in pixels, as a pair has.
	if params.layered and not pair.unavailable: params.eyes = _depth_eyes()
	else:
		# Both maps are made for the eye that moves, and the shader gives each its share: a flip needs no new ones.
		var shares := DepthEyes.shares()
		params.shift = 0.035*depth_strength*maxf(shares.x,shares.y)
		params.eyes = 0
	if not pair.render(_texture,_pc_depth.raw,params,_display_request): return
	var wide := _pc_model_size*Vector2i(2,1)
	var map := Image.create_from_data(wide.x,wide.y,false,Image.FORMAT_R8,_pc_depth.raw)
	var maps := map if pair.output else Image.create_from_data(wide.x,wide.y,false,Image.FORMAT_R8,pair.limited)
	map = map.get_region(Rect2i(Vector2i.ZERO,_pc_model_size))
	_commit_depth_data({"model":"quality" if _pc_model_size.x==518 else "fast","image":map,"rect":params.rect,"strength":depth_strength,
		"convergence":params.plane,"rotation":_stereo_rotation(),"ready_stereo":pair.output,
		"ready_depth":ImageTexture.create_from_image(maps),"strategy":"layered" if pair.output else "inverse_shader"})
	_apply_geometry()

func _pc_release(final := false) -> void:
	motion.stop()
	_pc_moving_at = 0
	_pc_keep_motion(-9)
	_pc_kept = {}
	_pc_ahead = {}
	_pc_pano.clear(final)
	splat.stop()
	portrait_splat.cancel(self)
	splat.give_up() # the page waits for its thread
	pc_cpu_notice_until = 0
	_pc_cancel()
	if final:
		_pc_depth.worker.stop()
		_pc_fine.worker.stop()
	_pc_depth.pair.clear()
	_pc_depth.raw.clear()
	_pc_cut_cancel()
	if final: _pc_matte.worker.stop()

## A page for the vertical strip and the wrap-around layout. One is read at a time, and only the newest wish waits:
## sliding far asks for many that are gone again before their turn.
const PAGE_AREA := 128*1024*1024
var _pc_page := {} # being read: {"uri","across","lying","done"}, and the thread that decodes it
var _pc_page_next := {}

func load_comic_page(uri: String,across: int,lying: bool,done: Callable) -> void:
	_pc_page_next = {"uri":uri,"across":across,"lying":lying,"done":done}
	if _pc_page.is_empty(): _pc_start_page()

func _pc_start_page() -> void:
	_pc_page = _pc_page_next
	_pc_page_next = {}
	if _pc_page.is_empty(): return
	if not _pc_remote(_pc_page.uri):
		_pc_decode_page(MediaUri.decode_path(_pc_page.uri.trim_prefix("file://")),PackedByteArray())
		return
	var owner := _page_owner()
	if owner and owner.fetch_photo(_pc_page.uri,_pc_page_received.bind(_pc_page))>0: return
	_pc_page_done(null,Vector2.ZERO)

func _pc_page_received(reply: Dictionary,job: Dictionary) -> void:
	if not is_same(job,_pc_page): return
	var bytes: PackedByteArray = reply.get("bytes",PackedByteArray())
	if bytes.is_empty(): _pc_page_done(null,Vector2.ZERO)
	else: _pc_decode_page(_pc_path(job.uri,reply),bytes)

func _pc_decode_page(path: String,bytes: PackedByteArray) -> void:
	_pc_page.thread = Thread.new()
	if _pc_page.thread.start(_pc_read_page.bind(path,bytes,_pc_page.across,_pc_page.lying))!=OK:
		_pc_page.erase("thread")
		_pc_page_done(null,Vector2.ZERO)

func _pc_page_done(image: Image,own: Vector2) -> void:
	var done: Callable = _pc_page.done
	_pc_page = {}
	if done.is_valid(): done.call_deferred(image,own)
	_pc_start_page()

func _pc_page_tick() -> void:
	if not _pc_page.has("thread") or _pc_page.thread.is_alive(): return
	var made: Array = _pc_page.thread.wait_to_finish()
	_pc_page_done(made[0],made[1])

## [picture, its own size]. A sheet from a scanner is made smaller on the way; a long page keeps its width.
static func _pc_read_page(path: String,bytes: PackedByteArray,across: int,lying: bool) -> Array:
	const Codec := preload("res://pcvr/photo_codec.gd")
	var nothing := [null,Vector2.ZERO]
	var still := Codec.still(path,bytes)
	var header: Dictionary = still.get("header",{})
	var image: Image = still.get("image")
	if not image:
		bytes = Codec.read(path,bytes)
		header = Info.inspect_header(bytes.slice(0,1048576))
		if header.is_empty(): image = preload("res://pcvr/panorama.gd").extended(path,bytes)
		else:
			var size := Vector2i(int(header.width),int(header.height))
			var side := size.x if lying!=(int(header.get("orientation",1))>=5) else size.y
			if size.x*size.y>12*1024*1024 and side>across*1.1 or size.x*size.y>PAGE_AREA:
				image = Codec.fit(path,bytes,mini(Codec.MAX_EDGE,ceili(maxi(size.x,size.y)*minf(1.0,float(across)/side))))
			if not image:
				if size.x*size.y>PAGE_AREA: return nothing
				image = Image.new()
				var code := image.load_jpg_from_buffer(bytes) if header.codec=="jpg" else image.load_png_from_buffer(bytes) if header.codec=="png" \
					else image.load_webp_from_buffer(bytes)
				if code!=OK: return nothing
			Info.orient(image,int(header.get("orientation",1)))
	if not image or image.is_empty(): return nothing
	var own := Vector2(float(header.get("pc_width",header.get("width",image.get_width()))),float(header.get("pc_height",header.get("height",image.get_height()))))
	if (own.x<own.y)!=(image.get_width()<image.get_height()): own = Vector2(own.y,own.x)
	var wide := image.get_width() if lying else image.get_height()
	if wide>across*1.1:
		image.resize(maxi(1,roundi(image.get_width()*float(across)/wide)),maxi(1,roundi(image.get_height()*float(across)/wide)),Image.INTERPOLATE_LANCZOS)
	return [image,own]

func close_image(notify: bool = true, next_online_uri: String = "") -> void:
	_pc_page_next = {}
	_pc_release()
	super.close_image(notify,next_online_uri)

func _exit_tree() -> void:
	_pc_release(true)
	if _pc_page.has("thread"): _pc_page.thread.wait_to_finish()
	full.shutdown()
	super._exit_tree()

## Where a picture has to be fetched. What was fetched stays with its request as long as the viewer may decode
## it once more: for a neighbour prepared ahead, and for the way back.
const REMOTE := ["smb","cloud","comic","pdfpage","dlna","medialib"]
const AHEAD_BYTES := 64*1024*1024 # one picture
const KEPT_BYTES := 256*1024*1024 # all of them
var cast_source: WeakRef
var directory_source: Object # further pages of the folder; [platform] stays empty here
var _remote_bytes := PackedByteArray()
var _pc_kept := {} # request: bytes
var _pc_ahead := {} # being fetched for a neighbour, by request: {"uri","since"}, and who asked for it meanwhile

func _pc_remote(uri: String) -> bool: return uri.get_slice("://",0) in REMOTE

func _pc_keep(id: int,data: PackedByteArray) -> void:
	var all := data.size()
	for other in _pc_kept.values(): all += other.size()
	if not data.is_empty() and data.size()<=AHEAD_BYTES and all<=KEPT_BYTES: _pc_kept[id] = data

func _pc_forget() -> void:
	if _pc_kept.is_empty(): return
	var used := [_request,_display_request,int(_decoding.get("id",0)),int(_next_decode.get("id",0)),int(_prefetch_decode.get("id",0))]
	for entry in _prefetched.values()+_recent_files.values(): used.append(int(entry.id))
	for id in _pc_kept.keys(): if id not in used: _pc_kept.erase(id)

## Whether a neighbour that was prepared, or shown before, can be decoded without its source.
func _pc_usable(entry: Dictionary) -> bool:
	return not _pc_remote(str(entry.get("info",{}).get("path",""))) or entry.get("result",{}).has("image") or _pc_kept.has(int(entry.id))

func _pc_attach(job: Dictionary) -> void:
	if not job.has("pc_loader") and _pc_remote(str(job.info.get("path",""))): job.pc_loader = _source_bytes.bind(_pc_kept.get(int(job.id),PackedByteArray()))

func _pc_open_ahead(id: int,uri: String) -> void:
	var owner := _page_owner()
	_pc_ahead[id] = {"uri":uri,"since":Time.get_ticks_msec()}
	if owner and owner.fetch_photo(uri,_pc_ahead_received.bind(id,uri),AHEAD_BYTES)>0: return
	_pc_ahead.erase(id)
	_on_ready(id,'{"state":"error"}')

func _pc_ahead_received(reply: Dictionary,id: int,uri: String) -> void:
	var asked: Dictionary = _pc_ahead.get(id,{})
	_pc_ahead.erase(id)
	if asked.has("request"):
		# Too large to prepare is not too large to open.
		if reply.get("bytes",PackedByteArray()).is_empty() and asked.request==_request and asked.serial==_serial and loading: _pc_open_remote(asked.request,uri)
		else: _pc_received(reply,asked.request,asked.serial,uri)
		return
	if id!=_prefetch_request: return
	_pc_keep(id,reply.get("bytes",PackedByteArray()))
	_on_ready(id,JSON.stringify({"state":"ready","path":_pc_path(uri,reply)} if _pc_kept.has(id) else {"state":"error"}))

## A server's address ends in a number. Only raw files are known by their name alone.
static func _pc_path(uri: String,reply: Dictionary) -> String:
	var ext := str(reply.get("name","")).get_extension().to_lower()
	return uri+"?."+ext if uri.begins_with("medialib://") and ext in preload("res://pcvr/photo_codec.gd").RAW else uri

## Said before every opening: the folder's own size and date tell a kept file from one that has changed since.
func _keep_original(item: Dictionary) -> void:
	var owner := _page_owner()
	var uri := str(item.get("uri",""))
	if not owner or not owner.get("originals"): return
	var facts := [0,0]
	for i in 2:
		var value: Variant = item.get(["size","modified"][i])
		if (value is int or value is float) and is_finite(value): facts[i] = maxi(0,int(value))
	owner.originals.allow(uri,uri!=ephemeral_uri and preload("res://scripts/media_privacy.gd").cache_allowed(uri),facts[0],facts[1])

## A kept file that is no picture is fetched anew the next time.
func _prepare_display(result: Dictionary,job: Dictionary) -> void:
	var at := int(job.get("index",-1))
	if result.has("error") and at>=0 and at<queue.size() and _pc_remote(str(queue[at].uri)):
		var owner := _page_owner()
		if owner and owner.get("originals"): owner.originals.forget(str(queue[at].uri))
	super(result,job)

## The next picture in the turning direction waits decoded. Its size is not known here before that, as the headset's
## is: memory that is free now has to hold the largest one the shared decoder takes, twice while it is made.
const AHEAD_IMAGE := 32*1024*1024*16/3+4096
func _ahead_bytes(target: int,entry: Dictionary) -> int:
	var next := _neighbors(pending_index if loading and pending_index>=0 else index)
	var info: Dictionary = entry.get("info",{})
	if next.is_empty() or next[0]!=target or info.is_empty() or entry.get("ahead",false) or entry.get("result",{}).has("image") \
		or info.get("animated",false) or info.get("preview_only",false) or _requires_depth(target,info): return 0
	var memory := OS.get_memory_info() # "available" counts the page file
	return AHEAD_IMAGE if mini(int(memory.get("free",0)),int(memory.get("available",0)))>=AHEAD_IMAGE*2+2*1024*1024*1024 else 0

func background_source() -> Dictionary:
	var source := super()
	var owner := _page_owner()
	if source.is_empty() or not owner or not _pc_remote(str(source.path)): return source
	source.erase("path")
	owner.pictures.give(local_uri,_pc_kept.get(_display_request,PackedByteArray()),source)
	return {"uri":local_uri}

func _page_owner() -> Object:
	return cast_source.get_ref() if cast_source else null

func _pc_open_remote(id: int,uri: String) -> void:
	for ahead in _pc_ahead.values():
		if ahead.uri==uri and not ahead.has("request") and Time.get_ticks_msec()-ahead.since<15000:
			ahead.merge({"request":id,"serial":_serial})
			return
	var owner: Object = cast_source.get_ref() if cast_source else null
	if owner and owner.fetch_photo(uri,_pc_received.bind(id,_serial,uri))>0: return
	_on_ready(id,'{"state":"error"}')

func _pc_received(reply: Dictionary,id: int,generation: int,uri: String) -> void:
	if id!=_request or generation!=_serial or not loading: return
	_remote_bytes = reply.get("bytes",PackedByteArray())
	full.keep(id,_remote_bytes)
	_pc_keep(id,_remote_bytes)
	_on_ready(id,JSON.stringify({"state":"error" if _remote_bytes.is_empty() else "ready","path":_pc_path(uri,reply),
		"error":str(reply.get("error",""))}))
	_remote_bytes = PackedByteArray()

static func _source_bytes(data: PackedByteArray) -> PackedByteArray: return data

func _start_decode_depth(job: Dictionary) -> void:
	var uri := str(job.info.get("path",""))
	if _pc_remote(uri):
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
	return _selected_photo() and _pc_depth.Inference.available() and (_native_portrait_source() or _pc_convertible())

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
