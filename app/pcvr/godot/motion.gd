extends RefCounted
## The headset plugin's side of photo_animation.gd for the one focused picture. A thread owns the decoder
## and keeps two frames ready, with mipmaps; the render thread only takes one when its time has come.
const Codec := preload("res://pcvr/photo_codec.gd")
const Vision := preload("res://pcvr/vision.gd")
const AHEAD := 2
const DEPTH := Vector2i(512,288)

var photo: WeakRef
var id := 0
var _thread: Thread
var _gate := Semaphore.new()
var _lock := Mutex.new()
var _codec: RefCounted
var _source: Codec.Source
var _ready: Array[Dictionary] = []
var _shown := {}
var _closing := false
var _paused := false
var _paused_at := 0
var _deadline := 0
var _eof := false
var _ended := false
var _error := ""
var edge := Codec.MOTION_EDGE
var smaller := true # with the smaller copies a texture seen from afar needs

func _init(owner: Node) -> void:
	photo = weakref(owner)

func _start(request: int) -> bool:
	if request==id: return true
	stop()
	var owner = photo.get_ref()
	if request<=0 or not owner or request!=owner._display_request: return false
	_source = owner._metadata.get("pc_motion")
	if not _source: return false
	id = request
	return _launch()

func _launch() -> bool:
	_codec = Codec.new()
	_gate = Semaphore.new()
	_thread = Thread.new()
	if _thread.start(_run.bind(_codec,_source,_gate))!=OK:
		_thread = null
		_error = "PHOTO_DECODE_FAILED"
	_gate.post()
	return true

func stop() -> void:
	set_photo_animation_depth(id,false)
	_lock.lock()
	_closing = true
	_lock.unlock()
	if _codec: _codec.close()
	if _thread:
		_gate.post()
		_thread.wait_to_finish()
		_thread = null
	id = 0
	_codec = null; _source = null
	_ready.clear(); _shown = {}
	_closing = false; _paused = false; _eof = false; _ended = false
	_error = ""

func _run(codec: RefCounted, source: Codec.Source, gate: Semaphore) -> void:
	var opened := false
	var plays := 1
	var completed := 0
	var frame := 0
	var pts := 0
	var turn := 0
	while true:
		gate.wait()
		while true:
			_lock.lock()
			var idle := _closing or _paused or _eof or not _error.is_empty() or _ready.size()>=AHEAD
			var over := _closing
			_lock.unlock()
			if over: return
			if idle: break
			if not opened:
				if not codec.open(Codec.read(source.path,source.bytes),edge): _fail(codec.failure); break
				opened = true
				plays = codec.info.plays
			var image: Image = codec.next()
			if not image and codec.failure.is_empty():
				completed += 1
				if plays!=0 and completed>=plays:
					_lock.lock(); _eof = true; _lock.unlock()
					break
				if codec.reset():
					turn += 1
					image = codec.next()
			if not image: _fail(codec.failure); break
			if smaller: image.generate_mipmaps()
			frame += 1
			_lock.lock()
			_ready.append({"token":frame,"image":image,"duration":maxi(codec.duration,1000),"pts":pts,"loop":turn})
			_lock.unlock()
			pts += maxi(codec.duration,1000)

func _fail(reason: String) -> void:
	_lock.lock()
	if not _closing: _error = reason if not reason.is_empty() else "PHOTO_DECODE_FAILED"
	_lock.unlock()

func get_photo_animation_frame(request: int) -> String:
	if not _start(request): return ""
	var now := Time.get_ticks_usec()
	_lock.lock()
	if _shown.is_empty() and not _ready.is_empty():
		_shown = _ready.pop_front()
		_deadline = now+int(_shown.duration)
		if _paused: _paused_at = now
	if not _paused:
		while not _shown.is_empty() and now>=_deadline and not _ready.is_empty():
			_shown = _ready.pop_front()
			_deadline += int(_shown.duration)
		# A decoder that cannot keep up plays slower, it does not spend every tick catching up.
		if not _eof and not _shown.is_empty() and now-_deadline>250000: _deadline = now+int(_shown.duration)
		if _eof and _ready.is_empty() and not _shown.is_empty() and now>=_deadline: _ended = true
	var want := not _paused and not _eof and _error.is_empty() and _ready.size()<AHEAD
	var image: Image = _shown.get("image")
	var report := {"token":_shown.get("token",0),"width":image.get_width() if image else 0,"height":image.get_height() if image else 0,
		"frame_id":_shown.get("token",0),"pts_us":_shown.get("pts",0),"loop":0, # depth lasts over a turn: dropping it would blink flat every time
		"paused":_paused,"ended":_ended,"failed":not _error.is_empty(),"error":_error}
	_lock.unlock()
	if want: _gate.post()
	if _deep: report["depth"] = _depth_tick()
	return JSON.stringify(report)

