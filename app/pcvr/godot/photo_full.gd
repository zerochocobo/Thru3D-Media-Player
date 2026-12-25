extends RefCounted
## A VR picture with more pixels than one plain texture should hold (photo_codec.gd shrinks it), at its own size.
## So are pairs twice as wide as high, which open as the small overview made for whole 360 pictures (panorama.gd).
## The viewer shows the shrunk one at once. After a moment the original is packed for the graphics card in the
## picture process, a few seconds for 16K, and sent there by the same thread. Then only the texture changes.
const Codec := preload("res://pcvr/photo_codec.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const DWELL_MS := 400 # leafing through pictures starts nothing
const GAIN := 1.15 # less than this more is not worth the memory
const HEAD := 16
const JOIN_MS := 1000
const KEEP_BYTES := 256*1024*1024
var texture: ImageTexture # once it is on show
var _store: Object = ClassDB.instantiate("PcvrStorage") if ClassDB.class_exists("PcvrStorage") else null
var _request := 0
var _refused := 0
var _since := 0
var _thread: Thread
var _codec: RefCounted
var _filling: ImageTexture # another thread writes into it as long as there is a thread
var _made := {} # what the thread leaves
var _ended := 0
var _began := 0
var _bytes := {} # a picture from a share or drive, as it came: {"id", "data"}

static func supported() -> bool:
	return Codec.available() and ClassDB.class_has_method("PcvrStorage","photo_fill") and RenderingServer.has_os_feature("bptc")

func keep(id: int,data: PackedByteArray) -> void:
	_bytes = {"id":id,"data":data} if not data.is_empty() and data.size()<=KEEP_BYTES else {}

func busy() -> bool: return _thread!=null

func _path(photo: Node) -> String:
	return preload("res://scripts/media_uri.gd").decode_path(photo.local_uri.trim_prefix("file://")) if photo.local_uri.begins_with("file://") else ""

func wanted(photo: Node) -> bool:
	# A picture loaded ahead has a negative number.
	if photo.loading or photo._display_request==0 or photo._texture==null or photo.geometry==Geometry.Geometry.FLAT \
			or photo.autoplay.enabled or photo.animation.available(): return false
	# A whole 360 picture that both eyes share has sharp tiles over it instead.
	if photo.geometry==Geometry.Geometry.EQUIRECT_360 and not photo.stereo_sbs and not photo.panorama_tiles.source.is_empty(): return false
	var info: Dictionary = photo._metadata
	if _bytes.is_empty() and _path(photo).is_empty(): return false
	if str(info.get("codec","")) not in ["jpg","png","webp"] or int(info.get("orientation",1))!=1: return false
	var full := Vector2i(int(info.get("width",0)),int(info.get("height",0)))
	return full.x>=photo._size.x*GAIN and Codec.fitted(full,Codec.MAX_EDGE,Codec.PACK_AREA).x>=photo._size.x*GAIN \
		and (photo.local_uri.begins_with("file://") or _bytes.get("id")==photo._display_request)

func tick(photo: Node) -> void:
	if not _bytes.is_empty() and not photo.loading \
			and (photo._display_request!=_bytes.id or photo._size.x*GAIN>float(photo._metadata.get("width",0))): _bytes = {}
	if _request and photo._display_request!=_request:
		if texture: photo.detail_parts.layout = {}
		stop()
	if _thread:
		if _thread.is_alive(): return
		if not _made.is_empty():
			_ended = Time.get_ticks_msec()
			_done(photo)
		# The graphics driver tidies up after a thread, and joining it waits for that.
		if Time.get_ticks_msec()-_ended>JOIN_MS:
			_thread.wait_to_finish()
			_thread = null
		return
	if _request or _refused==photo._display_request or not wanted(photo):
		_since = 0
		return
	var now := Time.get_ticks_msec()
	if not _since: _since = now
	if now-_since<DWELL_MS: return
	_since = 0
	_request = photo._display_request
	var full := Vector2i(int(photo._metadata.width),int(photo._metadata.height))
	var area := _room(full)
	if not supported() or Codec.fitted(full,Codec.MAX_EDGE,area).x<photo._size.x*GAIN or not _store.photo_begin():
		_refuse("memory" if area==0 else "unavailable")
		return
	_began = now
	_codec = Codec.new()
	_made = {}
	# Made as a small picture with smaller levels of its own, so that the engine reads all levels of this one too.
	_filling = ImageTexture.create_from_image(Image.create_empty(16,16,true,Image.FORMAT_RGBA8))
	_thread = Thread.new()
	_thread.start(_work.bind(_made,_codec,_store,RenderingServer.texture_get_native_handle(_filling.get_rid()),_path(photo),_bytes.get("data",PackedByteArray()),area),Thread.PRIORITY_LOW)

## How many pixels there is memory for: a byte each and a third for the smaller levels, on the card once and,
## while it is made, four times beside it.
func _room(full: Vector2i) -> int:
	var fits := Codec.fitted(full,Codec.MAX_EDGE,Codec.PACK_AREA)
	var card: int = _store.photo_room() if _store and _store.has_method("photo_room") else 0 # MB, or -1 when it does not say
	var memory := OS.get_memory_info() # "available" counts the page file
	var free := mini(int(memory.get("free",-1)),int(memory.get("available",-1)))
	for area: int in [fits.x*fits.y,Codec.PACK_AREA/2]:
		var need := area/3*4
		if (free<0 or free>=need*4+1024*1024*1024) and (card>=need/1048576+512 or card<0 and area<=Codec.PACK_AREA/2): return area
	return 0

static func _work(made: Dictionary,codec: RefCounted,store: Object,name: int,path: String,data: PackedByteArray,area: int) -> void:
	made.merge(_make(codec,store,name,path,data,area))

static func _make(codec: RefCounted,store: Object,name: int,path: String,data: PackedByteArray,area: int) -> Dictionary:
	var bytes := _read(codec,path,data)
	var body: PackedByteArray = codec.pack(bytes,area) if not bytes.is_empty() else PackedByteArray()
	codec.close()
	if body.size()<HEAD+16: return {"reason":"decode "+str(codec.failure)}
	var size := Vector2i(body.decode_s32(0),body.decode_s32(4))
	if not store.photo_fill(name,size.x,size.y,body.decode_s32(8),body,HEAD): return {"reason":"texture"}
	return {"size":size}

# In pieces: the drive may be slow, and nobody waits for the rest once the picture is gone.
static func _read(codec: RefCounted,path: String,data: PackedByteArray) -> PackedByteArray:
	if not data.is_empty(): return data
	var file := FileAccess.open(path,FileAccess.READ)
	var left: int = file.get_length() if file else 0
	if left>Codec.MAX_BYTES: return PackedByteArray()
	while left>0:
		var part := file.get_buffer(mini(left,4*1024*1024))
		if part.is_empty() or codec._closed: return PackedByteArray()
		data.append_array(part)
		left -= part.size()
	return data

func _done(photo: Node) -> void:
	var made := _made
	_made = {}
	_codec = null
	if not _request: # another picture came
		_filling = null
		return
	if not made.has("size"):
		_refuse(made.reason)
		return
	texture = _filling
	_filling = null
	_bytes = {}
	photo.material.set_shader_parameter("photo_texture",texture)
	photo._detail_material.set_shader_parameter("photo_texture",texture)
	photo.detail_parts.layout = {"across":1,"down":1,"part":made.size} # what the information page tells
	Log.record("photo_detail",{"state":"ready","width":made.size.x,"height":made.size.y,"ms":Time.get_ticks_msec()-_began})
	photo.changed.emit()

func _refuse(reason: String) -> void:
	var request := _request
	stop()
	_refused = request
	_bytes = {}
	Log.record("photo_detail",{"state":"refused","reason":reason})

## The picture is gone, or this cannot be had. What was on show has its own texture.
func stop() -> void:
	if _codec:
		_codec.close()
		_store.photo_stop()
	_request = 0
	_since = 0
	texture = null
	if not _thread or _made.is_empty() and not _thread.is_alive(): _filling = null

func shutdown() -> void:
	stop()
	_bytes = {}
	if _thread: _thread.wait_to_finish()
	_thread = null
	_filling = null
