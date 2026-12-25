extends RefCounted
## Pictures for the photo wall, the windows beside a film and the backgrounds, from wherever they lie, handed
## over as a file the shared code reads (PhotoPreviewBridge.kt). The file goes when the request is released.
const Codec := preload("res://pcvr/photo_codec.gd")
const Info := preload("res://scripts/image_info.gd")
const Raw := preload("res://scripts/raw_image.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
const EDGES := {"preview":384,"pip":2048,"background":0} # 0: the picture as it is stored
const PART := "user://pcvr-picture-"
const MOST := 128*1024*1024

signal finished(sort: String,id: int,result: Dictionary)
var _jobs := {} # id: {"sort","uri","path","file","thread","about"}
var _given := {} # a picture on view that is to become the background: {"uri","bytes","name","about"}
var _swept := false

func give(uri: String,bytes: PackedByteArray,about: Dictionary) -> void:
	_given = {"uri":uri,"bytes":bytes,"about":about}

## [fetch]: as fetch_photo() of the sources.
func start(id: int,sort: String,uri: String,fetch: Callable) -> int:
	if not _swept: _sweep()
	var job := {"sort":sort,"uri":uri,"path":uri,"file":"%s%d.%s" % [PART,id,"jpg" if sort=="background" else "t3di"],"about":{}}
	_jobs[id] = job
	if uri.begins_with("file://"):
		job.path = MediaUri.decode_path(uri.trim_prefix("file://"))
		if job.path.begins_with("/") and job.path.substr(2,1)==":": job.path = job.path.substr(1)
		if sort=="background" and Codec._kind(job.path,PackedByteArray()).is_empty():
			job.result = {"state":"ready","path":job.path}
			return id
		return id if _begin(job,PackedByteArray()) else _refuse(id)
	if sort=="background" and _given.get("uri","")==uri:
		var given := _given
		_given = {}
		job.about = given.about
		if not given.bytes.is_empty(): return id if _begin(job,given.bytes) else _refuse(id)
	return id if int(fetch.call(uri,_fetched.bind(id),MOST))>0 else _refuse(id)

func _refuse(id: int) -> int:
	_jobs.erase(id)
	return 0

func _fetched(reply: Dictionary,id: int) -> void:
	var job: Dictionary = _jobs.get(id,{})
	if job.is_empty(): return
	var bytes: PackedByteArray = reply.get("bytes",PackedByteArray())
	# A server's address says nothing about the kind of file.
	job.path = preload("res://pcvr/photo.gd")._pc_path(job.uri,reply)
	if bytes.is_empty() or not _begin(job,bytes): job.result = {"state":"error"}

func _begin(job: Dictionary,bytes: PackedByteArray) -> bool:
	job.thread = Thread.new()
	if job.thread.start(make.bind(job.path,bytes,int(EDGES[job.sort]),job.file),Thread.PRIORITY_LOW)==OK: return true
	job.erase("thread")
	return false

## Called every frame.
func pump() -> void:
	for id: int in _jobs.keys():
		var job: Dictionary = _jobs[id]
		if job.has("thread") and not job.thread.is_alive():
			job.result = job.thread.wait_to_finish()
			job.erase("thread")
			if job.get("dropped",false):
				_remove(id)
				continue
		if job.has("result"):
			var result: Dictionary = job.result
			job.erase("result")
			result.merge(job.about,true)
			finished.emit(job.sort,id,result)

func release(id: int) -> void:
	if not _jobs.has(id): return
	if _jobs[id].has("thread"): _jobs[id].dropped = true
	else: _remove(id)

func _remove(id: int) -> void:
	if FileAccess.file_exists(_jobs[id].file): DirAccess.remove_absolute(_jobs[id].file)
	_jobs.erase(id)

func shutdown() -> void:
	for id: int in _jobs.keys():
		if _jobs[id].has("thread"): _jobs[id].thread.wait_to_finish()
		_remove(id)

## What a run that ended early left behind.
func _sweep() -> void:
	_swept = true
	for name in DirAccess.get_files_at("user://"):
		if name.begins_with(PART.get_file()): DirAccess.remove_absolute("user://"+name)

## On its own thread. [edge] 0: a picture every part of the player opens is written as it came.
static func make(path: String,bytes: PackedByteArray,edge: int,file: String) -> Dictionary:
	var still := Codec.still(path,bytes,edge>0 and edge<=1024)
	var header: Dictionary = still.get("header",{})
	var image: Image = still.get("image")
	if not image:
		header = Info.inspect_header(bytes.slice(0,1048576)) if not bytes.is_empty() else Info.read_header(path)
		if header.is_empty(): image = preload("res://pcvr/panorama.gd").extended(path,bytes)
		elif not edge:
			var copy := FileAccess.open(file,FileAccess.WRITE)
			if not copy or not copy.store_buffer(bytes): return {"state":"error"}
			copy.close()
			return {"state":"ready","path":ProjectSettings.globalize_path(file),"orientation":int(header.get("orientation",1))}
		else:
			image = _open(path,bytes,header,edge)
			if image: Info.orient(image,int(header.get("orientation",1)))
	if not image or image.is_empty(): return {"state":"error"}
	var result := {"state":"ready","path":ProjectSettings.globalize_path(file),"orientation":1}
	if not edge: return result if image.save_jpg(file,0.95)==OK else {"state":"error"}
	var real := Vector2i(int(header.get("pc_width",header.get("width",image.get_width()))),int(header.get("pc_height",header.get("height",image.get_height()))))
	if int(header.get("orientation",1))>=5: real = Vector2i(real.y,real.x)
	result.merge({"width":real.x,"height":real.y,"panorama":bool(header.get("panorama",false))})
	if header.get("heif",false): result.merge({"native_stereo":bool(header.get("native_stereo",false)),"single_eye":edge<=1024})
	var ratio := minf(1.0,float(edge)/maxi(image.get_width(),image.get_height()))
	if ratio<1.0: image.resize(maxi(1,roundi(image.get_width()*ratio)),maxi(1,roundi(image.get_height()*ratio)),Image.INTERPOLATE_BILINEAR)
	return result if Raw.write(image,file) else {"state":"error"}

static func _open(path: String,bytes: PackedByteArray,header: Dictionary,edge: int) -> Image:
	# A camera's picture is shrunk while it is decoded instead of afterwards.
	if int(header.width)*int(header.height)>12*1024*1024:
		var small := Codec.fit(path,bytes,maxi(edge,1024))
		if small: return small
		if Codec.oversize(header): return null
	if bytes.is_empty(): bytes = FileAccess.get_file_as_bytes(path)
	var image := Image.new()
	var code := image.load_jpg_from_buffer(bytes) if header.codec=="jpg" else image.load_png_from_buffer(bytes) if header.codec=="png" \
		else image.load_webp_from_buffer(bytes)
	return image if code==OK else null