func pause_photo_animation(request: int, value: bool) -> void:
	if request!=id or value==_paused: return
	var now := Time.get_ticks_usec()
	_lock.lock()
	if value: _paused_at = now
	elif not _shown.is_empty(): _deadline += maxi(0,now-_paused_at)
	_paused = value
	_lock.unlock()
	if not value: _gate.post()

func restart_photo_animation(request: int) -> void:
	if request!=id: return
	stop()
	_start(request)

func _frame(request: int, token: int) -> Image:
	return _shown.get("image") if request==id and int(_shown.get("token",0))==token else null

func photo_animation_pixels(request: int, token: int) -> PackedByteArray:
	var image := _frame(request,token)
	if not image: return PackedByteArray()
	var flat: Image = image.duplicate()
	flat.clear_mipmaps()
	return flat.get_data()

func upload_photo_animation_frame(request: int, token: int, _handle: int, mipmaps: bool) -> bool:
	var image := _frame(request,token)
	var owner = photo.get_ref()
	if not image or not owner or not mipmaps or Vector2i(owner._texture.get_size())!=image.get_size(): return false
	owner._texture.update(image)
	return true

## 3D while it moves: the video depth model and its stabilizer, one small sample at a time.
var _deep: RefCounted
var _map := PackedByteArray()
var _map_info := {}
var _serial := 0
var _asked := {}
var _deep_error := ""

func set_photo_animation_depth(request: int, enabled: bool) -> bool:
	if not enabled:
		if _deep:
			_deep.cancel_sample()
			_deep.worker.stop()
			if is_instance_valid(_deep.target): _deep.target.queue_free()
		_deep = null
		_map.clear(); _map_info = {}; _asked = {}
		return true
	if request!=id or not Vision.Inference.available(): return false
	if not _deep:
		_deep = Vision.new()
		_deep.active = "depth"
		_deep.depth_flags = 4
		_deep_error = ""
	return true

func _depth_tick() -> Dictionary:
	var owner = photo.get_ref()
	_deep.worker.force_cpu = owner._pc_depth.worker.force_cpu
	var reply: Dictionary = _deep.worker.poll()
	if reply.has("retry"): _asked = {}
	elif reply.has("error") or _deep.failed or (reply.has("data") and reply.data.size()!=2*DEPTH.x*DEPTH.y): _deep_error = "3D unavailable"
	elif reply.has("data") and not _asked.is_empty():
		var near := Image.create_from_data(DEPTH.x*2,DEPTH.y,false,Image.FORMAT_R8,reply.data).get_region(Rect2i(Vector2i.ZERO,DEPTH))
		near.convert(Image.FORMAT_RF)
		_map = near.get_data()
		_serial += 1
		_map_info = _asked.duplicate()
	if _deep_error.is_empty() and not _shown.is_empty() and not _deep.worker.busy() and not _deep.scheduled:
		if _asked.is_empty() or int(_shown.pts)-int(_asked.pts)>=28000:
			_deep.sample_texture(owner,owner._texture,DEPTH,0,int(_shown.pts)/1000)
			var c: Vector4 = _deep.content
			_asked = {"frame_id":_shown.token,"pts":_shown.pts,
				"rect":[roundi(c.x*DEPTH.x),roundi(c.y*DEPTH.y),roundi(c.z*DEPTH.x),roundi(c.w*DEPTH.y)]}
	return {"state":"failed" if not _deep_error.is_empty() else ("preparing" if _map_info.is_empty() else "ready"),"error":_deep_error,
		"token":_serial,"frame_id":_map_info.get("frame_id",-1),"loop":0,
		"width":DEPTH.x,"height":DEPTH.y,"rect":_map_info.get("rect",[]),"updates":_serial,"interval_ms":28}

func photo_animation_depth_pixels(request: int, token: int) -> PackedByteArray:
	return _map if request==id and token==_serial else PackedByteArray()
