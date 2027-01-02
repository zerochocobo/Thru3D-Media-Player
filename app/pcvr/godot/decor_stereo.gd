extends Node
## One still at a time, independent of the photo viewer. Windows uses the same
## depth worker and layered fill as photos. Only Godot's GL thread touches textures.
signal decor_stereo_ready(token: int, payload: String)
const Vision := preload("res://pcvr/vision.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
const SIDE := 518
const MAX_BYTES := 128 * 1024 * 1024
const MAX_FILES := 96
const PREFIX := "pcvr-decor-v1-"
const FAILURE := {"error": "3D unavailable"}
var vision := Vision.new()
var force_cpu := false
var _job := {}
var _texture: ImageTexture
var _io: Thread
var _discard := false
var _idle := 0

func _ready() -> void:
	vision.active = "photo-quality"
	vision.depth_flags = 4
	set_process(false)

func request_decor_stereo(token: int, path: String, key: String, edge: int, strength: float) -> bool:
	if not _job.is_empty() or not is_inside_tree() or not _valid_key(key) or path.get_extension().to_lower() not in ["jpg","jpeg","png","webp"]: return false
	if edge<2 or edge>2048 or not is_finite(strength) or strength<Picture.MIN_STRENGTH or strength>Picture.MAX_STRENGTH: return false
	var level := roundi(strength*1000.0)
	_job = {"token":token,"path":path,"key":key,"edge":edge,"strength":level/1000.0,"eyes":vision.pair.DepthEyes.mode(),
		"prefix":PREFIX+"%s-%d-%d-"%[key,edge,level]}
	if _job.eyes: _job.prefix += "%d-"%_job.eyes
	_idle = 0
	set_process(true)
	return true

func cancel_decor_stereo(token: int) -> void:
	if _job.get("token")!=token: return
	_discard = _io!=null
	_job = {}
	_release()

func forget_decor_stereo(key: String) -> void:
	if not _valid_key(key): return
	if _job.get("key")==key: cancel_decor_stereo(_job.token)
	clear_cache(key)

func _release() -> void:
	_texture = null
	vision.cancel_sample()
	vision.worker.invalidate()
	vision.pair.clear()
	_idle = Time.get_ticks_msec()+15000

func _finish(reply: Dictionary) -> void:
	var token: int = _job.token
	_job = {}
	_release()
	decor_stereo_ready.emit(token,JSON.stringify(reply))

func _start_io(work: Callable) -> void:
	_io = Thread.new()
	if _io.start(work,Thread.PRIORITY_LOW)!=OK:
		_io = null
		_finish(FAILURE)

func _process(_delta: float) -> void:
	if _io:
		if _io.is_alive(): return
		var result: Dictionary = _io.wait_to_finish()
		_io = null
		if _discard:
			_discard = false
			if result.has("temporary"): DirAccess.remove_absolute(result.temporary)
		elif result.has("image"):
			_texture = ImageTexture.create_from_image(result.image)
			if not _texture:
				_finish(FAILURE)
				return
			vision.worker.force_cpu = force_cpu
			_sample()
			return
		else:
			if result.has("temporary"):
				if DirAccess.rename_absolute(result.temporary,result.path)!=OK:
					DirAccess.remove_absolute(result.temporary)
					_finish(FAILURE)
					return
				result.erase("temporary")
			_finish(result)
			return
	var reply := vision.worker.poll()
	if _job.is_empty():
		if not vision.worker.busy() and (vision.worker.child.is_empty() or Time.get_ticks_msec()>=_idle):
			vision.worker.stop()
			set_process(false)
		return
	if vision.worker.busy() or vision.scheduled: return
	if not _texture:
		_start_io(_read.bind(_job))
		return
	if reply.has("retry"):
		_sample()
		return
	if vision.failed or reply.get("pts")!=_job.token or reply.get("data",[]).size()!=SIDE*SIDE*2:
		_finish(FAILURE)
		return
	var width := _texture.get_width()
	var shift := clampf(width*0.035,2.0,96.0)*float(_job.strength)/width
	var params := vision.pair.options(_texture,shift,0.35,0,vision.content,true,_job.edge)
	params.model = Vector2i.ONE*SIDE
	params.eyes = _job.eyes
	if not vision.pair.render(_texture,reply.data,params,_job.token) or not vision.pair.output:
		_finish(FAILURE)
		return
	var pair := vision.pair.output.get_image()
	if not pair or pair.is_empty():
		_finish(FAILURE)
		return
	_start_io(_write.bind(pair,_job.prefix))

func _sample() -> void:
	vision.sample_texture(self,_texture,Vector2i.ONE*SIDE,0,_job.token)

func _exit_tree() -> void:
	_release()
	vision.worker.stop()
	if _io:
		var result: Dictionary = _io.wait_to_finish()
		if result.has("temporary"): DirAccess.remove_absolute(result.temporary)
		_io = null

static func _valid_key(key: String) -> bool:
	return key.length()==32 and key.is_valid_hex_number(false) and key==key.to_lower() and key[0] not in ["-","+"]

## Keep portable data flat. A cache cleanup must not pick up any other files.
static func _entries(key := "") -> Array:
	var items := []
	var folder := ProjectSettings.globalize_path("user://").simplify_path()
	var names := RegEx.create_from_string("^pcvr-decor-v1-([0-9a-f]{32})-([0-9]{1,4})-([0-9]{1,4})-([0-9]{1,4})x([0-9]{1,4})[.]rgba$")
	for name in DirAccess.get_files_at(folder):
		if not name.begins_with(PREFIX+key): continue
		var parts := names.search(name)
		if not parts: continue
		var path := folder.path_join(name)
		var bytes := FileAccess.get_size(path)
		if bytes<0: continue
		items.append({"path":path,"bytes":bytes,"width":int(parts.get_string(4)),"height":int(parts.get_string(5)),
			"modified":FileAccess.get_modified_time(path)})
	return items

static func usage() -> String:
	var items := _entries()
	var bytes := 0
	for entry in items: bytes += int(entry.bytes)
	return JSON.stringify({"files":items.size(),"bytes":bytes})

static func clear_cache(key := "") -> void:
	for entry in _entries(key): DirAccess.remove_absolute(entry.path)

static func _read(job: Dictionary) -> Dictionary:
	if not FileAccess.file_exists(job.path): return FAILURE
	for entry in _entries(job.key):
		if not str(entry.path).get_file().begins_with(job.prefix): continue
		if entry.width>=4 and entry.width<=job.edge*2 and entry.width%2==0 and entry.height>=2 and entry.height<=job.edge and entry.bytes==entry.width*entry.height*4:
			return {"path":entry.path,"width":entry.width,"height":entry.height}
	if not Vision.Inference.available(): return FAILURE
	var image := Image.load_from_file(job.path)
	if not image or image.is_empty(): return FAILURE
	var size := image.get_size()
	var longest := maxi(size.x,size.y)
	if longest>job.edge:
		image.resize(maxi(1,size.x*int(job.edge)/longest),maxi(1,size.y*int(job.edge)/longest),Image.INTERPOLATE_LANCZOS)
	image.generate_mipmaps()
	return {"image":image}

static func _write(image: Image, prefix: String) -> Dictionary:
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	var path := ProjectSettings.globalize_path("user://"+prefix+"%dx%d.rgba"%[image.get_width(),image.get_height()])
	var items := _entries()
	items.sort_custom(func(a,b): return a.modified<b.modified)
	var bytes := image.get_data_size()
	for entry in items: bytes += int(entry.bytes)
	while items.size()>=MAX_FILES or bytes>MAX_BYTES:
		if items.is_empty(): return FAILURE
		var old: Dictionary = items.pop_front()
		if DirAccess.remove_absolute(old.path)==OK: bytes -= int(old.bytes)
	var temporary := path+"."+Crypto.new().generate_random_bytes(8).hex_encode()+".partial"
	var file := FileAccess.open(temporary,FileAccess.WRITE)
	if not file: return FAILURE
	var ok := file.store_buffer(image.get_data())
	file.close()
	if not ok or FileAccess.get_size(temporary)!=image.get_data_size():
		DirAccess.remove_absolute(temporary)
		return FAILURE
	return {"path":path,"width":image.get_width(),"height":image.get_height(),"temporary":temporary}
