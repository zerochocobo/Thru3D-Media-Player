extends RefCounted
## One file, one frame and no audio device. The common directory prefetcher
## already handles visit quotas, cancellation, privacy and cache ownership.
const Cache := preload("res://scripts/thumbnail_cache.gd")
const URI := preload("res://scripts/media_uri.gd")
var worker := preload("res://pcvr/inference.gd").new()
var serial := 0
var current := 0
var token := ""
var path := ""
var jpeg := PackedByteArray()
var result := {}
var storage: Object
var photo: Thread
var validate := Callable()
var kind := ""

static func eligible(item: Dictionary) -> bool:
	return item.get("kind") in ["video","image"] and str(item.get("uri","")).get_slice("://",0) in ["file","smb"] and str(item.get("uri","")).contains("://") \
		and str(item.uri).get_extension().to_lower()!="strm"

static func _picture(file: String) -> Dictionary:
	if FileAccess.get_size(file)>64*1024*1024: return {}
	return preload("res://scripts/photo_display.gd")._decode({"info":{"path":file},"pc_thumbnail_only":true})

func shutdown() -> void:
	cancel(current)
	if photo: photo.wait_to_finish()
	photo = null

func _refused() -> int:
	# Negative IDs tell the common scheduler to retry a busy bridge. A file
	# that permanently fails validation should consume only this visit's try.
	serial += 1
	current = serial
	result = {"state":"failed","sampled":0}
	return current

func start(payload: String, source: Dictionary = {}) -> int:
	if current!=0 or not ClassDB.class_exists("PcvrStorage"): return -1
	var item: Variant = JSON.parse_string(payload)
	if not item is Dictionary or not eligible(item): return -1
	var remote := str(item.uri).begins_with("smb://")
	var stamp := ""
	var value := ""
	if remote:
		if source.is_empty(): return _refused()
		stamp = source.stamp
		value = source.path
	else:
		value = URI.decode_path(str(item.uri).trim_prefix("file://"))
		if value.begins_with("/") and value.substr(2,2)==":/": value = value.substr(1)
		if not value.is_absolute_path() or value.begins_with("//") or value.contains("\\") or value.contains("://"): return _refused()
		if not storage: storage = ClassDB.instantiate("PcvrStorage")
		stamp = str(storage.file_stamp(value))
	if stamp.length()!=56: return _refused()
	if photo:
		if photo.is_alive(): return -1
		photo.wait_to_finish()
		photo = null
	if item.kind=="image" and not remote:
		if value.get_extension().to_lower() not in preload("res://pcvr/files.gd").IMAGE_EXTENSIONS: return _refused()
		photo = Thread.new()
		if photo.start(_picture.bind(value),Thread.PRIORITY_LOW)!=OK:
			photo = null
			return _refused()
	else:
		worker.film = true
		if not worker.send("thumbnail",(stamp+value).to_utf8_buffer(),2 if remote else 0,0): return _refused()
	serial += 1
	current = serial
	path = value
	token = stamp
	kind = item.kind
	validate = source.get("validate",Callable())
	result = {"uri":item.uri,"sampled":1,"state":"reading",
		"size":source.size if remote else FileAccess.get_size(path),
		"modified":source.modified if remote else 1000*FileAccess.get_modified_time(path)}
	return current

func cancel(id: int) -> void:
	if id!=current or current<=0: return
	worker.stop()
	jpeg = PackedByteArray()
	result.clear()
	token = ""
	validate = Callable()
	path = ""
	current = 0

func _verified() -> bool:
	# The subprocess checks the identity on its open, write-denying handle.
	# Do not issue synchronous UNC I/O from the renderer.
	if path.begins_with("//"): return validate.is_valid() and validate.call()
	return storage.file_stamp(path)==token

func poll(id: int) -> String:
	if id!=current or current<=0: return '{"state":"gone"}'
	if path.begins_with("//") and not _verified():
		cancel(id)
		return '{"state":"gone"}'
	if result.state=="reading" and photo:
		if not photo.is_alive():
			var thumb: Dictionary = photo.wait_to_finish()
			photo = null
			result.state = "failed"
			if thumb.has("jpeg") and _verified():
				jpeg = thumb.jpeg
				result.facts = thumb.facts
				if not jpeg.is_empty(): result.state = "ready"
	elif result.state=="reading":
		if Time.get_ticks_msec()-worker.submitted>2800 and worker.task and worker.task.is_alive():
			cancel(id)
			return '{"state":"gone"}'
		var reply := worker.poll()
		if not reply.is_empty():
			result.state = "failed"
			if reply.has("data") and _verified(): _accept(reply.data)
			else: result.reason = "identity" if reply.has("data") else "decoder"
			worker.stop()
	return JSON.stringify(result)

func _accept(bytes: PackedByteArray) -> void:
	if bytes.size()<16: return
	var w := bytes.decode_u32(8)
	var h := bytes.decode_u32(12)
	if w<1 or h<1 or w>512 or h>512 or bytes.size()!=16+4*w*h: return
	var image := Image.create_from_data(w,h,false,Image.FORMAT_RGBA8,bytes.slice(16))
	if not image or image.is_empty(): return
	jpeg = Cache.fit(image).save_jpg_to_buffer(0.85)
	result.facts = {"kind":kind,"width":bytes.decode_u32(0),"height":bytes.decode_u32(4)}
	if not jpeg.is_empty(): result.state = "ready"

func take(id: int) -> PackedByteArray:
	if id!=current or current<=0: return PackedByteArray()
	var data := jpeg if not jpeg.is_empty() and _verified() else PackedByteArray()
	cancel(id)
	return data
